import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let meta: BookMeta

    @State private var info: BookMeta?
    @State private var inShelf = false
    @State private var loadingToc = false
    @State private var errorMsg: String?
    @State private var reading: Book?

    private var current: BookMeta { info ?? meta }

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.bg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        actionRow
                        if let e = errorMsg {
                            Text(e)
                                .font(.system(size: 13))
                                .foregroundColor(Palette.danger)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Palette.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        if !current.intro.isEmpty {
                            section(title: "简介") {
                                Text(current.intro)
                                    .font(.system(size: 14))
                                    .foregroundColor(Palette.text)
                                    .lineSpacing(5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        infoSection
                    }
                    .padding(16)
                    .padding(.bottom, 24)
                }
            }
            .navigationTitle("书籍详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                inShelf = app.book(id: meta.id) != nil
                refreshInfo()
            }
            .fullScreenCover(item: $reading) { b in
                ReaderView(bookId: b.id)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            CoverView(url: current.cover, radius: 10)
                .frame(width: 96, height: 132)
            VStack(alignment: .leading, spacing: 7) {
                Text(current.title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(Palette.text)
                    .lineLimit(3)
                Text(current.author.isEmpty ? "佚名" : current.author)
                    .font(.system(size: 13))
                    .foregroundColor(Palette.sub)
                if !current.kind.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(current.kind.components(separatedBy: ",").filter { !$0.isEmpty }, id: \.self) { k in
                                TagChip(text: k.trimmingCharacters(in: .whitespaces))
                            }
                        }
                    }
                }
                HStack(spacing: 6) {
                    Image(systemName: "globe").font(.system(size: 11)).foregroundColor(Palette.faint)
                    Text(current.sourceName.isEmpty ? "未知来源" : current.sourceName)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                addShelf()
            } label: {
                Label(inShelf ? "已在书架" : "加入书架", systemImage: inShelf ? "checkmark" : "plus")
            }
            .buttonStyle(PrimaryButtonStyle(color: inShelf ? Palette.sub : Palette.brand, filled: false))
            .disabled(inShelf)

            Button {
                startReading()
            } label: {
                HStack(spacing: 6) {
                    if loadingToc {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: "book.fill")
                    }
                    Text(loadingToc ? "加载目录…" : "开始阅读")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(loadingToc)
        }
    }

    private var infoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !formatWordCount(current.wordCount).isEmpty {
                infoRow(label: "字数", value: formatWordCount(current.wordCount))
            }
            if !current.lastChapter.isEmpty {
                infoRow(label: "最新章节", value: current.lastChapter)
            }
            infoRow(label: "书源", value: current.sourceName)
        }
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).font(.system(size: 13)).foregroundColor(Palette.faint).frame(width: 60, alignment: .leading)
            Text(value).font(.system(size: 13)).foregroundColor(Palette.text).lineLimit(2)
            Spacer(minLength: 0)
        }
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
            content().padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        }
    }

    // MARK: - 逻辑

    private func refreshInfo() {
        guard let src = app.sources.first(where: { $0.url == meta.sourceUrl }) else { return }
        Task {
            if let ni = await SourceEngine.bookInfo(source: src, bookUrl: meta.bookUrl) {
                var merged = meta
                if !ni.title.isEmpty { merged.title = ni.title }
                if !ni.author.isEmpty { merged.author = ni.author }
                if !ni.kind.isEmpty { merged.kind = ni.kind }
                if !ni.wordCount.isEmpty { merged.wordCount = ni.wordCount }
                if !ni.lastChapter.isEmpty { merged.lastChapter = ni.lastChapter }
                if !ni.intro.isEmpty { merged.intro = ni.intro }
                if !ni.cover.isEmpty { merged.cover = ni.cover }
                info = merged
            }
        }
    }

    private func addShelf() {
        guard !inShelf else { return }
        app.addToShelf(current)
        inShelf = true
        app.showToast("已加入书架")
    }

    private func startReading() {
        guard !loadingToc else { return }
        if let b = app.book(id: meta.id), !b.chapters.isEmpty {
            reading = b
            return
        }
        loadingToc = true
        errorMsg = nil
        Task {
            defer { loadingToc = false }
            guard let src = app.sources.first(where: { $0.url == meta.sourceUrl }) else {
                errorMsg = "找不到这本书对应的书源，请重新搜索后再试"
                return
            }
            do {
                let res = try await SourceEngine.toc(source: src, bookUrl: meta.bookUrl)
                let b = app.addToShelf(current, chapters: res.chapters, tocUrl: res.tocUrl)
                inShelf = true
                reading = app.book(id: b.id) ?? b
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}
