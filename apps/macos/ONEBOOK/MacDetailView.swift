import SwiftUI

struct MacDetailView: View {
    @EnvironmentObject var app: AppModel
    let meta: BookMeta
    let onClose: () -> Void
    let onRead: (String) -> Void

    @State private var info: BookMeta? = nil
    @State private var inShelf = false
    @State private var loadingToc = false
    @State private var errorMsg: String? = nil

    private var current: BookMeta { info ?? meta }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("书籍详情")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.text)
                Spacer()
                Button {
                    onClose()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        Text("关闭").font(.system(size: 13))
                    }
                    .foregroundColor(Palette.sub)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Color(hex: 0xF1F4F8), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().overlay(Palette.line)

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
                        VStack(alignment: .leading, spacing: 8) {
                            Text("简介")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Palette.text)
                            Text(current.intro)
                                .font(.system(size: 14))
                                .foregroundColor(Palette.text)
                                .lineSpacing(5)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
                        }
                    }
                    infoSection
                }
                .padding(20)
            }
        }
        .frame(width: 640, height: 600)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Palette.card))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        .shadow(color: Color.black.opacity(0.22), radius: 30, x: 0, y: 12)
        .onAppear {
            inShelf = app.book(id: meta.id) != nil
            refreshInfo()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            CoverView(url: current.cover, radius: 10)
                .frame(width: 104, height: 140)
            VStack(alignment: .leading, spacing: 7) {
                Text(current.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(Palette.text)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                Text(current.author.isEmpty ? "佚名" : current.author)
                    .font(.system(size: 13))
                    .foregroundColor(Palette.sub)
                kindChips
                HStack(spacing: 6) {
                    Image(systemName: "globe").font(.system(size: 11)).foregroundColor(Palette.faint)
                    Text(current.sourceName.isEmpty ? "未知来源" : current.sourceName)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.sub)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
    }

    private var kindChips: some View {
        let kinds = current.kind.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return HStack(spacing: 6) {
            ForEach(Array(kinds.prefix(4)), id: \.self) { k in
                TagChip(text: k)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button {
                addShelf()
            } label: {
                Label(inShelf ? "已在书架" : "加入书架", systemImage: inShelf ? "checkmark" : "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(inShelf ? Palette.sub : Palette.brand)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background((inShelf ? Palette.sub : Palette.brand).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(inShelf)

            Button {
                startReading()
            } label: {
                HStack(spacing: 6) {
                    if loadingToc {
                        ProgressView().tint(.white).scaleEffect(0.75)
                    } else {
                        Image(systemName: "book.fill")
                    }
                    Text(loadingToc ? "加载目录…" : "开始阅读")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .background(Palette.brand, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(Palette.faint)
                .frame(width: 60, alignment: .leading)
            Text(value)
                .font(.system(size: 13))
                .foregroundColor(Palette.text)
                .lineLimit(2)
            Spacer(minLength: 0)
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
            onRead(b.id)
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
                onRead(b.id)
            } catch {
                errorMsg = error.localizedDescription
            }
        }
    }
}
