// 书城（按书源栏目浏览发现页；每页 24 本，滚动到底自动加载；先显示缓存再后台刷新；筛选条最多直显 3 项，超出收进「更多」左弹层）

import { Store } from '../model/Store';
import { BookMeta, BookSource, metaId, newBookMeta } from '../model/Models';
import { Channel, SourceEngine } from '../engine/SourceEngine';
import {
  alphaColor,
  COLOR_BRAND,
  COLOR_BRAND_SOFT,
  COLOR_CARD,
  COLOR_FAINT,
  COLOR_LINE,
  COLOR_SUB,
  COLOR_TEXT,
  COLOR_WARN,
  CoverBox,
  EmptyState,
  LoadingRow
} from './Widgets';
import { errorText } from '../common/Util';

@Component
export struct StoreCell {
  @Prop meta: BookMeta = newBookMeta();
  onOpen: (m: BookMeta) => void = () => {
  };

  build() {
    Column({ space: 6 }) {
      CoverBox({ url: this.meta.cover, radius: 8 })
      Text(this.meta.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(COLOR_TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      Text(this.meta.author.length > 0 ? this.meta.author : '佚名')
        .fontSize(11)
        .fontColor(COLOR_FAINT)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .onClick(() => {
      this.onOpen(this.meta);
    })
  }
}

@Component
export struct StorePage {
  @State sourceUrl: string = '';
  @State channelIndex: number = 0;
  @State books: BookMeta[] = [];
  @State loading: boolean = false;
  @State loadingMore: boolean = false;
  @State page: number = 1;
  @State finished: boolean = false;
  @State errorMsg: string = '';
  @State loadedKey: string = '';
  @State sourceCount: number = 0;
  @State totalSources: number = 0;
  @State showSourcePicker: boolean = false;
  @State showMore: boolean = false;
  private lastSig: string = '';
  private listener: () => void = () => {
  };

  aboutToAppear(): void {
    this.lastSig = this.sourcesSig();
    this.listener = () => {
      this.syncCounts();
      const sig = this.sourcesSig();
      if (sig !== this.lastSig) {
        this.lastSig = sig;
        this.ensureSource();
      }
    };
    Store.get().addListener(this.listener);
    this.ensureSource();
  }

  aboutToDisappear(): void {
    Store.get().removeListener(this.listener);
  }

  // MARK: - 数据

  private exploreSources(): BookSource[] {
    const st = Store.get();
    const out: BookSource[] = [];
    for (let i = 0; i < st.sources.length; i++) {
      const s = st.sources[i];
      const hasExplore = s.enabledExplore && s.exploreUrl.trim().length > 0;
      const hasSearch = s.searchUrl.trim().length > 0;
      if (s.enabled && (hasExplore || hasSearch)) {
        out.push(s);
      }
    }
    return out;
  }

  private disabledCount(): number {
    const st = Store.get();
    let n = 0;
    for (let i = 0; i < st.sources.length; i++) {
      if (!st.sources[i].enabled) {
        n++;
      }
    }
    return n;
  }

  private sourcesSig(): string {
    const st = Store.get();
    let sig = '';
    for (let i = 0; i < st.sources.length; i++) {
      const s = st.sources[i];
      sig += s.url + '|' + (s.enabled ? '1' : '0') + '|' + s.exploreUrl + '|' + s.searchUrl + ';';
    }
    return sig;
  }

  private syncCounts(): void {
    this.sourceCount = this.exploreSources().length;
    this.totalSources = Store.get().sources.length;
  }

  private currentSource(): BookSource | null {
    const list = this.exploreSources();
    for (let i = 0; i < list.length; i++) {
      if (list[i].url === this.sourceUrl) {
        return list[i];
      }
    }
    return list.length > 0 ? list[0] : null;
  }

  private currentSourceName(): string {
    const s = this.currentSource();
    return s === null ? '选择书源' : s.name;
  }

  private channels(): Channel[] {
    const s = this.currentSource();
    return s === null ? [] : SourceEngine.exploreChannels(s);
  }

  private visibleChannels(): Channel[] {
    const all = this.channels();
    return all.length > 3 ? all.slice(0, 3) : all;
  }

  private currentChannelName(): string {
    const all = this.channels();
    if (this.channelIndex >= 0 && this.channelIndex < all.length) {
      return all[this.channelIndex].name;
    }
    return '';
  }

  private rows(): BookMeta[][] {
    const out: BookMeta[][] = [];
    for (let i = 0; i < this.books.length; i += 3) {
      out.push(this.books.slice(i, i + 3));
    }
    return out;
  }

  private blanks(row: BookMeta[]): number[] {
    const out: number[] = [];
    const n = 3 - row.length;
    for (let i = 0; i < n; i++) {
      out.push(i);
    }
    return out;
  }

  // MARK: - 逻辑

  private ensureSource(): void {
    this.syncCounts();
    const list = this.exploreSources();
    if (list.length === 0) {
      this.books = [];
      this.loading = false;
      return;
    }
    let found = false;
    for (let i = 0; i < list.length; i++) {
      if (list[i].url === this.sourceUrl) {
        found = true;
      }
    }
    if (!found || this.channelIndex >= this.channels().length) {
      this.sourceUrl = list[0].url;
      this.channelIndex = 0;
    }
    this.load(true);
  }

  private selectSource(url: string): void {
    this.sourceUrl = url;
    this.channelIndex = 0;
    this.showSourcePicker = false;
    this.load(true);
  }

  private selectChannel(idx: number): void {
    this.channelIndex = idx;
    this.showMore = false;
    this.load(true);
  }

  private load(reset: boolean): void {
    const src = this.currentSource();
    const chs = this.channels();
    if (!reset || src === null || this.channelIndex >= chs.length) {
      return;
    }
    const ch = chs[this.channelIndex];
    const key = src.url + '|' + ch.name + '|' + ch.url;
    this.loadedKey = key;
    this.page = 1;
    this.finished = false;
    this.errorMsg = '';
    this.loadingMore = false;
    const cached = Store.get().cacheGet(Store.get().storeKey(src.url, ch.name + '|' + ch.url));
    this.books = cached !== null ? cached.books : [];
    this.loading = true;
    this.fetchPage(src, ch, 1, key, false);
  }

  private fetchPage(src: BookSource, ch: Channel, pageNo: number, key: string, append: boolean): void {
    const st = Store.get();
    SourceEngine.explore(src, ch, pageNo).then((list: BookMeta[]) => {
      if (this.loadedKey !== key) {
        return;
      }
      const cacheKey = st.storeKey(src.url, ch.name + '|' + ch.url);
      if (append) {
        const seen = new Set<string>();
        for (let i = 0; i < this.books.length; i++) {
          seen.add(metaId(this.books[i]));
        }
        const next = this.books.slice();
        let added = 0;
        for (let i = 0; i < list.length; i++) {
          const id = metaId(list[i]);
          if (!seen.has(id)) {
            seen.add(id);
            next.push(list[i]);
            added++;
          }
        }
        this.books = next;
        this.page = pageNo;
        if (list.length === 0 || added === 0 || list.length < 24) {
          this.finished = true;
        }
        st.cacheSet(cacheKey, next);
        this.loadingMore = false;
      } else {
        if (list.length > 0) {
          this.books = list;
          this.errorMsg = '';
          st.cacheSet(cacheKey, list);
          if (list.length < 24) {
            this.finished = true;
          }
        } else if (this.books.length === 0) {
          this.errorMsg = '这个栏目暂时没有内容';
        }
        this.loading = false;
        this.loadingMore = false;
      }
    }).catch((e: Error) => {
      if (this.loadedKey !== key) {
        return;
      }
      if (append) {
        this.loadingMore = false;
      } else {
        if (this.books.length === 0) {
          this.errorMsg = '加载失败：' + errorText(e);
        }
        this.loading = false;
      }
    });
  }

  private loadMore(): void {
    if (this.loading || this.loadingMore || this.finished) {
      return;
    }
    const src = this.currentSource();
    const chs = this.channels();
    if (src === null || this.channelIndex >= chs.length) {
      return;
    }
    this.loadingMore = true;
    this.fetchPage(src, chs[this.channelIndex], this.page + 1, this.loadedKey, true);
  }

  // MARK: - 界面

  build() {
    Stack() {
      Column() {
        Row({ space: 10 }) {
          Text('书城').fontSize(24).fontWeight(FontWeight.Bold).fontColor(COLOR_TEXT)
          Row({ space: 5 }) {
            Text(this.currentSourceName())
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(COLOR_BRAND)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: 130 })
            Text('▾').fontSize(11).fontColor(COLOR_BRAND)
          }
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(COLOR_BRAND_SOFT)
          .borderRadius(16)
          .onClick(() => {
            this.showSourcePicker = true;
          })

          Blank()
          Text(this.sourceCount + ' 个书源').fontSize(12).fontColor(COLOR_FAINT)
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .padding({ left: 16, right: 16, top: 18, bottom: 10 })

        if (this.exploreSources().length === 0) {
          EmptyState({
            glyph: '城',
            title: this.totalSources === 0 ? '还没有书源' : '已启用的书源都没有发现页',
            message: '添加 Legado 格式书源（地址或 JSON）后，书城会自动按书源栏目展示内容。安装包不内置任何书源。',
            actionTitle: '去书源管理',
            onAction: () => {
              Store.get().openSources();
            }
          })
        } else {
          if (this.disabledCount() > 0) {
            Row({ space: 6 }) {
              Text('有 ' + this.disabledCount() + ' 个已关闭书源未参与书城')
                .fontSize(12)
                .fontColor(COLOR_WARN)
                .layoutWeight(1)
              Text('去管理').fontSize(12).fontWeight(FontWeight.Medium).fontColor(COLOR_WARN)
            }
            .width('100%')
            .padding({ left: 12, right: 12, top: 8, bottom: 8 })
            .margin({ left: 16, right: 16, bottom: 10 })
            .backgroundColor(alphaColor(COLOR_WARN, '1A'))
            .borderRadius(10)
            .onClick(() => {
              Store.get().openSources();
            })
          }

          // 栏目条：最多 3 项 + 更多（收进左侧弹层）
          Row({ space: 8 }) {
            ForEach(this.visibleChannels(), (ch: Channel, idx: number) => {
              Text(ch.name)
                .fontSize(13)
                .fontWeight(idx === this.channelIndex ? FontWeight.Medium : FontWeight.Regular)
                .fontColor(idx === this.channelIndex ? '#FFFFFF' : COLOR_TEXT)
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .backgroundColor(idx === this.channelIndex ? COLOR_BRAND : COLOR_CARD)
                .borderRadius(16)
                .border({ width: 0.6, color: idx === this.channelIndex ? COLOR_BRAND : COLOR_LINE })
                .maxLines(1)
                .onClick(() => {
                  this.selectChannel(idx);
                })
            }, (ch: Channel, idx: number) => ch.name + '|' + ch.url + '|' + idx)

            if (this.channels().length > 3) {
              Text(this.channelIndex >= 3 ? '更多 · ' + this.currentChannelName() : '更多 ▾')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.channelIndex >= 3 ? '#FFFFFF' : COLOR_SUB)
                .padding({ left: 14, right: 14, top: 7, bottom: 7 })
                .backgroundColor(this.channelIndex >= 3 ? COLOR_BRAND : COLOR_CARD)
                .borderRadius(16)
                .border({ width: 0.6, color: this.channelIndex >= 3 ? COLOR_BRAND : COLOR_LINE })
                .maxLines(1)
                .constraintSize({ maxWidth: 130 })
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .onClick(() => {
                  this.showMore = true;
                })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 10 })

          Divider().color(COLOR_LINE)

          if (this.loading && this.books.length === 0) {
            Column() {
              LoadingRow({ text: '正在加载书城…' })
            }
            .width('100%')
            .layoutWeight(1)
          } else if (this.books.length === 0) {
            EmptyState({
              glyph: '空',
              title: '暂无内容',
              message: this.errorMsg.length > 0 ? this.errorMsg : '这个栏目暂时没有内容，换个栏目或书源试试。',
              actionTitle: '重新加载',
              onAction: () => {
                this.load(true);
              }
            })
          } else {
            Scroll() {
              Column({ space: 14 }) {
                ForEach(this.rows(), (row: BookMeta[], ri: number) => {
                  Row({ space: 12 }) {
                    ForEach(row, (m: BookMeta) => {
                      Column() {
                        StoreCell({
                          meta: m,
                          onOpen: (x: BookMeta) => {
                            Store.get().openDetail(x);
                          }
                        })
                      }
                      .layoutWeight(1)
                    }, (m: BookMeta) => metaId(m))
                    ForEach(this.blanks(row), (n: number) => {
                      Blank().layoutWeight(1)
                    }, (n: number) => 'b' + n)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                }, (row: BookMeta[], ri: number) => this.loadedKey + '|' + ri + '|' + row.length + '|' + metaId(row[0]))

                if (this.loadingMore) {
                  LoadingRow({ text: '加载更多…' })
                } else if (this.loading) {
                  LoadingRow({ text: '刷新中…' })
                } else if (this.finished) {
                  Text('已加载全部 ' + this.books.length + ' 本')
                    .fontSize(12)
                    .fontColor(COLOR_FAINT)
                    .padding({ top: 8, bottom: 8 })
                } else {
                  Button('加载更多', { type: ButtonType.Capsule })
                    .fontSize(13)
                    .fontColor(COLOR_BRAND)
                    .backgroundColor(COLOR_BRAND_SOFT)
                    .height(36)
                    .onClick(() => {
                      this.loadMore();
                    })
                }
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 12, bottom: 24 })
            }
            .layoutWeight(1)
            .scrollBar(BarState.Off)
            .align(Alignment.Top)
            .onScrollEdge((side: Edge) => {
              if (side === Edge.Bottom) {
                this.loadMore();
              }
            })
          }
        }
      }
      .width('100%')
      .height('100%')

      // 书源选择（左侧弹层，点外部关闭）
      if (this.showSourcePicker) {
        Row() {
          Column() {
            Text('选择书源')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(COLOR_TEXT)
              .width('100%')
              .padding({ left: 16, right: 16, top: 18, bottom: 12 })
            Scroll() {
              Column() {
                ForEach(this.exploreSources(), (s: BookSource) => {
                  Text(s.name)
                    .fontSize(14)
                    .fontWeight(s.url === this.sourceUrl ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(s.url === this.sourceUrl ? COLOR_BRAND : COLOR_TEXT)
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 13, bottom: 13 })
                    .backgroundColor(s.url === this.sourceUrl ? COLOR_BRAND_SOFT : '#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .onClick(() => {
                      this.selectSource(s.url);
                    })
                }, (s: BookSource) => s.url)
              }
              .width('100%')
            }
            .layoutWeight(1)
            .scrollBar(BarState.Off)
          }
          .width('72%')
          .height('100%')
          .backgroundColor('#FFFFFF')
          .onClick(() => {
            // 吞掉面板内点击
          })

          Column()
            .layoutWeight(1)
            .height('100%')
            .onClick(() => {
              this.showSourcePicker = false;
            })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#59000000')
      }

      // 全部栏目（左侧弹层，点外部关闭）
      if (this.showMore) {
        Row() {
          Column() {
            Text('全部栏目')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor(COLOR_TEXT)
              .width('100%')
              .padding({ left: 16, right: 16, top: 18, bottom: 12 })
            Scroll() {
              Column() {
                ForEach(this.channels(), (ch: Channel, idx: number) => {
                  Text(ch.name)
                    .fontSize(14)
                    .fontWeight(idx === this.channelIndex ? FontWeight.Medium : FontWeight.Regular)
                    .fontColor(idx === this.channelIndex ? COLOR_BRAND : COLOR_TEXT)
                    .width('100%')
                    .padding({ left: 16, right: 16, top: 13, bottom: 13 })
                    .backgroundColor(idx === this.channelIndex ? COLOR_BRAND_SOFT : '#FFFFFF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                    .onClick(() => {
                      this.selectChannel(idx);
                    })
                }, (ch: Channel, idx: number) => ch.name + '|' + ch.url + '|' + idx)
              }
              .width('100%')
            }
            .layoutWeight(1)
            .scrollBar(BarState.Off)
          }
          .width('72%')
          .height('100%')
          .backgroundColor('#FFFFFF')
          .onClick(() => {
            // 吞掉面板内点击
          })

          Column()
            .layoutWeight(1)
            .height('100%')
            .onClick(() => {
              this.showMore = false;
            })
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#59000000')
      }
    }
    .width('100%')
    .height('100%')
  }
}
