import Foundation
import UIKit

/// 单章图片下载任务（只在主线程 / 主 Actor 上读写状态）
final class ChapterJob {
    let key: String
    let bookId: String
    let uid: String
    let cid: String
    var title: String
    let dir: URL
    var pages: [String]? = nil
    var total = 0
    var ok = 0
    var fail = 0
    var done = false
    var lastError = ""
    var files: [Int: URL] = [:]
    var task: Task<Void, Never>? = nil

    init(bookId: String, uid: String, cid: String, title: String, dir: URL) {
        self.key = bookId + "/" + uid
        self.bookId = bookId
        self.uid = uid
        self.cid = cid
        self.title = title
        self.dir = dir
    }
}

struct ChapterDirInfo {
    var bookId: String
    var uid: String
    var dir: URL
    var mtime: Double
    var size: Int64
}

func pad4(_ n: Int) -> String { String(format: "%04d", n) }

func chapterDirURL(_ bookId: String, _ uid: String) -> URL {
    DataLocations.pagesDir.appendingPathComponent(sanitizeId(bookId), isDirectory: true)
        .appendingPathComponent(sanitizeId(uid), isDirectory: true)
}

private let pageExts: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "avif"]

func readManifest(_ dir: URL) -> ChapterManifest? {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")) else { return nil }
    return try? JSONDecoder().decode(ChapterManifest.self, from: data)
}

func writeManifest(_ dir: URL, _ m: ChapterManifest) {
    if let data = try? JSONEncoder().encode(m) {
        try? data.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
    }
}

func scanPageFiles(_ dir: URL) -> [Int: URL] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [:] }
    var out: [Int: URL] = [:]
    for n in names {
        let parts = n.split(separator: ".")
        guard parts.count == 2 else { continue }
        let base = String(parts[0])
        let ext = String(parts[1]).lowercased()
        guard base.count == 4, pageExts.contains(ext), let num = Int(base), num >= 1 else { continue }
        out[num - 1] = dir.appendingPathComponent(n)
    }
    return out
}

/// 目录占用（字节）
func dirSizeBytes(_ dir: URL) -> Int64 {
    let fm = FileManager.default
    var total: Int64 = 0
    guard let en = fm.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [], errorHandler: nil) else { return 0 }
    for case let url as URL in en {
        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
    }
    return total
}

// MARK: - 章节按需缓存 / 离线下载 / 缓存上限（沿用 PC 版 library.js 的落盘结构与行为）

extension AppModel {

    func chapterKey(_ bookId: String, _ uid: String) -> String { bookId + "/" + uid }

    func isChapterComplete(bookId: String, uid: String) -> Bool {
        let dir = chapterDirURL(bookId, uid)
        guard let m = readManifest(dir), m.complete, m.ok > 0 else { return false }
        return !scanPageFiles(dir).isEmpty
    }

    /// 已完整缓存的章节 uid 列表
    func cachedChapterUids(_ bookId: String) -> Set<String> {
        let dir = DataLocations.pagesDir.appendingPathComponent(sanitizeId(bookId))
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out = Set<String>()
        for n in names where isChapterComplete(bookId: bookId, uid: n) { out.insert(n) }
        return out
    }

    /// 章节内某一页的本地文件（已落盘才返回）
    func pageFileURL(bookId: String, uid: String, idx: Int) -> URL? {
        let key = chapterKey(bookId, uid)
        if let f = jobs[key]?.files[idx], FileManager.default.fileExists(atPath: f.path) { return f }
        return scanPageFiles(chapterDirURL(bookId, uid))[idx]
    }

    /// 确保章节可读：已完整缓存直接返回；否则启动（或复用）后台下载任务，第 1 页落盘即返回（边看边下）
    func ensureChapter(bookId: String, chapter: Chapter) async throws -> ChapterLoadInfo {
        guard let b = book(bookId) else { throw GoojError.message("漫画不在书架中，请先加入书架") }
        guard let ch = b.chapters.first(where: { $0.uid == chapter.uid }) else {
            throw GoojError.message("章节不存在，请刷新目录后重试")
        }
        let dir = chapterDirURL(bookId, ch.uid)
        if let m = readManifest(dir), m.complete, m.ok > 0 {
            let files = scanPageFiles(dir)
            if !files.isEmpty {
                let count = max(files.count, (files.keys.max() ?? 0) + 1)
                var touched = m
                touched.at = nowMillis()
                writeManifest(dir, touched)
                return ChapterLoadInfo(uid: ch.uid, title: m.title.isEmpty ? ch.title : m.title, pageCount: count, cached: true, skipped: 0)
            }
        }
        let key = chapterKey(bookId, ch.uid)
        let job: ChapterJob
        if let j = jobs[key] { job = j } else { job = startChapterJob(book: b, chapter: ch) }

        var waited = 0.0
        while job.pages == nil && !job.done && waited < 30 {
            try? await Task.sleep(nanoseconds: 80_000_000)
            waited += 0.08
        }
        if job.total == 0 {
            throw GoojError.message(job.lastError.isEmpty ? "本章没有可用图片" : job.lastError)
        }
        if job.files[0] == nil && !job.done {
            var w2 = 0.0
            while job.files[0] == nil && !job.done && w2 < 60 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                w2 += 0.08
            }
        }
        if job.ok == 0 {
            throw GoojError.message("漫画页面下载失败：" + (job.lastError.isEmpty ? "所有图片均无法下载" : job.lastError))
        }
        return ChapterLoadInfo(uid: ch.uid, title: job.title.isEmpty ? ch.title : job.title, pageCount: job.total,
                               cached: false, skipped: job.fail > 0 ? job.fail : 0)
    }

    /// 读取章节某一页图片；若仍在下载则等待落盘
    func loadPageImage(bookId: String, uid: String, idx: Int) async throws -> UIImage {
        if let f = pageFileURL(bookId: bookId, uid: uid, idx: idx), let img = UIImage(contentsOfFile: f.path) { return img }
        let key = chapterKey(bookId, uid)
        if let job = jobs[key] {
            var waited = 0.0
            while waited < 60 && !job.done {
                if let f = pageFileURL(bookId: bookId, uid: uid, idx: idx), let img = UIImage(contentsOfFile: f.path) { return img }
                try? await Task.sleep(nanoseconds: 90_000_000)
                waited += 0.09
            }
            if let f = pageFileURL(bookId: bookId, uid: uid, idx: idx), let img = UIImage(contentsOfFile: f.path) { return img }
            if job.done {
                throw GoojError.message("第 \(idx + 1) 页加载失败" + (job.lastError.isEmpty ? "" : "：" + job.lastError))
            }
        }
        throw GoojError.message("漫画页面尚未加载")
    }

    /// 启动单章下载任务：取 pages 列表 → 6 并发下载到 cache/pages/<书>/<话>/0001.xxx
    func startChapterJob(book: Book, chapter: Chapter) -> ChapterJob {
        let dir = chapterDirURL(book.bookId, chapter.uid)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let job = ChapterJob(bookId: book.bookId, uid: chapter.uid, cid: chapter.cid, title: chapter.title, dir: dir)
        jobs[job.key] = job
        let bookId = book.bookId
        let cid = chapter.cid
        let chapterTitle = chapter.title
        job.task = Task { [weak self] in
            guard let self = self else { return }
            do {
                let res = try await Gooj.pages(id: bookId, cid: cid)
                let title = res.title.isEmpty ? chapterTitle : res.title
                job.title = title
                job.pages = res.images
                job.total = res.images.count
                if res.images.isEmpty {
                    job.lastError = "本章没有可用图片"
                    job.fail = 1
                    job.done = true
                    try? FileManager.default.removeItem(at: dir)
                    return
                }
                if let d = try? JSONEncoder().encode(res.images) {
                    try? d.write(to: dir.appendingPathComponent("pages.json"), options: .atomic)
                }
                let existing = scanPageFiles(dir).filter { $0.key < res.images.count }
                job.files = existing
                job.ok = existing.count
                let missing = (0..<res.images.count).filter { existing[$0] == nil }
                if !missing.isEmpty {
                    await withTaskGroup(of: (Int, Data?, String).self) { group in
                        var iter = missing.makeIterator()
                        var active = 0
                        let maxActive = min(6, missing.count)
                        func enqueueNext() -> Bool {
                            guard let idx = iter.next() else { return false }
                            let url = res.images[idx]
                            group.addTask {
                                do {
                                    let got = try await Gooj.image(url: url)
                                    return (idx, got.data, got.mime)
                                } catch {
                                    return (idx, nil, errText(error))
                                }
                            }
                            active += 1
                            return true
                        }
                        while active < maxActive && enqueueNext() {}
                        while let r = await group.next() {
                            active -= 1
                            if let data = r.1, !data.isEmpty {
                                let ext = Gooj.mimeToExt(r.2)
                                let file = dir.appendingPathComponent(pad4(r.0 + 1) + "." + ext)
                                do {
                                    try data.write(to: file, options: .atomic)
                                    job.files[r.0] = file
                                    job.ok += 1
                                } catch {
                                    job.fail += 1
                                    job.lastError = "写入缓存失败"
                                }
                            } else {
                                job.fail += 1
                                if !r.2.isEmpty { job.lastError = r.2 }
                            }
                            _ = enqueueNext()
                        }
                    }
                }
                job.done = true
                if job.ok > 0 {
                    let m = ChapterManifest(title: job.title, total: job.total, ok: job.ok, failed: job.fail, complete: true, at: nowMillis())
                    writeManifest(dir, m)
                    self.enforceCacheLimit(keepDir: dir.path)
                } else {
                    try? FileManager.default.removeItem(at: dir)
                }
            } catch {
                job.lastError = errText(error)
                job.fail = 1
                job.done = true
            }
        }
        return job
    }

    // MARK: 缓存清理 / 上限

    func cacheLimitBytes() -> Int64 { Int64(readerCfg().cacheLimitMb) * 1_048_576 }

    func allChapterDirs() -> [ChapterDirInfo] {
        let fm = FileManager.default
        var out: [ChapterDirInfo] = []
        guard let bids = try? fm.contentsOfDirectory(at: DataLocations.pagesDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return out }
        for bdir in bids {
            guard let uids = try? fm.contentsOfDirectory(at: bdir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for d in uids {
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: d.path, isDirectory: &isDir), isDir.boolValue else { continue }
                let dirMs = ((try? d.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0) * 1000
                let manAt = readManifest(d)?.at ?? 0
                out.append(ChapterDirInfo(bookId: bdir.lastPathComponent, uid: d.lastPathComponent, dir: d,
                                          mtime: max(dirMs, manAt), size: dirSizeBytes(d)))
            }
        }
        out.sort { $0.mtime < $1.mtime }
        return out
    }

    func isActiveCacheDir(_ path: String) -> Bool {
        for (_, job) in jobs where job.dir.path == path && !job.done { return true }
        return false
    }

    /// 超过上限时自动清理最久未访问的章节（保留正在阅读 / 正在下载的章节）
    func enforceCacheLimit(keepDir: String = "") {
        let limit = cacheLimitBytes()
        let dirs = allChapterDirs()
        var total = dirs.reduce(Int64(0)) { $0 + $1.size }
        if total <= limit { return }
        for d in dirs {
            if total <= limit { break }
            if !keepDir.isEmpty && d.dir.path == keepDir { continue }
            if isActiveCacheDir(d.dir.path) { continue }
            try? FileManager.default.removeItem(at: d.dir)
            total -= d.size
        }
        downloadsVersion += 1
    }

    private func removeEmptyBookDirs() {
        let fm = FileManager.default
        guard let bids = try? fm.contentsOfDirectory(at: DataLocations.pagesDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return }
        for b in bids {
            let kids = (try? fm.contentsOfDirectory(atPath: b.path)) ?? []
            if kids.isEmpty { try? fm.removeItem(at: b) }
        }
    }

    /// 清理全部缓存（不删正在下载的章节）
    @discardableResult
    func clearAllCache() -> Int64 {
        var freed: Int64 = 0
        for d in allChapterDirs() {
            if isActiveCacheDir(d.dir.path) { continue }
            do { try FileManager.default.removeItem(at: d.dir); freed += d.size } catch { /* ignore */ }
        }
        removeEmptyBookDirs()
        downloadsVersion += 1
        return freed
    }

    /// 清理漫画缓存（保留当前正在阅读的那一话，其余全部清理，与 PC 版阅读器「清理漫画缓存」一致）
    @discardableResult
    func clearCacheKeepingCurrent(bookId: String, uid: String) -> Int64 {
        let keep = chapterDirURL(bookId, uid).path
        var freed: Int64 = 0
        for d in allChapterDirs() where d.dir.path != keep {
            if isActiveCacheDir(d.dir.path) { continue }
            do { try FileManager.default.removeItem(at: d.dir); freed += d.size } catch { /* ignore */ }
        }
        removeEmptyBookDirs()
        downloadsVersion += 1
        return freed
    }

    /// 清理某一本漫画的缓存（同时取消该本的整本缓存任务）
    @discardableResult
    func clearBookCache(_ bookId: String) -> Int64 {
        if var d = downloads[bookId], d.state == "running" {
            d.state = "cancelled"
            d.currentTitle = ""
            downloads[bookId] = d
            downloadsVersion += 1
        }
        downloadTasks[bookId]?.cancel()
        let keys = jobs.keys.filter { jobs[$0]?.bookId == bookId }
        for k in keys {
            jobs[k]?.task?.cancel()
            jobs.removeValue(forKey: k)
        }
        let bdir = DataLocations.pagesDir.appendingPathComponent(sanitizeId(bookId))
        let freed = dirSizeBytes(bdir)
        try? FileManager.default.removeItem(at: bdir)
        downloadsVersion += 1
        return freed
    }

    // MARK: 整本离线下载

    func downloadSnapshot(_ bookId: String) -> DownloadState? { downloads[bookId] }

    @discardableResult
    func startDownload(_ bookId: String) -> DownloadState? {
        if let d = downloads[bookId], d.state == "running" { return d }
        guard let b = book(bookId) else { showToast("漫画不在书架中，请先加入书架"); return nil }
        guard !b.chapters.isEmpty else { showToast("目录为空，无法下载"); return nil }
        let toc = b.chapters
        let dl = DownloadState(bookId: bookId, state: "running", total: toc.count, done: 0, failed: 0, skipped: 0,
                               currentTitle: "", error: "", percent: 0)
        downloads[bookId] = dl
        downloadsVersion += 1
        let token = UUID()
        downloadTokens[bookId] = token
        downloadTasks[bookId] = Task { [weak self] in
            guard let self = self else { return }
            defer {
                if self.downloadTokens[bookId] == token {
                    self.downloadTokens.removeValue(forKey: bookId)
                    self.downloadTasks.removeValue(forKey: bookId)
                }
            }
            var consecutiveFail = 0
            for (i, ch) in toc.enumerated() {
                if Task.isCancelled { return }
                guard var cur = self.downloads[bookId], cur.state == "running" else { return }
                if self.isChapterComplete(bookId: bookId, uid: ch.uid) {
                    cur.skipped += 1
                    cur.done += 1
                    cur.percent = cur.total > 0 ? Int((Double(cur.done) / Double(cur.total) * 100).rounded()) : 0
                    self.downloads[bookId] = cur
                    if i % 5 == 0 { self.downloadsVersion += 1 }
                    continue
                }
                cur.currentTitle = ch.title
                self.downloads[bookId] = cur
                self.downloadsVersion += 1
                do {
                    try await self.downloadChapterFully(bookId: bookId, chapter: ch)
                    consecutiveFail = 0
                } catch {
                    if Task.isCancelled { return }
                    cur.failed += 1
                    consecutiveFail += 1
                    cur.error = errText(error)
                    if consecutiveFail >= 6 {
                        cur.error = "连续 \(consecutiveFail) 话下载失败，已停止：" + cur.error
                        cur.state = "error"
                        cur.currentTitle = ""
                        self.downloads[bookId] = cur
                        self.downloadsVersion += 1
                        return
                    }
                }
                guard var after = self.downloads[bookId], after.state == "running" else { return }
                after.done += 1
                after.currentTitle = ""
                after.percent = after.total > 0 ? Int((Double(after.done) / Double(after.total) * 100).rounded()) : 0
                self.downloads[bookId] = after
                self.downloadsVersion += 1
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            if var cur = self.downloads[bookId], cur.state == "running" {
                cur.state = "done"
                cur.currentTitle = ""
                cur.percent = cur.total > 0 ? Int((Double(cur.done) / Double(cur.total) * 100).rounded()) : 0
                self.downloads[bookId] = cur
                self.downloadsVersion += 1
            }
        }
        return downloads[bookId]
    }

    /// 顺序缓存一话，并等待整话图片落盘完成
    func downloadChapterFully(bookId: String, chapter: Chapter) async throws {
        let info = try await ensureChapter(bookId: bookId, chapter: chapter)
        if info.cached { return }
        let key = chapterKey(bookId, chapter.uid)
        guard let job = jobs[key] else { return }
        var waited = 0.0
        while !job.done && waited < 1800 && !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 150_000_000)
            waited += 0.15
        }
        if job.ok == 0 && job.fail > 0 {
            throw GoojError.message(job.lastError.isEmpty ? "章节下载失败" : job.lastError)
        }
    }

    @discardableResult
    func cancelDownload(_ bookId: String) -> Bool {
        guard var d = downloads[bookId], d.state == "running" else { return false }
        d.state = "cancelled"
        d.currentTitle = ""
        downloads[bookId] = d
        downloadTokens.removeValue(forKey: bookId)
        downloadTasks[bookId]?.cancel()
        downloadTasks.removeValue(forKey: bookId)
        downloadsVersion += 1
        return true
    }

    // MARK: 缓存总览

    func cacheOverview() -> CacheOverview {
        let dirs = allChapterDirs()
        var total: Int64 = 0
        var chapters = 0
        var map: [String: (uids: [String], bytes: Int64, lastAt: Double)] = [:]
        for d in dirs {
            total += d.size
            chapters += 1
            var g = map[d.bookId] ?? ([], 0, 0)
            g.uids.append(d.uid)
            g.bytes += d.size
            g.lastAt = max(g.lastAt, d.mtime)
            map[d.bookId] = g
        }
        var list: [CacheBook] = []
        for (bid, g) in map {
            let b = book(bid)
            var title = b?.title ?? bid
            if b == nil, let uid = g.uids.first, let m = readManifest(chapterDirURL(bid, uid)), !m.title.isEmpty { title = m.title }
            let totalCh = b.map { max($0.chapters.count, $0.chapterCount, g.uids.count) } ?? g.uids.count
            list.append(CacheBook(bookId: bid, title: title, cover: b?.cover ?? "", coverAlt: b?.coverAlt ?? "", inShelf: b != nil,
                                  chaptersCached: g.uids.count, chaptersTotal: totalCh, bytes: g.bytes, lastAt: g.lastAt,
                                  download: downloads[bid]))
        }
        list.sort { $0.lastAt > $1.lastAt }
        return CacheOverview(cacheBytes: total, limitMb: readerCfg().cacheLimitMb, chapters: chapters,
                             dir: DataLocations.base.appendingPathComponent("cache").path, books: list)
    }
}
