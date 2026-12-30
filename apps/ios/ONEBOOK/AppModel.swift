import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var books: [Book] = []
    @Published var sources: [BookSource] = []
    @Published var settings: AppSettings = AppSettings()
    @Published var storeCache: [String: StoreCacheEntry] = [:]
    @Published var toast: String? = nil

    private let dir: URL
    private var toastTask: Task<Void, Never>? = nil

    init() {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ONEBOOK", isDirectory: true)
        try? fm.createDirectory(at: base, withIntermediateDirectories: true)
        dir = base
        loadAll()
    }

    var appVersion: String { (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.3.1" }
    var buildNumber: String { (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "5" }

    // MARK: - 持久化

    private func fileURL(_ name: String) -> URL { dir.appendingPathComponent(name) }

    private func loadAll() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: fileURL("library.json")), let v = try? dec.decode([Book].self, from: d) { books = v }
        if let d = try? Data(contentsOf: fileURL("sources.json")), let v = try? dec.decode([BookSource].self, from: d) { sources = v }
        if let d = try? Data(contentsOf: fileURL("settings.json")), let v = try? dec.decode(AppSettings.self, from: d) { settings = v }
        if let d = try? Data(contentsOf: fileURL("cache.json")), let v = try? dec.decode([String: StoreCacheEntry].self, from: d) { storeCache = v }
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        if let d = try? JSONEncoder().encode(value) { try? d.write(to: fileURL(name), options: .atomic) }
    }

    func saveBooks() { save(books, "library.json") }
    func saveSources() { save(sources, "sources.json") }
    func saveSettings() { save(settings, "settings.json") }
    func saveCache() { save(storeCache, "cache.json") }

    // MARK: - 提示

    func showToast(_ msg: String) {
        toast = msg
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    // MARK: - 书架

    func book(id: String) -> Book? { books.first(where: { $0.id == id }) }

    @discardableResult
    func addToShelf(_ meta: BookMeta, chapters: [Chapter] = [], tocUrl: String = "") -> Book {
        if let idx = books.firstIndex(where: { $0.id == meta.id }) {
            if !chapters.isEmpty {
                books[idx].chapters = chapters
                if !tocUrl.isEmpty { books[idx].tocUrl = tocUrl }
                books[idx].updatedAt = Date().timeIntervalSince1970
                saveBooks()
            }
            return books[idx]
        }
        let b = Book.from(meta, chapters: chapters, tocUrl: tocUrl)
        books.insert(b, at: 0)
        saveBooks()
        return b
    }

    func removeBook(id: String) {
        books.removeAll(where: { $0.id == id })
        saveBooks()
    }

    func updateProgress(bookId: String, chapterIndex: Int, charOffset: Int) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        if books[idx].chapterIndex == chapterIndex && books[idx].charOffset == charOffset { return }
        books[idx].chapterIndex = chapterIndex
        books[idx].charOffset = charOffset
        books[idx].updatedAt = Date().timeIntervalSince1970
        saveBooks()
    }

    func updateChapters(bookId: String, chapters: [Chapter], tocUrl: String) {
        guard let idx = books.firstIndex(where: { $0.id == bookId }) else { return }
        books[idx].chapters = chapters
        if !tocUrl.isEmpty { books[idx].tocUrl = tocUrl }
        books[idx].updatedAt = Date().timeIntervalSince1970
        saveBooks()
    }

    // MARK: - 书源

    func setSourceEnabled(_ url: String, _ on: Bool) {
        guard let i = sources.firstIndex(where: { $0.url == url }) else { return }
        sources[i].enabled = on
        saveSources()
    }

    func removeSource(_ url: String) {
        sources.removeAll(where: { $0.url == url })
        saveSources()
    }

    func cleanFailedSources() -> Int {
        let before = sources.count
        sources.removeAll(where: { $0.health == "fail" })
        let n = before - sources.count
        if n > 0 { saveSources() }
        return n
    }

    func setHealth(_ url: String, ok: Bool, msg: String) {
        guard let i = sources.firstIndex(where: { $0.url == url }) else { return }
        sources[i].health = ok ? "ok" : "fail"
        sources[i].healthMsg = msg
        sources[i].checkedAt = Date().timeIntervalSince1970
        saveSources()
    }

    func addSources(_ list: [BookSource], name: String = "", note: String = "") -> Int {
        var added = 0
        for var s in list {
            if list.count == 1 {
                if !name.isEmpty { s.name = name }
                if !note.isEmpty { s.comment = note }
            }
            if s.name.isEmpty { s.name = URL(string: s.url)?.host ?? "未命名书源" }
            if let i = sources.firstIndex(where: { $0.url == s.url }) {
                s.enabled = sources[i].enabled
                s.health = sources[i].health
                s.healthMsg = sources[i].healthMsg
                s.checkedAt = sources[i].checkedAt
                s.addedAt = sources[i].addedAt
                sources[i] = s
            } else {
                sources.append(s)
                added += 1
            }
        }
        saveSources()
        return added
    }

    func importSources(input: String, name: String, note: String) async -> String {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "请填写书源地址或粘贴书源 JSON" }
        if !(text.hasPrefix("{") || text.hasPrefix("[")) {
            guard let u = HTTP.makeURL(text) else { return "书源地址需以 http(s):// 开头，或直接粘贴书源 JSON" }
            do {
                let res = try await HTTP.text(u.absoluteString, timeout: 20)
                text = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return "下载书源失败：\(error.localizedDescription)"
            }
        }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) else {
            return "书源内容不是有效的 JSON"
        }
        var parsed: [BookSource] = []
        if let arr = obj as? [Any] {
            for item in arr {
                if let s = BookSource.parse(item), !s.url.isEmpty { parsed.append(s) }
            }
        } else if let s = BookSource.parse(obj), !s.url.isEmpty {
            parsed.append(s)
        }
        if parsed.isEmpty { return "没有识别到可用的书源（需要 Legado 格式 JSON）" }
        let added = addSources(parsed, name: name, note: note)
        let urls = parsed.map { $0.url }
        startChecks(urls)
        return added > 0 ? "已添加 \(added) 个书源，正在检测…" : "已更新 \(parsed.count) 个书源，正在检测…"
    }

    func startChecks(_ urls: [String]? = nil) {
        let targets = sources.filter { urls == nil || urls!.contains($0.url) }
        if targets.isEmpty { return }
        for s in targets {
            if let i = sources.firstIndex(where: { $0.url == s.url }) {
                sources[i].health = "checking"
                sources[i].healthMsg = "检测中…"
            }
        }
        saveSources()
        Task { [weak self] in
            guard let self = self else { return }
            await withTaskGroup(of: (String, Bool, String).self) { group in
                for s in targets {
                    group.addTask {
                        let r = await SourceEngine.deepCheck(s)
                        return (s.url, r.ok, r.msg)
                    }
                }
                for await (url, ok, msg) in group {
                    self.setHealth(url, ok: ok, msg: msg)
                }
            }
        }
    }

    // MARK: - 书城缓存

    func storeKey(_ sourceUrl: String, _ channel: String) -> String { sourceUrl + "|" + channel }

    func cacheGet(_ key: String) -> StoreCacheEntry? { storeCache[key] }

    func cacheSet(_ key: String, books: [BookMeta]) {
        storeCache[key] = StoreCacheEntry(books: books, at: Date().timeIntervalSince1970)
        saveCache()
    }

    // MARK: - 备份

    func makeBackupFile() -> URL? {
        let bf = BackupFile(app: "ONEBOOK", version: appVersion, exportedAt: Date().timeIntervalSince1970,
                            books: books, sources: sources, settings: settings)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(bf) else { return nil }
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("onebook-backup-\(df.string(from: Date())).json")
        do {
            try data.write(to: u, options: .atomic)
            return u
        } catch { return nil }
    }

    func importBackup(data: Data) -> String {
        guard let bf = try? JSONDecoder().decode(BackupFile.self, from: data) else { return "备份文件格式不正确" }
        var newBooks = 0
        for b in bf.books {
            if let i = books.firstIndex(where: { $0.id == b.id }) {
                if b.updatedAt > books[i].updatedAt { books[i] = b }
            } else {
                books.append(b)
                newBooks += 1
            }
        }
        var newSources = 0
        for s in bf.sources {
            if let i = sources.firstIndex(where: { $0.url == s.url }) {
                if sources[i].health == "unknown" { sources[i] = s }
            } else {
                sources.append(s)
                newSources += 1
            }
        }
        saveBooks()
        saveSources()
        return "已恢复：新增 \(newBooks) 本书、\(newSources) 个书源（设置未覆盖）"
    }

    // MARK: - 检查更新

    func checkUpdate() async -> UpdateInfo? {
        guard let res = try? await HTTP.send(url: "https://onebookreader.click/update.json", timeout: 10) else { return nil }
        return try? JSONDecoder().decode(UpdateInfo.self, from: res.data)
    }
}
