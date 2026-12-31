import SwiftUI

@main
struct OneBookApp: App {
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
    @StateObject private var tts = TTSPlayer.shared

    var body: some View {
        TabView {
            ShelfView()
                .tabItem { Label("书架", systemImage: "books.vertical") }
            StoreView()
                .tabItem { Label("书城", systemImage: "bag") }
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            MineView()
                .tabItem { Label("我的", systemImage: "person") }
        }
        .tint(Palette.brand)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if tts.isActive { TTSMiniBar() }
                if let t = app.toast {
                    Text(t)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .padding(.horizontal, 24)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .padding(.bottom, 58)
            .animation(.easeInOut(duration: 0.2), value: app.toast)
            .animation(.easeInOut(duration: 0.2), value: tts.isActive)
        }
    }
}

struct TTSMiniBar: View {
    @ObservedObject private var tts = TTSPlayer.shared

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Palette.brand)
            VStack(alignment: .leading, spacing: 2) {
                Text(tts.chapterLabel.isEmpty ? "朗读中" : tts.chapterLabel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                Text(tts.loading ? "合成中…" : tts.sentence)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.sub)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                tts.toggle()
            } label: {
                Image(systemName: tts.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.brand)
                    .frame(width: 34, height: 34)
                    .background(Palette.brandSoft, in: Circle())
            }
            Button {
                tts.stop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Palette.sub)
                    .frame(width: 34, height: 34)
                    .background(Color(hex: 0xEEF0F3), in: Circle())
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.black.opacity(0.05), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.08), radius: 10, y: 3)
        .padding(.horizontal, 12)
    }
}
