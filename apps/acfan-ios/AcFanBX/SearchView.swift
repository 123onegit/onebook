import SwiftUI

/// 搜索：按漫画名 / 作者搜索，结果分页「加载更多」，支持一键加入书架、最近搜索记录
struct SearchView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var items: [MangaItem] = []
    @State private var page = 1
    @State private var total = 0
    @State private var totalPages = 0
    @State private var loading = false
    @State private var done = false
    @State private var errorText = ""
    @State private var seq = 0
    @State private var adding: Set<String> = []
    @State private var added: Set<String> = []
    @FocusState private var focused: Bool

    private var history: [String] { app.prefs.searches }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    searchBar
                    historyRow
                    statusRow
                    LazyVStack(spacing: 10) {
                        ForEach(items) { it in resultCard(it) }
                    }
                    moreRow
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task {
            let initial = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if !initial.isEmpty && items.isEmpty { await runSearch(initial, page: 1, append: false) }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            IconBtn(icon: "chevron.left", action: { dismiss() })
            PageTitle(title: "搜索", subtitle: "在聚合漫画统一源中按漫画名 / 作者搜索")
            Spacer(minLength: 0)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Palette.muted)
            TextField("输入漫画名或作者，回车搜索", text: $query)
                .font(.system(size: 15))
                .foregroundColor(Palette.text)
                .submitLabel(.search)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
                .focused($focused)
                .onSubmit { Task { await runSearch(query, page: 1, append: false) } }
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(Palette.muted)
                }
                .buttonStyle(.plain)
            }
            Button {
                Task { await runSearch(query, page: 1, append: false) }
            } label: {
                Text("搜索")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Palette.brand, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 50)
        .background(Palette.card, in: Capsule())
        .overlay(Capsule().stroke(Color.black.opacity(0.05), lineWidth: 0.6))
    }

    @ViewBuilder private var historyRow: some View {
        if !history.isEmpty {
            FlowLayout(spacing: 8, lineSpacing: 8) {
                Text("最近搜索").font(.system(size: 12)).foregroundColor(Palette.muted)
                ForEach(history, id: \.self) { q in
                    Chip(text: q) {
                        query = q
                        Task { await runSearch(q, page: 1, append: false) }
                    }
                }
                Chip(text: "清空", icon: "trash") {
                    app.clearSearches()
                }
            }
        }
    }

    @ViewBuilder private var statusRow: some View {
        if loading && page == 1 {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("正在搜索「\(query)」…").font(.system(size: 12)).foregroundColor(Palette.text3)
            }
        } else if !errorText.isEmpty && items.isEmpty {
            Text(errorText).font(.system(size: 12)).foregroundColor(Palette.danger)
        } else if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("输入关键词开始搜索，例如：斗罗、海贼、火影")
                .font(.system(size: 12))
                .foregroundColor(Palette.muted)
        } else if loading {
            HStack(spacing: 8) {
                ProgressView().scaleEffect(0.7)
                Text("正在加载下一页…").font(.system(size: 12)).foregroundColor(Palette.text3)
            }
        } else if items.isEmpty && !errorText.isEmpty {
            Text(errorText).font(.system(size: 12)).foregroundColor(Palette.danger)
        } else if items.isEmpty && !done {
            Text("输入关键词开始搜索，例如：斗罗、海贼、火影").font(.system(size: 12)).foregroundColor(Palette.muted)
        } else if items.isEmpty {
            Text("没有找到与「\(query)」相关的漫画，换个关键词试试")
                .font(.system(size: 12))
                .foregroundColor(Palette.text3)
        } else {
            Text("找到 \(total > 0 ? total : items.count) 条结果 · 已显示 \(items.count) 条")
                .font(.system(size: 12))
                .foregroundColor(Palette.text3)
        }
    }

    private func resultCard(_ it: MangaItem) -> some View {
        NavigationLink(value: Route.detail(id: it.id, cover: it.cover)) {
            HStack(alignment: .top, spacing: 12) {
                CoverImage(url: it.cover, title: it.title, radius: 8, fontSize: 12)
                    .frame(width: 74, height: 100)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top, spacing: 6) {
                        Text(it.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.text)
                            .lineLimit(2)
                        if !it.lastChapter.isEmpty {
                            Tag(text: it.lastChapter, color: Palette.text3)
                        }
                    }
                    Text(it.author.isEmpty ? "佚名" : it.author + (it.kind.isEmpty ? "" : " · " + it.kind))
                        .font(.system(size: 12))
                        .foregroundColor(Palette.text3)
                        .lineLimit(1)
                    Text(it.intro.isEmpty ? "暂无简介" : it.intro)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.sub)
                        .lineLimit(2)
                        .lineSpacing(2)
                    HStack(spacing: 5) {
                        ForEach(it.kindList.prefix(3), id: \.self) { k in Tag(text: k) }
                        Spacer(minLength: 0)
                        Button {
                            Task { await addToShelf(it) }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: added.contains(it.id) ? "checkmark" : "plus")
                                    .font(.system(size: 10, weight: .bold))
                                Text(added.contains(it.id) ? "已加入书架" : (adding.contains(it.id) ? "加入中…" : "加入书架"))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor(added.contains(it.id) ? Palette.success : Palette.brandInk)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(added.contains(it.id) ? Palette.successBg : Palette.brandTint, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(added.contains(it.id) || adding.contains(it.id))
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var moreRow: some View {
        if !items.isEmpty && !loading {
            if done {
                Text("已加载全部搜索结果")
                    .font(.system(size: 12))
                    .foregroundColor(Palette.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else {
                HStack {
                    Spacer()
                    Button {
                        Task { await runSearch(query, page: page + 1, append: true) }
                    } label: {
                        Text("加载更多")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Palette.brandInk)
                            .padding(.horizontal, 22)
                            .frame(height: 40)
                            .background(Palette.brandTint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.vertical, 8)
            }
        }
    }

    @MainActor private func addToShelf(_ it: MangaItem) async {
        guard !adding.contains(it.id), !added.contains(it.id) else { return }
        adding.insert(it.id)
        defer { adding.remove(it.id) }
        do {
            let d = try await app.detail(id: it.id, altCover: it.cover)
            app.addToShelf(info: d.info, chapters: d.chapters)
            added.insert(it.id)
            app.showToast("已加入书架：\(d.info.title)")
        } catch {
            app.showToast("加入失败：" + errText(error))
        }
    }

    @MainActor private func runSearch(_ raw: String, page targetPage: Int, append: Bool) async {
        let q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            app.showToast("请输入漫画名或作者")
            return
        }
        query = q
        seq += 1
        let mySeq = seq
        if append {
            loading = true
        } else {
            items = []
            page = 1
            total = 0
            totalPages = 0
            loading = true
            done = false
            errorText = ""
        }
        do {
            let res = try await Gooj.search(keyword: q, page: targetPage)
            guard mySeq == seq else { return }
            if append {
                var seen = Set(items.map { $0.id })
                for it in res.items where !seen.contains(it.id) {
                    seen.insert(it.id)
                    items.append(it)
                }
            } else {
                items = res.items
            }
            page = res.page > 0 ? res.page : targetPage
            total = res.total > 0 ? res.total : items.count
            totalPages = res.totalPages
            done = res.items.isEmpty || (res.totalPages > 0 && page >= res.totalPages)
            errorText = ""
            app.addSearch(q)
        } catch {
            guard mySeq == seq else { return }
            errorText = errText(error)
            app.showToast("搜索失败：" + errText(error))
        }
        loading = false
    }
}
