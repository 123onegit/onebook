import SwiftUI

/// 漫画详情页：封面信息 + 开始/继续阅读 + 加入书架 + 缓存全部（离线下载）+ 分话目录
/// 点开即缓存（详情信息 + 完整目录写入本地，断网也能再次打开）；界面不展示内容来源
struct DetailView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    let mangaId: String
    let listCover: String

    @State private var result: DetailResult? = nil
    @State private var cachedSet: Set<String> = []
    @State private var chaptersDesc = false
    @State private var loading = true
    @State private var errorText = ""

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    if let d = result {
                        hero(d)
                        introBlock(d)
                        tocBlock(d)
                    } else if loading {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载详情…").font(.system(size: 13)).foregroundColor(Palette.text3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else {
                        EmptyState(icon: "exclamationmark.triangle", title: "详情加载失败", message: errorText, buttons: [
                            AppAlertButton(title: "重试", role: .primary) { Task { await load(showLoading: true) } },
                            AppAlertButton(title: "返回") { dismiss() },
                        ])
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await load(showLoading: true) }
        .onChange(of: downloadState) { state in
            if state == "done" || state == "error" || state == "cancelled" {
                Task { await refreshAfterDownload(state) }
            }
        }
    }

    private var downloadState: String {
        guard let id = result?.bookId else { return "" }
        return app.downloads[id]?.state ?? ""
    }

    private var header: some View {
        HStack(spacing: 10) {
            IconBtn(icon: "chevron.left", action: { dismiss() })
            PageTitle(title: "漫画详情", subtitle: subTitle)
            Spacer(minLength: 0)
            IconBtn(icon: "arrow.clockwise", action: { Task { await load(showLoading: true) } })
        }
    }

    private var subTitle: String {
        if let d = result { return "共 \(d.chapters.count) 话" }
        return loading ? "正在读取目录与简介…" : "加载失败"
    }

    // MARK: - 头部信息与操作

    @ViewBuilder private func hero(_ d: DetailResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                CoverImage(url: d.info.cover, alt: d.info.altCover, title: d.info.title, radius: 12, fontSize: 16)
                    .frame(width: 108, height: 150)
                VStack(alignment: .leading, spacing: 6) {
                    Text(d.info.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(Palette.text)
                        .lineLimit(3)
                    Text(d.info.author.isEmpty ? "佚名" : d.info.author)
                        .font(.system(size: 13))
                        .foregroundColor(Palette.sub)
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        if d.offline { Tag(text: "离线缓存", filled: true) }
                        ForEach(d.info.kindList, id: \.self) { k in Tag(text: k) }
                        if !d.info.status.isEmpty { Tag(text: d.info.status, color: Palette.text3) }
                        if !d.info.lastChapter.isEmpty { Tag(text: "最新：" + d.info.lastChapter, color: Palette.text3) }
                        Tag(text: "共 \(d.chapters.count) 话", color: Palette.text3)
                    }
                }
                Spacer(minLength: 0)
            }
            actions(d)
            progressBlock(d)
        }
    }

    @ViewBuilder private func actions(_ d: DetailResult) -> some View {
        let dl = app.downloads[d.bookId]
        let running = dl?.state == "running"
        let inShelf = app.book(d.bookId) != nil
        let total = d.chapters.count
        let cached = max(cachedSet.count, d.cachedCount)
        FlowLayout(spacing: 8, lineSpacing: 8) {
            Button {
                Task { await startReading(d) }
            } label: {
                actionLabel(icon: "play.fill", text: (inShelf && app.progress[d.bookId] != nil) ? "继续阅读" : "开始阅读", primary: true, disabled: false)
            }
            .buttonStyle(.plain)

            if inShelf {
                actionLabel(icon: "checkmark", text: "已在书架", primary: false, disabled: true)
            } else {
                Button {
                    Task { await addToShelf(d, announce: true) }
                } label: {
                    actionLabel(icon: "plus", text: "加入书架", primary: false, disabled: false)
                }
                .buttonStyle(.plain)
            }

            if running, let dl = dl {
                Button {
                    app.cancelDownload(d.bookId)
                    app.showToast("正在取消缓存…")
                } label: {
                    actionLabel(icon: "xmark", text: "取消缓存 \(dl.percent)%", primary: false, disabled: false)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    Task { await startDownload(d) }
                } label: {
                    actionLabel(icon: "arrow.down.to.line", text: "缓存全部" + (cached > 0 ? "（已缓存 \(cached)/\(total)）" : ""), primary: false, disabled: false)
                }
                .buttonStyle(.plain)
            }

            Button {
                Task { await reloadToc(d) }
            } label: {
                actionLabel(icon: "arrow.clockwise", text: "刷新目录", primary: false, disabled: false)
            }
            .buttonStyle(.plain)
        }
    }

    private func actionLabel(icon: String, text: String, primary: Bool, disabled: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold))
            Text(text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        }
        .foregroundColor(primary ? Color.white : (disabled ? Palette.muted : Palette.brandInk))
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(primary ? Palette.brand : (disabled ? Palette.sunken : Palette.brandTint), in: Capsule())
    }

    @ViewBuilder private func progressBlock(_ d: DetailResult) -> some View {
        let dl = app.downloads[d.bookId]
        let total = max(1, d.chapters.count)
        if let dl = dl, dl.state == "running" {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("正在缓存：" + (dl.currentTitle.isEmpty ? "准备中…" : dl.currentTitle))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("\(dl.done) / \(dl.total) 话 · \(dl.percent)%")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.brandInk)
                }
                ProgressView(value: Double(min(100, max(0, dl.percent))), total: 100).tint(Palette.brand)
                Text((dl.failed > 0 ? "失败 \(dl.failed) 话" : "离线缓存完成后断网也能阅读") + " · 已跳过已缓存的 \(dl.skipped) 话")
                    .font(.system(size: 11))
                    .foregroundColor(Palette.text3)
            }
            .cardStyle(padding: 12)
        } else if let dl = dl, dl.state == "error" {
            Text("缓存中断：" + (dl.error.isEmpty ? "下载失败" : dl.error))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Palette.danger)
                .cardStyle(padding: 12)
        } else {
            let cached = max(cachedSet.count, d.cachedCount)
            if cached > 0 {
                let pct = Int((Double(cached) / Double(total) * 100).rounded())
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("已缓存 \(cached) / \(d.chapters.count) 话" + (dl?.state == "cancelled" ? "（已取消）" : ""))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Palette.text)
                        Spacer()
                        Text("\(pct)%").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.brandInk)
                    }
                    ProgressView(value: Double(min(100, pct)), total: 100).tint(Palette.brand)
                }
                .cardStyle(padding: 12)
            }
        }
    }

    @ViewBuilder private func introBlock(_ d: DetailResult) -> some View {
        SectionLabel(text: "简介")
        Text(d.info.intro.isEmpty ? "暂无简介" : d.info.intro)
            .font(.system(size: 14))
            .foregroundColor(Palette.sub)
            .lineSpacing(4)
            .fixedSize(horizontal: false, vertical: true)
            .cardStyle()
    }

    @ViewBuilder private func tocBlock(_ d: DetailResult) -> some View {
        HStack(spacing: 8) {
            SectionLabel(text: "目录", trailing: "· \(d.chapters.count) 话")
            Button {
                chaptersDesc.toggle()
            } label: {
                Text(chaptersDesc ? "倒序" : "正序")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.brandInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Palette.brandTint, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        if d.chapters.isEmpty {
            EmptyState(icon: "list.bullet", title: "暂无可读章节", message: "内容源没有返回目录，可稍后点「刷新目录」重试。")
        } else {
            LazyVStack(spacing: 0) {
                ForEach(chapterIndexes(d), id: \.self) { i in
                    chapterRow(d, i)
                    if i != chapterIndexes(d).last {
                        Divider().background(Color.black.opacity(0.05)).padding(.leading, 48)
                    }
                }
            }
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func chapterIndexes(_ d: DetailResult) -> [Int] {
        let all = Array(0..<d.chapters.count)
        return chaptersDesc ? all.reversed() : all
    }

    private func chapterRow(_ d: DetailResult, _ i: Int) -> some View {
        let ch = d.chapters[i]
        return Button {
            Task { await openChapter(d, i) }
        } label: {
            HStack(spacing: 10) {
                Text("\(i + 1)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Palette.muted)
                    .frame(width: 28, alignment: .leading)
                Text(ch.title)
                    .font(.system(size: 14))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let p = d.progress, p.chapterUid == ch.uid { Tag(text: "上次读到") }
                if cachedSet.contains(ch.uid) { Tag(text: "已缓存", color: Palette.success) }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 数据与操作

    @MainActor private func load(showLoading: Bool) async {
        if showLoading { loading = true }
        do {
            let d = try await app.detail(id: mangaId, altCover: listCover)
            result = d
            errorText = ""
            loading = false
            cachedSet = d.cachedCount > 0 ? app.cachedChapterUids(d.bookId) : []
        } catch {
            loading = false
            errorText = errText(error)
        }
    }

    @MainActor private func ensureInShelf(_ d: DetailResult) -> Bool {
        if app.book(d.bookId) != nil {
            result?.inShelf = true
            return true
        }
        guard app.addToShelf(info: d.info, chapters: d.chapters) != nil else {
            app.showToast("加入书架失败：漫画编号无效")
            return false
        }
        result?.inShelf = true
        return true
    }

    @MainActor private func addToShelf(_ d: DetailResult, announce: Bool) async {
        guard ensureInShelf(d) else { return }
        if announce { app.showToast("已加入书架：\(d.info.title)") }
    }

    @MainActor private func startReading(_ d: DetailResult) async {
        guard ensureInShelf(d) else { return }
        app.openReader(bookId: d.bookId)
    }

    @MainActor private func openChapter(_ d: DetailResult, _ i: Int) async {
        guard i >= 0, i < d.chapters.count else { return }
        guard ensureInShelf(d) else { return }
        app.openReader(bookId: d.bookId, chapterUid: d.chapters[i].uid, page: 0)
    }

    @MainActor private func startDownload(_ d: DetailResult) async {
        guard ensureInShelf(d) else { return }
        if let snap = app.startDownload(d.bookId) {
            app.showToast("开始缓存全部章节，可在「缓存」页查看进度")
            _ = snap
        }
    }

    @MainActor private func reloadToc(_ d: DetailResult) async {
        guard ensureInShelf(d) else { return }
        do {
            let r = try await app.refreshToc(d.bookId)
            app.showToast("目录已刷新 · 共 \(r.chapterCount) 话" + (r.lastChapter.isEmpty ? "" : " · 最新 " + r.lastChapter))
            await load(showLoading: false)
        } catch {
            app.showToast("刷新目录失败：" + errText(error))
        }
    }

    @MainActor private func refreshAfterDownload(_ state: String) async {
        guard let id = result?.bookId, let dl = app.downloads[id] else { return }
        await load(showLoading: false)
        if state == "done" {
            app.showToast("离线缓存完成：成功 \(max(0, dl.total - dl.failed)) 话" + (dl.failed > 0 ? "，失败 \(dl.failed) 话" : ""))
        } else if state == "cancelled" {
            app.showToast("已取消缓存")
        } else if state == "error" {
            app.showToast(dl.error.isEmpty ? "缓存中断" : dl.error)
        }
    }
}
