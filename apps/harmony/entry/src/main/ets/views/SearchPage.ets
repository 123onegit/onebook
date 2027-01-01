// 搜索（并发搜索全部已启用且带搜索地址的书源，并发上限 4、单源超时 14s）

import { Store } from '../model/Store';
import { BookMeta, BookSource, metaId, newBookMeta } from '../model/Models';
import { SearchAllResult, SourceEngine } from '../engine/SourceEngine';
import {
  COLOR_BG,
  COLOR_BRAND,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_SUB,
  COLOR_TEXT,
  CoverBox,
  EmptyState,
  LoadingRow,
  TagChip
} from './Widgets';

@Component
export struct SearchResultRow {
  @Prop meta: BookMeta = newBookMeta();
  onOpen: (m: BookMeta) => void = () => {
  };

  build() {
    Row({ space: 12 }) {
      Stack() {
        CoverBox({ url: this.meta.cover, radius: 6 })
      }
      .width(46)
      .height(62)

      Column({ space: 4 }) {
        Text(this.meta.title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(this.meta.author.length > 0 ? this.meta.author : '佚名')
            .fontSize(12)
            .fontColor(COLOR_SUB)
            .maxLines(1)
          TagChip({ text: this.meta.sourceName.length > 0 ? this.meta.sourceName : '未知来源' })
        }
        .alignItems(VerticalAlign.Center)
        if (this.meta.lastChapter.length > 0) {
          Text('最新：' + this.meta.lastChapter)
            .fontSize(12)
            .fontColor(COLOR_FAINT)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›').fontSize(20).fontColor(COLOR_FAINT)
    }
    .padding(12)
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .backgroundColor(COLOR_CARD)
    .borderRadius(14)
    .border({ width: 0.6, color: COLOR_LINE })
    .onClick(() => {
      this.onOpen(this.meta);
    })
  }
}

@Component
export struct SearchPage {
  @State key: string = '';
  @State results: BookMeta[] = [];
  @State searching: boolean = false;
  @State searched: boolean = false;
  @State summary: string = '';
  @State searchable: number = 0;

  aboutToAppear(): void {
    this.searchable = this.enabledWithSearch().length;
  }

  private enabledWithSearch(): BookSource[] {
    const st = Store.get();
    const out: BookSource[] = [];
    for (let i = 0; i < st.sources.length; i++) {
      const s = st.sources[i];
      if (s.enabled && s.searchUrl.trim().length > 0) {
        out.push(s);
      }
    }
    return out;
  }

  private doSearch(): void {
    const k = this.key.trim();
    if (k.length === 0 || this.searching) {
      return;
    }
    const srcs = this.enabledWithSearch();
    this.searchable = srcs.length;
    this.searching = true;
    this.results = [];
    this.searched = true;
    this.summary = '';
    if (srcs.length === 0) {
      this.searching = false;
      this.summary = '没有已启用且支持搜索的书源';
      return;
    }
    SourceEngine.searchAll(srcs, k).then((r: SearchAllResult) => {
      this.results = r.results;
      if (r.results.length === 0) {
        this.summary = '已搜索 ' + srcs.length + ' 个书源，均无结果';
      } else {
        this.summary = '共 ' + r.results.length + ' 本 · ' + srcs.length + ' 个书源' +
          (r.failed > 0 ? '（' + r.failed + ' 个失败）' : '');
      }
      this.searching = false;
    }).catch(() => {
      this.searching = false;
      this.summary = '搜索失败，请稍后重试';
    });
  }

  build() {
    Column() {
      Row() {
        Text('搜索').fontSize(24).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
        Text('已启用 ' + this.searchable + ' 个可搜索书源')
          .fontSize(12)
          .fontColor(COLOR_FAINT)
          .margin({ left: 8 })
        Blank()
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)
      .padding({ left: 16, right: 16, top: 18, bottom: 10 })

      Row({ space: 10 }) {
        Row({ space: 6 }) {
          Text('搜').fontSize(13).fontColor(COLOR_FAINT)
          TextInput({ text: this.key, placeholder: '书名 / 作者' })
            .fontSize(14)
            .fontColor(COLOR_TEXT)
            .placeholderColor(COLOR_FAINT)
            .backgroundColor('#00000000')
            .padding({ left: 0, right: 0, top: 0, bottom: 0 })
            .height(40)
            .layoutWeight(1)
            .enterKeyType(EnterKeyType.Search)
            .onChange((v: string) => {
              this.key = v;
            })
            .onSubmit(() => {
              this.doSearch();
            })
        }
        .layoutWeight(1)
        .height(40)
        .padding({ left: 12, right: 8 })
        .backgroundColor(COLOR_CARD)
        .borderRadius(12)
        .border({ width: 0.6, color: COLOR_LINE })

        Button('搜索', { type: ButtonType.Normal })
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(this.key.trim().length === 0 || this.searching ? COLOR_FAINT : COLOR_BRAND)
          .borderRadius(12)
          .height(40)
          .padding({ left: 18, right: 18 })
          .onClick(() => {
            this.doSearch();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, bottom: 10 })

      if (this.searching) {
        Column() {
          LoadingRow({ text: '正在搜索 ' + this.searchable + ' 个书源…' })
        }
        .width('100%')
        .layoutWeight(1)
      } else if (!this.searched) {
        EmptyState({
          glyph: '搜',
          title: '搜索书籍',
          message: this.searchable === 0 ? '还没有可用于搜索的书源，请先在「书源管理」添加。' : '已启用 ' + this.searchable + ' 个可搜索书源，输入书名或作者开始搜索。'
        })
      } else if (this.results.length === 0) {
        EmptyState({
          glyph: '空',
          title: '没有找到相关书籍',
          message: this.summary.length > 0 ? this.summary : '换个关键词，或检查已启用书源是否支持搜索。'
        })
      } else {
        Scroll() {
          Column({ space: 10 }) {
            Text(this.summary)
              .fontSize(12)
              .fontColor(COLOR_FAINT)
              .width('100%')
            ForEach(this.results, (b: BookMeta) => {
              SearchResultRow({
                meta: b,
                onOpen: (m: BookMeta) => {
                  Store.get().openDetail(m);
                }
              })
            }, (b: BookMeta) => metaId(b))
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 4, bottom: 24 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }
}
