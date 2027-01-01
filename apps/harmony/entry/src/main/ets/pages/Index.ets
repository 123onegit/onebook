// 根页面：底部 4 个 Tab（书架 / 书城 / 搜索 / 我的）+ 全局迷你朗读条 + Toast + 覆盖层（详情 / 书源管理 / 阅读器）

import { Store } from '../model/Store';
import { TtsPlayer } from '../tts/TtsPlayer';
import { ShelfPage } from '../views/ShelfPage';
import { StorePage } from '../views/StorePage';
import { SearchPage } from '../views/SearchPage';
import { MinePage } from '../views/MinePage';
import { DetailView } from '../views/DetailView';
import { ReaderPage } from '../views/ReaderPage';
import { SourcesPage } from '../views/SourcesPage';
import { COLOR_BG, COLOR_BRAND, COLOR_BRAND_SOFT, COLOR_LINE, COLOR_SUB, COLOR_TEXT } from '../views/Widgets';

interface TabDef {
  label: string;
}

@Entry
@Component
struct Index {
  @StorageProp('toastMsg') toastMsg: string = '';
  @StorageProp('ttsActive') ttsActive: boolean = false;
  @StorageProp('ttsLoading') ttsLoading: boolean = false;
  @StorageProp('ttsPaused') ttsPaused: boolean = false;
  @StorageProp('ttsSentence') ttsSentence: string = '';
  @StorageProp('ttsChapter') ttsChapter: string = '';

  @State tab: number = 0;
  @State readerBookId: string = '';
  @State detailOpen: boolean = false;
  @State showSources: boolean = false;
  private tabs: TabDef[] = [{ label: '书架' }, { label: '书城' }, { label: '搜索' }, { label: '我的' }];
  private listener: () => void = () => {
  };

  aboutToAppear(): void {
    this.listener = () => {
      this.syncNav();
    };
    Store.get().addListener(this.listener);
    this.syncNav();
  }

  aboutToDisappear(): void {
    Store.get().removeListener(this.listener);
  }

  private syncNav(): void {
    const st = Store.get();
    this.readerBookId = st.readerBookId;
    this.showSources = st.showSources;
    this.detailOpen = st.detailMeta !== null;
  }

  build() {
    Stack() {
      Column() {
        // 主内容区
        Column() {
          if (this.tab === 0) {
            ShelfPage()
          } else if (this.tab === 1) {
            StorePage()
          } else if (this.tab === 2) {
            SearchPage()
          } else {
            MinePage()
          }
        }
        .width('100%')
        .layoutWeight(1)

        // 全局迷你朗读条（离开阅读器后仍可控制朗读；阅读器打开时由阅读器底栏承担）
        if (this.ttsActive && this.readerBookId.length === 0) {
          this.ttsMiniBar()
        }

        // 底部导航
        Row() {
          ForEach(this.tabs, (t: TabDef, idx: number) => {
            Text(t.label)
              .fontSize(13)
              .fontWeight(idx === this.tab ? FontWeight.Bold : FontWeight.Regular)
              .fontColor(idx === this.tab ? COLOR_BRAND : COLOR_SUB)
              .textAlign(TextAlign.Center)
              .layoutWeight(1)
              .height(50)
              .onClick(() => {
                this.tab = idx;
              })
          }, (t: TabDef, idx: number) => t.label + idx)
        }
        .width('100%')
        .backgroundColor('#FFFFFF')
        .border({ width: { top: 0.5 }, color: COLOR_LINE })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(COLOR_BG)

      // 书籍详情覆盖层
      if (this.detailOpen) {
        DetailView()
      }

      // 书源管理覆盖层
      if (this.showSources) {
        SourcesPage()
      }

      // 阅读器（最上层）
      if (this.readerBookId.length > 0) {
        ReaderPage({ bookId: this.readerBookId })
      }

      // 全局 Toast
      if (this.toastMsg.length > 0) {
        Column() {
          Text(this.toastMsg)
            .fontSize(13)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
            .padding({ left: 16, right: 16, top: 10, bottom: 10 })
            .backgroundColor('#D1000000')
            .borderRadius(20)
            .constraintSize({ maxWidth: '86%' })
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.End)
        .alignItems(HorizontalAlign.Center)
        .padding({ bottom: 96 })
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  ttsMiniBar() {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(this.ttsChapter.length > 0 ? '朗读中 · ' + this.ttsChapter : '朗读中')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.ttsLoading ? '合成中…' : this.ttsSentence)
          .fontSize(11)
          .fontColor(COLOR_SUB)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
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
    .padding({ left: 16, right: 12, top: 8, bottom: 8 })
    .backgroundColor('#FFFFFF')
    .border({ width: { top: 0.5 }, color: COLOR_LINE })
    .alignItems(VerticalAlign.Center)
  }
}
