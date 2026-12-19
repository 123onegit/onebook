package com.onebook.reader.reader

import android.Manifest
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Paint
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.CheckBox
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.bottomsheet.BottomSheetDialog
import com.google.android.material.button.MaterialButton
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.content.BookContentProvider
import com.onebook.reader.content.ChapterState
import com.onebook.reader.content.LocalContentProvider
import com.onebook.reader.data.AnnotationEntity
import com.onebook.reader.data.BookEntity
import com.onebook.reader.data.BookSourceBindingEntity
import com.onebook.reader.data.ChapterEntity
import com.onebook.reader.data.Prefs
import com.onebook.reader.data.ProgressEntity
import com.onebook.reader.plugin.PluginManager
import com.onebook.reader.reader.PageSplitter.PageData
import com.onebook.reader.reader.ReaderView.Listener
import com.onebook.reader.tts.TtsSettingsActivity
import com.onebook.reader.tts.TtsState
import com.onebook.reader.ui.common.BookDownloadDialog
import com.onebook.reader.ui.common.Ui
import com.onebook.reader.source.SourceRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 阅读器编排层（设计 §4 / §9）：
 * 三层界面（内容层 ReaderView / 工具层上下栏 / 弹层目录+设置）、章节加载、
 * charOffset 锚定重排、进度持久化、长按选句（复制/划线/想法/从这句读/分享）与情感化朗读闭环。
 */
class ReaderFragment : Fragment(), Listener {

    private val bookId: String get() = requireArguments().getString(ARG_BOOK_ID)!!
    private val app get() = requireActivity().application as App
    private val db get() = app.db
    private val prefs get() = app.prefs

    private var provider: BookContentProvider? = null
    private var book: BookEntity? = null

    private var config = ReaderConfig(22, 1.8f, 0.6f, 24, ReaderTheme.WHITE, PageFlipMode.SCROLL)
    /** 进入夜间前记住的日间主题，切回日间时原样恢复（默认白） */
    private var lastDayTheme: ReaderTheme = ReaderTheme.WHITE
    private var toc: List<ChapterEntity> = emptyList()
    private var chapterIdx = 0
    private var currentText: String = ""
    private var currentPages: List<PageData> = emptyList()
    private var loadJob: Job? = null
    private var saveJob: Job? = null

    private var pendingTtsStart = false
    private var pendingTtsFrom = 0
    private var lastNotice: String? = null
    private var selection: IntRange? = null
    private var selectionPopup: View? = null

    /** 自动阅读：逐段向下滚动并整段高亮（每次 1 段），任意手动翻页/切章后重新计时 */
    private var autoReading = false
    private val autoReadTick = object : Runnable {
        override fun run() {
            if (!autoReading || !isAdded) return
            val advanced = advanceAutoReadStep()
            if (!autoReading) return
            updateAutoReadProgress()
            if (advanced) readerView.postDelayed(this, autoReadIntervalMs())
        }
    }
    private var pendingAutoRead = false
    private var autoSpeedHint: TextView? = null

    /** 自动阅读推进一步：上下滚动模式按段滚动+整段高亮；翻页模式翻一页并高亮顶部整段 */
    private fun advanceAutoReadStep(): Boolean {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            if (readerView.advanceAutoReadParagraph()) return true
            val lastVisible = readerView.visibleChapterIdx()
            if (lastVisible + 1 < toc.size) {
                pendingAutoRead = true
                loadChapter(lastVisible + 1)
                return false
            }
            setAutoRead(false)
            snack("已读到最后一章，自动阅读已停止")
            return false
        }
        if (!readerView.isAtLastPage()) {
            readerView.flipForward(tap = false)
            readerView.highlightCurrentParagraph()
            return true
        }
        if (chapterIdx + 1 < toc.size) {
            pendingAutoRead = true
            loadChapter(chapterIdx + 1)
            return false
        }
        setAutoRead(false)
        snack("已读到最后一章，自动阅读已停止")
        return false
    }

    /** 已加载章节缓存：连续滚动跨章时同步正文/页码，也供相邻章节预加载复用 */
    private val chapterCache = LinkedHashMap<Int, Pair<String, List<PageData>>>()
    private val adjacentJobs = HashMap<Int, Job>()

    /** 底部面板：null=工具栏，auto=自动阅读面板，light=亮度与背景面板 */
    private var activePanel: String? = null
    private lateinit var bottomPanelHost: FrameLayout
    private var insetBottomPx = 0

    /** 自动阅读间隔：1× 基线 6 秒/段，0.25× 最慢 24 秒，3× 最快 2 秒 */
    private fun autoReadIntervalMs(): Long =
        (6000f / prefs.autoReadRate.coerceIn(Prefs.RATE_MIN, Prefs.RATE_MAX)).toLong().coerceAtLeast(300L)

    private fun setAutoRead(on: Boolean) {
        autoReading = on
        prefs.autoRead = on
        readerView.removeCallbacks(autoReadTick)
        if (on) {
            readerView.highlightCurrentParagraph()
            readerView.postDelayed(autoReadTick, autoReadIntervalMs())
        } else {
            readerView.clearAutoReadHighlight()
        }
        syncAutoReadButton()
        updateAutoReadProgress()
    }

    /** 自动阅读实时进度：悬浮胶囊显示已读百分比与章节，面板内同步当前进度 */
    private fun updateAutoReadProgress() {
        if (!::autoReadIndicator.isInitialized) return
        autoReadIndicator.isVisible = autoReading
        if (autoReading) {
            val t = config.theme
            val chapters = toc.size.coerceAtLeast(1)
            autoReadIndicator.setTextColor(t.text)
            autoReadIndicator.background = Ui.pill(
                requireContext(), if (t.dark) 0xFF2E2E2E.toInt() else 0xFFFFFFFF.toInt(), 20
            )
            autoReadIndicator.text = "自动阅读中 · 已读 ${overallPct()}% · 第 ${chapterIdx + 1}/$chapters 章"
            positionAutoReadIndicator()
            autoSpeedHint?.text = "自动逐段向下滚动 · 当前已读 ${overallPct()}% · 第 ${chapterIdx + 1}/$chapters 章"
        }
    }

    private fun positionAutoReadIndicator() {
        if (!::autoReadIndicator.isInitialized || !autoReadIndicator.isVisible) return
        val lp = autoReadIndicator.layoutParams as? FrameLayout.LayoutParams ?: return
        val above = if (bottomArea.isVisible && bottomArea.height > 0) bottomArea.height else 0
        lp.bottomMargin = above + Ui.dp(requireContext(), 16)
        autoReadIndicator.layoutParams = lp
    }

    private fun paragraphRangeAt(text: String, offset: Int): IntRange? {
        if (text.isEmpty()) return null
        val off = offset.coerceIn(0, text.length - 1)
        val prev = text.lastIndexOf('\n', off - 1)
        val s = if (prev < 0) 0 else prev + 1
        var e = text.indexOf('\n', off)
        if (e < 0) e = text.length
        if (e <= s) return null
        return s until e
    }

    /** 底部「自动阅读」按钮状态：开启时高亮 + 暂停图标，文案保持「自动阅读」 */
    private fun syncAutoReadButton() {
        if (!::btnAutoRead.isInitialized) return
        tvAutoReadLabel.text = "自动阅读"
        syncBottomBarState()
    }

    /** 底部工具栏选中态：当前展开面板对应项高亮（对标微信读书 mSelectedDrawables），自动阅读进行中图标高亮 */
    private fun syncBottomBarState() {
        if (!::btnAutoRead.isInitialized) return
        val t = config.theme
        val accent = if (t.dark) 0xFF5FA8F5.toInt() else 0xFF0C7FD9.toInt()
        val normal = t.secondary
        tintTool(btnToc, if (activePanel == "toc") accent else normal)
        if (::btnBookmark.isInitialized) tintTool(btnBookmark, normal)
        val autoColor = if (activePanel == "auto" || autoReading) accent else normal
        tintTool(btnAutoRead, autoColor)
        ivAutoRead.setImageResource(if (autoReading) R.drawable.ic_pause else R.drawable.ic_play)
        tintTool(btnTheme, if (activePanel == "light") accent else normal)
        tintTool(btnMoreSettings, normal)
    }

    private fun tintTool(tool: View, color: Int) {
        val g = tool as? ViewGroup ?: return
        for (i in 0 until g.childCount) {
            when (val c = g.getChildAt(i)) {
                is ImageView -> c.setColorFilter(color)
                is TextView -> c.setTextColor(color)
            }
        }
    }

    // ---------- 底部设置面板（对标微信读书 setting table：展开在工具栏上方，点同一项收起） ----------

    private fun togglePanel(kind: String) {
        if (!isAdded) return
        if (activePanel == kind) {
            hidePanel()
        } else {
            showPanel(kind, animate = true)
        }
    }

    private fun showPanel(kind: String, animate: Boolean = true) {
        if (!isAdded || !::bottomPanelHost.isInitialized) return
        activePanel = kind
        autoSpeedHint = null
        bottomPanelHost.animate().cancel()
        bottomPanelHost.removeAllViews()
        val content = when (kind) {
            "auto" -> layoutInflater.inflate(R.layout.panel_auto_read, bottomPanelHost, false).also { bindAutoPanel(it) }
            else -> layoutInflater.inflate(R.layout.panel_reader_light, bottomPanelHost, false).also { bindLightPanel(it) }
        }
        bottomPanelHost.addView(content)
        bottomPanelHost.isVisible = true
        if (animate) {
            bottomPanelHost.alpha = 0f
            bottomPanelHost.translationY = Ui.dp(requireContext(), 16).toFloat()
            bottomPanelHost.animate().alpha(1f).translationY(0f).setDuration(200)
                .setInterpolator(barInterpolator).start()
        } else {
            bottomPanelHost.alpha = 1f
            bottomPanelHost.translationY = 0f
        }
        syncBottomBarState()
        positionOriginalButton()
        positionAutoReadIndicator()
    }

    private fun hidePanel() {
        if (!::bottomPanelHost.isInitialized) return
        val had = activePanel != null
        activePanel = null
        autoSpeedHint = null
        bottomPanelHost.animate().cancel()
        if (!had) return
        bottomPanelHost.animate().alpha(0f).translationY(Ui.dp(requireContext(), 12).toFloat())
            .setDuration(160).setInterpolator(android.view.animation.AccelerateInterpolator(1.6f))
            .withEndAction {
                if (activePanel == null) {
                    bottomPanelHost.isVisible = false
                    bottomPanelHost.removeAllViews()
                    bottomPanelHost.translationY = 0f
                    bottomPanelHost.alpha = 1f
                }
            }.start()
        syncBottomBarState()
        positionOriginalButton()
    }

    private fun hidePanelImmediate() {
        if (!::bottomPanelHost.isInitialized) return
        activePanel = null
        autoSpeedHint = null
        bottomPanelHost.animate().cancel()
        bottomPanelHost.isVisible = false
        bottomPanelHost.removeAllViews()
        bottomPanelHost.alpha = 1f
        bottomPanelHost.translationY = 0f
        syncBottomBarState()
        positionOriginalButton()
    }

    private fun bindAutoPanel(panel: View) {
        val ctx = requireContext()
        val t = config.theme
        val accent = if (t.dark) 0xFF5FA8F5.toInt() else 0xFF0C7FD9.toInt()
        panel.findViewById<View>(R.id.btn_panel_back).apply {
            (this as? ImageView)?.setColorFilter(t.text)
            setOnClickListener { hidePanel() }
        }
        panel.findViewById<TextView>(R.id.tv_panel_title).apply {
            text = "自动阅读"
            setTextColor(t.text)
        }
        val tvSpeed = panel.findViewById<TextView>(R.id.tv_auto_speed_value).apply { setTextColor(accent) }
        val tvHint = panel.findViewById<TextView>(R.id.tv_auto_speed_hint).apply {
            setTextColor(t.secondary)
            text = "自动逐段向下滚动 · 当前已读 ${overallPct()}% · 第 ${chapterIdx + 1}/${toc.size.coerceAtLeast(1)} 章"
        }
        autoSpeedHint = tvHint
        val seek = panel.findViewById<SeekBar>(R.id.seek_auto_speed)
        seek.max = Prefs.RATE_STEPS
        seek.progress = Prefs.rateToStep(prefs.autoReadRate)
        val tint = android.content.res.ColorStateList.valueOf(accent)
        seek.progressTintList = tint
        seek.thumbTintList = tint
        fun syncSpeed(step: Int) { tvSpeed.text = "当前 ${Ui.formatRate(Prefs.stepToRate(step))}" }
        fun applySpeed(step: Int) {
            prefs.autoReadRate = Prefs.stepToRate(step)
            if (autoReading) {
                readerView.removeCallbacks(autoReadTick)
                readerView.postDelayed(autoReadTick, autoReadIntervalMs())
            }
        }
        syncSpeed(seek.progress)
        seek.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                if (fromUser) {
                    syncSpeed(p)
                    if (sb?.isPressed == false) applySpeed(p)
                }
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {
                applySpeed((sb?.progress ?: Prefs.rateToStep(prefs.autoReadRate)).coerceIn(0, Prefs.RATE_STEPS))
            }
        })
        val toggle = panel.findViewById<TextView>(R.id.btn_auto_read_toggle)
        fun syncToggle() {
            if (autoReading) {
                toggle.text = "关闭自动阅读"
                toggle.setTextColor(t.secondary)
                toggle.background = Ui.pill(ctx, if (t.dark) 0xFF2E2E2E.toInt() else 0xFFF0EDE6.toInt(), 22)
            } else {
                toggle.text = "开启自动阅读"
                toggle.setTextColor(0xFFFFFFFF.toInt())
                toggle.background = Ui.pill(ctx, accent, 22)
            }
        }
        syncToggle()
        toggle.setOnClickListener {
            val next = !autoReading
            setAutoRead(next)
            syncToggle()
            updateAutoReadProgress()
            snack(if (next) "自动阅读已开启" else "自动阅读已关闭")
        }
    }

    private fun bindLightPanel(panel: View) {
        val ctx = requireContext()
        val t = config.theme
        val accent = if (t.dark) 0xFF5FA8F5.toInt() else 0xFF0C7FD9.toInt()
        val seek = panel.findViewById<SeekBar>(R.id.seek_reader_brightness)
        val tvPct = panel.findViewById<TextView>(R.id.tv_brightness_value)
        val tvLabel = panel.findViewById<TextView>(R.id.tv_theme_section_label)
        val tvName = panel.findViewById<TextView>(R.id.tv_theme_name)
        val row = panel.findViewById<LinearLayout>(R.id.row_theme_swatches)
        val tvHint = panel.findViewById<TextView>(R.id.tv_light_hint)
        (panel.findViewById<View>(R.id.iv_brightness_icon) as? ImageView)?.setColorFilter(t.secondary)
        listOf(tvPct, tvName, tvHint).forEach { it.setTextColor(t.secondary) }
        tvLabel.setTextColor(t.text)
        tvHint.text = "选择背景主题，夜间自动切换为深色配色"
        seek.max = 100
        seek.progress = prefs.brightness.coerceIn(0, 100)
        val tint = android.content.res.ColorStateList.valueOf(accent)
        seek.progressTintList = tint
        seek.thumbTintList = tint
        tvPct.text = "${seek.progress}%"
        seek.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                val v = p.coerceIn(0, 100)
                tvPct.text = "$v%"
                if (fromUser) {
                    prefs.brightness = v
                    applyBrightness()
                }
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {}
        })
        fun renderSwatches() {
            row.removeAllViews()
            tvName.text = config.theme.label
            val size = Ui.dp(ctx, 38)
            val gap = Ui.dp(ctx, 14)
            for (theme in ReaderTheme.entries) {
                val selected = theme == config.theme
                val tv = TextView(ctx).apply {
                    text = if (selected) "✓" else ""
                    textSize = 15f
                    gravity = Gravity.CENTER
                    includeFontPadding = false
                    setTextColor(if (theme == ReaderTheme.BLACK) 0xFFFFFFFF.toInt() else accent)
                    background = android.graphics.drawable.GradientDrawable().apply {
                        shape = android.graphics.drawable.GradientDrawable.OVAL
                        setColor(theme.bg)
                        setStroke(Ui.dp(ctx, if (selected) 2 else 1), if (selected) accent else 0x33000000)
                    }
                    isClickable = true
                    isFocusable = true
                    contentDescription = "背景主题 ${theme.label}"
                    setOnClickListener {
                        if (!theme.dark) lastDayTheme = theme
                        changeConfig(config.withTheme(theme), reflow = false)
                    }
                }
                val lp = LinearLayout.LayoutParams(size, size).apply { marginEnd = gap }
                row.addView(tv, lp)
            }
        }
        renderSwatches()
    }

    /** 阅读亮度：通过窗口亮度覆盖实现，不改系统全局亮度；离开阅读器恢复跟随系统 */
    private fun applyBrightness() {
        val act = activity ?: return
        val lp = act.window.attributes
        val pct = prefs.brightness.coerceIn(0, 100) / 100f
        lp.screenBrightness = (0.12f + 0.88f * pct).coerceIn(0.01f, 1f)
        act.window.attributes = lp
    }

    /** 书内搜索：在当前章节全文中查找关键词，列出命中并可跳转（charOffset 定位） */
    private fun showSearchDialog() {
        if (!isAdded) return
        if (currentText.isEmpty()) {
            snack("章节尚未加载完成")
            return
        }
        val ctx = requireContext()
        val input = android.widget.EditText(ctx).apply {
            hint = "输入要查找的关键词"
            textSize = 14f
            setSingleLine()
            setPadding(Ui.dp(ctx, 12), Ui.dp(ctx, 10), Ui.dp(ctx, 12), Ui.dp(ctx, 10))
            background = resources.getDrawable(R.drawable.bg_input, null)
        }
        val holder = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(Ui.dp(ctx, 20), Ui.dp(ctx, 4), Ui.dp(ctx, 20), 0)
        }
        holder.addView(input)
        MaterialAlertDialogBuilder(ctx)
            .setTitle("书内搜索 · 本章")
            .setView(holder)
            .setPositiveButton("查找") { _, _ ->
                val kw = input.text.toString().trim()
                if (kw.isEmpty()) {
                    snack("请输入关键词")
                } else {
                    showSearchResults(kw)
                }
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun showSearchResults(keyword: String) {
        val text = currentText
        val hits = ArrayList<Int>()
        var i = text.indexOf(keyword, 0)
        while (i >= 0 && hits.size < 200) {
            hits.add(i)
            i = text.indexOf(keyword, i + keyword.length)
        }
        if (hits.isEmpty()) {
            snack("本章未找到「$keyword」")
            return
        }
        if (!isAdded) return
        val ctx = requireContext()
        val list = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(Ui.dp(ctx, 20), Ui.dp(ctx, 4), Ui.dp(ctx, 20), 0)
        }
        val scroll = android.widget.ScrollView(ctx).apply {
            addView(list)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(ctx, 320)
            )
        }
        hits.take(50).forEach { off ->
            val from = (off - 12).coerceAtLeast(0)
            val snippet = text.substring(from, (off + keyword.length + 18).coerceAtMost(text.length))
                .replace('\n', ' ').trim()
            val pageNo = locatePage(currentPages, off) + 1
            val row = Ui.text(ctx, "第 $pageNo 页  ·  …$snippet…", 13f, 0xFF191919.toInt()).apply {
                setPadding(0, Ui.dp(ctx, 12), 0, Ui.dp(ctx, 12))
                isClickable = true
                setOnClickListener {
                    searchDialog?.dismiss()
                    jumpWithinChapter(off)
                }
            }
            list.addView(row)
        }
        val dlg = MaterialAlertDialogBuilder(ctx)
            .setTitle("「$keyword」本章命中 ${hits.size} 处")
            .setView(scroll)
            .setNegativeButton("关闭", null)
            .create()
        searchDialog = dlg
        dlg.show()
    }

    private var searchDialog: androidx.appcompat.app.AlertDialog? = null

    private lateinit var root: FrameLayout
    private lateinit var readerView: ReaderView
    private lateinit var topBar: View
    private lateinit var bottomArea: View
    private lateinit var ttsPanel: View
    private lateinit var bottomBar: View
    private lateinit var tvBookTitle: TextView
    private lateinit var statusBox: View
    private lateinit var progressStatus: View
    private lateinit var tvStatus: TextView
    private lateinit var btnRetry: MaterialButton
    private lateinit var tvHint: TextView
    private lateinit var btnBack: ImageButton
    private lateinit var btnTocTop: ImageButton
    private lateinit var btnSearchInBook: ImageButton
    private lateinit var btnBookmark: View
    private lateinit var btnDownloadBook: ImageButton
    private lateinit var btnToc: View
    private lateinit var btnSpeak: ImageView
    private lateinit var btnTheme: View
    private lateinit var tvThemeLabel: TextView
    private lateinit var btnAutoRead: View
    private lateinit var ivAutoRead: ImageView
    private lateinit var tvAutoReadLabel: TextView
    private lateinit var btnMoreSettings: View
    private lateinit var btnOriginal: TextView
    private lateinit var tvTtsLabel: TextView
    private lateinit var tvTtsText: TextView
    private lateinit var btnTtsClose: TextView
    private lateinit var btnTtsPrev: TextView
    private lateinit var btnTtsToggle: TextView
    private lateinit var btnTtsNext: TextView
    private lateinit var cbAutoPage: CheckBox
    private lateinit var seekTtsRate: SeekBar
    private lateinit var tvTtsRateValue: TextView
    private lateinit var autoReadIndicator: TextView

    /** 跳转前的位置（原进度），用于底部右上角圆形按钮返回 */
    private data class Origin(val chapterIdx: Int, val charOffset: Int)
    private var originPos: Origin? = null
    private var pendingOrigin: Origin? = null
    private var guardOriginHide = false

    private val barsVisible: Boolean get() = topBar.isVisible

    /** Android 9 及以下保存 TXT 到公共 Download 目录需要写存储权限；Android 10+ 走 MediaStore 无需权限 */
    private val storagePermLauncher = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!isAdded) return@registerForActivityResult
        if (granted) BookDownloadDialog.show(this, bookId) else snack("未授予存储权限，无法保存到本地文件夹")
    }

    override fun onCreateView(
        inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_reader, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        root = view as FrameLayout
        readerView = view.findViewById(R.id.reader_view)
        topBar = view.findViewById(R.id.top_bar)
        bottomArea = view.findViewById(R.id.bottom_area)
        bottomPanelHost = view.findViewById(R.id.bottom_panel_host)
        ttsPanel = view.findViewById(R.id.tts_panel)
        bottomBar = view.findViewById(R.id.bottom_bar)
        tvBookTitle = view.findViewById(R.id.tv_book_title)
        statusBox = view.findViewById(R.id.reader_status_box)
        progressStatus = view.findViewById(R.id.progress_status)
        tvStatus = view.findViewById(R.id.tv_reader_status)
        btnRetry = view.findViewById(R.id.btn_status_retry)
        tvHint = view.findViewById(R.id.tv_reader_hint)
        btnBack = view.findViewById(R.id.btn_back)
        btnTocTop = view.findViewById(R.id.btn_toc_top)
        btnSearchInBook = view.findViewById(R.id.btn_search_in_book)
        btnBookmark = view.findViewById(R.id.btn_bookmark)
        btnDownloadBook = view.findViewById(R.id.btn_download_book)
        btnToc = view.findViewById(R.id.btn_toc)
        btnSpeak = view.findViewById(R.id.btn_speak)
        // 有声朗读改为底部菜单右上角的悬浮按钮：随底部菜单显隐，由 onCenterTap 控制
        btnSpeak.isVisible = false
        btnTheme = view.findViewById(R.id.btn_theme)
        tvThemeLabel = view.findViewById(R.id.tv_theme_label)
        btnAutoRead = view.findViewById(R.id.btn_auto_read)
        ivAutoRead = view.findViewById(R.id.iv_auto_read)
        tvAutoReadLabel = view.findViewById(R.id.tv_auto_read_label)
        btnMoreSettings = view.findViewById(R.id.btn_more_settings)
        btnOriginal = view.findViewById(R.id.btn_original)
        tvTtsLabel = view.findViewById(R.id.tv_tts_label)
        tvTtsText = view.findViewById(R.id.tv_tts_text)
        btnTtsClose = view.findViewById(R.id.btn_tts_close)
        btnTtsPrev = view.findViewById(R.id.btn_tts_prev)
        btnTtsToggle = view.findViewById(R.id.btn_tts_toggle)
        btnTtsNext = view.findViewById(R.id.btn_tts_next)
        cbAutoPage = view.findViewById(R.id.cb_auto_page)
        seekTtsRate = view.findViewById(R.id.seek_tts_rate)
        tvTtsRateValue = view.findViewById(R.id.tv_tts_rate_value)
        seekTtsRate.max = Prefs.RATE_STEPS
        seekTtsRate.progress = Prefs.rateToStep(prefs.ttsRate)
        tvTtsRateValue.text = Ui.formatRate(Prefs.stepToRate(seekTtsRate.progress))
        seekTtsRate.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                if (fromUser) {
                    tvTtsRateValue.text = Ui.formatRate(Prefs.stepToRate(p))
                    if (sb?.isPressed == false) app.ttsManager.setRate(Prefs.stepToRate(p))
                }
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {
                val step = (sb?.progress ?: Prefs.rateToStep(prefs.ttsRate)).coerceIn(0, Prefs.RATE_STEPS)
                tvTtsRateValue.text = Ui.formatRate(Prefs.stepToRate(step))
                app.ttsManager.setRate(Prefs.stepToRate(step))
            }
        })
        autoReadIndicator = view.findViewById(R.id.tv_auto_read_indicator)
        autoReadIndicator.setOnClickListener {
            setAutoRead(false)
            if (activePanel == "auto") showPanel("auto", animate = false)
            snack("自动阅读已关闭")
        }

        config = ReaderConfig.fromPrefs(prefs)
        if (!config.theme.dark) lastDayTheme = config.theme
        readerView.config = config
        readerView.showAnnotations = prefs.showAnnotations
        readerView.tapLeftForward = prefs.tapLeftForward
        readerView.listener = this
        applyChrome()
        applyBrightness()

        ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            insetBottomPx = bars.bottom
            val changed = readerView.setContentInsets(bars.top, bars.bottom)
            topBar.setPadding(0, bars.top, 0, 0)
            bottomArea.setPadding(0, 0, 0, bars.bottom)
            if (changed && toc.isNotEmpty() && readerView.pageCount() > 0) {
                val anchor = readerView.currentCharOffset()
                loadChapter(chapterIdx, anchorOffset = anchor)
            }
            insets
        }
        ViewCompat.requestApplyInsets(root)

        btnBack.setOnClickListener { parentFragmentManager.popBackStack() }
        btnTocTop.setOnClickListener { hidePanelImmediate(); showToc() }
        btnToc.setOnClickListener { hidePanelImmediate(); showToc() }
        btnSpeak.setOnClickListener { toggleSpeakChapter() }
        // 对标微信读书底部工具栏：点击配置项展开/收起同层设置面板（选中态高亮），不再直接切换
        btnTheme.setOnClickListener { togglePanel("light") }
        btnAutoRead.setOnClickListener { togglePanel("auto") }
        btnMoreSettings.setOnClickListener {
            hidePanelImmediate()
            showSettings()
        }
        btnOriginal.setOnClickListener { returnToOrigin() }
        view.findViewById<View>(R.id.btn_search_in_book).setOnClickListener {
            showSearchDialog()
        }
        btnBookmark.setOnClickListener { hidePanelImmediate(); showBookmarks() }
        btnDownloadBook.setOnClickListener { requestBookDownload() }
        btnRetry.setOnClickListener { retryCurrent() }

        btnTtsClose.setOnClickListener { app.ttsManager.stop() }
        btnTtsPrev.setOnClickListener { app.ttsManager.prev() }
        btnTtsNext.setOnClickListener { app.ttsManager.next() }
        btnTtsToggle.setOnClickListener {
            val st = app.ttsManager.state.value
            if (st.active) app.ttsManager.toggle()
        }
        cbAutoPage.setOnCheckedChangeListener { _, checked -> app.ttsManager.setAutoPage(checked) }

        // 首次进入阅读器的轻提示（每本书仅一次）
        val hintKey = "reader_hint_$bookId"
        val sp = requireContext().getSharedPreferences("onebook_ui", Context.MODE_PRIVATE)
        if (!sp.getBoolean(hintKey, false)) {
            tvHint.isVisible = true
            readerView.postDelayed({ if (isAdded) tvHint.isVisible = false }, 2600)
            sp.edit().putBoolean(hintKey, true).apply()
        }

        // 朗读章节结束回调：自动翻页续读
        app.ttsManager.onChapterEnd = chapterEnd@{
            if (!isAdded) return@chapterEnd
            viewLifecycleOwner.lifecycleScope.launch {
                val st = app.ttsManager.state.value
                if (!st.autoPage) {
                    snack("本章已读完，开启「自动翻页」可连续朗读")
                } else if (chapterIdx + 1 < toc.size) {
                    pendingTtsStart = true
                    pendingTtsFrom = 0
                    loadChapter(chapterIdx + 1, ttsFrom = 0)
                } else {
                    snack("已是最后一章")
                }
            }
        }

        viewLifecycleOwner.lifecycleScope.launch {
            viewLifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                launch { app.ttsManager.state.collect { onTtsState(it) } }
            }
        }

        loadInitial()
    }

    override fun onDestroyView() {
        app.ttsManager.onChapterEnd = null
        app.ttsManager.stop()
        autoReading = false
        pendingAutoRead = false
        searchDialog?.dismiss()
        searchDialog = null
        if (::readerView.isInitialized) readerView.removeCallbacks(autoReadTick)
        loadJob?.cancel()
        saveJob?.cancel()
        adjacentJobs.values.forEach { it.cancel() }
        adjacentJobs.clear()
        chapterCache.clear()
        dismissSelectionPopup()
        activity?.let { act ->
            act.window.statusBarColor = ContextCompat.getColor(act, R.color.bg_page)
            act.window.navigationBarColor = ContextCompat.getColor(act, R.color.bg_page)
            val lp = act.window.attributes
            lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            act.window.attributes = lp
            WindowInsetsControllerCompat(act.window, act.window.decorView).apply {
                isAppearanceLightStatusBars = true
                isAppearanceLightNavigationBars = true
            }
        }
        super.onDestroyView()
    }

    // ---------- 外观 ----------

    private fun applyChrome() {
        val t = config.theme
        val act = activity ?: return
        act.window.statusBarColor = t.chrome
        act.window.navigationBarColor = t.chrome
        WindowInsetsControllerCompat(act.window, act.window.decorView).apply {
            isAppearanceLightStatusBars = !t.dark
            isAppearanceLightNavigationBars = !t.dark
        }
        root.setBackgroundColor(t.bg)
        if (!::topBar.isInitialized) return
        topBar.setBackgroundColor(t.chrome)
        bottomArea.setBackgroundColor(t.chrome)
        tvBookTitle.setTextColor(t.text)
        btnBack.setColorFilter(t.text)
        btnTocTop.setColorFilter(t.text)
        btnSearchInBook.setColorFilter(t.text)
        if (::btnDownloadBook.isInitialized) btnDownloadBook.setColorFilter(t.text)

        val ttsAccent = if (t.dark) 0xFF5FA8F5.toInt() else 0xFF0C7FD9.toInt()
        // 悬浮朗读按钮：品牌蓝圆形底 + 白色图标（不随主题变色）
        if (::btnSpeak.isInitialized) btnSpeak.setColorFilter(0xFFFFFFFF.toInt())
        if (::seekTtsRate.isInitialized) {
            val ttsTint = android.content.res.ColorStateList.valueOf(ttsAccent)
            seekTtsRate.progressTintList = ttsTint
            seekTtsRate.thumbTintList = ttsTint
            tvTtsRateValue.setTextColor(ttsAccent)
        }
        // 底部工具层整体为顶部圆角 20dp 的容器：面板与工具栏同底色，无分割线
        val chromeD = Ui.dp(requireContext(), 20).toFloat()
        bottomArea.background = android.graphics.drawable.GradientDrawable().apply {
            setColor(t.chrome)
            cornerRadii = floatArrayOf(chromeD, chromeD, chromeD, chromeD, 0f, 0f, 0f, 0f)
        }
        bottomBar.background = null
        syncAutoReadButton()

        tvTtsLabel.setTextColor(if (t.dark) 0xFF8FC7F5.toInt() else 0xFF4A6C87.toInt())
        tvTtsText.setTextColor(t.text)
        btnTtsClose.setTextColor(t.secondary)
        val chipFill = if (t.dark) 0xFF2E2E2E.toInt() else 0xFFFFFFFF.toInt()
        val chipBg = Ui.pill(requireContext(), chipFill, 18)
        btnTtsPrev.background = chipBg
        btnTtsNext.background = Ui.pill(requireContext(), chipFill, 18)
        btnTtsPrev.setTextColor(t.secondary)
        btnTtsNext.setTextColor(t.secondary)
        cbAutoPage.setTextColor(t.secondary)
        tvStatus.setTextColor(t.secondary)
        if (::tvHint.isInitialized) {
            tvHint.setTextColor(t.secondary)
            tvHint.setBackgroundColor(if (t.dark) 0xFF242424.toInt() else 0xFFFFFFFF.toInt())
        }
        if (::autoReadIndicator.isInitialized && autoReading) updateAutoReadProgress()
    }

    // ---------- 初始化 ----------

    private fun loadInitial() {
        viewLifecycleOwner.lifecycleScope.launch {
            val b = db.bookDao().getById(bookId) ?: run {
                parentFragmentManager.popBackStack(); return@launch
            }
            book = b
            provider = if (b.type == "source") app.sourceProvider else app.localProvider
            tvBookTitle.text = b.title
            btnDownloadBook.isVisible = b.type == "source" &&
                app.plugins.isEnabled(PluginManager.SOURCE) && app.plugins.isEnabled(PluginManager.DOWNLOAD)
            var list = withContext(Dispatchers.IO) { provider?.getToc(bookId) } ?: emptyList()
            // 从书源 JSON 自动上架的书籍导入时未带目录：首次打开按需拉取目录
            if (list.isEmpty() && b.type == "source") {
                showStatus("正在从书源加载目录…", retry = false, loading = true)
                val fetched = withContext(Dispatchers.IO) {
                    runCatching { app.sourceRepo.refreshToc(bookId) }
                }
                list = withContext(Dispatchers.IO) { provider?.getToc(bookId) } ?: emptyList()
                if (list.isEmpty()) {
                    val reason = fetched.exceptionOrNull()?.message
                    val msg = if (reason.isNullOrBlank()) getString(R.string.chapter_empty) else "目录加载失败：$reason"
                    showStatus(msg, retry = true, loading = false)
                    return@launch
                }
            }
            if (list.isEmpty()) {
                showStatus(getString(R.string.chapter_empty), retry = false, loading = false)
                return@launch
            }
            toc = list
            val progress = withContext(Dispatchers.IO) { db.progressDao().get(bookId) }
            val reqUid = arguments?.getString(ARG_CHAPTER_UID)
            val reqOff = arguments?.getInt(ARG_CHAR_OFFSET, -1) ?: -1
            val idx = (if (!reqUid.isNullOrBlank()) toc.indexOfFirst { it.uid == reqUid }
                       else toc.indexOfFirst { it.uid == progress?.chapterUid })
                .let { if (it >= 0) it else 0 }
            chapterIdx = idx
            val startOffset = if (!reqUid.isNullOrBlank() && reqOff >= 0) reqOff else (progress?.charOffset ?: 0)
            loadChapter(idx, anchorOffset = startOffset)
        }
    }

    private fun retryCurrent() {
        if (toc.isEmpty()) {
            loadInitial()
        } else {
            loadChapter(chapterIdx, anchorOffset = readerView.currentCharOffset())
        }
    }

    /** 加载章节并排版；anchorOffset 用于 charOffset 锚定（改设置/回跳后回到同一句话） */
    private fun loadChapter(
        idx: Int,
        anchorOffset: Int = 0,
        anchorLast: Boolean = false,
        ttsFrom: Int? = null,
        chapterFraction: Float? = null,
    ) {
        if (idx !in toc.indices) return
        loadJob?.cancel()
        clearAdjacentState()
        clearSelection()
        // 已有页面时后台静默重排，避免白屏式闪烁；首次加载才显示居中加载圈
        if (readerView.pageCount() == 0) {
            showStatus(getString(R.string.chapter_loading), retry = false, loading = true)
        }
        loadJob = viewLifecycleOwner.lifecycleScope.launch {
            val chapter = toc[idx]
            val state = withContext(Dispatchers.IO) { provider?.getChapter(bookId, chapter.uid) }
                ?: ChapterState.Failed("内容源不可用", false)
            when (state) {
                is ChapterState.Ready -> {
                    val text = LocalContentProvider.composeChapterText(chapter.title, state.text)
                    val m = readerView.computeMetrics()
                    if (m == null) {
                        readerView.post { loadChapter(idx, anchorOffset, anchorLast, ttsFrom) }
                        return@launch
                    }
                    val pages = withContext(Dispatchers.Default) { buildPages(text, idx, m) }
                    val startOffset = when {
                        anchorLast -> -1
                        anchorOffset > 0 -> anchorOffset
                        ttsFrom != null -> ttsFrom
                        else -> 0
                    }
                    val startPage = when {
                        anchorLast -> pages.size - 1
                        chapterFraction != null -> (chapterFraction * pages.size).toInt().coerceIn(0, pages.size - 1)
                        else -> locatePage(pages, startOffset.coerceAtLeast(0))
                    }
                    currentText = text
                    currentPages = pages
                    chapterIdx = idx
                    chapterCache[idx] = text to pages
                    val anchorChar = if (!anchorLast && chapterFraction == null && startOffset > 0) startOffset else 0
                    readerView.setChapter(idx, toc.size, chapter.title, pages, startPage, startAtEnd = anchorLast, anchorChar = anchorChar)
                    hideStatus()
                    pendingOrigin?.let { o ->
                        pendingOrigin = null
                        showOriginalButton(o)
                    }
                    loadAnnotations(idx, chapter.uid)
                    chapter.lastChapterAndSave()
                    // 章节切换/书源切换后立即落一次进度，保证多书源间进度及时同步
                    readerView.post { if (isAdded) saveProgress() }

                    val pendingFrom = ttsFrom ?: if (pendingTtsStart) pendingTtsFrom else null
                    pendingTtsStart = false
                    if (pendingFrom != null) {
                        app.ttsManager.start(bookId, chapter.uid, chapter.title, text, fromOffset = pendingFrom)
                    } else if (app.ttsManager.state.value.active && app.ttsManager.chapterUid != chapter.uid) {
                        app.ttsManager.stop()
                    }
                    // 连续滚动：提前把下一章排版并拼到长文流末尾（对标微信读书相邻章节预加载）
                    if (config.pageFlip == PageFlipMode.SCROLL) {
                        prefetchAdjacent(idx + 1, append = true)
                    }
                    // 自动阅读跨章：新章加载完成后高亮新章首段并重新起算计时
                    if (pendingAutoRead) {
                        pendingAutoRead = false
                        if (autoReading) {
                            readerView.highlightCurrentParagraph()
                            updateAutoReadProgress()
                            readerView.removeCallbacks(autoReadTick)
                            readerView.postDelayed(autoReadTick, autoReadIntervalMs())
                        }
                    }
                }
                is ChapterState.Failed -> {
                    showStatus("加载失败：${state.reason}", retry = state.retryable, loading = false)
                }
                ChapterState.Loading -> {}
            }
        }
    }

    private fun buildPages(text: String, idx: Int, m: PageSplitter.Metrics): List<PageData> {
        val sp = resources.displayMetrics.scaledDensity
        val fontSize = config.fontSizeSp * sp
        val body = Paint(Paint.ANTI_ALIAS_FLAG).apply { textSize = fontSize; color = config.theme.text }
        val title = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = fontSize * 1.1f; color = config.theme.text
            isFakeBoldText = true
        }
        return PageSplitter.split(text, idx, body, title, m)
    }

    private fun clearAdjacentState() {
        adjacentJobs.values.forEach { it.cancel() }
        adjacentJobs.clear()
        chapterCache.clear()
    }

    /** 预加载相邻章节并拼进连续长文流：append=true 追加下一章，false 前插上一章 */
    private fun prefetchAdjacent(idx: Int, append: Boolean) {
        if (idx !in toc.indices) return
        if (config.pageFlip != PageFlipMode.SCROLL) return
        val cached = chapterCache[idx]
        if (cached != null) {
            val title = toc[idx].title
            if (append) readerView.appendChapter(idx, title, cached.second)
            else readerView.prependChapter(idx, title, cached.second)
            return
        }
        if (adjacentJobs.containsKey(idx)) return
        val m = readerView.metricsSnapshot() ?: return
        val chapter = toc[idx]
        adjacentJobs[idx] = viewLifecycleOwner.lifecycleScope.launch {
            try {
                val state = withContext(Dispatchers.IO) { provider?.getChapter(bookId, chapter.uid) }
                if (state is ChapterState.Ready && isAdded) {
                    val text = LocalContentProvider.composeChapterText(chapter.title, state.text)
                    val pages = withContext(Dispatchers.Default) { buildPages(text, idx, m) }
                    if (!isAdded || view == null) return@launch
                    chapterCache[idx] = text to pages
                    while (chapterCache.size > 5) {
                        val firstKey = chapterCache.keys.firstOrNull() ?: break
                        if (firstKey == chapterIdx) break
                        chapterCache.remove(firstKey)
                    }
                    if (config.pageFlip == PageFlipMode.SCROLL) {
                        if (append) readerView.appendChapter(idx, chapter.title, pages)
                        else readerView.prependChapter(idx, chapter.title, pages)
                    }
                }
            } finally {
                adjacentJobs.remove(idx)
            }
        }
    }

    private fun ChapterEntity.lastChapterAndSave() {
        val title = this.title
        viewLifecycleOwner.lifecycleScope.launch(Dispatchers.IO) {
            runCatching { db.bookDao().updateLastChapter(bookId, title) }
        }
    }

    private fun locatePage(pages: List<PageData>, offset: Int): Int {
        if (pages.isEmpty()) return 0
        return pages.indexOfFirst { offset <= it.endChar }.let { if (it >= 0) it else pages.size - 1 }
    }

    private fun jumpChapter(idx: Int, anchorLast: Boolean) {
        if (idx !in toc.indices) return
        loadChapter(idx, anchorLast = anchorLast)
    }

    /** 轻提示：工具栏可见时浮在其上方，避免遮挡底部工具 */
    private fun snack(text: CharSequence, actionLabel: String? = null, action: (() -> Unit)? = null) {
        Ui.snack(root, text, actionLabel, action, anchorAbove = bottomArea)
    }

    private fun showStatus(text: String, retry: Boolean, loading: Boolean) {
        statusBox.isVisible = true
        progressStatus.isVisible = loading
        tvStatus.text = text
        btnRetry.isVisible = retry
        tvStatus.setTextColor(config.theme.secondary)
    }

    private fun hideStatus() {
        statusBox.isVisible = false
    }

    // ---------- ReaderView.Listener ----------

    override fun onCenterTap() {
        clearSelection()
        val show = !barsVisible
        // 正文层全程不动：仅顶/底工具栏自身平移 + 淡入淡出（对标微信读书 300ms 工具层显隐）
        if (show) {
            bottomBar.isVisible = true
            animateBarIn(topBar, -(topBar.height.takeIf { it > 0 } ?: Ui.dp(requireContext(), 72)).toFloat())
            animateBarIn(bottomArea, (bottomArea.height.takeIf { it > 0 } ?: Ui.dp(requireContext(), 120)).toFloat())
            showFloatingSpeak()
        } else {
            hidePanelImmediate()
            hideFloatingSpeak()
            animateBarOut(topBar, -(topBar.height.takeIf { it > 0 } ?: Ui.dp(requireContext(), 72)).toFloat())
            val ttsActive = app.ttsManager.state.value.active
            if (ttsActive) {
                // 朗读中收起工具栏，但保留听读面板
                bottomBar.isVisible = false
                bottomArea.isVisible = true
                bottomArea.alpha = 1f
                bottomArea.translationY = 0f
            } else {
                animateBarOut(bottomArea, (bottomArea.height.takeIf { it > 0 } ?: Ui.dp(requireContext(), 120)).toFloat())
            }
        }
        positionOriginalButton()
        positionAutoReadIndicator()
        positionFloatingSpeak()
        root.postDelayed({
            if (isAdded) {
                positionOriginalButton()
                positionAutoReadIndicator()
                positionFloatingSpeak()
            }
        }, 260)
    }

    // ---------- 悬浮朗读按钮：底部菜单右上角 ----------

    private fun showFloatingSpeak() {
        if (!::btnSpeak.isInitialized || !app.plugins.isEnabled(PluginManager.TTS)) return
        // 朗读面板展开时自带「停止 / 上段 / 下段」控制，悬浮按钮不再显示，避免遮挡面板按钮
        if (app.ttsManager.state.value.active) {
            hideFloatingSpeak()
            return
        }
        btnSpeak.animate().cancel()
        btnSpeak.isVisible = true
        btnSpeak.alpha = 0f
        btnSpeak.animate().alpha(1f).setDuration(200).start()
        positionFloatingSpeak()
        root.postDelayed({ if (isAdded) positionFloatingSpeak() }, 260)
    }

    private fun hideFloatingSpeak() {
        if (!::btnSpeak.isInitialized) return
        btnSpeak.animate().cancel()
        btnSpeak.isVisible = false
    }

    /** 贴底部菜单右上角悬浮；「原进度」按钮同时出现时自动叠在其上方避免重叠 */
    private fun positionFloatingSpeak() {
        if (!::btnSpeak.isInitialized || !btnSpeak.isVisible) return
        val lp = btnSpeak.layoutParams as? FrameLayout.LayoutParams ?: return
        val ctx = requireContext()
        val gap = Ui.dp(ctx, 10)
        val collapsedBar = Ui.dp(ctx, 52) + insetBottomPx
        val above = if (bottomArea.isVisible && bottomArea.height > 0) bottomArea.height else collapsedBar
        var bottom = above + gap
        if (::btnOriginal.isInitialized && btnOriginal.isVisible) {
            bottom += (btnOriginal.height.takeIf { it > 0 } ?: Ui.dp(ctx, 52)) + gap
        }
        lp.bottomMargin = bottom
        lp.marginEnd = Ui.dp(ctx, 14)
        btnSpeak.layoutParams = lp
    }

    private val barInterpolator = android.view.animation.DecelerateInterpolator(1.8f)

    private fun animateBarIn(bar: View, fromY: Float) {
        bar.animate().cancel()
        bar.isVisible = true
        bar.translationY = fromY
        bar.alpha = 0f
        bar.animate().translationY(0f).alpha(1f).setDuration(240)
            .setInterpolator(barInterpolator).start()
    }

    private fun animateBarOut(bar: View, toY: Float) {
        bar.animate().cancel()
        bar.animate().translationY(toY).alpha(0f).setDuration(200)
            .setInterpolator(android.view.animation.AccelerateInterpolator(1.6f))
            .withEndAction {
                bar.isVisible = false
                bar.translationY = 0f
                bar.alpha = 1f
            }.start()
    }

    // ---------- 原进度按钮：跳转后出现在底部菜单右上角 ----------

    private fun recordOriginBeforeJump() {
        if (readerView.pageCount() == 0) return
        pendingOrigin = Origin(chapterIdx, readerView.currentCharOffset())
    }

    private fun showOriginalButton(origin: Origin) {
        originPos = origin
        btnOriginal.isVisible = true
        btnOriginal.alpha = 0f
        btnOriginal.scaleX = 0.6f
        btnOriginal.scaleY = 0.6f
        btnOriginal.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(180)
            .setInterpolator(android.view.animation.OvershootInterpolator(1.4f)).start()
        positionOriginalButton()
        root.post { if (isAdded) positionOriginalButton() }
    }

    private fun hideOriginalButton() {
        originPos = null
        if (!::btnOriginal.isInitialized) return
        btnOriginal.animate().cancel()
        btnOriginal.isVisible = false
        positionFloatingSpeak()
    }

    /** 底部菜单展开时贴其右上角；菜单收起时贴底部工具栏上方同一右上角（不再飘到屏幕右下角） */
    private fun positionOriginalButton() {
        if (!::btnOriginal.isInitialized || !btnOriginal.isVisible) return
        val lp = btnOriginal.layoutParams as? FrameLayout.LayoutParams ?: return
        val ctx = requireContext()
        val gap = Ui.dp(ctx, 10)
        val collapsedBar = Ui.dp(ctx, 52) + insetBottomPx
        val above = if (bottomArea.isVisible && bottomArea.height > 0) bottomArea.height else collapsedBar
        lp.bottomMargin = above + gap
        lp.marginEnd = Ui.dp(ctx, 14)
        btnOriginal.layoutParams = lp
        positionFloatingSpeak()
    }

    private fun returnToOrigin() {
        val o = originPos ?: return
        hideOriginalButton()
        if (o.chapterIdx == chapterIdx) {
            guardOriginHide = true
            readerView.jumpToCharOffset(o.charOffset)
            guardOriginHide = false
            snack("已返回原进度")
        } else {
            val keep = pendingOrigin
            pendingOrigin = null
            loadChapter(o.chapterIdx, anchorOffset = o.charOffset)
            pendingOrigin = keep
            snack("已返回原进度")
        }
    }

    /** 设计 12：进度条为全书已读百分比，同时支持按比例拖动跳页 */
    private fun overallPct(): Int {
        val total = toc.size.coerceAtLeast(1)
        val inChapter = readerView.scrollFraction()
        return (((chapterIdx + inChapter) / total) * 100).toInt().coerceIn(0, 100)
    }

    override fun onRequestNextChapter() {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val next = chapterIdx + 1
            if (next in toc.indices) {
                prefetchAdjacent(next, append = true)
            } else {
                snack("已是最后一章")
            }
            return
        }
        jumpChapter(chapterIdx + 1, anchorLast = false)
    }

    override fun onRequestPrevChapter() {
        if (config.pageFlip == PageFlipMode.SCROLL) {
            val prev = chapterIdx - 1
            if (prev in toc.indices) {
                prefetchAdjacent(prev, append = false)
            }
            return
        }
        jumpChapter(chapterIdx - 1, anchorLast = true)
    }

    override fun onNeedNextChapter(afterChapterIdx: Int) {
        prefetchAdjacent(afterChapterIdx + 1, append = true)
    }

    override fun onNeedPrevChapter(beforeChapterIdx: Int) {
        prefetchAdjacent(beforeChapterIdx - 1, append = false)
    }

    /** 连续滚动进入新章节：同步正文/页码缓存、加载该章标注并保存进度 */
    override fun onVisibleChapterChanged(chapterIdx: Int) {
        if (chapterIdx == this.chapterIdx) return
        val cached = chapterCache[chapterIdx] ?: return
        this.chapterIdx = chapterIdx
        currentText = cached.first
        currentPages = cached.second
        val chapter = toc.getOrNull(chapterIdx) ?: return
        loadAnnotations(chapterIdx, chapter.uid)
        saveProgress()
        chapter.lastChapterAndSave()
        if (app.ttsManager.state.value.active && app.ttsManager.chapterUid != chapter.uid) {
            app.ttsManager.stop()
        }
        if (autoReading) {
            readerView.removeCallbacks(autoReadTick)
            readerView.postDelayed(autoReadTick, autoReadIntervalMs())
            updateAutoReadProgress()
        }
    }

    override fun onLongPress(charOffset: Int) {
        if (currentText.isEmpty()) return
        val range = sentenceRange(charOffset)
        selection = range
        readerView.setSelection(range)
        showSelectionPopup(range)
    }

    // ---------- 进度 ----------

    override fun onSettledPage(pageIdx: Int) {
        saveProgress()
        clearSelection()
        if (!guardOriginHide) hideOriginalButton()
        // 手动翻页后重新起算自动阅读间隔，避免刚翻完又被立刻翻走
        if (autoReading) {
            readerView.removeCallbacks(autoReadTick)
            readerView.postDelayed(autoReadTick, autoReadIntervalMs())
            updateAutoReadProgress()
        }
    }

    private fun progressSummary(): String {
        val pages = readerView.pageCount().coerceAtLeast(1)
        val chapters = toc.size.coerceAtLeast(1)
        // 上下滚动模式没有「页」的概念，仅显示全书百分比与章节
        if (config.pageFlip == PageFlipMode.SCROLL) {
            return "${overallPct()}%  ·  第 ${chapterIdx + 1}/$chapters 章"
        }
        return "${overallPct()}%  ·  第 ${readerView.currentPageIndex() + 1}/$pages 页  ·  第 ${chapterIdx + 1}/$chapters 章"
    }

    /** 跳转后收起工具栏，避免顶栏遮挡新章节标题（对标微信读书选章后回到全屏阅读） */
    private fun hideBarsForJump() {
        if (barsVisible) onCenterTap()
    }

    private fun jumpWithinChapter(offset: Int) {
        recordOriginBeforeJump()
        guardOriginHide = true
        readerView.jumpToCharOffset(offset)
        guardOriginHide = false
        pendingOrigin?.let { o ->
            pendingOrigin = null
            showOriginalButton(o)
        }
        hideBarsForJump()
    }

    // ---------- 进度 ----------

    private fun saveProgress() {
        val chapter = toc.getOrNull(chapterIdx) ?: return
        val offset = readerView.currentCharOffset()
        saveJob?.cancel()
        saveJob = viewLifecycleOwner.lifecycleScope.launch {
            withContext(Dispatchers.IO) {
                db.progressDao().upsert(
                    ProgressEntity(
                        bookId = bookId,
                        chapterUid = chapter.uid,
                        charOffset = offset,
                        percent = if (toc.isEmpty()) 0f else (chapterIdx + 1f) / toc.size,
                        updatedAt = System.currentTimeMillis(),
                    )
                )
                db.bookDao().touchLastRead(bookId, System.currentTimeMillis())
            }
        }
    }

    override fun onPause() {
        saveProgress()
        super.onPause()
    }

    // ---------- 长按选句 ----------

    private fun sentenceRange(offset: Int): IntRange {
        val text = currentText
        if (text.isEmpty()) return 0..0
        val delims = "。！？!?…\n"
        var s = offset.coerceIn(0, text.lastIndex)
        while (s > 0 && text[s - 1] !in delims) s--
        while (s < text.length && (text[s] == '\n' || text[s] == ' ' || text[s] == '\u3000')) s++
        var e = offset.coerceIn(0, text.lastIndex)
        while (e < text.length && text[e] !in delims) e++
        if (e < text.length) e++ else e = text.length
        if (e <= s) e = (s + 1).coerceAtMost(text.length)
        return s until e
    }

    override fun onSelectionChanged(range: IntRange) {
        selection = range
        positionSelectionPopup()
    }

    override fun onSelectionDismissed() {
        selection = null
        dismissSelectionPopup()
    }

    private fun showSelectionPopup(range: IntRange) {
        dismissSelectionPopup()
        val popup = layoutInflater.inflate(R.layout.popup_selection, root, false)
        val lp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT
        ).apply { gravity = Gravity.TOP or Gravity.START }
        root.addView(popup, lp)
        selectionPopup = popup
        popup.findViewById<View>(R.id.act_copy).setOnClickListener {
            val r = selection ?: range
            copyToClipboard(selectionText(r))
            snack("已复制选句")
            clearSelection()
        }
        popup.findViewById<View>(R.id.act_highlight).setOnClickListener {
            val r = selection ?: range
            addAnnotation(r, "underline", selectionText(r))
            snack("已划线")
            clearSelection()
        }
        popup.findViewById<View>(R.id.act_note).setOnClickListener { showNoteDialog(selection ?: range) }
        popup.findViewById<View>(R.id.act_speak).setOnClickListener {
            if (!app.plugins.isEnabled(PluginManager.TTS)) {
                snack("「有声朗读引擎」插件未启用，可在 我的 → 插件 中开启")
                clearSelection()
                return@setOnClickListener
            }
            val r = selection ?: range
            val chapter = toc.getOrNull(chapterIdx) ?: return@setOnClickListener
            if (currentText.isEmpty()) return@setOnClickListener
            app.ttsManager.start(bookId, chapter.uid, chapter.title, currentText, fromOffset = r.first)
            clearSelection()
        }
        popup.findViewById<View>(R.id.act_share).setOnClickListener {
            val r = selection ?: range
            val t = selectionText(r)
            val i = Intent(Intent.ACTION_SEND).apply {
                type = "text/plain"
                putExtra(Intent.EXTRA_TEXT, t)
            }
            startActivity(Intent.createChooser(i, "分享选句"))
            clearSelection()
        }
        positionSelectionPopup()
        popup.post { positionSelectionPopup() }
    }

    /** 浮层跟随选区：贴选区上沿居中，顶部放不下时翻到选区下方；拖动手柄时实时重定位 */
    private fun positionSelectionPopup() {
        if (!isAdded) return
        val popup = selectionPopup ?: return
        val r = selection ?: return
        val b = readerView.selectionBounds(r) ?: return
        if (popup.width == 0) {
            popup.measure(
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED),
                View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
            )
        }
        val w = popup.measuredWidth
        val h = popup.measuredHeight
        val margin = Ui.dp(requireContext(), 8)
        val gap = Ui.dp(requireContext(), 10)
        val rootW = root.width
        val x = (b.centerX() - w / 2f).toInt().coerceIn(margin, (rootW - w - margin).coerceAtLeast(margin))
        var y = (b.top - h - gap).toInt()
        if (y < Ui.dp(requireContext(), 72)) {
            y = (b.bottom + gap).toInt().coerceAtMost((root.height - h - margin).coerceAtLeast(margin))
        }
        val lp = (popup.layoutParams as? FrameLayout.LayoutParams) ?: return
        lp.leftMargin = x
        lp.topMargin = y
        popup.layoutParams = lp
    }

    private fun selectionText(range: IntRange): String =
        if (range.first in currentText.indices) {
            val end = (range.last + 1).coerceAtMost(currentText.length)
            currentText.substring(range.first, end).trim()
        } else ""

    private fun dismissSelectionPopup() {
        selectionPopup?.let { root.removeView(it) }
        selectionPopup = null
    }

    private fun clearSelection() {
        selection = null
        dismissSelectionPopup()
        if (::readerView.isInitialized) readerView.setSelection(null)
    }

    private fun copyToClipboard(text: String) {
        val cm = requireContext().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("reader_selection", text))
    }

    private fun showNoteDialog(range: IntRange) {
        val ctx = requireContext()
        val input = android.widget.EditText(ctx).apply {
            hint = "写下你的想法…"
            textSize = 14f
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
            minLines = 3
            gravity = Gravity.TOP or Gravity.START
            setPadding(Ui.dp(ctx, 12), Ui.dp(ctx, 10), Ui.dp(ctx, 12), Ui.dp(ctx, 10))
            background = resources.getDrawable(R.drawable.bg_input, null)
        }
        val quote = selectionText(range)
        val holder = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(Ui.dp(ctx, 20), Ui.dp(ctx, 4), Ui.dp(ctx, 20), 0)
        }
        holder.addView(Ui.text(ctx, "「${quote.take(60)}${if (quote.length > 60) "…" else ""}」", 12f, 0xFF78787A.toInt()).apply {
            setPadding(0, 0, 0, Ui.dp(ctx, 10))
        })
        holder.addView(input)
        MaterialAlertDialogBuilder(ctx)
            .setTitle("写想法")
            .setView(holder)
            .setPositiveButton("保存") { _, _ ->
                val note = input.text.toString().trim()
                addAnnotation(range, "note", note.ifBlank { quote })
                snack("已保存想法")
                clearSelection()
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun addAnnotation(range: IntRange, type: String, content: String) {
        val chapter = toc.getOrNull(chapterIdx) ?: return
        viewLifecycleOwner.lifecycleScope.launch {
            withContext(Dispatchers.IO) {
                db.annotationDao().insert(
                    AnnotationEntity(
                        bookId = bookId,
                        chapterUid = chapter.uid,
                        startOff = range.first,
                        endOff = range.last + 1,
                        type = type,
                        color = "amber",
                        content = content,
                        createdAt = System.currentTimeMillis(),
                    )
                )
            }
            loadAnnotations(chapterIdx, chapter.uid)
        }
    }

    private fun loadAnnotations(chapterIdx: Int, uid: String) {
        viewLifecycleOwner.lifecycleScope.launch {
            val list = withContext(Dispatchers.IO) { db.annotationDao().getByChapter(bookId, uid) }
            readerView.setAnnotations(chapterIdx, list)
        }
    }

    // ---------- 听读闭环 ----------

    private fun toggleSpeakChapter() {
        if (!app.plugins.isEnabled(PluginManager.TTS)) {
            snack("「有声朗读引擎」插件未启用，可在 我的 → 插件 中开启")
            return
        }
        val chapter = toc.getOrNull(chapterIdx) ?: return
        if (currentText.isEmpty()) {
            snack("章节尚未加载完成")
            return
        }
        val st = app.ttsManager.state.value
        if (st.active && app.ttsManager.chapterUid == chapter.uid) {
            app.ttsManager.toggle()
        } else {
            val from = readerView.currentCharOffset()
            app.ttsManager.start(bookId, chapter.uid, chapter.title, currentText, fromOffset = from)
            if (app.ttsManager.state.value.active) ttsPanel.isVisible = true
        }
    }

    private fun onTtsState(st: TtsState) {
        if (!::ttsPanel.isInitialized) return
        val active = st.active
        ttsPanel.isVisible = active
        if (::btnSpeak.isInitialized) {
            if (active) hideFloatingSpeak() else if (barsVisible) showFloatingSpeak()
        }
        if (active) {
            bottomArea.isVisible = true
            bottomArea.alpha = 1f
            if (barsVisible) bottomBar.isVisible = true
        }
        if (!active) {
            readerView.setTtsHighlight(-1, 0)
            lastNotice = null
            if (!barsVisible) {
                bottomBar.isVisible = true
                bottomArea.isVisible = false
            }
            return
        }
        tvTtsLabel.text = "${st.providerLabel} · 第 ${st.index + 1}/${st.count} 句"
        if (::seekTtsRate.isInitialized && !seekTtsRate.isPressed) {
            val step = Prefs.rateToStep(prefs.ttsRate)
            if (seekTtsRate.progress != step) seekTtsRate.progress = step
            tvTtsRateValue.text = Ui.formatRate(Prefs.stepToRate(step))
        }
        tvTtsText.text = when {
            !st.supported -> "当前设备没有可用的朗读引擎"
            st.utteranceText.isNotBlank() -> st.utteranceText
            st.finished -> "本章已读完"
            else -> "准备朗读…"
        }
        btnTtsToggle.text = when {
            !st.supported -> "不可用"
            st.finished -> "重新朗读"
            st.playing -> "暂停"
            else -> "继续"
        }
        if (cbAutoPage.isChecked != st.autoPage) cbAutoPage.isChecked = st.autoPage

        val notice = st.notice
        if (notice != null && notice != lastNotice) {
            lastNotice = notice
            snack(notice)
        } else if (notice == null) {
            lastNotice = null
        }

        val chapter = toc.getOrNull(chapterIdx)
        if (app.ttsManager.chapterUid == chapter?.uid) {
            if (st.charOffset >= 0) {
                // 听读高亮整段：按当前句所在段落整段标注，不再逐字跳动
                val para = paragraphRangeAt(currentText, st.charOffset)
                if (para != null) {
                    readerView.setTtsHighlight(para.first, para.last - para.first + 1, chapterIdx)
                } else {
                    readerView.setTtsHighlight(st.charOffset, st.charLen.coerceAtLeast(1), chapterIdx)
                }
                if (st.playing && st.autoPage && currentPages.isNotEmpty()) {
                    val page = readerView.currentPage()
                    if (page != null && (st.charOffset < page.startChar || st.charOffset >= page.endChar)) {
                        val target = locatePage(currentPages, st.charOffset)
                        if (target != readerView.currentPageIndex()) readerView.goToPage(target)
                    }
                }
            } else {
                readerView.setTtsHighlight(-1, 0)
            }
        } else {
            readerView.setTtsHighlight(-1, 0)
        }
    }

    // ---------- 弹层：目录 ----------

    private fun showToc() {
        if (!isAdded) return
        val dlg = BottomSheetDialog(requireContext())
        val content = layoutInflater.inflate(R.layout.sheet_toc, null)
        val list = content.findViewById<RecyclerView>(R.id.toc_list)
        content.findViewById<TextView>(R.id.tv_toc_count).text = "${toc.size} 章"
        list.layoutManager = LinearLayoutManager(requireContext())
        list.adapter = TocAdapter(toc, toc.getOrNull(chapterIdx)?.uid.orEmpty()) { idx ->
            dlg.dismiss()
            if (idx != chapterIdx) recordOriginBeforeJump()
            jumpChapter(idx, anchorLast = false)
            hideBarsForJump()
        }
        dlg.setContentView(content)
        dlg.show()
        applySheetBg(dlg)
    }

    private fun applySheetBg(dlg: BottomSheetDialog) {
        dlg.findViewById<View>(com.google.android.material.R.id.design_bottom_sheet)?.setBackgroundResource(R.drawable.bg_sheet)
    }

    // ---------- 弹层：切换书源 ----------

    private fun showSourceSwitcher() {
        if (!isAdded) return
        if (!app.plugins.isEnabled(PluginManager.SOURCE)) {
            snack("「书源」插件未启用，可在 我的 → 插件 中开启")
            return
        }
        viewLifecycleOwner.lifecycleScope.launch {
            val bindings = withContext(Dispatchers.IO) { app.sourceRepo.ensureBindings(bookId) }
            if (!isAdded) return@launch
            if (bindings.size <= 1) {
                val msg = if (bindings.isEmpty()) "该书暂无书源绑定；可在书源页搜索同一本书重新加入书架后合并书源" else "目前只有 1 个书源；搜索到其他书源并加入同一本书后会自动合并，可在此切换"
                snack(msg)
                return@launch
            }
            val chapter = toc.getOrNull(chapterIdx)
            val labels = bindings.map { b ->
                buildString {
                    append(b.sourceName.ifBlank { b.sourceId })
                    if (b.active) append("（当前）")
                    if (b.lastChapter.isNotBlank()) append("\n${b.lastChapter}")
                }
            }.toTypedArray()
            MaterialAlertDialogBuilder(requireContext())
                .setTitle("切换书源 · 进度自动同步")
                .setItems(labels) { _, which ->
                    val target = bindings[which]
                    if (target.active) return@setItems
                    applySourceSwitch(target)
                }
                .setNegativeButton("取消", null)
                .show()
        }
    }

    private fun applySourceSwitch(target: BookSourceBindingEntity) {
        // 记录当前阅读位置：章节标题 + 章内位置比例（换源后章节字数不同仍能定位）
        val oldChapter = toc.getOrNull(chapterIdx)
        val oldTitle = oldChapter?.title.orEmpty()
        val oldOffset = readerView.currentCharOffset()
        val fraction = if (currentText.isNotEmpty()) {
            (oldOffset.toFloat() / currentText.length).coerceIn(0f, 0.999f)
        } else 0f
        val oldPercent = if (toc.isEmpty()) 0f else (chapterIdx + 1f) / toc.size
        saveJob?.cancel()

        bottomPanelHost.isVisible = false
        activePanel = null
        readerView.removeCallbacks(autoReadTick)
        autoReading = false
        app.ttsManager.stop()
        Ui.snack(root, "正在切换到「${target.sourceName.ifBlank { target.sourceId }}」…")

        viewLifecycleOwner.lifecycleScope.launch {
            val r = withContext(Dispatchers.IO) {
                runCatching {
                    // 先写入当前进度，repository 按标题/百分比映射到新目录
                    db.progressDao().upsert(
                        ProgressEntity(
                            bookId = bookId,
                            chapterUid = oldChapter?.uid.orEmpty(),
                            charOffset = oldOffset,
                            percent = oldPercent,
                            updatedAt = System.currentTimeMillis(),
                        )
                    )
                    app.sourceRepo.switchSource(bookId, target.sourceId, target.bookUrl)
                }
            }
            if (!isAdded) return@launch
            r.onSuccess { result ->
                book = result.book
                toc = result.toc
                chapterIdx = result.chapterIdx
                hideOriginalButton()
                clearAdjacentState()
                chapterCache.clear()
                currentText = ""
                currentPages = emptyList()
                syncAutoReadButton()
                tvBookTitle.text = result.book.title
                val mappedIdx = result.chapterIdx.coerceIn(0, (toc.size - 1).coerceAtLeast(0))
                if (toc.isEmpty()) {
                    showStatus(getString(R.string.chapter_empty), retry = false, loading = false)
                } else {
                    // 优先使用标题定位到的章节，章内按比例定位
                    val titleMatch = toc.indexOfFirst {
                        SourceRepository.normalizeBookText(it.title) == SourceRepository.normalizeBookText(oldTitle)
                    }.let { if (it >= 0) it else mappedIdx }
                    chapterIdx = titleMatch
                    loadChapter(titleMatch, chapterFraction = fraction)
                    snack("已切换到「${result.sourceName}」，阅读进度已同步")
                }
                hideBarsForJump()
            }.onFailure {
                Ui.snack(root, "切换失败：${it.message ?: "网络错误"}")
            }
        }
    }

    // ---------- 弹层：设置 ----------

    private fun showSettings() {
        if (!isAdded) return
        val ctx = requireContext()
        val dlg = BottomSheetDialog(ctx)
        val content = layoutInflater.inflate(R.layout.sheet_reader_settings, null)
        content.findViewById<View>(R.id.btn_sheet_back).setOnClickListener { dlg.dismiss() }

        // 进度（由底部移入阅读设置面板）
        val seekProgress = content.findViewById<SeekBar>(R.id.seek_sheet_progress)
        val tvSheetProgress = content.findViewById<TextView>(R.id.tv_sheet_progress)
        val sheetPrev = content.findViewById<TextView>(R.id.btn_sheet_prev_chapter)
        val sheetNext = content.findViewById<TextView>(R.id.btn_sheet_next_chapter)
        fun previewPct(p: Int): String {
            val total = toc.size.coerceAtLeast(1)
            val pos = p.coerceIn(0, 100) / 100f * total
            val ci = pos.toInt().coerceIn(0, total - 1)
            val frac = (pos - ci).coerceIn(0f, 1f)
            return "$p%  ·  第 ${ci + 1}/$total 章  ·  本章 ${(frac * 100).toInt()}%"
        }
        val progressTint = android.content.res.ColorStateList.valueOf(
            if (config.theme.dark) 0xFF5FA8F5.toInt() else 0xFF0C7FD9.toInt()
        )
        seekProgress.progressTintList = progressTint
        seekProgress.thumbTintList = progressTint
        seekProgress.progress = overallPct()
        tvSheetProgress.text = progressSummary()
        seekProgress.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                if (fromUser) tvSheetProgress.text = previewPct(p)
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {
                val p = sb?.progress ?: return
                dlg.dismiss()
                seekToSheetPercent(p)
            }
        })
        sheetPrev.setTextColor(if (chapterIdx > 0) 0xFF0C7FD9.toInt() else 0xFFB9B4AB.toInt())
        sheetNext.setTextColor(if (chapterIdx + 1 < toc.size) 0xFF0C7FD9.toInt() else 0xFFB9B4AB.toInt())
        sheetPrev.setOnClickListener {
            dlg.dismiss()
            if (chapterIdx > 0) {
                recordOriginBeforeJump()
                jumpChapter(chapterIdx - 1, anchorLast = false)
                hideBarsForJump()
            }
        }
        sheetNext.setOnClickListener {
            dlg.dismiss()
            if (chapterIdx + 1 < toc.size) {
                recordOriginBeforeJump()
                jumpChapter(chapterIdx + 1, anchorLast = false)
                hideBarsForJump()
            }
        }

        val seekFont = content.findViewById<SeekBar>(R.id.seek_font)
        val tvFontValue = content.findViewById<TextView>(R.id.tv_font_value)
        fun syncFontLabel(size: Int = config.fontSizeSp) {
            tvFontValue.text = "当前 ${size}sp（${ReaderConfig.FONT_MIN}–${ReaderConfig.FONT_MAX}）"
        }
        seekFont.min = ReaderConfig.FONT_MIN
        seekFont.max = ReaderConfig.FONT_MAX
        seekFont.progress = config.fontSizeSp
        seekFont.progressTintList = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
        seekFont.thumbTintList = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
        syncFontLabel()
        seekFont.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                // 拖动中仅更新读数，松手才重排（对标微信读书拖动结束提交，避免逐帧重排卡顿）
                syncFontLabel(p.coerceIn(ReaderConfig.FONT_MIN, ReaderConfig.FONT_MAX))
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {
                val size = (sb?.progress ?: config.fontSizeSp).coerceIn(ReaderConfig.FONT_MIN, ReaderConfig.FONT_MAX)
                syncFontLabel(size)
                changeConfig(config.copy(fontSizeSp = size))
            }
        })
        content.findViewById<View>(R.id.btn_font_minus).setOnClickListener {
            val size = (config.fontSizeSp - 1).coerceAtLeast(ReaderConfig.FONT_MIN)
            seekFont.progress = size
            changeConfig(config.copy(fontSizeSp = size))
            syncFontLabel()
        }
        content.findViewById<View>(R.id.btn_font_plus).setOnClickListener {
            val size = (config.fontSizeSp + 1).coerceAtMost(ReaderConfig.FONT_MAX)
            seekFont.progress = size
            changeConfig(config.copy(fontSizeSp = size))
            syncFontLabel()
        }

        val lineOptions = listOf(1.3f to "紧凑", 1.5f to "标准", 1.8f to "宽松", 2.0f to "特宽")
        chipRow(
            content.findViewById(R.id.row_line_spacing),
            lineOptions.map { it.second },
            lineOptions.indexOfFirst { it.first == config.lineSpacing }.let { if (it >= 0) it else 1 },
        ) { i -> changeConfig(config.copy(lineSpacing = lineOptions[i].first)) }

        val paraOptions = listOf(0.2f to "紧凑", 0.6f to "标准", 1.0f to "宽松", 1.4f to "超宽")
        chipRow(
            content.findViewById(R.id.row_para_spacing),
            paraOptions.map { it.second },
            paraOptions.indexOfFirst { it.first == config.paraSpacing }.let { if (it >= 0) it else 1 },
        ) { i -> changeConfig(config.copy(paraSpacing = paraOptions[i].first)) }

        val tvMarginLabel = content.findViewById<TextView>(R.id.tv_margin_label)
        val seekMargin = content.findViewById<SeekBar>(R.id.seek_margin)
        fun syncMargin(v: Int) { tvMarginLabel.text = "页边距 · ${v}dp" }
        seekMargin.min = 12
        seekMargin.max = 36
        seekMargin.progress = config.marginDp.coerceIn(12, 36)
        seekMargin.progressTintList = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
        seekMargin.thumbTintList = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
        syncMargin(config.marginDp)
        seekMargin.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                syncMargin(p.coerceIn(12, 36))
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {
                val v = (sb?.progress ?: config.marginDp).coerceIn(12, 36)
                syncMargin(v)
                changeConfig(config.copy(marginDp = v))
            }
        })

        val themes = ReaderTheme.entries
        chipRow(
            content.findViewById(R.id.row_theme),
            themes.map { it.label },
            themes.indexOf(config.theme).coerceAtLeast(0),
        ) { i ->
            if (!themes[i].dark) lastDayTheme = themes[i]
            changeConfig(config.withTheme(themes[i]), reflow = false)
        }

        val modes = listOf(
            PageFlipMode.COVER to "覆盖", PageFlipMode.SLIDE to "左右滑动",
            PageFlipMode.SCROLL to "上下滚动", PageFlipMode.NONE to "无动画",
        )
        chipRow(
            content.findViewById(R.id.row_page_mode),
            modes.map { it.second },
            modes.indexOfFirst { it.first == config.pageFlip }.coerceAtLeast(0),
        ) { i ->
            changeConfig(config.withPageFlip(modes[i].first), reflow = false)
        }

        val tvTtsSub = content.findViewById<TextView>(R.id.tv_tts_entry_sub)
        tvTtsSub.text = when (prefs.ttsTier) {
            "B" -> "B · 自建服务（未就绪自动回落 A 档）"
            "C" -> "C · BYOK 云（未就绪自动回落 A 档）"
            else -> "A · 系统离线 TTS（完全离线）"
        }
        content.findViewById<View>(R.id.row_tts).setOnClickListener {
            startActivity(Intent(requireContext(), TtsSettingsActivity::class.java))
        }
        chipRow(content.findViewById(R.id.row_font_family), listOf("系统", "思源宋体", "思源黑体"), 0) { }

        content.findViewById<View>(R.id.row_switch_source).apply {
            alpha = if (book?.type == "source" && app.plugins.isEnabled(PluginManager.SOURCE)) 1f else 0.45f
            setOnClickListener {
                if (book?.type != "source") {
                    snack("本地书籍无需切换书源")
                    return@setOnClickListener
                }
                if (!app.plugins.isEnabled(PluginManager.SOURCE)) {
                    snack("「书源」插件未启用，可在 我的 → 插件 中开启")
                    return@setOnClickListener
                }
                dlg.dismiss()
                showSourceSwitcher()
            }
        }
        val tvSwitchSub = content.findViewById<TextView>(R.id.tv_switch_source_sub)
        tvSwitchSub.text = "当前书源 · 切换后自动同步阅读进度"
        if (book?.type == "source") {
            viewLifecycleOwner.lifecycleScope.launch {
                val bindings = withContext(Dispatchers.IO) {
                    app.sourceRepo.ensureBindings(bookId)
                }
                if (!isAdded) return@launch
                val cur = bindings.firstOrNull { it.active }
                val count = bindings.size
                tvSwitchSub.text = buildString {
                    append("当前：")
                    append(cur?.sourceName?.ifBlank { cur.sourceId } ?: "书源")
                    if (count > 1) append(" · 共 $count 个书源可切换") else append(" · 暂无其他书源")
                }
            }
        }

        // 下载全书：书源书籍逐章抓取后合并为 TXT 保存到本地文件夹 Download/ONEBOOK/
        val rowDownload = content.findViewById<View>(R.id.row_download_book)
        val tvDownloadSub = content.findViewById<TextView>(R.id.tv_download_sub)
        val downloadPluginsOn = app.plugins.isEnabled(PluginManager.SOURCE) && app.plugins.isEnabled(PluginManager.DOWNLOAD)
        if (book?.type == "source") {
            rowDownload.alpha = if (downloadPluginsOn) 1f else 0.45f
            rowDownload.setOnClickListener {
                dlg.dismiss()
                requestBookDownload()
            }
            if (!downloadPluginsOn) {
                tvDownloadSub.text = "插件未启用 · 可在 我的 → 插件 中开启"
            } else {
                viewLifecycleOwner.lifecycleScope.launch {
                    val (total, cached) = withContext(Dispatchers.IO) {
                        val list = app.db.chapterDao().getToc(bookId)
                        list.size to list.count { it.cached && it.contentUri.isNotBlank() && java.io.File(it.contentUri).exists() }
                    }
                    if (!isAdded) return@launch
                    tvDownloadSub.text = if (total > 0) "已缓存 $cached/$total 章 · 保存 TXT 到本地文件夹" else "保存为 TXT 到本地文件夹 · 离线可读"
                }
            }
        } else {
            rowDownload.alpha = 0.45f
            tvDownloadSub.text = "仅书源书籍可下载到本地"
            rowDownload.setOnClickListener { snack("本地书籍已在本地") }
        }

        // ----- 内容与阅读辅助：标注显隐 / 自动阅读 / 书内搜索 -----
        val swAnnotations = content.findViewById<com.google.android.material.materialswitch.MaterialSwitch>(R.id.sw_show_annotations)
        swAnnotations.isChecked = prefs.showAnnotations
        swAnnotations.setOnCheckedChangeListener { _, checked ->
            prefs.showAnnotations = checked
            readerView.showAnnotations = checked
        }

        val swLeftHand = content.findViewById<com.google.android.material.materialswitch.MaterialSwitch>(R.id.sw_left_hand)
        swLeftHand.isChecked = prefs.tapLeftForward
        swLeftHand.setOnCheckedChangeListener { _, checked ->
            prefs.tapLeftForward = checked
            readerView.tapLeftForward = checked
        }

        val swAutoRead = content.findViewById<com.google.android.material.materialswitch.MaterialSwitch>(R.id.sw_auto_read)
        val speedRow = content.findViewById<LinearLayout>(R.id.row_auto_read_speed)
        swAutoRead.isChecked = autoReading
        swAutoRead.setOnCheckedChangeListener { _, checked ->
            setAutoRead(checked)
            speedRow.isVisible = checked
        }
        val seekSheetSpeed = content.findViewById<SeekBar>(R.id.seek_sheet_auto_speed)
        val tvSheetSpeed = content.findViewById<TextView>(R.id.tv_sheet_auto_speed_value)
        seekSheetSpeed.max = Prefs.RATE_STEPS
        seekSheetSpeed.progress = Prefs.rateToStep(prefs.autoReadRate)
        val speedTint = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
        seekSheetSpeed.progressTintList = speedTint
        seekSheetSpeed.thumbTintList = speedTint
        fun syncSheetSpeed(step: Int) { tvSheetSpeed.text = Ui.formatRate(Prefs.stepToRate(step)) }
        fun applySheetSpeed(step: Int) {
            prefs.autoReadRate = Prefs.stepToRate(step)
            if (autoReading) {
                readerView.removeCallbacks(autoReadTick)
                readerView.postDelayed(autoReadTick, autoReadIntervalMs())
            }
        }
        syncSheetSpeed(seekSheetSpeed.progress)
        seekSheetSpeed.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                if (fromUser) {
                    syncSheetSpeed(p)
                    if (sb?.isPressed == false) applySheetSpeed(p)
                }
            }
            override fun onStartTrackingTouch(sb: SeekBar?) {}
            override fun onStopTrackingTouch(sb: SeekBar?) {
                applySheetSpeed((sb?.progress ?: Prefs.rateToStep(prefs.autoReadRate)).coerceIn(0, Prefs.RATE_STEPS))
            }
        })
        speedRow.isVisible = autoReading

        content.findViewById<View>(R.id.row_search_in_book).setOnClickListener {
            dlg.dismiss()
            showSearchDialog()
        }

        content.findViewById<View>(R.id.tv_sheet_done).setOnClickListener { dlg.dismiss() }

        dlg.setContentView(content)
        dlg.show()
        applySheetBg(dlg)
    }

    /** 下载全书：Android 9 及以下先申请写存储权限，再弹出下载进度框 */
    private fun requestBookDownload() {
        if (book?.type != "source") {
            snack("仅书源书籍可下载到本地")
            return
        }
        if (!app.plugins.isEnabled(PluginManager.SOURCE)) {
            snack("「书源」插件未启用，可在 我的 → 插件 中开启")
            return
        }
        if (!app.plugins.isEnabled(PluginManager.DOWNLOAD)) {
            snack("「离线下载」插件未启用，可在 我的 → 插件 中开启")
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            ContextCompat.checkSelfPermission(requireContext(), Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            storagePermLauncher.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            return
        }
        BookDownloadDialog.show(this, bookId)
    }

    /** 阅读设置面板内进度条跳转：跨章走静默加载，同章平滑滚动；跳后显示「原进度」圆形按钮 */
    private fun seekToSheetPercent(p: Int) {
        recordOriginBeforeJump()
        val total = toc.size.coerceAtLeast(1)
        val pos = p.coerceIn(0, 100) / 100f * total
        val ci = pos.toInt().coerceIn(0, total - 1)
        val frac = (pos - ci).coerceIn(0f, 0.9999f)
        if (ci == chapterIdx) {
            guardOriginHide = true
            readerView.jumpToScrollFraction(frac)
            guardOriginHide = false
            pendingOrigin?.let { o ->
                pendingOrigin = null
                showOriginalButton(o)
            }
        } else {
            loadChapter(ci, chapterFraction = frac)
        }
        hideBarsForJump()
    }

    private fun chipRow(row: LinearLayout, labels: List<String>, selected: Int, onSelect: (Int) -> Unit) {
        val ctx = requireContext()
        fun render(sel: Int) {
            row.removeAllViews()
            labels.forEachIndexed { i, label ->
                // 四等分 chip 横向空间有限：收窄内边距并强制单行，长标签（如「左右滑动」）不再掉字换行
                val chip = Ui.makeChip(ctx, label, i == sel, hPadDp = 6) {
                    onSelect(i)
                    render(i)
                }
                val lp = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                    if (i < labels.lastIndex) marginEnd = Ui.dp(ctx, 8)
                }
                row.addView(chip, lp)
            }
        }
        render(selected)
    }

    /** 设置变更：换 configHash 重排，charOffset 锚定回原句（设计 §4.5，≤300ms 增量重排） */
    private fun changeConfig(newCfg: ReaderConfig, reflow: Boolean = true) {
        config = newCfg
        prefs.fontSizeSp = newCfg.fontSizeSp
        prefs.lineSpacing = newCfg.lineSpacing
        prefs.paraSpacing = newCfg.paraSpacing
        prefs.marginDp = newCfg.marginDp
        prefs.theme = newCfg.theme.name
        prefs.pageMode = when (newCfg.pageFlip) {
            PageFlipMode.SLIDE -> Prefs.PageModeSlide
            PageFlipMode.SCROLL -> Prefs.PageModeScroll
            PageFlipMode.NONE -> Prefs.PageModeNone
            else -> Prefs.PageModeCover
        }
        val anchor = readerView.currentCharOffset()
        readerView.config = newCfg
        readerView.computeMetrics()
        applyChrome()
        if (activePanel != null) {
            // 主题切换后刷新底部面板配色/选中态（保持展开状态）
            showPanel(activePanel!!, animate = false)
        }
        if (reflow) {
            loadChapter(chapterIdx, anchorOffset = anchor)
        } else {
            readerView.invalidate()
        }
    }

    // ---------- 弹层：书签列表（查看全部 / 跳转 / 删除 / 添加当前页） ----------

    private fun showBookmarks() {
        if (!isAdded) return
        val dlg = BottomSheetDialog(requireContext())
        val content = layoutInflater.inflate(R.layout.sheet_bookmarks, null)
        val list = content.findViewById<RecyclerView>(R.id.bookmark_list)
        val empty = content.findViewById<TextView>(R.id.tv_bookmark_empty)
        val tvCount = content.findViewById<TextView>(R.id.tv_bookmark_count)
        list.layoutManager = LinearLayoutManager(requireContext())
        val chapterTitles = toc.associate { it.uid to it.title }

        fun reload() {
            viewLifecycleOwner.lifecycleScope.launch {
                val rows = withContext(Dispatchers.IO) {
                    app.db.annotationDao().getByBook(bookId).filter { it.type == "bookmark" }
                }
                if (!isAdded || !dlg.isShowing) return@launch
                val items = rows.map { b ->
                    BookmarkItem(b, chapterTitles[b.chapterUid].orEmpty(), toc.indexOfFirst { it.uid == b.chapterUid })
                }
                tvCount.text = "共 ${items.size} 个书签"
                empty.isVisible = items.isEmpty()
                list.isVisible = items.isNotEmpty()
                list.adapter = BookmarkAdapter(
                    items,
                    onOpen = { item ->
                        dlg.dismiss()
                        if (item.chapterIdx < 0) {
                            snack("该章节已不存在")
                        } else {
                            recordOriginBeforeJump()
                            loadChapter(item.chapterIdx, anchorOffset = item.bookmark.startOff.coerceAtLeast(0))
                            hideBarsForJump()
                        }
                    },
                    onDelete = { item ->
                        viewLifecycleOwner.lifecycleScope.launch {
                            withContext(Dispatchers.IO) { app.db.annotationDao().delete(item.bookmark.id) }
                            snack("已删除书签")
                            reload()
                        }
                    },
                )
            }
        }

        content.findViewById<View>(R.id.btn_add_bookmark).setOnClickListener {
            viewLifecycleOwner.lifecycleScope.launch {
                val added = createBookmarkHere()
                if (!isAdded) return@launch
                snack(if (added) "已在当前页添加书签" else "当前位置已有书签")
                reload()
            }
        }

        dlg.setContentView(content)
        dlg.show()
        applySheetBg(dlg)
        reload()
    }

    /** 在当前 charOffset 落一条书签；同一位置已存在时不重复添加 */
    private suspend fun createBookmarkHere(): Boolean {
        val chapter = toc.getOrNull(chapterIdx) ?: return false
        val off = readerView.currentCharOffset()
        val summary = progressSummary()
        val hash = currentText.hashCode().toString()
        return withContext(Dispatchers.IO) {
            val exists = app.db.annotationDao().getByBook(bookId).any {
                it.type == "bookmark" && it.chapterUid == chapter.uid && kotlin.math.abs(it.startOff - off) <= 2
            }
            if (exists) return@withContext false
            app.db.annotationDao().insert(
                AnnotationEntity(
                    bookId = bookId, chapterUid = chapter.uid,
                    startOff = off, endOff = off,
                    contentHash = hash,
                    type = "bookmark", color = "amber",
                    content = summary, createdAt = System.currentTimeMillis()
                )
            )
            true
        }
    }

    /**
     * 工具栏「夜间模式 / 日间模式」：一键在「黑」与「日间主题」之间切换，
     * 不再按 白→绿→黄→黑 顺序轮播。切夜间前记住当前日间主题，切回时原样恢复。
     */
    private fun toggleNight() {
        val next = if (config.theme.dark) lastDayTheme else ReaderTheme.BLACK
        if (!config.theme.dark) lastDayTheme = config.theme
        changeConfig(config.withTheme(next), reflow = false)
    }

    companion object {
        private const val ARG_BOOK_ID = "bookId"
        private const val ARG_CHAPTER_UID = "chapterUid"
        private const val ARG_CHAR_OFFSET = "charOffset"
        fun newInstance(bookId: String, chapterUid: String? = null, charOffset: Int? = null): ReaderFragment = ReaderFragment().apply {
            arguments = Bundle().apply {
                putString(ARG_BOOK_ID, bookId)
                if (!chapterUid.isNullOrBlank()) putString(ARG_CHAPTER_UID, chapterUid)
                if (charOffset != null) putInt(ARG_CHAR_OFFSET, charOffset)
            }
        }
    }
}
