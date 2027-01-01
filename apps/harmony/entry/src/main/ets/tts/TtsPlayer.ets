// 全局朗读播放器（与 iOS TTSPlayer 同逻辑：按标点切句 → 在线合成 → 播放 / 预取下一句 → 自动续章）
// 状态通过 AppStorage 暴露给全局迷你条与阅读器：ttsActive / ttsLoading / ttsPaused / ttsSentence / ttsChapter / ttsEngineLabel

import { media } from '@kit.MediaKit';
import { textToSpeech } from '@kit.CoreSpeechKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Store } from '../model/Store';
import { TTSVoices, TTSVoice } from './TtsVoices';
import { signHeaders, TTS_HOST } from './TtsAuth';
import { Http } from '../net/Http';
import { HttpUtil } from '../net/HttpUtil';
import { clampValue, splitTTS } from '../common/Util';

export class TtsPlayer {
  private static inst: TtsPlayer | null = null;

  static get(): TtsPlayer {
    if (TtsPlayer.inst === null) {
      TtsPlayer.inst = new TtsPlayer();
    }
    return TtsPlayer.inst;
  }

  onNeedNextChapter: (() => void) | null = null;

  private chunks: string[] = [];
  private index: number = 0;
  private prefetched: Map<number, ArrayBuffer> = new Map<number, ArrayBuffer>();
  private prefetching: Set<number> = new Set<number>();
  private player: media.AVPlayer | null = null;
  private playerFd: number = -1;
  private sysEngine: textToSpeech.TextToSpeechEngine | null = null;
  private sysEngineInit: Promise<textToSpeech.TextToSpeechEngine | null> | null = null;
  private sysReqId: string = '';
  private seq: number = 0;
  private token: number = 0;
  private consecutiveFail: number = 0;
  private cacheDir: string = '';
  private pausedFlag: boolean = false;

  init(cacheDir: string): void {
    this.cacheDir = cacheDir;
    AppStorage.setOrCreate('ttsActive', false);
    AppStorage.setOrCreate('ttsLoading', false);
    AppStorage.setOrCreate('ttsPaused', false);
    AppStorage.setOrCreate('ttsSentence', '');
    AppStorage.setOrCreate('ttsChapter', '');
    AppStorage.setOrCreate('ttsEngineLabel', '');
  }

  private setG(key: string, value: boolean | string): void {
    AppStorage.setOrCreate(key, value);
  }

  isActive(): boolean {
    return AppStorage.get<boolean>('ttsActive') === true;
  }

  // MARK: - 对外控制

  start(text: string, chapterTitle: string): void {
    this.stopInternal(true);
    this.setG('ttsChapter', chapterTitle);
    this.chunks = splitTTS(text);
    this.index = 0;
    this.consecutiveFail = 0;
    if (this.chunks.length === 0) {
      Store.get().showToast('本章没有可朗读的内容');
      return;
    }
    this.playFrom(0);
  }

  toggle(): void {
    if (this.pausedFlag) {
      this.resume();
    } else if (this.isActive()) {
      this.pause();
    }
  }

  pause(): void {
    if (this.pausedFlag) {
      return;
    }
    this.pausedFlag = true;
    this.setG('ttsPaused', true);
    const p = this.player;
    if (p !== null) {
      p.pause().catch(() => {
        // 忽略
      });
    }
    if (this.sysEngine !== null && this.sysReqId.length > 0) {
      // 系统朗读不支持暂停续播：停掉当前句，恢复时重读本句
      try {
        this.sysEngine.stop();
      } catch (e) {
        // 忽略
      }
      this.sysReqId = '';
    }
  }

  resume(): void {
    if (!this.pausedFlag) {
      return;
    }
    this.pausedFlag = false;
    this.setG('ttsPaused', false);
    const p = this.player;
    if (p !== null) {
      p.play().catch(() => {
        // 忽略
      });
      return;
    }
    if (this.index >= 0 && this.index < this.chunks.length) {
      const engine = Store.get().settings.ttsEngine;
      if (engine === 'system' || engine === 'mili') {
        this.speakSystem(this.chunks[this.index]);
      } else {
        this.playFrom(this.index);
      }
    }
  }

  stop(): void {
    this.stopInternal(true);
    this.setG('ttsActive', false);
    this.setG('ttsSentence', '');
    this.setG('ttsChapter', '');
    this.setG('ttsEngineLabel', '');
    this.onNeedNextChapter = null;
  }

  // MARK: - 内部播放流程

  private playFrom(i: number): void {
    if (i < 0 || i >= this.chunks.length) {
      this.finishChapter();
      return;
    }
    this.index = i;
    this.setG('ttsSentence', this.chunks[i]);
    this.setG('ttsLoading', true);
    this.setG('ttsActive', true);
    this.pausedFlag = false;
    this.setG('ttsPaused', false);
    const engine = Store.get().settings.ttsEngine;
    this.setG('ttsEngineLabel', TTSVoices.engineName(engine));
    if (engine === 'system') {
      this.setG('ttsLoading', false);
      this.speakSystem(this.chunks[i]);
      return;
    }
    if (engine === 'mili') {
      // 鸿蒙 P0 未内置 mili 端侧模型：直接降级系统朗读
      this.setG('ttsLoading', false);
      Store.get().showToast('鸿蒙版暂不含 mili 离线模型，已改用系统朗读');
      this.speakSystem(this.chunks[i]);
      return;
    }
    this.token += 1;
    const myToken = this.token;
    const idx = i;
    this.fetchChunk(idx, engine).then((data: ArrayBuffer | null) => {
      if (myToken !== this.token) {
        return;
      }
      if (this.index !== idx) {
        return;
      }
      this.setG('ttsLoading', false);
      if (data !== null) {
        this.consecutiveFail = 0;
        if (this.pausedFlag) {
          // 合成期间被暂停：等待恢复时重播本句
          return;
        }
        this.playAudio(data, myToken);
      } else {
        this.consecutiveFail += 1;
        if (this.consecutiveFail >= 3) {
          Store.get().showToast('在线朗读暂不可用，已改用系统朗读');
          this.speakSystem(this.chunks[idx]);
        } else {
          this.playFrom(idx + 1);
        }
      }
    }).catch(() => {
      // fetchChunk 内部已吞掉异常
    });
  }

  private async fetchChunk(i: number, engine: string): Promise<ArrayBuffer | null> {
    const pre = this.prefetched.get(i);
    if (pre !== undefined) {
      this.prefetched.delete(i);
      return pre;
    }
    if (i < 0 || i >= this.chunks.length) {
      return null;
    }
    const text = this.chunks[i];
    const settings = Store.get().settings;
    const voice: TTSVoice | null = TTSVoices.voice(engine, settings.ttsVoice);
    if (engine === 'edge') {
      const vid = voice !== null ? voice.id : 'zh-CN-XiaoxiaoNeural';
      const target = '/tts?voice=' + HttpUtil.encode(vid) + '&text=' + HttpUtil.encode(text);
      try {
        const headers = await signHeaders('GET', target, new Uint8Array(0));
        const res = await Http.send(TTS_HOST + target, 'GET', headers, null, 12);
        if (res.status === 200 && res.data.byteLength > 400) {
          return res.data;
        }
        return null;
      } catch (e) {
        return null;
      }
    }
    if (engine === 'sibichi') {
      const vid = voice !== null ? voice.id : 'madoufp_wenrou';
      const sp = voice !== null ? voice.speed : '0.9';
      const urlStr = 'https://dds.dui.ai/runtime/v1/synthesize?voiceId=' + HttpUtil.encode(vid) +
        '&text=' + HttpUtil.encode(text) + '&speed=' + sp + '&volume=100&audioType=wav';
      try {
        const res = await Http.send(urlStr, 'GET', null, null, 12);
        if (res.status === 200 && res.data.byteLength > 400) {
          return res.data;
        }
        return null;
      } catch (e) {
        return null;
      }
    }
    return null;
  }

  private prefetch(i: number, engine: string): void {
    if (i < 0 || i >= this.chunks.length) {
      return;
    }
    if (this.prefetched.has(i) || this.prefetching.has(i)) {
      return;
    }
    this.prefetching.add(i);
    this.fetchChunk(i, engine).then((d: ArrayBuffer | null) => {
      this.prefetching.delete(i);
      if (d !== null) {
        this.prefetched.set(i, d);
      }
    }).catch(() => {
      this.prefetching.delete(i);
    });
  }

  private playAudio(data: ArrayBuffer, myToken: number): void {
    this.releasePlayer();
    this.seq += 1;
    const file = this.cacheDir + '/tts_chunk_' + this.seq + '.bin';
    try {
      const f = fs.openSync(file, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, data);
      fs.closeSync(f.fd);
    } catch (e) {
      this.onChunkFailed(myToken);
      return;
    }
    this.startAudioFile(file, myToken);
  }

  private startAudioFile(path: string, myToken: number): void {
    media.createAVPlayer().then((p: media.AVPlayer) => {
      if (myToken !== this.token) {
        p.release().catch(() => {
        });
        return;
      }
      let fd = -1;
      let size = 0;
      try {
        fd = fs.openSync(path, fs.OpenMode.READ_ONLY);
        size = fs.statSync(path).size;
      } catch (e) {
        p.release().catch(() => {
        });
        this.onChunkFailed(myToken);
        return;
      }
      this.player = p;
      this.playerFd = fd;
      p.on('stateChange', (state: media.AVPlayerState) => {
        if (this.player !== p || myToken !== this.token) {
          return;
        }
        if (state === 'initialized') {
          p.prepare().catch(() => {
          });
        } else if (state === 'prepared') {
          if (this.pausedFlag) {
            return;
          }
          p.play().catch(() => {
          });
          const engine = Store.get().settings.ttsEngine;
          this.prefetch(this.index + 1, engine);
        } else if (state === 'completed') {
          this.releasePlayer();
          this.finishedCurrent(myToken);
        } else if (state === 'error') {
          this.releasePlayer();
          this.onChunkFailed(myToken);
        }
      });
      p.on('error', (err: BusinessError) => {
        if (this.player !== p) {
          return;
        }
        this.releasePlayer();
        this.onChunkFailed(myToken);
      });
      const fdSrc: media.AVFileDescriptor = { fd: fd, offset: 0, length: size };
      p.fdSrc = fdSrc;
    }).catch(() => {
      this.onChunkFailed(myToken);
    });
  }

  private releasePlayer(): void {
    const p = this.player;
    this.player = null;
    if (p !== null) {
      try {
        p.release().catch(() => {
        });
      } catch (e) {
        // 忽略
      }
    }
    if (this.playerFd >= 0) {
      try {
        fs.closeSync(this.playerFd);
      } catch (e) {
        // 忽略
      }
      this.playerFd = -1;
    }
  }

  private onChunkFailed(myToken: number): void {
    if (myToken !== this.token) {
      return;
    }
    this.setG('ttsLoading', false);
    this.consecutiveFail += 1;
    if (this.consecutiveFail >= 3) {
      Store.get().showToast('朗读播放失败，已改用系统朗读');
      if (this.index >= 0 && this.index < this.chunks.length) {
        this.speakSystem(this.chunks[this.index]);
      }
    } else {
      this.playFrom(this.index + 1);
    }
  }

  private finishedCurrent(myToken: number): void {
    if (myToken !== this.token) {
      return;
    }
    const next = this.index + 1;
    if (next < this.chunks.length) {
      this.playFrom(next);
    } else {
      this.finishChapter();
    }
  }

  private finishChapter(): void {
    const cb = this.onNeedNextChapter;
    const auto = Store.get().settings.ttsAutoNext;
    this.stopInternal(true);
    this.setG('ttsActive', false);
    this.setG('ttsSentence', '');
    this.setG('ttsLoading', false);
    if (auto && cb !== null) {
      cb();
    }
  }

  private stopInternal(clear: boolean): void {
    this.token += 1;
    this.releasePlayer();
    if (this.sysEngine !== null && this.sysReqId.length > 0) {
      try {
        this.sysEngine.stop();
      } catch (e) {
        // 忽略
      }
    }
    this.sysReqId = '';
    this.setG('ttsLoading', false);
    this.setG('ttsPaused', false);
    this.pausedFlag = false;
    if (clear) {
      this.chunks = [];
      this.index = 0;
      this.prefetched.clear();
      this.prefetching.clear();
      this.consecutiveFail = 0;
    }
  }

  // MARK: - 系统离线朗读（CoreSpeechKit）

  private ensureSystemEngine(): Promise<textToSpeech.TextToSpeechEngine | null> {
    if (this.sysEngine !== null) {
      return Promise.resolve(this.sysEngine);
    }
    if (this.sysEngineInit !== null) {
      return this.sysEngineInit;
    }
    const params: textToSpeech.CreateEngineParams = {
      language: 'zh-CN',
      person: 0,
      online: 1,
      extraParams: {
        'style': 'interaction-broadcast',
        'locate': 'CN',
        'name': 'onebook-tts'
      }
    };
    this.sysEngineInit = textToSpeech.createEngine(params).then((eng: textToSpeech.TextToSpeechEngine) => {
      eng.setListener({
        onStart: (utteranceId: string, wordId: number) => {
        },
        onComplete: (utteranceId: string, wordId: number) => {
          if (utteranceId === this.sysReqId) {
            this.sysReqId = '';
            this.finishedCurrent(this.token);
          }
        },
        onStop: (utteranceId: string) => {
        },
        onData: (utteranceId: string, audioData: ArrayBuffer) => {
        },
        onError: (utteranceId: string, errorCode: number, errorMessage: string) => {
          if (utteranceId === this.sysReqId) {
            this.sysReqId = '';
            this.onChunkFailed(this.token);
          }
        }
      });
      this.sysEngine = eng;
      this.sysEngineInit = null;
      return eng;
    }).catch(() => {
      this.sysEngineInit = null;
      return null;
    });
    return this.sysEngineInit;
  }

  private speakSystem(text: string): void {
    this.releasePlayer();
    this.setG('ttsActive', true);
    this.setG('ttsLoading', false);
    this.pausedFlag = false;
    this.setG('ttsPaused', false);
    this.ensureSystemEngine().then((engine: textToSpeech.TextToSpeechEngine | null) => {
      if (engine === null) {
        Store.get().showToast('系统朗读不可用，请切换在线朗读引擎');
        this.stopInternal(true);
        this.setG('ttsActive', false);
        return;
      }
      if (this.pausedFlag) {
        return;
      }
      this.seq += 1;
      const rid = 'ob' + Date.now() + '_' + this.seq;
      this.sysReqId = rid;
      const rate = clampValue(Store.get().settings.ttsRate, 0.5, 2.0);
      const params: textToSpeech.SpeakParams = {
        requestId: rid,
        extraParams: {
          'queueMode': 0,
          'speed': rate,
          'volume': 2,
          'pitch': 1,
          'languageContext': 'zh-CN',
          'audioType': 'pcm',
          'playType': 1
        }
      };
      try {
        engine.speak(text, params);
      } catch (e) {
        Store.get().showToast('系统朗读调用失败');
      }
    }).catch(() => {
      Store.get().showToast('系统朗读不可用，请切换在线朗读引擎');
      this.stopInternal(true);
      this.setG('ttsActive', false);
    });
  }
}
