import Foundation

// MARK: - 字段工具

func anyStr(_ v: Any?) -> String {
    guard let v = v else { return "" }
    if v is NSNull { return "" }
    if let s = v as? String { return s == "null" ? "" : s }
    if let n = v as? NSNumber { return n.stringValue }
    return "\(v)"
}

// MARK: - 内容源数据

struct MangaItem: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var author: String = ""
    var cover: String = ""
    var kind: String = ""
    var kindList: [String] = []
    var lastChapter: String = ""
    var intro: String = ""
    var url: String = ""
    var sources: Int = 0
}

struct Chapter: Codable, Hashable, Identifiable {
    var uid: String
    var cid: String
    var title: String
    var url: String = ""
    var id: String { uid }
}

struct MangaInfo: Codable, Hashable {
    var id: String = ""
    var title: String = ""
    var author: String = ""
    var cover: String = ""
    var altCover: String = ""
    var intro: String = ""
    var kind: String = ""
    var kindList: [String] = []
    var lastChapter: String = ""
    var status: String = ""
    var source: String = ""
    var sourceCount: Int = 0
    var chapterCount: Int = 0
    var offline: Bool = false
}

struct Book: Codable, Hashable, Identifiable {
    var bookId: String
    var title: String
    var author: String = ""
    var cover: String = ""
    var coverAlt: String = ""
    var kind: String = ""
    var kindList: [String] = []
    var intro: String = ""
    var lastChapter: String = ""
    var status: String = ""
    var sources: Int = 0
    var chapterCount: Int = 0
    var addedAt: Double = 0
    var lastReadAt: Double = 0
    var isTop: Bool = false
    var metaAt: Double = 0
    var chapters: [Chapter] = []
    var id: String { bookId }

    init(bookId: String, title: String, author: String = "", cover: String = "", coverAlt: String = "", kind: String = "",
         kindList: [String] = [], intro: String = "", lastChapter: String = "", status: String = "", sources: Int = 0,
         chapterCount: Int = 0, addedAt: Double = 0, lastReadAt: Double = 0, isTop: Bool = false, metaAt: Double = 0,
         chapters: [Chapter] = []) {
        self.bookId = bookId; self.title = title; self.author = author; self.cover = cover; self.coverAlt = coverAlt
        self.kind = kind; self.kindList = kindList; self.intro = intro; self.lastChapter = lastChapter
        self.status = status; self.sources = sources; self.chapterCount = chapterCount; self.addedAt = addedAt
        self.lastReadAt = lastReadAt; self.isTop = isTop; self.metaAt = metaAt; self.chapters = chapters
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookId = (try? c.decode(String.self, forKey: .bookId)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? "未命名漫画"
        author = (try? c.decode(String.self, forKey: .author)) ?? ""
        cover = (try? c.decode(String.self, forKey: .cover)) ?? ""
        coverAlt = (try? c.decode(String.self, forKey: .coverAlt)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        kindList = (try? c.decode([String].self, forKey: .kindList)) ?? []
        intro = (try? c.decode(String.self, forKey: .intro)) ?? ""
        lastChapter = (try? c.decode(String.self, forKey: .lastChapter)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
        sources = (try? c.decode(Int.self, forKey: .sources)) ?? 0
        chapterCount = (try? c.decode(Int.self, forKey: .chapterCount)) ?? 0
        addedAt = (try? c.decode(Double.self, forKey: .addedAt)) ?? 0
        lastReadAt = (try? c.decode(Double.self, forKey: .lastReadAt)) ?? 0
        isTop = (try? c.decode(Bool.self, forKey: .isTop)) ?? false
        metaAt = (try? c.decode(Double.self, forKey: .metaAt)) ?? 0
        chapters = (try? c.decode([Chapter].self, forKey: .chapters)) ?? []
    }
}

struct Progress: Codable, Hashable {
    var chapterUid: String
    var page: Int
    var percent: Double
    var at: Double
}

struct MetaEntry: Codable {
    var info: MangaInfo
    var chapters: [Chapter]
    var at: Double
}

struct StoreCacheEntry: Codable {
    var items: [MangaItem]
    var total: Int
    var totalPages: Int
    var page: Int
    var at: Double
}

struct BrowseResult {
    var items: [MangaItem]
    var total: Int
    var page: Int
    var pageSize: Int
    var totalPages: Int
}

// MARK: - 偏好（与 PC 端 comic_* / comic* 同名字段）

enum PrefValue: Codable, Equatable {
    case bool(Bool)
    case int(Int)
    case str(String)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int.self) { self = .int(i); return }
        if let s = try? c.decode(String.self) { self = .str(s); return }
        throw DecodingError.typeMismatch(PrefValue.self, DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "unsupported pref value"))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .str(let s): try c.encode(s)
        }
    }

    var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
    var intValue: Int? { if case .int(let i) = self { return i }; return nil }
    var strValue: String? { if case .str(let s) = self { return s }; return nil }
}

enum ReaderDefaults {
    static let values: [String: PrefValue] = [
        "comicMode": .str("scroll"),
        "comicDir": .str("ltr"),
        "comicFit": .str("auto"),
        "comicDoublePage": .bool(false),
        "comicAutoDouble": .bool(false),
        "comicSeamless": .bool(true),
        "comicFirstBlank": .bool(false),
        "comicSidePad": .int(0),
        "comicBg": .str("dark"),
        "comicBrightness": .int(100),
        "comicFilter": .int(0),
        "comicHud": .bool(true),
        "comicHudPos": .str("top"),
        "comicHudItems": .str("page,chapter,time,progress"),
        "comicAnim": .bool(true),
        "comicDoubleTap": .str("zoom"),
        "comicHand": .str("right"),
        "comicReverseKeys": .bool(false),
        "comicVolumeKeys": .bool(true),
        "comicPreloadImages": .int(2),
        "comicPreloadChapters": .int(1),
        "comicAutoNext": .bool(true),
        "comicCard": .bool(true),
        "comicPullChapter": .bool(true),
        "comicAutoRead": .bool(false),
        "comicAutoReadSec": .int(8),
        "comicWebtoonStep": .int(80),
        "comicWebtoonLimit": .bool(true),
        "comicChaptersDesc": .bool(false),
        "comicCacheLimitMb": .int(512),
    ]

    /// 漫画设置面板短名 → 完整字段名
    static let keyMap: [String: String] = [
        "mode": "comicMode", "dir": "comicDir", "fit": "comicFit", "double": "comicDoublePage",
        "autodouble": "comicAutoDouble", "seamless": "comicSeamless", "firstblank": "comicFirstBlank",
        "bg": "comicBg", "hud": "comicHud", "hudpos": "comicHudPos", "anim": "comicAnim",
        "dbltap": "comicDoubleTap", "hand": "comicHand", "revkeys": "comicReverseKeys",
        "autonext": "comicAutoNext", "card": "comicCard", "pull": "comicPullChapter",
        "auto": "comicAutoRead", "limit": "comicWebtoonLimit", "desc": "comicChaptersDesc",
    ]
}

struct ReaderCfg {
    var values: [String: PrefValue]

    func str(_ k: String) -> String { values[k]?.strValue ?? "" }
    func int(_ k: String) -> Int { values[k]?.intValue ?? 0 }
    func bool(_ k: String) -> Bool { values[k]?.boolValue ?? false }

    var mode: String { str("comicMode") == "paged" ? "paged" : "scroll" }
    var dir: String { str("comicDir") == "rtl" ? "rtl" : "ltr" }
    var fit: String { let f = str("comicFit"); return (f == "width" || f == "height") ? f : "auto" }
    var bg: String { let b = str("comicBg"); return ["dark", "black", "gray", "white"].contains(b) ? b : "dark" }
    var bgHex: UInt32 {
        switch bg {
        case "black": return 0x000000
        case "gray": return 0x2A2A2D
        case "white": return 0xF4F1EA
        default: return 0x0E0E10
        }
    }
    var hudItems: [String] {
        str("comicHudItems").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var doubleTap: String { str("comicDoubleTap") == "menu" ? "menu" : "zoom" }
    var hand: String { str("comicHand") == "left" ? "left" : "right" }
    var brightness: Int { min(100, max(20, int("comicBrightness"))) }
    var filter: Int { min(80, max(0, int("comicFilter"))) }
    var sidePad: Int { min(20, max(0, int("comicSidePad"))) }
    var autoReadSec: Int { min(120, max(2, int("comicAutoReadSec"))) }
    var preloadImages: Int { min(5, max(0, int("comicPreloadImages"))) }
    var preloadChapters: Int { min(2, max(0, int("comicPreloadChapters"))) }
    var cacheLimitMb: Int { let v = int("comicCacheLimitMb"); return v > 0 ? v : 512 }

    /// 亮度 + 夜间滤镜叠加后的遮罩不透明度（与 PC 版 dimOpacity 一致）
    var dimOpacity: Double {
        let a = Double(100 - brightness) / 100.0 * 0.8
        let f2 = Double(filter) / 100.0 * 0.55
        return min(0.85, 1 - (1 - a) * (1 - f2))
    }
}

struct Prefs: Codable {
    var reader: [String: PrefValue] = [:]
    var bookPrefs: [String: [String: PrefValue]] = [:]
    var storeCat: String = "hot"
    var searches: [String] = []
    var updateInfo: UpdateState? = nil
    var updateIgnored: String = ""

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reader = (try? c.decode([String: PrefValue].self, forKey: .reader)) ?? [:]
        bookPrefs = (try? c.decode([String: [String: PrefValue]].self, forKey: .bookPrefs)) ?? [:]
        storeCat = (try? c.decode(String.self, forKey: .storeCat)) ?? "hot"
        searches = (try? c.decode([String].self, forKey: .searches)) ?? []
        updateInfo = try? c.decode(UpdateState.self, forKey: .updateInfo)
        updateIgnored = (try? c.decode(String.self, forKey: .updateIgnored)) ?? ""
    }
}

struct UpdateState: Codable, Equatable {
    var at: Double
    var ok: Bool
    var latest: String
    var hasUpdate: Bool
    var error: String
}

struct UpdateDialog: Identifiable, Equatable {
    let id = UUID()
    var latest: String
    var current: String
}

struct PersistedData: Codable {
    var books: [Book] = []
    var progress: [String: Progress] = [:]
    var prefs: Prefs = Prefs()
    var meta: [String: MetaEntry] = [:]
    var storeCache: [String: StoreCacheEntry] = [:]
}

// MARK: - 书架 / 详情 / 缓存

struct ShelfSummary: Identifiable {
    var book: Book
    var chapterIdx: Int
    var chapterTitle: String
    var pageIndex: Int
    var percent: Double
    var hasProgress: Bool
    var id: String { book.bookId }
    var bookId: String { book.bookId }
    var title: String { book.title }
    var cover: String { book.cover }
    var coverAlt: String { book.coverAlt }
    var isTop: Bool { book.isTop }
    var lastChapter: String { book.lastChapter }
    var author: String { book.author }
}

struct DetailResult {
    var info: MangaInfo
    var chapters: [Chapter]
    var inShelf: Bool
    var bookId: String
    var progress: Progress?
    var cachedCount: Int
    var offline: Bool
}

struct ChapterLoadInfo {
    var uid: String
    var title: String
    var pageCount: Int
    var cached: Bool
    var skipped: Int
}

struct ChapterManifest: Codable {
    var title: String
    var total: Int
    var ok: Int
    var failed: Int
    var complete: Bool
    var at: Double
}

struct DownloadState: Equatable {
    var bookId: String
    var state: String          // running | done | cancelled | error
    var total: Int
    var done: Int
    var failed: Int
    var skipped: Int
    var currentTitle: String
    var error: String
    var percent: Int
}

struct CacheBook: Identifiable {
    var bookId: String
    var title: String
    var cover: String
    var coverAlt: String
    var inShelf: Bool
    var chaptersCached: Int
    var chaptersTotal: Int
    var bytes: Int64
    var lastAt: Double
    var download: DownloadState?
    var id: String { bookId }
}

struct CacheOverview {
    var cacheBytes: Int64
    var limitMb: Int
    var chapters: Int
    var dir: String
    var books: [CacheBook]
}

// MARK: - 导航 / 阅读目标

enum Route: Hashable {
    case detail(id: String, cover: String)
    case search
}

struct ReaderTarget: Identifiable, Equatable {
    let token = UUID()
    var bookId: String
    var chapterUid: String? = nil
    var page: Int? = nil
    var atEnd: Bool = false
    var id: String { token.uuidString }
}
