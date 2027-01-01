import Foundation
import CryptoKit

/// 内容源错误（直接以文案呈现给用户）
enum GoojError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

func errText(_ error: Error) -> String {
    if let e = error as? GoojError, let d = e.errorDescription { return d }
    return (error as NSError).localizedDescription
}

func sha1Hex(_ s: String) -> String {
    Insecure.SHA1.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}

struct GoojCategory: Identifiable, Hashable {
    let key: String
    let title: String
    var id: String { key }
}

/// AcFan 统一源客户端（gooj.top 聚合漫画 + 动态验证器 HMAC-SHA256 签名），与 PC 版 src/main/gooj.js 同协议
enum Gooj {
    static let origin = "https://gooj.top"
    static let token = "m_fcd68a220a8c06aa"
    static let key = "abd265fb0f21f356960683b53b6960a7"
    static let prefix = "/tvb/s/" + token
    static let base = origin + prefix + "/manga"
    static let mobileUA = "Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    static let desktopUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    static let siteURL = "https://acfanbx.lol/"
    static let updatePageURL = "https://acfanbx.lol/download.html"

    /// 21 个栏目（与源 JSON 的 exploreUrl 一一对应）
    static let categories: [GoojCategory] = [
        GoojCategory(key: "hot", title: "热门推荐"), GoojCategory(key: "update", title: "最近更新"),
        GoojCategory(key: "rexue", title: "热血"), GoojCategory(key: "lianai", title: "恋爱"),
        GoojCategory(key: "gaoxiao", title: "搞笑"), GoojCategory(key: "xiaoyuan", title: "校园"),
        GoojCategory(key: "qihuan", title: "奇幻"), GoojCategory(key: "xuanyi", title: "悬疑"),
        GoojCategory(key: "kongbu", title: "恐怖"), GoojCategory(key: "zhiyu", title: "治愈"),
        GoojCategory(key: "richang", title: "日常"), GoojCategory(key: "maoxian", title: "冒险"),
        GoojCategory(key: "kehuan", title: "科幻"), GoojCategory(key: "gufeng", title: "古风"),
        GoojCategory(key: "danmei", title: "纯爱·百合"), GoojCategory(key: "hanman", title: "韩漫"),
        GoojCategory(key: "riman", title: "日漫"), GoojCategory(key: "guoman", title: "国漫"),
        GoojCategory(key: "taiman", title: "台漫"), GoojCategory(key: "meiman", title: "美漫"),
        GoojCategory(key: "wanjie", title: "完结"),
    ]
    static let categoryKeys: Set<String> = Set(categories.map { $0.key })

    static let maxChapterImages = 400
    static let maxImageBytes = 40 * 1024 * 1024

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.httpMaximumConnectionsPerHost = 24
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    // MARK: 动态验证器签名

    static func randomNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 8)
        for i in 0..<8 { bytes[i] = UInt8.random(in: 0...255) }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func hmacHex(_ message: String) -> String {
        let symmetric = SymmetricKey(data: Data(key.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: symmetric)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    /// 服务端校验用的「路径?查询」
    static func pathQuery(of url: URL) -> String {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let path = comps?.percentEncodedPath ?? url.path
        if let q = comps?.percentEncodedQuery, !q.isEmpty { return path + "?" + q }
        return path
    }

    /// 为落在 /tvb/s/<token> 范围内的请求生成签名头；范围外返回空（不签名）
    static func signedHeaders(method: String = "GET", url: URL, ts: Int? = nil, nonce: String? = nil) -> [String: String] {
        let pq = pathQuery(of: url)
        guard pq == prefix || pq.hasPrefix(prefix + "/") || pq.hasPrefix(prefix + "?") else { return [:] }
        let t = ts ?? Int(Date().timeIntervalSince1970)
        let n = nonce ?? randomNonce()
        let canonical = [method.uppercased(), pq, String(t), n].joined(separator: "\n")
        return ["X-GJ-Ts": String(t), "X-GJ-Nonce": n, "X-GJ-Sign": hmacHex(canonical)]
    }

    // MARK: 基础请求

    /// 发起请求：网络错误 / 5xx 自动重试一次，每次尝试都重新生成时间戳与随机数
    static func fetch(url: URL, timeout: TimeInterval, accept: String) async throws -> (data: Data, status: Int) {
        var lastErr: Error = GoojError.message("网络请求失败")
        for attempt in 0...1 {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = timeout
            var headers: [String: String] = [
                "User-Agent": mobileUA,
                "Referer": base + "/",
                "Accept": accept,
                "Accept-Language": "zh-CN,zh;q=0.9",
            ]
            for (k, v) in signedHeaders(url: url) { headers[k] = v }
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            do {
                let (data, resp) = try await session.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code >= 500 && attempt == 0 {
                    lastErr = GoojError.message("HTTP \(code)")
                    continue
                }
                return (data, code)
            } catch {
                if let u = error as? URLError, u.code == .timedOut {
                    lastErr = GoojError.message("请求超时，请检查网络后重试")
                } else {
                    lastErr = GoojError.message((error as NSError).localizedDescription)
                }
                if attempt == 0 { continue }
            }
        }
        throw lastErr
    }

    static func getJSON(url: URL) async throws -> [String: Any] {
        let r = try await fetch(url: url, timeout: 15, accept: "application/json, text/plain, */*")
        let obj = try? JSONSerialization.jsonObject(with: r.data)
        guard let dict = obj as? [String: Any] else {
            if r.status != 200 { throw GoojError.message("内容源请求失败（HTTP \(r.status)）") }
            throw GoojError.message("内容源返回的不是有效数据，稍后重试")
        }
        if r.status != 200 {
            var detailRaw = anyStr(dict["error"])
            if detailRaw.isEmpty { detailRaw = anyStr(dict["message"]) }
            if detailRaw.isEmpty { detailRaw = anyStr(dict["msg"]) }
            let detail = detailRaw.isEmpty ? "" : "：" + detailRaw
            throw GoojError.message("内容源请求失败（HTTP \(r.status)\(detail)）")
        }
        let err = anyStr(dict["error"])
        if !err.isEmpty { throw GoojError.message(err) }
        if let ok = dict["ok"] as? Bool, ok == false {
            let m = anyStr(dict["message"])
            let m2 = m.isEmpty ? anyStr(dict["msg"]) : m
            throw GoojError.message(m2.isEmpty ? "内容源返回失败" : m2)
        }
        return dict
    }

    static func listURL(_ path: String, _ items: [URLQueryItem]) -> URL? {
        var comps = URLComponents(string: base + path)
        comps?.queryItems = items
        return comps?.url
    }

    // MARK: 文本 / 字段规范化

    static func cleanText(_ v: Any?, _ maxLen: Int = 4000) -> String {
        var s = anyStr(v)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        let ents: [(String, String)] = [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")]
        for (a, b) in ents { s = s.replacingOccurrences(of: a, with: b, options: .caseInsensitive) }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.count > maxLen { s = String(s.prefix(maxLen)) }
        return s
    }

    static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    static func parseKind(_ v: Any?) -> [String] {
        var out: [String] = []
        func push(_ raw: Any?) {
            var t = anyStr(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            while t.hasPrefix("#") { t.removeFirst() }
            t = t.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t.count > 16 { return }
            if !out.contains(t) { out.append(t) }
        }
        if let arr = v as? [Any] { arr.forEach { push($0) }; return out }
        let s = anyStr(v).trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return out }
        if s.hasPrefix("["), let d = s.data(using: .utf8), let arr = try? JSONSerialization.jsonObject(with: d) as? [Any] {
            arr.forEach { push($0) }
            return out
        }
        s.components(separatedBy: CharacterSet(charactersIn: "/,，、|")).forEach { push($0) }
        return Array(out.prefix(8))
    }

    static func isHttpURL(_ s: String) -> Bool {
        let l = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return l.hasPrefix("http://") || l.hasPrefix("https://")
    }

    static func normalizeItem(_ raw: Any) -> MangaItem? {
        guard let o = raw as? [String: Any] else { return nil }
        let id = anyStr(o["id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty { return nil }
        let kinds = parseKind(o["kind"])
        let cover = anyStr(o["cover"])
        var title = cleanText(o["title"], 120)
        if title.isEmpty { title = "未命名漫画" }
        return MangaItem(id: id, title: title, author: cleanText(o["author"], 80),
                         cover: isHttpURL(cover) ? cover : "", kind: kinds.joined(separator: " / "), kindList: kinds,
                         lastChapter: cleanText(o["lastChapter"], 80), intro: cleanText(o["intro"], 600),
                         url: anyStr(o["url"]), sources: (o["sources"] as? NSNumber)?.intValue ?? 0)
    }

    static func normalizeDetail(_ o: [String: Any]) -> (info: MangaInfo, chapters: [Chapter]) {
        let kinds = parseKind(o["kind"])
        var chapters: [Chapter] = []
        var seen = Set<String>()
        if let arr = o["chapters"] as? [Any] {
            for item in arr {
                guard let c = item as? [String: Any] else { continue }
                let cid = anyStr(c["cid"]).trimmingCharacters(in: .whitespacesAndNewlines)
                if cid.isEmpty || seen.contains(cid) || !matches(cid, "^[A-Za-z0-9_-]{1,48}$") { continue }
                seen.insert(cid)
                var title = cleanText(c["name"], 80)
                if title.isEmpty { title = "第 \(chapters.count + 1) 话" }
                chapters.append(Chapter(uid: "c_" + cid, cid: cid, title: title, url: anyStr(c["url"])))
                if chapters.count >= 5000 { break }
            }
        }
        let cover = anyStr(o["cover"])
        let name = cleanText(o["name"], 120)
        let title = name.isEmpty ? cleanText(o["title"], 120) : name
        let info = MangaInfo(id: anyStr(o["id"]).trimmingCharacters(in: .whitespacesAndNewlines),
                             title: title.isEmpty ? "未命名漫画" : title,
                             author: cleanText(o["author"], 80),
                             cover: isHttpURL(cover) ? cover : "",
                             altCover: "",
                             intro: cleanText(o["intro"], 2000),
                             kind: kinds.joined(separator: " / "), kindList: kinds,
                             lastChapter: cleanText(o["lastChapter"], 80),
                             status: cleanText(o["status"], 30),
                             source: cleanText(o["source"], 30),
                             sourceCount: (o["sourceCount"] as? NSNumber)?.intValue ?? 0,
                             chapterCount: chapters.count)
        return (info, chapters)
    }

    static func extractChapterImages(_ o: [String: Any]) -> [String] {
        var urls: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            u = u.replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "&amp;", with: "&")
            if u.isEmpty { return }
            if u.hasPrefix("//") { u = "https:" + u }
            if !isHttpURL(u) || u.count > 2048 || seen.contains(u) { return }
            seen.insert(u)
            urls.append(u)
        }
        if let list = o["images"] as? [Any], !list.isEmpty {
            let sorted = list.sorted { a, b in
                let ia = (a as? [String: Any]).flatMap { ($0["i"] as? NSNumber)?.intValue } ?? 0
                let ib = (b as? [String: Any]).flatMap { ($0["i"] as? NSNumber)?.intValue } ?? 0
                return ia < ib
            }
            for it in sorted {
                if let s = it as? String { add(s) }
                else if let d = it as? [String: Any] {
                    let s = anyStr(d["src"])
                    add(s.isEmpty ? anyStr(d["url"]) : s)
                }
            }
        }
        if urls.isEmpty, let content = o["content"] as? String, !content.isEmpty {
            let ns = content as NSString
            if let re = try? NSRegularExpression(pattern: "<img\\b[^>]*>", options: [.caseInsensitive]) {
                let matches = re.matches(in: content, options: [], range: NSRange(location: 0, length: ns.length))
                for m in matches {
                    let tag = ns.substring(with: m.range)
                    if let a = firstMatch("\\b(?:data-original|data-src|src)\\s*=\\s*[\"']([^\"']+)[\"']", in: tag) { add(a) }
                }
            }
        }
        return Array(urls.prefix(maxChapterImages))
    }

    static func firstMatch(_ pattern: String, in text: String, group: Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        if m.numberOfRanges > group {
            let r = m.range(at: group)
            if r.location != NSNotFound { return ns.substring(with: r) }
        }
        return nil
    }

    static func sniffImageMime(_ data: Data) -> String {
        let b = [UInt8](data.prefix(16))
        if b.count < 12 { return "" }
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return "image/jpeg" }
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return "image/png" }
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x38 { return "image/gif" }
        if String(bytes: b[0..<4], encoding: .ascii) == "RIFF" && String(bytes: b[8..<12], encoding: .ascii) == "WEBP" { return "image/webp" }
        if b[0] == 0x42 && b[1] == 0x4D { return "image/bmp" }
        if String(bytes: b[4..<8], encoding: .ascii) == "ftyp" {
            let brand = String(bytes: b[8..<12], encoding: .ascii) ?? ""
            if brand.range(of: "avif|avis|heic|heix|mif1", options: [.regularExpression, .caseInsensitive]) != nil { return "image/avif" }
        }
        return ""
    }

    static func mimeToExt(_ mime: String) -> String {
        switch mime {
        case "image/png": return "png"
        case "image/gif": return "gif"
        case "image/webp": return "webp"
        case "image/bmp": return "bmp"
        case "image/avif": return "avif"
        default: return "jpg"
        }
    }

    // MARK: 业务接口

    static func browse(cat: String, page: Int) async throws -> BrowseResult {
        let key = categoryKeys.contains(cat) ? cat : "hot"
        let p = max(1, page)
        guard let url = listURL("/browse", [URLQueryItem(name: "cat", value: key), URLQueryItem(name: "page", value: String(p))]) else {
            throw GoojError.message("内容源地址无效")
        }
        let obj = try await getJSON(url: url)
        let items = ((obj["items"] as? [Any]) ?? []).compactMap { normalizeItem($0) }
        return BrowseResult(items: items, total: (obj["total"] as? NSNumber)?.intValue ?? 0,
                            page: (obj["page"] as? NSNumber)?.intValue ?? p,
                            pageSize: (obj["pageSize"] as? NSNumber)?.intValue ?? items.count,
                            totalPages: (obj["totalPages"] as? NSNumber)?.intValue ?? 0)
    }

    static func search(keyword: String, page: Int) async throws -> BrowseResult {
        let q = String(keyword.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        if q.isEmpty { return BrowseResult(items: [], total: 0, page: 1, pageSize: 0, totalPages: 0) }
        let p = max(1, page)
        guard let url = listURL("/search", [URLQueryItem(name: "q", value: q), URLQueryItem(name: "page", value: String(p))]) else {
            throw GoojError.message("内容源地址无效")
        }
        let obj = try await getJSON(url: url)
        let items = ((obj["items"] as? [Any]) ?? []).compactMap { normalizeItem($0) }
        return BrowseResult(items: items, total: (obj["total"] as? NSNumber)?.intValue ?? 0,
                            page: (obj["page"] as? NSNumber)?.intValue ?? p,
                            pageSize: (obj["pageSize"] as? NSNumber)?.intValue ?? items.count,
                            totalPages: (obj["totalPages"] as? NSNumber)?.intValue ?? 0)
    }

    static func detail(id: String) async throws -> (info: MangaInfo, chapters: [Chapter]) {
        let bid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard matches(bid, "^[A-Za-z0-9_-]{2,48}$") else { throw GoojError.message("漫画编号无效") }
        guard let url = listURL("/detail", [URLQueryItem(name: "id", value: bid)]) else { throw GoojError.message("内容源地址无效") }
        let obj = try await getJSON(url: url)
        var (info, chapters) = normalizeDetail(obj)
        if info.id.isEmpty { info.id = bid }
        return (info, chapters)
    }

    static func pages(id: String, cid: String) async throws -> (title: String, images: [String]) {
        let bid = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let c = cid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard matches(bid, "^[A-Za-z0-9_-]{2,48}$") else { throw GoojError.message("漫画编号无效") }
        guard matches(c, "^[A-Za-z0-9_-]{1,48}$") else { throw GoojError.message("章节编号无效") }
        guard let url = listURL("/pages", [URLQueryItem(name: "id", value: bid), URLQueryItem(name: "cid", value: c)]) else {
            throw GoojError.message("内容源地址无效")
        }
        let obj = try await getJSON(url: url)
        let images = extractChapterImages(obj)
        let t1 = cleanText(obj["chapter"], 80)
        let title = t1.isEmpty ? cleanText(obj["title"], 80) : t1
        return (title, images)
    }

    static func image(url: String) async throws -> (data: Data, mime: String) {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isHttpURL(u), let parsed = URL(string: u) else { throw GoojError.message("图片地址无效") }
        let r = try await fetch(url: parsed, timeout: 25, accept: "image/avif,image/webp,image/apng,image/*,*/*;q=0.8")
        if r.status != 200 { throw GoojError.message("图片下载失败（HTTP \(r.status)）") }
        if r.data.isEmpty { throw GoojError.message("图片为空") }
        if r.data.count > maxImageBytes { throw GoojError.message("图片体积过大") }
        let mime = sniffImageMime(r.data)
        if mime.isEmpty { throw GoojError.message("返回内容不是图片") }
        return (r.data, mime)
    }

    /// 原文抓取（官网版本检查用，不带签名）
    static func fetchText(_ urlString: String, timeout: TimeInterval = 8) async throws -> String {
        guard let url = URL(string: urlString) else { throw GoojError.message("地址无效") }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue(desktopUA, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code != 200 { throw GoojError.message("官网返回 HTTP \(code)") }
        return String(data: data, encoding: .utf8) ?? ""
    }
}
