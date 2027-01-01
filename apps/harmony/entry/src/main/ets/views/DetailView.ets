// 书籍详情（覆盖层：详情刷新 / 加入书架 / 开始阅读（先拉目录））

import { Store } from '../model/Store';
import { Book, BookMeta, BookSource, metaId, newBookMeta } from '../model/Models';
import { SourceEngine } from '../engine/SourceEngine';
import {
  COLOR_BG,
  COLOR_BRAND,
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_SUB,
  COLOR_TEXT,
  CoverBox,
  TagChip,
  alphaColor
} from './Widgets';
import { errorText, formatWordCount } from '../common/Util';

@Component
export struct DetailView {
  @State meta: BookMeta = newBookMeta();
  @State inShelf: boolean = false;
  @State loadingToc: boolean = false;
  @State errorMsg: string = '';
  private loaded: boolean = false;

  aboutToAppear(): void {
    const dm = Store.get().detailMeta;
    if (dm !== null) {
      this.meta = dm;
      this.loaded = true;
      this.inShelf = Store.get().book(metaId(dm)) !== null;
      this.refreshInfo();
    }
  }

  private findSource(): BookSource | null {
    const st = Store.get();
    for (let i = 0; i < st.sources.length; i++) {
      if (st.sources[i].url === this.meta.sourceUrl) {
        return st.sources[i];
      }
    }
    return null;
  }

  private refreshInfo(): void {
    const src = this.findSource();
    if (src === null) {
      return;
    }
    const base = this.meta;
    SourceEngine.bookInfo(src, base.bookUrl).then((ni: BookMeta | null) => {
      if (ni === null) {
        return;
      }
      // 构造新对象整体赋值，保证 @State 触发刷新
      const merged: BookMeta = {
        title: ni.title.length > 0 ? ni.title : base.title,
        author: ni.author.length > 0 ? ni.author : base.author,
        cover: ni.cover.length > 0 ? ni.cover : base.cover,
        intro: ni.intro.length > 0 ? ni.intro : base.intro,
        kind: ni.kind.length > 0 ? ni.kind : base.kind,
        wordCount: ni.wordCount.length > 0 ? ni.wordCount : base.wordCount,
        lastChapter: ni.lastChapter.length > 0 ? ni.lastChapter : base.lastChapter,
        bookUrl: base.bookUrl,
        sourceUrl: base.sourceUrl,
        sourceName: base.sourceName
      };
      this.meta = merged;
    }).catch(() => {
      // 详情刷新失败保持列表里的信息
    });
  }

  private kindList(): string[] {
    const out: string[] = [];
    const parts = this.meta.kind.split(',');
    for (let i = 0; i < parts.length; i++) {
      const k = parts[i].trim();
      if (k.length > 0 && out.length < 4) {
        out.push(k);
      }
    }
    return out;
  }

  private addShelf(): void {
    if (this.inShelf) {
      return;
    }
    Store.get().addToShelf(this.meta);
    this.inShelf = true;
    Store.get().showToast('已加入书架');
  }

  private startReading(): void {
    if (this.loadingToc) {
      return;
    }
    const st = Store.get();
    const id = metaId(this.meta);
    const existing: Book | null = st.book(id);
    if (existing !== null && existing.chapters.length > 0) {
      st.closeDetail();
      st.openReader(id);
      return;
    }
    const src = this.findSource();
    if (src === null) {
      this.errorMsg = '找不到这本书对应的书源，请重新搜索后再试';
      return;
    }
    this.loadingToc = true;
    this.errorMsg = '';
    const metaCopy = this.meta;
    SourceEngine.toc(src, metaCopy.bookUrl).then((res) => {
      this.loadingToc = false;
      const b = st.addToShelf(metaCopy, res.chapters, res.tocUrl);
      this.inShelf = true;
      st.closeDetail();
      st.openReader(b.id);
    }).catch((e: Error) => {
      this.loadingToc = false;
      this.errorMsg = errorText(e);
    });
  }

  private wordCountText(): string {
    return formatWordCount(this.meta.wordCount);
  }

  build() {
    Column() {
      // 顶栏
      Row() {
        Text('书籍详情').fontSize(15).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT)
        Blank()
        Text('关闭')
          .fontSize(13)
          .fontColor(COLOR_SUB)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor('#F1F4F8')
          .borderRadius(14)
          .onClick(() => {
            Store.get().closeDetail();
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 16, bottom: 12 })

      Scroll() {
        Column({ space: 16 }) {
          // 头部卡片
          Row({ space: 14 }) {
            Stack() {
              CoverBox({ url: this.meta.cover, radius: 10 })
            }
            .width(96)
            .height(132)

            Column({ space: 6 }) {
              Text(this.meta.title)
                .fontSize(19)
                .fontWeight(FontWeight.Bold)
                .fontColor(COLOR_TEXT)
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(this.meta.author.length > 0 ? this.meta.author : '佚名')
                .fontSize(13)
                .fontColor(COLOR_SUB)
                .maxLines(1)
              if (this.kindList().length > 0) {
                Row({ space: 6 }) {
                  ForEach(this.kindList(), (k: string) => {
                    TagChip({ text: k })
                  }, (k: string) => k)
                }
              }
              Text('来源：' + (this.meta.sourceName.length > 0 ? this.meta.sourceName : '未知来源'))
                .fontSize(12)
                .fontColor(COLOR_SUB)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
          .padding(14)
          .backgroundColor(COLOR_CARD)
          .borderRadius(16)
          .border({ width: 0.6, color: COLOR_LINE })

          // 操作按钮
          Row({ space: 12 }) {
            Button(this.inShelf ? '已在书架' : '加入书架', { type: ButtonType.Normal })
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.inShelf ? COLOR_SUB : COLOR_BRAND)
              .backgroundColor(alphaColor(this.inShelf ? COLOR_SUB : COLOR_BRAND, '1A'))
              .borderRadius(12)
              .height(46)
              .layoutWeight(1)
              .enabled(!this.inShelf)
              .onClick(() => {
                this.addShelf();
              })

            Button(this.loadingToc ? '加载目录…' : '开始阅读', { type: ButtonType.Normal })
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .backgroundColor(this.loadingToc ? COLOR_FAINT : COLOR_BRAND)
              .borderRadius(12)
              .height(46)
              .layoutWeight(1)
              .enabled(!this.loadingToc)
              .onClick(() => {
                this.startReading();
              })
          }
          .width('100%')

          if (this.errorMsg.length > 0) {
            Text(this.errorMsg)
              .fontSize(13)
              .fontColor(COLOR_DANGER)
              .padding(10)
              .width('100%')
              .backgroundColor(alphaColor(COLOR_DANGER, '14'))
              .borderRadius(10)
          }

          if (this.meta.intro.length > 0) {
            Column({ space: 8 }) {
              Text('简介').fontSize(15).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT).width('100%')
              Text(this.meta.intro)
                .fontSize(14)
                .fontColor(COLOR_TEXT)
                .lineHeight(22)
                .width('100%')
            }
            .width('100%')
            .padding(14)
            .alignItems(HorizontalAlign.Start)
            .backgroundColor(COLOR_CARD)
            .borderRadius(16)
            .border({ width: 0.6, color: COLOR_LINE })
          }

          // 信息卡片
          Column({ space: 10 }) {
            if (this.wordCountText().length > 0) {
              Row({ space: 10 }) {
                Text('字数').fontSize(13).fontColor(COLOR_FAINT).width(64)
                Text(this.wordCountText()).fontSize(13).fontColor(COLOR_TEXT).layoutWeight(1)
              }
              .width('100%')
            }
            if (this.meta.lastChapter.length > 0) {
              Row({ space: 10 }) {
                Text('最新章节').fontSize(13).fontColor(COLOR_FAINT).width(64)
                Text(this.meta.lastChapter)
                  .fontSize(13)
                  .fontColor(COLOR_TEXT)
                  .maxLines(2)
                  .layoutWeight(1)
              }
              .width('100%')
              .alignItems(VerticalAlign.Top)
            }
            Row({ space: 10 }) {
              Text('书源').fontSize(13).fontColor(COLOR_FAINT).width(64)
              Text(this.meta.sourceName).fontSize(13).fontColor(COLOR_TEXT).layoutWeight(1)
            }
            .width('100%')
          }
          .width('100%')
          .padding(14)
          .alignItems(HorizontalAlign.Start)
          .backgroundColor(COLOR_CARD)
          .borderRadius(16)
          .border({ width: 0.6, color: COLOR_LINE })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4, bottom: 30 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(COLOR_BG)
  }
}
