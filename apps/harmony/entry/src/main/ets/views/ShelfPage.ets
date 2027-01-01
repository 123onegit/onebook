// 书架（本地书架 + 继续阅读卡片 + 长按移出）

import { Store } from '../model/Store';
import { Book, BookSource, currentChapterTitle, emptyBook } from '../model/Models';
import { SourceEngine } from '../engine/SourceEngine';
import {
  AppDialog,
  COLOR_BRAND,
  COLOR_BRAND_SOFT,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_SUB,
  COLOR_TEXT,
  CoverBox,
  EmptyState
} from './Widgets';
import { errorText } from '../common/Util';

@Component
export struct ShelfCell {
  @Prop book: Book = emptyBook();
  @Prop opening: boolean = false;
  onOpen: (b: Book) => void = () => {
  };
  onLongPress: (b: Book) => void = () => {
  };

  build() {
    Column({ space: 6 }) {
      Stack() {
        CoverBox({ url: this.book.cover, radius: 8 })
        if (this.opening) {
          Column() {
            LoadingProgress().width(26).height(26).color('#FFFFFF')
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .backgroundColor('#66000000')
          .borderRadius(8)
        }
      }
      .width('100%')

      Text(this.book.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.subtitle())
        .fontSize(11)
        .fontColor(COLOR_FAINT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      this.onOpen(this.book);
    })
    .gesture(LongPressGesture({ repeat: false }).onAction(() => {
      this.onLongPress(this.book);
    }))
  }

  private subtitle(): string {
    const b = this.book;
    if (b.author.length > 0) {
      return b.author;
    }
    if (b.chapters.length === 0) {
      return '未加载目录';
    }
    return '已读 ' + Math.floor(this.progress() * 100) + '%';
  }

  private progress(): number {
    const b = this.book;
    if (b.chapters.length === 0) {
      return 0;
    }
    const idx = Math.min(Math.max(0, b.chapterIndex), b.chapters.length - 1);
    const within = b.chapters[idx].url.length === 0 ? 0 : 0.02;
    return Math.min(1, (idx + within) / b.chapters.length);
  }
}

@Component
export struct ContinueCard {
  @Prop book: Book = emptyBook();
  onOpen: (b: Book) => void = () => {
  };

  build() {
    Row({ space: 14 }) {
      Stack() {
        CoverBox({ url: this.book.cover, radius: 8 })
      }
      .width(54)
      .height(74)

      Column({ space: 5 }) {
        Text('继续阅读').fontSize(11).fontWeight(FontWeight.Medium).fontColor(COLOR_BRAND)
        Text(this.book.title)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(COLOR_TEXT)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.chapterLabel())
          .fontSize(12)
          .fontColor(COLOR_SUB)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.book.chapters.length > 0) {
          Progress({ value: this.percent(), total: 100, type: ProgressType.Linear })
            .width('100%')
            .height(4)
            .color(COLOR_BRAND)
            .backgroundColor('#DDE7F2')
          Text('第 ' + (this.book.chapterIndex + 1) + '/' + this.book.chapters.length + ' 章 · ' + this.percent() + '%')
            .fontSize(11)
            .fontColor(COLOR_FAINT)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text('›').fontSize(22).fontColor(COLOR_FAINT)
    }
    .padding(12)
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .backgroundColor(COLOR_CARD)
    .borderRadius(16)
    .border({ width: 0.6, color: COLOR_LINE })
    .onClick(() => {
      this.onOpen(this.book);
    })
  }

  private chapterLabel(): string {
    const t = currentChapterTitle(this.book);
    return t.length === 0 ? '尚未开始阅读' : t;
  }

  private percent(): number {
    const b = this.book;
    if (b.chapters.length === 0) {
      return 0;
    }
    const idx = Math.min(Math.max(0, b.chapterIndex), b.chapters.length - 1);
    return Math.round(Math.min(1, (idx + 0.02) / b.chapters.length) * 100);
  }
}

@Component
export struct ShelfPage {
  @State books: Book[] = [];
  @State openingId: string = '';
  @State removeId: string = '';
  @State removeTitle: string = '';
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
    const sorted = Store.get().books.slice();
    sorted.sort((a: Book, b: Book): number => {
      return b.updatedAt - a.updatedAt;
    });
    this.books = sorted;
  }

  private rows(): Book[][] {
    const out: Book[][] = [];
    for (let i = 0; i < this.books.length; i += 3) {
      out.push(this.books.slice(i, i + 3));
    }
    return out;
  }

  private blanks(row: Book[]): number[] {
    const out: number[] = [];
    const n = 3 - row.length;
    for (let i = 0; i < n; i++) {
      out.push(i);
    }
    return out;
  }

  private openBook(b: Book): void {
    const st = Store.get();
    if (b.chapters.length > 0) {
      st.openReader(b.id);
      return;
    }
    if (this.openingId.length > 0) {
      return;
    }
    let src: BookSource | null = null;
    for (let i = 0; i < st.sources.length; i++) {
      if (st.sources[i].url === b.sourceUrl) {
        src = st.sources[i];
        break;
      }
    }
    if (src === null) {
      st.showToast('找不到这本书对应的书源，请重新搜索添加');
      return;
    }
    this.openingId = b.id;
    SourceEngine.toc(src, b.bookUrl).then((res) => {
      this.openingId = '';
      st.updateChapters(b.id, res.chapters, res.tocUrl);
      st.openReader(b.id);
    }).catch((e: Error) => {
      this.openingId = '';
      st.showToast(errorText(e));
    });
  }

  build() {
    Stack() {
      Column() {
        Row() {
          Text('书架').fontSize(24).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
          Text('共 ' + this.books.length + ' 本')
            .fontSize(12)
            .fontColor(COLOR_FAINT)
            .margin({ left: 8 })
          Blank()
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
        .padding({ left: 16, right: 16, top: 18, bottom: 10 })

        if (this.books.length === 0) {
          EmptyState({
            glyph: '书',
            title: '书架还是空的',
            message: '去书城逛逛，或者在「书源管理」里添加书源（支持 Legado 书源地址或 JSON）。安装包不内置任何书源。',
            actionTitle: '去添加书源',
            onAction: () => {
              Store.get().openSources();
            }
          })
        } else {
          Scroll() {
            Column({ space: 14 }) {
              ContinueCard({
                book: this.books[0],
                onOpen: (b: Book) => {
                  this.openBook(b);
                }
              })

              Text('我的书架')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(COLOR_TEXT)
                .width('100%')

              ForEach(this.rows(), (row: Book[], ri: number) => {
                Row({ space: 12 }) {
                  ForEach(row, (b: Book) => {
                    Column() {
                      ShelfCell({
                        book: b,
                        opening: this.openingId === b.id,
                        onOpen: (x: Book) => {
                          this.openBook(x);
                        },
                        onLongPress: (x: Book) => {
                          this.removeId = x.id;
                          this.removeTitle = x.title;
                        }
                      })
                    }
                    .layoutWeight(1)
                  }, (b: Book) => b.id)
                  ForEach(this.blanks(row), (n: number) => {
                    Blank().layoutWeight(1)
                  }, (n: number) => 'blank' + n)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)
              }, (row: Book[], ri: number) => 'row' + ri + '_' + row.length + '_' + row[0].id)
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 24 })
          }
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .align(Alignment.Top)
        }
      }
      .width('100%')
      .height('100%')

      if (this.removeId.length > 0) {
        AppDialog({
          title: '移出书架',
          message: '确定把《' + this.removeTitle + '》移出书架吗？阅读进度也会一并删除。',
          cancelText: '取消',
          okText: '移出',
          danger: true,
          onCancel: () => {
            this.removeId = '';
            this.removeTitle = '';
          },
          onOk: () => {
            const id = this.removeId;
            this.removeId = '';
            this.removeTitle = '';
            Store.get().removeBook(id);
          }
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
