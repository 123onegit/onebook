// 我的：书源管理入口 / 阅读与朗读默认设置 / 备份与恢复（JSON 文本或文件）/ 检查更新 / 关于

import { common } from '@kit.AbilityKit';
import { Store } from '../model/Store';
import { UpdateInfo } from '../model/Models';
import { TTSVoices, TTSVoice } from '../tts/TtsVoices';
import {
  AppDialog,
  COLOR_BRAND,
  COLOR_BRAND_SOFT,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_OK,
  COLOR_SUB,
  COLOR_TEXT,
  alphaColor
} from './Widgets';
import { errorText } from '../common/Util';

function compareVersion(a: string, b: string): number {
  const pa = a.split('.');
  const pb = b.split('.');
  const n = Math.max(pa.length, pb.length);
  for (let i = 0; i < n; i++) {
    const x = i < pa.length ? (parseInt(pa[i], 10) || 0) : 0;
    const y = i < pb.length ? (parseInt(pb[i], 10) || 0) : 0;
    if (x !== y) {
      return x > y ? 1 : -1;
    }
  }
  return 0;
}

@Component
struct OptionChip {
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
export struct MinePage {
  @State sourcesCount: number = 0;
  @State fontSize: number = 19;
  @State ttsEngine: string = 'edge';
  @State ttsVoice: string = '晓晓 温柔';
  @State ttsAutoNext: boolean = true;
  @State checking: boolean = false;

  @State dlgVisible: boolean = false;
  @State dlgTitle: string = '';
  @State dlgMsg: string = '';
  @State dlgCancel: string = '';
  @State dlgOk: string = '好';
  @State dlgUpdate: boolean = false;
  private updatePage: string = '';

  @State showImport: boolean = false;
  @State importText: string = '';
  @State showVoice: boolean = false;

  private listener: () => void = () => {
  };

  aboutToAppear(): void {
    const st = Store.get();
    this.sourcesCount = st.sources.length;
    this.fontSize = st.settings.fontSize;
    this.ttsEngine = st.settings.ttsEngine;
    this.ttsVoice = st.settings.ttsVoice;
    this.ttsAutoNext = st.settings.ttsAutoNext;
    this.listener = () => {
      this.sourcesCount = Store.get().sources.length;
    };
    Store.get().addListener(this.listener);
  }

  aboutToDisappear(): void {
    Store.get().removeListener(this.listener);
  }

  // MARK: - 操作

  private showInfo(title: string, msg: string): void {
    this.dlgTitle = title;
    this.dlgMsg = msg;
    this.dlgCancel = '';
    this.dlgOk = '好';
    this.dlgUpdate = false;
    this.dlgVisible = true;
  }

  private onDlgOk(): void {
    const isUpdate = this.dlgUpdate;
    const page = this.updatePage;
    this.dlgVisible = false;
    if (isUpdate) {
      this.openLink(page);
    }
  }

  private openLink(url: string): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      ctx.openLink(url).catch(() => {
        Store.get().showToast('无法打开链接：' + url);
      });
    } catch (e) {
      Store.get().showToast('无法打开链接：' + url);
    }
  }

  private setEngine(e: string): void {
    const st = Store.get();
    st.settings.ttsEngine = e;
    if (e !== 'system') {
      const list = TTSVoices.voices(e);
      let has = false;
      for (let i = 0; i < list.length; i++) {
        if (list[i].name === st.settings.ttsVoice) {
          has = true;
        }
      }
      if (!has) {
        st.settings.ttsVoice = TTSVoices.defaultVoiceName(e);
      }
    }
    st.saveSettings();
    this.ttsEngine = st.settings.ttsEngine;
    this.ttsVoice = st.settings.ttsVoice;
  }

  private exportBackup(): void {
    const p = Store.get().exportBackupFile();
    this.showInfo('导出成功', '备份文件已保存到：\n' + p);
  }

  private submitImport(): void {
    const text = this.importText.trim();
    if (text.length === 0) {
      return;
    }
    const msg = Store.get().importBackupText(text);
    this.showImport = false;
    this.importText = '';
    this.showInfo('导入备份', msg);
  }

  private checkUpdate(): void {
    if (this.checking) {
      return;
    }
    this.checking = true;
    Store.get().checkUpdate().then((info: UpdateInfo | null) => {
      this.checking = false;
      if (info === null) {
        this.showInfo('提示', '检查更新失败，请检查网络后重试');
        return;
      }
      if (compareVersion(info.latest, Store.get().appVersion) > 0) {
        let msg = '最新版本：v' + info.latest;
        if (info.releasedAt !== undefined) {
          msg += '\n发布日期：' + info.releasedAt;
        }
        if (info.notes !== undefined) {
          for (let i = 0; i < info.notes.length && i < 4; i++) {
            msg += '\n' + info.notes[i];
          }
        }
        msg += '\n请前往官网下载页获取鸿蒙版安装包（.hap）。';
        this.updatePage = (info.page !== undefined && info.page.length > 0) ? info.page : 'https://onebookreader.click/download.html';
        this.dlgTitle = '发现新版本';
        this.dlgMsg = msg;
        this.dlgCancel = '稍后';
        this.dlgOk = '前往官网下载';
        this.dlgUpdate = true;
        this.dlgVisible = true;
      } else {
        this.showInfo('提示', '当前已是最新版本 v' + Store.get().appVersion);
      }
    }).catch((e: Error) => {
      this.checking = false;
      this.showInfo('提示', '检查更新失败：' + errorText(e));
    });
  }

  // MARK: - 界面

  build() {
    Stack() {
      Scroll() {
        Column({ space: 16 }) {
          Text('我的')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(COLOR_TEXT)
            .width('100%')
            .margin({ top: 4 })

          // 内容
          Column({ space: 12 }) {
            Text('内容').fontSize(15).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT).width('100%')
            Row() {
              Text('书源管理').fontSize(14).fontColor(COLOR_TEXT).layoutWeight(1)
              Text(this.sourcesCount + ' 个').fontSize(13).fontColor(COLOR_FAINT)
              Text('›').fontSize(20).fontColor(COLOR_FAINT).margin({ left: 6 })
            }
            .width('100%')
            .height(44)
            .onClick(() => {
              Store.get().openSources();
            })
          }
          .width('100%')
          .padding(14)
          .backgroundColor(COLOR_CARD)
          .borderRadius(16)
          .border({ width: 0.6, color: COLOR_LINE })
          .alignItems(HorizontalAlign.Start)

          // 阅读与朗读
          Column({ space: 12 }) {
            Text('阅读与朗读').fontSize(15).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT).width('100%')

            Row({ space: 8 }) {
              Text('默认字号').fontSize(13).fontColor(COLOR_TEXT).width(68)
              Slider({ value: this.fontSize, min: 13, max: 30, step: 1, style: SliderStyle.OutSet })
                .layoutWeight(1)
                .selectedColor(COLOR_BRAND)
                .blockColor(COLOR_BRAND)
                .trackColor('#E3E7EC')
                .onChange((value: number, mode: SliderChangeMode) => {
                  this.fontSize = Math.round(value);
                  if (mode === SliderChangeMode.End || mode === SliderChangeMode.Click) {
                    Store.get().settings.fontSize = this.fontSize;
                    Store.get().saveSettings();
                  }
                })
              Text('' + Math.round(this.fontSize)).fontSize(13).fontColor(COLOR_SUB).width(26).textAlign(TextAlign.End)
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)

            Column({ space: 8 }) {
              Text('朗读引擎').fontSize(13).fontColor(COLOR_TEXT).width('100%')
              Row({ space: 8 }) {
                OptionChip({
                  label: 'Edge 在线',
                  active: this.ttsEngine === 'edge',
                  onTap: () => {
                    this.setEngine('edge');
                  }
                })
                OptionChip({
                  label: '思必驰 在线',
                  active: this.ttsEngine === 'sibichi',
                  onTap: () => {
                    this.setEngine('sibichi');
                  }
                })
                OptionChip({
                  label: '系统离线',
                  active: this.ttsEngine === 'system',
                  onTap: () => {
                    this.setEngine('system');
                  }
                })
              }
              .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            if (this.ttsEngine !== 'system') {
              Row() {
                Text('朗读音色').fontSize(13).fontColor(COLOR_TEXT).layoutWeight(1)
                Text(this.ttsVoice)
                  .fontSize(13)
                  .fontColor(COLOR_BRAND)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .constraintSize({ maxWidth: 170 })
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .backgroundColor(COLOR_BRAND_SOFT)
                  .borderRadius(12)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.showVoice = true;
              })
            }

            Row() {
              Text('读完本章自动续读下一章').fontSize(13).fontColor(COLOR_TEXT).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.ttsAutoNext })
                .selectedColor(COLOR_BRAND)
                .onChange((isOn: boolean) => {
                  this.ttsAutoNext = isOn;
                  Store.get().settings.ttsAutoNext = isOn;
                  Store.get().saveSettings();
                })
            }
            .width('100%')
            .alignItems(VerticalAlign.Center)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(COLOR_CARD)
          .borderRadius(16)
          .border({ width: 0.6, color: COLOR_LINE })
          .alignItems(HorizontalAlign.Start)

          // 备份与恢复
          Column({ space: 12 }) {
            Text('备份与恢复').fontSize(15).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT).width('100%')
            Row({ space: 12 }) {
              Button('导出备份（JSON）', { type: ButtonType.Normal })
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_BRAND)
                .backgroundColor(alphaColor(COLOR_BRAND, '1A'))
                .borderRadius(12)
                .height(40)
                .layoutWeight(1)
                .onClick(() => {
                  this.exportBackup();
                })
              Button('导入备份', { type: ButtonType.Normal })
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT)
                .backgroundColor('#F1F4F8')
                .borderRadius(12)
                .height(40)
                .layoutWeight(1)
                .onClick(() => {
                  this.importText = '';
                  this.showImport = true;
                })
            }
            .width('100%')
            Text('导出会把书架、书源与设置写入应用文件目录；导入时粘贴之前导出的 JSON 文本即可恢复（不覆盖当前设置）。')
              .fontSize(11)
              .fontColor(COLOR_FAINT)
              .lineHeight(16)
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(COLOR_CARD)
          .borderRadius(16)
          .border({ width: 0.6, color: COLOR_LINE })
          .alignItems(HorizontalAlign.Start)

          // 关于与更新
          Column({ space: 12 }) {
            Text('关于与更新').fontSize(15).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT).width('100%')
            Row() {
              Text('检查更新').fontSize(14).fontColor(COLOR_TEXT).layoutWeight(1)
              if (this.checking) {
                Text('检查中…').fontSize(12).fontColor(COLOR_FAINT)
              } else {
                Text('›').fontSize(20).fontColor(COLOR_FAINT)
              }
            }
            .width('100%')
            .height(36)
            .onClick(() => {
              this.checkUpdate();
            })

            Row() {
              Text('当前版本').fontSize(14).fontColor(COLOR_TEXT).layoutWeight(1)
              Text('v' + Store.get().appVersion + '（' + Store.get().buildNumber + '）').fontSize(13).fontColor(COLOR_SUB)
            }
            .width('100%')

            Row({ space: 16 }) {
              Text('访问官网')
                .fontSize(13)
                .fontColor(COLOR_BRAND)
                .onClick(() => {
                  this.openLink('https://onebookreader.click');
                })
              Text('开源仓库')
                .fontSize(13)
                .fontColor(COLOR_BRAND)
                .onClick(() => {
                  this.openLink('https://github.com/123onegit/onebook');
                })
            }
            .width('100%')

            Column({ space: 4 }) {
              Text('ONEBOOK · 一书阅读器').fontSize(14).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT).width('100%')
              Text('现代化简约电子书阅读器 · 丰富的插件功能。无账号、无广告、无遥测。安装包不内置任何书源。')
                .fontSize(12)
                .fontColor(COLOR_SUB)
                .lineHeight(18)
                .width('100%')
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .padding(14)
          .backgroundColor(COLOR_CARD)
          .borderRadius(16)
          .border({ width: 0.6, color: COLOR_LINE })
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 18, bottom: 28 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      // 音色选择弹层
      if (this.showVoice) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#59000000')
            .onClick(() => {
              this.showVoice = false;
            })
          Column() {
            Row() {
              Text('选择音色（' + TTSVoices.engineName(this.ttsEngine) + '）')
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
                  this.showVoice = false;
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 8 })

            List({ space: 2 }) {
              ForEach(TTSVoices.voices(this.ttsEngine), (v: TTSVoice) => {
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
                  .height(42)
                  .padding({ left: 12, right: 12 })
                  .backgroundColor(v.name === this.ttsVoice ? COLOR_BRAND_SOFT : '#00000000')
                  .borderRadius(8)
                  .onClick(() => {
                    Store.get().settings.ttsVoice = v.name;
                    Store.get().saveSettings();
                    this.ttsVoice = v.name;
                    this.showVoice = false;
                  })
                }
              }, (v: TTSVoice) => v.id)
            }
            .layoutWeight(1)
            .scrollBar(BarState.Auto)
            .padding({ left: 8, right: 8, bottom: 12 })
          }
          .width('100%')
          .height('76%')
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

      // 导入备份弹层
      if (this.showImport) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#6B000000')
            .onClick(() => {
              this.showImport = false;
            })
          Column({ space: 12 }) {
            Row() {
              Text('导入备份').fontSize(17).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
              Blank()
              Text('取消')
                .fontSize(13)
                .fontColor(COLOR_SUB)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor('#F1F4F8')
                .borderRadius(14)
                .onClick(() => {
                  this.showImport = false;
                })
            }
            .width('100%')

            TextArea({ text: this.importText, placeholder: '粘贴之前导出的备份 JSON 文本' })
              .fontSize(13)
              .fontColor(COLOR_TEXT)
              .placeholderColor(COLOR_FAINT)
              .height(180)
              .width('100%')
              .backgroundColor('#F7F8FA')
              .borderRadius(10)
              .padding(10)
              .onChange((v: string) => {
                this.importText = v;
              })

            Button('恢复书架与书源', { type: ButtonType.Normal })
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(this.importText.trim().length === 0 ? COLOR_FAINT : COLOR_BRAND)
              .borderRadius(14)
              .height(44)
              .width('100%')
              .enabled(this.importText.trim().length > 0)
              .onClick(() => {
                this.submitImport();
              })
          }
          .width('90%')
          .constraintSize({ maxWidth: 460 })
          .padding(20)
          .backgroundColor('#FFFFFF')
          .borderRadius(20)
          .alignItems(HorizontalAlign.Start)
          .onClick(() => {
            // 吞掉卡片内点击
          })
        }
        .width('100%')
        .height('100%')
      }

      // 统一风格弹窗
      if (this.dlgVisible) {
        AppDialog({
          title: this.dlgTitle,
          message: this.dlgMsg,
          cancelText: this.dlgCancel,
          okText: this.dlgOk,
          onCancel: () => {
            this.dlgVisible = false;
          },
          onOk: () => {
            this.onDlgOk();
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F4F5F7')
  }
}
