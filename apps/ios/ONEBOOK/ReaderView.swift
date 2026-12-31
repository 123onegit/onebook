import SwiftUI

struct ReadingTheme: Identifiable {
    let id: Int
    let name: String
    let bg: Color
    let fg: Color
}

extension ReadingTheme {
    static let all: [ReadingTheme] = [
        ReadingTheme(id: 0, name: "纸白", bg: Color(hex: 0xFAFAF8), fg: Color(hex: 0x1F2328)),
        ReadingTheme(id: 1, name: "护眼", bg: Color(hex: 0xC9E6CD), fg: Color(hex: 0x22301F)),
        ReadingTheme(id: 2, name: "米黄", bg: Color(hex: 0xF4E9D3), fg: Color(hex: 0x453A2A)),
        ReadingTheme(id: 3, name: "夜间", bg: Color(hex: 0x1B1E23), fg: Color(hex: 0xB9C0CB)),
        ReadingTheme(id: 4, name: "纯黑", bg: Color(hex: 0x000000), fg: Color(hex: 0x9AA0A6)),
    ]

    static func theme(_ idx: Int) -> ReadingTheme {
        all[clampValue(idx, 0, all.count - 1)]
    }
}

struct ScrollMetricsKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let v = nextValue()
        if v.height > 0 { value = v }
    }
}

struct ReaderView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var tts = TTSPlayer.shared
    let bookId: String

    @State private var chapterIndex: Int = 0
    @State private var chapterTitle: String = ""
    @State private var text: String = ""
    @State private var loading = true
    @State private var errorMsg: String? = nil
    @State private var showBars = true
    @State private var showSettings = false
    @State private var showCatalog = false
    @State private var offset: CGFloat = 0
    @State private var contentHeight: CGFloat = 1
    @State private var didAppear = false
    @State private var reloadToken = 0

    private var book: Book? { app.book(id: bookId) }
    private var theme: ReadingTheme { ReadingTheme.theme(app.settings.themeIndex) }

    private var contentFont: Font {
        let size = CGFloat(app.settings.fontSize)
        switch app.settings.fontFamily {
        case 1: return .custom("Songti SC", size: size)
        case 2: return .custom("Kaiti SC", size: size)
        default: return .system(size: size)
        }
    }

    var body: some View {
        ZStack {
            theme.bg.ignoresSafeArea()
            contentArea
            if showBars { barsOverlay }
        }
        .statusBarHidden(!showBars)
        .onAppear { onAppearOnce() }
        .onDisappear {
            saveProgress()
            tts.onNeedNextChapter = nil
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet()
        }
        .sheet(isPresented: $showCatalog) {
            ChapterListView(bookId: bookId, current: chapterIndex) { idx in
                jumpTo(idx)
            }
        }
    }

    // MARK: - 内容区

    @ViewBuilder
    private var contentArea: some View {
        if let b = book {
            if b.chapters.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "book").font(.system(size: 34)).foregroundColor(theme.fg.opacity(0.5))
                    Text("这本书还没有加载到目录").font(.system(size: 15)).foregroundColor(theme.fg.opacity(0.8))
                    Button("返回") { dismiss() }
                        .padding(.horizontal, 22).padding(.vertical, 9)
                        .background(theme.fg.opacity(0.12), in: Capsule())
                        .foregroundColor(theme.fg)
                }
            } else if loading && text.isEmpty {
                VStack(spacing: 12) {
                    ProgressView().tint(theme.fg)
                    Text("正在加载章节…").font(.system(size: 13)).foregroundColor(theme.fg.opacity(0.6))
                }
            } else if let e = errorMsg, text.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 32)).foregroundColor(theme.fg.opacity(0.55))
                    Text(e)
                        .font(.system(size: 14))
                        .foregroundColor(theme.fg.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 34)
                        .lineSpacing(3)
                    HStack(spacing: 10) {
                        Button("重试") { reload() }
                        Button("上一章") { jumpTo(chapterIndex - 1) }
                        Button("下一章") { jumpTo(chapterIndex + 1) }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(theme.fg)
                    .padding(.horizontal, 18).padding(.vertical, 9)
                    .background(theme.fg.opacity(0.1), in: Capsule())
                }
            } else {
                readerScroll(b)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "book.closed").font(.system(size: 34)).foregroundColor(Palette.faint)
                Text("书籍不存在或已被移出书架").font(.system(size: 15)).foregroundColor(Palette.sub)
                Button("返回") { dismiss() }
            }
        }
    }

    private func readerScroll(_ b: Book) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Color.clear.frame(height: 0).id("top")
                    Text(chapterTitle.isEmpty ? b.currentChapterTitle : chapterTitle)
                        .font(.system(size: CGFloat(app.settings.fontSize) + 5, weight: .bold))
                        .foregroundColor(theme.fg)
                        .padding(.top, 58)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(text)
                        .font(contentFont)
                        .lineSpacing(CGFloat(app.settings.lineSpacing))
                        .foregroundColor(theme.fg)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    chapterFooter(b)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 130)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    GeometryReader { g in
                        Color.clear
                            .preference(key: ScrollMetricsKey.self, value: g.frame(in: .named("reader")))
                    }
                )
            }
            .coordinateSpace(name: "reader")
            .onPreferenceChange(ScrollMetricsKey.self) { rect in
                offset = max(0, -rect.minY)
                contentHeight = max(1, rect.height)
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { value in
                let w = UIScreen.main.bounds.width
                let h = UIScreen.main.bounds.height
                let cx = value.location.x > w * 0.25 && value.location.x < w * 0.75
                let cy = value.location.y > h * 0.25 && value.location.y < h * 0.75
                if cx && cy {
                    withAnimation(.easeInOut(duration: 0.18)) { showBars.toggle() }
                }
            })
            .onChange(of: reloadToken) { _ in
                proxy.scrollTo("top", anchor: .top)
            }
        }
    }

    private func chapterFooter(_ b: Book) -> some View {
        VStack(spacing: 12) {
            Rectangle().fill(theme.fg.opacity(0.12)).frame(height: 1).padding(.vertical, 6)
            if chapterIndex + 1 < b.chapters.count {
                Button {
                    jumpTo(chapterIndex + 1)
                } label: {
                    Text("下一章 · \(b.chapters[chapterIndex + 1].title)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(theme.bg)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .padding(.horizontal, 12)
                        .background(theme.fg.opacity(0.86), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Text("已是最后一章").font(.system(size: 13)).foregroundColor(theme.fg.opacity(0.5)).padding(.vertical, 8)
            }
            if chapterIndex > 0 {
                Button {
                    jumpTo(chapterIndex - 1)
                } label: {
                    Text("上一章")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(theme.fg.opacity(0.75))
                        .padding(.vertical, 8)
                        .padding(.horizontal, 20)
                }
                .buttonStyle(.plain)
            }
            Text("第 \(chapterIndex + 1) / \(b.chapters.count) 章 · 全书 \(Int(progressValue() * 100))%")
                .font(.system(size: 12))
                .foregroundColor(theme.fg.opacity(0.5))
                .padding(.top, 4)
        }
    }

    // MARK: - 顶栏 / 底栏

    private var barsOverlay: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button {
                    saveProgress()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Palette.text)
                        .frame(width: 36, height: 36)
                        .background(Palette.card.opacity(0.9), in: Circle())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(book?.title ?? "")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.text)
                        .lineLimit(1)
                    Text("第 \(chapterIndex + 1)/\(max(1, book?.chapters.count ?? 1)) 章 · \(Int(progressValue() * 100))%")
                        .font(.system(size: 11))
                        .foregroundColor(Palette.sub)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .background(.ultraThinMaterial)

            Spacer()

            VStack(spacing: 0) {
                if tts.isActive {
                    HStack(spacing: 10) {
                        Image(systemName: "waveform").font(.system(size: 14, weight: .semibold)).foregroundColor(Palette.brand)
                        Text(tts.loading ? "合成中…" : tts.sentence)
                            .font(.system(size: 12))
                            .foregroundColor(Palette.sub)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button {
                            tts.toggle()
                        } label: {
                            Image(systemName: tts.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Palette.brand)
                                .frame(width: 30, height: 30)
                                .background(Palette.brandSoft, in: Circle())
                        }
                        Button {
                            tts.stop()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Palette.sub)
                                .frame(width: 30, height: 30)
                                .background(Color(hex: 0xEEF0F3), in: Circle())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                }
                bottomBar
            }
            .background(.ultraThinMaterial)
        }
        .transition(.opacity)
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            barButton(icon: "backward.end.fill", label: "上一章", disabled: chapterIndex <= 0) {
                jumpTo(chapterIndex - 1)
            }
            barButton(icon: "list.bullet", label: "目录", disabled: false) {
                showCatalog = true
            }
            barButton(icon: tts.isPlaying ? "pause.circle.fill" : "play.circle.fill",
                      label: tts.isPlaying ? "暂停" : "朗读",
                      disabled: text.isEmpty,
                      highlight: tts.isPlaying) {
                toggleTTS()
            }
            barButton(icon: "forward.end.fill", label: "下一章", disabled: chapterIndex + 1 >= (book?.chapters.count ?? 0)) {
                jumpTo(chapterIndex + 1)
            }
            barButton(icon: "textformat.size", label: "设置", disabled: false) {
                showSettings = true
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func barButton(icon: String, label: String, disabled: Bool, highlight: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium))
                Text(label).font(.system(size: 11, weight: .medium))
            }
            .foregroundColor(highlight ? Palette.brand : Palette.text.opacity(0.82))
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .opacity(disabled ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - 逻辑

    private func onAppearOnce() {
        guard !didAppear else { return }
        didAppear = true
        guard let b = book else { return }
        chapterIndex = clampIndex(b.chapterIndex, b)
        loadChapter(chapterIndex)
    }

    private func clampIndex(_ i: Int, _ b: Book) -> Int {
        min(max(i, 0), max(0, b.chapters.count - 1))
    }

    private func loadChapter(_ idx: Int, fromTTS: Bool = false) {
        guard let b = book, !b.chapters.isEmpty else { return }
        let i = clampIndex(idx, b)
        chapterIndex = i
        let ch = b.chapters[i]
        chapterTitle = ch.title
        loading = true
        errorMsg = nil
        guard let src = app.sources.first(where: { $0.url == b.sourceUrl }) else {
            loading = false
            errorMsg = "找不到这本书对应的书源，请回到书架重新添加"
            return
        }
        Task {
            do {
                let t = try await SourceEngine.content(source: src, chapter: ch, bookUrl: b.bookUrl)
                if chapterIndex != i { return }
                text = t
                loading = false
                errorMsg = nil
                reloadToken += 1
                app.updateProgress(bookId: bookId, chapterIndex: i, charOffset: 0)
                if fromTTS { startTTS() }
            } catch {
                if chapterIndex != i { return }
                loading = false
                text = ""
                errorMsg = error.localizedDescription
            }
        }
    }

    private func jumpTo(_ idx: Int) {
        guard let b = book, idx >= 0, idx < b.chapters.count else { return }
        if tts.isActive { tts.stop() }
        loadChapter(idx)
    }

    private func reload() {
        loadChapter(chapterIndex)
    }

    private func toggleTTS() {
        if tts.isActive {
            tts.stop()
        } else {
            startTTS()
        }
    }

    private func startTTS() {
        guard !text.isEmpty else { return }
        tts.onNeedNextChapter = {
            guard let b = app.book(id: bookId) else { return }
            let next = chapterIndex + 1
            guard next < b.chapters.count else { return }
            loadChapter(next, fromTTS: true)
        }
        tts.start(text: text, chapterTitle: chapterTitle)
    }

    private func scrollFraction() -> Double {
        let viewport = max(200, UIScreen.main.bounds.height - 220)
        let scrollable = max(1, contentHeight - viewport)
        return Double(clampValue(offset / scrollable, 0, 0.98))
    }

    private func progressValue() -> Double {
        guard let b = book, !b.chapters.isEmpty else { return 0 }
        let total = Double(b.chapters.count)
        return min(1, (Double(chapterIndex) + scrollFraction()) / total)
    }

    private func saveProgress() {
        guard !text.isEmpty else { return }
        let frac = scrollFraction()
        app.updateProgress(bookId: bookId, chapterIndex: chapterIndex, charOffset: Int(Double(text.count) * frac))
    }
}

// MARK: - 目录

struct ChapterListView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    let bookId: String
    let current: Int
    let onPick: (Int) -> Void

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if let b = app.book(id: bookId) {
                        ForEach(b.chapters) { ch in
                            Button {
                                onPick(ch.index)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(ch.title)
                                        .font(.system(size: 14, weight: ch.index == current ? .semibold : .regular))
                                        .foregroundColor(ch.index == current ? Palette.brand : Palette.text)
                                        .lineLimit(1)
                                    Spacer()
                                    if ch.index == current {
                                        Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.brand)
                                    }
                                }
                            }
                            .id(ch.index)
                            .listRowBackground(ch.index == current ? Palette.brandSoft : Color.clear)
                        }
                    }
                }
                .listStyle(.plain)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        proxy.scrollTo(current, anchor: .center)
                    }
                }
            }
            .navigationTitle("目录（\(app.book(id: bookId)?.chapters.count ?? 0) 章）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 阅读设置

struct ReaderSettingsSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    private var voices: [TTSVoice] { TTSVoices.voices(engine: app.settings.ttsEngine) }

    var body: some View {
        NavigationStack {
            Form {
                Section("主题") {
                    HStack(spacing: 10) {
                        ForEach(ReadingTheme.all) { t in
                            Button {
                                app.settings.themeIndex = t.id
                                app.saveSettings()
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(t.bg)
                                            .frame(width: 48, height: 48)
                                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(app.settings.themeIndex == t.id ? Palette.brand : Palette.line,
                                                        lineWidth: app.settings.themeIndex == t.id ? 2 : 1))
                                        Text("文").font(.system(size: 17, weight: .semibold)).foregroundColor(t.fg)
                                    }
                                    Text(t.name)
                                        .font(.system(size: 11))
                                        .foregroundColor(app.settings.themeIndex == t.id ? Palette.brand : Palette.sub)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }

                Section("字号与行距") {
                    HStack {
                        Text("字号").font(.system(size: 14)).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(get: { app.settings.fontSize }, set: { app.settings.fontSize = ($0).rounded(); app.saveSettings() }), in: 13...30, step: 1)
                        Text("\(Int(app.settings.fontSize))").font(.system(size: 13)).foregroundColor(Palette.sub).frame(width: 28, alignment: .trailing)
                    }
                    HStack {
                        Text("行距").font(.system(size: 14)).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(get: { app.settings.lineSpacing }, set: { app.settings.lineSpacing = ($0).rounded(); app.saveSettings() }), in: 2...20, step: 1)
                        Text("\(Int(app.settings.lineSpacing))").font(.system(size: 13)).foregroundColor(Palette.sub).frame(width: 28, alignment: .trailing)
                    }
                    Picker("字体", selection: Binding(get: { app.settings.fontFamily }, set: { app.settings.fontFamily = $0; app.saveSettings() })) {
                        Text("系统").tag(0)
                        Text("宋体").tag(1)
                        Text("楷体").tag(2)
                    }
                    .pickerStyle(.segmented)
                }

                Section("朗读") {
                    Picker("引擎", selection: Binding(get: { app.settings.ttsEngine }, set: { setEngine($0) })) {
                        Text("mili 离线朗读（内置·离线）").tag("mili")
                        Text("微软 Edge 朗读（在线）").tag("edge")
                        Text("思必驰 AI 朗读（在线）").tag("sibichi")
                        Text("系统离线朗读").tag("system")
                    }
                    if app.settings.ttsEngine != "system" {
                        Picker("音色", selection: Binding(get: { app.settings.ttsVoice }, set: { app.settings.ttsVoice = $0; app.saveSettings() })) {
                            ForEach(voices) { v in
                                Text("\(v.name) · \(v.group)").tag(v.name)
                            }
                        }
                    }
                    HStack {
                        Text("语速").font(.system(size: 14)).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(get: { app.settings.ttsRate }, set: { app.settings.ttsRate = ($0 * 10).rounded() / 10; app.saveSettings() }), in: 0.6...1.6, step: 0.1)
                        Text(String(format: "%.1fx", app.settings.ttsRate)).font(.system(size: 13)).foregroundColor(Palette.sub).frame(width: 40, alignment: .trailing)
                    }
                    Toggle("读完本章自动续读下一章", isOn: Binding(get: { app.settings.ttsAutoNext }, set: { app.settings.ttsAutoNext = $0; app.saveSettings() }))
                }
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func setEngine(_ e: String) {
        app.settings.ttsEngine = e
        if e != "system" {
            let list = TTSVoices.voices(engine: e)
            if !list.contains(where: { $0.name == app.settings.ttsVoice }) {
                app.settings.ttsVoice = TTSVoices.defaultVoiceName(e)
            }
        }
        app.saveSettings()
    }
}
