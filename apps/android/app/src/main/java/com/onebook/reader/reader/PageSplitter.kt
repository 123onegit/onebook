package com.onebook.reader.reader

import android.graphics.Paint
import kotlin.math.ceil

/**
 * 排版分页引擎（设计 §4.5，继承 V1 思路）：
 * 解析 → 断行（中文禁则 + 英文整词）→ 分页 → 产出带 charOffset 的页索引。
 * 每行记录全局字符区间，页面 = 行集合 + [startChar, endChar)，
 * 这是「改字号后 charOffset 偏差 = 0」的锚定基础。
 */
object PageSplitter {

    /** 一行：文本 + 全局字符区间 + 版式标记 */
    data class LineData(
        val text: String,
        val startChar: Int,
        val endChar: Int,
        val isFirstOfPara: Boolean,
        val isTitle: Boolean,
    )

    /** 一页：行集合 + 全局字符区间 */
    data class PageData(
        val chapterIdx: Int,
        val startChar: Int,
        val endChar: Int,
        val lines: List<LineData>,
    )

    data class Metrics(
        val contentWidth: Float,
        val contentHeight: Float,
        val lineHeight: Float,
        val paraSpacing: Float,
        val indentPx: Float,
    )

    // 中文禁则：行首禁排的后引号/句读
    private val noLineStart = "，。！？；：、）】》」』”’…-%…".toSet()
    private val wordCharRegex = Regex("[A-Za-z0-9'’\\-]+")

    /**
     * @param text 章节全文（首段为章节标题）
     */
    fun split(
        text: String,
        chapterIdx: Int,
        bodyPaint: Paint,
        titlePaint: Paint,
        m: Metrics,
    ): List<PageData> {
        val pages = mutableListOf<PageData>()
        var currentLines = mutableListOf<LineData>()
        var usedHeight = 0f

        fun flushPage() {
            if (currentLines.isEmpty()) return
            pages.add(
                PageData(
                    chapterIdx = chapterIdx,
                    startChar = currentLines.first().startChar,
                    endChar = currentLines.last().endChar,
                    lines = currentLines.toList(),
                )
            )
            currentLines = mutableListOf()
            usedHeight = 0f
        }

        var paraStart = 0
        var paraIdx = 0
        val len = text.length
        while (paraStart <= len) {
            var paraEnd = if (paraStart == len) len else text.indexOf('\n', paraStart).let { if (it == -1) len else it }
            if (paraStart == len) paraEnd = len
            val para = text.substring(paraStart, paraEnd)
            if (para.isNotBlank()) {
                val isTitle = paraIdx == 0
                val paint = if (isTitle) titlePaint else bodyPaint
                val lines = breakParagraph(para, paraStart, paint, m, isTitle)
                for (line in lines) {
                    val h = m.lineHeight
                    val gap = if (currentLines.isNotEmpty() && usedHeight > 0f &&
                        line.isFirstOfPara && paraIdx > 0
                    ) m.paraSpacing else 0f
                    if (usedHeight + gap + h > m.contentHeight + 0.5f && currentLines.isNotEmpty()) {
                        flushPage()
                    } else {
                        usedHeight += gap
                    }
                    currentLines.add(line)
                    usedHeight += h
                }
            }
            if (paraEnd >= len) break
            paraStart = paraEnd + 1
            paraIdx++
        }
        flushPage()
        if (pages.isEmpty()) {
            pages.add(PageData(chapterIdx, 0, text.length, emptyList()))
        }
        return pages
    }

    /** 段落断行：英文整词成 token，CJK 逐字；禁则标点悬挂挤压 */
    private fun breakParagraph(
        para: String,
        paraGlobalStart: Int,
        paint: Paint,
        m: Metrics,
        isTitle: Boolean,
    ): List<LineData> {
        if (para.isBlank()) return emptyList()
        val tokens = tokenize(para, paraGlobalStart, paint)
        val lines = mutableListOf<LineData>()
        var i = 0
        while (i < tokens.size) {
            val first = i == 0 || lines.isEmpty()
            var width = if (first && !isTitle) m.indentPx else 0f
            val sb = StringBuilder()
            val startChar = tokens[i].start
            var endChar = tokens[i].end
            var j = i
            while (j < tokens.size) {
                val t = tokens[j]
                val w = t.width
                if (width + w > m.contentWidth + 0.5f && sb.isNotEmpty()) {
                    // 禁则：下一 token 为行首禁排标点 → 挤压进本行
                    if (t.isSinglePunct) {
                        sb.append(t.text)
                        endChar = t.end
                        width += w
                        j++
                    }
                    break
                }
                sb.append(t.text)
                endChar = t.end
                width += w
                j++
            }
            lines.add(
                LineData(
                    text = sb.toString(),
                    startChar = startChar,
                    endChar = endChar,
                    isFirstOfPara = first,
                    isTitle = isTitle,
                )
            )
            i = j
        }
        return lines
    }

    private data class Token(val text: String, val start: Int, val end: Int, val width: Float, val isSinglePunct: Boolean)

    private fun tokenize(para: String, globalStart: Int, paint: Paint): List<Token> {
        val tokens = ArrayList<Token>(para.length / 4 + 4)
        var i = 0
        while (i < para.length) {
            val c = para[i]
            if (c.isWhitespace()) { i++; continue }
            // 英文单词整词
            if (c.code in 0x41..0x5A || c.code in 0x61..0x7A || c.code in 0x30..0x39 || c == '\'' || c == '’' || c == '-') {
                var j = i
                while (j < para.length && (para[j].code in 0x41..0x5A || para[j].code in 0x61..0x7A ||
                            para[j].code in 0x30..0x39 || para[j] == '\'' || para[j] == '’' || para[j] == '-')
                ) j++
                val w = para.substring(i, j)
                tokens.add(Token(w, globalStart + i, globalStart + j, paint.measureText(w), false))
                i = j
                continue
            }
            val text = c.toString()
            tokens.add(
                Token(text, globalStart + i, globalStart + i + 1, paint.measureText(text), c in noLineStart)
            )
            i++
        }
        return tokens
    }

    fun metrics(viewWidth: Int, viewHeight: Int, density: Float, cfg: ReaderConfig, headerHeight: Float, footerHeight: Float): Metrics {
        val fontSize = cfg.fontSizeSp * density
        val margin = cfg.marginDp * density
        return Metrics(
            contentWidth = viewWidth - margin * 2,
            contentHeight = viewHeight - margin * 2 - headerHeight - footerHeight,
            // 行高 = 字号 × 行距倍数（设计基线 1.5），下限 1.2 防重叠
            lineHeight = maxOf(ceil(fontSize * cfg.lineSpacing), ceil(fontSize * 1.2f)),
            paraSpacing = ceil(fontSize * cfg.paraSpacing),
            indentPx = fontSize * 2f, // 首行缩进 2em（设计基线）
        )
    }
}
