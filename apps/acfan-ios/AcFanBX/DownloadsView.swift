import SwiftUI

/// 缓存页：离线缓存总览（已用空间 / 上限、已缓存漫画列表、继续缓存 / 取消 / 按本清理 / 清理全部 / 调整上限）
struct DownloadsView: View {
    @EnvironmentObject var app: AppModel
    @State private var path = NavigationPath()
    @State private var overview: CacheOverview? = nil
    @State private var failed = false
    @State private var errorMsg = ""
    @State private var pendingClearAll = false
    @State private var pendingClearBook: CacheBook? = nil
    @State private var showClearBookAlert = false
    @State private var reloadTask: Task<Void, Never>? = nil

    private let limits = [256, 512, 1024]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        if let ov = overview {
                            summary(ov)
                            if ov.books.isEmpty {
                                EmptyState(icon: "arrow.down.circle", title: "还没有缓存任何章节",
                                           message: "进入任意漫画阅读时，当前这一话会自动缓存到本地；\n在漫画详情页点「缓存全部」可以把整本漫画离线缓存下来。",
                                           buttons: [
                                               AppAlertButton(title: "去书架看看", role: .primary) { app.selectedTab = 1 },
                                               AppAlertButton(title: "去首页找漫画") { app.selectedTab = 0 },
                                           ])
                            } else {
                                SectionLabel(text: "已缓存漫画", trailing: "· \(ov.books.count) 本")
                                LazyVStack(spacing: 10) {
                                    ForEach(ov.books) { b in bookRow(b) }
                                }
                            }
                        } else if failed {
                            EmptyState(icon: "exclamationmark.triangle", title: "缓存统计失败", message: errorMsg, buttons: [
                                AppAlertButton(title: "重试", role: .primary) { reload() },
                            ])
                        } else {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text("正在统计缓存…").font(.system(size: 13)).foregroundColor(Palette.text3)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 44)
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
            .appAlert(isPresented: $pendingClearAll, title: "清理全部缓存",
                      message: "确定清理全部缓存吗？\n将释放约 \(humanSize(overview?.cacheBytes ?? 0)) 空间；书架、目录和阅读进度不受影响。",
                      buttons: [
                          AppAlertButton(title: "取消", role: .cancel),
                          AppAlertButton(title: "清理", role: .destructive) {
                              let freed = app.clearAllCache()
                              app.showToast("已清理缓存 \(humanSize(freed))")
                              reload()
                          },
                      ])
            .appAlert(isPresented: $showClearBookAlert, title: "清理这本漫画的缓存",
                      message: "确定清理《\(pendingClearBook?.title ?? "")》已缓存的章节图片吗？\n约释放 \(humanSize(pendingClearBook?.bytes ?? 0))；阅读进度保留。",
                      buttons: [
                          AppAlertButton(title: "取消", role: .cancel),
                          AppAlertButton(title: "清理", role: .destructive) {
                              if let b = pendingClearBook {
                                  let freed = app.clearBookCache(b.bookId)
                                  app.showToast("已清理 \(humanSize(freed))")
                                  reload()
                              }
                          },
                      ])
        }
        .task { reload() }
        .onChange(of: app.downloadsVersion) { _ in scheduleReload() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            PageTitle(title: "缓存", subtitle: "阅读时自动缓存看过的章节；「缓存全部」可离线缓存整本漫画")
            Spacer(minLength: 0)
            IconBtn(icon: "arrow.clockwise", action: { reload() })
        }
    }

    private func summary(_ ov: CacheOverview) -> some View {
        let limitBytes = Double(max(1, ov.limitMb)) * 1_048_576
        let pct = min(100, Int((Double(ov.cacheBytes) / limitBytes * 100).rounded()))
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("已用 \(humanSize(ov.cacheBytes))")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Palette.text)
                    Text("/ 上限 \(ov.limitMb) MB")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.muted)
                }
                Text("共 \(ov.chapters) 话已缓存，分布在 \(ov.books.count) 本漫画中")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.text3)
            }
            FlowLayout(spacing: 8, lineSpacing: 8) {
                Text("缓存上限").font(.system(size: 12)).foregroundColor(Palette.muted)
                ForEach(limits, id: \.self) { n in
                    Chip(text: "\(n) MB", on: ov.limitMb == n) { setLimit(n) }
                }
                smallBtn(icon: "trash", text: "清理全部缓存") { pendingClearAll = true }
            }
            ProgressView(value: Double(max(2, pct)), total: 100).tint(Palette.brand)
        }
        .cardStyle()
    }

    private func smallBtn(icon: String, text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
                Text(text).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundColor(Palette.brandInk)
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Palette.brandTint, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func bookRow(_ b: CacheBook) -> some View {
        let dl: DownloadState? = app.downloads[b.bookId] ?? b.download
        let running = dl?.state == "running"
        let pct = b.chaptersTotal > 0 ? Int((Double(b.chaptersCached) / Double(b.chaptersTotal) * 100).rounded()) : 0
        let subText: String = {
            if running, let d = dl {
                return "正在缓存：" + (d.currentTitle.isEmpty ? "准备中…" : d.currentTitle) + " · \(d.done)/\(d.total) 话"
            }
            return "已缓存 \(b.chaptersCached) / \(b.chaptersTotal) 话 · \(humanSize(b.bytes))"
        }()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                CoverImage(url: b.cover, alt: b.coverAlt, title: b.title, radius: 8, fontSize: 12)
                    .frame(width: 56, height: 78)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(b.title).font(.system(size: 14, weight: .semibold)).foregroundColor(Palette.text).lineLimit(1)
                        if !b.inShelf { Tag(text: "已移出书架", color: Palette.text3) }
                        Spacer(minLength: 0)
                    }
                    Text(subText).font(.system(size: 12)).foregroundColor(Palette.text3).lineLimit(2)
                    ProgressView(value: Double(min(100, max(1, running ? (dl?.percent ?? 0) : pct))), total: 100).tint(Palette.brand)
                }
            }
            FlowLayout(spacing: 8, lineSpacing: 8) {
                if running, let d = dl {
                    smallBtn(icon: "xmark", text: "取消缓存 \(d.percent)%") {
                        app.cancelDownload(b.bookId)
                        app.showToast("正在取消缓存…")
                    }
                } else if b.inShelf && b.chaptersCached < b.chaptersTotal {
                    smallBtn(icon: "arrow.down.to.line", text: "缓存剩余 \(b.chaptersTotal - b.chaptersCached) 话") {
                        if app.startDownload(b.bookId) != nil { app.showToast("继续缓存剩余章节") }
                    }
                }
                smallBtn(icon: "trash", text: "清理") {
                    pendingClearBook = b
                    showClearBookAlert = true
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if !b.inShelf {
                app.showToast("这本漫画已移出书架，可清理缓存")
            } else {
                path.append(Route.detail(id: b.bookId, cover: b.cover))
            }
        }
    }

    @MainActor private func setLimit(_ mb: Int) {
        app.setReaderPref("comicCacheLimitMb", .int(mb))
        app.showToast("缓存上限已设为 \(mb) MB")
        app.enforceCacheLimit()
        reload()
    }

    @MainActor private func reload() {
        do {
            overview = app.cacheOverview()
            failed = false
            errorMsg = ""
        } catch {
            failed = true
            errorMsg = errText(error)
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if Task.isCancelled { return }
            reload()
        }
    }
}
