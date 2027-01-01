import SwiftUI

/// 书架：继续阅读卡片 + 收藏网格（置顶 / 查看详情 / 移出书架）
struct ShelfView: View {
    @EnvironmentObject var app: AppModel
    @State private var path = NavigationPath()
    @State private var pendingRemove: ShelfSummary? = nil
    @State private var showRemoveAlert = false

    private let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var list: [ShelfSummary] { app.shelfList }
    private var reading: ShelfSummary? { list.first(where: { $0.hasProgress }) }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        if list.isEmpty {
                            EmptyState(icon: "books.vertical", title: "书架还是空的",
                                       message: "去首页挑一本喜欢的漫画，点「开始阅读」或「加入书架」后就会出现在这里；\n阅读进度、阅读设置都会自动保存。",
                                       buttons: [
                                           AppAlertButton(title: "去首页逛逛", role: .primary) { app.selectedTab = 0 },
                                           AppAlertButton(title: "搜索漫画") { path.append(Route.search) },
                                       ])
                        }
                        if let r = reading {
                            SectionLabel(text: "继续阅读", icon: "play.fill")
                            continueCard(r)
                        }
                        if !list.isEmpty {
                            SectionLabel(text: "全部收藏", trailing: "· \(list.count) 本")
                            LazyVGrid(columns: cols, spacing: 14) {
                                ForEach(list) { b in shelfCard(b) }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .detail(let id, let cover):
                    DetailView(mangaId: id, listCover: cover)
                case .search:
                    SearchView()
                }
            }
            .appAlert(isPresented: $showRemoveAlert, title: "移出书架",
                      message: "确定把《\(pendingRemove?.title ?? "")》移出书架吗？\n已缓存的章节图片会一并清理，阅读进度不再保留。",
                      buttons: [
                          AppAlertButton(title: "取消", role: .cancel),
                          AppAlertButton(title: "移出", role: .destructive) {
                              if let b = pendingRemove {
                                  app.removeFromShelf(b.bookId)
                                  app.showToast("已移出书架")
                              }
                          },
                      ])
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            PageTitle(title: "书架", subtitle: list.isEmpty ? "收藏的漫画会出现在这里，进度自动保存" : "共 \(list.count) 本漫画 · 点击封面继续阅读")
            Spacer(minLength: 0)
            IconBtn(icon: "arrow.clockwise", action: { app.showToast("书架已刷新") })
            Button {
                app.selectedTab = 0
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "house.fill").font(.system(size: 10, weight: .bold))
                    Text("去首页找漫画").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(Palette.brand, in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
    }

    private func continueCard(_ b: ShelfSummary) -> some View {
        Button {
            app.openReader(bookId: b.bookId)
        } label: {
            HStack(spacing: 12) {
                CoverImage(url: b.cover, alt: b.coverAlt, title: b.title, radius: 10, fontSize: 14)
                    .frame(width: 64, height: 88)
                VStack(alignment: .leading, spacing: 6) {
                    Text(b.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                    Text("读到第 \(b.chapterIdx + 1) 话 · \(b.chapterTitle.isEmpty ? "—" : b.chapterTitle) · 第 \(b.pageIndex + 1) 页")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.text3)
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        ProgressView(value: max(0.02, min(1, b.percent)), total: 1)
                            .tint(Palette.brand)
                        Text("\(Int((min(1, max(0, b.percent)) * 100).rounded()))%")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.brandInk)
                            .frame(width: 38, alignment: .trailing)
                        HStack(spacing: 2) {
                            Text("继续阅读")
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.brand)
                        .fixedSize()
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func metaText(_ b: ShelfSummary) -> String {
        if b.hasProgress {
            return "读到 " + (b.chapterTitle.isEmpty ? "第 \(b.chapterIdx + 1) 话" : b.chapterTitle)
        }
        if !b.lastChapter.isEmpty { return "最新 " + b.lastChapter }
        return b.author.isEmpty ? "漫画" : b.author
    }

    private func shelfCard(_ b: ShelfSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topLeading) {
                Button {
                    app.openReader(bookId: b.bookId)
                } label: {
                    ZStack(alignment: .bottom) {
                        CoverImage(url: b.cover, alt: b.coverAlt, title: b.title, radius: 10, fontSize: 14)
                            .aspectRatio(3.0 / 4.0, contentMode: .fit)
                        if b.hasProgress {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.black.opacity(0.35))
                                    Capsule().fill(Palette.brand).frame(width: max(4, geo.size.width * min(1, max(0, b.percent))))
                                }
                            }
                            .frame(height: 4)
                            .padding(.horizontal, 7)
                            .padding(.bottom, 7)
                        }
                    }
                }
                .buttonStyle(.plain)

                if b.isTop {
                    Text("置顶")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Palette.brand, in: Capsule())
                        .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                Menu {
                    Button {
                        app.openReader(bookId: b.bookId)
                    } label: { Label(b.hasProgress ? "继续阅读" : "开始阅读", systemImage: "play.fill") }
                    Button {
                        path.append(Route.detail(id: b.bookId, cover: b.cover))
                    } label: { Label("查看详情", systemImage: "info.circle") }
                    Button {
                        app.setTop(b.bookId, !b.isTop)
                        app.showToast(b.isTop ? "已取消置顶" : "已置顶")
                    } label: { Label(b.isTop ? "取消置顶" : "置顶", systemImage: "bookmark") }
                    Divider()
                    Button(role: .destructive) {
                        pendingRemove = b
                        showRemoveAlert = true
                    } label: { Label("移出书架", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .padding(4)
                }
            }
            Text(b.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 34, alignment: .topLeading)
            Text(metaText(b))
                .font(.system(size: 11))
                .foregroundColor(Palette.text3)
                .lineLimit(1)
        }
    }
}
