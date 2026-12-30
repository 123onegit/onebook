import SwiftUI

struct ShelfView: View {
    @EnvironmentObject var app: AppModel
    @State private var reading: Book?
    @State private var showSources = false
    @State private var openingId: String?

    private var sortedBooks: [Book] {
        app.books.sorted(by: { $0.updatedAt > $1.updatedAt })
    }

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ZStack {
                Palette.bg.ignoresSafeArea()
                if app.books.isEmpty {
                    EmptyStateView(icon: "books.vertical",
                                   title: "书架还是空的",
                                   message: "去书城逛逛，或者在「我的 → 书源管理」里添加书源（支持 Legado 书源地址或 JSON）。",
                                   actionTitle: "去添加书源") { showSources = true }
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            if let cont = sortedBooks.first {
                                continueCard(cont)
                            }
                            HStack {
                                Text("我的书架").font(.system(size: 15, weight: .semibold)).foregroundColor(Palette.text)
                                Text("\(app.books.count) 本").font(.system(size: 12)).foregroundColor(Palette.faint)
                                Spacer()
                            }
                            .padding(.top, 4)
                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(sortedBooks) { b in
                                    Button {
                                        open(b)
                                    } label: {
                                        bookCell(b)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button {
                                            open(b)
                                        } label: {
                                            Label("继续阅读", systemImage: "book")
                                        }
                                        Button(role: .destructive) {
                                            app.removeBook(id: b.id)
                                        } label: {
                                            Label("移出书架", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("书架")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("书源管理")
                }
            }
            .navigationDestination(isPresented: $showSources) {
                SourcesView()
            }
            .fullScreenCover(item: $reading) { b in
                ReaderView(bookId: b.id)
            }
        }
    }

    // MARK: - 子视图

    private func continueCard(_ b: Book) -> some View {
        Button {
            open(b)
        } label: {
            HStack(spacing: 14) {
                CoverView(url: b.cover, radius: 8)
                    .frame(width: 54, height: 74)
                VStack(alignment: .leading, spacing: 5) {
                    Text("继续阅读").font(.system(size: 11, weight: .semibold)).foregroundColor(Palette.brand)
                    Text(b.title).font(.system(size: 16, weight: .semibold)).foregroundColor(Palette.text).lineLimit(1)
                    Text(b.currentChapterTitle.isEmpty ? "尚未开始阅读" : b.currentChapterTitle)
                        .font(.system(size: 12))
                        .foregroundColor(Palette.sub)
                        .lineLimit(1)
                    if !b.chapters.isEmpty {
                        ProgressView(value: progressValue(b))
                            .tint(Palette.brand)
                            .scaleEffect(x: 1, y: 0.7, anchor: .center)
                        Text("第 \(b.chapterIndex + 1)/\(b.chapters.count) 章 · \(Int(progressValue(b) * 100))%")
                            .font(.system(size: 11))
                            .foregroundColor(Palette.faint)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(Palette.faint)
            }
            .padding(12)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Palette.line, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
    }

    private func bookCell(_ b: Book) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                CoverView(url: b.cover, radius: 8)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                if openingId == b.id {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.35))
                    ProgressView().tint(.white)
                }
            }
            Text(b.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(b.author.isEmpty ? (b.chapters.isEmpty ? "未加载目录" : "已读 \(Int(progressValue(b) * 100))%") : b.author)
                .font(.system(size: 11))
                .foregroundColor(Palette.faint)
                .lineLimit(1)
        }
    }

    // MARK: - 逻辑

    private func progressValue(_ b: Book) -> Double {
        guard !b.chapters.isEmpty else { return 0 }
        let idx = min(max(0, b.chapterIndex), b.chapters.count - 1)
        let within = b.chapters[idx].url.isEmpty ? 0 : 0.02
        return min(1, (Double(idx) + within) / Double(b.chapters.count))
    }

    private func open(_ b: Book) {
        if !b.chapters.isEmpty {
            reading = b
            return
        }
        guard openingId == nil else { return }
        openingId = b.id
        Task {
            defer { openingId = nil }
            guard let src = app.sources.first(where: { $0.url == b.sourceUrl }) else {
                app.showToast("找不到这本书对应的书源，请重新搜索添加")
                return
            }
            do {
                let res = try await SourceEngine.toc(source: src, bookUrl: b.bookUrl)
                app.updateChapters(bookId: b.id, chapters: res.chapters, tocUrl: res.tocUrl)
                if let nb = app.book(id: b.id) {
                    reading = nb
                }
            } catch {
                app.showToast(error.localizedDescription)
            }
        }
    }
}
