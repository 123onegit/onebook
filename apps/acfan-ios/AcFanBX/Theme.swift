import SwiftUI
import UIKit

// MARK: - 颜色（沿用 PC 版 AcFan 橙红皮肤）

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: alpha)
    }
}

enum Palette {
    static let brand = Color(hex: 0xEE5A1E)        // Logo 橙红主色
    static let brandBright = Color(hex: 0xFF9E0B)  // Logo 亮橙
    static let brandTint = Color(hex: 0xFFF0E3)    // 浅橙底
    static let brandInk = Color(hex: 0x9C3B0E)     // 深橙红文字
    static let brandPress = Color(hex: 0xD24610)
    static let canvas = Color(hex: 0xECE5DD)
    static let bg = Color(hex: 0xF8F4EF)           // 页面底色
    static let card = Color.white
    static let sunken = Color(hex: 0xF3EEE7)
    static let text = Color(hex: 0x1E1A17)
    static let sub = Color(hex: 0x5F5851)
    static let text3 = Color(hex: 0x7C7672)
    static let muted = Color(hex: 0x9E968D)
    static let success = Color(hex: 0x5F7A55)
    static let successBg = Color(hex: 0xEAF2E8)
    static let warn = Color(hex: 0x9A7A43)
    static let danger = Color(hex: 0xC26A6A)
    static let dangerBg = Color(hex: 0xF7EAE8)
    static let coverShadow = Color(hex: 0x3B1F12)
}

// MARK: - 数据目录

enum DataLocations {
    static let base: URL = {
        let fm = FileManager.default
        let root = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AcFanBX", isDirectory: true)
        try? fm.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }()
    static let pagesDir: URL = {
        let u = base.appendingPathComponent("cache", isDirectory: true).appendingPathComponent("pages", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static let coversDir: URL = {
        let u = base.appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static var dataFile: URL { base.appendingPathComponent("data.json") }
}

// MARK: - 文本工具

func humanSize(_ bytes: Int64) -> String {
    let n = Double(max(0, bytes))
    if n >= 1_073_741_824 { return String(format: "%.1f GB", n / 1_073_741_824) }
    if n >= 1_048_576 { return String(format: "%.1f MB", n / 1_048_576) }
    if n >= 1024 { return String(format: "%.1f KB", n / 1024) }
    return "\(Int64(n)) B"
}

func nowMillis() -> Double { Date().timeIntervalSince1970 * 1000 }

func fmtTime(_ ms: Double) -> String {
    guard ms > 0 else { return "" }
    let d = Date(timeIntervalSince1970: ms / 1000)
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.dateFormat = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year) ? "MM-dd HH:mm" : "yyyy-MM-dd HH:mm"
    return f.string(from: d)
}

func agoText(_ ms: Double) -> String {
    let s = max(0, Int((nowMillis() - ms) / 1000))
    if s < 60 { return "刚刚" }
    if s < 3600 { return "\(s / 60) 分钟前" }
    if s < 86400 { return "\(s / 3600) 小时前" }
    return "\(s / 86400) 天前"
}

// MARK: - 芯片 / 标签

struct Chip: View {
    let text: String
    var on: Bool = false
    var icon: String? = nil
    var action: () -> Void = {}

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let ic = icon { Image(systemName: ic).font(.system(size: 10, weight: .semibold)) }
                Text(text).font(.system(size: 13, weight: on ? .semibold : .regular)).lineLimit(1)
            }
            .foregroundColor(on ? .white : Palette.sub)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(on ? Palette.brand : Palette.card, in: Capsule())
            .overlay(Capsule().stroke(on ? Color.clear : Color.black.opacity(0.06), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }
}

struct Tag: View {
    let text: String
    var color: Color = Palette.brand
    var filled: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .foregroundColor(filled ? .white : color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(filled ? color : color.opacity(0.1), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// 自动换行的流式布局（筛选条 / 标签 / 按钮组，不出现横向滚动）
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0 && x + s.width > maxWidth { x = 0; y += rowH + lineSpacing; rowH = 0 }
            x += s.width + spacing
            maxX = max(maxX, x - spacing)
            rowH = max(rowH, s.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x > 0 && x + s.width > maxWidth { x = 0; y += rowH + lineSpacing; rowH = 0 }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

// MARK: - 封面（真实加载：书源签名请求 → 磁盘缓存 → 内存缓存 → 失败回退备用封面 → 书名渐变块）

@MainActor
final class CoverCache {
    static let shared = CoverCache()
    private let mem = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    func cached(url: String) -> UIImage? {
        guard !url.isEmpty else { return nil }
        return mem.object(forKey: url as NSString)
    }

    func image(for url: String, alt: String = "") async -> UIImage? {
        if let img = await single(url) { return img }
        if !alt.isEmpty, alt != url { return await single(alt) }
        return nil
    }

    private func single(_ url: String) async -> UIImage? {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard u.hasPrefix("http://") || u.hasPrefix("https://") else { return nil }
        if let m = mem.object(forKey: u as NSString) { return m }
        if let t = inflight[u] { return await t.value }
        let file = DataLocations.coversDir.appendingPathComponent(sha1Hex(u) + ".img")
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data) {
            mem.setObject(img, forKey: u as NSString)
            return img
        }
        let task = Task<UIImage?, Never> { [weak self] in
            do {
                let got = try await Gooj.image(url: u)
                guard let img = UIImage(data: got.data) else { return nil }
                try? got.data.write(to: file, options: .atomic)
                self?.mem.setObject(img, forKey: u as NSString)
                return img
            } catch {
                return nil
            }
        }
        inflight[u] = task
        let img = await task.value
        inflight[u] = nil
        return img
    }

    func clearMemory() { mem.removeAllObjects() }
}

/// 封面视图：书名渐变块 + 真实封面；失败自动回退 alt（列表页封面）
struct CoverImage: View {
    let url: String
    var alt: String = ""
    var title: String = ""
    var radius: CGFloat = 10
    var fontSize: CGFloat = 13

    @State private var image: UIImage? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [Palette.brand.opacity(0.92), Palette.coverShadow],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Text(title)
                    .font(.system(size: max(10, fontSize), weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                if let img = image {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
        .task(id: url + "|" + alt) {
            if image != nil { return }
            let got = await CoverCache.shared.image(for: url, alt: alt)
            if !Task.isCancelled { image = got }
        }
    }
}

// MARK: - 统一风格弹窗（自绘圆角卡片 + 胶囊按钮，替代系统 .alert）

struct AppAlertButton: Identifiable {
    enum Role { case primary, normal, cancel, destructive }
    let id = UUID()
    let title: String
    var role: Role = .normal
    var action: () -> Void = {}
    init(title: String, role: Role = .normal, action: @escaping () -> Void = {}) {
        self.title = title
        self.role = role
        self.action = action
    }
}

private struct AppAlertModifier: ViewModifier {
    @Binding var isPresented: Bool
    let title: String
    let message: String
    let buttons: [AppAlertButton]

    private func bgColor(_ role: AppAlertButton.Role) -> Color {
        switch role {
        case .primary: return Palette.brand
        case .destructive: return Palette.danger
        case .normal, .cancel: return Palette.sunken
        }
    }

    private func fgColor(_ role: AppAlertButton.Role) -> Color {
        switch role {
        case .primary, .destructive: return .white
        case .normal, .cancel: return Palette.sub
        }
    }

    func body(content: Content) -> some View {
        content.overlay(
            ZStack {
                if isPresented {
                    Color.black.opacity(0.42)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .onTapGesture { if buttons.contains(where: { $0.role == .cancel }) { isPresented = false } }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if !message.isEmpty {
                            Text(message)
                                .font(.system(size: 14))
                                .foregroundColor(Palette.sub)
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 10)
                        }
                        HStack(spacing: 10) {
                            ForEach(buttons) { b in
                                Button {
                                    isPresented = false
                                    b.action()
                                } label: {
                                    Text(b.title)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(fgColor(b.role))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 46)
                                        .background(bgColor(b.role), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 22)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 22)
                    .padding(.bottom, 18)
                    .frame(maxWidth: 318, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .fill(Color.white)
                            .shadow(color: Color.black.opacity(0.18), radius: 24, x: 0, y: 10)
                    )
                    .padding(.horizontal, 28)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.18), value: isPresented)
        )
    }
}

extension View {
    func appAlert(isPresented: Binding<Bool>, title: String, message: String, buttons: [AppAlertButton]) -> some View {
        modifier(AppAlertModifier(isPresented: isPresented, title: title, message: message, buttons: buttons))
    }

    func cardStyle(padding: CGFloat = 14) -> some View {
        self.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - 通用小组件

struct PageTitle: View {
    let title: String
    var subtitle: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 26, weight: .bold)).foregroundColor(Palette.text)
            if !subtitle.isEmpty {
                Text(subtitle).font(.system(size: 13)).foregroundColor(Palette.text3).lineLimit(2)
            }
        }
    }
}

struct IconBtn: View {
    let icon: String
    var size: CGFloat = 18
    var tint: Color = Palette.sub
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 38, height: 38)
                .background(Palette.card, in: Circle())
                .overlay(Circle().stroke(Color.black.opacity(0.05), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }
}

struct SectionLabel: View {
    let text: String
    var icon: String? = nil
    var trailing: String = ""

    var body: some View {
        HStack(spacing: 6) {
            if let ic = icon {
                Image(systemName: ic).font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.text3)
            }
            Text(text).font(.system(size: 14, weight: .semibold)).foregroundColor(Palette.sub)
            if !trailing.isEmpty {
                Text(trailing).font(.system(size: 13)).foregroundColor(Palette.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let message: String
    var buttons: [AppAlertButton] = []

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40, weight: .light))
                .foregroundColor(Palette.muted)
            Text(title).font(.system(size: 17, weight: .semibold)).foregroundColor(Palette.text)
            Text(message)
                .font(.system(size: 13))
                .foregroundColor(Palette.text3)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, 24)
            HStack(spacing: 10) {
                ForEach(buttons) { b in
                    Button(b.title) { b.action() }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(b.role == .primary ? .white : Palette.brandInk)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(b.role == .primary ? Palette.brand : Palette.brandTint, in: Capsule())
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 12)
    }
}
