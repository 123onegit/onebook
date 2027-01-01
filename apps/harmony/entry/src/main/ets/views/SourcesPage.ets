// 书源管理（覆盖层）：列表 / 开关 / 单源检测 / 全部检测 / 清理失效 / 添加书源（地址 + 名称 + 备注，极简三项）

import { Store } from '../model/Store';
import { BookSource, emptySource } from '../model/Models';
import {
  AppDialog,
  COLOR_BRAND,
  COLOR_BRAND_SOFT,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_OK,
  COLOR_SUB,
  COLOR_TEXT,
  EmptyState,
  TagChip,
  alphaColor
} from './Widgets';
import { errorText } from '../common/Util';

@Component
struct SourceRow {
  @Prop source: BookSource = emptySource();
  onToggle: (url: string, on: boolean) => void = () => {
  };
  onCheck: (s: BookSource) => void = () => {
  };
  onDelete: (s: BookSource) => void = () => {
  };

  build() {
    Column({ space: 6 }) {
      Row({ space: 8 }) {
        Text(this.source.name)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '45%' })

        if (this.source.health === 'ok') {
          TagChip({ text: '正常', color: COLOR_OK })
        } else if (this.source.health === 'fail') {
          TagChip({ text: '失败', color: COLOR_DANGER })
        } else if (this.source.health === 'checking') {
          TagChip({ text: '检测中', color: COLOR_SUB })
        } else {
          TagChip({ text: '未检测', color: COLOR_FAINT })
        }

        Blank()

        Text('检测')
          .fontSize(12)
          .fontColor(COLOR_BRAND)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(COLOR_BRAND_SOFT)
          .borderRadius(12)
          .onClick(() => {
            this.onCheck(this.source);
          })

        Text('删除')
          .fontSize(12)
          .fontColor(COLOR_DANGER)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor(alphaColor(COLOR_DANGER, '1A'))
          .borderRadius(12)
          .onClick(() => {
            this.onDelete(this.source);
          })

        Toggle({ type: ToggleType.Switch, isOn: this.source.enabled })
          .selectedColor(COLOR_BRAND)
          .onChange((isOn: boolean) => {
            this.onToggle(this.source.url, isOn);
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)

      Text(this.source.url)
        .fontSize(11)
        .fontColor(COLOR_FAINT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      Row({ space: 6 }) {
        if (this.source.group.length > 0) {
          TagChip({ text: this.source.group, color: COLOR_SUB })
        }
        if (this.source.comment.length > 0) {
          Text(this.source.comment)
            .fontSize(11)
            .fontColor(COLOR_SUB)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        if (this.source.health === 'fail') {
          Text(this.source.healthMsg)
            .fontSize(11)
            .fontColor(COLOR_DANGER)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        } else if (this.source.health === 'ok' && this.source.healthMsg.length > 0) {
          Text(this.source.healthMsg)
            .fontSize(11)
            .fontColor(COLOR_OK)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(COLOR_CARD)
    .borderRadius(14)
    .border({ width: 0.6, color: COLOR_LINE })
  }
}

@Component
export struct SourcesPage {
  @State sources: BookSource[] = [];
  @State enabledCount: number = 0;
  @State showAdd: boolean = false;
  @State address: string = '';
  @State name: string = '';
  @State note: string = '';
  @State busy: boolean = false;
  @State message: string = '';
  @State msgOk: boolean = false;
  @State deleteUrl: string = '';
  @State deleteName: string = '';
  private listener: () => void = () => {
  };

  aboutToAppear(): void {
    this.reload();
    this.listener = () => {
      this.reload();
    };
    Store.get().addListener(this.listener);
  }

  aboutToDisappear(): void {
    Store.get().removeListener(this.listener);
  }

  private reload(): void {
    const st = Store.get();
    this.sources = st.sources.slice();
    let n = 0;
    for (let i = 0; i < this.sources.length; i++) {
      if (this.sources[i].enabled) {
        n++;
      }
    }
    this.enabledCount = n;
  }

  private submit(): void {
    const addr = this.address.trim();
    if (addr.length === 0 || this.busy) {
      return;
    }
    this.busy = true;
    this.message = '';
    Store.get().importSources(addr, this.name.trim(), this.note.trim()).then((msg: string) => {
      this.busy = false;
      this.msgOk = msg.indexOf('已添加') >= 0 || msg.indexOf('已更新') >= 0;
      this.message = msg;
      if (this.msgOk) {
        Store.get().showToast(msg);
        this.address = '';
        this.name = '';
        this.note = '';
        setTimeout(() => {
          this.showAdd = false;
          this.message = '';
        }, 700);
      }
    }).catch((e: Error) => {
      this.busy = false;
      this.msgOk = false;
      this.message = '导入失败：' + errorText(e);
    });
  }

  build() {
    Stack() {
      Column() {
        // 顶栏
        Row({ space: 10 }) {
          Text('‹')
            .fontSize(28)
            .fontWeight(FontWeight.Medium)
            .fontColor(COLOR_TEXT)
            .width(36)
            .height(36)
            .textAlign(TextAlign.Center)
            .onClick(() => {
              Store.get().closeSources();
            })
          Text('书源管理').fontSize(18).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
          Blank()
          Text('添加书源')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .backgroundColor(COLOR_BRAND)
            .borderRadius(16)
            .onClick(() => {
              this.message = '';
              this.showAdd = true;
            })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 8, right: 16, top: 10, bottom: 6 })

        Text('共 ' + this.sources.length + ' 个书源 · 已启用 ' + this.enabledCount + ' 个')
          .fontSize(12)
          .fontColor(COLOR_FAINT)
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })

        if (this.sources.length === 0) {
          EmptyState({
            glyph: '源',
            title: '还没有书源',
            message: '添加 Legado 格式书源：填写书源地址（单个书源 JSON 或订阅链接）或直接粘贴 JSON。安装包不内置任何书源。',
            actionTitle: '添加书源',
            onAction: () => {
              this.message = '';
              this.showAdd = true;
            }
          })
        } else {
          Scroll() {
            Column({ space: 10 }) {
              ForEach(this.sources, (s: BookSource) => {
                SourceRow({
                  source: s,
                  onToggle: (url: string, on: boolean) => {
                    Store.get().setSourceEnabled(url, on);
                  },
                  onCheck: (x: BookSource) => {
                    Store.get().startChecks([x.url]);
                    Store.get().showToast('已开始检测「' + x.name + '」…');
                  },
                  onDelete: (x: BookSource) => {
                    this.deleteUrl = x.url;
                    this.deleteName = x.name;
                  }
                })
              }, (s: BookSource) => s.url + '|' + s.health + '|' + (s.enabled ? '1' : '0') + '|' + s.name + '|' + s.healthMsg)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 4, bottom: 16 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)

          // 底部操作条
          Column({ space: 8 }) {
            Text('开启的书源越多，书城与搜索越慢；检测失败的书源会标红，可一键清理。')
              .fontSize(11)
              .fontColor(COLOR_FAINT)
              .width('100%')
            Row({ space: 12 }) {
              Button('全部检测', { type: ButtonType.Normal })
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_BRAND)
                .backgroundColor(alphaColor(COLOR_BRAND, '1A'))
                .borderRadius(12)
                .height(42)
                .layoutWeight(1)
                .onClick(() => {
                  Store.get().startChecks(null);
                  Store.get().showToast('已开始检测全部书源…');
                })
              Button('清理失效', { type: ButtonType.Normal })
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_DANGER)
                .backgroundColor(alphaColor(COLOR_DANGER, '1A'))
                .borderRadius(12)
                .height(42)
                .layoutWeight(1)
                .onClick(() => {
                  const n = Store.get().cleanFailedSources();
                  Store.get().showToast(n > 0 ? '已清理 ' + n + ' 个失效书源' : '没有失效书源');
                })
            }
            .width('100%')
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 10, bottom: 12 })
          .backgroundColor('#F7F8FA')
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#F4F5F7')

      // 删除确认
      if (this.deleteUrl.length > 0) {
        AppDialog({
          title: '删除书源',
          message: '确定删除书源「' + this.deleteName + '」吗？',
          cancelText: '取消',
          okText: '删除',
          danger: true,
          onCancel: () => {
            this.deleteUrl = '';
            this.deleteName = '';
          },
          onOk: () => {
            const url = this.deleteUrl;
            this.deleteUrl = '';
            this.deleteName = '';
            Store.get().removeSource(url);
          }
        })
      }

      // 添加书源（居中表单弹层）
      if (this.showAdd) {
        Stack() {
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor('#6B000000')
            .onClick(() => {
              if (!this.busy) {
                this.showAdd = false;
              }
            })

          Column({ space: 12 }) {
            Row() {
              Text('添加书源').fontSize(17).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
              Blank()
              Text('取消')
                .fontSize(13)
                .fontColor(COLOR_SUB)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .backgroundColor('#F1F4F8')
                .borderRadius(14)
                .onClick(() => {
                  if (!this.busy) {
                    this.showAdd = false;
                  }
                })
            }
            .width('100%')

            Text('地址（必填）').fontSize(12).fontWeight(FontWeight.Medium).fontColor(COLOR_FAINT).width('100%')
            TextArea({ text: this.address, placeholder: '书源地址 / 粘贴书源 JSON（必填）' })
              .fontSize(13)
              .fontColor(COLOR_TEXT)
              .placeholderColor(COLOR_FAINT)
              .height(130)
              .width('100%')
              .backgroundColor('#F7F8FA')
              .borderRadius(10)
              .padding(10)
              .onChange((v: string) => {
                this.address = v;
              })
            Text('可以填单个书源 JSON 的网址、订阅链接（JSON 数组），或直接把 Legado 书源 JSON 粘贴进来。')
              .fontSize(11)
              .fontColor(COLOR_FAINT)
              .lineHeight(16)
              .width('100%')

            TextInput({ text: this.name, placeholder: '名称（选填，仅单个书源生效）' })
              .fontSize(13)
              .fontColor(COLOR_TEXT)
              .placeholderColor(COLOR_FAINT)
              .height(42)
              .width('100%')
              .backgroundColor('#F7F8FA')
              .borderRadius(10)
              .onChange((v: string) => {
                this.name = v;
              })

            TextInput({ text: this.note, placeholder: '备注（选填，例如：备用、速度快）' })
              .fontSize(13)
              .fontColor(COLOR_TEXT)
              .placeholderColor(COLOR_FAINT)
              .height(42)
              .width('100%')
              .backgroundColor('#F7F8FA')
              .borderRadius(10)
              .onChange((v: string) => {
                this.note = v;
              })

            if (this.message.length > 0) {
              Text(this.message)
                .fontSize(13)
                .fontColor(this.msgOk ? COLOR_OK : COLOR_DANGER)
                .width('100%')
            }

            Row({ space: 10 }) {
              Button('取消', { type: ButtonType.Normal })
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#3A4A5A')
                .backgroundColor('#F1F4F8')
                .borderRadius(14)
                .height(44)
                .layoutWeight(1)
                .enabled(!this.busy)
                .onClick(() => {
                  this.showAdd = false;
                })
              Button(this.busy ? '正在导入…' : '添加并检测', { type: ButtonType.Normal })
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FFFFFF')
                .backgroundColor(this.busy || this.address.trim().length === 0 ? COLOR_FAINT : COLOR_BRAND)
                .borderRadius(14)
                .height(44)
                .layoutWeight(1)
                .enabled(!this.busy && this.address.trim().length > 0)
                .onClick(() => {
                  this.submit();
                })
            }
            .width('100%')
            .margin({ top: 4 })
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
    }
    .width('100%')
    .height('100%')
  }
}
