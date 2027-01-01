import SwiftUI

struct MacSearchView: View {
    @EnvironmentObject var app: AppModel
    let onDetail: (BookMeta) -> Void

    @State private var key = ""
    @State private var results: [BookMeta] = []
    @State private var searching = false
    @State private var searched = false
    @State private var summary = ""

    private var enabledWithSearch: [BookSource] {
        app.sources.filter { $0.enabled && !$0.searchUrl.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        ZStack {
            Palette.bg.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                searchBar
                if searching {
                    VStack(spacing: 0) {
                        LoadingRow(text: "正在搜索 \(enabledWithSearch.count) 个书源…")
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if !searched {
                    EmptyStateView(icon: "magnifyingglass",
                                   title: "搜索书籍",
                                   message: enabledWithSearch.isEmpty ? "还没有可用于搜索的书源，请先在「书源管理」添加。" : "已启用 \(enabledWithSearch.count) 个可搜索书源，输入书名或作者开始搜索。")
                } else if results.isEmpty {
                    EmptyStateView(icon: "text.magnifyingglass",
                                   title: "没有找到相关书籍",
                                   message: summary.isEmpty ? "换个关键词，或检查已启用书源是否支持搜索。" : summary)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            HStack {
                                Text(summary)
                                    .font(.system(size: 12))
                                    .foregroundColor(Palette.faint)
                                Spacer()
                            }
                            .padding(.horizontal, 4)
                            ForEach(results) { b in
                                Button {
                                    onDetail(b)
                                } label: {
                                    resultRow(b)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                    }
                }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("搜索")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(Palette.text)
            Text("已启用 \(enabledWithSearch.count) 个可搜索书源")
                .font(.system(size: 12))
                .foregroundColor(Palette.faint)
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundColor(Palette.faint)
                TextField("书名 / 作者", text: $key)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .onSubmit { doSearch() }
                if !key.isEmpty {
                    Button {
                        key = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(Palette.faint)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.line, lineWidth: 0.6))

            Button {
                doSearch()
            } label: {
                Text("搜索")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background(searching ? Palette.faint : Palette.brand, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(searching || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .frame(maxWidth: 760, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func resultRow(_ b: BookMeta) -> some View {
        HStack(alignment: .top, spacing: 12) {
            CoverView(url: b.cover, radius: 6)
                .frame(width: 46, height: 62)
            VStack(alignment: .leading, spacing: 4) {
                Text(b.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(b.author.isEmpty ? "佚名" : b.author)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.sub)
                        .lineLimit(1)
                    TagChip(text: b.sourceName.isEmpty ? "未知来源" : b.sourceName)
                }
                if !b.lastChapter.isEmpty {
                    Text("最新：\(b.lastChapter)")
                        .font(.system(size: 12))
                        .foregroundColor(Palette.faint)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Palette.faint)
                .padding(.top, 20)
        }
        .padding(12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        .contentShape(Rectangle())
    }

    private func doSearch() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        searching = true
        results = []
        searched = true
        summary = ""
        let srcs = enabledWithSearch
        Task {
            if srcs.isEmpty {
                searching = false
                summary = "没有已启用且支持搜索的书源"
                return
            }
            let r = await SourceEngine.searchAll(srcs, key: k)
            results = r.results
            if r.results.isEmpty {
                summary = "已搜索 \(srcs.count) 个书源，均无结果"
            } else {
                summary = "共 \(r.results.count) 本 · \(srcs.count) 个书源" + (r.failed > 0 ? "（\(r.failed) 个失败）" : "")
            }
            searching = false
        }
    }
}
