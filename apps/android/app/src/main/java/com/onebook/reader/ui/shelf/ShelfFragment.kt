package com.onebook.reader.ui.shelf

import android.graphics.Rect
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.EditText
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.PopupMenu
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.GridLayoutManager
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.MainActivity
import com.onebook.reader.R
import com.onebook.reader.content.ImportManager
import com.onebook.reader.data.BookEntity
import com.onebook.reader.source.SearchActivity
import com.onebook.reader.source.SourceEditActivity
import com.onebook.reader.source.SourceRepository
import com.onebook.reader.ui.common.ImportCenterActivity
import com.onebook.reader.ui.common.ImportFlow
import com.onebook.reader.ui.common.CoverArt
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** 书架（设计 §5.2 #1）：网格/列表、排序、来源筛选、导入入口与书籍长按管理 */
class ShelfFragment : Fragment() {

    private val app by lazy { requireActivity().application as App }
    private val prefs by lazy { app.prefs }

    private lateinit var adapter: ShelfAdapter
    private lateinit var rv: RecyclerView
    private lateinit var emptyView: View
    private lateinit var tvSub: TextView
    private lateinit var tvEmptyTitle: TextView
    private lateinit var tvEmptySub: TextView
    private lateinit var tvSort: TextView
    private lateinit var tvGroupAll: TextView
    private lateinit var tvAll: TextView
    private lateinit var tvLocal: TextView
    private lateinit var tvSource: TextView
    private lateinit var btnEmptyImport: TextView
    private lateinit var btnEmptySources: TextView

    private var allBooks: List<BookEntity> = emptyList()
    private var progressMap: Map<String, Float> = emptyMap()
    private var bindingCounts: Map<String, Int> = emptyMap()
    private var sourceCount: Int = 0
    private var refreshJob: Job? = null
    private var gridDecoration: RecyclerView.ItemDecoration? = null

    private val pickFile = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            runCatching {
                requireContext().contentResolver.takePersistableUriPermission(
                    uri, android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION
                )
            }
            ImportFlow.handle(requireActivity() as AppCompatActivity, view, uri) { refreshDerived() }
        }
    }

    private val pickTree = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) scanTreeAndImport(uri)
    }

    override fun onCreateView(
        inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_shelf, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        rv = view.findViewById(R.id.rv_shelf)
        emptyView = view.findViewById(R.id.empty_state)
        tvSub = view.findViewById(R.id.tv_shelf_sub)
        tvEmptyTitle = view.findViewById(R.id.tv_empty_title)
        tvEmptySub = view.findViewById(R.id.tv_empty_sub)
        tvSort = view.findViewById(R.id.chip_sort)
        tvGroupAll = view.findViewById(R.id.tv_group_all)
        tvAll = view.findViewById(R.id.chip_all)
        tvLocal = view.findViewById(R.id.chip_local)
        tvSource = view.findViewById(R.id.chip_source)
        btnEmptyImport = view.findViewById(R.id.btn_empty_import)
        btnEmptySources = view.findViewById(R.id.btn_empty_sources)
        adapter = ShelfAdapter(
            onClick = { book -> (activity as? MainActivity)?.openReader(book.bookId) },
            onLongClick = { book -> showBookMenu(book) },
            onMore = { book, _ -> showBookMenu(book) },
        )
        rv.adapter = adapter
        rv.setHasFixedSize(false)

        // 统一点击反馈：筛选/排序胶囊水波纹，继续阅读卡与导入入口回弹缩放
        listOf<View>(tvAll, tvLocal, tvSource, tvSort).forEach { Ui.rippleForeground(it, 17) }
        Ui.rippleForeground(view.findViewById(R.id.tv_import_entry), 12)
        Ui.pressFeedback(view.findViewById(R.id.continue_card), 16, 0.985f)

        view.findViewById<ImageButton>(R.id.btn_search).setOnClickListener {
            if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.SOURCE)) {
                Ui.snack(requireView(), "「书源」插件未启用，可在 我的 → 插件 中开启")
            } else {
                SearchActivity.start(requireContext())
            }
        }
        view.findViewById<ImageButton>(R.id.btn_mode).setOnClickListener {
            val next = if (prefs.shelfMode == "grid") "list" else "grid"
            prefs.shelfMode = next
            applyLayoutMode()
            render()
        }
        view.findViewById<ImageButton>(R.id.btn_more).setOnClickListener { showSortMenu() }
        view.findViewById<View>(R.id.tv_import_entry).setOnClickListener {
            if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.LOCAL_IMPORT)) {
                Ui.snack(requireView(), "「本地导入」插件未启用，可在 我的 → 插件 中开启")
            } else {
                ImportCenterActivity.start(requireContext())
            }
        }
        view.findViewById<View>(R.id.btn_empty_import).setOnClickListener { onEmptyPrimaryClick() }
        view.findViewById<View>(R.id.btn_empty_sources).setOnClickListener { onEmptySecondaryClick() }

        tvAll.setOnClickListener { setFilter("all") }
        tvLocal.setOnClickListener { setFilter("local") }
        tvSource.setOnClickListener { setFilter("source") }

        applyLayoutMode()
        applyChips()

        viewLifecycleOwner.lifecycleScope.launch {
            app.db.bookDao().observeAll().collect { books ->
                allBooks = books
                refreshDerived()
            }
        }
    }

    override fun onDestroyView() {
        gridDecoration?.let { rv.removeItemDecoration(it) }
        gridDecoration = null
        super.onDestroyView()
    }

    override fun onResume() {
        super.onResume()
        consumePending()
        refreshDerived()
    }

    private fun consumePending() {
        MainActivity.pendingUri?.let { uri ->
            MainActivity.pendingUri = null
            ImportFlow.handle(requireActivity() as AppCompatActivity, view, uri) { refreshDerived() }
        }
        MainActivity.pendingSharedText?.let { text ->
            MainActivity.pendingSharedText = null
            val t = text.trim()
            if (t.contains("bookSourceUrl") || t.contains("\"searchUrl\"") || t.contains("\"bookUrl\"") || t.contains("\"ruleSearch\"")) {
                ImportFlow.importStructured(
                    requireActivity() as AppCompatActivity,
                    view ?: requireView(),
                    t,
                    onChanged = { refreshDerived() },
                    onRetry = null,
                )
            } else if (t.startsWith("http://") || t.startsWith("https://")) {
                SourceEditActivity.start(requireContext(), initialJson = null)
                Ui.snack(requireView(), "分享链接已暂存：请粘贴到书源 URL 中")
            } else {
                SearchActivity.start(requireContext(), query = t.take(60))
            }
        }
    }

    private fun applyLayoutMode() {
        // 从阅读器返回时 Fragment 实例复用、视图重建：先清掉旧 RecyclerView 上的间距装饰，
        // 再按当前模式重新挂到新的 RecyclerView 上，避免网格三列粘连拉宽
        gridDecoration?.let { rv.removeItemDecoration(it) }
        gridDecoration = null
        val listMode = prefs.shelfMode == "list"
        if (listMode) {
            rv.layoutManager = LinearLayoutManager(requireContext())
        } else {
            rv.layoutManager = GridLayoutManager(requireContext(), 3)
            val gap = Ui.dp(requireContext(), 10)
            val decoration = object : RecyclerView.ItemDecoration() {
                override fun getItemOffsets(
                    outRect: Rect, view: View, parent: RecyclerView, state: RecyclerView.State
                ) {
                    val pos = parent.getChildAdapterPosition(view)
                    if (pos == RecyclerView.NO_POSITION) return
                    when (pos % 3) {
                        0 -> outRect.right = gap
                        1 -> { outRect.left = gap / 2; outRect.right = gap / 2 }
                        else -> outRect.left = gap
                    }
                }
            }
            gridDecoration = decoration
            rv.addItemDecoration(decoration)
        }
        val iconRes = if (listMode) R.drawable.ic_grid else R.drawable.ic_list
        view?.findViewById<ImageButton>(R.id.btn_mode)?.setImageResource(iconRes)
    }

    private fun applyChips() {
        val filter = prefs.shelfFilter
        tvAll.isSelected = filter == "all"
        tvLocal.isSelected = filter == "local"
        tvSource.isSelected = filter == "source"
        tvGroupAll.text = "全部书籍  ·  " + when (prefs.shelfSort) {
            "added" -> "按最近添加"
            "title" -> "按书名"
            "words" -> "按字数"
            else -> "按最近阅读"
        }
    }

    private fun setFilter(f: String) {
        prefs.shelfFilter = f
        applyChips()
        render()
    }

    private fun showSortMenu() {
        val popup = PopupMenu(requireContext(), view?.findViewById(R.id.btn_more) ?: tvAll)
        val keys = listOf("recent" to "最近阅读", "added" to "最近添加", "title" to "书名", "words" to "字数")
        keys.forEachIndexed { i, (k, label) -> popup.menu.add(0, i, i, label) }
        popup.setOnMenuItemClickListener { item ->
            prefs.shelfSort = keys[item.itemId].first
            applyChips()
            render()
            true
        }
        popup.show()
    }

    private fun refreshDerived() {
        // 启动时 onResume 与 books Flow 首次发射会各触发一次：取消上一次，且三条查询并发执行
        refreshJob?.cancel()
        refreshJob = viewLifecycleOwner.lifecycleScope.launch {
            if (view == null) return@launch
            val (map, counts, srcCount) = withContext(Dispatchers.IO) {
                coroutineScope {
                    val p = async {
                        app.db.progressDao().getAllOnce().associate { it.bookId to it.percent }
                    }
                    val b = async {
                        app.db.bookSourceBindingDao().getAllOnce().groupingBy { it.bookId }.eachCount()
                    }
                    val s = async { app.db.bookSourceDao().getAllOnce().size }
                    Triple(p.await(), b.await(), s.await())
                }
            }
            if (view == null) return@launch
            progressMap = map
            bindingCounts = counts
            sourceCount = srcCount
            render()
        }
    }

    /** 书架空状态按钮：按当前筛选与书源配置情况给出对应动作，避免在书源筛选下仍提示导入书籍 */
    private fun onEmptyPrimaryClick() {
        val sourceOn = app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.SOURCE)
        val importOn = app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.LOCAL_IMPORT)
        when {
            prefs.shelfFilter == "source" && !sourceOn ->
                Ui.snack(requireView(), "「书源」插件未启用，可在 我的 → 插件 中开启")
            prefs.shelfFilter == "source" && sourceCount > 0 -> SearchActivity.start(requireContext())
            prefs.shelfFilter == "source" -> (activity as? MainActivity)?.goSources()
            prefs.shelfFilter == "local" && importOn -> pickFile.launch(ImportFlow.MIME_TYPES)
            prefs.shelfFilter == "local" ->
                Ui.snack(requireView(), "「本地导入」插件未启用，可在 我的 → 插件 中开启")
            importOn -> pickFile.launch(ImportFlow.MIME_TYPES)
            else -> Ui.snack(requireView(), "「本地导入」插件未启用，可在 我的 → 插件 中开启")
        }
    }

    private fun onEmptySecondaryClick() {
        val sourceOn = app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.SOURCE)
        when {
            prefs.shelfFilter == "source" && sourceCount > 0 -> if (sourceOn) SearchActivity.start(requireContext())
                else Ui.snack(requireView(), "「书源」插件未启用，可在 我的 → 插件 中开启")
            prefs.shelfFilter == "source" -> if (sourceOn) SourceEditActivity.start(requireContext())
                else Ui.snack(requireView(), "「书源」插件未启用，可在 我的 → 插件 中开启")
            prefs.shelfFilter == "local" -> if (sourceOn) SearchActivity.start(requireContext())
                else Ui.snack(requireView(), "「书源」插件未启用，可在 我的 → 插件 中开启")
            else -> if (sourceOn) (activity as? MainActivity)?.goSources()
                else Ui.snack(requireView(), "「书源」插件未启用，可在 我的 → 插件 中开启")
        }
    }

    private fun render() {
        val v = view ?: return
        val filter = prefs.shelfFilter
        val filtered = allBooks.filter {
            when (filter) {
                "local" -> it.type != "source"
                "source" -> it.type == "source"
                else -> true
            }
        }
        val sorted = when (prefs.shelfSort) {
            "added" -> filtered.sortedWith(compareByDescending<BookEntity> { it.isTop }.thenByDescending { it.addedAt })
            "title" -> filtered.sortedWith(compareByDescending<BookEntity> { it.isTop }.thenBy { it.title })
            "words" -> filtered.sortedWith(compareByDescending<BookEntity> { it.isTop }.thenByDescending { it.wordCount })
            else -> filtered.sortedWith(compareByDescending<BookEntity> { it.isTop }.thenByDescending { it.lastReadAt }.thenByDescending { it.addedAt })
        }
        // 统一显示：历史遗留的「同一本书来自不同书源」只展示最近阅读的一条
        val seenSourceBooks = HashSet<String>()
        val deduped = sorted.filter { b ->
            if (b.type != "source") true
            else seenSourceBooks.add(SourceRepository.bookKey(b.title, b.author))
        }
        adapter.submit(deduped, prefs.shelfMode == "list", progressMap, bindingCounts)
        val total = allBooks.size
        val local = allBooks.count { it.type != "source" }
        val src = total - local
        tvSub.text = "共 $total 本 · 本地 $local · 书源 $src"
        tvAll.text = "全部 $total"
        tvLocal.text = "本地 $local"
        tvSource.text = "书源 $src"
        renderContinueCard(sorted)
        val showEmpty = sorted.isEmpty()
        emptyView.isVisible = showEmpty
        rv.isVisible = !showEmpty
        if (showEmpty) {
            when {
                filter == "source" -> {
                    if (sourceCount > 0) {
                        tvEmptyTitle.text = "书架里还没有书源书籍"
                        tvEmptySub.text = "已配置 $sourceCount 个书源。书源只是搜索规则，需搜索书名后加入书架"
                        btnEmptyImport.text = "搜索书籍"
                        btnEmptySources.text = "管理书源"
                    } else {
                        tvEmptyTitle.text = "还没有书源书籍"
                        tvEmptySub.text = "请先去书源页导入或新建书源，再搜索书名加入书架"
                        btnEmptyImport.text = "去导入书源"
                        btnEmptySources.text = "手动新建"
                    }
                    btnEmptySources.isVisible = true
                }
                filter == "local" -> {
                    tvEmptyTitle.text = "还没有本地书籍"
                    tvEmptySub.text = "导入 TXT / EPUB 电子书后会自动出现在这里"
                    btnEmptyImport.text = "导入本地书籍"
                    btnEmptySources.text = "去搜索书籍"
                    btnEmptySources.isVisible = true
                }
                total == 0 -> {
                    tvEmptyTitle.text = "书架空空如也"
                    tvEmptySub.text = "导入 TXT / EPUB 电子书或书源 JSON，也可去书源搜索添加"
                    btnEmptyImport.text = "导入书籍 / 书源"
                    btnEmptySources.text = "配置书源"
                    btnEmptySources.isVisible = true
                }
                else -> {
                    tvEmptyTitle.text = "这个筛选下没有书"
                    tvEmptySub.text = "切换到其他筛选看看"
                    btnEmptyImport.text = "导入书籍 / 书源"
                    btnEmptySources.text = "配置书源"
                    btnEmptySources.isVisible = true
                }
            }
        }
    }

    /** 设计 02「继续阅读」卡：取最近阅读且有进度的一本，点击回到 charOffset 锚点 */
    private fun renderContinueCard(sorted: List<BookEntity>) {
        val v = view ?: return
        val card = v.findViewById<View>(R.id.continue_card)
        val group = v.findViewById<View>(R.id.tv_group_continue)
        val book = sorted.filter { (progressMap[it.bookId] ?: 0f) > 0f }
            .maxByOrNull { it.lastReadAt }
        val show = book != null && prefs.shelfFilter == "all" && prefs.shelfMode == "grid"
        card.isVisible = show
        group.isVisible = show
        if (!show || book == null) return
        val pct = progressMap[book.bookId] ?: 0f
        val d = resources.displayMetrics.density
        v.findViewById<ImageView>(R.id.iv_continue_cover).setImageBitmap(
            CoverArt.cover(book, (64 * d).toInt(), (84 * d).toInt())
        )
        v.findViewById<TextView>(R.id.tv_continue_title).text = book.title
        v.findViewById<TextView>(R.id.tv_continue_sub).text =
            "${book.lastChapter.ifBlank { "开始阅读" }}   ·   已读 ${(pct * 100).toInt()}%"
        v.findViewById<TextView>(R.id.tv_continue_action).text =
            "继续阅读  ·  上次位置已锚定 charOffset"
        val fill = v.findViewById<View>(R.id.v_continue_fill)
        val trackW = (resources.displayMetrics.widthPixels - 40 * d - 12 * 2 * d - 64 * d - 14 * d).toInt()
        val lp = fill.layoutParams as FrameLayout.LayoutParams
        lp.width = (trackW * pct).toInt().coerceAtLeast(0)
        fill.layoutParams = lp
        card.setOnClickListener { (activity as? MainActivity)?.openReader(book.bookId) }
    }

    private fun scanTreeAndImport(treeUri: android.net.Uri) {
        val ctx = requireContext()
        lifecycleScope.launch {
            val items = withContext(Dispatchers.IO) { ImportFlow.scanTree(ctx, treeUri) }
            ImportFlow.handleBatch(requireActivity() as AppCompatActivity, view, items) { refreshDerived() }
        }
    }

    // ---------- 书籍管理 ----------

    private fun showBookMenu(book: BookEntity) {
        viewLifecycleOwner.lifecycleScope.launch {
            val bindings = withContext(Dispatchers.IO) {
                if (book.type == "source") app.sourceRepo.ensureBindings(book.bookId) else emptyList()
            }
            val actions = ArrayList<Pair<String, () -> Unit>>()
            actions.add((if (book.isTop) "取消置顶" else "置顶") to {
                lifecycleScope.launch {
                    withContext(Dispatchers.IO) { app.db.bookDao().setTop(book.bookId, !book.isTop) }
                    refreshDerived()
                }
            })
            if (book.type == "source") {
                val label = if (bindings.size > 1) "切换书源（${bindings.size} 个可选）" else "切换书源"
                actions.add(label to { showSourceSwitchDialog(book, bindings) })
            }
            actions.add("编辑信息与目录" to { showEditMeta(book) })
            if (book.type == "source") {
                actions.add("刷新目录" to { refreshSourceToc(book) })
            }
            actions.add("删除" to { confirmDelete(book) })

            MaterialAlertDialogBuilder(requireContext())
                .setTitle(book.title)
                .setItems(actions.map { it.first }.toTypedArray()) { _, which -> actions[which].second() }
                .show()
        }
    }

    private fun showSourceSwitchDialog(book: BookEntity, bindings: List<com.onebook.reader.data.BookSourceBindingEntity>) {
        if (bindings.isEmpty()) {
            Ui.snack(requireView(), "该书暂无可用书源绑定；可在书源页搜索同一本书并重新加入，系统会自动合并书源。")
            return
        }
        if (bindings.size == 1) {
            Ui.snack(requireView(), "目前只有 1 个书源；搜索到其他书源后加入会自动合并并可在此切换")
            return
        }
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
                viewLifecycleOwner.lifecycleScope.launch {
                    Ui.snack(requireView(), "正在切换到「${target.sourceName.ifBlank { target.sourceId }}」…")
                    val r = withContext(Dispatchers.IO) {
                        runCatching { app.sourceRepo.switchSource(book.bookId, target.sourceId, target.bookUrl) }
                    }
                    r.onSuccess {
                        Ui.snack(requireView(), "已切换到「${it.sourceName}」，阅读进度已同步")
                        refreshDerived()
                    }.onFailure {
                        Ui.snack(requireView(), "切换失败：${it.message ?: "网络错误"}")
                    }
                }
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun refreshSourceToc(book: BookEntity) {
        viewLifecycleOwner.lifecycleScope.launch {
            Ui.snack(requireView(), "正在刷新目录…")
            val r = withContext(Dispatchers.IO) {
                runCatching { app.sourceRepo.refreshToc(book.bookId) }
            }
            r.onSuccess { Ui.snack(requireView(), "目录已更新：共 $it 章") }
                .onFailure { Ui.snack(requireView(), "刷新失败：${it.message ?: "网络错误"}") }
            refreshDerived()
        }
    }

    private fun confirmDelete(book: BookEntity) {
        Ui.confirm(
            requireContext(),
            "删除书籍",
            getString(R.string.delete_book_confirm, book.title),
            "删除",
            {
                viewLifecycleOwner.lifecycleScope.launch {
                    withContext(Dispatchers.IO) { app.importManager.deleteBook(book.bookId) }
                    Ui.snack(requireView(), "已删除《${book.title}》")
                    refreshDerived()
                }
            },
            danger = true,
        )
    }

    private fun showEditMeta(book: BookEntity) {
        val ctx = requireContext()
        val density = resources.displayMetrics.density
        val pad = (20 * density).toInt()
        val container = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, (8 * density).toInt(), pad, 0)
        }
        val scroll = ScrollView(ctx).apply { addView(container) }

        val etTitle = Ui.addField(container, ctx, "书名", book.title)
        val etAuthor = Ui.addField(container, ctx, "作者", book.author)
        val etIntro = Ui.addField(container, ctx, "简介", book.intro, multiline = true)
        val etRegex = Ui.addField(
            container, ctx, "章节正则（留空 = 自动识别）", book.chapterRegex,
            hint = "^第[0-9一二三四五六七八九十百千]+[章节回].*", mono = true
        )
        val cbResplit = CheckBox(ctx).apply {
            text = "保存后重新切分目录（本地书，原进度按章节序号保留）"
            textSize = 13f
            setTextColor(0xFF5C5A55.toInt())
            setPadding(0, (12 * density).toInt(), 0, 0)
            isEnabled = book.type != "source" && book.sourcePath.isNotBlank()
        }
        container.addView(cbResplit)

        val dlg = MaterialAlertDialogBuilder(ctx)
            .setTitle("编辑信息")
            .setView(scroll)
            .setPositiveButton("保存", null)
            .setNegativeButton("取消", null)
            .create()
        dlg.show()
        dlg.getButton(android.app.AlertDialog.BUTTON_POSITIVE)?.setOnClickListener {
            val regex = etRegex.text.toString().trim()
            val resplit = cbResplit.isChecked
            dlg.dismiss()
            viewLifecycleOwner.lifecycleScope.launch {
                Ui.snack(requireView(), "正在保存…")
                val r = withContext(Dispatchers.IO) {
                    app.importManager.updateMetaAndResplit(
                        book.bookId, etTitle.text.toString(), etAuthor.text.toString(),
                        etIntro.text.toString(), regex, resplit
                    )
                }
                when (r) {
                    is ImportManager.Result.Success ->
                        Ui.snack(requireView(), if (resplit) "已保存并重新切分：共 ${r.chapterCount} 章" else "已保存")
                    is ImportManager.Result.Failure -> Ui.snack(requireView(), "保存失败：${r.message}")
                    else -> {}
                }
                refreshDerived()
            }
        }
    }
}
