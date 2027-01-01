import SwiftUI

private struct PageOffsetKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] { [:] }
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// 漫画阅读器（全屏覆盖层）：默认上下滚动（条漫），可切单页翻页（左→右 / 右→左，双页并排）
/// 顶栏（返回 / 保存 / 目录 / 切换方式 / 漫画设置）、信息条 HUD、自动阅读、章末过渡卡片、亮度与夜间滤镜
struct ReaderScreen: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var model: ReaderModel
    @State private var jumpText: String = ""
    @FocusState private var jumpFocused: Bool

    @MainActor init(target: ReaderTarget) {
        _model = StateObject(wrappedValue: ReaderModel(target: target))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                model.bgColor.ignoresSafeArea()
                stage(size: geo.size)
                Color.black.opacity(model.cfg.dimOpacity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                overlays(size: geo.size)
                if model.showJumpPrompt { jumpDialog }
            }
            .onAppear { model.setLandscape(geo.size.width > geo.size.height * 1.15) }
            .onChange(of: geo.size) { s in model.setLandscape(s.width > s.height * 1.15) }
            .onChange(of: model.showJumpPrompt) { v in
                if v {
                    jumpText = String(model.page + 1)
                    jumpFocused = true
                }
            }
        }
        .statusBarHidden(true)
        .task { await model.start() }
        .task(id: autoKey) { await autoLoop() }
        .onDisappear { model.close() }
    }

    // MARK: - 舞台

    @ViewBuilder private func stage(size: CGSize) -> some View {
        if model.loadingChapter || model.errorText != nil || model.pageCount == 0 {
            Color.clear
        } else if model.cfg.mode == "scroll" {
            webtoonView
        } else {
            pagedView(size: size)
        }
    }

    // MARK: 上下滚动（条漫）

    private var webtoonView: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        if model.chapterIdx > 0 {
                            Button {
                                model.goPrevChapter()
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                                    Text("上一章").font(.system(size: 13, weight: .semibold))
                                }
                                .foregroundColor(.white.opacity(0.85))
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(Color.white.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.vertical, 14)
                        }
                        ForEach(0..<model.pageCount, id: \.self) { i in
                            WebtoonPageRow(model: model, idx: i, width: geo.size.width)
                                .id(i)
                        }
                        endCard
                    }
                    .frame(maxWidth: .infinity)
                }
                .coordinateSpace(name: "webtoon")
                .onPreferenceChange(PageOffsetKey.self) { offsets in
                    model.updateVisiblePage(offsets: offsets, mid: geo.size.height * 0.42)
                }
                .simultaneousGesture(SpatialTapGesture().onEnded { v in
                    model.handleStageTap(x: v.location.x, width: geo.size.width)
                })
                .task(id: model.chapterUid + "#" + model.cfg.mode) {
                    let target = model.page
                    if target > 0 {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
                .onChange(of: model.scrollCommand) { cmd in
                    if let c = cmd {
                        DispatchQueue.main.async {
                            proxy.scrollTo(c.page, anchor: .top)
                        }
                    }
                }
            }
        }
    }

    private var endCard: some View {
        VStack(spacing: 12) {
            Text("— 本章完 · 共 \(model.pageCount) 页 —")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.6))
            if model.chapterIdx >= 0 && model.chapterIdx < model.toc.count - 1 {
                Button {
                    model.goNextChapter()
                } label: {
                    Text("下一章 · \(model.toc[model.chapterIdx + 1].title)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 22)
                        .frame(height: 42)
                        .background(Palette.brand, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Text("已是最后一章")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }

    // MARK: 单页翻页

    private func pagedView(size: CGSize) -> some View {
        let spread = model.spread(for: model.page)
        let pad = size.width * CGFloat(model.cfg.sidePad) / 100.0
        let imgW = max(10, size.width - pad * 2)
        return ZStack {
            if model.isDouble && spread.count > 1 {
                HStack(spacing: model.cfg.bool("comicSeamless") ? 0 : 8) {
                    pageImage(spread[0], width: imgW / 2, height: size.height, fit: model.cfg.fit)
                    pageImage(spread[1], width: imgW / 2, height: size.height, fit: model.cfg.fit)
                }
                .frame(width: imgW, height: size.height)
            } else if let p = spread.first {
                pageImage(p, width: imgW, height: size.height, fit: model.cfg.fit)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(ExclusiveGesture(
            SpatialTapGesture(count: 2).onEnded { _ in model.handleDoubleTap() },
            SpatialTapGesture(count: 1).onEnded { v in model.handleStageTap(x: v.location.x, width: size.width) }
        ))
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            model.handleSwipe(dx: v.translation.width, dy: v.translation.height)
        })
    }

    private func fittedSize(_ img: UIImage, width: CGFloat, height: CGFloat, fit: String) -> CGSize {
        let iw = max(1, img.size.width)
        let ih = max(1, img.size.height)
        var scale = min(width / iw, height / ih)
        if fit == "width" { scale = width / iw }
        else if fit == "height" { scale = height / ih }
        return CGSize(width: iw * scale, height: ih * scale)
    }

    @ViewBuilder private func pageImage(_ idx: Int, width: CGFloat, height: CGFloat, fit: String) -> some View {
        if idx >= 0 && idx < model.pages.count, let img = model.pages[idx] {
            let sz = fittedSize(img, width: width, height: height, fit: fit)
            Image(uiImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: sz.width, height: sz.height)
                .frame(width: width, height: height, alignment: fit == "width" ? .top : .center)
                .clipped()
        } else if model.pageFailed.contains(idx) {
            VStack(spacing: 10) {
                Text("第 \(idx + 1) 页加载失败")
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.85))
                Button {
                    model.retryPage(idx)
                } label: {
                    Text("重试")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 34)
                        .background(Palette.brand, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .frame(width: width, height: height)
        } else {
            ZStack {
                ProgressView().tint(.white.opacity(0.8))
            }
            .frame(width: width, height: height)
        }
    }

    // MARK: - 覆盖层

    @ViewBuilder private func overlays(size: CGSize) -> some View {
        ZStack {
            // 阅读信息条 HUD
            if model.cfg.bool("comicHud") && !model.hudParts().isEmpty {
                VStack {
                    if model.cfg.str("comicHudPos") != "bottom" { hudText.padding(.top, 4) }
                    Spacer()
                    if model.cfg.str("comicHudPos") == "bottom" { hudText.padding(.bottom, 6) }
                }
                .allowsHitTesting(false)
            }

            // 顶栏 + 底部指示器
            if model.barsVisible && model.errorText == nil && !model.loadingChapter && model.sheet == nil && model.transitionTitle == nil {
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    HStack {
                        Text(model.indicatorText)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(Color.black.opacity(0.5), in: Capsule())
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
            }

            // 自动阅读提示胶囊
            if model.cfg.bool("comicAutoRead") && model.sheet == nil && model.errorText == nil && !model.loadingChapter && model.transitionTitle == nil {
                VStack {
                    Button {
                        model.stopAutoRead()
                        model.showToast("已暂停自动阅读")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "pause.fill").font(.system(size: 10, weight: .bold))
                            Text("自动阅读中 · 点击暂停").font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Color.black.opacity(0.62), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.top, 96)
            }

            // 章末过渡卡片
            if let tt = model.transitionTitle {
                Button {
                    model.onTransitionTap()
                } label: {
                    VStack(spacing: 8) {
                        Text("下一话")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.brandBright)
                        Text(tt)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                        Text("点击任意处立即继续 · 1.5 秒后自动进入")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 26)
                    .frame(maxWidth: 300)
                    .background(Color.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            // 加载 / 错误状态
            if model.loadingChapter {
                statusCard(text: model.loadingText, retry: false)
            } else if let err = model.errorText {
                statusCard(text: err, retry: true)
            }

            // 轻提示
            if let t = model.toast {
                VStack {
                    Spacer()
                    Text(t)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.82), in: Capsule())
                        .padding(.horizontal, 24)
                        .padding(.bottom, 92)
                }
                .allowsHitTesting(false)
            }

            // 目录 / 漫画设置面板
            if let s = model.sheet {
                sheetOverlay(s, size: size)
            }
        }
    }

    private var hudText: some View {
        let parts = model.hudParts()
        return HStack(spacing: 6) {
            ForEach(Array(parts.indices), id: \.self) { idx in
                if idx > 0 { Text("·").foregroundColor(.white.opacity(0.4)) }
                Text(parts[idx]).foregroundColor(.white.opacity(0.78))
            }
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(Color.black.opacity(0.42), in: Capsule())
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button {
                model.close()
            } label: {
                barIcon("chevron.left")
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.bookTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if !subTitleText.isEmpty {
                    Text(subTitleText)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 2)
            Button { model.saveCurrentPage() } label: { barIcon("square.and.arrow.down") }.buttonStyle(.plain)
            Button { model.openSheet(.toc) } label: { barIcon("list.bullet") }.buttonStyle(.plain)
            Button { model.toggleQuick() } label: { barIcon("arrow.triangle.2.circlepath") }.buttonStyle(.plain)
            Button { model.openSheet(.settings) } label: { barIcon("gearshape") }.buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.72), Color.black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
        )
    }

    private var subTitleText: String {
        var parts: [String] = []
        if model.chapterIdx >= 0 && model.toc.count > 1 { parts.append("\(model.chapterIdx + 1)/\(model.toc.count)") }
        if !model.chapterTitle.isEmpty { parts.append(model.chapterTitle) }
        return parts.joined(separator: " · ")
    }

    private func barIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: 34, height: 34)
            .background(Color.black.opacity(0.36), in: Circle())
    }

    private func statusCard(text: String, retry: Bool) -> some View {
        VStack(spacing: 12) {
            if !retry { ProgressView().tint(.white) }
            Text(text)
                .font(.system(size: 14))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .padding(.horizontal, 6)
                .fixedSize(horizontal: false, vertical: true)
            if retry {
                HStack(spacing: 10) {
                    Button {
                        model.retry()
                    } label: {
                        Text("重试")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .frame(height: 38)
                            .background(Palette.brand, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        model.close()
                    } label: {
                        Text("返回书架")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 20)
                            .frame(height: 38)
                            .background(Color.white.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 20)
        .frame(maxWidth: 300)
        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder private func sheetOverlay(_ s: ReaderSheet, size: CGSize) -> some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture { model.sheet = nil }
            HStack(spacing: 0) {
                if s == .toc {
                    ReaderTOCPanel(model: model)
                        .frame(width: min(size.width * 0.84, 360))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Palette.card.ignoresSafeArea())
                        .transition(.move(edge: .leading))
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    ReaderSettingsPanel(model: model)
                        .frame(width: min(size.width - 20, 400))
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Palette.card.ignoresSafeArea())
                        .transition(.move(edge: .trailing))
                }
            }
        }
    }

    // MARK: - 跳转页码

    private var jumpDialog: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { model.showJumpPrompt = false }
            VStack(alignment: .leading, spacing: 12) {
                Text("跳转页码")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Palette.text)
                Text("输入 1 ~ \(model.pageCount) 的页码")
                    .font(.system(size: 13))
                    .foregroundColor(Palette.sub)
                TextField("页码", text: $jumpText)
                    .keyboardType(.numberPad)
                    .font(.system(size: 16))
                    .foregroundColor(Palette.text)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Palette.sunken, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .focused($jumpFocused)
                HStack(spacing: 10) {
                    Button {
                        model.showJumpPrompt = false
                    } label: {
                        Text("取消")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Palette.sub)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Palette.sunken, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button {
                        submitJump()
                    } label: {
                        Text("跳转")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Palette.brand, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: 300)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.white)
                    .shadow(color: Color.black.opacity(0.2), radius: 22, x: 0, y: 10)
            )
            .padding(.horizontal, 28)
        }
    }

    private func submitJump() {
        let n = Int(jumpText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
        if model.jump(to: n) {
            model.showJumpPrompt = false
        } else {
            model.showToast("请输入 1 ~ \(model.pageCount) 的页码")
        }
    }

    // MARK: - 自动阅读

    private var autoKey: String {
        "\(model.cfg.bool("comicAutoRead"))|\(model.cfg.autoReadSec)|\(model.chapterUid)|\(model.sheet == nil)|\(model.loadingChapter)|\(model.errorText == nil)"
    }

    private func autoLoop() async {
        guard model.cfg.bool("comicAutoRead"), model.sheet == nil, !model.loadingChapter, model.errorText == nil else { return }
        let sec = model.cfg.autoReadSec
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(sec) * 1_000_000_000)
            if Task.isCancelled { return }
            if !model.cfg.bool("comicAutoRead") { return }
            if model.sheet != nil || model.loadingChapter || model.errorText != nil || model.transitionTitle != nil { continue }
            if model.cfg.mode == "paged" {
                model.turn(1)
            } else {
                if model.page >= model.pageCount - 1 {
                    model.continueNext()
                } else {
                    model.scrollCommand = ScrollCommand(page: model.page + 1)
                }
            }
        }
    }
}

// MARK: - 条漫单页（懒加载 + 失败重试 + 位置跟踪）

private struct WebtoonPageRow: View {
    @ObservedObject var model: ReaderModel
    let idx: Int
    let width: CGFloat

    private var image: UIImage? {
        if idx >= 0 && idx < model.pages.count { return model.pages[idx] }
        return nil
    }

    var body: some View {
        Group {
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(img.size.width / max(1, img.size.height), contentMode: .fit)
                    .frame(width: width)
            } else if model.pageFailed.contains(idx) {
                VStack(spacing: 10) {
                    Text("第 \(idx + 1) 页加载失败")
                        .font(.system(size: 13))
                        .foregroundColor(.white.opacity(0.85))
                    Button {
                        model.retryPage(idx)
                    } label: {
                        Text("重试")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 18)
                            .frame(height: 34)
                            .background(Palette.brand, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: width, height: 280)
                .background(Color.white.opacity(0.06))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                    ProgressView().tint(.white.opacity(0.7))
                }
                .frame(width: max(10, width - 24), height: max(220, width * 1.3))
            }
        }
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { g in
                Color.clear.preference(key: PageOffsetKey.self, value: [idx: g.frame(in: .named("webtoon")).minY])
            }
        )
        .task {
            if image == nil && !model.pageFailed.contains(idx) {
                await model.loadPage(idx)
            }
        }
    }
}
