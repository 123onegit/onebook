import SwiftUI

/// 我的：应用信息 + 阅读默认偏好 + 离线缓存 + 数据管理 + 关于与声明（官网 / 检查更新 / 免责声明）
struct MineView: View {
    @EnvironmentObject var app: AppModel
    @State private var path = NavigationPath()
    @State private var overview: CacheOverview? = nil
    @State private var pendingClearAll = false
    @State private var pendingResetAll = false

    private let limits = [256, 512, 1024]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        heroCard
                        SectionLabel(text: "阅读默认偏好", icon: "gearshape")
                        prefsCard
                        SectionLabel(text: "离线缓存", icon: "arrow.down.circle")
                        cacheCard
                        SectionLabel(text: "数据管理", icon: "folder")
                        dataCard
                        SectionLabel(text: "关于与声明", icon: "info.circle")
                        aboutCard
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
                      message: "确定清理全部已缓存的章节图片吗？书架、目录和阅读进度不受影响。",
                      buttons: [
                          AppAlertButton(title: "取消", role: .cancel),
                          AppAlertButton(title: "清理", role: .destructive) {
                              let freed = app.clearAllCache()
                              app.showToast("已清理缓存 \(humanSize(freed))")
                              overview = app.cacheOverview()
                          },
                      ])
            .appAlert(isPresented: $pendingResetAll, title: "清空全部数据",
                      message: "将移除全部书架漫画、阅读进度、已缓存图片与设置，且不可恢复。\n确定继续吗？",
                      buttons: [
                          AppAlertButton(title: "取消", role: .cancel),
                          AppAlertButton(title: "确认清空", role: .destructive) {
                              app.resetAllData()
                              overview = app.cacheOverview()
                              app.showToast("已清空全部数据")
                          },
                      ])
        }
        .task { overview = app.cacheOverview() }
        .onChange(of: app.downloadsVersion) { _ in overview = app.cacheOverview() }
        .onChange(of: app.prefs.reader) { _ in overview = app.cacheOverview() }
    }

    private var cfg: ReaderCfg { app.readerCfg() }

    private var header: some View {
        PageTitle(title: "我的", subtitle: "阅读偏好、缓存与软件信息都在这里管理")
    }

    // MARK: - 品牌与统计

    private var heroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("AcFan 鼻血 漫画阅读器")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(Palette.text)
                    Text("版本 v\(app.appVersion)")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.text3)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 0) {
                statCol("\(app.books.count)", "书架漫画") { app.selectedTab = 1 }
                Divider().frame(height: 32)
                statCol("\(overview?.chapters ?? 0)", "已缓存章节") { app.selectedTab = 2 }
                Divider().frame(height: 32)
                statCol(humanSize(overview?.cacheBytes ?? 0), "缓存占用") { app.selectedTab = 2 }
            }
        }
        .cardStyle(padding: 16)
    }

    private func statCol(_ num: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(num).font(.system(size: 18, weight: .bold)).foregroundColor(Palette.text).lineLimit(1).minimumScaleFactor(0.7)
                Text(label).font(.system(size: 11)).foregroundColor(Palette.text3)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    // MARK: - 阅读默认偏好

    private var prefsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            prefRow(title: "阅读模式", sub: "单页翻页：一屏一页；上下滚动：整章竖排连续滚动，适合条漫与长图") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    Chip(text: "单页翻页", on: cfg.mode == "paged") { setPref("comicMode", .str("paged")) }
                    Chip(text: "上下滚动", on: cfg.mode == "scroll") { setPref("comicMode", .str("scroll")) }
                }
            }
            Divider()
            prefRow(title: "翻页方向", sub: "从右到左适用于日本漫画与港台漫画") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    Chip(text: "从左到右", on: cfg.dir == "ltr") { setPref("comicDir", .str("ltr")) }
                    Chip(text: "从右到左", on: cfg.dir == "rtl") { setPref("comicDir", .str("rtl")) }
                }
            }
            Divider()
            prefRow(title: "阅读背景", sub: "纯黑更省电（AMOLED），米白适合白天阅读") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    Chip(text: "深色", on: cfg.bg == "dark") { setPref("comicBg", .str("dark")) }
                    Chip(text: "纯黑", on: cfg.bg == "black") { setPref("comicBg", .str("black")) }
                    Chip(text: "灰色", on: cfg.bg == "gray") { setPref("comicBg", .str("gray")) }
                    Chip(text: "米白", on: cfg.bg == "white") { setPref("comicBg", .str("white")) }
                }
            }
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "info.circle").font(.system(size: 12)).foregroundColor(Palette.muted)
                Text("更多设置（双页并排、适应方式、亮度与夜间滤镜、手势、自动阅读、预加载、缓存上限等）可在阅读界面右上角「漫画设置」中调整，并支持「仅当前漫画」单独生效。")
                    .font(.system(size: 11))
                    .foregroundColor(Palette.text3)
                    .lineSpacing(3)
            }
        }
        .cardStyle()
    }

    private func prefRow<Content: View>(title: String, sub: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
            Text(sub).font(.system(size: 12)).foregroundColor(Palette.text3).lineSpacing(2)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 离线缓存

    private var cacheCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            prefRow(title: "缓存上限", sub: "超出上限后自动清理最久未看的章节（保留正在阅读的章节）") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(limits, id: \.self) { n in
                        Chip(text: "\(n) MB", on: (overview?.limitMb ?? cfg.cacheLimitMb) == n) { setLimit(n) }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                Text("当前占用").font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
                Text("\(humanSize(overview?.cacheBytes ?? 0)) · 共 \(overview?.chapters ?? 0) 话 · 缓存目录：\(overview?.dir ?? "")")
                    .font(.system(size: 11))
                    .foregroundColor(Palette.text3)
                    .lineLimit(4)
            }
            FlowLayout(spacing: 8, lineSpacing: 8) {
                smallBtn(icon: "trash", text: "清理全部缓存") { pendingClearAll = true }
            }
        }
        .cardStyle()
    }

    // MARK: - 数据管理

    private var dataCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("数据目录").font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
                Text(DataLocations.base.path)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.text3)
                    .lineLimit(4)
            }
            Divider()
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("清空全部数据").font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
                    Text("移除书架、阅读进度、已缓存图片与全部设置（不可撤销）")
                        .font(.system(size: 11))
                        .foregroundColor(Palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button {
                    pendingResetAll = true
                } label: {
                    Text("清空数据")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(Palette.danger, in: Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
        }
        .cardStyle()
    }

    // MARK: - 关于与声明

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("软件信息").font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
                Text("AcFan 鼻血 漫画阅读器 · v\(app.appVersion)").font(.system(size: 12)).foregroundColor(Palette.text3)
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("官方网站").font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
                Text(Gooj.siteURL).font(.system(size: 12)).foregroundColor(Palette.text3)
                Text(updateStatus).font(.system(size: 12)).foregroundColor(Palette.brandInk).lineLimit(3)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    smallBtn(icon: "safari", text: "打开官网") { app.openSite() }
                    smallBtn(icon: "arrow.clockwise", text: app.updateBusy ? "正在检查…" : "检查更新") {
                        Task { await checkUpdate() }
                    }
                }
            }
            Text("本应用仅是一款漫画阅读工具，不存储、不制作、不传播任何漫画内容。全部漫画、图片与目录均来自第三方公开聚合接口，其版权归原作者及原出版方所有。请仅用于个人学习与交流，如喜欢某部作品，请支持正版；如权利人认为相关内容侵犯权益，请直接联系内容源站点处理。")
                .font(.system(size: 11))
                .foregroundColor(Palette.text3)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cardStyle()
    }

    private var updateStatus: String {
        let cur = app.appVersion
        if let u = app.prefs.updateInfo {
            if u.hasUpdate && !u.latest.isEmpty { return "发现新版本 v\(u.latest)（当前 v\(cur)），请前往官网下载" }
            if u.ok && u.at > 0 { return "已是最新版本（v\(cur) · \(fmtTime(u.at)) 检查）" }
            if !u.error.isEmpty { return "检查更新失败：\(u.error)" }
        }
        return "当前版本 v\(cur)"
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

    // MARK: - 操作

    @MainActor private func setPref(_ key: String, _ value: PrefValue) {
        app.setReaderPref(key, value)
        app.showToast("已保存阅读默认偏好")
    }

    @MainActor private func setLimit(_ mb: Int) {
        app.setReaderPref("comicCacheLimitMb", .int(mb))
        app.showToast("缓存上限已设为 \(mb) MB")
        app.enforceCacheLimit()
        overview = app.cacheOverview()
    }

    @MainActor private func checkUpdate() async {
        if app.updateBusy { return }
        let r = await app.checkUpdateNow()
        if r.ok && r.hasUpdate {
            app.showToast("发现新版本 v\(r.latest)，请前往官网下载")
        } else if r.ok {
            app.showToast("已是最新版本")
        } else {
            app.showToast("检查更新失败：" + (r.error.isEmpty ? "请稍后重试" : r.error))
        }
    }
}
