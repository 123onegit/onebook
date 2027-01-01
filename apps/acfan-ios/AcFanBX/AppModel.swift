import Foundation
import SwiftUI

func sanitizeId(_ s: String) -> String {
    String(s.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }.prefix(64))
}

/// 应用模型：本地仓库（data.json）、书架、偏好、详情缓存、首页分页缓存、搜索历史
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var books: [Book] = []
    @Published var progress: [String: Progress] = [:]
    @Published var prefs: Prefs = Prefs()
    @Published var meta: [String: MetaEntry] = [:]
    @Published var storeCache: [String: StoreCacheEntry] = [:]
    @Published var downloads: [String: DownloadState] = [:]
    @Published var downloadsVersion: Int = 0
    @Published var toast: String? = nil
    @Published var selectedTab: Int = 0
    @Published var readerTarget: ReaderTarget? = nil
    @Published var updateDialog: UpdateDialog? = nil
    @Published var updateBusy: Bool = false
    @Published var resetToken: UUID = UUID()

    // 章节下载任务（ComicLibrary.swift 使用）
    var jobs: [String: ChapterJob] = [:]
    var downloadTasks: [String: Task<Void, Never>] = [:]
    var downloadTokens: [String: UUID] = [:]

    private var saveTask: Task<Void, Never>? = nil
    private var toastTask: Task<Void, Never>? = nil

    init() {
        load()
    }

    var appVersion: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.1.3" }
    var buildNumber: String { (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "1" }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: DataLocations.dataFile) else { return }
        if let d = try? JSONDecoder().decode(PersistedData.self, from: data) {
            books = d.books
            progress = d.progress
            prefs = d.prefs
            meta = d.meta
            storeCache = d.storeCache
        } else {
            let bak = DataLocations.base.appendingPathComponent("data.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: DataLocations.dataFile, to: bak)
        }
    }

    /// 防抖落盘（120ms）
    func save() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self = self, !Task.isCancelled else { return }
            self.saveTask = nil
            self.flush()
        }
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        let d = PersistedData(books: books, progress: progress, prefs: prefs, meta: meta, storeCache: storeCache)
        if let data = try? JSONEncoder().encode(d) {
            try? data.write(to: DataLocations.dataFile, options: .atomic)
        }
    }

    // MARK: - 提示 / 导航

    func showToast(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func openReader(bookId: String) {
        readerTarget = ReaderTarget(bookId: bookId)
    }

    func openReader(bookId: String, chapterUid: String, page: Int = 0, atEnd: Bool = false) {
        readerTarget = ReaderTarget(bookId: bookId, chapterUid: chapterUid, page: page, atEnd: atEnd)
    }

    func closeReader() {
        readerTarget = nil
    }

    // MARK: - 书架

    func book(_ id: String) -> Book? { books.first(where: { $0.bookId == id }) }

    var shelfList: [ShelfSummary] {
        let list: [ShelfSummary] = books.map { b in
            let p = progress[b.bookId]
            var idx = -1
            var title = ""
            if let uid = p?.chapterUid, let i = b.chapters.firstIndex(where: { $0.uid == uid }) {
                idx = i
                title = b.chapters[i].title
            }
            let has = p != nil && idx >= 0
            return ShelfSummary(book: b, chapterIdx: idx, chapterTitle: title,
                                pageIndex: max(0, p?.page ?? 0),
                                percent: min(1, max(0, p?.percent ?? 0)), hasProgress: has)
        }
        return list.sorted { a, b in
            if a.book.isTop != b.book.isTop { return a.book.isTop }
            let ta = a.book.lastReadAt > 0 ? a.book.lastReadAt : a.book.addedAt
            let tb = b.book.lastReadAt > 0 ? b.book.lastReadAt : b.book.addedAt
            return ta > tb
        }
    }

    /// 加入书架（已在书架则更新元数据与目录，保留加入时间 / 置顶 / 阅读进度）
    @discardableResult
    func addToShelf(info: MangaInfo, chapters: [Chapter]) -> Book? {
        let bid = sanitizeId(info.id)
        guard bid.range(of: "^[A-Za-z0-9_-]{2,48}$", options: .regularExpression) != nil else { return nil }
        let now = nowMillis()
        if let i = books.firstIndex(where: { $0.bookId == bid }) {
            let old = books[i]
            books[i].title = info.title.isEmpty ? old.title : info.title
            books[i].author = info.author
            if !info.cover.isEmpty { books[i].cover = info.cover }
            if !info.altCover.isEmpty { books[i].coverAlt = info.altCover }
            books[i].kind = info.kind
            books[i].kindList = info.kindList
            books[i].intro = info.intro
            books[i].lastChapter = info.lastChapter.isEmpty ? old.lastChapter : info.lastChapter
            books[i].status = info.status
            if !chapters.isEmpty {
                books[i].chapters = chapters
                books[i].chapterCount = chapters.count
            }
            books[i].metaAt = now
            save()
            return books[i]
        }
        let b = Book(bookId: bid, title: info.title.isEmpty ? "未命名漫画" : info.title, author: info.author,
                     cover: info.cover.isEmpty ? info.altCover : info.cover,
                     coverAlt: info.cover.isEmpty ? "" : info.altCover,
                     kind: info.kind, kindList: info.kindList, intro: info.intro, lastChapter: info.lastChapter,
                     status: info.status, sources: info.sourceCount,
                     chapterCount: chapters.isEmpty ? info.chapterCount : chapters.count,
                     addedAt: now, lastReadAt: 0, isTop: false, metaAt: now, chapters: chapters)
        books.append(b)
        save()
        return b
    }

    func setTop(_ bookId: String, _ isTop: Bool) {
        guard let i = books.firstIndex(where: { $0.bookId == bookId }) else { return }
        books[i].isTop = isTop
        save()
    }

    func removeFromShelf(_ bookId: String) {
        _ = clearBookCache(bookId)
        books.removeAll(where: { $0.bookId == bookId })
        progress.removeValue(forKey: bookId)
        save()
    }

    /// 刷新目录（重新拉取详情 + 完整目录），同步刷新详情缓存
    func refreshToc(_ bookId: String) async throws -> (chapterCount: Int, lastChapter: String) {
        guard let i = books.firstIndex(where: { $0.bookId == bookId }) else { throw GoojError.message("漫画不在书架中") }
        let fresh = try await Gooj.detail(id: bookId)
        if !fresh.chapters.isEmpty { books[i].chapters = fresh.chapters }
        if !fresh.info.lastChapter.isEmpty { books[i].lastChapter = fresh.info.lastChapter }
        books[i].chapterCount = books[i].chapters.count
        books[i].metaAt = nowMillis()
        if var m = meta[bookId] {
            m.info.lastChapter = books[i].lastChapter
            m.info.chapterCount = books[i].chapters.count
            m.chapters = books[i].chapters
            m.at = nowMillis()
            meta[bookId] = m
        }
        save()
        return (books[i].chapters.count, books[i].lastChapter)
    }

    // MARK: - 详情（点开即缓存，断网 / 离线回退本地详情缓存）

    func detail(id: String, altCover: String = "") async throws -> DetailResult {
        let bidInput = id.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let fresh = try await Gooj.detail(id: bidInput)
            var info = fresh.info
            let netChapters = fresh.chapters
            let bookId = sanitizeId(info.id.isEmpty ? bidInput : info.id)
            let existing = book(bookId)
            let altCandidate = altCover.trimmingCharacters(in: .whitespacesAndNewlines)
            let alt: String
            if altCandidate.isEmpty {
                alt = existing.map { $0.coverAlt.isEmpty ? $0.cover : $0.coverAlt } ?? ""
            } else {
                alt = altCandidate
            }
            info.altCover = (alt != info.cover) ? alt : ""
            if let i = books.firstIndex(where: { $0.bookId == bookId }) {
                books[i].title = info.title
                books[i].author = info.author
                if !info.cover.isEmpty { books[i].cover = info.cover }
                books[i].kind = info.kind
                books[i].kindList = info.kindList
                books[i].intro = info.intro
                if !info.lastChapter.isEmpty { books[i].lastChapter = info.lastChapter }
                books[i].status = info.status
                if !info.altCover.isEmpty { books[i].coverAlt = info.altCover }
                if !netChapters.isEmpty {
                    let old = books[i].chapters
                    let same = old.count == netChapters.count && zip(old, netChapters).allSatisfy { $0.uid == $1.uid && $0.title == $1.title }
                    if !same { books[i].chapters = netChapters }
                    books[i].chapterCount = netChapters.count
                }
                books[i].metaAt = nowMillis()
                save()
            }
            let shelfBook = book(bookId)
            let inShelf = shelfBook != nil
            if inShelf, info.altCover.isEmpty, let sb = shelfBook, !sb.cover.isEmpty, sb.cover != info.cover {
                info.altCover = sb.cover
            }
            var chapters = netChapters
            if let sb = shelfBook, !sb.chapters.isEmpty { chapters = sb.chapters }
            var metaInfo = info
            metaInfo.offline = false
            putMeta(bookId, info: metaInfo, chapters: chapters)
            save()
            let cachedCount = chapters.filter { isChapterComplete(bookId: bookId, uid: $0.uid) }.count
            return DetailResult(info: info, chapters: chapters, inShelf: inShelf, bookId: bookId,
                                progress: progress[bookId], cachedCount: cachedCount, offline: false)
        } catch {
            let netErr = error
            let valid = bidInput.range(of: "^[A-Za-z0-9_-]{2,48}$", options: .regularExpression) != nil
            let cached = meta[bidInput] ?? meta[sanitizeId(bidInput)]
            guard valid, let hit = cached else { throw netErr }
            let bookId = sanitizeId(hit.info.id.isEmpty ? bidInput : hit.info.id)
            if meta[bidInput] != nil || meta[bookId] != nil {
                if meta[bidInput] != nil { meta[bidInput]?.at = nowMillis() }
                if meta[bookId] != nil { meta[bookId]?.at = nowMillis() }
            }
            var info = hit.info
            info.offline = true
            let alt = altCover.trimmingCharacters(in: .whitespacesAndNewlines)
            if !alt.isEmpty && alt != info.cover {
                info.altCover = alt
            } else if info.altCover.isEmpty, let sb = book(bookId), !sb.coverAlt.isEmpty {
                info.altCover = sb.coverAlt
            }
            let shelfBook = book(bookId)
            var chapters = hit.chapters
            if let sb = shelfBook, !sb.chapters.isEmpty { chapters = sb.chapters }
            let cachedCount = chapters.filter { isChapterComplete(bookId: bookId, uid: $0.uid) }.count
            save()
            return DetailResult(info: info, chapters: chapters, inShelf: shelfBook != nil, bookId: bookId,
                                progress: progress[bookId], cachedCount: cachedCount, offline: true)
        }
    }

    /// 详情缓存（LRU 保留最近打开的 80 本）
    private func putMeta(_ id: String, info: MangaInfo, chapters: [Chapter]) {
        meta[id] = MetaEntry(info: info, chapters: chapters, at: nowMillis())
        if meta.count > 80 {
            let sorted = meta.sorted { $0.value.at < $1.value.at }
            for (k, _) in sorted.prefix(meta.count - 80) where k != id {
                meta.removeValue(forKey: k)
            }
        }
    }

    // MARK: - 阅读进度

    func saveProgress(bookId: String, chapterUid: String, page: Int, percent: Double) {
        progress[bookId] = Progress(chapterUid: chapterUid, page: max(0, page), percent: min(1, max(0, percent)), at: nowMillis())
        if let i = books.firstIndex(where: { $0.bookId == bookId }) {
            books[i].lastReadAt = nowMillis()
        }
        save()
    }

    // MARK: - 偏好（全局默认 + 单本覆盖）

    func readerCfg(bookId: String? = nil) -> ReaderCfg {
        var v = ReaderDefaults.values
        for (k, val) in prefs.reader where v[k] != nil { v[k] = val }
        if let bid = bookId, let bp = prefs.bookPrefs[bid] {
            for (k, val) in bp where v[k] != nil { v[k] = val }
        }
        return ReaderCfg(values: v)
    }

    func setReaderPref(_ key: String, _ value: PrefValue, bookId: String? = nil, scoped: Bool = false) {
        guard ReaderDefaults.values[key] != nil else { return }
        if scoped, let bid = bookId {
            var bp = prefs.bookPrefs[bid] ?? [:]
            bp[key] = value
            prefs.bookPrefs[bid] = bp
        } else {
            prefs.reader[key] = value
        }
        save()
    }

    func resetBookPrefs(_ bookId: String) {
        prefs.bookPrefs.removeValue(forKey: bookId)
        save()
    }

    func categoryTitle(_ key: String) -> String {
        Gooj.categories.first(where: { $0.key == key })?.title ?? key
    }

    // MARK: - 搜索历史

    func addSearch(_ q: String) {
        let s = String(q.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !s.isEmpty else { return }
        prefs.searches = Array(([s] + prefs.searches.filter { $0 != s }).prefix(12))
        save()
    }

    func clearSearches() {
        prefs.searches = []
        save()
    }

    // MARK: - 首页分页缓存（栏目@页码，LRU 60 页）

    func storeCacheGet(_ cat: String, _ page: Int) -> StoreCacheEntry? {
        storeCache["\(cat)@\(page)"]
    }

    func storeCacheSet(_ cat: String, _ page: Int, _ res: BrowseResult) {
        let key = "\(cat)@\(page)"
        storeCache[key] = StoreCacheEntry(items: res.items, total: res.total, totalPages: res.totalPages, page: res.page, at: nowMillis())
        if storeCache.count > 60 {
            let sorted = storeCache.sorted { $0.value.at < $1.value.at }
            for (k, _) in sorted.prefix(storeCache.count - 60) where k != key {
                storeCache.removeValue(forKey: k)
            }
        }
        save()
    }

    // MARK: - 清空全部数据

    func resetAllData() {
        for (_, t) in downloadTasks { t.cancel() }
        downloadTasks.removeAll()
        downloadTokens.removeAll()
        downloads.removeAll()
        jobs.removeAll()
        let fm = FileManager.default
        if let kids = try? fm.contentsOfDirectory(at: DataLocations.pagesDir, includingPropertiesForKeys: nil) {
            for u in kids { try? fm.removeItem(at: u) }
        }
        if let kids = try? fm.contentsOfDirectory(at: DataLocations.coversDir, includingPropertiesForKeys: nil) {
            for u in kids { try? fm.removeItem(at: u) }
        }
        CoverCache.shared.clearMemory()
        books = []
        progress = [:]
        meta = [:]
        storeCache = [:]
        prefs = Prefs()
        flush()
        downloadsVersion += 1
        selectedTab = 0
        resetToken = UUID()
    }
}
