import SwiftUI
import UIKit

// MARK: - 颜色

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: alpha)
    }

    init(hexString: String, alpha: Double = 1) {
        var s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0
        self.init(hex: v & 0xFFFFFF, alpha: alpha)
    }
}

enum Palette {
    static let brand = Color(hex: 0x0C7FD9)
    static let brandSoft = Color(hex: 0xE7F2FC)
    static let bg = Color(hex: 0xF4F5F7)
    static let card = Color.white
    static let text = Color(hex: 0x1B1F24)
    static let sub = Color(hex: 0x6B7280)
    static let faint = Color(hex: 0x9AA3AE)
    static let line = Color(hex: 0xE6E8EC)
    static let danger = Color(hex: 0xE5484D)
    static let ok = Color(hex: 0x18A058)
    static let warn = Color(hex: 0xE8912D)
    static let coverBg = Color(hex: 0xE8ECF2)
}

// MARK: - 小工具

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

// MARK: - 通用 UI

struct CoverView: View {
    let url: String
    var radius: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Palette.coverBg)
                if !url.isEmpty, let u = URL(string: url) {
                    AsyncImage(url: u) { phase in
                        switch phase {
                        case .success(let img):
                            img.resizable().scaledToFill()
                        default:
                            placeholder(size: min(geo.size.width, geo.size.height))
                        }
                    }
                } else {
                    placeholder(size: min(geo.size.width, geo.size.height))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.black.opacity(0.05), lineWidth: 0.5))
        }
    }

    private func placeholder(size: CGFloat) -> some View {
        Image(systemName: "book.closed.fill")
            .font(.system(size: max(12, size * 0.3)))
            .foregroundColor(Color(hex: 0xA9B4C2))
    }
}

struct TagChip: View {
    let text: String
    var color: Color = Palette.brand

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.1))
            .clipShape(Capsule())
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Palette.brand
    var filled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(filled ? .white : color)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(filled ? color : color.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .light))
                .foregroundColor(Palette.faint)
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(Palette.text)
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(Palette.sub)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, 36)
            if let t = actionTitle, let act = action {
                Button(t, action: act)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .background(Palette.brand, in: Capsule())
                    .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }
}

struct LoadingRow: View {
    var text: String = "加载中…"

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text).font(.system(size: 13)).foregroundColor(Palette.sub)
        }
        .padding(.vertical, 18)
    }
}
