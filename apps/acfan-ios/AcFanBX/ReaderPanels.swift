import SwiftUI

func readerPanelIcon(_ name: String) -> some View {
    Image(systemName: name)
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(Palette.sub)
        .frame(width: 34, height: 34)
        .background(Palette.sunken, in: Circle())
}

// MARK: - 目录面板（左侧滑出）

struct ReaderTOCPanel: View {
    @ObservedObject var model: ReaderModel
    @State private var didScroll = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    model.sheet = nil
                } label: {
                    readerPanelIcon("chevron.left")
                }
                .buttonStyle(.plain)
                Text("目录 · \(model.toc.count) 章")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Palette.text)
                Spacer(minLength: 0)
                Button {
                    model.setCfg("comicChaptersDesc", .bool(!model.cfg.bool("comicChaptersDesc")))
                } label: {
                    Text(model.cfg.bool("comicChaptersDesc") ? "倒序" : "正序")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Palette.brandInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Palette.brandTint, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(tocOrder(), id: \.self) { i in
                            tocRow(i)
                                .id(i)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onAppear {
                    guard !didScroll, model.chapterIdx >= 0 else { return }
                    didScroll = true
                    let cur = model.chapterIdx
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        proxy.scrollTo(cur, anchor: .center)
                    }
                }
            }
        }
    }

    private func tocOrder() -> [Int] {
        let all = Array(model.toc.indices)
        return model.cfg.bool("comicChaptersDesc") ? Array(all.reversed()) : all
    }

    private func tocRow(_ i: Int) -> some View {
        let on = i == model.chapterIdx
        let title = model.toc[i].title.isEmpty ? "第 \(i + 1) 章" : model.toc[i].title
        return Button {
            model.sheet = nil
            if i != model.chapterIdx || model.pageCount == 0 {
                Task { await model.loadChapter(i, startPage: 0) }
            } else if model.cfg.mode == "scroll" {
                model.scrollCommand = ScrollCommand(page: 0)
            }
        } label: {
            HStack(spacing: 10) {
                Text("\(i + 1)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(on ? Palette.brand : Palette.muted)
                    .frame(width: 36, alignment: .trailing)
                Text(title)
                    .font(.system(size: 14, weight: on ? .semibold : .regular))
                    .foregroundColor(on ? Palette.brandInk : Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 42)
            .background(on ? Palette.brandTint : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 8)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 漫画设置面板（右侧滑出；全局默认 / 仅当前漫画）

struct ReaderSettingsPanel: View {
    @ObservedObject var model: ReaderModel

    private let tabs: [GoojCategory] = [GoojCategory(key: "page", title: "翻页"), GoojCategory(key: "display", title: "显示"), GoojCategory(key: "gesture", title: "手势"), GoojCategory(key: "advanced", title: "高级")]
    private let hudOptions: [GoojCategory] = [GoojCategory(key: "page", title: "页码"), GoojCategory(key: "chapter", title: "章节名"), GoojCategory(key: "time", title: "时间"), GoojCategory(key: "progress", title: "全书进度"), GoojCategory(key: "battery", title: "电量"), GoojCategory(key: "network", title: "网络")]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    model.sheet = nil
                } label: {
                    readerPanelIcon("xmark")
                }
                .buttonStyle(.plain)
                Spacer()
                Text("漫画设置")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(Palette.text)
                Spacer()
                Color.clear.frame(width: 34, height: 34)
            }
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 8)

            HStack(spacing: 8) {
                Text("应用范围").font(.system(size: 12)).foregroundColor(Palette.text3)
                scopeBtn("全局默认", "global")
                scopeBtn("仅当前漫画", "book")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            HStack(spacing: 4) {
                ForEach(tabs) { t in
                    Button {
                        model.sheetTab = t.key
                        if t.key == "advanced" { model.loadCacheInfo() }
                    } label: {
                        Text(t.title)
                            .font(.system(size: 13, weight: model.sheetTab == t.key ? .semibold : .regular))
                            .foregroundColor(model.sheetTab == t.key ? .white : Palette.sub)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(model.sheetTab == t.key ? Palette.brand : Color.clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Palette.sunken, in: Capsule())
            .padding(.horizontal, 14)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    bodyForTab()
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
        }
        .task(id: model.sheetTab) {
            if model.sheetTab == "advanced" { model.loadCacheInfo() }
        }
    }

    private func scopeBtn(_ label: String, _ val: String) -> some View {
        Button {
            model.scope = val
            if model.sheetTab == "advanced" { model.loadCacheInfo() }
        } label: {
            Text(label)
                .font(.system(size: 12, weight: model.scope == val ? .semibold : .regular))
                .foregroundColor(model.scope == val ? Palette.brandInk : Palette.text3)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(model.scope == val ? Palette.brandTint : Palette.sunken, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func bodyForTab() -> some View {
        switch model.sheetTab {
        case "display": displayTab
        case "gesture": gestureTab
        case "advanced": advancedTab
        default: pageTab
        }
    }

    // MARK: 通用

    private func section<Content: View>(_ label: String, hint: String = "", @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundColor(Palette.text)
            content()
            if !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundColor(Palette.text3)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func subLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundColor(Palette.muted).padding(.top, 2)
    }

    private func chip(_ raw: String, _ label: String, _ on: Bool) -> some View {
        Chip(text: label, on: on) { model.setChip(raw) }
    }

    private func sliderRow(_ label: String, key: String, range: ClosedRange<Double>, step: Double, suffix: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.system(size: 12)).foregroundColor(Palette.text3)
                Spacer(minLength: 4)
                Text("\(model.cfg.int(key))\(suffix)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Palette.brandInk)
            }
            Slider(value: Binding(get: { Double(model.cfg.int(key)) }, set: { v in model.setCfg(key, .int(Int(v))) }), in: range, step: step)
                .tint(Palette.brand)
        }
    }

    // MARK: 翻页

    private var pageTab: some View {
        let c = model.cfg
        return VStack(alignment: .leading, spacing: 18) {
            section("阅读模式", hint: "单页翻页：一屏一页，点击左右区域翻页；上下滚动：整章连续竖排，适合条漫与长图。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("mode:paged", "单页翻页", model.mode == "paged")
                    chip("mode:scroll", "上下滚动（条漫）", model.mode == "scroll")
                }
            }
            section("翻页方向（单页模式）", hint: "从右到左时：点击屏幕左侧为下一页；适用于日本漫画与港台漫画。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("dir:ltr", "从左到右", model.dir == "ltr")
                    chip("dir:rtl", "从右到左（日漫）", model.dir == "rtl")
                }
            }
            section("页面适应", hint: "长条图建议「适应宽度」；双页跨页图可用「适应高度」。双击画面可快速切换（可在「手势」改为呼出菜单）。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("fit:auto", "适应屏幕", c.fit == "auto")
                    chip("fit:width", "适应宽度", c.fit == "width")
                    chip("fit:height", "适应高度", c.fit == "height")
                }
            }
            section("双页阅读", hint: "双页并排按屏幕宽高比自动生效；「双页无缝」左右各占一半宽度、消除中间留白；「首张留白」第一页单独显示、之后两两成对。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("double:1", "双页并排", c.bool("comicDoublePage"))
                    chip("double:0", "关闭", !c.bool("comicDoublePage"))
                    chip("autodouble:1", "横屏自动双页开", c.bool("comicAutoDouble"))
                    chip("autodouble:0", "横屏自动双页关", !c.bool("comicAutoDouble"))
                }
                subLabel("双页版式")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("seamless:1", "双页无缝", c.bool("comicSeamless"))
                    chip("seamless:0", "保留间隙", !c.bool("comicSeamless"))
                    chip("firstblank:1", "首张留白", c.bool("comicFirstBlank"))
                    chip("firstblank:0", "首张不留白", !c.bool("comicFirstBlank"))
                }
                subLabel("每侧留白")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach([0, 5, 10, 15], id: \.self) { n in
                        chip("comicSidePad:\(n)", "\(n)%", c.sidePad == n)
                    }
                }
            }
            section("条漫与章节衔接", hint: "条漫模式滚到章末后显示「下一章」；章末自动续章时可显示过渡卡片（点击立即继续），滚到章末或最后一项也会自动进入下一话。") {
                subLabel("滚动幅度")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach([60, 80, 100], id: \.self) { n in
                        chip("comicWebtoonStep:\(n)", "\(n)%", c.int("comicWebtoonStep") == n)
                    }
                }
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("limit:1", "限制甩动速度", c.bool("comicWebtoonLimit"))
                    chip("limit:0", "不限制", !c.bool("comicWebtoonLimit"))
                    chip("autonext:1", "章末自动下一章", c.bool("comicAutoNext"))
                    chip("autonext:0", "章末停住", !c.bool("comicAutoNext"))
                    chip("card:1", "章节过渡卡片", c.bool("comicCard"))
                    chip("card:0", "直接进入下一章", !c.bool("comicCard"))
                    chip("pull:1", "上拉 / 下拉切章", c.bool("comicPullChapter"))
                    chip("pull:0", "关闭切章手势", !c.bool("comicPullChapter"))
                    chip("desc:1", "目录倒序显示", c.bool("comicChaptersDesc"))
                    chip("desc:0", "目录正序", !c.bool("comicChaptersDesc"))
                }
            }
            section("预加载", hint: "预加载会在后台提前读取后面的页面 / 章节；书源漫画会提前下载后续章节图片，网络较慢时可调小。") {
                subLabel("预加载图片数")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach([0, 1, 2, 3, 4], id: \.self) { n in
                        chip("comicPreloadImages:\(n)", "\(n) 张", c.preloadImages == n)
                    }
                }
                subLabel("预加载后续章节")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach([0, 1, 2], id: \.self) { n in
                        chip("comicPreloadChapters:\(n)", "\(n) 章", c.preloadChapters == n)
                    }
                }
            }
            section("快捷操作", hint: "页码跳转在单页与条漫模式下都可用；保存当前页会把原图另存到系统相册。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    Chip(text: "跳转页码…") { model.showJumpPrompt = true }
                    Chip(text: "保存当前页") { model.saveCurrentPage() }
                }
            }
        }
    }

    // MARK: 显示

    private var displayTab: some View {
        let c = model.cfg
        return VStack(alignment: .leading, spacing: 18) {
            section("阅读背景") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("bg:dark", "深色", c.bg == "dark")
                    chip("bg:black", "纯黑 (AMOLED)", c.bg == "black")
                    chip("bg:gray", "灰色", c.bg == "gray")
                    chip("bg:white", "米白", c.bg == "white")
                }
            }
            section("屏幕亮度与夜间滤镜", hint: "亮度与滤镜只在漫画阅读器中生效，不影响系统亮度；夜间滤镜适合关灯阅读。") {
                sliderRow("阅读亮度（仅阅读页生效）", key: "comicBrightness", range: 20...100, step: 5, suffix: "%")
                sliderRow("夜间阅读滤镜强度", key: "comicFilter", range: 0...80, step: 5, suffix: "%")
            }
            section("阅读信息条", hint: "信息条常驻显示在阅读页顶部或底部；顶栏 / 指示器仍可通过点击画面中央显示或隐藏。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("hud:1", "显示信息条", c.bool("comicHud"))
                    chip("hud:0", "隐藏信息条", !c.bool("comicHud"))
                    chip("hudpos:bottom", "底部", c.str("comicHudPos") == "bottom")
                    chip("hudpos:top", "顶部", c.str("comicHudPos") != "bottom")
                }
                subLabel("显示项")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(hudOptions, id: \.key) { it in
                        Chip(text: it.title, on: c.hudItems.contains(it.key)) { model.toggleHudItem(it.key) }
                    }
                }
            }
            section("动画", hint: "关闭后页面切换不做淡入过渡，条漫滚动改为直接跳转，适合追求流畅或墨水屏设备。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("anim:1", "页面切换动画开", c.bool("comicAnim"))
                    chip("anim:0", "关闭页面切换动画", !c.bool("comicAnim"))
                }
            }
        }
    }

    // MARK: 手势

    private var gestureTab: some View {
        let c = model.cfg
        return VStack(alignment: .leading, spacing: 18) {
            section("双击画面") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("dbltap:zoom", "切换 适应屏幕 / 适应宽度", c.doubleTap == "zoom")
                    chip("dbltap:menu", "打开 / 隐藏菜单", c.doubleTap == "menu")
                }
            }
            section("左右手模式", hint: "左右手模式会镜像点击翻页区域：左手模式更适合单手握持时用拇指翻页。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("hand:right", "右手模式（左点上一页）", c.hand == "right")
                    chip("hand:left", "左手模式（左点下一页）", c.hand == "left")
                }
            }
            section("自动阅读", hint: "自动阅读开启后每 N 秒自动翻页 / 向下滚动；屏幕上会显示一个「自动阅读中」的小按钮，点击即可暂停。") {
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    chip("auto:1", "自动阅读开", c.bool("comicAutoRead"))
                    chip("auto:0", "自动阅读关", !c.bool("comicAutoRead"))
                }
                subLabel("翻页间隔")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach([3, 5, 8, 12, 20], id: \.self) { n in
                        chip("comicAutoReadSec:\(n)", "\(n) 秒", c.autoReadSec == n)
                    }
                }
            }
        }
    }

    // MARK: 高级

    private var advancedTab: some View {
        let c = model.cfg
        return VStack(alignment: .leading, spacing: 18) {
            section("漫画缓存", hint: "缓存的是书源漫画已下载的章节图片；清理时保留当前正在阅读的章节。") {
                Text(model.cacheInfoText.isEmpty ? "正在读取缓存占用…" : model.cacheInfoText)
                    .font(.system(size: 12))
                    .foregroundColor(Palette.sub)
                subLabel("缓存上限（超出后自动清理最旧的已缓存章节）")
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach([256, 512, 1024], id: \.self) { n in
                        chip("comicCacheLimitMb:\(n)", "\(n) MB", c.cacheLimitMb == n)
                    }
                }
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    Chip(text: "清理漫画缓存") { model.clearComicCache() }
                }
            }
            section("设置作用范围", hint: "上方「全局默认 / 仅当前漫画」开关决定所有修改是保存为全局默认，还是只对《\(model.bookTitle)》生效（按漫画记忆）。") {
                if model.hasBookPrefs {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        Chip(text: "清除本书的单独设置") { model.resetBookScope() }
                    }
                }
            }
        }
    }
}
