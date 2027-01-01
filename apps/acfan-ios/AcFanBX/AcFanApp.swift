import SwiftUI

@main
struct AcFanApp: App {
    @StateObject private var app = AppModel.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .tint(Palette.brand)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        ZStack {
            TabView(selection: $app.selectedTab) {
                HomeView()
                    .tabItem { Label("首页", systemImage: "house.fill") }
                    .tag(0)
                ShelfView()
                    .tabItem { Label("书架", systemImage: "books.vertical.fill") }
                    .tag(1)
                DownloadsView()
                    .tabItem { Label("缓存", systemImage: "arrow.down.circle.fill") }
                    .tag(2)
                MineView()
                    .tabItem { Label("我的", systemImage: "person.fill") }
                    .tag(3)
            }
            .tint(Palette.brand)
            .id(app.resetToken)

            if let t = app.toast {
                VStack {
                    Spacer()
                    Text(t)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .padding(.horizontal, 28)
                        .padding(.bottom, 78)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                .animation(.easeInOut(duration: 0.2), value: app.toast)
                .allowsHitTesting(false)
            }

            if let d = app.updateDialog {
                UpdateDialogView(dialog: d)
            }
        }
        .fullScreenCover(item: $app.readerTarget) { target in
            ReaderScreen(target: target)
                .environmentObject(app)
        }
        .task { await app.launchTasks() }
    }
}

/// 发现新版本弹窗（只提示，不做远程自动更新）
struct UpdateDialogView: View {
    @EnvironmentObject var app: AppModel
    let dialog: UpdateDialog

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ZStack {
                    Circle().fill(Palette.brandTint).frame(width: 54, height: 54)
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundColor(Palette.brand)
                }
                Text("发现新版本")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Palette.text)
                Text("v\(dialog.latest)")
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundColor(Palette.brand)
                Text("官网已发布新版本（当前版本 v\(dialog.current)）。\n请前往官网下载最新版本。")
                    .font(.system(size: 14))
                    .foregroundColor(Palette.sub)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                Text(Gooj.siteURL)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Palette.brandInk)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Palette.brandTint, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack(spacing: 10) {
                    Button {
                        app.ignoreUpdate(dialog.latest)
                    } label: {
                        Text("稍后再说")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.sub)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Palette.sunken, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button {
                        app.updateDialog = nil
                        app.openSite()
                    } label: {
                        Text("前往官网下载")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Palette.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 24)
            .frame(maxWidth: 330)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.18), radius: 24, x: 0, y: 10)
            )
            .padding(.horizontal, 28)
        }
    }
}
