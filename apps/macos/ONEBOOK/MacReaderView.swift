import SwiftUI

// MARK: - 阅读主题（macOS 版；与 iOS 阅读主题一致）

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

struct MacReaderView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var tts = TTSPlayer.shared
    let bookId: String
    let onClose: () -> Void

    @State private var chapterIndex: Int = 0
    @State private var chapterTitle: String = ""
    @State private var text: String = ""
    @State private var loading = true
    @State private var errorMsg: String? = nil
    @State private var showSettings = false
    @State private var showCatalog = false
    @State private var offset: CGFloat = 0
    @State private var contentHeight: CGFloat = 1
    @State private var viewportHeight: CGFloat = 760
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
        GeometryReader { geo in
            ZStack(alignment: .trailing) {
                theme.bg.ignoresSafeArea()
                contentArea
                VStack(spacing: 0) {
                    topBar
                    Spacer(minLength: 0)
                    bottomArea
                }
                if showCatalog || showSettings {
                    Color.black.opacity(0.16)
                        .ignoresSafeArea()
                        .onTapGesture {
                            showCatalog = false
                            showSettings = false
                        }
                }
                if showCatalog { catalogPanel }
                if showSettings { settingsPanel }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear {
                viewportHeight = geo.size.height
                onAppearOnce()
            }
            .onChange(of: geo.size.height) { v in
                viewportHeight = max(200, v)
            }
        }
        .onDisappear {
            saveProgress()
            tts.onNeedNextChapter = nil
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
                    Button("返回") { onClose() }
                        .buttonStyle(.plain)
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
                    .buttonStyle(.plain)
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
                Button("返回") { onClose() }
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
                        .padding(.top, 72)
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
                .padding(.horizontal, 36)
                .padding(.bottom, 120)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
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

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                saveProgress()
                onClose()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.text)
                    .frame(width: 34, height: 34)
                    .background(Palette.card.opacity(0.9), in: Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help("退出阅读（Esc）")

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
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
    }

    private var bottomArea: some View {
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
                    .buttonStyle(.plain)
                    Button {
                        tts.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.sub)
                            .frame(width: 30, height: 30)
                            .background(Color(hex: 0xEEF0F3), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
            }
            bottomBar
        }
        .background(.ultraThinMaterial)
    }

    private var bottomBar: some View {
        HStack(spacing: 6) {
            barButton(icon: "backward.end.fill", label: "上一章", disabled: chapterIndex <= 0) {
                jumpTo(chapterIndex - 1)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            barButton(icon: "list.bullet", label: "目录", disabled: false) {
                showSettings = false
                showCatalog.toggle()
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
            .keyboardShortcut(.rightArrow, modifiers: [])
            barButton(icon: "textformat.size", label: "设置", disabled: false) {
                showCatalog = false
                showSettings.toggle()
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: 720)
    }

    private func barButton(icon: String, label: String, disabled: Bool, highlight: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium))
                Text(label).font(.system(size: 11, weight: .medium))
            }
            .foregroundColor(highlight ? Palette.brand : Palette.text.opacity(0.82))
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .opacity(disabled ? 0.35 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    // MARK: - 目录面板

    private var catalogPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("目录（\(book?.chapters.count ?? 0) 章）")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Palette.text)
                Spacer()
                Button {
                    showCatalog = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.sub)
                        .frame(width: 28, height: 28)
                        .background(Color(hex: 0xF1F4F8), in: Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Divider().overlay(Palette.line)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(book?.chapters ?? []) { ch in
                            Button {
                                jumpTo(ch.index)
                                showCatalog = false
                            } label: {
                                HStack(spacing: 8) {
                                    Text(ch.title)
                                        .font(.system(size: 13, weight: ch.index == chapterIndex ? .semibold : .regular))
                                        .foregroundColor(ch.index == chapterIndex ? Palette.brand : Palette.text)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if ch.index == chapterIndex {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(Palette.brand)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(ch.index == chapterIndex ? Palette.brandSoft : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(ch.index)
                        }
                    }
                    .padding(10)
                }
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        proxy.scrollTo(chapterIndex, anchor: .center)
                    }
                }
            }
        }
        .frame(width: 320)
        .frame(maxHeight: .infinity)
        .background(Palette.card)
        .shadow(color: Color.black.opacity(0.12), radius: 18, x: -4, y: 0)
    }

    // MARK: - 设置面板

    private var settingsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("阅读设置")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.text)
                    Spacer()
                    Button {
                        showSettings = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.sub)
                            .frame(width: 28, height: 28)
                            .background(Color(hex: 0xF1F4F8), in: Circle())
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("主题").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.faint)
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
                                            .frame(width: 44, height: 44)
                                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(app.settings.themeIndex == t.id ? Palette.brand : Palette.line,
                                                        lineWidth: app.settings.themeIndex == t.id ? 2 : 1))
                                        Text("文").font(.system(size: 16, weight: .semibold)).foregroundColor(t.fg)
                                    }
                                    Text(t.name)
                                        .font(.system(size: 11))
                                        .foregroundColor(app.settings.themeIndex == t.id ? Palette.brand : Palette.sub)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("字号与行距").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.faint)
                    HStack {
                        Text("字号").font(.system(size: 13)).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(get: { app.settings.fontSize }, set: { app.settings.fontSize = ($0).rounded(); app.saveSettings() }), in: 13...30, step: 1)
                        Text("\(Int(app.settings.fontSize))").font(.system(size: 13)).foregroundColor(Palette.sub).frame(width: 28, alignment: .trailing)
                    }
                    HStack {
                        Text("行距").font(.system(size: 13)).frame(width: 44, alignment: .leading)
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

                VStack(alignment: .leading, spacing: 10) {
                    Text("朗读").font(.system(size: 12, weight: .semibold)).foregroundColor(Palette.faint)
                    Picker("引擎", selection: Binding(get: { app.settings.ttsEngine }, set: { setEngine($0) })) {
                        Text("mili 离线朗读（内置·离线）").tag("mili")
                        Text("微软 Edge 朗读（在线）").tag("edge")
                        Text("思必驰 AI 朗读（在线）").tag("sibichi")
                        Text("系统离线朗读").tag("system")
                    }
                    if app.settings.ttsEngine != "system" {
                        Picker("音色", selection: Binding(get: { app.settings.ttsVoice }, set: { app.settings.ttsVoice = $0; app.saveSettings() })) {
                            ForEach(TTSVoices.voices(engine: app.settings.ttsEngine)) { v in
                                Text("\(v.name) · \(v.group)").tag(v.name)
                            }
                        }
                    }
                    HStack {
                        Text("语速").font(.system(size: 13)).frame(width: 44, alignment: .leading)
                        Slider(value: Binding(get: { app.settings.ttsRate }, set: { app.settings.ttsRate = ($0 * 10).rounded() / 10; app.saveSettings() }), in: 0.6...1.6, step: 0.1)
                        Text(String(format: "%.1fx", app.settings.ttsRate)).font(.system(size: 13)).foregroundColor(Palette.sub).frame(width: 40, alignment: .trailing)
                    }
                    Toggle("读完本章自动续读下一章", isOn: Binding(get: { app.settings.ttsAutoNext }, set: { app.settings.ttsAutoNext = $0; app.saveSettings() }))
                        .font(.system(size: 13))
                }
            }
            .padding(18)
        }
        .frame(width: 360)
        .frame(maxHeight: .infinity)
        .background(Palette.card)
        .shadow(color: Color.black.opacity(0.12), radius: 18, x: -4, y: 0)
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
        let viewport = max(200, viewportHeight - 220)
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
