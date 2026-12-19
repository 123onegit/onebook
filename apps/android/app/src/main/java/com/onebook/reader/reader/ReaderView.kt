package com.onebook.reader.reader

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.os.Handler
import android.os.Looper
import android.util.AttributeSet
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.PathInterpolator
import android.widget.OverScroller
import com.onebook.reader.data.AnnotationEntity
import com.onebook.reader.reader.PageSplitter.PageData
import kotlin.math.abs
import kotlin.math.hypot

/**
 * 阅读器内容层（Canvas 自绘 + 位图缓存 + 触控状态机）。
 *
 * 上下滚动模式对标微信读书 VerticalViewPagerContainer + ReaderLayoutScroller 的连续阅读体验：
 *  - 整章按行连续排版，相邻章节预加载后追加/前插进同一条纵向长文流，章节之间没有分页边界；
 *  - 拖动跟手、OverScroller 惯性、越界 0.38 阻尼 + 76dp 橡皮筋、松手/甩动可续章；
 *  - 只二分查找并绘制视口内可见行，长章节也能稳定 60fps；
 *  - 滚动进入新章节时实时回调可见章节，用于保存进度 / 加载标注 / 自动阅读；
 *  - 覆盖/平移/上下/无动画四种翻页方式保留（默认 SCROLL 连续滚动）。
 */
class ReaderView @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null,
) : View(context, attrs) {

    interface Listener {
        fun onCenterTap()
        fun onSettledPage(pageIdx: Int)
        fun onRequestNextChapter()
        fun onRequestPrevChapter()
        fun onLongPress(charOffset: Int)
        /** 拖动选区手柄时回调（可选实现） */
        fun onSelectionChanged(range: IntRange) {}
        /** 单击翻页时清除已有选区（可选实现） */
        fun onSelectionDismissed() {}
        /** 连续滚动进入新章节时回调（可选实现） */
        fun onVisibleChapterChanged(chapterIdx: Int) {}
        /** 连续滚动接近已加载末尾、需要追加下一章（可选实现） */
        fun onNeedNextChapter(afterChapterIdx: Int) {}
        /** 连续滚动接近已加载开头、需要前插上一章（可选实现） */
        fun onNeedPrevChapter(beforeChapterIdx: Int) {}
    }

    var listener: Listener? = null

    var config: ReaderConfig = ReaderConfig(22, 1.8f, 0.6f, 24, ReaderTheme.WHITE, PageFlipMode.SCROLL)
        set(value) {
            val modeChanged = field.pageFlip != value.pageFlip
            field = value
            rebuildPaints()
            clearBitmapCache()
            if (modeChanged) stopScrollMotion()
            if (width > 0 && height > 0) rebuildFlow()
            invalidate()
            schedulePrefetch()
        }

    /** 左手模式：点击左侧翻下一页、右侧翻上一页（对应微信读书「点击左侧翻到下一页」） */
    var tapLeftForward: Boolean = false

    private var pages: List<PageData> = emptyList()
    private var chapterIdx = 0
    private var totalChapters = 1
    private var chapterTitle = ""
    private var pageIdx = 0

    private var annotations: List<AnnotationEntity> = emptyList()
    private var ttsRange: IntRange? = null
    private var ttsChapterIdx = -1
    /** 自动阅读：当前段落整段高亮（每次只标注 1 段） */
    private var autoReadRange: IntRange? = null
    private var autoReadChapterIdx = -1
    private var selectionRange: IntRange? = null
    private var selectionChapterIdx = -1

    private val density: Float get() = resources.displayMetrics.density
    private val handler = Handler(Looper.getMainLooper())

    private val bitmapCache = object : LinkedHashMap<String, Bitmap>(8, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Bitmap>?): Boolean {
            val over = size > 6
            if (over) {
                eldest?.value?.let { if (!it.isRecycled) it.recycle() }
            }
            return over
        }
    }

    private lateinit var bodyPaint: Paint
    private lateinit var titlePaint: Paint
    private lateinit var headerPaint: Paint
    private lateinit var footerPaint: Paint
    private lateinit var markPaint: Paint
    private lateinit var underlinePaint: Paint
    private lateinit var seamPaint: Paint
    private lateinit var boundaryPaint: Paint
    private lateinit var handleStemPaint: Paint
    private lateinit var handleDotPaint: Paint
    private var boundaryBaseAlpha = 0x33
    private val tmpRect = RectF()

    private fun rebuildPaints() {
        val sp = resources.displayMetrics.scaledDensity
        val fontSize = config.fontSizeSp * sp
        bodyPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = config.theme.text
            textSize = fontSize
        }
        titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = config.theme.text
            textSize = fontSize * 1.1f
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        headerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = config.theme.secondary
            textSize = fontSize * 0.62f
        }
        footerPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = config.theme.secondary
            textSize = fontSize * 0.62f
        }
        markPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        underlinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        seamPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
        boundaryPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.FILL
            color = if (config.theme.dark) 0x66000000 else 0x33000000
        }
        boundaryBaseAlpha = if (config.theme.dark) 0x66 else 0x33
        handleStemPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFF2493EE.toInt()
            strokeWidth = 2f * density
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
        handleDotPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFF2493EE.toInt()
            style = Paint.Style.FILL
        }
    }

    private var metrics: PageSplitter.Metrics? = null
    private var headerHeightPx = 0f
    private var footerHeightPx = 0f
    private var insetTopPx = 0
    private var insetBottomPx = 0

    // ---------- 上下连续滚动（整本连续长文流：相邻章节预加载拼接，像瀑布流一样一直往下滑） ----------

    /** 连续排版后的一行（top/baseline 为章节块内局部坐标，全局坐标 = chapter.topY + local） */
    private data class FlowLine(
        val chapterIdx: Int,
        val line: PageSplitter.LineData,
        val paint: Paint,
        val x0: Float,
        val top: Float,
        val lineH: Float,
        val baseline: Float,
    )

    /** 连续流中的一个章节块：topY 为全局纵坐标，追加/前插章节后实时重排 */
    private data class FlowChapter(
        val chapterIdx: Int,
        val title: String,
        val pages: List<PageData>,
        val lines: List<FlowLine>,
        var topY: Float,
        val height: Float,
    )

    private var flowChapters: List<FlowChapter> = emptyList()
    private var flowEndY = 0f
    /** 当前滚动偏移（0..maxScroll），连续值：拖动跟手，不吸附整页 */
    private var scrollPos = 0f
    /** 越界阻尼位移：<0 顶部下拉（上一章），>0 底部上推（下一章） */
    private var edgePull = 0f
    private var scrollScroller: OverScroller? = null
    private var scrollFlinging = false
    private var scrollAnim: ValueAnimator? = null
    private var flingPeakTop = 0f
    private var flingPeakBottom = 0f
    private var dragLastY = 0f
    private var nextRequestedFor = -1
    private var prevRequestedFor = -1
    private var lastVisibleChapterIdx = -1

    /** 每个章节的标注缓存：视口同时跨两章时各自绘制自己的划线/想法 */
    private val annotationsByChapter = HashMap<Int, List<AnnotationEntity>>()

    private fun edgeMaxPx(): Float = 76f * density
    private fun chapterGapPx(): Float = 18f * density

    private fun buildFlowChapter(idx: Int, title: String, pages: List<PageData>): FlowChapter {
        val m = metrics ?: return FlowChapter(idx, title, pages, emptyList(), 0f, 0f)
        val td = density
        val margin = config.marginDp * td
        val out = ArrayList<FlowLine>(pages.size * 14)
        var y = margin
        for (page in pages) {
            for (line in page.lines) {
                val isTitle = line.isTitle
                val paint = if (isTitle) titlePaint else bodyPaint
                val lineH = if (isTitle) m.lineHeight * 1.2f else m.lineHeight
                if (out.isNotEmpty() && line.isFirstOfPara && !isTitle) y += m.paraSpacing
                val x0 = margin + if (line.isFirstOfPara && !isTitle) m.indentPx else 0f
                val baseline = if (isTitle) {
                    y + lineH - (m.lineHeight - bodyPaint.textSize) * 0.35f + (paint.textSize - bodyPaint.textSize)
                } else {
                    y + paint.textSize
                }
                out.add(FlowLine(idx, line, paint, x0, y, lineH, baseline))
                y += lineH
            }
        }
        return FlowChapter(idx, title, pages, out, 0f, y + margin)
    }

    private fun relayoutFlow(startTop: Float = insetTopPx.toFloat()) {
        var y = startTop
        val gap = chapterGapPx()
        for (ch in flowChapters) {
            ch.topY = y
            y += ch.height + gap
        }
        flowEndY = if (flowChapters.isEmpty()) 0f else flowChapters.last().let { it.topY + it.height + insetBottomPx.toFloat() }
    }

    private fun rebuildFlow() {
        if (flowChapters.isEmpty()) {
            flowEndY = 0f
            return
        }
        val top0 = flowChapters.first().topY
        val rebuilt = flowChapters.map { buildFlowChapter(it.chapterIdx, it.title, it.pages) }
        flowChapters = rebuilt
        relayoutFlow(top0)
        if (config.pageFlip == PageFlipMode.SCROLL) {
            scrollPos = scrollPos.coerceIn(0f, maxScroll())
        }
    }

    private fun maxScroll(): Float {
        if (flowChapters.isEmpty() || height <= 0) return 0f
        return (flowEndY - height).coerceAtLeast(0f)
    }

    /** 按全局纵坐标定位章节：落在章节间距时归入下一章 */
    private fun chapterAtY(flowY: Float): FlowChapter? {
        if (flowChapters.isEmpty()) return null
        val gap = chapterGapPx()
        for (ch in flowChapters) {
            if (flowY < ch.topY + ch.height + gap) return ch
        }
        return flowChapters.last()
    }

    private fun visibleChapter(): FlowChapter? {
        val target = scrollPos + edgePull + insetTopPx + 1f
        return chapterAtY(target)
    }

    private fun lineAtLocalY(ch: FlowChapter, localY: Float): FlowLine? {
        val lines = ch.lines
        if (lines.isEmpty()) return null
        var lo = 0
        var hi = lines.size - 1
        var ans = -1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            val fl = lines[mid]
            if (fl.top + fl.lineH > localY) {
                ans = mid
                hi = mid - 1
            } else {
                lo = mid + 1
            }
        }
        return if (ans >= 0) lines[ans] else lines.last()
    }

    private fun firstVisibleLineIndex(ch: FlowChapter, localTop: Float): Int {
        val lines = ch.lines
        var lo = 0
        var hi = lines.size - 1
        var ans = lines.size
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            val fl = lines[mid]
            if (fl.top + fl.lineH >= localTop) {
                ans = mid
                hi = mid - 1
            } else {
                lo = mid + 1
            }
        }
        return ans
    }

    private fun pageIdxForChar(ch: FlowChapter, offset: Int): Int {
        val list = ch.pages
        if (list.isEmpty()) return 0
        val i = list.indexOfFirst { offset <= it.endChar }
        return if (i >= 0) i else list.size - 1
    }

    private fun charOffsetIn(ch: FlowChapter): Int {
        val target = scrollPos + edgePull + insetTopPx
        val fl = lineAtLocalY(ch, target - ch.topY)
        return fl?.line?.startChar ?: 0
    }

    private fun syncVisibleChapter(notify: Boolean = true) {
        if (config.pageFlip != PageFlipMode.SCROLL) return
        val ch = visibleChapter() ?: return
        val off = charOffsetIn(ch)
        pages = ch.pages
        pageIdx = pageIdxForChar(ch, off)
        chapterIdx = ch.chapterIdx
        chapterTitle = ch.title
        if (ch.chapterIdx != lastVisibleChapterIdx) {
            lastVisibleChapterIdx = ch.chapterIdx
            if (notify) listener?.onVisibleChapterChanged(ch.chapterIdx)
        }
    }

    private fun stopScrollMotion() {
        removeCallbacks(scrollTicker)
        scrollScroller?.abortAnimation()
        scrollFlinging = false
        val sa = scrollAnim
        scrollAnim = null
        sa?.cancel()
        edgePull = 0f
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ca = currentAnim
            currentAnim = null
            animating = false
            ca?.cancel()
            pendingTapDir = 0
        }
    }

    private fun charRectFlow(ch: FlowChapter, offset: Int): RectF? {
        val lines = ch.lines
        if (lines.isEmpty()) return null
        var found: RectF? = null
        var fallback: RectF? = null
        for (fl in lines) {
            val line = fl.line
            val top = ch.topY + fl.top
            if (found == null) {
                if (offset >= line.startChar && offset < line.endChar && line.text.isNotEmpty()) {
                    val local = (offset - line.startChar).coerceIn(0, line.text.length - 1)
                    val prefix = fl.paint.measureText(line.text, 0, local)
                    val cw = fl.paint.measureText(line.text, local, local + 1)
                        .coerceAtLeast(fl.paint.textSize * 0.35f)
                    found = RectF(fl.x0 + prefix, top, fl.x0 + prefix + cw, top + fl.lineH)
                    break
                } else {
                    val endW = fl.paint.measureText(line.text)
                    fallback = RectF(fl.x0 + endW, top, fl.x0 + endW + fl.paint.textSize * 0.35f, top + fl.lineH)
                }
            }
        }
        return found ?: fallback
    }

    /** 把当前滚动位置对应的章节信息同步给外部（预加载/保存进度用） */
    fun visibleChapterIdx(): Int = if (config.pageFlip == PageFlipMode.SCROLL) {
        visibleChapter()?.chapterIdx ?: chapterIdx
    } else chapterIdx

    fun metricsSnapshot(): PageSplitter.Metrics? = metrics

    init {
        rebuildPaints()
        isClickable = true
        isFocusable = true
        // 让边缘渐变更顺滑
        setWillNotDraw(false)
    }

    /** 系统栏安全区（状态栏/导航条）：内容避让但背景仍铺满全屏 */
    fun setContentInsets(top: Int, bottom: Int): Boolean {
        if (insetTopPx == top && insetBottomPx == bottom) return false
        insetTopPx = top
        insetBottomPx = bottom
        computeMetrics()
        invalidate()
        schedulePrefetch()
        return true
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        computeMetrics()
        schedulePrefetch()
    }

    fun computeMetrics(): PageSplitter.Metrics? {
        if (width == 0 || height == 0) return null
        val sp = resources.displayMetrics.scaledDensity
        headerHeightPx = config.fontSizeSp * sp * 0.62f + density * 10
        footerHeightPx = config.fontSizeSp * sp * 0.62f + density * 10
        val safeHeight = (height - insetTopPx - insetBottomPx).coerceAtLeast(1)
        val m = PageSplitter.metrics(width, safeHeight, density, config, headerHeightPx, footerHeightPx)
        metrics = m
        rebuildFlow()
        return m
    }

    // ---------- 状态注入 ----------

    fun setChapter(idx: Int, total: Int, title: String, pages: List<PageData>, startPage: Int, startAtEnd: Boolean = false, anchorChar: Int = 0) {
        clearBitmapCache()
        stopScrollMotion()
        this.chapterIdx = idx
        this.totalChapters = total
        this.chapterTitle = title
        this.pages = pages
        this.pageIdx = startPage.coerceIn(0, (pages.size - 1).coerceAtLeast(0))
        selectionRange = null
        selectionChapterIdx = -1
        ttsRange = null
        ttsChapterIdx = -1
        autoReadRange = null
        autoReadChapterIdx = -1
        annotationsByChapter.clear()
        nextRequestedFor = -1
        prevRequestedFor = -1
        lastVisibleChapterIdx = idx
        pendingTapDir = 0
        endTransition()
        if (config.pageFlip == PageFlipMode.SCROLL) {
            flowChapters = if (pages.isEmpty()) emptyList() else listOf(buildFlowChapter(idx, title, pages))
            relayoutFlow(insetTopPx.toFloat())
            val first = flowChapters.firstOrNull()
            scrollPos = when {
                startAtEnd -> maxScroll()
                first == null -> 0f
                anchorChar > 0 -> charScrollTargetIn(first, anchorChar)
                else -> charScrollTargetIn(first, pages.getOrNull(this.pageIdx)?.startChar ?: 0)
            }
            edgePull = 0f
            if (first != null) {
                pageIdx = pageIdxForChar(first, charOffsetIn(first))
            }
        } else {
            flowChapters = emptyList()
            flowEndY = 0f
        }
        invalidate()
        schedulePrefetch()
        if (config.pageFlip == PageFlipMode.SCROLL) checkPrefetch()
    }

    /** 预加载完成：把下一章无缝追加到长文流末尾（视口不动，继续下滑即可读下一章） */
    fun appendChapter(idx: Int, title: String, pages: List<PageData>) {
        if (flowChapters.any { it.chapterIdx == idx }) return
        val built = buildFlowChapter(idx, title, pages)
        val last = flowChapters.lastOrNull()
        val top = if (last == null) insetTopPx.toFloat() else last.topY + last.height + chapterGapPx()
        val placed = built.copy(topY = top)
        flowChapters = flowChapters + placed
        flowEndY = placed.topY + placed.height + insetBottomPx.toFloat()
        nextRequestedFor = -1
        // 用户正在底部下拉等待新章：把阻尼位移转成真实滚动，避免松手后跳回
        if (edgePull > 0f) {
            val pull = edgePull
            edgePull = 0f
            scrollPos = (scrollPos + pull).coerceIn(0f, maxScroll())
        }
        trimFlowChapters()
        syncVisibleChapter()
        invalidate()
        checkPrefetch()
    }

    /** 预加载完成：把上一章无缝前插到长文流开头（补偿滚动偏移，视口内容不跳） */
    fun prependChapter(idx: Int, title: String, pages: List<PageData>) {
        if (flowChapters.any { it.chapterIdx == idx }) return
        val built = buildFlowChapter(idx, title, pages)
        val delta = built.height + chapterGapPx()
        val oldTop = flowChapters.firstOrNull()?.topY ?: insetTopPx.toFloat()
        val placed = built.copy(topY = oldTop)
        val shifted = flowChapters.map { it.copy(topY = it.topY + delta) }
        flowChapters = listOf(placed) + shifted
        flowEndY = flowChapters.last().let { it.topY + it.height + insetBottomPx.toFloat() }
        scrollPos = (scrollPos + delta).coerceIn(0f, maxScroll())
        prevRequestedFor = -1
        trimFlowChapters()
        syncVisibleChapter()
        invalidate()
        checkPrefetch()
    }

    /** 只保留当前章节前后各 1~2 章，避免长时间连续滚动导致内存增长 */
    private fun trimFlowChapters() {
        if (flowChapters.size <= 5) return
        val cur = visibleChapter() ?: return
        var curListIdx = flowChapters.indexOfFirst { it.chapterIdx == cur.chapterIdx }
        if (curListIdx < 0) curListIdx = 0
        while (flowChapters.size > 5 && curListIdx > 1) {
            val first = flowChapters.first()
            val delta = first.height + chapterGapPx()
            flowChapters = flowChapters.drop(1).map { it.copy(topY = it.topY - delta) }
            scrollPos = (scrollPos - delta).coerceAtLeast(0f)
            curListIdx--
        }
        if (flowChapters.isNotEmpty()) {
            flowEndY = flowChapters.last().let { it.topY + it.height + insetBottomPx.toFloat() }
            val alive = flowChapters.map { it.chapterIdx }.toHashSet()
            annotationsByChapter.keys.retainAll(alive)
        }
    }

    private fun checkPrefetch() {
        if (config.pageFlip != PageFlipMode.SCROLL || flowChapters.isEmpty() || height <= 0) return
        val last = flowChapters.last()
        val first = flowChapters.first()
        val nearEnd = (flowEndY - (scrollPos + height)) < height * 1.5f
        if (nearEnd && last.chapterIdx + 1 < totalChapters && flowChapters.size < 4 && nextRequestedFor != last.chapterIdx) {
            nextRequestedFor = last.chapterIdx
            listener?.onNeedNextChapter(last.chapterIdx)
        }
        val nearStart = scrollPos < height * 0.8f
        if (nearStart && first.chapterIdx > 0 && flowChapters.size < 4 && prevRequestedFor != first.chapterIdx) {
            prevRequestedFor = first.chapterIdx
            listener?.onNeedPrevChapter(first.chapterIdx)
        }
    }

    /** 当前可见首个字符（滚动模式取视口顶部首个正文行，翻页模式取当前页起点） */
    fun currentCharOffset(): Int {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ch = visibleChapter() ?: return 0
            return charOffsetIn(ch)
        }
        return currentPage()?.startChar ?: 0
    }

    fun currentPage(): PageData? {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ch = visibleChapter() ?: return null
            val off = charOffsetIn(ch)
            return ch.pages.getOrNull(pageIdxForChar(ch, off))
        }
        return pages.getOrNull(pageIdx)
    }

    fun currentPageIndex(): Int {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ch = visibleChapter() ?: return 0
            return pageIdxForChar(ch, charOffsetIn(ch))
        }
        return pageIdx
    }

    fun pageCount(): Int = if (config.pageFlip == PageFlipMode.SCROLL) {
        visibleChapter()?.pages?.size ?: 0
    } else pages.size

    fun isAtLastPage(): Boolean {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val last = flowChapters.lastOrNull() ?: return true
            return last.chapterIdx >= totalChapters - 1 && scrollPos >= maxScroll() - 2f
        }
        return pages.isEmpty() || pageIdx >= pages.size - 1
    }

    /** 当前章节内阅读进度（0..1）：滚动模式按像素偏移连续计算，翻页模式按页数 */
    fun scrollFraction(): Float {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ch = visibleChapter() ?: return 0f
            if (ch.height <= 0f) return 0f
            return ((scrollPos + insetTopPx - ch.topY) / ch.height).coerceIn(0f, 1f)
        }
        val n = pages.size.coerceAtLeast(1)
        return (pageIdx + 1f) / n
    }

    /** 连续滚动模式跳到当前章节指定比例位置 */
    fun jumpToScrollFraction(frac: Float) {
        if (config.pageFlip != PageFlipMode.SCROLL) {
            val last = (pages.size - 1).coerceAtLeast(0)
            goToPage((frac.coerceIn(0f, 0.9999f) * last).toInt().coerceIn(0, last))
            return
        }
        stopScrollMotion()
        val ch = visibleChapter()
        scrollPos = if (ch != null) {
            (ch.topY + ch.height * frac.coerceIn(0f, 1f) - insetTopPx).coerceIn(0f, maxScroll())
        } else {
            (frac.coerceIn(0f, 1f) * maxScroll())
        }
        edgePull = 0f
        syncVisibleChapter()
        invalidate()
        listener?.onSettledPage(currentPageIndex())
        checkPrefetch()
        schedulePrefetch()
    }

    fun goToPage(idx: Int) {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            stopScrollMotion()
            val ch = flowChapters.firstOrNull { it.chapterIdx == chapterIdx } ?: visibleChapter() ?: return
            if (ch.pages.isEmpty()) return
            val target = idx.coerceIn(0, ch.pages.size - 1)
            scrollPos = charScrollTargetIn(ch, ch.pages[target].startChar)
            edgePull = 0f
            syncVisibleChapter()
            invalidate()
            listener?.onSettledPage(currentPageIndex())
            checkPrefetch()
            schedulePrefetch()
            return
        }
        val target = idx.coerceIn(0, (pages.size - 1).coerceAtLeast(0))
        pendingTapDir = 0
        stopScrollMotion()
        pageIdx = target
        endTransition()
        invalidate()
        listener?.onSettledPage(pageIdx)
        schedulePrefetch()
    }

    /** 定位到指定字符偏移（连续滚动定位到对应行，翻页模式退化为整页） */
    fun jumpToCharOffset(offset: Int) {
        if (pages.isEmpty() && flowChapters.isEmpty()) return
        if (config.pageFlip != PageFlipMode.SCROLL) {
            val target = pages.indexOfFirst { offset <= it.endChar }.let { if (it >= 0) it else pages.size - 1 }
            goToPage(target)
            return
        }
        val ch = flowChapters.firstOrNull { it.chapterIdx == chapterIdx } ?: visibleChapter() ?: return
        stopScrollMotion()
        scrollPos = charScrollTargetIn(ch, offset)
        edgePull = 0f
        syncVisibleChapter()
        invalidate()
        listener?.onSettledPage(currentPageIndex())
        checkPrefetch()
        schedulePrefetch()
    }

    private fun charScrollTargetIn(ch: FlowChapter, offset: Int): Float {
        val fl = ch.lines.firstOrNull { offset >= it.line.startChar && offset <= it.line.endChar }
            ?: ch.lines.firstOrNull { it.line.endChar >= offset }
            ?: ch.lines.firstOrNull()
            ?: return 0f
        val globalTop = ch.topY + fl.top
        return (globalTop - insetTopPx - config.marginDp * density - 4f * density).coerceIn(0f, maxScroll())
    }

    fun setAnnotations(list: List<AnnotationEntity>) {
        annotations = list
        annotationsByChapter[currentChapterIdxInternal()] = list
        invalidate()
    }

    /** 按章节索引缓存标注：连续滚动跨章时各自绘制 */
    fun setAnnotations(chapterIdx: Int, list: List<AnnotationEntity>) {
        annotationsByChapter[chapterIdx] = list
        if (chapterIdx == currentChapterIdxInternal()) annotations = list
        invalidate()
    }

    private fun currentChapterIdxInternal(): Int =
        if (config.pageFlip == PageFlipMode.SCROLL) (visibleChapter()?.chapterIdx ?: chapterIdx) else chapterIdx

    /** 标注显隐：关闭后不画划线/笔记叠加层（朗读高亮与选句不受影响） */
    var showAnnotations: Boolean = true
        set(value) {
            if (field == value) return
            field = value
            invalidate()
        }

    fun setTtsHighlight(offset: Int, length: Int, chapterIdx: Int = -1) {
        val idx = if (chapterIdx >= 0) chapterIdx else currentChapterIdxInternal()
        val range = if (offset >= 0) offset until (offset + maxOf(1, length)) else null
        if (range == ttsRange && (range == null || idx == ttsChapterIdx)) return
        ttsRange = range
        ttsChapterIdx = if (range != null) idx else -1
        invalidate()
    }

    /** 自动阅读：整段高亮（range = 当前段在章节全文中的字符区间） */
    fun setAutoReadHighlight(chapterIdx: Int, range: IntRange?) {
        if (autoReadRange == range && (range == null || autoReadChapterIdx == chapterIdx)) return
        autoReadRange = range
        autoReadChapterIdx = if (range != null) chapterIdx else -1
        invalidate()
    }

    fun clearAutoReadHighlight() = setAutoReadHighlight(-1, null)

    private fun autoReadMarkColor(): Int =
        if (config.theme.dark) 0x335FA8F5 else 0x260C7FD9

    private data class ParaRef(val chapterIdx: Int, val range: IntRange, val topY: Float)

    /** 连续流章节内按「段」切分：首行 isFirstOfPara 到下一个首行之前为一段 */
    private fun paraRefs(ch: FlowChapter): List<ParaRef> {
        val lines = ch.lines
        if (lines.isEmpty()) return emptyList()
        val out = ArrayList<ParaRef>()
        var i = 0
        while (i < lines.size) {
            var j = i
            while (j + 1 < lines.size && !lines[j + 1].line.isFirstOfPara) j++
            out.add(
                ParaRef(
                    ch.chapterIdx,
                    lines[i].line.startChar until lines[j].line.endChar,
                    ch.topY + lines[i].top,
                )
            )
            i = j + 1
        }
        return out
    }

    /** 当前视口顶部所在段落 */
    private fun visibleParagraphRef(): ParaRef? {
        if (config.pageFlip != PageFlipMode.SCROLL) return null
        val ch = visibleChapter() ?: return null
        val refs = paraRefs(ch)
        if (refs.isEmpty()) return null
        val topTarget = scrollPos + edgePull + insetTopPx + 2f
        return refs.lastOrNull { it.topY <= topTarget } ?: refs.first()
    }

    /** 开启自动阅读时先整段高亮当前阅读位置 */
    fun highlightCurrentParagraph() {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ref = visibleParagraphRef() ?: return
            setAutoReadHighlight(ref.chapterIdx, ref.range)
            return
        }
        val page = currentPage() ?: return
        val lines = page.lines
        if (lines.isEmpty()) return
        var j = 0
        while (j + 1 < lines.size && !lines[j + 1].isFirstOfPara) j++
        setAutoReadHighlight(chapterIdx, lines[0].startChar until lines[j].endChar)
    }

    /**
     * 自动阅读推进一步：把视口滚到下一段段首并整段高亮（每次只标注 1 段）。
     * 返回 false 表示当前已加载流已到本章/已加载末尾，由调用方决定续章或停止。
     */
    fun advanceAutoReadParagraph(): Boolean {
        if (config.pageFlip != PageFlipMode.SCROLL) return false
        val curCh = visibleChapter() ?: return false
        val refs = paraRefs(curCh)
        if (refs.isEmpty()) return false
        val curRef = visibleParagraphRef() ?: return false
        val idx = refs.indexOfFirst { it.range == curRef.range }
        if (idx < 0) return false
        var next: ParaRef? = refs.getOrNull(idx + 1)
        if (next == null) {
            val flowIdx = flowChapters.indexOfFirst { it.chapterIdx == curCh.chapterIdx }
            val nextCh = flowChapters.getOrNull(flowIdx + 1)
            if (nextCh != null) next = paraRefs(nextCh).firstOrNull()
        }
        if (next == null) return false
        val margin = config.marginDp * density
        val target = (next.topY - insetTopPx - margin - 4f * density).coerceIn(0f, maxScroll())
        setAutoReadHighlight(next.chapterIdx, next.range)
        smoothScrollToPos(target)
        return true
    }

    fun setSelection(range: IntRange?) {
        selectionRange = range
        selectionChapterIdx = if (range != null) currentChapterIdxInternal() else -1
        invalidate()
    }

    // ---------- 行几何（绘制/命中/选句手柄共用同一套坐标） ----------

    private inline fun forEachLine(
        page: PageData,
        block: (line: PageSplitter.LineData, paint: Paint, x0: Float, top: Float, lineH: Float, baseline: Float) -> Unit,
    ) {
        val m = metrics ?: computeMetrics() ?: return
        val margin = config.marginDp * density
        var top = insetTopPx + margin + headerHeightPx
        for (line in page.lines) {
            val isTitle = line.isTitle
            val paint = if (isTitle) titlePaint else bodyPaint
            val lineH = if (isTitle) m.lineHeight * 1.2f else m.lineHeight
            val baseline = if (isTitle) {
                top + lineH - (m.lineHeight - bodyPaint.textSize) * 0.35f
            } else {
                top + paint.textSize
            }
            val x0 = margin + if (line.isFirstOfPara && !isTitle) m.indentPx else 0f
            block(line, paint, x0, top, lineH, baseline)
            top += lineH
        }
    }

    /** 触摸点 → 全局 charOffset（长按选句 / 手柄拖动） */
    fun charOffsetAt(x: Float, y: Float): Int? {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val flowY = y + scrollPos + edgePull
            val ch = chapterAtY(flowY) ?: return null
            val fl = lineAtLocalY(ch, flowY - ch.topY) ?: return null
            val line = fl.line
            val rel = (x - fl.x0).coerceAtLeast(0f)
            var idx = 0
            for (i in 1..line.text.length) {
                if (fl.paint.measureText(line.text, 0, i) > rel) { idx = i - 1; break }
                idx = i
            }
            return (line.startChar + idx).coerceIn(line.startChar, maxOf(line.startChar, line.endChar - 1))
        }
        val page = currentPage() ?: return null
        var target: PageSplitter.LineData? = null
        var targetPaint: Paint? = null
        var targetX0 = 0f
        var lastLine: PageSplitter.LineData? = null
        var lastPaint: Paint? = null
        var lastX0 = 0f
        forEachLine(page) { line, paint, x0, top, lineH, _ ->
            if (target == null && y < top + lineH) {
                target = line; targetPaint = paint; targetX0 = x0
            }
            lastLine = line; lastPaint = paint; lastX0 = x0
        }
        val line = target ?: lastLine ?: return null
        val paint = targetPaint ?: lastPaint ?: return null
        val x0 = if (target != null) targetX0 else lastX0
        val rel = (x - x0).coerceAtLeast(0f)
        var idx = 0
        for (i in 1..line.text.length) {
            if (paint.measureText(line.text, 0, i) > rel) {
                idx = i - 1
                break
            }
            idx = i
        }
        return (line.startChar + idx).coerceIn(line.startChar, maxOf(line.startChar, line.endChar - 1))
    }

    private fun charRectAt(page: PageData, offset: Int): RectF? {
        val off = offset.coerceIn(page.startChar, maxOf(page.startChar, page.endChar - 1))
        var found: RectF? = null
        var fallback: RectF? = null
        forEachLine(page) { line, paint, x0, top, lineH, _ ->
            if (found == null) {
                if (off >= line.startChar && off < line.endChar && line.text.isNotEmpty()) {
                    val local = (off - line.startChar).coerceIn(0, line.text.length - 1)
                    val prefix = paint.measureText(line.text, 0, local)
                    val cw = paint.measureText(line.text, local, local + 1)
                        .coerceAtLeast(paint.textSize * 0.35f)
                    found = RectF(x0 + prefix, top, x0 + prefix + cw, top + lineH)
                } else {
                    val endW = paint.measureText(line.text)
                    fallback = RectF(x0 + endW, top, x0 + endW + paint.textSize * 0.35f, top + lineH)
                }
            }
        }
        return found ?: fallback
    }

    /** 选区在 View 坐标系内的外接矩形（供浮层锚定，选区在文字上方/下方） */
    fun selectionBounds(range: IntRange?): RectF? {
        val r = range ?: return null
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ch = flowChapters.firstOrNull { it.chapterIdx == selectionChapterIdx } ?: visibleChapter() ?: return null
            val a = charRectFlow(ch, r.first) ?: return null
            val b = charRectFlow(ch, r.last) ?: a
            val vis = scrollPos + edgePull
            return RectF(
                minOf(a.left, b.left),
                minOf(a.top, b.top) - vis,
                maxOf(a.right, b.right),
                maxOf(a.bottom, b.bottom) - vis,
            )
        }
        val page = currentPage() ?: return null
        val a = charRectAt(page, r.first) ?: return null
        val b = charRectAt(page, r.last) ?: a
        tmpRect.set(
            minOf(a.left, b.left),
            minOf(a.top, b.top),
            maxOf(a.right, b.right),
            maxOf(a.bottom, b.bottom),
        )
        return RectF(tmpRect)
    }

    // ---------- 翻页核心 ----------

    private var animFrom: Int = -1
    private var animTo: Int = -1
    private var animFraction = 0f
    private var dragMode: PageFlipMode? = null
    private var boundaryDir = 1
    private var animating = false
    private var currentAnim: ValueAnimator? = null
    private var pendingTapDir = 0

    private val tapInterpolator = PathInterpolator(0.215f, 0.61f, 0.355f, 1f)
    private val backInterpolator = PathInterpolator(0.25f, 0.1f, 0.25f, 1f)

    private fun endTransition() {
        currentAnim?.cancel()
        currentAnim = null
        animating = false
        animFrom = -1
        animTo = -1
        animFraction = 0f
        dragMode = null
    }

    fun flipForward(tap: Boolean) {
        requestFlip(1)
    }

    fun flipBackward(tap: Boolean) {
        requestFlip(-1)
    }

    private fun scrollStep(): Float =
        ((height - insetTopPx - insetBottomPx).coerceAtLeast(1) * 0.88f)

    private fun requestFlip(dir: Int) {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            if (flowChapters.isEmpty()) return
            if (animating) {
                pendingTapDir = dir
                return
            }
            val max = maxScroll()
            if (dir > 0) {
                if (scrollPos >= max - 2f) {
                    val lastIdx = flowChapters.lastOrNull()?.chapterIdx ?: -1
                    if (lastIdx + 1 < totalChapters) listener?.onRequestNextChapter()
                    return
                }
                smoothScrollToPos((scrollPos + scrollStep()).coerceAtMost(max))
            } else {
                if (scrollPos <= 2f) {
                    val firstIdx = flowChapters.firstOrNull()?.chapterIdx ?: -1
                    if (firstIdx > 0) listener?.onRequestPrevChapter()
                    return
                }
                smoothScrollToPos((scrollPos - scrollStep()).coerceAtLeast(0f))
            }
            return
        }
        if (pages.isEmpty()) return
        if (animating) {
            pendingTapDir = dir
            return
        }
        val target = pageIdx + dir
        if (target >= pages.size) {
            listener?.onRequestNextChapter()
            return
        }
        if (target < 0) {
            listener?.onRequestPrevChapter()
            return
        }
        startAnimateTo(target, tap = true)
    }

    // ---------- 连续滚动核心（拖动跟手 / OverScroller 惯性 / 越界阻尼跨章） ----------

    /** 点按两侧 / 自动阅读：平滑滚动约一屏（上下滚动模式的「翻页」） */
    private fun smoothScrollToPos(to: Float) {
        val from = scrollPos + edgePull
        edgePull = 0f
        stopFlingOnly()
        animating = true
        val anim = ValueAnimator.ofFloat(from, to).apply {
            duration = if (config.pageFlip == PageFlipMode.NONE) 1L else 260L
            interpolator = tapInterpolator
            addUpdateListener {
                scrollPos = (it.animatedValue as Float).coerceIn(0f, maxScroll())
                syncVisibleChapter()
                invalidate()
                checkPrefetch()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (currentAnim !== animation) return
                    currentAnim = null
                    animating = false
                    scrollPos = to.coerceIn(0f, maxScroll())
                    edgePull = 0f
                    syncVisibleChapter()
                    invalidate()
                    listener?.onSettledPage(currentPageIndex())
                    schedulePrefetch()
                    checkPrefetch()
                    val queued = pendingTapDir
                    pendingTapDir = 0
                    if (queued != 0) requestFlip(queued)
                }
            })
        }
        currentAnim = anim
        anim.start()
    }

    private fun stopFlingOnly() {
        removeCallbacks(scrollTicker)
        scrollScroller?.abortAnimation()
        scrollFlinging = false
        val sa = scrollAnim
        scrollAnim = null
        sa?.cancel()
    }

    private fun applyScrollDrag(delta: Float) {
        if (flowChapters.isEmpty() || delta == 0f) return
        val max = maxScroll()
        val target = scrollPos + delta
        val maxPull = edgeMaxPx()
        if (target < 0f) {
            val beyond = -target
            scrollPos = 0f
            edgePull = (edgePull - beyond * 0.38f).coerceAtLeast(-maxPull)
        } else if (target > max) {
            val beyond = target - max
            scrollPos = max
            edgePull = (edgePull + beyond * 0.38f).coerceAtMost(maxPull)
        } else {
            scrollPos = target
            edgePull *= 0.55f
            if (abs(edgePull) < 0.5f) edgePull = 0f
        }
        syncVisibleChapter()
        invalidate()
        checkPrefetch()
    }

    private fun finishScrollDrag(up: Boolean, scrollVel: Float) {
        val td = density
        val edge = edgePull
        if (abs(edge) > 0.5f) {
            val thresh = 34f * td
            val nearThresh = 14f * td
            val vThresh = 420f * td
            // 仅靠速度不足以跨章：必须先产生明显越界位移，避免章节开头轻微快滑就误跳章
            if (up && edge < 0f && (edge < -thresh || (edge < -nearThresh && scrollVel < -vThresh))) {
                stopFlingOnly()
                edgePull = 0f
                invalidate()
                listener?.onRequestPrevChapter()
                return
            }
            if (up && edge > 0f && (edge > thresh || (edge > nearThresh && scrollVel > vThresh))) {
                stopFlingOnly()
                edgePull = 0f
                invalidate()
                listener?.onRequestNextChapter()
                return
            }
            springBackScrollEdge()
            return
        }
        if (up && abs(scrollVel) > 40f * td) {
            startScrollFling(scrollVel)
        } else {
            settleVertical()
        }
    }

    private fun startScrollFling(velocity: Float) {
        val max = maxScroll().toInt()
        if (max <= 0) { settleVertical(); return }
        val sc = scrollScroller ?: OverScroller(context).also { scrollScroller = it }
        sc.fling(0, scrollPos.toInt(), 0, velocity.toInt(), 0, 0, 0, max, 0, edgeMaxPx().toInt())
        flingPeakTop = 0f
        flingPeakBottom = 0f
        scrollFlinging = true
        removeCallbacks(scrollTicker)
        postOnAnimation(scrollTicker)
    }

    /** 自驱帧循环：不依赖父容器是否触发 computeScroll，保证惯性帧稳定 */
    private val scrollTicker = object : Runnable {
        override fun run() {
            if (!scrollFlinging) return
            val sc = scrollScroller ?: return
            if (sc.computeScrollOffset()) {
                val y = sc.currY.toFloat()
                val max = maxScroll()
                when {
                    y < 0f -> {
                        flingPeakTop = maxOf(flingPeakTop, -y)
                        scrollPos = 0f
                        edgePull = y.coerceAtLeast(-edgeMaxPx() * 1.6f)
                    }
                    y > max -> {
                        flingPeakBottom = maxOf(flingPeakBottom, y - max)
                        scrollPos = max
                        edgePull = (y - max).coerceAtMost(edgeMaxPx() * 1.6f)
                    }
                    else -> {
                        scrollPos = y
                        edgePull = 0f
                    }
                }
                syncVisibleChapter()
                checkPrefetch()
                invalidate()
                if (!sc.isFinished) {
                    postOnAnimation(this)
                } else {
                    onScrollFlingEnd()
                }
            } else {
                onScrollFlingEnd()
            }
        }
    }

    private fun onScrollFlingEnd() {
        if (!scrollFlinging) return
        scrollFlinging = false
        val td = density
        val max = maxScroll()
        if (flingPeakBottom > 42f * td) {
            edgePull = 0f
            scrollPos = max
            syncVisibleChapter()
            invalidate()
            listener?.onRequestNextChapter()
            return
        }
        if (flingPeakTop > 42f * td) {
            edgePull = 0f
            scrollPos = 0f
            syncVisibleChapter()
            invalidate()
            listener?.onRequestPrevChapter()
            return
        }
        if (edgePull != 0f) {
            springBackScrollEdge()
        } else {
            scrollPos = scrollPos.coerceIn(0f, max)
            settleVertical()
        }
    }

    private fun springBackScrollEdge() {
        if (edgePull == 0f) { settleVertical(); return }
        val old = scrollAnim
        scrollAnim = null
        old?.cancel()
        val anim = ValueAnimator.ofFloat(edgePull, 0f).apply {
            duration = 180L
            interpolator = backInterpolator
            addUpdateListener {
                edgePull = it.animatedValue as Float
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (scrollAnim !== animation) return
                    scrollAnim = null
                    edgePull = 0f
                    invalidate()
                    settleVertical()
                }
            })
        }
        scrollAnim = anim
        anim.start()
    }

    private fun settleVertical() {
        if (config.pageFlip != PageFlipMode.SCROLL) return
        syncVisibleChapter()
        invalidate()
        listener?.onSettledPage(currentPageIndex())
        checkPrefetch()
        schedulePrefetch()
    }

    private fun startAnimateTo(target: Int, tap: Boolean) {
        if (target !in pages.indices || target == pageIdx) return
        animFrom = pageIdx
        animTo = target
        dragMode = config.pageFlip
        animating = true
        val startFrac = animFraction.coerceIn(0f, 1f).let { if (it >= 1f) 0f else it }
        animFraction = startFrac
        val mode = config.pageFlip
        val duration = when {
            mode == PageFlipMode.NONE -> 1L
            !tap -> (140f + 140f * (1f - startFrac)).toLong().coerceIn(130L, 280L)
            else -> 240L
        }
        val anim = ValueAnimator.ofFloat(startFrac, 1f).apply {
            this.duration = duration
            interpolator = tapInterpolator
            addUpdateListener {
                animFraction = it.animatedValue as Float
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (currentAnim !== animation) return
                    currentAnim = null
                    animating = false
                    pageIdx = animTo
                    animFrom = -1
                    animTo = -1
                    animFraction = 0f
                    dragMode = null
                    invalidate()
                    listener?.onSettledPage(pageIdx)
                    schedulePrefetch()
                    val queued = pendingTapDir
                    pendingTapDir = 0
                    if (queued != 0) requestFlip(queued)
                }
            })
        }
        currentAnim = anim
        anim.start()
    }

    /** 取消翻页：回弹到当前页 */
    private fun animateBack() {
        if (animFraction <= 0f) {
            endTransition()
            invalidate()
            return
        }
        animating = true
        val anim = ValueAnimator.ofFloat(animFraction, 0f).apply {
            duration = 160L
            interpolator = backInterpolator
            addUpdateListener {
                animFraction = it.animatedValue as Float
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (currentAnim !== animation) return
                    currentAnim = null
                    animating = false
                    animFrom = -1
                    animTo = -1
                    animFraction = 0f
                    dragMode = null
                    invalidate()
                }
            })
        }
        currentAnim = anim
        anim.start()
    }

    // ---------- 触摸状态机 ----------

    private var downX = 0f
    private var downY = 0f
    private var downTime = 0L
    private var touchMode = TOUCH_NORMAL
    private var pointerDown = false
    private var longFired = false
    private var dragForward = true
    private var dragFraction = 0f
    private var boundaryPull = 0f
    private var pendingTarget = -1
    private var activeHandle = 0
    private var velocityTracker: VelocityTracker? = null
    private val touchSlop by lazy { ViewConfiguration.get(context).scaledTouchSlop }
    private val longPressTimeout = ViewConfiguration.getLongPressTimeout().toLong()

    private val longPressRunnable = Runnable {
        if (touchMode != TOUCH_NORMAL || !pointerDown || longFired) return@Runnable
        val off = charOffsetAt(downX, downY) ?: return@Runnable
        longFired = true
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        listener?.onLongPress(off)
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (velocityTracker == null && event.actionMasked != MotionEvent.ACTION_UP) {
            velocityTracker = VelocityTracker.obtain()
        }
        velocityTracker?.addMovement(event)
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = event.x; downY = event.y; downTime = event.eventTime
                pointerDown = true
                longFired = false
                dragFraction = 0f
                boundaryPull = 0f
                pendingTarget = -1
                // 上下滚动模式：触摸立即刹停惯性/平滑动效，跟手接管
                if (config.pageFlip == PageFlipMode.SCROLL && (scrollFlinging || scrollAnim != null || animating)) {
                    stopScrollMotion()
                }
                // 1) 优先命中选区手柄
                if (!animating && selectionRange != null) {
                    val hit = hitSelectionHandle(event.x, event.y)
                    if (hit != 0) {
                        activeHandle = hit
                        touchMode = TOUCH_HANDLE
                        parent?.requestDisallowInterceptTouchEvent(true)
                        return true
                    }
                }
                // 动画进行中仍允许轻点：UP 时进入连点排队，而不是吞掉事件
                touchMode = TOUCH_NORMAL
                if (!animating) handler.postDelayed(longPressRunnable, longPressTimeout)
            }

            MotionEvent.ACTION_MOVE -> {
                if (touchMode == TOUCH_HANDLE) {
                    updateHandleDrag(event.x, event.y)
                    return true
                }
                if (config.pageFlip == PageFlipMode.SCROLL) {
                    when (touchMode) {
                        TOUCH_SCROLL -> {
                            val delta = dragLastY - event.y
                            dragLastY = event.y
                            applyScrollDrag(delta)
                        }
                        TOUCH_IGNORE -> {}
                        else -> {
                            val dx = event.x - downX
                            val dy = event.y - downY
                            if (abs(dy) > touchSlop && abs(dy) >= abs(dx)) {
                                handler.removeCallbacks(longPressRunnable)
                                touchMode = TOUCH_SCROLL
                                dragLastY = event.y
                                if (selectionRange != null) {
                                    selectionRange = null
                                    selectionChapterIdx = -1
                                    listener?.onSelectionDismissed()
                                }
                                parent?.requestDisallowInterceptTouchEvent(true)
                            } else if (abs(dx) > touchSlop && abs(dx) > abs(dy)) {
                                touchMode = TOUCH_IGNORE
                            }
                        }
                    }
                    return true
                }
                if (animating) {
                    if (hypot(event.x - downX, event.y - downY) > touchSlop) touchMode = TOUCH_IGNORE
                    return true
                }
                if (touchMode == TOUCH_IGNORE) return true
                val dx = event.x - downX
                val dy = event.y - downY
                if (touchMode == TOUCH_NORMAL) {
                    if (abs(dx) > touchSlop || abs(dy) > touchSlop) {
                        handler.removeCallbacks(longPressRunnable)
                        val verticalMode = config.pageFlip == PageFlipMode.SCROLL
                        val lockAxis = when {
                            verticalMode -> abs(dy) >= abs(dx)
                            else -> abs(dx) > abs(dy) * 1.15f
                        }
                        if (!lockAxis) {
                            // 非翻页方向的滑动直接忽略，避免误翻页/半页卡住
                            touchMode = TOUCH_IGNORE
                            return true
                        }
                        touchMode = TOUCH_DRAG
                        parent?.requestDisallowInterceptTouchEvent(true)
                    } else {
                        return true
                    }
                }
                if (touchMode == TOUCH_DRAG) updateDrag(event.x - downX, event.y - downY)
            }

            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                handler.removeCallbacks(longPressRunnable)
                pointerDown = false
                val mode = touchMode
                touchMode = TOUCH_NORMAL
                activeHandle = 0
                when (mode) {
                    TOUCH_HANDLE -> {
                        dragFraction = 0f
                    }
                    TOUCH_SCROLL -> {
                        var sv = 0f
                        velocityTracker?.let {
                            it.computeCurrentVelocity(1000)
                            sv = -it.yVelocity
                        }
                        finishScrollDrag(event.actionMasked == MotionEvent.ACTION_UP, sv)
                        resetDragState()
                    }
                    TOUCH_DRAG -> finishDrag(event)
                    TOUCH_NORMAL -> {
                        if (event.actionMasked == MotionEvent.ACTION_UP && !longFired) {
                            val dt = event.eventTime - downTime
                            val moved = hypot(event.x - downX, event.y - downY)
                            if (dt < 450L && moved < touchSlop * 1.5f) {
                                handleTap(event.x, event.y)
                            }
                        }
                        resetDragState()
                    }
                    else -> resetDragState()
                }
                velocityTracker?.recycle()
                velocityTracker = null
                if (event.actionMasked == MotionEvent.ACTION_CANCEL && animating) {
                    // 动画中收到 cancel 不做处理
                }
            }
        }
        return true
    }

    private fun resetDragState() {
        pendingTarget = -1
        dragFraction = 0f
        boundaryPull = 0f
        if (!animating) {
            animFrom = -1
            animTo = -1
            animFraction = 0f
        }
    }

    /** 单击：UP 立即判定，不等待 GestureDetector 的双击超时 */
    private fun handleTap(x: Float, y: Float) {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            if (flowChapters.isEmpty()) return
        } else if (pages.isEmpty()) return
        val w = width.toFloat().coerceAtLeast(1f)
        val leftEdge = w * 0.30f
        val rightEdge = w * 0.70f
        val dir = when {
            x < leftEdge -> if (tapLeftForward) 1 else -1
            x > rightEdge -> if (tapLeftForward) -1 else 1
            else -> 0
        }
        if (dir == 0) {
            if (!animating) listener?.onCenterTap()
        } else {
            if (selectionRange != null) {
                selectionRange = null
                selectionChapterIdx = -1
                listener?.onSelectionDismissed()
            }
            requestFlip(dir)
        }
    }

    private fun updateDrag(dx: Float, dy: Float) {
        val vertical = config.pageFlip == PageFlipMode.SCROLL
        val signed = if (vertical) -dy else -dx   // 正 = 前进方向
        val span = (if (vertical) height else width).toFloat().coerceAtLeast(1f)
        val dir = if (signed >= 0f) 1 else -1
        val raw = abs(signed)
        val frac = (raw / span).coerceIn(0f, 1f)
        val target = pageIdx + dir
        dragForward = dir > 0
        if (target in pages.indices) {
            boundaryPull = 0f
            pendingTarget = target
            dragFraction = frac
            dragMode = config.pageFlip
            if (frac <= 0.001f) {
                animFrom = -1; animTo = -1; animFraction = 0f
            } else {
                animFrom = pageIdx; animTo = target; animFraction = frac
            }
        } else {
            // 章节边界：橡皮筋阻尼（最多拖动 18dp 的视觉位移）
            pendingTarget = -1
            boundaryDir = dir
            dragFraction = 0f
            boundaryPull = frac
            dragMode = config.pageFlip
            animFrom = pageIdx
            animTo = pageIdx
            animFraction = frac
        }
        invalidate()
    }

    private fun finishDrag(event: MotionEvent) {
        val td = resources.displayMetrics.density
        var velocity = 0f
        velocityTracker?.let {
            it.computeCurrentVelocity(1000)
            val vertical = config.pageFlip == PageFlipMode.SCROLL
            velocity = if (vertical) -it.yVelocity else -it.xVelocity  // 正 = 前进
        }
        val flingThreshold = 350f * td
        val up = event.actionMasked == MotionEvent.ACTION_UP

        if (pendingTarget in pages.indices) {
            val dir = if (animTo > pageIdx) 1 else -1
            val towardVelocity = velocity * dir
            val awayVelocity = -towardVelocity
            val commit = dragFraction > 0.25f || (up && awayVelocity < -flingThreshold)
            if (commit) {
                dragFraction = 0f
                boundaryPull = 0f
                startAnimateTo(pendingTarget, tap = false)
            } else {
                animateBack()
            }
        } else {
            // 边界：超过 18% 或朝边界方向甩动则跨章
            val dir = boundaryDir
            val vToward = velocity * dir
            val commit = boundaryPull > 0.18f || (up && vToward > flingThreshold)
            boundaryPull = 0f
            if (commit) {
                endTransition()
                invalidate()
                if (dir > 0) listener?.onRequestNextChapter() else listener?.onRequestPrevChapter()
            } else {
                animateBoundaryBack()
            }
        }
    }

    private fun animateBoundaryBack() {
        if (animFraction <= 0f) {
            endTransition(); invalidate(); return
        }
        animating = true
        val anim = ValueAnimator.ofFloat(animFraction, 0f).apply {
            duration = 180L
            interpolator = backInterpolator
            addUpdateListener {
                animFraction = it.animatedValue as Float
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    if (currentAnim !== animation) return
                    currentAnim = null
                    animating = false
                    animFrom = -1; animTo = -1; animFraction = 0f
                    invalidate()
                }
            })
        }
        currentAnim = anim
        anim.start()
    }

    // ---------- 选区手柄 ----------

    private fun handleAnchors(): Pair<RectF?, RectF?> {
        val r = selectionRange ?: return null to null
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val ch = flowChapters.firstOrNull { it.chapterIdx == selectionChapterIdx } ?: visibleChapter() ?: return null to null
            val vis = scrollPos + edgePull
            val a = charRectFlow(ch, r.first)?.also { it.offset(0f, -vis) }
            val b = charRectFlow(ch, r.last)?.also { it.offset(0f, -vis) }
            return a to b
        }
        val page = currentPage() ?: return null to null
        val a = charRectAt(page, r.first)
        val b = charRectAt(page, r.last)
        return a to b
    }

    private fun hitSelectionHandle(x: Float, y: Float): Int {
        val (a, b) = handleAnchors()
        val td = density
        val stem = 14f * td
        val radius = 6f * td
        fun hit(rect: RectF?, xPos: Float): Boolean {
            if (rect == null) return false
            val cy = rect.bottom + stem
            // 手柄圆点 + 竖线附近均可命中（扩大 16dp 触摸容错）
            val dx = x - xPos
            val dy = y - cy
            if (dx * dx + dy * dy <= (radius + 18f * td) * (radius + 18f * td)) return true
            return abs(dx) <= 16f * td && y >= rect.bottom - 8f * td && y <= cy + radius + 10f * td
        }
        if (a != null && hit(a, a.left)) return 1
        if (b != null && hit(b, b.right)) return 2
        return 0
    }

    private fun updateHandleDrag(x: Float, y: Float) {
        val range = selectionRange ?: return
        val off = charOffsetAt(x, y) ?: return
        val newRange = when (activeHandle) {
            1 -> {
                val s = off.coerceAtMost(range.last)
                s..range.last
            }
            2 -> {
                val e = off.coerceAtLeast(range.first)
                range.first..e
            }
            else -> return
        }
        if (newRange != range) {
            selectionRange = newRange
            invalidate()
            listener?.onSelectionChanged(newRange)
        }
    }

    // ---------- 预渲染 ----------

    private val prefetchRunnable = Runnable {
        if (width <= 0 || height <= 0 || pages.isEmpty()) return@Runnable
        if (config.pageFlip == PageFlipMode.SCROLL) return@Runnable
        val cfgKey = config.configHash(width, height, density)
        for (i in listOf(pageIdx + 1, pageIdx - 1)) {
            val p = pages.getOrNull(i) ?: continue
            pageBitmap(p, width, height, "$chapterIdx:$i:$cfgKey")
        }
    }

    private fun schedulePrefetch() {
        handler.removeCallbacks(prefetchRunnable)
        if (width > 0 && height > 0 && pages.isNotEmpty()) handler.postDelayed(prefetchRunnable, 56L)
    }

    private fun clearBitmapCache() {
        bitmapCache.values.forEach { if (!it.isRecycled) it.recycle() }
        bitmapCache.clear()
    }

    // ---------- 绘制 ----------

    override fun onDraw(canvas: Canvas) {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            drawScroll(canvas, width, height)
            return
        }
        if (animFrom < 0 || (animFraction <= 0f && !animating)) {
            drawView(canvas, width, height, pageIdx)
            drawOverlay(canvas, currentPage())
            return
        }
        if (animFrom == animTo) {
            // 边界阻尼：整页做轻微位移 + 边缘压暗
            drawBoundaryPull(canvas, width, height)
            return
        }
        composeTransition(canvas, width, height)
    }

    // ---------- 上下连续滚动渲染：只画视口内可见行（二分定位），无页间留白 ----------

    private fun drawScroll(canvas: Canvas, w: Int, h: Int) {
        canvas.drawColor(config.theme.bg)
        val vis = scrollPos + edgePull
        if (flowChapters.isEmpty()) {
            footerPaint.textAlign = Paint.Align.CENTER
            canvas.drawText("暂无内容", w / 2f, h / 2f, footerPaint)
            return
        }
        val topLimit = vis
        val bottomLimit = vis + h
        val gap = chapterGapPx()
        canvas.save()
        // 内容只画在安全区内：滚动时正文不会钻到状态栏/手势条下面
        canvas.clipRect(0f, insetTopPx.toFloat(), w.toFloat(), (h - insetBottomPx).toFloat())
        canvas.translate(0f, -vis)
        for (ch in flowChapters) {
            if (ch.topY + ch.height + gap < topLimit) continue
            if (ch.topY > bottomLimit) break
            drawChapterScroll(canvas, ch, topLimit - ch.topY, bottomLimit - ch.topY)
        }
        canvas.restore()

        // 越界阻尼：边缘轻微压暗提示可跨章
        if (edgePull != 0f) {
            val maxPull = edgeMaxPx()
            val frac = (abs(edgePull) / maxPull).coerceIn(0f, 1f)
            boundaryPaint.alpha = (0.22f * frac * 255).toInt().coerceAtMost(boundaryBaseAlpha)
            if (edgePull < 0f) {
                canvas.drawRect(0f, 0f, w.toFloat(), 22f * density * frac + 1f, boundaryPaint)
            } else {
                canvas.drawRect(0f, h - (22f * density * frac + 1f), w.toFloat(), h.toFloat(), boundaryPaint)
            }
            boundaryPaint.alpha = boundaryBaseAlpha
        }
    }

    private fun drawChapterScroll(canvas: Canvas, ch: FlowChapter, localTop: Float, localBottom: Float) {
        val lines = ch.lines
        if (lines.isEmpty()) return
        val start = firstVisibleLineIndex(ch, localTop)
        for (i in start until lines.size) {
            val fl = lines[i]
            if (fl.top > localBottom) break
            canvas.drawText(fl.line.text, fl.x0, ch.topY + fl.baseline, fl.paint)
        }
        drawScrollOverlayForChapter(canvas, ch, start, localBottom)
    }

    private fun drawScrollOverlayForChapter(canvas: Canvas, ch: FlowChapter, start: Int, localBottom: Float) {
        val ranges = ArrayList<Triple<IntRange, Int, Boolean>>()
        if (showAnnotations) {
            val list = annotationsByChapter[ch.chapterIdx]
            if (list != null) {
                for (a in list) {
                    val r = a.startOff until a.endOff
                    if (a.type == "underline") ranges.add(Triple(r, 0xFFFE4844.toInt(), true))
                    else if (a.type == "note") ranges.add(Triple(r, 0x66F5D76E, false))
                    else if (a.type == "bookmark") continue
                    else ranges.add(Triple(r, 0x40FFD54F, false))
                }
            }
        }
        if (ttsRange != null && ch.chapterIdx == ttsChapterIdx) {
            ranges.add(Triple(ttsRange!!, 0x66F5C542, false))
        }
        if (autoReadRange != null && ch.chapterIdx == autoReadChapterIdx) {
            ranges.add(Triple(autoReadRange!!, autoReadMarkColor(), false))
        }
        if (selectionRange != null && ch.chapterIdx == selectionChapterIdx) {
            val selColor = if (config.theme.dark) 0x592493EE else 0x402493EE
            ranges.add(Triple(selectionRange!!, selColor, false))
        }
        val lines = ch.lines
        if (ranges.isNotEmpty()) {
            val td = density
            for (i in start until lines.size) {
                val fl = lines[i]
                if (fl.top > localBottom) break
                val line = fl.line
                val text = line.text
                val paint = fl.paint
                val baseY = ch.topY + fl.baseline
                for ((range, color, underline) in ranges) {
                    val s = maxOf(line.startChar, range.first)
                    val e = minOf(line.endChar, range.last + 1)
                    if (e > s) {
                        val ls = (s - line.startChar).coerceIn(0, text.length)
                        val le = (e - line.startChar).coerceIn(ls, text.length)
                        if (le > ls) {
                            val prefix = paint.measureText(text, 0, ls)
                            val widthW = paint.measureText(text, ls, le)
                            if (underline) {
                                underlinePaint.color = color
                                val uy = baseY + paint.textSize * 0.16f
                                canvas.drawRoundRect(
                                    RectF(fl.x0 + prefix, uy, fl.x0 + prefix + widthW, uy + 2f * td),
                                    1f, 1f, underlinePaint,
                                )
                            } else {
                                markPaint.color = color
                                val topY = baseY - paint.textSize * 0.96f
                                val bottomY = baseY + paint.textSize * 0.24f
                                canvas.drawRoundRect(
                                    RectF(fl.x0 + prefix, topY, fl.x0 + prefix + widthW, bottomY),
                                    3f * td, 3f * td, markPaint,
                                )
                            }
                        }
                    }
                }
            }
        }
        if (selectionRange != null && ch.chapterIdx == selectionChapterIdx) {
            val range = selectionRange!!
            val a = charRectFlow(ch, range.first)
            val b = charRectFlow(ch, range.last)
            a?.let { drawHandle(canvas, it.left, it.bottom) }
            b?.let { drawHandle(canvas, it.right, it.bottom) }
        }
    }

    private fun drawBoundaryPull(canvas: Canvas, w: Int, h: Int) {
        val page = pages.getOrNull(pageIdx)
        val key = "$chapterIdx:$pageIdx:${config.configHash(w, h, density)}"
        val bmp = pageBitmap(page, w, h, key)
        val td = density
        val vertical = config.pageFlip == PageFlipMode.SCROLL
        val ease = 1f - (1f - animFraction.coerceIn(0f, 1f)) * (1f - animFraction.coerceIn(0f, 1f))
        val shift = 18f * td * ease * boundaryDir
        canvas.save()
        if (vertical) canvas.translate(0f, -shift) else canvas.translate(-shift, 0f)
        if (bmp != null) canvas.drawBitmap(bmp, 0f, 0f, null) else drawPageContent(canvas, page, w, h)
        canvas.restore()
        // 拖出侧边缘的压暗提示
        val edgeAlpha = (0.28f * animFraction).coerceIn(0f, 0.28f)
        boundaryPaint.alpha = (edgeAlpha * 255).toInt().coerceAtMost(boundaryBaseAlpha)
        if (vertical) {
            if (boundaryDir > 0) canvas.drawRect(0f, h - 24f * td, w.toFloat(), h.toFloat(), boundaryPaint)
            else canvas.drawRect(0f, 0f, w.toFloat(), 24f * td, boundaryPaint)
        } else {
            if (boundaryDir > 0) canvas.drawRect(w - 24f * td, 0f, w.toFloat(), h.toFloat(), boundaryPaint)
            else canvas.drawRect(0f, 0f, 24f * td, h.toFloat(), boundaryPaint)
        }
    }

    private fun pageBitmap(page: PageData?, w: Int, h: Int, key: String): Bitmap? {
        if (page == null || w <= 0 || h <= 0) return null
        bitmapCache[key]?.let { if (!it.isRecycled) return it }
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        drawPageContent(c, page, w, h)
        bitmapCache[key] = bmp
        return bmp
    }

    private fun drawView(canvas: Canvas, w: Int, h: Int, drawPageIdx: Int) {
        val page = pages.getOrNull(drawPageIdx)
        val key = "$chapterIdx:$drawPageIdx:${config.configHash(w, h, density)}"
        val bmp = pageBitmap(page, w, h, key)
        if (bmp != null) canvas.drawBitmap(bmp, 0f, 0f, null) else drawPageContent(canvas, page, w, h)
    }

    /** 书脊/翻页边缘渐变阴影：在 seam 左侧（或上侧）投下 24dp 渐变 */
    private fun drawSeamShadowH(canvas: Canvas, seamX: Float, h: Int, strength: Int = 0x52) {
        val sw = 24f * density
        if (seamX <= 0f) return
        val left = (seamX - sw).coerceAtLeast(0f)
        if (seamX - left < 1f) return
        seamPaint.shader = LinearGradient(
            left, 0f, seamX, 0f,
            intArrayOf(0x00000000, strength shl 24),
            null, Shader.TileMode.CLAMP,
        )
        canvas.drawRect(left, 0f, seamX, h.toFloat(), seamPaint)
        seamPaint.shader = null
    }

    private fun drawSeamShadowV(canvas: Canvas, seamY: Float, w: Int, strength: Int = 0x52) {
        val sh = 24f * density
        if (seamY <= 0f) return
        val top = (seamY - sh).coerceAtLeast(0f)
        if (seamY - top < 1f) return
        seamPaint.shader = LinearGradient(
            0f, top, 0f, seamY,
            intArrayOf(0x00000000, strength shl 24),
            null, Shader.TileMode.CLAMP,
        )
        canvas.drawRect(0f, top, w.toFloat(), seamY, seamPaint)
        seamPaint.shader = null
    }

    private fun composeTransition(canvas: Canvas, w: Int, h: Int) {
        val from = pages.getOrNull(animFrom)
        val to = pages.getOrNull(animTo)
        val cfgKey = config.configHash(w, h, density)
        val bmpFrom = pageBitmap(from, w, h, "$chapterIdx:$animFrom:$cfgKey")
        val bmpTo = pageBitmap(to, w, h, "$chapterIdx:$animTo:$cfgKey")
        val f = animFraction.coerceIn(0f, 1f)
        val forward = animTo > animFrom
        val mode = dragMode ?: config.pageFlip

        fun drawFrom(offX: Float = 0f, offY: Float = 0f) {
            if (bmpFrom != null) canvas.drawBitmap(bmpFrom, offX, offY, null)
            else {
                canvas.save(); canvas.translate(offX, offY); drawPageContent(canvas, from, w, h); canvas.restore()
            }
        }
        fun drawTo(offX: Float = 0f, offY: Float = 0f) {
            if (bmpTo != null) canvas.drawBitmap(bmpTo, offX, offY, null)
            else {
                canvas.save(); canvas.translate(offX, offY); drawPageContent(canvas, to, w, h); canvas.restore()
            }
        }

        when (mode) {
            PageFlipMode.NONE -> {
                if (f >= 0.5f) drawTo() else drawFrom()
            }
            PageFlipMode.SLIDE -> {
                val spanW = w.toFloat()
                val sign = if (forward) 1f else -1f
                val fromX = -sign * f * spanW
                val toX = sign * (1f - f) * spanW
                drawFrom(fromX, 0f)
                drawTo(toX, 0f)
                // seam 位于两页交界处
                val seamX = if (forward) toX else fromX
                drawSeamShadowH(canvas, seamX, h, 0x40)
            }
            PageFlipMode.SCROLL -> {
                val spanH = h.toFloat()
                val sign = if (forward) 1f else -1f
                val fromY = -sign * f * spanH
                val toY = sign * (1f - f) * spanH
                drawFrom(0f, fromY)
                drawTo(0f, toY)
                val seamY = if (forward) toY else fromY
                drawSeamShadowV(canvas, seamY, w, 0x40)
            }
            PageFlipMode.COVER -> {
                val spanW = w.toFloat()
                if (forward) {
                    drawFrom()
                    val x = spanW * (1f - f)
                    drawSeamShadowH(canvas, x, h, 0x55)
                    drawTo(x, 0f)
                } else {
                    drawTo()
                    val x = spanW * f
                    drawSeamShadowH(canvas, x, h, 0x55)
                    drawFrom(x, 0f)
                }
            }
            null -> drawFrom()
        }
    }

    /** 单页内容绘制（无高亮层，便于位图缓存） */
    fun drawPageContent(canvas: Canvas, page: PageData?, w: Int, h: Int) {
        canvas.drawColor(config.theme.bg)
        if (page == null) {
            footerPaint.textAlign = Paint.Align.CENTER
            canvas.drawText("暂无内容", w / 2f, h / 2f, footerPaint)
            return
        }
        val m = metrics ?: computeMetrics() ?: return
        val td = density
        val margin = config.marginDp * td
        forEachLine(page) { line, paint, x0, _, _, baseline ->
            if (line.isTitle) {
                canvas.drawText(line.text, margin, baseline + (paint.textSize - bodyPaint.textSize), paint)
            } else {
                canvas.drawText(line.text, x0, baseline, paint)
            }
        }

        headerPaint.textAlign = Paint.Align.LEFT
        canvas.drawText(chapterTitle, margin, insetTopPx + margin + headerPaint.textSize + 2, headerPaint)

        val pageIn = (pages.indexOf(page).let { if (it >= 0) it else pageIdx }) + 1
        val percent = if (totalChapters > 0 && pages.isNotEmpty()) {
            ((chapterIdx + pageIn.toFloat() / pages.size) / totalChapters * 100)
        } else 0f
        footerPaint.textAlign = Paint.Align.CENTER
        canvas.drawText(
            String.format("%.1f%% · %d/%d · %d/%d 章", percent, pageIn, pages.size, chapterIdx + 1, totalChapters),
            w / 2f, h - insetBottomPx - margin - 4, footerPaint,
        )
    }

    /** 高亮叠加层：朗读逐字 > 长按选句 > 划线/笔记标注 + 选区手柄 */
    private fun drawOverlay(canvas: Canvas, page: PageData?) {
        if (page == null) return
        val m = metrics ?: return
        val td = density

        val ranges = ArrayList<Triple<IntRange, Int, Boolean>>() // range, color, underline
        if (showAnnotations) {
            for (a in annotations) {
                if (a.endOff <= page.startChar || a.startOff >= page.endChar) continue
                val r = a.startOff until a.endOff
                if (a.type == "underline") ranges.add(Triple(r, 0xFFFE4844.toInt(), true))
                else if (a.type == "note") ranges.add(Triple(r, 0x66F5D76E, false))
                else ranges.add(Triple(r, 0x40FFD54F, false))
            }
        }
        ttsRange?.let { ranges.add(Triple(it, 0x66F5C542, false)) }
        if (autoReadRange != null && autoReadChapterIdx == chapterIdx) {
            ranges.add(Triple(autoReadRange!!, autoReadMarkColor(), false))
        }
        selectionRange?.let {
            val selColor = if (config.theme.dark) 0x592493EE else 0x402493EE
            ranges.add(Triple(it, selColor, false))
        }
        if (ranges.isNotEmpty()) {
            forEachLine(page) { line, paint, x0, _, _, baseline ->
                val text = line.text
                for ((range, color, underline) in ranges) {
                    val s = maxOf(line.startChar, range.first)
                    val e = minOf(line.endChar, range.last + 1)
                    if (e > s) {
                        val ls = (s - line.startChar).coerceIn(0, text.length)
                        val le = (e - line.startChar).coerceIn(ls, text.length)
                        if (le > ls) {
                            val prefix = paint.measureText(text, 0, ls)
                            val widthW = paint.measureText(text, ls, le)
                            if (underline) {
                                underlinePaint.color = color
                                val uy = baseline + paint.textSize * 0.16f
                                canvas.drawRoundRect(
                                    RectF(x0 + prefix, uy, x0 + prefix + widthW, uy + 2f * td),
                                    1f, 1f, underlinePaint,
                                )
                            } else {
                                markPaint.color = color
                                val topY = baseline - paint.textSize * 0.96f
                                val bottomY = baseline + paint.textSize * 0.24f
                                canvas.drawRoundRect(
                                    RectF(x0 + prefix, topY, x0 + prefix + widthW, bottomY),
                                    3f * td, 3f * td, markPaint,
                                )
                            }
                        }
                    }
                }
            }
        }

        // 选区手柄（起点在左、终点在右）
        selectionRange?.let { range ->
            val a = charRectAt(page, range.first)
            val b = charRectAt(page, range.last)
            a?.let { drawHandle(canvas, it.left, it.bottom) }
            b?.let { drawHandle(canvas, it.right, it.bottom) }
        }
    }

    private fun drawHandle(canvas: Canvas, x: Float, bottom: Float) {
        val td = density
        val stem = 13f * td
        val radius = 5f * td
        val cy = bottom + stem
        canvas.drawLine(x, bottom - 2f * td, x, cy, handleStemPaint)
        canvas.drawCircle(x, cy, radius, handleDotPaint)
        // 白色细描边，避免浅色主题下看不清
        handleStemPaint.color = 0xFFFFFFFF.toInt()
        handleStemPaint.strokeWidth = 1f * td
        canvas.drawCircle(x, cy, radius + 1.5f * td, handleStemPaint)
        handleStemPaint.color = 0xFF2493EE.toInt()
        handleStemPaint.strokeWidth = 2f * td
        handleDotPaint.color = 0xFF2493EE.toInt()
        canvas.drawCircle(x, cy, radius, handleDotPaint)
    }

    override fun onDetachedFromWindow() {
        super.onDetachedFromWindow()
        handler.removeCallbacks(prefetchRunnable)
        handler.removeCallbacks(longPressRunnable)
        currentAnim?.cancel()
        stopScrollMotion()
        removeCallbacks(scrollTicker)
        clearBitmapCache()
    }

    companion object {
        private const val TOUCH_NORMAL = 0
        private const val TOUCH_DRAG = 1
        private const val TOUCH_HANDLE = 2
        private const val TOUCH_IGNORE = 3
        private const val TOUCH_SCROLL = 4
    }
}
