import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct HTTPResult {
    let data: Data
    let response: HTTPURLResponse
    let url: String
}

enum HTTPError: LocalizedError {
    case badURL
    case status(Int)
    case empty

    var errorDescription: String? {
        switch self {
        case .badURL: return "地址无效"
        case .status(let c): return "HTTP \(c)"
        case .empty: return "内容为空"
        }
    }
}

enum HTTP {
    static let defaultUA = "Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36"

    static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        cfg.httpShouldSetCookies = true
        cfg.httpCookieAcceptPolicy = .always
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }()

    /// percent-encode（RFC3986 非保留字符之外全部编码）
    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// 解析相对地址
    static func resolve(_ raw: String, base: String) -> String {
        let u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return "" }
        let low = u.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") { return u }
        if u.hasPrefix("//") {
            let scheme = base.lowercased().hasPrefix("https") ? "https:" : "http:"
            return scheme + u
        }
        if base.isEmpty { return u }
        if let b = makeURL(base), let full = URL(string: u, relativeTo: b)?.absoluteString { return full }
        return u
    }

    static func makeURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        s = s.replacingOccurrences(of: " ", with: "%20")
        if let u = URL(string: s), let scheme = u.scheme, scheme.lowercased() == "http" || scheme.lowercased() == "https" {
            return u
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%")
        if let e = s.addingPercentEncoding(withAllowedCharacters: allowed), let u = URL(string: e), u.scheme != nil { return u }
        return nil
    }

    /// 解析书源 header 字段（JSON 对象字符串），去掉值里的注释/噪声字符
    static func parseHeaders(_ raw: String) -> [String: String] {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.hasPrefix("{") else { return [:] }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(t.utf8)), let d = obj as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in d {
            var val = anyStr(v)
            if let r = val.firstIndex(of: "#") { val = String(val[..<r]) }
            val = val.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
            if !val.isEmpty && !key.isEmpty { out[key] = val }
        }
        return out
    }

    static func send(url: String, method: String = "GET", headers: [String: String] = [:], body: Data? = nil, timeout: TimeInterval = 15) async throws -> HTTPResult {
        guard let u = makeURL(url) else { throw HTTPError.badURL }
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if let b = body { req.httpBody = b }
        var hs: [String: String] = [:]
        hs["User-Agent"] = defaultUA
        hs["Accept"] = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
        hs["Accept-Language"] = "zh-CN,zh;q=0.9"
        for (k, v) in headers { hs[k] = v }
        for (k, v) in hs { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw HTTPError.empty }
        if http.statusCode >= 400 { throw HTTPError.status(http.statusCode) }
        return HTTPResult(data: data, response: http, url: http.url?.absoluteString ?? url)
    }

    static func decode(_ data: Data, contentType: String?, hint: String = "") -> String {
        var charset = ""
        if let ct = contentType, let r = ct.range(of: "charset=", options: .caseInsensitive) {
            let tail = ct[r.upperBound...]
            charset = tail.components(separatedBy: CharacterSet(charactersIn: "; \"'")).first ?? ""
        }
        if charset.isEmpty { charset = hint }
        if charset.isEmpty {
            let head = String(decoding: data.prefix(4096), as: UTF8.self)
            if let m = regexFirst(head, "(?i)charset\\s*=\\s*[\"']?([A-Za-z0-9_\\-]+)") { charset = m }
        }
        let lower = charset.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "utf-8" || lower == "utf8" {
            if let s = String(data: data, encoding: .utf8) { return s }
            return decodeGB(data)
        }
        if lower.contains("gb") { return decodeGB(data) }
        if lower.contains("big5") { return decodeBig5(data) }
        if let s = String(data: data, encoding: .utf8) { return s }
        return decodeGB(data)
    }

    static func decodeGB(_ data: Data) -> String {
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        return String(data: data, encoding: enc) ?? String(decoding: data, as: UTF8.self)
        #else
        return String(decoding: data, as: UTF8.self)
        #endif
    }

    static func decodeBig5(_ data: Data) -> String {
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue)))
        return String(data: data, encoding: enc) ?? String(decoding: data, as: UTF8.self)
        #else
        return String(decoding: data, as: UTF8.self)
        #endif
    }

    static func encodeText(_ s: String, charset: String) -> Data {
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        let lower = charset.lowercased()
        if lower.contains("gb") {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            if let d = s.data(using: enc) { return d }
        }
        #endif
        return Data(s.utf8)
    }

    static func text(_ url: String, headers: [String: String] = [:], method: String = "GET", body: Data? = nil, timeout: TimeInterval = 15, charsetHint: String = "") async throws -> (text: String, url: String, contentType: String) {
        let r = try await send(url: url, method: method, headers: headers, body: body, timeout: timeout)
        let ct = r.response.value(forHTTPHeaderField: "Content-Type") ?? ""
        let t = decode(r.data, contentType: ct.isEmpty ? nil : ct, hint: charsetHint)
        return (t, r.url, ct)
    }
}
