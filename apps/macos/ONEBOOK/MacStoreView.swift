import SwiftUI

struct MacStoreView: View {
    @EnvironmentObject var app: AppModel
    let onDetail: (BookMeta) -> Void

    @State private var sourceUrl: String = ""
    @State private var channelIndex: Int = 0
    @State private var books: [BookMeta] = []
    @State private var loading = false
    @State private var loadingMore = false
    @State private var page = 1
    @State private var finished = false
    @State private var errorMsg: String? = nil
    @State private var loadedKey = ""
    @State private var appeared = false

    private let columns = [GridItem(.adaptive(minimum: 132, maximum: 170), spacing: 16, alignment: .top)]

    private var exploreSources: [BookSource] {
        app.sources.filter { s in
            s.enabled && ((s.enabledExplore && !s.exploreUrl.trimmingCharacters(in: .whitespaces).isEmpty) || !s.searchUrl.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var disabledCount: Int {
        app.sources.filter { !$0.enabled }.count
    }

    private var currentSource: BookSource? {
        exploreSources.first(where: { $0.url == sourceUrl }) ?? exploreSources.first
    }

    private var channels: [Channel] {
        guard let s = currentSource else { return [] }
        return SourceEngine.exploreChannels(s)
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            if exploreSources.isEmpty {
                EmptyStateView(icon: "bag",
                               title: app.sources.isEmpty ? "还没有书源" : "已启用的书源都没有发现页",
                               message: "添加 Legado 格式书源（地址或 JSON）后，书城会自动按书源栏目展示内容。安装包不内置任何书源。",
                               actionTitle: "去书源管理",
                               action: { onSwitchToSources() })
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    if disabledCount > 0 { disabledBanner }
                    channelBar
                    Divider().overlay(Palette.line)
                    content
                }
            }
        }
        .onAppear {
            if !appeared {
                appeared = true
                ensureSource()
            }
        }
        .onChange(of: app.sources.count) { _ in
            ensureSource()
        }
    }

    private func onSwitchToSources() {
        // 通过通知让根视图切到书源管理（避免多层绑定）
        NotificationCenter.default.post(name: Notification.Name("onebook.mac.openSources"), object: nil)
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 12) {
            Text("书城")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(Palette.text)
            sourceMenu
            Spacer(minLength: 0)
            Text("\(exploreSources.count) 个书源参与")
                .font(.system(size: 12))
                .foregroundColor(Palette.faint)
            Button {
                load(reset: true)
            } label: {
                Label("刷新", systemImage: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Palette.brand)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Palette.brandSoft, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(loading)
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(exploreSources) { s in
                Button {
                    selectSource(s.url)
                } label: {
                    if s.url == currentSource?.url {
                        Label(s.name, systemImage: "checkmark")
                    } else {
                        Text(s.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "books.vertical.fill").font(.system(size: 12))
                Text(currentSource?.name ?? "选择书源")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .foregroundColor(Palette.brand)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Palette.brandSoft, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var disabledBanner: some View {
        Button {
            onSwitchToSources()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "info.circle").font(.system(size: 12))
                Text("有 \(disabledCount) 个已关闭书源未参与书城").font(.system(size: 12))
                Spacer(minLength: 0)
                Text("去管理").font(.system(size: 12, weight: .semibold))
            }
            .foregroundColor(Palette.warn)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.warn.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    private var channelBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(channels.indices, id: \.self) { idx in
                    let ch = channels[idx]
                    Button {
                        channelIndex = idx
                        load(reset: true)
                    } label: {
                        Text(ch.name)
                            .font(.system(size: 13, weight: idx == channelIndex ? .semibold : .regular))
                            .foregroundColor(idx == channelIndex ? .white : Palette.text)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(idx == channelIndex ? Palette.brand : Palette.card, in: Capsule())
                            .overlay(Capsule().stroke(idx == channelIndex ? Color.clear : Palette.line, lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
    }

    // MARK: - 列表

    @ViewBuilder
    private var content: some View {
        if loading && books.isEmpty {
            VStack(spacing: 0) {
                LoadingRow(text: "正在加载书城…")
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if books.isEmpty {
            EmptyStateView(icon: "tray",
                           title: "暂无内容",
                           message: errorMsg ?? "这个栏目暂时没有内容，换个栏目或书源试试。",
                           actionTitle: "重新加载",
                           action: { load(reset: true) })
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(books) { b in
                        Button {
                            onDetail(b)
                        } label: {
                            storeCell(b)
                        }
                        .buttonStyle(.plain)
                        .onAppear { loadMoreIfNeeded(b) }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 14)
                footer
                    .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if loadingMore {
            LoadingRow(text: "加载更多…")
        } else if finished {
            Text("已加载全部 \(books.count) 本")
                .font(.system(size: 12))
                .foregroundColor(Palette.faint)
                .padding(.vertical, 18)
        } else if loading {
            LoadingRow(text: "刷新中…")
        } else {
            Color.clear.frame(height: 24)
        }
    }

    private func storeCell(_ b: BookMeta) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(url: b.cover, radius: 8)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
            Text(b.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(b.author.isEmpty ? "佚名" : b.author)
                .font(.system(size: 11))
                .foregroundColor(Palette.faint)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    // MARK: - 逻辑

    private func ensureSource() {
        guard !exploreSources.isEmpty else {
            books = []
            loading = false
            return
        }
        if sourceUrl.isEmpty || !exploreSources.contains(where: { $0.url == sourceUrl }) || channelIndex >= channels.count {
            sourceUrl = exploreSources[0].url
            channelIndex = 0
        }
        load(reset: true)
    }

    private func selectSource(_ url: String) {
        sourceUrl = url
        channelIndex = 0
        load(reset: true)
    }

    private func channelKey(_ src: BookSource, _ ch: Channel) -> String {
        src.url + "|" + ch.name + "|" + ch.url
    }

    private func load(reset: Bool) {
        guard reset, let src = currentSource, channels.indices.contains(channelIndex) else { return }
        let ch = channels[channelIndex]
        let key = channelKey(src, ch)
        loadedKey = key
        page = 1
        finished = false
        errorMsg = nil
        loadingMore = false
        if let cached = app.cacheGet(app.storeKey(src.url, ch.name + "|" + ch.url)) {
            books = cached.books
        } else {
            books = []
        }
        loading = true
        Task {
            await fetchPage(src: src, ch: ch, pageNo: 1, key: key, append: false)
        }
    }

    private func fetchPage(src: BookSource, ch: Channel, pageNo: Int, key: String, append: Bool) async {
        do {
            let list = try await SourceEngine.explore(source: src, channel: ch, page: pageNo)
            guard loadedKey == key else { return }
            let cacheKey = app.storeKey(src.url, ch.name + "|" + ch.url)
            if append {
                var seen = Set(books.map { $0.id })
                var added = 0
                for b in list where !seen.contains(b.id) {
                    seen.insert(b.id)
                    books.append(b)
                    added += 1
                }
                page = pageNo
                if list.isEmpty || added == 0 || list.count < 24 { finished = true }
                app.cacheSet(cacheKey, books: books)
                loadingMore = false
            } else {
                if !list.isEmpty {
                    books = list
                    errorMsg = nil
                    app.cacheSet(cacheKey, books: list)
                    if list.count < 24 { finished = true }
                } else if books.isEmpty {
                    errorMsg = "这个栏目暂时没有内容"
                }
                loading = false
            }
        } catch {
            guard loadedKey == key else { return }
            if append {
                loadingMore = false
            } else {
                if books.isEmpty { errorMsg = "加载失败：\(error.localizedDescription)" }
                loading = false
            }
        }
    }

    private func loadMoreIfNeeded(_ current: BookMeta) {
        guard let src = currentSource, channels.indices.contains(channelIndex) else { return }
        guard let idx = books.firstIndex(where: { $0.id == current.id }) else { return }
        if idx >= books.count - 6 && !loading && !loadingMore && !finished {
            loadingMore = true
            let nextPage = page + 1
            let ch = channels[channelIndex]
            let key = loadedKey
            Task {
                await fetchPage(src: src, ch: ch, pageNo: nextPage, key: key, append: true)
            }
        }
    }
}
