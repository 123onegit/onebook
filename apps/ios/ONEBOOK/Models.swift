import Foundation
import SwiftUI

// MARK: - 基础字段工具

func anyStr(_ v: Any?) -> String {
    guard let v = v else { return "" }
    if v is NSNull { return "" }
    if let s = v as? String { return s == "null" ? "" : s }
    if let n = v as? NSNumber { return n.stringValue }
    return "\(v)"
}

func anyStrOrArray(_ v: Any?) -> String {
    guard let v = v else { return "" }
    if let arr = v as? [Any] { return arr.map { anyStr($0) }.filter { !$0.isEmpty }.joined(separator: ",") }
    if let d = v as? [String: Any] { return (try? JSONSerialization.data(withJSONObject: d)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    return anyStr(v)
}

func anyDict(_ v: Any?) -> [String: Any] {
    if let d = v as? [String: Any] { return d }
    if let d = v as? NSDictionary { var out: [String: Any] = [:]; for (k, val) in d { if let ks = k as? String { out[ks] = val } }; return out }
    return [:]
}

// MARK: - 章节 / 书籍

struct Chapter: Codable, Identifiable, Hashable {
    var index: Int
    var title: String
    var url: String
    var id: Int { index }
}

struct BookMeta: Codable, Hashable, Identifiable {
    var title: String = ""
    var author: String = ""
    var cover: String = ""
    var intro: String = ""
    var kind: String = ""
    var wordCount: String = ""
    var lastChapter: String = ""
    var bookUrl: String = ""
    var sourceUrl: String = ""
    var sourceName: String = ""

    var id: String { sourceUrl + "|" + bookUrl }
}

struct Book: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var author: String
    var cover: String
    var intro: String
    var kind: String
    var wordCount: String
    var lastChapter: String
    var sourceUrl: String
    var sourceName: String
    var bookUrl: String
    var tocUrl: String
    var chapters: [Chapter]
    var chapterIndex: Int
    var charOffset: Int
    var addedAt: Double
    var updatedAt: Double

    static func from(_ meta: BookMeta, chapters: [Chapter], tocUrl: String) -> Book {
        let now = Date().timeIntervalSince1970
        return Book(id: meta.id, title: meta.title, author: meta.author, cover: meta.cover, intro: meta.intro,
                    kind: meta.kind, wordCount: meta.wordCount, lastChapter: meta.lastChapter,
                    sourceUrl: meta.sourceUrl, sourceName: meta.sourceName, bookUrl: meta.bookUrl,
                    tocUrl: tocUrl, chapters: chapters, chapterIndex: 0, charOffset: 0,
                    addedAt: now, updatedAt: now)
    }

    var currentChapterTitle: String {
        if chapterIndex >= 0 && chapterIndex < chapters.count { return chapters[chapterIndex].title }
        return ""
    }
}

// MARK: - 书源规则

struct SearchRule: Codable, Hashable {
    var bookList: String = ""
    var name: String = ""
    var author: String = ""
    var kind: String = ""
    var wordCount: String = ""
    var lastChapter: String = ""
    var intro: String = ""
    var coverUrl: String = ""
    var bookUrl: String = ""
    var checkKeyWord: String = ""
}

struct BookInfoRule: Codable, Hashable {
    var initRule: String = ""
    var name: String = ""
    var author: String = ""
    var kind: String = ""
    var wordCount: String = ""
    var lastChapter: String = ""
    var intro: String = ""
    var coverUrl: String = ""
    var tocUrl: String = ""

    enum CodingKeys: String, CodingKey {
        case initRule = "init"
        case name, author, kind, wordCount, lastChapter, intro, coverUrl, tocUrl
    }
}

struct TocRule: Codable, Hashable {
    var chapterList: String = ""
    var chapterName: String = ""
    var chapterUrl: String = ""
    var nextTocUrl: String = ""
}

struct ContentRule: Codable, Hashable {
    var content: String = ""
    var title: String = ""
    var nextContentUrl: String = ""
    var sourceRegex: String = ""
    var replaceRegex: String = ""
}

struct BookSource: Codable, Hashable, Identifiable {
    var url: String
    var name: String
    var group: String
    var comment: String
    var enabled: Bool
    var enabledExplore: Bool
    var header: String
    var searchUrl: String
    var exploreUrl: String
    var ruleSearch: SearchRule
    var ruleExplore: SearchRule
    var ruleBookInfo: BookInfoRule
    var ruleToc: TocRule
    var ruleContent: ContentRule
    var health: String
    var healthMsg: String
    var checkedAt: Double
    var addedAt: Double

    var id: String { url }
}

extension BookSource {
    static func looksLikeSource(_ d: [String: Any]) -> Bool {
        if d["bookSourceUrl"] != nil || d["url"] != nil { return true }
        if d["bookSourceName"] != nil && (d["ruleSearch"] != nil || d["searchUrl"] != nil) { return true }
        return false
    }

    static func parse(_ input: Any) -> BookSource? {
        guard let o = input as? [String: Any] else { return nil }
        guard looksLikeSource(o) || o["bookSourceName"] != nil || o["ruleToc"] != nil else { return nil }
        let info = anyDict(o["ruleBookInfo"])
        let toc = anyDict(o["ruleToc"])
        let content = anyDict(o["ruleContent"])

        func normSearch(_ raw: Any?) -> SearchRule {
            let x = anyDict(raw)
            func pick(_ a: String, _ b: String) -> String {
                let va = anyStr(x[a]).trimmingCharacters(in: .whitespacesAndNewlines)
                return va.isEmpty ? anyStr(x[b]).trimmingCharacters(in: .whitespacesAndNewlines) : va
            }
            return SearchRule(bookList: pick("bookList", "list"), name: anyStr(x["name"]), author: anyStr(x["author"]),
                              kind: anyStr(x["kind"]), wordCount: anyStr(x["wordCount"]), lastChapter: anyStr(x["lastChapter"]),
                              intro: anyStr(x["intro"]), coverUrl: pick("coverUrl", "cover"), bookUrl: pick("bookUrl", "detail"),
                              checkKeyWord: anyStr(x["checkKeyWord"]))
        }

        let url = (anyStr(o["bookSourceUrl"]) + "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalUrl = url.isEmpty ? anyStr(o["url"]).trimmingCharacters(in: .whitespacesAndNewlines) : url
        var name = anyStr(o["bookSourceName"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = anyStr(o["name"]).trimmingCharacters(in: .whitespacesAndNewlines) }
        let group = anyStrOrArray(o["bookSourceGroup"]).isEmpty ? anyStrOrArray(o["group"]) : anyStrOrArray(o["bookSourceGroup"])

        return BookSource(
            url: finalUrl,
            name: name,
            group: group,
            comment: anyStr(o["bookSourceComment"]),
            enabled: (o["enabled"] as? Bool) ?? true,
            enabledExplore: (o["enabledExplore"] as? Bool) ?? false,
            header: anyStr(o["header"]),
            searchUrl: anyStr(o["searchUrl"]),
            exploreUrl: anyStr(o["exploreUrl"]),
            ruleSearch: normSearch(o["ruleSearch"]),
            ruleExplore: normSearch(o["ruleExplore"]),
            ruleBookInfo: BookInfoRule(
                initRule: anyStr(info["init"]), name: anyStr(info["name"]), author: anyStr(info["author"]),
                kind: anyStr(info["kind"]), wordCount: anyStr(info["wordCount"]), lastChapter: anyStr(info["lastChapter"]),
                intro: anyStr(info["intro"]),
                coverUrl: anyStr(info["coverUrl"]).isEmpty ? anyStr(info["cover"]) : anyStr(info["coverUrl"]),
                tocUrl: anyStr(info["tocUrl"])),
            ruleToc: TocRule(
                chapterList: anyStr(toc["chapterList"]).isEmpty ? anyStr(toc["list"]) : anyStr(toc["chapterList"]),
                chapterName: anyStr(toc["chapterName"]).isEmpty ? anyStr(toc["name"]) : anyStr(toc["chapterName"]),
                chapterUrl: anyStr(toc["chapterUrl"]).isEmpty ? anyStr(toc["url"]) : anyStr(toc["chapterUrl"]),
                nextTocUrl: anyStr(toc["nextTocUrl"]).isEmpty ? anyStr(toc["next"]) : anyStr(toc["nextTocUrl"])),
            ruleContent: ContentRule(
                content: anyStr(content["content"]),
                title: anyStr(content["title"]),
                nextContentUrl: anyStr(content["nextContentUrl"]).isEmpty ? anyStr(content["next"]) : anyStr(content["nextContentUrl"]),
                sourceRegex: anyStr(content["sourceRegex"]),
                replaceRegex: anyStr(content["replaceRegex"])),
            health: "unknown",
            healthMsg: "",
            checkedAt: 0,
            addedAt: Date().timeIntervalSince1970)
    }

    func toLegadoJSON() -> [String: Any] {
        var d: [String: Any] = [:]
        d["bookSourceUrl"] = url
        d["bookSourceName"] = name
        d["bookSourceGroup"] = group
        d["bookSourceComment"] = comment
        d["enabled"] = enabled
        d["enabledExplore"] = enabledExplore
        d["header"] = header
        d["searchUrl"] = searchUrl
        d["exploreUrl"] = exploreUrl
        d["ruleSearch"] = ["bookList": ruleSearch.bookList, "name": ruleSearch.name, "author": ruleSearch.author,
                           "kind": ruleSearch.kind, "wordCount": ruleSearch.wordCount, "lastChapter": ruleSearch.lastChapter,
                           "intro": ruleSearch.intro, "coverUrl": ruleSearch.coverUrl, "bookUrl": ruleSearch.bookUrl,
                           "checkKeyWord": ruleSearch.checkKeyWord]
        d["ruleExplore"] = ["bookList": ruleExplore.bookList, "name": ruleExplore.name, "author": ruleExplore.author,
                            "kind": ruleExplore.kind, "wordCount": ruleExplore.wordCount, "lastChapter": ruleExplore.lastChapter,
                            "intro": ruleExplore.intro, "coverUrl": ruleExplore.coverUrl, "bookUrl": ruleExplore.bookUrl,
                            "checkKeyWord": ruleExplore.checkKeyWord]
        d["ruleBookInfo"] = ["init": ruleBookInfo.initRule, "name": ruleBookInfo.name, "author": ruleBookInfo.author,
                             "kind": ruleBookInfo.kind, "wordCount": ruleBookInfo.wordCount, "lastChapter": ruleBookInfo.lastChapter,
                             "intro": ruleBookInfo.intro, "coverUrl": ruleBookInfo.coverUrl, "tocUrl": ruleBookInfo.tocUrl]
        d["ruleToc"] = ["chapterList": ruleToc.chapterList, "chapterName": ruleToc.chapterName,
                        "chapterUrl": ruleToc.chapterUrl, "nextTocUrl": ruleToc.nextTocUrl]
        d["ruleContent"] = ["content": ruleContent.content, "title": ruleContent.title,
                            "nextContentUrl": ruleContent.nextContentUrl, "sourceRegex": ruleContent.sourceRegex,
                            "replaceRegex": ruleContent.replaceRegex]
        return d
    }
}

// MARK: - 设置

struct AppSettings: Codable, Equatable {
    var fontSize: Double = 19
    var lineSpacing: Double = 8
    var themeIndex: Int = 0
    var fontFamily: Int = 0
    var ttsEngine: String = "edge"
    var ttsVoice: String = "晓晓 温柔"
    var ttsRate: Double = 1.0
    var ttsAutoNext: Bool = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = (try? c.decode(Double.self, forKey: .fontSize)) ?? 19
        lineSpacing = (try? c.decode(Double.self, forKey: .lineSpacing)) ?? 8
        themeIndex = (try? c.decode(Int.self, forKey: .themeIndex)) ?? 0
        fontFamily = (try? c.decode(Int.self, forKey: .fontFamily)) ?? 0
        ttsEngine = (try? c.decode(String.self, forKey: .ttsEngine)) ?? "edge"
        ttsVoice = (try? c.decode(String.self, forKey: .ttsVoice)) ?? "晓晓 温柔"
        ttsRate = (try? c.decode(Double.self, forKey: .ttsRate)) ?? 1.0
        ttsAutoNext = (try? c.decode(Bool.self, forKey: .ttsAutoNext)) ?? true
    }
}

struct ReadingTheme: Identifiable {
    let id: Int
    let name: String
    let bg: Color
    let fg: Color
}

// MARK: - 缓存 / 备份 / 更新

struct StoreCacheEntry: Codable {
    var books: [BookMeta]
    var at: Double
}

struct BackupFile: Codable {
    var app: String
    var version: String
    var exportedAt: Double
    var books: [Book]
    var sources: [BookSource]
    var settings: AppSettings
}

struct UpdateInfo: Codable {
    var latest: String
    var releasedAt: String?
    var page: String?
    var notes: [String]?
}
