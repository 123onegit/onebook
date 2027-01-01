import Foundation
import SwiftUI
import UIKit
import Network

enum ReaderSheet: Equatable {
    case toc
    case settings
}

struct ScrollCommand: Equatable {
    let token = UUID()
    var page: Int
}

/// 漫画阅读器状态机（对应 PC 版 comicreader.js）：条漫滚动 / 单页翻页，目录与「漫画设置」面板，进度、亮度滤镜、自动阅读、预加载
@MainActor
final class ReaderModel: ObservableObject {
    let app = AppModel.shared
    let target: ReaderTarget
    let bookId: String

    @Published var bookTitle: String = ""
    @Published var toc: [Chapter] = []
    @Published var chapterIdx: Int = -1
    @Published var chapterTitle: String = ""
    @Published var chapterUid: String = ""
    @Published var pageCount: Int = 0
    @Published var page: Int = 0
    @Published var pages: [UIImage?] = []
    @Published var pageFailed: Set<Int> = []
    @Published var loadingChapter: Bool = true
    @Published var loadingText: String = "正在加载…"
    @Published var errorText: String? = nil
    @Published var sheet: ReaderSheet? = nil
    @Published var sheetTab: String = "page"
    @Published var scope: String = "global"
    @Published var barsVisible: Bool = true
    @Published var cfg: ReaderCfg
    @Published var toast: String? = nil
    @Published var transitionTitle: String? = nil
    @Published var scrollCommand: ScrollCommand? = nil
    @Published var landscape: Bool = false
    @Published var cacheInfoText: String = ""
    @Published var batteryLevel: Int? = nil
    @Published var networkOnline: Bool = true
    @Published var clock: String = ""
    @Published var showJumpPrompt: Bool = false

    private var loadSeq = 0
    private var chapterToken = 0
    private var pageTasks: [Int: Task<Void, Never>] = [:]
    private var toastTask: Task<Void, Never>? = nil
    private var saveTask: Task<Void, Never>? = nil
    private var transitionTask: Task<Void, Never>? = nil
    private var hudTask: Task<Void, Never>? = nil
    private var started = false
    private var closed = false
    private var retryIdx = 0
    private var retryStart = 0
    private var retryAtEnd = false
    private let pathMonitor = NWPathMonitor()

    init(target: ReaderTarget) {
        self.target = target
        self.bookId = target.bookId
        self.cfg = AppModel.shared.readerCfg(bookId: target.bookId)
    }

    // MARK: - 派生状态

    var mode: String { cfg.mode }
    var dir: String { cfg.dir }
    var bgColor: Color { Color(hex: cfg.bgHex) }
    var isDouble: Bool {
        guard cfg.mode == "paged", pageCount > 0 else { return false }
        return cfg.bool("comicDoublePage") || (cfg.bool("comicAutoDouble") && landscape)
    }

    /// 当前页所在的展示单元（单页 / 双页并排）
    func spread(for idx: Int) -> [Int] {
        let clamped = min(max(idx, 0), max(0, pageCount - 1))
        if isDouble {
            let spreads = buildSpreads()
            if let sp = spreads.first(where: { $0.contains(clamped) }) { return sp }
        }
        return pageCount > 0 ? [clamped] : []
    }

    func buildSpreads() -> [[Int]] {
        var out: [[Int]] = []
        var i = 0
        let total = pageCount
        if cfg.bool("comicFirstBlank") && total > 0 { out.append([0]); i = 1 }
        while i < total {
            if i + 1 < total { out.append([i, i + 1]); i += 2 } else { out.append([i]); i += 1 }
        }
        return out
    }

    var titleLine: String {
        var parts: [String] = []
        if !bookTitle.isEmpty { parts.append(bookTitle) }
        if toc.count > 1 && chapterIdx >= 0 { parts.append("\(chapterIdx + 1)/\(toc.count)") }
        if !chapterTitle.isEmpty && chapterTitle != bookTitle { parts.append(chapterTitle) }
        return parts.joined(separator: " · ")
    }

    var indicatorText: String {
        guard pageCount > 0 else { return "" }
        if cfg.mode == "paged" && isDouble {
            let sp = spread(for: page)
            if sp.count > 1 { return "\(sp[0] + 1)-\(sp[sp.count - 1] + 1) / \(pageCount)" }
            if let f = sp.first { return "\(f + 1) / \(pageCount)" }
        }
        return "\(page + 1) / \(pageCount)"
    }

    // MARK: - 打开

    func start() async {
        guard !started else { return }
        started = true
        guard let b = app.book(bookId) else {
            loadingChapter = false
            errorText = "书籍不存在"
            return
        }
        bookTitle = b.title
        toc = b.chapters
        refreshCfg()
        initHud()
        startPathMonitor()
        if toc.isEmpty {
            loadingChapter = false
            errorText = "这本书还没有目录（请刷新目录或切换书源）"
            return
        }
        var idx = 0
        var startPage = 0
        var atEnd = false
        if let uid = target.chapterUid, let i = toc.firstIndex(where: { $0.uid == uid }) {
            idx = i
            startPage = max(0, target.page ?? 0)
            atEnd = target.atEnd
        } else if let p = app.progress[bookId], let i = toc.firstIndex(where: { $0.uid == p.chapterUid }) {
            idx = i
            startPage = max(0, p.page)
        }
        await loadChapter(idx, startPage: startPage, atEnd: atEnd)
    }

    func refreshCfg() {
        cfg = app.readerCfg(bookId: bookId)
    }

    // MARK: - 章节加载

    func loadChapter(_ idx: Int, startPage: Int = 0, atEnd: Bool = false) async {
        guard !toc.isEmpty else {
            loadingChapter = false
            errorText = "这本书还没有目录"
            return
        }
        let targetIdx = min(max(idx, 0), toc.count - 1)
        let ch = toc[targetIdx]
        retryIdx = targetIdx
        retryStart = startPage
        retryAtEnd = atEnd
        loadSeq += 1
        let seq = loadSeq
        chapterToken += 1
        let token = chapterToken
        transitionTask?.cancel()
        transitionTitle = nil
        loadingChapter = true
        errorText = nil
        hideToast()
        cancelPageTasks()
        pages = []
        pageFailed = []
        pageCount = 0
        page = 0
        loadingText = "正在加载「\(ch.title)」…"
        let info: ChapterLoadInfo
        do {
            info = try await app.ensureChapter(bookId: bookId, chapter: ch)
        } catch {
            guard seq == loadSeq, !closed else { return }
            loadingChapter = false
            errorText = errText(error)
            return
        }
        guard seq == loadSeq, !closed else { return }
        chapterIdx = targetIdx
        chapterUid = ch.uid
        chapterTitle = info.title.isEmpty ? ch.title : info.title
        pageCount = max(1, info.pageCount)
        pages = Array(repeating: nil, count: pageCount)
        let start = atEnd ? pageCount - 1 : min(max(0, startPage), pageCount - 1)
        page = start
        loadingChapter = false
        scheduleSave()
        if info.skipped > 0 { showToast("已跳过 \(info.skipped) 张无法下载的图片") }
        if cfg.mode == "paged" {
            await showPage(start)
        } else {
            scrollCommand = ScrollCommand(page: start)
            await loadPage(start)
        }
        warmNextChapters(token: token)
    }

    func retry() {
        let i = retryIdx
        let s = retryStart
        let e = retryAtEnd
        Task { await loadChapter(i, startPage: s, atEnd: e) }
    }

    var hasBookPrefs: Bool { !(app.prefs.bookPrefs[bookId] ?? [:]).isEmpty }

    func goNextChapter() { nextChapter() }
    func goPrevChapter() { prevChapter() }

    private func nextChapter() {
        if chapterIdx >= toc.count - 1 {
            showToast("已是最后一章")
            return
        }
        let i = chapterIdx + 1
        Task { await loadChapter(i, startPage: 0) }
    }

    private func prevChapter() {
        if chapterIdx <= 0 {
            showToast("已是第一章")
            return
        }
        let i = chapterIdx - 1
        Task { await loadChapter(i, startPage: 0, atEnd: true) }
    }

    /// 章末继续：最后一话停止；开了过渡卡片先展示卡片，否则直接下一章
    func continueNext() {
        if chapterIdx >= toc.count - 1 {
            showToast("已是最后一章")
            stopAutoRead()
            return
        }
        if !cfg.bool("comicAutoNext") {
            showToast("已是本章最后一页")
            stopAutoRead()
            return
        }
        if cfg.bool("comicCard") {
            showTransition(chapterIdx + 1)
        } else {
            nextChapter()
        }
    }

    private func showTransition(_ idx: Int) {
        guard idx >= 0, idx < toc.count else { nextChapter(); return }
        let title = toc[idx].title.isEmpty ? "第 \(idx + 1) 话" : toc[idx].title
        transitionTitle = title
        transitionTask?.cancel()
        transitionTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self = self, !Task.isCancelled else { return }
            if self.transitionTitle != nil, self.chapterIdx == idx - 1, !self.loadingChapter {
                self.transitionTitle = nil
                await self.loadChapter(idx, startPage: 0)
            }
        }
    }

    func onTransitionTap() {
        guard transitionTitle != nil else { return }
        transitionTask?.cancel()
        transitionTitle = nil
        let idx = min(max(chapterIdx + 1, 0), max(0, toc.count - 1))
        if !loadingChapter { Task { await loadChapter(idx, startPage: 0) } }
    }

    // MARK: - 图片加载

    func cancelPageTasks() {
        for (_, t) in pageTasks { t.cancel() }
        pageTasks.removeAll()
    }

    func loadPage(_ idx: Int) async {
        guard idx >= 0, idx < pageCount else { return }
        if pages[idx] != nil || pageFailed.contains(idx) { return }
        let uid = chapterUid
        let token = chapterToken
        let bId = bookId
        let t = Task<Void, Never> { [weak self] in
            guard let self = self else { return }
            do {
                let img = try await self.app.loadPageImage(bookId: bId, uid: uid, idx: idx)
                guard self.chapterToken == token, idx >= 0, idx < self.pages.count else { return }
                self.pages[idx] = img
                self.pageFailed.remove(idx)
            } catch {
                guard self.chapterToken == token, idx >= 0, idx < self.pages.count else { return }
                self.pageFailed.insert(idx)
            }
        }
        pageTasks[idx] = t
        await t.value
    }

    func retryPage(_ idx: Int) {
        pageFailed.remove(idx)
        Task { await loadPage(idx) }
    }

    /// 单页模式展示某一页（自动处理双页并排）
    func showPage(_ idx: Int) async {
        guard pageCount > 0 else { return }
        let clamped = min(max(idx, 0), pageCount - 1)
        let indices = spread(for: clamped)
        if let first = indices.first { page = first }
        for i in indices { await loadPage(i) }
        preloadAround(page)
        scheduleSave()
    }

    /// dir = +1 向后翻 / -1 向前翻（按阅读顺序，不是屏幕方向）
    func turn(_ dirn: Int) {
        guard cfg.mode == "paged", !loadingChapter, pageCount > 0 else { return }
        if isDouble {
            let spreads = buildSpreads()
            guard let si = spreads.firstIndex(where: { $0.contains(page) }) else { return }
            let ni = si + dirn
            if ni >= 0 && ni < spreads.count {
                let target = spreads[ni][0]
                Task { await showPage(target) }
                return
            }
        } else {
            let next = page + dirn
            if next >= 0 && next < pageCount {
                Task { await showPage(next) }
                return
            }
        }
        if dirn > 0 { continueNext() } else { prevChapter() }
    }

    func preloadAround(_ center: Int) {
        let n = cfg.preloadImages
        guard n > 0, cfg.mode == "paged" else { return }
        for k in 1...n {
            let jobs = [center + k, center - k]
            for j in jobs where j >= 0 && j < pageCount {
                if pages[j] == nil && !pageFailed.contains(j) {
                    Task { await loadPage(j) }
                }
            }
        }
    }

    private func warmNextChapters(token: Int) {
        let n = cfg.preloadChapters
        guard n > 0 else { return }
        let base = chapterIdx
        let tocCopy = toc
        for k in 1...n {
            let i = base + k
            if i >= tocCopy.count { break }
            let ch = tocCopy[i]
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(Double(k) * 1.4 * 1_000_000_000))
                guard let self = self, !self.closed, self.chapterToken == token, self.chapterIdx < i else { return }
                _ = try? await self.app.ensureChapter(bookId: self.bookId, chapter: ch)
            }
        }
    }

    // MARK: - 手势 / 点击

    func handleStageTap(x: CGFloat, width: CGFloat) {
        if transitionTitle != nil { onTransitionTap(); return }
        if sheet != nil {
            sheet = nil
            return
        }
        if cfg.mode != "paged" {
            barsVisible.toggle()
            return
        }
        let leftZone = x < width * 0.3
        let rightZone = x > width * 0.7
        let mirror = cfg.hand == "left"
        let forwardOnLeft = (cfg.dir == "rtl") != mirror
        if leftZone {
            turn(forwardOnLeft ? 1 : -1)
        } else if rightZone {
            turn(forwardOnLeft ? -1 : 1)
        } else {
            barsVisible.toggle()
        }
    }

    func handleDoubleTap() {
        guard cfg.mode == "paged", sheet == nil, transitionTitle == nil else { return }
        if cfg.doubleTap == "menu" {
            barsVisible.toggle()
            return
        }
        let next = cfg.fit == "auto" ? "width" : "auto"
        setCfg("comicFit", .str(next))
        showToast(next == "width" ? "页面适应：适应宽度" : "页面适应：适应屏幕")
    }

    func handleSwipe(dx: CGFloat, dy: CGFloat) {
        guard cfg.mode == "paged", sheet == nil, !loadingChapter, transitionTitle == nil else { return }
        if abs(dx) < 56 || abs(dx) < abs(dy) * 1.3 { return }
        let forward = (dx < 0) == (cfg.dir == "ltr")
        turn(forward ? 1 : -1)
    }

    /// 顶栏快捷按钮：在 左→右翻页 / 右→左翻页 / 上下滚动 之间轮换
    func toggleQuick() {
        if cfg.mode == "scroll" {
            setMode("paged", dir: "ltr", toast: "单页翻页 · 从左到右")
        } else if cfg.dir == "ltr" {
            setCfg("comicDir", .str("rtl"))
            showToast("单页翻页 · 从右到左")
        } else {
            setMode("scroll", dir: "ltr", toast: "上下滚动（条漫）")
        }
    }

    private func setMode(_ modeValue: String, dir dirValue: String, toast text: String) {
        app.setReaderPref("comicMode", .str(modeValue), bookId: bookId, scoped: scope == "book")
        app.setReaderPref("comicDir", .str(dirValue), bookId: bookId, scoped: scope == "book")
        refreshCfg()
        sheet = nil
        if pageCount > 0 {
            if cfg.mode == "scroll" {
                scrollCommand = ScrollCommand(page: page)
                Task { await loadPage(page) }
            } else {
                Task { await showPage(page) }
            }
        }
        showToast(text)
    }

    // MARK: - 进度

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard let self = self, !Task.isCancelled else { return }
            self.saveProgressNow()
        }
    }

    func saveProgressNow() {
        saveTask?.cancel()
        saveTask = nil
        guard chapterIdx >= 0, !chapterUid.isEmpty, !toc.isEmpty else { return }
        let total = Double(max(1, pageCount))
        let pct = min(1, max(0, (Double(chapterIdx) + (Double(page) + 1) / total) / Double(max(1, toc.count))))
        app.saveProgress(bookId: bookId, chapterUid: chapterUid, page: page, percent: pct)
    }

    /// 条漫滚动时根据各页相对位置更新当前页
    func updateVisiblePage(offsets: [Int: CGFloat], mid: CGFloat) {
        guard cfg.mode == "scroll", pageCount > 0 else { return }
        let candidates = offsets.filter { $0.value <= mid }.map { $0.key }
        let cur = candidates.max() ?? page
        let clamped = min(max(cur, 0), pageCount - 1)
        if clamped != page {
            page = clamped
            scheduleSave()
        }
    }

    // MARK: - 跳页 / 保存当前页

    @discardableResult
    func jump(to oneBased: Int) -> Bool {
        guard oneBased >= 1, oneBased <= pageCount else { return false }
        let targetPage = oneBased - 1
        if cfg.mode == "scroll" {
            page = targetPage
            scrollCommand = ScrollCommand(page: targetPage)
            scheduleSave()
        } else {
            Task { await showPage(targetPage) }
        }
        return true
    }

    /// 保存当前页到系统相册（原图）
    func saveCurrentPage() {
        let idx = page
        guard idx >= 0, idx < pages.count, let img = pages[idx] else {
            showToast("当前页尚未加载完成，无法保存")
            return
        }
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        showToast("图片已保存到系统相册")
    }

    // MARK: - 设置

    func setCfg(_ key: String, _ value: PrefValue) {
        guard ReaderDefaults.values[key] != nil else { return }
        app.setReaderPref(key, value, bookId: bookId, scoped: scope == "book")
        refreshCfg()
        applyCfgChange(key)
    }

    private func applyCfgChange(_ key: String) {
        if key == "comicMode" {
            sheet = nil
            if pageCount > 0 {
                if cfg.mode == "scroll" {
                    scrollCommand = ScrollCommand(page: page)
                    Task { await loadPage(page) }
                } else {
                    Task { await showPage(page) }
                }
            }
            showToast(cfg.mode == "scroll" ? "已切换为上下滚动（条漫）" : "已切换为单页翻页")
        } else if key == "comicDir" {
            showToast(cfg.dir == "rtl" ? "翻页方向：从右到左" : "翻页方向：从左到右")
        } else if key == "comicAutoRead" {
            if cfg.bool("comicAutoRead") {
                showToast("已开启自动阅读（每 \(cfg.autoReadSec) 秒翻页）")
            } else {
                showToast("已暂停自动阅读")
            }
        }
    }

    func stopAutoRead() {
        guard cfg.bool("comicAutoRead") else { return }
        app.setReaderPref("comicAutoRead", .bool(false), bookId: bookId, scoped: scope == "book")
        refreshCfg()
    }

    /// 设置面板芯片：`group:value`（短名走 KEYMAP，完整字段名直接用）
    func setChip(_ raw: String) {
        guard let colon = raw.firstIndex(of: ":") else { return }
        let group = String(raw[..<colon])
        let valStr = String(raw[raw.index(after: colon)...])
        let key = ReaderDefaults.keyMap[group] ?? group
        guard let def = ReaderDefaults.values[key] else { return }
        let value: PrefValue
        switch def {
        case .bool: value = .bool(valStr == "1" || valStr == "true")
        case .int: value = .int(Int(valStr) ?? 0)
        case .str: value = .str(valStr)
        }
        setCfg(key, value)
    }

    func toggleHudItem(_ item: String) {
        var cur = cfg.hudItems
        if let i = cur.firstIndex(of: item) {
            cur.remove(at: i)
        } else {
            cur.append(item)
        }
        setCfg("comicHudItems", .str(cur.joined(separator: ",")))
    }

    func resetBookScope() {
        app.resetBookPrefs(bookId)
        refreshCfg()
        showToast("已清除本书的单独设置")
    }

    func openSheet(_ name: ReaderSheet) {
        if sheet == name {
            sheet = nil
            return
        }
        sheet = name
    }

    func loadCacheInfo() {
        let ov = app.cacheOverview()
        cacheInfoText = "当前缓存 \(humanSize(ov.cacheBytes)) · 上限 \(ov.limitMb) MB"
    }

    func clearComicCache() {
        let freed = app.clearCacheKeepingCurrent(bookId: bookId, uid: chapterUid)
        showToast("已清理缓存 \(humanSize(freed))")
        loadCacheInfo()
    }

    // MARK: - 提示 / HUD / 关闭

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func hideToast() {
        toastTask?.cancel()
        toast = nil
    }

    private func initHud() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        updateClock()
        let l = UIDevice.current.batteryLevel
        batteryLevel = l >= 0 ? Int((l * 100).rounded()) : nil
        hudTask?.cancel()
        hudTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard let self = self, !Task.isCancelled else { return }
                self.updateClock()
                let lv = UIDevice.current.batteryLevel
                self.batteryLevel = lv >= 0 ? Int((lv * 100).rounded()) : nil
            }
        }
    }

    private func updateClock() {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        clock = f.string(from: Date())
    }

    private func startPathMonitor() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            DispatchQueue.main.async {
                self?.networkOnline = online
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "com.acfanbx.network"))
    }

    func hudParts() -> [String] {
        guard cfg.bool("comicHud"), pageCount > 0 else { return [] }
        var out: [String] = []
        for item in cfg.hudItems {
            switch item {
            case "page":
                out.append("\(page + 1)/\(pageCount)")
            case "chapter":
                if !chapterTitle.isEmpty { out.append(chapterTitle) }
            case "progress":
                let total = Double(max(1, pageCount))
                let pct = min(1, max(0, (Double(chapterIdx) + (Double(page) + 1) / total) / Double(max(1, toc.count))))
                out.append("全书 \(Int((pct * 100).rounded()))%")
            case "time":
                if !clock.isEmpty { out.append(clock) }
            case "battery":
                if let b = batteryLevel { out.append("电量 \(b)%") }
            case "network":
                out.append(networkOnline ? "在线" : "离线")
            default:
                break
            }
        }
        return out
    }

    func setLandscape(_ v: Bool) {
        guard landscape != v else { return }
        landscape = v
        if cfg.mode == "paged", cfg.bool("comicAutoDouble"), pageCount > 0 {
            Task { await showPage(page) }
        }
    }

    func close() {
        if closed { return }
        closed = true
        saveProgressNow()
        cancelPageTasks()
        transitionTask?.cancel()
        toastTask?.cancel()
        hudTask?.cancel()
        pathMonitor.cancel()
        app.closeReader()
    }
}
