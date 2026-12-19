package com.onebook.reader.reader

import com.onebook.reader.data.Prefs

/** 阅读器四套背景主题（设计变量集 02 阅读主题 / Reading：白/绿/黄/黑） */
enum class ReaderTheme(
    val bg: Int,
    val text: Int,
    val secondary: Int,
    val chrome: Int,
    val dark: Boolean,
) {
    WHITE(0xFFFFFFFF.toInt(), 0xFF191919.toInt(), 0xFF8A857C.toInt(), 0xFFF7F5F1.toInt(), false),
    GREEN(0xFFE8F0E4.toInt(), 0xFF26301F.toInt(), 0xFF7B8B72.toInt(), 0xFFDFEBDA.toInt(), false),
    YELLOW(0xFFF4EDD0.toInt(), 0xFF2B2620.toInt(), 0xFF8A8170.toInt(), 0xFFF7F3E4.toInt(), false),
    BLACK(0xFF1A1A1A.toInt(), 0xFFD8D4CC.toInt(), 0xFF8C8880.toInt(), 0xFF242424.toInt(), true);

    val label: String
        get() = when (this) {
            WHITE -> "白"
            GREEN -> "绿"
            YELLOW -> "黄"
            BLACK -> "黑"
        }
}

/** 翻页方式（覆盖/平移/上下/无动画） */
enum class PageFlipMode { COVER, SLIDE, SCROLL, NONE }

/**
 * 排版配置。任何字段变化 = 换 configHash = 重新分页，但进度用 charOffset 锚定
 * （设计 §4.5：改字号回到同一句话）。
 */
data class ReaderConfig(
    val fontSizeSp: Int,
    val lineSpacing: Float,
    val paraSpacing: Float,
    val marginDp: Int,
    val theme: ReaderTheme,
    val pageFlip: PageFlipMode,
) {
    fun configHash(viewWidth: Int, viewHeight: Int, density: Float): Int {
        var h = 17
        h = h * 31 + fontSizeSp
        h = h * 31 + (lineSpacing * 100).toInt()
        h = h * 31 + (paraSpacing * 100).toInt()
        h = h * 31 + marginDp
        h = h * 31 + theme.name.hashCode()
        h = h * 31 + viewWidth
        h = h * 31 + viewHeight
        h = h * 31 + (density * 100).toInt()
        h = h * 31 + pageFlip.name.hashCode()
        return h
    }

    fun withTheme(theme: ReaderTheme) = copy(theme = theme)
    fun withPageFlip(m: PageFlipMode) = copy(pageFlip = m)

    companion object {
        const val FONT_MIN = 14
        const val FONT_MAX = 30

        fun fromPrefs(p: Prefs): ReaderConfig = ReaderConfig(
            fontSizeSp = p.fontSizeSp,
            lineSpacing = p.lineSpacing,
            paraSpacing = p.paraSpacing,
            marginDp = p.marginDp,
            theme = ReaderTheme.entries.firstOrNull { it.name == p.theme } ?: ReaderTheme.WHITE,
            pageFlip = when (p.pageMode) {
                Prefs.PageModeSlide -> PageFlipMode.SLIDE
                Prefs.PageModeScroll -> PageFlipMode.SCROLL
                Prefs.PageModeNone -> PageFlipMode.NONE
                else -> PageFlipMode.SCROLL
            },
        )
    }
}

/** 邻居页定位工具 */
fun <T> List<T>.clampIndex(i: Int): Int = minOf(maxOf(0, i), size - 1)
