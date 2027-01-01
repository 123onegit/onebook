// 阅读器（全屏覆盖层）：5 套主题 / 字号行距字体 / 目录 / 全局朗读（段落切句、自动续章）/ 阅读设置

import { Store } from '../model/Store';
import { Book, BookSource, Chapter, emptyBook } from '../model/Models';
import { SourceEngine } from '../engine/SourceEngine';
import { TtsPlayer } from '../tts/TtsPlayer';
import { TTSVoices, TTSVoice } from '../tts/TtsVoices';
import { ReadingTheme, READING_THEMES, themeOf } from '../common/Theme';
import { clampValue, errorText } from '../common/Util';
import {
  alphaColor,
  COLOR_BRAND,
  COLOR_BRAND_SOFT,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_SUB,
  COLOR_TEXT,
  LoadingRow
} from './Widgets';

@Component
struct BarBtn {
  @Prop label: string = '';
  @Prop disabled: boolean = false;
  @Prop highlight: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Column() {
      Text(this.label)
        .fontSize(13)
        .fontWeight(this.highlight ? FontWeight.Bold : FontWeight.Medium)
        .fontColor(this.highlight ? COLOR_BRAND : '#39414C')
    }
    .layoutWeight(1)
    .height(46)
    .justifyContent(FlexAlign.Center)
    .opacity(this.disabled ? 0.35 : 1)
    .onClick(() => {
      if (!this.disabled) {
        this.onTap();
      }
    })
  }
}

@Component
struct EngineChip {
  @Prop label: string = '';
  @Prop active: boolean = false;
  onTap: () => void = () => {
  };

  build() {
    Text(this.label)
      .fontSize(13)
      .fontWeight(this.active ? FontWeight.Medium : FontWeight.Regular)
      .fontColor(this.active ? '#FFFFFF' : COLOR_TEXT)
      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
      .backgroundColor(this.active ? COLOR_BRAND : '#F1F4F8')
      .borderRadius(16)
      .onClick(() => {
        this.onTap();
      })
  }
}

@Component
export struct ReaderPage {
  bookId: string = '';
  @StorageProp('ttsActive') ttsActive: boolean = false;
  @StorageProp('ttsLoading') ttsLoading: boolean = false;
  @StorageProp('ttsPaused') ttsPaused: boolean = false;
  @StorageProp('ttsSentence') ttsSentence: string = '';

  @State chapterIndex: number = 0;
  @State chapterTitle: string = '';
  @State text: string = '';
  @State loading: boolean = true;
  @State errorMsg: string = '';
  @State showSettings: boolean = false;
  @State showCatalog: boolean = false;
  @State showVoicePicker: boolean = false;
  @State contentHeight: number = 1;
  @State viewportHeight: number = 600;
  // 阅读设置本地副本（保证界面即时刷新）
  @State fontSize: number = 19;
  @State lineSpacing: number = 8;
  @State themeIdx: number = 0;
  @State fontFamily: number = 0;
  @State ttsEngine: string = 'edge';
  @State ttsVoice: string = '晓晓 温柔';
  @State ttsRate: number = 1.0;
  @State ttsAutoNext: boolean = true;
  @State progressTick: number = 0;

  private scroller: Scroller = new Scroller();
  private loadSeq: number = 0;

  aboutToAppear(): void {
    this.loadSettings();
    const b = Store.get().book(this.bookId);
    if (b !== null && b.chapters.length > 0) {
      const i = clampValue(b.chapterIndex, 0, b.chapters.length - 1);
      this.loadChapter(i, false);
    } else {
      this.loading = false;
      this.errorMsg = '这本书还没有加载到目录';
    }
  }

  aboutToDisappear(): void {
    this.saveProgress();
    TtsPlayer.get().onNeedNextChapter = null;
  }

  // MARK: - 设置同步

  private loadSettings(): void {
    const s = Store.get().settings;
    this.fontSize = s.fontSize;
    this.lineSpacing = s.lineSpacing;
    this.themeIdx = s.themeIndex;
    this.fontFamily = s.fontFamily;
    this.ttsEngine = s.ttsEngine;
    this.ttsVoice = s.ttsVoice;
    this.ttsRate = s.ttsRate;
    this.ttsAutoNext = s.ttsAutoNext;
  }

  private persistSettings(): void {
    const s = Store.get().settings;
    s.fontSize = this.fontSize;
    s.lineSpacing = this.lineSpacing;
    s.themeIndex = this.themeIdx;
    s.fontFamily = this.fontFamily;
    s.ttsEngine = this.ttsEngine;
    s.ttsVoice = this.ttsVoice;
    s.ttsRate = this.ttsRate;
    s.ttsAutoNext = this.ttsAutoNext;
    Store.get().saveSettings();
  }

  private theme(): ReadingTheme {
    return themeOf(this.themeIdx);
  }

  private fontFamilyName(): string {
    if (this.fontFamily === 1) {
      return 'serif';
    }
    if (this.fontFamily === 2) {
      return 'monospace';
    }
    return 'sans-serif';
  }

  private book(): Book | null {
    return Store.get().book(this.bookId);
  }

  private chapters(): Chapter[] {
    const b = this.book();
    return b === null ? [] : b.chapters;
  }

  private chapterCount(): number {
    return this.chapters().length;
  }

  private nextTitle(): string {
    const chs = this.chapters();
    if (this.chapterIndex + 1 < chs.length) {
      return chs[this.chapterIndex + 1].title;
    }
    return '';
  }

  // MARK: - 阅读逻辑

  private scrollFraction(): number {
    let off = 0;
    try {
      off = this.scroller.currentOffset().yOffset;
    } catch (e) {
      off = 0;
    }
    const viewport = Math.max(200, this.viewportHeight - 180);
    const scrollable = Math.max(1, this.contentHeight - viewport);
    return clampValue(off / scrollable, 0, 0.98);
  }

  private progressValue(): number {
    const total = this.chapterCount();
    if (total === 0) {
      return 0;
    }
    const v = (this.chapterIndex + this.scrollFraction()) / total;
    return Math.min(1, v);
  }

  private progressPercent(): number {
    // progressTick 仅用于触发重算
    return Math.floor(this.progressValue() * 100 + this.progressTick * 0);
  }

  private saveProgress(): void {
    if (this.text.length === 0) {
      return;
    }
    const frac = this.scrollFraction();
    Store.get().updateProgress(this.bookId, this.chapterIndex, Math.floor(this.text.length * frac));
  }

  private loadChapter(idx: number, fromTTS: boolean): void {
    const st = Store.get();
    const b = st.book(this.bookId);
    if (b === null || b.chapters.length === 0) {
      return;
    }
    const i = clampValue(idx, 0, b.chapters.length - 1);
    this.chapterIndex = i;
    const ch = b.chapters[i];
    this.chapterTitle = ch.title;
    this.loading = true;
    this.errorMsg = '';
    let src: BookSource | null = null;
    for (let k = 0; k < st.sources.length; k++) {
      if (st.sources[k].url === b.sourceUrl) {
        src = st.sources[k];
        break;
      }
    }
    if (src === null) {
      this.loading = false;
      this.errorMsg = '找不到这本书对应的书源，请回到书架重新添加';
      return;
    }
    this.loadSeq += 1;
    const seq = this.loadSeq;
    const bookUrl = b.bookUrl;
    SourceEngine.content(src, ch, bookUrl).then((t: string) => {
      if (seq !== this.loadSeq || this.chapterIndex !== i) {
        return;
      }
      this.text = t;
      this.loading = false;
      this.errorMsg = '';
      this.scroller.scrollEdge(Edge.Top);
      st.updateProgress(this.bookId, i, 0);
      if (fromTTS) {
        this.startTTS();
      }
    }).catch((e: Error) => {
      if (seq !== this.loadSeq || this.chapterIndex !== i) {
        return;
      }
      this.loading = false;
      this.text = '';
      this.errorMsg = errorText(e);
    });
  }

  private jumpTo(idx: number): void {
    if (idx < 0 || idx >= this.chapterCount()) {
      return;
    }
    if (TtsPlayer.get().isActive()) {
      TtsPlayer.get().stop();
    }
    this.loadChapter(idx, false);
  }

  private startTTS(): void {
    if (this.text.length === 0) {
      return;
    }
    const st = Store.get();
    TtsPlayer.get().onNeedNextChapter = () => {
      const b = st.book(this.bookId);
      if (b === null) {
        return;
      }
      const next = this.chapterIndex + 1;
      if (next < b.chapters.length) {
        this.loadChapter(next, true);
      }
    };
    TtsPlayer.get().start(this.text, this.chapterTitle);
  }

  private toggleTTS(): void {
    if (TtsPlayer.get().isActive()) {
      TtsPlayer.get().stop();
    } else {
      this.startTTS();
    }
  }

  private closeReader(): void {
    this.saveProgress();
    Store.get().closeReader();
  }

  private setEngine(e: string): void {
    this.ttsEngine = e;
    if (e !== 'system') {
      const list = TTSVoices.voices(e);
      let has = false;
      for (let i = 0; i < list.length; i++) {
        if (list[i].name === this.ttsVoice) {
          has = true;
        }
      }
      if (!has) {
        this.ttsVoice = TTSVoices.defaultVoiceName(e);
      }
    }
    this.persistSettings();
  }

  private voices(): TTSVoice[] {
    return TTSVoices.voices(this.ttsEngine);
  }

  // MARK: - 界面

  build() {
    Stack() {
      // 背景
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.theme().bg)

      // 正文区
      Column() {
        if (this.chapterCount() === 0) {
          Column({ space: 12 }) {
            Text('这本书还没有加载到目录')
              .fontSize(15)
              .fontColor(alphaColor(this.theme().fg, 'CC'))
            Text('返回')
              .fontSize(14)
              .fontColor(this.theme().fg)
              .padding({ left: 22, right: 22, top: 9, bottom: 9 })
              .backgroundColor(alphaColor(this.theme().fg, '1F'))
              .borderRadius(18)
              .onClick(() => {
                this.closeReader();
              })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.loading && this.text.length === 0) {
          Column({ space: 12 }) {
            LoadingProgress().width(30).height(30).color(this.theme().fg)
            Text('正在加载章节…').fontSize(13).fontColor(alphaColor(this.theme().fg, '99'))
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.errorMsg.length > 0 && this.text.length === 0) {
          Column({ space: 14 }) {
            Text('加载失败').fontSize(17).fontWeight(FontWeight.Medium).fontColor(this.theme().fg)
            Text(this.errorMsg)
              .fontSize(14)
              .fontColor(alphaColor(this.theme().fg, 'CC'))
              .textAlign(TextAlign.Center)
              .lineHeight(21)
              .padding({ left: 34, right: 34 })
            Row({ space: 10 }) {
              Text('重试')
                .fontSize(14)
                .fontColor(this.theme().fg)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .backgroundColor(alphaColor(this.theme().fg, '1A'))
                .borderRadius(18)
                .onClick(() => {
                  this.loadChapter(this.chapterIndex, false);
                })
              Text('上一章')
                .fontSize(14)
                .fontColor(this.theme().fg)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .backgroundColor(alphaColor(this.theme().fg, '1A'))
                .borderRadius(18)
                .onClick(() => {
                  this.jumpTo(this.chapterIndex - 1);
                })
              Text('下一章')
                .fontSize(14)
                .fontColor(this.theme().fg)
                .padding({ left: 18, right: 18, top: 9, bottom: 9 })
                .backgroundColor(alphaColor(this.theme().fg, '1A'))
                .borderRadius(18)
                .onClick(() => {
                  this.jumpTo(this.chapterIndex + 1);
                })
            }
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else {
          Scroll(this.scroller) {
            Column({ space: 14 }) {
              Text(this.chapterTitle.length > 0 ? this.chapterTitle : (this.book() !== null ? (this.book() as Book).title : ''))
                .fontSize(this.fontSize + 5)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.theme().fg)
                .width('100%')
                .margin({ top: 8 })

              Text(this.text)
                .fontSize(this.fontSize)
                .fontColor(this.theme().fg)
                .lineHeight(this.fontSize * 1.5 + this.lineSpacing)
                .fontFamily(this.fontFamilyName())
                .width('100%')
                .copyOption(CopyOptions.LocalDevice)

              // 章节底部
              Column({ space: 12 }) {
                Divider().color(alphaColor(this.theme().fg, '1F')).margin({ top: 8, bottom: 8 })
                if (this.chapterIndex + 1 < this.chapterCount()) {
                  Text('下一章 · ' + this.nextTitle())
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme().bg)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .textAlign(TextAlign.Center)
                    .width('100%')
                    .padding({ top: 13, bottom: 13, left: 12, right: 12 })
                    .backgroundColor(alphaColor(this.theme().fg, 'DB'))
                    .borderRadius(12)
                    .onClick(() => {
                      this.jumpTo(this.chapterIndex + 1);
                    })
                } else {
                  Text('已是最后一章')
                    .fontSize(13)
                    .fontColor(alphaColor(this.theme().fg, '80'))
                    .padding({ top: 8, bottom: 8 })
                }
                if (this.chapterIndex > 0) {
                  Text('上一章')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(alphaColor(this.theme().fg, 'BF'))
                    .padding({ left: 20, right: 20, top: 8, bottom: 8 })
                    .onClick(() => {
                      this.jumpTo(this.chapterIndex - 1);
                    })
                }
                Text('第 ' + (this.chapterIndex + 1) + ' / ' + this.chapterCount() + ' 章 · 全书 ' + this.progressPercent() + '%')
                  .fontSize(12)
                  .fontColor(alphaColor(this.theme().fg, '80'))
              }
              .width('100%')
              .alignItems(HorizontalAlign.Center)
            }
            .width('100%')
            .padding({ left: 22, right: 22, top: 58, bottom: 110 })
            .alignItems(HorizontalAlign.Start)
            .onAreaChange((oldValue: Area, newValue: Area) => {
              const h = Number(newValue.height);
              if (h > 0) {
                this.contentHeight = h;
                this.progressTick = (this.progressTick + 1) % 1000;
              }
            })
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .onAreaChange((oldValue: Area, newValue: Area) => {
            const h = Number(newValue.height);
            if (h > 0) {
              this.viewportHeight = h;
            }
          })
        }
      }
      .width('100%')
      .height('100%')

      // 顶栏
      Row({ space: 12 }) {
        Text('‹')
          .fontSize(28)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .width(36)
          .height(36)
          .textAlign(TextAlign.Center)
          .backgroundColor('#E6FFFFFF')
          .borderRadius(18)
          .onClick(() => {
            this.closeReader();
          })
        Column({ space: 2 }) {
          Text(this.book() !== null ? (this.book() as Book).title : '')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text('第 ' + (this.chapterIndex + 1) + '/' + Math.max(1, this.chapterCount()) + ' 章 · ' + this.progressPercent() + '%')
            .fontSize(11)
            .fontColor(COLOR_SUB)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 12, right: 16, top: 8, bottom: 8 })
      .backgroundColor('#F2F5F6F8')
      .align(Alignment.Top)

      // 底栏
      Column() {
        if (this.ttsActive) {
          Row({ space: 10 }) {
            Text('朗读')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_BRAND)
            Text(this.ttsLoading ? '合成中…' : this.ttsSentence)
              .fontSize(12)
              .fontColor(COLOR_SUB)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(this.ttsPaused ? '继续' : '暂停')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_BRAND)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor(COLOR_BRAND_SOFT)
              .borderRadius(14)
              .onClick(() => {
                TtsPlayer.get().toggle();
              })
            Text('停止')
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_SUB)
              .padding({ left: 12, right: 12, top: 6, bottom: 6 })
              .backgroundColor('#EEF0F3')
              .borderRadius(14)
              .onClick(() => {
                TtsPlayer.get().stop();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 2 })
          .alignItems(VerticalAlign.Center)
        }
        Row() {
          BarBtn({
            label: '上一章',
            disabled: this.chapterIndex <= 0,
            onTap: () => {
              this.jumpTo(this.chapterIndex - 1);
            }
          })
          BarBtn({
            label: '目录',
            onTap: () => {
              this.showSettings = false;
              this.showCatalog = true;
            }
          })
          BarBtn({
            label: this.ttsActive && !this.ttsPaused ? '暂停' : '朗读',
            disabled: this.text.length === 0,
            highlight: this.ttsActive,
            onTap: () => {
              this.toggleTTS();
            }
          })
          BarBtn({
            label: '下一章',
            disabled: this.chapterIndex + 1 >= this.chapterCount(),
            onTap: () => {
              this.jumpTo(this.chapterIndex + 1);
            }
          })
          BarBtn({
            label: '设置',
            onTap: () => {
              this.showCatalog = false;
              this.showSettings = true;
            }
          })
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 6, bottom: 10 })
      }
      .width('100%')
      .backgroundColor('#F2F5F6F8')
      .align(Alignment.Bottom)

      // 目录面板
      if (this.showCatalog) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#59000000')
            .onClick(() => {
              this.showCatalog = false;
            })
          Column() {
            Row() {
              Text('目录（' + this.chapterCount() + ' 章）')
                .fontSize(15)
                .fontWeight(FontWeight.Bold)
                .fontColor(COLOR_TEXT)
              Blank()
              Text('关闭')
                .fontSize(13)
                .fontColor(COLOR_SUB)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor('#F1F4F8')
                .borderRadius(14)
                .onClick(() => {
                  this.showCatalog = false;
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 10 })

            List({ space: 2, initialIndex: this.chapterIndex > 3 ? this.chapterIndex - 3 : 0 }) {
              ForEach(this.chapters(), (ch: Chapter) => {
                ListItem() {
                  Row({ space: 8 }) {
                    Text(ch.title)
                      .fontSize(14)
                      .fontWeight(ch.index === this.chapterIndex ? FontWeight.Medium : FontWeight.Regular)
                      .fontColor(ch.index === this.chapterIndex ? COLOR_BRAND : COLOR_TEXT)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                      .layoutWeight(1)
                    if (ch.index === this.chapterIndex) {
                      Text('当前').fontSize(11).fontColor(COLOR_BRAND)
                    }
                  }
                  .width('100%')
                  .height(40)
                  .padding({ left: 12, right: 12 })
                  .backgroundColor(ch.index === this.chapterIndex ? COLOR_BRAND_SOFT : '#00000000')
                  .borderRadius(8)
                  .onClick(() => {
                    this.showCatalog = false;
                    this.jumpTo(ch.index);
                  })
                }
              }, (ch: Chapter) => ch.index + '|' + ch.title)
            }
            .layoutWeight(1)
            .scrollBar(BarState.Auto)
            .padding({ left: 8, right: 8, bottom: 12 })

            Text('')
              .height(20)
          }
          .width('100%')
          .height('72%')
          .backgroundColor('#FFFFFF')
          .borderRadius({ topLeft: 20, topRight: 20 })
          .align(Alignment.Bottom)
          .onClick(() => {
            // 吞掉面板内点击
          })
        }
        .width('100%')
        .height('100%')
      }

      // 阅读设置面板
      if (this.showSettings) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#59000000')
            .onClick(() => {
              this.showSettings = false;
            })
          Column() {
            Row() {
              Text('阅读设置').fontSize(15).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
              Blank()
              Text('关闭')
                .fontSize(13)
                .fontColor(COLOR_SUB)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor('#F1F4F8')
                .borderRadius(14)
                .onClick(() => {
                  this.showSettings = false;
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 8 })

            Scroll() {
              Column({ space: 16 }) {
                // 主题
                Column({ space: 8 }) {
                  Text('主题').fontSize(12).fontWeight(FontWeight.Medium).fontColor(COLOR_FAINT).width('100%')
                  Row({ space: 10 }) {
                    ForEach(READING_THEMES, (t: ReadingTheme) => {
                      Column({ space: 5 }) {
                        Stack() {
                          Text('文').fontSize(16).fontWeight(FontWeight.Medium).fontColor(t.fg)
                        }
                        .width(44)
                        .height(44)
                        .backgroundColor(t.bg)
                        .borderRadius(10)
                        .border({
                          width: this.themeIdx === t.id ? 2 : 1,
                          color: this.themeIdx === t.id ? COLOR_BRAND : COLOR_LINE
                        })
                        Text(t.name)
                          .fontSize(11)
                          .fontColor(this.themeIdx === t.id ? COLOR_BRAND : COLOR_SUB)
                      }
                      .onClick(() => {
                        this.themeIdx = t.id;
                        this.persistSettings();
                      })
                    }, (t: ReadingTheme) => '' + t.id)
                  }
                  .width('100%')
                }
                .width('100%')

                // 字号
                Row({ space: 8 }) {
                  Text('字号').fontSize(13).fontColor(COLOR_TEXT).width(40)
                  Slider({ value: this.fontSize, min: 13, max: 30, step: 1, style: SliderStyle.OutSet })
                    .layoutWeight(1)
                    .selectedColor(COLOR_BRAND)
                    .blockColor(COLOR_BRAND)
                    .trackColor('#E3E7EC')
                    .onChange((value: number, mode: SliderChangeMode) => {
                      this.fontSize = Math.round(value);
                      if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                        this.persistSettings();
                      }
                    })
                  Text('' + Math.round(this.fontSize)).fontSize(13).fontColor(COLOR_SUB).width(28).textAlign(TextAlign.End)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                // 行距
                Row({ space: 8 }) {
                  Text('行距').fontSize(13).fontColor(COLOR_TEXT).width(40)
                  Slider({ value: this.lineSpacing, min: 2, max: 20, step: 1, style: SliderStyle.OutSet })
                    .layoutWeight(1)
                    .selectedColor(COLOR_BRAND)
                    .blockColor(COLOR_BRAND)
                    .trackColor('#E3E7EC')
                    .onChange((value: number, mode: SliderChangeMode) => {
                      this.lineSpacing = Math.round(value);
                      if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                        this.persistSettings();
                      }
                    })
                  Text('' + Math.round(this.lineSpacing)).fontSize(13).fontColor(COLOR_SUB).width(28).textAlign(TextAlign.End)
                }
                .width('100%')
                .alignItems(VerticalAlign.Center)

                // 字体
                Column({ space: 8 }) {
                  Text('字体').fontSize(12).fontWeight(FontWeight.Medium).fontColor(COLOR_FAINT).width('100%')
                  Row({ space: 8 }) {
                    EngineChip({
                      label: '系统',
                      active: this.fontFamily === 0,
                      onTap: () => {
                        this.fontFamily = 0;
                        this.persistSettings();
                      }
                    })
                    EngineChip({
                      label: '宋体（衬线）',
                      active: this.fontFamily === 1,
                      onTap: () => {
                        this.fontFamily = 1;
                        this.persistSettings();
                      }
                    })
                    EngineChip({
                      label: '楷体（等宽）',
                      active: this.fontFamily === 2,
                      onTap: () => {
                        this.fontFamily = 2;
                        this.persistSettings();
                      }
                    })
                  }
                  .width('100%')
                }
                .width('100%')

                // 朗读
                Column({ space: 10 }) {
                  Text('朗读').fontSize(12).fontWeight(FontWeight.Medium).fontColor(COLOR_FAINT).width('100%')
                  Row({ space: 8 }) {
                    EngineChip({
                      label: 'Edge 在线',
                      active: this.ttsEngine === 'edge',
                      onTap: () => {
                        this.setEngine('edge');
                      }
                    })
                    EngineChip({
                      label: '思必驰 在线',
                      active: this.ttsEngine === 'sibichi',
                      onTap: () => {
                        this.setEngine('sibichi');
                      }
                    })
                    EngineChip({
                      label: '系统离线',
                      active: this.ttsEngine === 'system',
                      onTap: () => {
                        this.setEngine('system');
                      }
                    })
                  }
                  .width('100%')

                  if (this.ttsEngine !== 'system') {
                    Row({ space: 8 }) {
                      Text('音色').fontSize(13).fontColor(COLOR_TEXT).width(40)
                      Text(this.ttsVoice + ' · ' + TTSVoices.engineName(this.ttsEngine))
                        .fontSize(13)
                        .fontColor(COLOR_BRAND)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                        .layoutWeight(1)
                        .padding({ left: 12, right: 12, top: 8, bottom: 8 })
                        .backgroundColor(COLOR_BRAND_SOFT)
                        .borderRadius(10)
                        .onClick(() => {
                          this.showVoicePicker = true;
                        })
                    }
                    .width('100%')
                    .alignItems(VerticalAlign.Center)
                  }

                  Row({ space: 8 }) {
                    Text('语速').fontSize(13).fontColor(COLOR_TEXT).width(40)
                    Slider({ value: this.ttsRate, min: 0.6, max: 1.6, step: 0.1, style: SliderStyle.OutSet })
                      .layoutWeight(1)
                      .selectedColor(COLOR_BRAND)
                      .blockColor(COLOR_BRAND)
                      .trackColor('#E3E7EC')
                      .onChange((value: number, mode: SliderChangeMode) => {
                        this.ttsRate = Math.round(value * 10) / 10;
                        if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                          this.persistSettings();
                        }
                      })
                    Text(this.ttsRate.toFixed(1) + 'x').fontSize(13).fontColor(COLOR_SUB).width(40).textAlign(TextAlign.End)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Row() {
                    Text('读完本章自动续读下一章').fontSize(13).fontColor(COLOR_TEXT).layoutWeight(1)
                    Toggle({ type: ToggleType.Switch, isOn: this.ttsAutoNext })
                      .selectedColor(COLOR_BRAND)
                      .onChange((isOn: boolean) => {
                        this.ttsAutoNext = isOn;
                        this.persistSettings();
                      })
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Center)

                  Text('提示：mili 端侧离线朗读模型仅 Android / Windows / iOS / macOS 版本内置；鸿蒙版使用 Edge / 思必驰在线朗读与系统离线朗读，在线不可用时自动降级系统朗读。')
                    .fontSize(11)
                    .fontColor(COLOR_FAINT)
                    .lineHeight(17)
                    .width('100%')
                }
                .width('100%')
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 6, bottom: 24 })
              .alignItems(HorizontalAlign.Start)
            }
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .align(Alignment.Top)
          }
          .width('100%')
          .height('78%')
          .backgroundColor('#FFFFFF')
          .borderRadius({ topLeft: 20, topRight: 20 })
          .align(Alignment.Bottom)
          .onClick(() => {
            // 吞掉面板内点击
          })

          // 音色选择子面板
          if (this.showVoicePicker) {
            Column() {
              Row() {
                Text('选择音色（' + TTSVoices.engineName(this.ttsEngine) + '）')
                  .fontSize(15)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(COLOR_TEXT)
                Blank()
                Text('返回')
                  .fontSize(13)
                  .fontColor(COLOR_BRAND)
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .backgroundColor(COLOR_BRAND_SOFT)
                  .borderRadius(14)
                  .onClick(() => {
                    this.showVoicePicker = false;
                  })
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 14, bottom: 8 })

              List({ space: 2 }) {
                ForEach(this.voices(), (v: TTSVoice) => {
                  ListItem() {
                    Row() {
                      Text(v.name)
                        .fontSize(14)
                        .fontWeight(v.name === this.ttsVoice ? FontWeight.Medium : FontWeight.Regular)
                        .fontColor(v.name === this.ttsVoice ? COLOR_BRAND : COLOR_TEXT)
                        .layoutWeight(1)
                      Text(v.group).fontSize(12).fontColor(COLOR_FAINT)
                    }
                    .width('100%')
                    .height(40)
                    .padding({ left: 12, right: 12 })
                    .backgroundColor(v.name === this.ttsVoice ? COLOR_BRAND_SOFT : '#00000000')
                    .borderRadius(8)
                    .onClick(() => {
                      this.ttsVoice = v.name;
                      this.persistSettings();
                      this.showVoicePicker = false;
                    })
                  }
                }, (v: TTSVoice) => v.id)
              }
              .layoutWeight(1)
              .scrollBar(BarState.Auto)
              .padding({ left: 8, right: 8, bottom: 12 })
            }
            .width('100%')
            .height('100%')
            .backgroundColor('#FFFFFF')
            .onClick(() => {
              // 吞掉面板内点击
            })
          }
        }
        .width('100%')
        .height('100%')
      }
    }
    .width('100%')
    .height('100%')
  }
}
