package com.onebook.reader.source

import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.google.android.material.button.MaterialButton
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.MainActivity
import com.onebook.reader.R
import com.onebook.reader.ui.common.CoverArt
import com.onebook.reader.ui.common.RemoteCover
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * 书籍详情（设计 §3.5）：元数据 + 目录预览 + 加入书架。
 * 加书不下载全文，只写书籍与目录行，正文按需拉取并缓存。
 */
class BookDetailActivity : AppCompatActivity() {

    private val app by lazy { application as App }

    private lateinit var content: LinearLayout
    private lateinit var btnAdd: MaterialButton
    private lateinit var tvTitle: TextView
    private lateinit var tvAuthor: TextView
    private lateinit var tvMeta: TextView
    private lateinit var tvIntro: TextView
    private lateinit var tocContainer: LinearLayout
    private lateinit var tvTocTitle: TextView

    private var source: BookSource? = null
    private var info: BookDetailInfo? = null
    private var toc: List<TocItem> = emptyList()
    private var addedBookId: String? = null
    private var loading = false
    private var loadSeq = 0
    private var candidates: List<SearchBook> = emptyList()
    private var activeIndex = 0
    private var sourceRow: LinearLayout? = null
    private var tvBadge: TextView? = null
    private var coverImage: ImageView? = null
    private var coverW = 0
    private var coverH = 0

    private var srcId = ""
    private var bookUrl = ""
    private var name = ""
    private var author = ""
    private var intro = ""
    private var kind = ""
    private var wordCount = ""
    private var lastChapter = ""
    private var sourceName = ""
    private var coverUrl = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_book_detail)
        srcId = intent.getStringExtra("sourceId").orEmpty()
        bookUrl = intent.getStringExtra("bookUrl").orEmpty()
        name = intent.getStringExtra("name").orEmpty()
        author = intent.getStringExtra("author").orEmpty()
        intro = intent.getStringExtra("intro").orEmpty()
        kind = intent.getStringExtra("kind").orEmpty()
        wordCount = intent.getStringExtra("wordCount").orEmpty()
        lastChapter = intent.getStringExtra("lastChapter").orEmpty()
        sourceName = intent.getStringExtra("sourceName").orEmpty()
        coverUrl = intent.getStringExtra("coverUrl").orEmpty()

        candidates = parseCandidates(intent.getStringExtra("candidates"))
        if (candidates.isNotEmpty()) {
            val idx = candidates.indexOfFirst { it.sourceId == srcId && it.bookUrl == bookUrl }
            activeIndex = if (idx >= 0) idx else 0
            applyCandidate(activeIndex)
        } else if (srcId.isNotBlank() || bookUrl.isNotBlank()) {
            candidates = listOf(
                SearchBook(
                    name = name, author = author, kind = kind, wordCount = wordCount,
                    lastChapter = lastChapter, intro = intro, bookUrl = bookUrl,
                    sourceId = srcId, sourceName = sourceName,
                )
            )
        }

        content = findViewById(R.id.content)
        findViewById<View>(R.id.btn_back).setOnClickListener { finish() }
        findViewById<TextView>(R.id.tv_title).text = "书籍详情"
        val tvAction = findViewById<TextView>(R.id.tv_action)
        tvAction.visibility = View.VISIBLE
        tvAction.text = "重新加载"
        tvAction.setOnClickListener { loadDetail() }

        buildHeader()
        loadDetail()
    }

    private fun applyCandidate(i: Int) {
        val c = candidates.getOrNull(i) ?: return
        activeIndex = i
        srcId = c.sourceId
        bookUrl = c.bookUrl
        name = c.name
        author = c.author
        intro = c.intro
        kind = c.kind
        wordCount = c.wordCount
        lastChapter = c.lastChapter
        sourceName = c.sourceName
        coverUrl = c.coverUrl
        renderCover()
    }

    private fun renderHeaderFields() {
        if (!::tvTitle.isInitialized) return
        tvTitle.text = name.ifBlank { "未命名" }
        tvAuthor.text = "作者：${author.ifBlank { "佚名" }}"
        tvMeta.text = listOf(kind, wordCount, lastChapter.takeIf { it.isNotBlank() }?.let { "最新：$it" })
            .filterNotNull().filter { it.isNotBlank() }.joinToString(" · ")
            .ifBlank { "书源：${sourceName.ifBlank { "未知" }}" }
        tvIntro.text = intro.ifBlank { "暂无简介，加载详情后自动补全。" }
        tvBadge?.text = "书源 · ${sourceName.ifBlank { "未知" }}"
        renderCover()
    }

    private fun renderCover() {
        val iv = coverImage ?: return
        val w = coverW.takeIf { it > 0 } ?: return
        val h = coverH.takeIf { it > 0 } ?: return
        RemoteCover.load(coverUrl, iv) {
            CoverArt.render(
                name.ifBlank { "未命名" }, author, SourceRepository.coverColorFor(bookUrl.ifBlank { name }),
                "source", w, h, bookUrl
            )
        }
    }

    private fun buildSourceSelector() {
        if (candidates.size <= 1) return
        val label = Ui.text(this, "可选书源 ${candidates.size} 个 · 点击切换（阅读进度共享）", 12f, 0xFF78787A.toInt()).apply {
            setPadding(0, Ui.dp(this@BookDetailActivity, 12), 0, Ui.dp(this@BookDetailActivity, 6))
        }
        content.addView(label)
        val scroll = HorizontalScrollView(this).apply { isHorizontalScrollBarEnabled = false }
        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        sourceRow = row
        scroll.addView(row)
        content.addView(scroll)
        renderSourceChips()
    }

    private fun renderSourceChips() {
        val row = sourceRow ?: return
        row.removeAllViews()
        val h = Ui.dp(this, 34)
        candidates.forEachIndexed { i, c ->
            val selected = i == activeIndex
            val chip = TextView(this).apply {
                text = c.sourceName.ifBlank { "书源${i + 1}" }
                textSize = 12f
                gravity = Gravity.CENTER
                includeFontPadding = false
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                setTextColor(if (selected) 0xFFFFFFFF.toInt() else 0xFF4A6C87.toInt())
                background = GradientDrawable().apply {
                    cornerRadius = h / 2f
                    setColor(if (selected) 0xFF4A6C87.toInt() else 0xFFE7F1FA.toInt())
                }
                setPadding(Ui.dp(this@BookDetailActivity, 14), 0, Ui.dp(this@BookDetailActivity, 14), 0)
                isClickable = true
                isFocusable = true
                setOnClickListener { if (i != activeIndex) switchCandidate(i) }
            }
            row.addView(chip, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, h
            ).apply { marginEnd = Ui.dp(this@BookDetailActivity, 8) })
        }
    }

    private fun switchCandidate(i: Int) {
        applyCandidate(i)
        info = null
        toc = emptyList()
        source = null
        addedBookId = null
        renderHeaderFields()
        renderSourceChips()
        tvTocTitle.text = "目录"
        setTocMessage("正在加载「${sourceName.ifBlank { name }}」的详情与目录…", retry = false)
        loadDetail()
    }

    private fun buildHeader() {
        val density = resources.displayMetrics.density
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
        }
        coverW = (86 * density).toInt()
        coverH = (116 * density).toInt()
        val cover = ImageView(this).apply {
            layoutParams = LinearLayout.LayoutParams(coverW, coverH)
            scaleType = ImageView.ScaleType.CENTER_CROP
            setImageBitmap(
                CoverArt.render(
                    name.ifBlank { "未命名" }, author, SourceRepository.coverColorFor(bookUrl.ifBlank { name }),
                    "source", coverW, coverH, bookUrl
                )
            )
        }
        coverImage = cover
        header.addView(cover)
        renderCover()

        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = (14 * density).toInt()
            }
        }
        tvTitle = Ui.text(this, name.ifBlank { "未命名" }, 19f, 0xFF191919.toInt(), bold = true).apply {
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        tvAuthor = Ui.text(this, "作者：${author.ifBlank { "佚名" }}", 13f, 0xFF5C5A55.toInt()).apply {
            setPadding(0, Ui.dp(this@BookDetailActivity, 6), 0, 0)
        }
        tvMeta = Ui.text(
            this,
            listOf(kind, wordCount, lastChapter.takeIf { it.isNotBlank() }?.let { "最新：$it" })
                .filterNotNull().filter { it.isNotBlank() }.joinToString(" · ").ifBlank { "书源：${sourceName.ifBlank { "未知" }}" },
            12f, 0xFF78787A.toInt()
        ).apply {
            setPadding(0, Ui.dp(this@BookDetailActivity, 6), 0, 0)
            setLineSpacing(0f, 1.15f)
        }
        val badge = Ui.text(this, "书源 · ${sourceName.ifBlank { "未知" }}", 10f, 0xFF4A6C87.toInt()).apply {
            background = resources.getDrawable(R.drawable.bg_brand_tint, null)
            setPadding(Ui.dp(this@BookDetailActivity, 6), Ui.dp(this@BookDetailActivity, 2), Ui.dp(this@BookDetailActivity, 6), Ui.dp(this@BookDetailActivity, 2))
        }
        tvBadge = badge
        val badgeRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, Ui.dp(this@BookDetailActivity, 8), 0, 0)
        }
        badgeRow.addView(badge)
        col.addView(tvTitle)
        col.addView(tvAuthor)
        col.addView(tvMeta)
        col.addView(badgeRow)
        header.addView(col)
        content.addView(header)
        buildSourceSelector()

        btnAdd = MaterialButton(this).apply {
            text = "加入书架"
            textSize = 15f
            isAllCaps = false
            typeface = Typeface.DEFAULT_BOLD
            cornerRadius = Ui.dp(this@BookDetailActivity, 12)
            setBackgroundColor(0xFF0C7FD9.toInt())
            setTextColor(0xFFFFFFFF.toInt())
            // 已在书架时按钮就是「开始阅读」，直接进阅读器；只有未加入时才走加入/同步流程
            setOnClickListener {
                val id = addedBookId
                if (id != null) openReader(id) else onAddClicked()
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this@BookDetailActivity, 48)
            ).apply { topMargin = Ui.dp(this@BookDetailActivity, 16) }
        }
        content.addView(btnAdd)

        content.addView(Ui.sectionLabel(this, "简介"))
        tvIntro = Ui.text(this, intro.ifBlank { "暂无简介，加载详情后自动补全。" }, 13f, 0xFF5C5A55.toInt()).apply {
            setLineSpacing(0f, 1.3f)
            maxLines = 5
            ellipsize = android.text.TextUtils.TruncateAt.END
            setOnClickListener { maxLines = if (maxLines > 5) 5 else 30 }
        }
        content.addView(tvIntro)

        tvTocTitle = Ui.sectionLabel(this, "目录")
        content.addView(tvTocTitle)
        tocContainer = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        content.addView(tocContainer)
    }

    private fun loadDetail() {
        val seq = ++loadSeq
        loading = true
        lifecycleScope.launch {
            val requestedSrc = srcId
            val requestedBookUrl = bookUrl
            val requestedName = name
            val requestedAuthor = author
            val requestedIntro = intro
            val requestedKind = kind
            val requestedWord = wordCount
            val requestedLast = lastChapter
            val entity = withContext(Dispatchers.IO) { app.db.bookSourceDao().getById(requestedSrc) }
            val sc = entity?.let { BookSource.fromEntity(it) }
            if (seq != loadSeq) return@launch
            if (sc == null) {
                loading = false
                tvTocTitle.text = "目录"
                setTocMessage("书源不存在或已被删除，无法加载目录。", retry = false)
                btnAdd.isEnabled = false
                return@launch
            }
            source = sc
            if (sourceName.isBlank()) sourceName = sc.name
            setTocMessage("正在加载书籍详情与目录…", retry = false)

            val result = withContext(Dispatchers.IO) {
                runCatching {
                    val fallback = SearchBook(
                        requestedName, requestedAuthor, requestedKind, requestedWord,
                        requestedLast, requestedIntro, coverUrl, requestedBookUrl, sc.url, sc.name
                    )
                    val detail = app.sourceRepo.bookInfo(sc, requestedBookUrl, fallback)
                    val tocUrl = detail.tocUrl.ifBlank { requestedBookUrl }
                    val list = app.sourceRepo.toc(sc, tocUrl)
                    val existing = app.sourceRepo.findExistingSourceBook(
                        detail.name.ifBlank { requestedName }, detail.author.ifBlank { requestedAuthor }
                    )
                    Triple(detail, list, existing?.bookId)
                }
            }
            if (seq != loadSeq) return@launch
            loading = false
            result.onSuccess { (detail, list, existingId) ->
                info = detail
                toc = list
                addedBookId = existingId
                btnAdd.isEnabled = true
                btnAdd.text = if (existingId != null) "开始阅读" else "加入书架"
                applyDetail(detail)
                renderToc()
            }.onFailure { e ->
                setTocMessage("加载失败：${e.message ?: "网络错误"}", retry = true)
            }
        }
    }

    private fun applyDetail(d: BookDetailInfo) {
        if (d.name.isNotBlank()) tvTitle.text = d.name
        if (d.author.isNotBlank()) tvAuthor.text = "作者：${d.author}"
        val meta = listOf(d.kind, d.wordCount, d.lastChapter.let { if (it.isNotBlank()) "最新：$it" else "" })
            .filter { it.isNotBlank() }.joinToString(" · ")
        if (meta.isNotBlank()) tvMeta.text = meta
        if (d.intro.isNotBlank()) tvIntro.text = d.intro
        if (d.coverUrl.isNotBlank() && d.coverUrl != coverUrl) {
            coverUrl = d.coverUrl
            renderCover()
        }
    }

    private fun renderToc() {
        tocContainer.removeAllViews()
        tvTocTitle.text = "目录 · 共 ${toc.size} 章"
        if (toc.isEmpty()) {
            setTocMessage("该书籍没有解析到目录，可到书源编辑页检查 ruleToc。", retry = true)
            return
        }
        val limit = minOf(toc.size, 30)
        for (i in 0 until limit) {
            val row = TextView(this).apply {
                text = "${i + 1}. ${toc[i].title}"
                textSize = 14f
                setTextColor(0xFF191919.toInt())
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
                setPadding(0, Ui.dp(this@BookDetailActivity, 10), 0, Ui.dp(this@BookDetailActivity, 10))
            }
            tocContainer.addView(row)
            if (i < limit - 1) tocContainer.addView(divider())
        }
        if (toc.size > limit) {
            tocContainer.addView(Ui.text(this, "…… 还有 ${toc.size - limit} 章，加入书架后可在目录中查看全部", 12f, 0xFF9A968E.toInt()).apply {
                setPadding(0, Ui.dp(this@BookDetailActivity, 10), 0, 0)
            })
        }
    }

    private fun setTocMessage(msg: String, retry: Boolean) {
        tocContainer.removeAllViews()
        val tv = Ui.text(this, msg, 13f, 0xFF78787A.toInt()).apply {
            setLineSpacing(0f, 1.2f)
            setPadding(0, Ui.dp(this@BookDetailActivity, 8), 0, 0)
        }
        tocContainer.addView(tv)
        if (retry) {
            val btn = MaterialButton(this).apply {
                text = "重试加载"
                textSize = 13f
                isAllCaps = false
                cornerRadius = Ui.dp(this@BookDetailActivity, 10)
                setBackgroundColor(0xFFE7F1FA.toInt())
                setTextColor(0xFF0C7FD9.toInt())
                setOnClickListener { loadDetail() }
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT, Ui.dp(this@BookDetailActivity, 40)
                ).apply { topMargin = Ui.dp(this@BookDetailActivity, 10) }
            }
            tocContainer.addView(btn)
        }
    }

    private fun divider(): View = View(this).apply {
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this@BookDetailActivity, 8))
    }

    private fun onAddClicked() {
        val sc = source
        if (sc == null) {
            Ui.snack(btnAdd, "书源不可用，请重新加载")
            return
        }
        if (toc.isEmpty()) {
            Ui.snack(btnAdd, "目录为空，请先重新加载")
            return
        }
        val detail = info ?: BookDetailInfo(
            name = name, author = author, kind = kind, wordCount = wordCount,
            lastChapter = lastChapter, intro = intro, bookUrl = bookUrl,
        )
        val wasOnShelf = addedBookId != null
        val activeSrc = srcId
        val activeUrl = bookUrl
        val activeInfo = detail
        val activeToc = toc
        val allCandidates = candidates
        btnAdd.isEnabled = false
        lifecycleScope.launch {
            Ui.snack(btnAdd, if (wasOnShelf) "正在同步书源与阅读进度…" else "正在加入书架…")
            val r = withContext(Dispatchers.IO) {
                runCatching { app.sourceRepo.addToShelf(sc, activeUrl, activeInfo, activeToc, allCandidates) }
            }
            btnAdd.isEnabled = true
            r.onSuccess { bookId ->
                addedBookId = bookId
                btnAdd.text = "开始阅读"
                if (wasOnShelf) {
                    MaterialAlertDialogBuilder(this@BookDetailActivity)
                        .setTitle("书源已切换")
                        .setMessage("《${activeInfo.name.ifBlank { name }}》已使用「${sc.name}」书源，原有阅读进度已按章节自动同步。")
                        .setPositiveButton("继续阅读") { _, _ -> openReader(bookId) }
                        .setNegativeButton("留在本页", null)
                        .show()
                } else {
                    MaterialAlertDialogBuilder(this@BookDetailActivity)
                        .setTitle("已加入书架")
                        .setMessage("《${activeInfo.name.ifBlank { name }}》共 ${activeToc.size} 章。\n合并了 ${allCandidates.size.coerceAtLeast(1)} 个书源，之后可随时切换书源，阅读进度保持一致。")
                        .setPositiveButton("开始阅读") { _, _ -> openReader(bookId) }
                        .setNegativeButton("留在本页", null)
                        .show()
                }
            }.onFailure {
                MaterialAlertDialogBuilder(this@BookDetailActivity)
                    .setTitle("操作失败")
                    .setMessage(it.message ?: "未知错误")
                    .setPositiveButton("知道了", null)
                    .show()
            }
        }
    }

    private fun openReader(bookId: String) {
        startActivity(Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(MainActivity.EXTRA_OPEN_BOOK, bookId)
        })
        finish()
    }

    companion object {
        fun start(
            ctx: Context,
            sourceId: String,
            bookUrl: String,
            name: String = "",
            author: String = "",
            intro: String = "",
            kind: String = "",
            wordCount: String = "",
            lastChapter: String = "",
            sourceName: String = "",
            coverUrl: String = "",
            candidates: List<SearchBook> = emptyList(),
        ) {
            ctx.startActivity(Intent(ctx, BookDetailActivity::class.java).apply {
                putExtra("sourceId", sourceId)
                putExtra("bookUrl", bookUrl)
                putExtra("name", name)
                putExtra("author", author)
                putExtra("intro", intro)
                putExtra("kind", kind)
                putExtra("wordCount", wordCount)
                putExtra("lastChapter", lastChapter)
                putExtra("sourceName", sourceName)
                putExtra("coverUrl", coverUrl)
                if (candidates.size > 1) putExtra("candidates", encodeCandidates(candidates))
            })
        }

        fun encodeCandidates(list: List<SearchBook>): String {
            val arr = JSONArray()
            list.forEach { b ->
                arr.put(JSONObject().apply {
                    put("name", b.name)
                    put("author", b.author)
                    put("kind", b.kind)
                    put("wordCount", b.wordCount)
                    put("lastChapter", b.lastChapter)
                    put("intro", b.intro)
                    put("coverUrl", b.coverUrl)
                    put("bookUrl", b.bookUrl)
                    put("sourceId", b.sourceId)
                    put("sourceName", b.sourceName)
                })
            }
            return arr.toString()
        }

        private fun parseCandidates(json: String?): List<SearchBook> {
            if (json.isNullOrBlank()) return emptyList()
            return runCatching {
                val arr = JSONArray(json)
                (0 until arr.length()).mapNotNull { i ->
                    val o = arr.optJSONObject(i) ?: return@mapNotNull null
                    SearchBook(
                        name = o.optString("name"),
                        author = o.optString("author"),
                        kind = o.optString("kind"),
                        wordCount = o.optString("wordCount"),
                        lastChapter = o.optString("lastChapter"),
                        intro = o.optString("intro"),
                        coverUrl = o.optString("coverUrl"),
                        bookUrl = o.optString("bookUrl"),
                        sourceId = o.optString("sourceId"),
                        sourceName = o.optString("sourceName"),
                    )
                }
            }.getOrDefault(emptyList())
        }
    }
}
