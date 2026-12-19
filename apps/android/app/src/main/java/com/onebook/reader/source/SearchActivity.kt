package com.onebook.reader.source

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.KeyEvent
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.isVisible
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * 多源并发搜索（设计 §3.5 / 页面 07）：
 * 已启用书源并发请求、单源限时，结果按源流式返回并按「书名 + 作者」去重。
 */
class SearchActivity : AppCompatActivity() {

    private val app by lazy { application as App }

    /** 多书源统一结果：同一本书（归一化书名+作者）只显示 1 条，保留各书源候选供切换 */
    private data class UnifiedBook(val primary: SearchBook, val candidates: MutableList<SearchBook>)

    private val unified = ArrayList<UnifiedBook>()
    private val groupIndex = HashMap<String, UnifiedBook>()
    private var candidateCount = 0
    private var job: Job? = null

    private var total = 0
    private var doneCount = 0
    private var failedCount = 0
    private var lastError = ""
    private var anyResult = false

    private lateinit var etQuery: EditText
    private lateinit var tvStatus: TextView
    private lateinit var emptyView: View
    private lateinit var tvEmptyTitle: TextView
    private lateinit var tvEmptySub: TextView
    private lateinit var adapter: ResultAdapter
    private var filterSourceId: String? = null
    private var filterSourceName: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_search)
        etQuery = findViewById(R.id.et_query)
        tvStatus = findViewById(R.id.tv_status)
        emptyView = findViewById(R.id.empty_state)
        tvEmptyTitle = findViewById(R.id.tv_empty_title)
        tvEmptySub = findViewById(R.id.tv_empty_sub)

        findViewById<ImageButton>(R.id.btn_back).setOnClickListener { finish() }
        findViewById<View>(R.id.btn_go).setOnClickListener { doSearch() }
        etQuery.setOnEditorActionListener { _, actionId, event ->
            if (actionId == EditorInfo.IME_ACTION_SEARCH ||
                (event != null && event.keyCode == KeyEvent.KEYCODE_ENTER && event.action == KeyEvent.ACTION_DOWN)
            ) {
                doSearch()
                true
            } else false
        }

        val rv = findViewById<RecyclerView>(R.id.rv_results)
        rv.layoutManager = LinearLayoutManager(this)
        adapter = ResultAdapter()
        rv.adapter = adapter

        filterSourceId = intent.getStringExtra(EXTRA_SOURCE_ID)?.takeIf { it.isNotBlank() }
        filterSourceName = intent.getStringExtra(EXTRA_SOURCE_NAME).orEmpty()
        if (filterSourceId != null) {
            val label = filterSourceName.ifBlank { "当前书源" }
            etQuery.hint = "在「$label」中搜索书名或作者"
        }

        val initial = intent.getStringExtra(EXTRA_QUERY)
        if (!initial.isNullOrBlank()) {
            etQuery.setText(initial)
            etQuery.setSelection(initial.length)
            etQuery.post { doSearch() }
        } else if (filterSourceId != null) {
            showEmpty(
                "用「${filterSourceName.ifBlank { "当前书源" }}」搜索书籍",
                "输入书名或作者，搜索后点击结果查看目录并加入书架"
            )
        } else {
            showEmpty("多源搜索", "输入书名或作者，已启用的书源将并发检索（单源最长约 15 秒）")
        }
    }

    private fun showEmpty(title: String, sub: String) {
        emptyView.isVisible = true
        tvEmptyTitle.text = title
        tvEmptySub.text = sub
    }

    private fun doSearch() {
        if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.SOURCE)) {
            showEmpty("书源插件未启用", "请先在 我的 → 插件 中开启「书源」插件后重试")
            return
        }
        val q = etQuery.text.toString().trim()
        if (q.isEmpty()) {
            Ui.snack(etQuery, "请输入书名或作者关键词")
            return
        }
        job?.cancel()
        unified.clear()
        groupIndex.clear()
        candidateCount = 0
        adapter.notifyDataSetChanged()
        total = 0
        doneCount = 0
        failedCount = 0
        lastError = ""
        anyResult = false
        emptyView.isVisible = false
        tvStatus.text = "正在连接书源…"

        job = lifecycleScope.launch {
            app.searchManager.search(q, filterSourceId).collect { ev ->
                when (ev) {
                    is SearchEvent.Started -> {
                        total = ev.total
                        if (total == 0) {
                            tvStatus.text = ""
                            showEmpty(
                                "没有可用的书源",
                                if (filterSourceId != null) "该书源不存在或已被删除，请返回书源页重新选择"
                                else "请先到「书源」页导入并启用至少一个书源"
                            )
                        } else {
                            tvStatus.text = if (filterSourceId != null)
                                "正在用「${filterSourceName.ifBlank { "所选书源" }}」搜索…"
                            else "正在并发搜索 $total 个书源…"
                        }
                    }
                    is SearchEvent.SourceResult -> {
                        doneCount++
                        var changed = false
                        for (b in ev.books) {
                            candidateCount++
                            val key = SourceRepository.bookKey(b.name, b.author)
                            val existing = groupIndex[key] ?: findGroupByTitle(b)
                            if (existing == null) {
                                val u = UnifiedBook(b, mutableListOf(b))
                                groupIndex[key] = u
                                unified.add(u)
                                changed = true
                            } else {
                                groupIndex[key] = existing
                                if (existing.candidates.none { it.sourceId == b.sourceId && it.bookUrl == b.bookUrl }) {
                                    existing.candidates.add(b)
                                    changed = true
                                }
                            }
                        }
                        if (changed) {
                            anyResult = true
                            adapter.notifyDataSetChanged()
                        }
                        updateStatus()
                    }
                    is SearchEvent.SourceFailed -> {
                        doneCount++
                        failedCount++
                        lastError = "${ev.source.name}：${ev.message}"
                        updateStatus()
                    }
                    SearchEvent.Done -> {
                        updateStatus(done = true)
                        if (!anyResult && total > 0) {
                            showEmpty(
                                "未找到匹配的书籍",
                                if (failedCount > 0) "已检索 $total 个书源，其中 $failedCount 个失败：$lastError\n可检查网络或到书源页运行三段测试"
                                else "已检索 $total 个书源，没有命中「$q」，换个关键词试试"
                            )
                        }
                    }
                }
            }
        }
    }

    /** 书名相同且其中一方作者缺失时也归并为同一本书（多源常见情况） */
    private fun findGroupByTitle(b: SearchBook): UnifiedBook? {
        val normName = SourceRepository.normalizeBookText(b.name)
        if (normName.isBlank()) return null
        val normAuthor = SourceRepository.normalizeBookText(b.author)
        return unified.firstOrNull { u ->
            val p = u.primary
            if (SourceRepository.normalizeBookText(p.name) != normName) return@firstOrNull false
            val pa = SourceRepository.normalizeBookText(p.author)
            pa.isBlank() || normAuthor.isBlank() || pa == normAuthor
        }
    }

    private fun updateStatus(done: Boolean = false) {
        val sb = StringBuilder()
        if (total > 0) sb.append("已完成 $doneCount/$total 个源")
        if (unified.isNotEmpty()) {
            sb.append(" · 合并为 ${unified.size} 本")
            if (candidateCount > unified.size) sb.append("（汇集 $candidateCount 个书源结果，可点击切换书源）")
        }
        if (failedCount > 0) sb.append(" · $failedCount 个失败（$lastError）")
        if (!done) sb.append("…")
        tvStatus.text = sb.toString()
    }

    private inner class ResultAdapter : RecyclerView.Adapter<ResultAdapter.Holder>() {
        inner class Holder(v: View) : RecyclerView.ViewHolder(v) {
            val name: TextView = v.findViewById(R.id.tv_name)
            val source: TextView = v.findViewById(R.id.tv_source)
            val author: TextView = v.findViewById(R.id.tv_author)
            val intro: TextView = v.findViewById(R.id.tv_intro)
            val meta: TextView = v.findViewById(R.id.tv_meta)
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int) =
            Holder(LayoutInflater.from(parent.context).inflate(R.layout.item_search_result, parent, false))

        override fun getItemCount() = unified.size

        override fun onBindViewHolder(holder: Holder, position: Int) {
            val u = unified[position]
            val b = u.primary
            val multi = u.candidates.size > 1
            holder.name.text = b.name.ifBlank { "未命名" }
            holder.source.text = if (multi) "合并 ${u.candidates.size} 个书源" else b.sourceName.ifBlank { "书源" }
            holder.author.text = b.author.ifBlank { "佚名" }
            holder.intro.text = b.intro.ifBlank { "暂无简介" }
            holder.meta.text = listOfNotNull(
                b.kind.takeIf { it.isNotBlank() },
                b.wordCount.takeIf { it.isNotBlank() },
                b.lastChapter.takeIf { it.isNotBlank() }?.let { "最新：$it" },
            ).joinToString(" · ").ifBlank {
                if (multi) "点击选择书源并查看目录" else "点击查看详情与目录"
            }
            holder.itemView.setOnClickListener {
                val list = u.candidates.toList()
                BookDetailActivity.start(
                    this@SearchActivity,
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
                    candidates = list,
                )
            }
        }
    }

    companion object {
        private const val EXTRA_QUERY = "query"
        private const val EXTRA_SOURCE_ID = "filterSourceId"
        private const val EXTRA_SOURCE_NAME = "filterSourceName"

        fun start(
            ctx: Context,
            query: String? = null,
            sourceId: String? = null,
            sourceName: String? = null,
        ) {
            ctx.startActivity(Intent(ctx, SearchActivity::class.java).apply {
                putExtra(EXTRA_QUERY, query)
                putExtra(EXTRA_SOURCE_ID, sourceId)
                putExtra(EXTRA_SOURCE_NAME, sourceName)
            })
        }
    }
}
