package com.onebook.reader.ui.sources

import android.content.ClipboardManager
import android.content.Context
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.text.TextUtils
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.HorizontalScrollView
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.PopupMenu
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.button.MaterialButton
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.materialswitch.MaterialSwitch
import com.onebook.reader.App
import com.onebook.reader.MainActivity
import com.onebook.reader.R
import com.onebook.reader.data.BookSourceEntity
import com.onebook.reader.source.BookDetailActivity
import com.onebook.reader.source.BookSource
import com.onebook.reader.source.ExploreCategory
import com.onebook.reader.source.SearchActivity
import com.onebook.reader.source.SearchBook
import com.onebook.reader.source.SourceEditActivity
import com.onebook.reader.source.SourceExplore
import com.onebook.reader.source.SourceHealth
import com.onebook.reader.source.SourceImportOutcome
import com.onebook.reader.source.SourceRepository
import com.onebook.reader.ui.common.CoverArt
import com.onebook.reader.ui.common.RemoteCover
import com.onebook.reader.ui.common.ImportFlow
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import java.util.concurrent.ConcurrentHashMap

/**
 * 书源 Tab：
 * - 书城（默认）：聚合所有启用书源的发现页（exploreUrl + ruleExplore）热门/最新书籍，网格展示，点击进详情；
 *   可按书源 / 栏目筛选，「换一批」翻页追加。
 * - 书源管理：列表、启停、健康度、导入、新建与三段测试入口。
 */
class SourcesFragment : Fragment() {

    private val app by lazy { requireActivity().application as App }
    private lateinit var rv: RecyclerView
    private lateinit var emptyView: View
    private lateinit var tvSub: TextView
    private lateinit var tvTitle: TextView
    private lateinit var tvTabStore: TextView
    private lateinit var tvTabManage: TextView
    private lateinit var storeContainer: View
    private lateinit var manageContainer: View
    private lateinit var hsSources: HorizontalScrollView
    private lateinit var hsCategories: HorizontalScrollView
    private lateinit var rowSourceChips: LinearLayout
    private lateinit var rowCategoryChips: LinearLayout
    private lateinit var tvStoreStatus: TextView
    private lateinit var tvStoreAction: TextView
    private lateinit var rvStore: RecyclerView
    private lateinit var storeEmpty: View
    private lateinit var tvStoreEmptyTitle: TextView
    private lateinit var tvStoreEmptySub: TextView
    private lateinit var btnStoreRetry: MaterialButton

    private val adapter = SourceAdapter()
    private val storeAdapter = StoreAdapter()
    private val testingIds = LinkedHashSet<String>()
    private var lastSources: List<BookSourceEntity> = emptyList()
    private var mode = MODE_STORE

    // ===== 书城（发现页聚合）状态 =====
    private var eligible: List<BookSourceEntity> = emptyList()
    private var storeSourceSig = ""
    private val categoryCache = ConcurrentHashMap<String, List<ExploreCategory>>()
    private var selectedSourceId: String? = null // null = 全部书源
    private var categories: List<ExploreCategory> = emptyList()
    private var selectedCategoryIdx = 0
    private var storePage = 1
    private val storeBooks = ArrayList<SearchBook>()
    private val storeKeys = HashSet<String>()
    private val storeFailures = LinkedHashMap<String, String>()
    private var storeJob: Job? = null
    private var storeEmptyAction: (() -> Unit)? = null

    private data class StoreSourceResult(
        val sourceName: String,
        val books: List<SearchBook>,
        val error: String? = null,
        val categoryTitle: String = "",
    )

    // 点击导入直接打开本地文件选择器（ACTION_GET_CONTENT 对国产 ROM 文件管理器兼容性更好）
    private val pickSourceFile = registerForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if (uri != null) readAndImport(uri)
    }

    // 部分精简系统没有 GET_CONTENT 文件选择器时回退到 SAF
    private val pickSourceFileSaf = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) readAndImport(uri)
    }

    override fun onCreateView(
        inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_sources, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        rv = view.findViewById(R.id.rv_sources)
        emptyView = view.findViewById(R.id.empty_state)
        tvSub = view.findViewById(R.id.tv_sources_sub)
        tvTitle = view.findViewById(R.id.tv_sources_title)
        tvTabStore = view.findViewById(R.id.tv_tab_store)
        tvTabManage = view.findViewById(R.id.tv_tab_manage)
        storeContainer = view.findViewById(R.id.store_container)
        manageContainer = view.findViewById(R.id.manage_container)
        hsSources = view.findViewById(R.id.hs_sources)
        hsCategories = view.findViewById(R.id.hs_categories)
        rowSourceChips = view.findViewById(R.id.row_source_chips)
        rowCategoryChips = view.findViewById(R.id.row_category_chips)
        tvStoreStatus = view.findViewById(R.id.tv_store_status)
        tvStoreAction = view.findViewById(R.id.tv_store_action)
        rvStore = view.findViewById(R.id.rv_store)
        storeEmpty = view.findViewById(R.id.store_empty)
        tvStoreEmptyTitle = view.findViewById(R.id.tv_store_empty_title)
        tvStoreEmptySub = view.findViewById(R.id.tv_store_empty_sub)
        btnStoreRetry = view.findViewById(R.id.btn_store_retry)

        rv.layoutManager = LinearLayoutManager(requireContext())
        rv.adapter = adapter

        rvStore.layoutManager = GridLayoutManager(requireContext(), 3)
        rvStore.adapter = storeAdapter
        rvStore.addItemDecoration(object : RecyclerView.ItemDecoration() {
            override fun getItemOffsets(
                outRect: Rect, v: View, parent: RecyclerView, state: RecyclerView.State
            ) {
                val pos = parent.getChildAdapterPosition(v)
                if (pos == RecyclerView.NO_POSITION) return
                val gap = Ui.dp(requireContext(), 10)
                when (pos % 3) {
                    0 -> outRect.right = gap
                    1 -> { outRect.left = gap / 2; outRect.right = gap / 2 }
                    else -> outRect.left = gap
                }
            }
        })

        tvTabStore.setOnClickListener { switchMode(MODE_STORE) }
        tvTabManage.setOnClickListener { switchMode(MODE_MANAGE) }
        tvStoreAction.setOnClickListener { loadStore(reset = false, nextPage = true) }
        tvStoreStatus.setOnClickListener { showStoreFailures() }
        btnStoreRetry.setOnClickListener {
            val action = storeEmptyAction
            if (action != null) action() else loadStore(reset = true)
        }

        view.findViewById<ImageButton>(R.id.btn_search).setOnClickListener {
            SearchActivity.start(requireContext())
        }
        view.findViewById<ImageButton>(R.id.btn_import_source).apply {
            setOnClickListener { openSourceFilePicker() }
            setOnLongClickListener {
                importFromClipboard()
                true
            }
        }
        view.findViewById<ImageButton>(R.id.btn_add_source).setOnClickListener {
            SourceEditActivity.start(requireContext())
        }
        view.findViewById<View>(R.id.btn_empty_import).apply {
            setOnClickListener { openSourceFilePicker() }
            setOnLongClickListener {
                importFromClipboard()
                true
            }
        }
        view.findViewById<View>(R.id.btn_empty_add).setOnClickListener {
            SourceEditActivity.start(requireContext())
        }

        applyMode()

        viewLifecycleOwner.lifecycleScope.launch {
            app.db.bookSourceDao().observeAll().collect { list ->
                lastSources = list
                adapter.submit(list, testingIds)
                emptyView.isVisible = list.isEmpty()
                rv.isVisible = list.isNotEmpty()
                tvSub.text = "共 ${list.size} 个 · 启用 ${list.count { it.enabled }} 个"
                updateStoreSources(list)
                maybeAutoProbe(list)
            }
        }
    }

    override fun onDestroyView() {
        storeJob?.cancel()
        super.onDestroyView()
    }

    // ==================== 模式切换 ====================

    private fun switchMode(m: Int) {
        if (mode == m) return
        mode = m
        applyMode()
    }

    private fun applyMode() {
        storeContainer.isVisible = mode == MODE_STORE
        manageContainer.isVisible = mode == MODE_MANAGE
        tvTitle.text = if (mode == MODE_STORE) "书城" else "书源"
        styleTab(tvTabStore, mode == MODE_STORE)
        styleTab(tvTabManage, mode == MODE_MANAGE)
    }

    private fun styleTab(tv: TextView, selected: Boolean) {
        val ctx = context ?: return
        tv.background = if (selected) {
            GradientDrawable().apply {
                cornerRadius = Ui.dp(ctx, 10).toFloat()
                setColor(ContextCompat.getColor(ctx, R.color.brand_primary))
            }
        } else {
            null
        }
        tv.setTextColor(
            ContextCompat.getColor(ctx, if (selected) R.color.text_on_brand else R.color.text_secondary)
        )
        tv.setTypeface(null, if (selected) Typeface.BOLD else Typeface.NORMAL)
    }

    // ==================== 书城（发现页聚合） ====================

    private fun hasExplore(e: BookSourceEntity): Boolean =
        runCatching { BookSource.fromEntity(e).exploreUrl.isNotBlank() }.getOrDefault(false)

    private fun categoriesFor(sc: BookSource): List<ExploreCategory> {
        categoryCache[sc.url]?.let { return it }
        val cats = runCatching { SourceExplore.categories(sc) }.getOrDefault(emptyList())
        categoryCache[sc.url] = cats
        return cats
    }

    private fun categoriesForId(id: String): List<ExploreCategory> {
        val e = lastSources.firstOrNull { it.id == id } ?: return emptyList()
        return categoriesFor(BookSource.fromEntity(e))
    }

    /** 书源列表变化时刷新书城：只有启用且带发现页规则的书源参与聚合 */
    private fun updateStoreSources(list: List<BookSourceEntity>) {
        val next = list.filter { it.enabled && hasExplore(it) }
        val sig = next.joinToString("|") { it.id + "#" + it.name + "#" + it.json.hashCode() }
        if (sig == storeSourceSig) return
        storeSourceSig = sig
        eligible = next
        categoryCache.clear()
        if (selectedSourceId != null && next.none { it.id == selectedSourceId }) {
            selectedSourceId = null
            categories = emptyList()
            selectedCategoryIdx = 0
        }
        renderSourceChips()
        if (selectedSourceId != null) {
            val id = selectedSourceId!!
            categories = emptyList()
            selectedCategoryIdx = 0
            renderCategoryChips()
            viewLifecycleOwner.lifecycleScope.launch {
                val cats = withContext(Dispatchers.IO) { categoriesForId(id) }
                if (selectedSourceId != id || !isAdded) return@launch
                categories = cats
                selectedCategoryIdx = SourceExplore.defaultIndex(cats).coerceAtLeast(0)
                renderCategoryChips()
                loadStore(reset = true)
            }
        } else {
            categories = emptyList()
            selectedCategoryIdx = 0
            renderCategoryChips()
            loadAllCategoryChips()
            loadStore(reset = true)
        }
    }

    /** 「全部书源」：合并所有可用书源的栏目名（去重保序），首个为「推荐」（各书源默认热门/最新栏目） */
    private fun loadAllCategoryChips() {
        val list = eligible
        if (list.isEmpty()) return
        viewLifecycleOwner.lifecycleScope.launch {
            val titles = withContext(Dispatchers.IO) {
                val seen = LinkedHashSet<String>()
                for (e in list) {
                    val sc = runCatching { BookSource.fromEntity(e) }.getOrNull() ?: continue
                    categoriesFor(sc).forEach { c -> if (c.title.isNotBlank()) seen.add(c.title.trim()) }
                }
                seen.toList()
            }
            if (!isAdded || selectedSourceId != null) return@launch
            if (titles.isEmpty()) return@launch
            val curTitle = categories.getOrNull(selectedCategoryIdx)?.title
            val merged = ArrayList<ExploreCategory>(titles.size + 1)
            merged.add(ExploreCategory(ALL_DEFAULT_TITLE, ""))
            titles.forEach { merged.add(ExploreCategory(it, "")) }
            categories = merged
            val idx = if (curTitle == null || curTitle == ALL_DEFAULT_TITLE) 0
            else merged.indexOfFirst { it.title == curTitle }.let { if (it >= 0) it else 0 }
            selectedCategoryIdx = idx
            renderCategoryChips()
        }
    }

    private fun renderSourceChips() {
        val ctx = context ?: return
        rowSourceChips.removeAllViews()
        hsSources.isVisible = eligible.isNotEmpty()
        if (eligible.isEmpty()) return
        rowSourceChips.addView(makeStoreChip(ctx, "全部书源", selectedSourceId == null) { selectSource(null) })
        eligible.forEach { e ->
            rowSourceChips.addView(
                makeStoreChip(ctx, e.name.ifBlank { e.url }, selectedSourceId == e.id) { selectSource(e.id) }
            )
        }
    }

    private fun renderCategoryChips() {
        val ctx = context ?: return
        rowCategoryChips.removeAllViews()
        val show = categories.isNotEmpty() && (selectedSourceId != null || categories.size > 1)
        hsCategories.isVisible = show
        if (!show) return
        categories.forEachIndexed { i, c ->
            rowCategoryChips.addView(
                makeStoreChip(ctx, c.title, i == selectedCategoryIdx) {
                    if (i != selectedCategoryIdx) {
                        selectedCategoryIdx = i
                        renderCategoryChips()
                        loadStore(reset = true)
                    }
                }
            )
        }
    }

    private fun makeStoreChip(ctx: Context, label: String, selected: Boolean, onClick: () -> Unit): TextView {
        val tv = Ui.makeChip(ctx, label, selected, onClick = onClick)
        tv.layoutParams = LinearLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT, Ui.dp(ctx, 34)
        ).apply { marginEnd = Ui.dp(ctx, 8) }
        return tv
    }

    private fun selectSource(id: String?) {
        if (selectedSourceId == id) return
        selectedSourceId = id
        storePage = 1
        storeBooks.clear()
        storeKeys.clear()
        storeFailures.clear()
        storeAdapter.notifyDataSetChanged()
        storeEmpty.isVisible = false
        rvStore.isVisible = true
        rvStore.scrollToPosition(0)
        renderSourceChips()
        categories = emptyList()
        selectedCategoryIdx = 0
        renderCategoryChips()
        if (id == null) {
            loadAllCategoryChips()
            loadStore(reset = true)
        } else {
            tvStoreStatus.text = "正在读取书源栏目…"
            viewLifecycleOwner.lifecycleScope.launch {
                val cats = withContext(Dispatchers.IO) { categoriesForId(id) }
                if (selectedSourceId != id || !isAdded) return@launch
                categories = cats
                selectedCategoryIdx = SourceExplore.defaultIndex(cats).coerceAtLeast(0)
                renderCategoryChips()
                loadStore(reset = true)
            }
        }
    }

    private fun showStoreFailures() {
        if (storeFailures.isEmpty() || !isAdded) return
        MaterialAlertDialogBuilder(requireContext())
            .setTitle("以下书源暂不可用")
            .setMessage(storeFailures.entries.joinToString("\n\n") { (name, err) -> "$name：$err" })
            .setPositiveButton("知道了", null)
            .show()
    }

    private fun showStoreEmpty(title: String, sub: String, actionLabel: String? = null, action: (() -> Unit)? = null) {
        if (!::storeEmpty.isInitialized) return
        storeEmpty.isVisible = true
        rvStore.isVisible = false
        tvStoreEmptyTitle.text = title
        tvStoreEmptySub.text = sub
        tvStoreEmptySub.isVisible = sub.isNotBlank()
        storeEmptyAction = action
        btnStoreRetry.isVisible = actionLabel != null
        if (actionLabel != null) btnStoreRetry.text = actionLabel
    }

    private fun loadStore(reset: Boolean, nextPage: Boolean = false) {
        if (!isAdded || view == null) return
        storeJob?.cancel()
        if (reset) {
            storePage = 1
            storeBooks.clear()
            storeKeys.clear()
            storeFailures.clear()
        } else if (nextPage) {
            storePage += 1
        }
        val page = storePage
        val srcSel = selectedSourceId
        val catIdx = selectedCategoryIdx
        val catTitle = if (srcSel == null) {
            categories.getOrNull(catIdx)?.title?.takeIf { it != ALL_DEFAULT_TITLE }
        } else null
        val baseTargets = if (srcSel == null) eligible else eligible.filter { it.id == srcSel }
        // 全部书源 + 指定类型：只请求确实有这个栏目的书源，其余静默跳过
        val targets = if (srcSel == null && catTitle != null) {
            baseTargets.filter { e ->
                val sc = runCatching { BookSource.fromEntity(e) }.getOrNull()
                val cats = sc?.let { categoryCache[it.url] }
                cats?.any { it.title.trim() == catTitle } ?: false
            }
        } else baseTargets
        if (targets.isEmpty()) {
            storeAdapter.notifyDataSetChanged()
            tvStoreStatus.text = ""
            tvStoreAction.isVisible = false
            if (srcSel == null && catTitle != null) {
                showStoreEmpty(
                    "没有书源包含「$catTitle」栏目",
                    "可用的书源里暂时没有这个类型，换一个类型或选择具体书源试试。",
                    "查看推荐",
                ) {
                    selectedCategoryIdx = 0
                    renderCategoryChips()
                    loadStore(reset = true)
                }
            } else {
                showStoreEmpty(
                    "还没有可展示的书源",
                    "导入带「发现页规则（exploreUrl）」的书源并启用后，这里会自动展示各书源的最新 / 热门书籍；也可以直接搜索。",
                    "导入书源",
                ) { openSourceFilePicker() }
            }
            return
        }

        storeEmpty.isVisible = false
        rvStore.isVisible = true
        tvStoreAction.isVisible = false
        tvStoreStatus.text = if (reset) "正在加载书城的书籍…" else "正在加载更多…"
        if (reset) {
            storeAdapter.notifyDataSetChanged()
            rvStore.scrollToPosition(0)
        }

        storeJob = viewLifecycleOwner.lifecycleScope.launch {
            val channel = Channel<StoreSourceResult>(Channel.UNLIMITED)
            val workers = launch(Dispatchers.IO) {
                try {
                    coroutineScope {
                        for (e in targets) launch {
                            val label = e.name.ifBlank { e.url }
                            val forced = if (srcSel == null) null else catIdx
                            val r = withTimeoutOrNull(18000) { fetchSource(e, page, forced, catTitle) }
                                ?: StoreSourceResult(label, emptyList(), "请求超时（18 秒）")
                            channel.send(r)
                        }
                    }
                } finally {
                    channel.close()
                }
            }
            var okCount = 0
            var newCount = 0
            for (r in channel) {
                if (r.error != null) {
                    storeFailures[r.sourceName] = r.error
                } else if (r.books.isEmpty()) {
                    storeFailures[r.sourceName] = "列表规则命中 0 条（栏目可能为空或站点改版）"
                } else {
                    okCount++
                    newCount += mergeBooks(r.books)
                }
                if (storeBooks.isNotEmpty()) {
                    storeEmpty.isVisible = false
                    rvStore.isVisible = true
                    storeAdapter.notifyDataSetChanged()
                }
                val done = okCount + storeFailures.size
                tvStoreStatus.text = "正在加载 $done/${targets.size} 个书源…已返回 ${storeBooks.size} 本"
            }
            workers.join()

            if (storeBooks.isEmpty()) {
                val detail = storeFailures.entries.joinToString("\n") { "${it.key}：${it.value}" }
                showStoreEmpty(
                    "书城暂时没有返回书籍",
                    if (detail.isBlank()) "所选书源栏目没有书籍，换一个书源或栏目试试。"
                    else detail + "\n\n可到「书源管理」中测试书源或更换其他书源。",
                    "重新加载",
                ) { loadStore(reset = true) }
                tvStoreStatus.text = ""
                tvStoreAction.isVisible = false
            } else {
                if (nextPage && newCount == 0) {
                    storePage = (page - 1).coerceAtLeast(1)
                    Ui.snack(requireView(), "没有更多了，已回到第 $storePage 页")
                }
                storeAdapter.notifyDataSetChanged()
                tvStoreAction.isVisible = true
                tvStoreStatus.text = buildStoreStatus(okCount, srcSel, page, catTitle)
            }
        }
    }

    private fun mergeBooks(books: List<SearchBook>): Int {
        var added = 0
        for (b in books) {
            val key = b.sourceId + "|" + b.bookUrl
            if (storeKeys.add(key)) {
                storeBooks.add(b)
                added++
            }
        }
        return added
    }

    private fun buildStoreStatus(okCount: Int, srcSel: String?, page: Int, catTitle: String? = null): String {
        val sb = StringBuilder()
        if (srcSel != null) {
            val sourceName = eligible.firstOrNull { it.id == srcSel }?.name.orEmpty()
            val selectedTitle = categories.getOrNull(selectedCategoryIdx)?.title.orEmpty()
            if (sourceName.isNotBlank()) sb.append(sourceName)
            if (selectedTitle.isNotBlank()) {
                if (sb.isNotEmpty()) sb.append(" · ")
                sb.append(selectedTitle)
            }
            sb.append(" · 第 ").append(page).append(" 页 · 共 ").append(storeBooks.size).append(" 本")
        } else {
            sb.append("汇总 ").append(okCount).append(" 个书源")
            if (!catTitle.isNullOrBlank()) sb.append(" · ").append(catTitle)
            sb.append(" · 共 ").append(storeBooks.size).append(" 本")
        }
        if (storeFailures.isNotEmpty()) {
            sb.append(" · ").append(storeFailures.size).append(" 个书源不可用（点此查看）")
        }
        return sb.toString()
    }

    private suspend fun fetchSource(
        e: BookSourceEntity,
        page: Int,
        forcedCatIdx: Int?,
        forcedCatTitle: String? = null,
    ): StoreSourceResult {
        val label = e.name.ifBlank { e.url }
        return try {
            val sc = BookSource.fromEntity(e)
            val cats = categoriesFor(sc)
            if (cats.isEmpty()) {
                StoreSourceResult(label, emptyList(), "未解析到发现页栏目（exploreUrl 为空或脚本依赖登录/高级接口）")
            } else {
                val idx = if (!forcedCatTitle.isNullOrBlank()) {
                    val found = cats.indexOfFirst { it.title.trim() == forcedCatTitle }
                    if (found < 0) return StoreSourceResult(label, emptyList(), "没有「$forcedCatTitle」栏目")
                    found
                } else {
                    (forcedCatIdx ?: SourceExplore.defaultIndex(cats)).coerceIn(0, cats.lastIndex)
                }
                val books = app.sourceRepo.explore(sc, cats[idx].url, page)
                StoreSourceResult(label, books, null, cats[idx].title)
            }
        } catch (ce: CancellationException) {
            throw ce
        } catch (t: Throwable) {
            StoreSourceResult(label, emptyList(), t.message?.lineSequence()?.firstOrNull()?.take(180) ?: t.javaClass.simpleName)
        }
    }

    private inner class StoreAdapter : RecyclerView.Adapter<StoreAdapter.Holder>() {
        inner class Holder(v: View) : RecyclerView.ViewHolder(v) {
            val cover: ImageView = v.findViewById(R.id.iv_cover)
            val source: TextView = v.findViewById(R.id.tv_source)
            val title: TextView = v.findViewById(R.id.tv_title)
            val author: TextView = v.findViewById(R.id.tv_author)
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int) =
            Holder(LayoutInflater.from(parent.context).inflate(R.layout.item_store_book, parent, false))

        override fun getItemCount() = storeBooks.size

        override fun onBindViewHolder(holder: Holder, position: Int) {
            val b = storeBooks[position]
            holder.title.text = b.name.ifBlank { "未命名" }
            holder.author.text = b.author.ifBlank { "佚名" }
            holder.source.text = b.sourceName.ifBlank { "书源" }
            val d = resources.displayMetrics.density
            val w = ((resources.displayMetrics.widthPixels - (60 * d).toInt()) / 3).coerceAtLeast(48)
            val h = (w * 1.32f).toInt()
            holder.cover.layoutParams = holder.cover.layoutParams.apply {
                width = ViewGroup.LayoutParams.MATCH_PARENT
                height = h
            }
            RemoteCover.load(b.coverUrl, holder.cover) {
                CoverArt.render(
                    b.name.ifBlank { "未命名" }, b.author, SourceRepository.coverColorFor(b.sourceId + b.bookUrl),
                    "source", w, h, b.bookUrl,
                )
            }
            holder.itemView.setOnClickListener {
                BookDetailActivity.start(
                    requireContext(),
                    sourceId = b.sourceId,
                    bookUrl = b.bookUrl,
                    name = b.name,
                    author = b.author,
                    intro = b.intro,
                    kind = b.kind,
                    wordCount = b.wordCount,
                    lastChapter = b.lastChapter,
                    sourceName = b.sourceName,
                    coverUrl = b.coverUrl,
                )
            }
        }
    }

    // ==================== 书源管理（原列表能力） ====================

    /** 新导入 / 从未检测过的启用书源：后台自动探测一次搜索规则，状态由「待检测」变为「健康 / 失败」 */
    private fun maybeAutoProbe(list: List<BookSourceEntity>) {
        if (!isAdded) return
        val slots = (2 - testingIds.size).coerceAtLeast(0)
        if (slots == 0) return
        val targets = list.filter { it.enabled && it.lastCheckAt == 0L && !testingIds.contains(it.id) }
        targets.take(slots).forEach { probeSource(it) }
    }

    private fun probeSource(s: BookSourceEntity) {
        if (!testingIds.add(s.id)) return
        adapter.updateTesting(testingIds)
        viewLifecycleOwner.lifecycleScope.launch {
            val started = SystemClock.elapsedRealtime()
            val ok = withContext(Dispatchers.IO) {
                val res = withTimeoutOrNull(15000) {
                    runCatching { app.sourceRepo.search(BookSource.fromEntity(s), "斗破") }
                }
                val ms = SystemClock.elapsedRealtime() - started
                val success = res?.isSuccess == true && (res.getOrNull()?.isNotEmpty() == true)
                runCatching { SourceHealth.record(app.db, s.url, success, ms) }
                success
            }
            testingIds.remove(s.id)
            adapter.updateTesting(testingIds)
            maybeAutoProbe(lastSources)
        }
    }

    /** 点击「导入书源」：直接选本地书源文件并加载入库 */
    private fun openSourceFilePicker() {
        runCatching { pickSourceFile.launch("*/*") }
            .onFailure {
                runCatching { pickSourceFileSaf.launch(arrayOf("*/*")) }
                    .onFailure { e ->
                        Ui.snack(requireView(), "无法打开文件选择器：${e.message ?: "未知错误"}")
                    }
            }
    }

    private fun importFromClipboard() {
        val cm = requireContext().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val text = cm.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(requireContext())?.toString()
        if (text.isNullOrBlank()) {
            Ui.snack(requireView(), "剪贴板为空，请先复制书源 JSON")
            return
        }
        viewLifecycleOwner.lifecycleScope.launch {
            Ui.snack(requireView(), "正在解析书源与书籍…")
            val outcome = withContext(Dispatchers.IO) { app.sourceImporter.importFromText(text) }
            showOutcome(outcome)
        }
    }

    private fun readAndImport(uri: Uri) {
        viewLifecycleOwner.lifecycleScope.launch {
            Ui.snack(requireView(), "正在读取书源文件…")
            val outcome = withContext(Dispatchers.IO) {
                runCatching { app.sourceImporter.importFromUri(uri) }
                    .getOrElse { SourceImportOutcome(fatal = it.message ?: "读取文件失败，请确认文件可访问") }
            }
            showOutcome(outcome, onRetry = { openSourceFilePicker() })
        }
    }

    private fun showOutcome(outcome: SourceImportOutcome, onRetry: (() -> Unit)? = null) {
        if (!isAdded) return
        val act = activity as? AppCompatActivity ?: return
        ImportFlow.showSourceOutcome(
            act, outcome,
            onRetry = onRetry,
            onViewShelf = { (act as? MainActivity)?.goShelf() },
            onSearch = { SearchActivity.start(requireContext()) },
        )
    }

    private inner class SourceAdapter : RecyclerView.Adapter<SourceAdapter.Holder>() {
        private val items = ArrayList<BookSourceEntity>()
        private var testing: Set<String> = emptySet()

        fun submit(list: List<BookSourceEntity>, testingIds: Set<String>) {
            items.clear()
            items.addAll(list)
            testing = testingIds.toSet()
            notifyDataSetChanged()
        }

        fun updateTesting(testingIds: Set<String>) {
            testing = testingIds.toSet()
            notifyDataSetChanged()
        }

        inner class Holder(view: View) : RecyclerView.ViewHolder(view) {
            val name: TextView = view.findViewById(R.id.tv_name)
            val health: TextView = view.findViewById(R.id.tv_health)
            val url: TextView = view.findViewById(R.id.tv_url)
            val stat: TextView = view.findViewById(R.id.tv_stat)
            val sw: MaterialSwitch = view.findViewById(R.id.sw_enabled)
            val more: ImageButton = view.findViewById(R.id.btn_more)
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int) =
            Holder(LayoutInflater.from(parent.context).inflate(R.layout.item_source, parent, false))

        override fun getItemCount() = items.size

        override fun onBindViewHolder(holder: Holder, position: Int) {
            val s = items[position]
            val ctx = holder.itemView.context
            val isTesting = s.id in testing
            holder.name.text = s.name.ifBlank { "未命名书源" }
            holder.url.text = s.url
            val (label, fg, bg) = when {
                isTesting -> Triple("检测中", 0xFF0C7FD9.toInt(), 0xFFE7F1FA.toInt())
                !s.enabled && s.lastCheckAt == 0L -> Triple("已停用", 0xFF78787A.toInt(), 0xFFF2EFE9.toInt())
                s.health == "ok" -> Triple("健康", 0xFF5F7A55.toInt(), 0xFFEAF2E8.toInt())
                s.health == "slow" -> Triple("偏慢", 0xFF9A7A43.toInt(), 0xFFF6EFDF.toInt())
                s.health == "failed" -> Triple("失败", 0xFFC26A6A.toInt(), 0xFFF7EAE8.toInt())
                else -> Triple("待检测", 0xFF78787A.toInt(), 0xFFF2EFE9.toInt())
            }
            holder.health.text = label
            holder.health.setTextColor(fg)
            holder.health.background = GradientDrawable().apply {
                setColor(bg)
                cornerRadius = Ui.dp(ctx, 6).toFloat()
            }
            holder.stat.text = buildString {
                if (s.groupName.isNotBlank()) append(s.groupName)
                if (isTesting) {
                    if (isNotEmpty()) append(" · ")
                    append("正在检测搜索规则…")
                } else if (s.lastCheckAt > 0) {
                    if (isNotEmpty()) append(" · ")
                    append("成功率 ${(s.successRate * 100).toInt()}%")
                    append(" · P75 ${s.p75Ms}ms")
                } else if (!s.enabled) {
                    if (isNotEmpty()) append(" · ")
                    append("启用后自动检测")
                } else {
                    if (isNotEmpty()) append(" · ")
                    append("尚未检测")
                }
            }

            holder.health.setOnClickListener {
                if (!isTesting) SourceEditActivity.start(requireContext(), sourceId = s.id, autoTest = true)
            }
            holder.sw.setOnCheckedChangeListener(null)
            holder.sw.isChecked = s.enabled
            holder.sw.setOnCheckedChangeListener { _, checked ->
                viewLifecycleOwner.lifecycleScope.launch {
                    withContext(Dispatchers.IO) { app.db.bookSourceDao().setEnabled(s.id, checked) }
                }
            }
            holder.more.setOnClickListener { showMenu(s, holder.more) }
            holder.itemView.setOnClickListener { SourceEditActivity.start(requireContext(), sourceId = s.id) }
        }
    }

    private fun showMenu(s: BookSourceEntity, anchor: View) {
        val popup = PopupMenu(requireContext(), anchor)
        val labels = listOf("用此书源搜索书籍", "测试书源（三段）", "编辑", "复制 URL", "删除")
        labels.forEachIndexed { i, l -> popup.menu.add(0, i, i, l) }
        popup.setOnMenuItemClickListener { item ->
            when (item.itemId) {
                0 -> SearchActivity.start(requireContext(), sourceId = s.id, sourceName = s.name)
                1 -> SourceEditActivity.start(requireContext(), sourceId = s.id, autoTest = true)
                2 -> SourceEditActivity.start(requireContext(), sourceId = s.id)
                3 -> {
                    val cm = requireContext().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    cm.setPrimaryClip(android.content.ClipData.newPlainText("sourceUrl", s.url))
                    Ui.snack(requireView(), "已复制书源 URL")
                }
                4 -> confirmDelete(s)
            }
            true
        }
        popup.show()
    }

    private fun confirmDelete(s: BookSourceEntity) {
        Ui.confirm(
            requireContext(), "删除书源",
            "确定删除「${s.name}」？已加入书架的书籍会保留，但后续无法继续拉取新章节。",
            "删除",
            {
                viewLifecycleOwner.lifecycleScope.launch {
                    withContext(Dispatchers.IO) { app.db.bookSourceDao().delete(s.id) }
                    Ui.snack(requireView(), "已删除书源")
                }
            },
            danger = true,
        )
    }

    companion object {
        private const val MODE_STORE = 0
        private const val MODE_MANAGE = 1
        private const val ALL_DEFAULT_TITLE = "推荐"
    }
}
