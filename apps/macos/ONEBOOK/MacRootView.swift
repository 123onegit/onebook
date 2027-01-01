import SwiftUI

enum MacTab: String, CaseIterable, Identifiable {
    case shelf
    case store
    case search
    case sources
    case mine

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shelf: return "书架"
        case .store: return "书城"
        case .search: return "搜索"
        case .sources: return "书源管理"
        case .mine: return "我的"
        }
    }

    var icon: String {
        switch self {
        case .shelf: return "books.vertical"
        case .store: return "bag"
        case .search: return "magnifyingglass"
        case .sources: return "square.stack.3d.up"
        case .mine: return "person"
        }
    }
}

struct MacRootView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var tts = TTSPlayer.shared
    @State private var tab: MacTab = .shelf
    @State private var readingBookId: String? = nil
    @State private var detailMeta: BookMeta? = nil

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                Divider().overlay(Palette.line)
                detailArea
            }
            if let id = readingBookId {
                MacReaderView(bookId: id) {
                    readingBookId = nil
                }
                .transition(.opacity)
            }
        }
        .background(Palette.bg)
        .animation(.easeInOut(duration: 0.18), value: readingBookId)
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("onebook.mac.openSources"))) { _ in
            tab = .sources
            detailMeta = nil
        }
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 14))
                    .foregroundColor(Palette.brand)
                Text("ONEBOOK")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Palette.text)
            }
            .padding(.horizontal, 12)
            .padding(.top, 18)
            .padding(.bottom, 14)

            ForEach(MacTab.allCases) { t in
                sidebarItem(t)
            }

            Spacer(minLength: 8)

            if tts.isActive {
                sidebarTTS
            }

            Text("v\(app.appVersion)（\(app.buildNumber)）")
                .font(.system(size: 11))
                .foregroundColor(Palette.faint)
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
        }
        .padding(.horizontal, 10)
        .frame(width: 208)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(hex: 0xEEF0F4))
    }

    private func sidebarItem(_ t: MacTab) -> some View {
        Button {
            tab = t
        } label: {
            HStack(spacing: 10) {
                Image(systemName: t.icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                Text(t.title)
                    .font(.system(size: 14, weight: tab == t ? .semibold : .regular))
                Spacer(minLength: 0)
                if t == .shelf && !app.books.isEmpty {
                    Text("\(app.books.count)")
                        .font(.system(size: 11))
                        .foregroundColor(Palette.faint)
                }
                if t == .sources && !app.sources.isEmpty {
                    Text("\(app.sources.count)")
                        .font(.system(size: 11))
                        .foregroundColor(Palette.faint)
                }
            }
            .foregroundColor(tab == t ? Palette.brand : Palette.text.opacity(0.8))
            .padding(.horizontal, 10)
            .frame(height: 36)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tab == t ? Palette.brandSoft : Color.clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var sidebarTTS: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.brand)
                Text("朗读中")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Palette.sub)
                Spacer(minLength: 0)
            }
            Text(tts.loading ? "合成中…" : tts.sentence)
                .font(.system(size: 11))
                .foregroundColor(Palette.sub)
                .lineLimit(2)
            HStack(spacing: 8) {
                Button {
                    tts.toggle()
                } label: {
                    Image(systemName: tts.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.brand)
                        .frame(width: 28, height: 28)
                        .background(Palette.brandSoft, in: Circle())
                }
                .buttonStyle(.plain)
                Button {
                    tts.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Palette.sub)
                        .frame(width: 28, height: 28)
                        .background(Color(hex: 0xE3E7EC), in: Circle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        .padding(.horizontal, 2)
        .padding(.bottom, 8)
    }

    // MARK: - 内容区

    @ViewBuilder
    private var detailArea: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()

            switch tab {
            case .shelf:
                MacShelfView(onOpen: { readingBookId = $0 }, onOpenSources: { tab = .sources })
            case .store:
                MacStoreView(onDetail: { detailMeta = $0 })
            case .search:
                MacSearchView(onDetail: { detailMeta = $0 })
            case .sources:
                MacSourcesView()
            case .mine:
                MacMineView()
            }

            if let meta = detailMeta {
                Color.black.opacity(0.34)
                    .ignoresSafeArea()
                    .onTapGesture { detailMeta = nil }
                    .transition(.opacity)
                MacDetailView(meta: meta, onClose: { detailMeta = nil }, onRead: { id in
                    detailMeta = nil
                    readingBookId = id
                })
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }

            if let t = app.toast {
                VStack {
                    Spacer()
                    Text(t)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .padding(.bottom, 26)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .animation(.easeInOut(duration: 0.16), value: detailMeta)
        .animation(.easeInOut(duration: 0.2), value: app.toast)
    }
}
