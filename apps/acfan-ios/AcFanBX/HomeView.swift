import SwiftUI

/// 首页（书城）：默认进入，从内容源加载并缓存；栏目筛选（直显 7 项，其余收进「更多栏目」左侧弹层）
/// 每批 24 本瀑布流分页；加载过的每一页写入本地缓存（先显示缓存再后台刷新；联网失败回退页面缓存）
struct HomeView: View {
    @EnvironmentObject var app: AppModel
    @State private var path = NavigationPath()

    @State private var cat = "hot"
    @State private var items: [MangaItem] = []
    @State private var rendered = 0
    @State private var total = 0
    @State private var totalPages = 0
    @State private var pageLoaded = 0
    @State private var loading = true
    @State private var loadingMore = false
    @State private var refreshing = false
    @State private var done = false
    @State private var fromCache = false
    @State private var cacheAt: Double = 0
    @State private var errorText = ""
    @State private var showPicker = false
    @State private var seq = 0
    @State private var started = false

    private let batch = 24
    private let visibleCats = 7
    private let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        header
                        searchEntry
                        chipsRow
                        statusRow
                        grid
                        sentinel
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 28)
                }
                if showPicker { categoryPicker }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .detail(let id, let cover):
                    DetailView(mangaId: id, listCover: cover)
                case .search:
                    SearchView()
                }
            }
        }
        .task {
            if !started {
                started = true
                await start()
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center) {
            PageTitle(title: "首页")
            Spacer()
            IconBtn(icon: "arrow.clockwise", action: { Task { await refreshTapped() } })
        }
    }

    private var searchEntry: some View {
        Button {
            path.append(Route.search)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Palette.muted)
                Text("搜索漫画名或作者")
                    .font(.system(size: 14))
                    .foregroundColor(Palette.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .frame(maxWidth: .infinity)
            .background(Palette.card, in: Capsule())
            .overlay(Capsule().stroke(Color.black.opacity(0.05), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }

    private var visibleCategories: [GoojCategory] {
        var vis = Array(Gooj.categories.prefix(visibleCats))
        if !vis.contains(where: { $0.key == cat }), let cur = Gooj.categories.first(where: { $0.key == cat }), !vis.isEmpty {
            vis[vis.count - 1] = cur
        }
        return vis
    }

    private var chipsRow: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(visibleCategories) { c in
                Chip(text: c.title, on: c.key == cat) {
                    if c.key != cat { Task { await switchCat(c.key) } }
                }
            }
            Chip(text: "更多栏目", on: false, icon: "ellipsis") {
                withAnimation(.easeOut(duration: 0.18)) { showPicker = true }
            }
        }
    }

    @ViewBuilder private var statusRow: some View {
        if loading && items.isEmpty {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("正在加载「\(app.categoryTitle(cat))」…")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.text3)
            }
        } else if !errorText.isEmpty && items.isEmpty {
            HStack(spacing: 8) {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.danger)
                    .lineLimit(3)
                Button("重试") { Task { await fetchPage(1, replace: true) } }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.brand)
            }
        } else {
            FlowLayout(spacing: 8, lineSpacing: 4) {
                if fromCache {
                    Text("缓存 · \(agoText(cacheAt))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.brandInk)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Palette.brandTint, in: Capsule())
                }
                if refreshing {
                    HStack(spacing: 4) {
                        ProgressView().scaleEffect(0.5).frame(width: 12, height: 12)
                        Text("正在后台刷新…").font(.system(size: 12)).foregroundColor(Palette.text3)
                    }
                }
                if !items.isEmpty {
                    Text("已加载 \(rendered) / \(items.count) 本" + (total > 0 ? " · 栏目共 \(total) 本" : ""))
                        .font(.system(size: 12))
                        .foregroundColor(Palette.text3)
                }
                if !errorText.isEmpty && !items.isEmpty {
                    Text("刷新失败：\(errorText)")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.danger)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 网格

    @ViewBuilder private var grid: some View {
        if loading && items.isEmpty {
            LazyVGrid(columns: cols, spacing: 14) {
                ForEach(0..<18, id: \.self) { _ in skeletonCard }
            }
        } else if !items.isEmpty {
            LazyVGrid(columns: cols, spacing: 14) {
                ForEach(Array(items.indices.prefix(rendered)), id: \.self) { idx in
                    let it = items[idx]
                    Button {
                        path.append(Route.detail(id: it.id, cover: it.cover))
                    } label: {
                        card(it)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if idx >= rendered - 6 { Task { await loadMore() } }
                    }
                }
            }
        }
    }

    private func card(_ it: MangaItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                CoverImage(url: it.cover, title: it.title, radius: 10, fontSize: 15)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                if !it.lastChapter.isEmpty {
                    Text(it.lastChapter)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .padding(5)
                }
            }
            Text(it.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 34, alignment: .topLeading)
            Text(it.author.isEmpty ? (it.kind.isEmpty ? "漫画" : it.kind) : it.author)
                .font(.system(size: 11))
                .foregroundColor(Palette.text3)
                .lineLimit(1)
        }
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.sunken)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4).fill(Palette.sunken).frame(height: 10)
            RoundedRectangle(cornerRadius: 4).fill(Palette.sunken).frame(width: 60, height: 8)
        }
    }

    @ViewBuilder private var sentinel: some View {
        if loading || (!errorText.isEmpty && items.isEmpty) || items.isEmpty {
            EmptyView()
        } else if rendered < items.count {
            HStack(spacing: 6) {
                Spacer()
                ProgressView().scaleEffect(0.7)
                Text("继续下滑加载更多").font(.system(size: 12)).foregroundColor(Palette.muted)
                Spacer()
            }
            .padding(.vertical, 14)
        } else if done {
            Text("已加载全部 \(items.count) 本")
                .font(.system(size: 12))
                .foregroundColor(Palette.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        } else if loadingMore {
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.7)
                Text("正在加载下一批…").font(.system(size: 12)).foregroundColor(Palette.muted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        } else if !errorText.isEmpty {
            HStack(spacing: 8) {
                Text(errorText).font(.system(size: 12)).foregroundColor(Palette.danger).lineLimit(2)
                Button("重试") { Task { await loadMore() } }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.brand)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        } else {
            Text("下滑加载更多")
                .font(.system(size: 12))
                .foregroundColor(Palette.muted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
    }

    // MARK: - 栏目弹层（左侧，点击外部关闭）

    private var categoryPicker: some View {
        ZStack(alignment: .leading) {
            Color.black.opacity(0.38)
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { showPicker = false } }
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("选择栏目").font(.system(size: 16, weight: .bold)).foregroundColor(Palette.text)
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showPicker = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Palette.sub)
                            .frame(width: 30, height: 30)
                            .background(Palette.sunken, in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(Gooj.categories) { c in
                            Button {
                                withAnimation(.easeOut(duration: 0.18)) { showPicker = false }
                                if c.key != cat { Task { await switchCat(c.key) } }
                            } label: {
                                HStack {
                                    Text(c.title)
                                        .font(.system(size: 15, weight: c.key == cat ? .semibold : .regular))
                                        .foregroundColor(c.key == cat ? Palette.brandInk : Palette.text)
                                    Spacer()
                                    if c.key == cat {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundColor(Palette.brand)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .background(c.key == cat ? Palette.brandTint : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 24)
                }
            }
            .frame(width: 292)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.card.ignoresSafeArea())
            .transition(.move(edge: .leading))
        }
    }

    // MARK: - 数据加载

    @MainActor private func start() async {
        let saved = app.prefs.storeCat
        cat = Gooj.categoryKeys.contains(saved) ? saved : "hot"
        await switchCat(cat)
    }

    @MainActor private func refreshTapped() async {
        app.showToast("正在刷新「\(app.categoryTitle(cat))」")
        await fetchPage(1, replace: true)
    }

    @MainActor private func switchCat(_ key: String) async {
        cat = key
        app.prefs.storeCat = key
        app.save()
        seq += 1
        let mySeq = seq
        items = []
        rendered = 0
        total = 0
        totalPages = 0
        pageLoaded = 0
        done = false
        errorText = ""
        fromCache = false
        loading = true
        loadingMore = false
        refreshing = false
        // 1) 先显示本地缓存（30 分钟内视为新鲜，过期也先展示再后台刷新）
        if let cached = app.storeCacheGet(key, 1), !cached.items.isEmpty, mySeq == seq {
            items = cached.items
            total = cached.total > 0 ? cached.total : cached.items.count
            totalPages = cached.totalPages
            cacheAt = cached.at
            fromCache = true
            loading = false
            pageLoaded = 1
            rendered = min(cached.items.count, batch)
            done = false
        }
        // 2) 后台拉取最新第 1 页并替换
        await fetchPage(1, replace: true)
    }

    @MainActor private func loadMore() async {
        if loading || loadingMore || !errorText.isEmpty { return }
        if rendered < items.count {
            rendered = min(items.count, rendered + batch)
            return
        }
        if done { return }
        await fetchPage(pageLoaded + 1, replace: false)
    }

    @MainActor private func fetchPage(_ page: Int, replace: Bool) async {
        seq += 1
        let mySeq = seq
        let curCat = cat
        let keepVisible = replace && !items.isEmpty && fromCache
        if replace {
            errorText = ""
            if keepVisible {
                refreshing = true
            } else {
                loading = true
                items = []
                rendered = 0
                pageLoaded = 0
                done = false
                fromCache = false
                refreshing = false
            }
        } else {
            loadingMore = true
            errorText = ""
        }
        var keepDom = false
        var ok = false
        do {
            let res = try await Gooj.browse(cat: curCat, page: page)
            guard mySeq == seq else { return }
            if replace {
                let same = rendered > 0 && items.count == res.items.count && zip(items, res.items).allSatisfy { $0.id == $1.id }
                items = res.items
                if !same { rendered = 0 }
                keepDom = same
                cacheAt = nowMillis()
                fromCache = false
                if !res.items.isEmpty { app.storeCacheSet(curCat, page, res) }
            } else {
                var seen = Set(items.map { $0.id })
                for it in res.items where !seen.contains(it.id) {
                    seen.insert(it.id)
                    items.append(it)
                }
            }
            pageLoaded = res.page > 0 ? res.page : page
            if res.total > 0 { total = res.total }
            totalPages = res.totalPages
            done = res.items.isEmpty || (res.totalPages > 0 && pageLoaded >= res.totalPages)
            loading = false
            loadingMore = false
            refreshing = false
            errorText = ""
            ok = true
        } catch {
            guard mySeq == seq else { return }
            loading = false
            loadingMore = false
            refreshing = false
            errorText = errText(error)
            // 联网失败：第 2 页起回退到本地页面缓存（看过的页离线也能继续滑）
            if !replace && !items.isEmpty, let cached = app.storeCacheGet(curCat, page), !cached.items.isEmpty {
                var seen = Set(items.map { $0.id })
                for it in cached.items where !seen.contains(it.id) {
                    seen.insert(it.id)
                    items.append(it)
                }
                pageLoaded = cached.page > 0 ? cached.page : page
                if cached.total > 0 { total = cached.total }
                totalPages = cached.totalPages
                done = totalPages > 0 && pageLoaded >= totalPages
                fromCache = true
                cacheAt = cached.at
                errorText = ""
            }
            if replace, !errorText.isEmpty, !items.isEmpty, fromCache {
                app.showToast("刷新失败，正在显示本地缓存")
            }
        }
        guard mySeq == seq else { return }
        if replace {
            if ok && !keepDom { rendered = min(items.count, rendered + batch) }
        } else if ok {
            rendered = min(items.count, rendered + batch)
        }
        // 内容不足一屏（返回不足一批）时自动补下一批
        if errorText.isEmpty, !done, !loadingMore, rendered >= items.count, items.count < batch {
            await fetchPage(pageLoaded + 1, replace: false)
        }
    }
}
