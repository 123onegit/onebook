import SwiftUI

/// 应用内统一风格的弹窗（替代系统 .alert）：
/// 半透明暗色遮罩 + 白色 24pt 圆角卡片 + 底部并排胶囊按钮（取消浅灰底、主操作品牌蓝实心、危险操作红色）。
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
        case .normal, .cancel: return Color(hex: 0xF1F4F8)
        }
    }

    private func fgColor(_ role: AppAlertButton.Role) -> Color {
        switch role {
        case .primary, .destructive: return .white
        case .normal, .cancel: return Color(hex: 0x3A4A5A)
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
    /// 统一风格弹窗：`buttons` 按从左到右顺序渲染
    func appAlert(isPresented: Binding<Bool>, title: String, message: String, buttons: [AppAlertButton]) -> some View {
        modifier(AppAlertModifier(isPresented: isPresented, title: title, message: message, buttons: buttons))
    }
}
