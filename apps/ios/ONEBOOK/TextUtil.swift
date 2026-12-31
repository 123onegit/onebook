import Foundation

// MARK: - 纯 Foundation 文本 / 数值工具（可跨平台类型检查）

func clampValue<T: Comparable>(_ v: T, _ lo: T, _ hi: T) -> T { min(max(v, lo), hi) }

func regexFirst(_ text: String, _ pattern: String, group: Int = 1, options: NSRegularExpression.Options = []) -> String? {
    guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
    let ns = text as NSString
    guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
    if group < m.numberOfRanges {
        let r = m.range(at: group)
        if r.location != NSNotFound, let rr = Range(r, in: text) { return String(text[rr]) }
    }
    return nil
}

func regexReplace(_ text: String, _ pattern: String, _ replacement: String, options: NSRegularExpression.Options = []) -> String {
    guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return text }
    let ns = text as NSString
    return re.stringByReplacingMatches(in: text, options: [], range: NSRange(location: 0, length: ns.length), withTemplate: replacement)
}

func timeAgoText(_ ts: Double) -> String {
    let now = Date().timeIntervalSince1970
    let d = max(0, now - ts)
    if d < 60 { return "刚刚" }
    if d < 3600 { return "\(Int(d / 60)) 分钟前" }
    if d < 86400 { return "\(Int(d / 3600)) 小时前" }
    if d < 86400 * 30 { return "\(Int(d / 86400)) 天前" }
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd"
    return df.string(from: Date(timeIntervalSince1970: ts))
}

func formatWordCount(_ raw: String) -> String {
    let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty { return "" }
    if t.contains("字") { return t }
    if let n = Double(t) {
        if n >= 10000 { return String(format: "%.1f 万字", n / 10000) }
        return "\(Int(n)) 字"
    }
    return t
}
