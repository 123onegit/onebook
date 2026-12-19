package com.onebook.reader.ui.mine

import android.content.Intent
import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.core.view.isVisible
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.MainActivity
import com.onebook.reader.R
import com.onebook.reader.data.AnnotationEntity
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 笔记与书签：汇总全书架的划线、想法与书签。
 * 点击任意记录直达原书章节位置；长按可删除。
 */
class NotesActivity : AppCompatActivity() {

    private val app by lazy { application as App }

    private data class NoteRow(
        val annotation: AnnotationEntity,
        val bookTitle: String,
        val chapterTitle: String,
    )

    private var all: List<NoteRow> = emptyList()
    private var filter = FILTER_ALL
    private lateinit var chipRow: LinearLayout
    private lateinit var emptyBox: View
    private lateinit var tvEmptyTitle: TextView
    private lateinit var tvEmptySub: TextView
    private lateinit var adapter: NotesAdapter

    private val filters = listOf(
        FILTER_ALL to "全部",
        "bookmark" to "书签",
        "underline" to "划线",
        "note" to "想法",
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_notes)
        findViewById<View>(R.id.btn_back).setOnClickListener { finish() }
        findViewById<TextView>(R.id.tv_title).text = "笔记与书签"
        chipRow = findViewById(R.id.chip_row)
        emptyBox = findViewById(R.id.notes_empty)
        tvEmptyTitle = findViewById(R.id.tv_empty_title)
        tvEmptySub = findViewById(R.id.tv_empty_sub)
        val rv = findViewById<RecyclerView>(R.id.rv_notes)
        rv.layoutManager = LinearLayoutManager(this)
        adapter = NotesAdapter(
            onOpen = { row -> openAt(row) },
            onLongClick = { row -> confirmDelete(row) },
        )
        rv.adapter = adapter
        filter = intent.getStringExtra(EXTRA_FILTER)?.takeIf { f -> filters.any { it.first == f } } ?: FILTER_ALL
        buildChips()
    }

    override fun onResume() {
        super.onResume()
        load()
    }

    private fun buildChips() {
        chipRow.removeAllViews()
        filters.forEachIndexed { i, (key, label) ->
            val chip = Ui.makeChip(this, label, key == filter) {
                filter = key
                buildChips()
                applyFilter()
            }
            val lp = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, Ui.dp(this, 34)
            ).apply { if (i < filters.lastIndex) marginEnd = Ui.dp(this@NotesActivity, 8) }
            chipRow.addView(chip, lp)
        }
    }

    private fun load() {
        lifecycleScope.launch {
            val rows = withContext(Dispatchers.IO) {
                val anns = app.db.annotationDao().getAllOnce()
                val books = app.db.bookDao().getAllOnce().associateBy { it.bookId }
                val chapterTitles = HashMap<String, String>()
                anns.map { it.bookId }.distinct().forEach { bid ->
                    runCatching {
                        app.db.chapterDao().getToc(bid).forEach { chapterTitles["$bid:${it.uid}"] = it.title }
                    }
                }
                anns.map { a ->
                    NoteRow(
                        annotation = a,
                        bookTitle = books[a.bookId]?.title ?: "已删除的书籍",
                        chapterTitle = chapterTitles["${a.bookId}:${a.chapterUid}"].orEmpty(),
                    )
                }
            }
            all = rows
            applyFilter()
        }
    }

    private fun applyFilter() {
        val list = when (filter) {
            "bookmark", "underline", "note" -> all.filter { it.annotation.type == filter }
            else -> all
        }
        adapter.submit(list)
        emptyBox.isVisible = list.isEmpty()
        if (all.isEmpty()) {
            tvEmptyTitle.text = "还没有笔记与书签"
            tvEmptySub.text = "阅读时长按选句可划线、写想法\n点阅读器右上角书签可添加书签"
        } else {
            tvEmptyTitle.text = "该分类暂无记录"
            tvEmptySub.text = "切换到其他分类查看"
        }
    }

    private fun openAt(row: NoteRow) {
        startActivity(Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra(MainActivity.EXTRA_OPEN_BOOK, row.annotation.bookId)
            putExtra(MainActivity.EXTRA_OPEN_CHAPTER_UID, row.annotation.chapterUid)
            putExtra(MainActivity.EXTRA_OPEN_CHAR_OFFSET, row.annotation.startOff.coerceAtLeast(0))
        })
        finish()
    }

    private fun confirmDelete(row: NoteRow) {
        val label = typeLabel(row.annotation.type)
        MaterialAlertDialogBuilder(this)
            .setTitle("删除这条$label？")
            .setMessage("删除后不可恢复。")
            .setPositiveButton("删除") { _, _ ->
                lifecycleScope.launch {
                    withContext(Dispatchers.IO) { app.db.annotationDao().delete(row.annotation.id) }
                    Ui.snack(findViewById(R.id.rv_notes), "已删除")
                    load()
                }
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun typeLabel(type: String): String = when (type) {
        "bookmark" -> "书签"
        "underline" -> "划线"
        "note" -> "想法"
        else -> "记录"
    }

    private class NotesAdapter(
        private val onOpen: (NoteRow) -> Unit,
        private val onLongClick: (NoteRow) -> Unit,
    ) : RecyclerView.Adapter<NotesAdapter.Holder>() {

        private var items: List<NoteRow> = emptyList()
        private val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault())

        class Holder(view: View) : RecyclerView.ViewHolder(view) {
            val badge: TextView = view.findViewById(R.id.tv_note_badge)
            val book: TextView = view.findViewById(R.id.tv_note_book)
            val time: TextView = view.findViewById(R.id.tv_note_time)
            val chapter: TextView = view.findViewById(R.id.tv_note_chapter)
            val content: TextView = view.findViewById(R.id.tv_note_content)
        }

        fun submit(list: List<NoteRow>) {
            items = list
            notifyDataSetChanged()
        }

        override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): Holder {
            val v = LayoutInflater.from(parent.context).inflate(R.layout.item_note, parent, false)
            return Holder(v)
        }

        override fun getItemCount(): Int = items.size

        override fun onBindViewHolder(holder: Holder, position: Int) {
            val row = items[position]
            val a = row.annotation
            holder.badge.text = when (a.type) {
                "bookmark" -> "书签"
                "underline" -> "划线"
                "note" -> "想法"
                else -> "记录"
            }
            holder.book.text = row.bookTitle
            holder.time.text = fmt.format(Date(a.createdAt))
            holder.chapter.text = buildString {
                append(row.chapterTitle.ifBlank { "未知章节" })
                if (a.type == "bookmark" && a.content.isNotBlank()) append(" · ").append(a.content.trim())
            }
            holder.content.isVisible = a.type != "bookmark" && a.content.isNotBlank()
            holder.content.text = a.content
            holder.itemView.setOnClickListener { onOpen(row) }
            holder.itemView.setOnLongClickListener {
                onLongClick(row)
                true
            }
        }
    }

    companion object {
        const val EXTRA_FILTER = "filter"
        private const val FILTER_ALL = "all"

        /** 打开笔记页；filter: all | bookmark | underline | note */
        fun start(ctx: android.content.Context, filter: String = FILTER_ALL) {
            ctx.startActivity(Intent(ctx, NotesActivity::class.java).apply { putExtra(EXTRA_FILTER, filter) })
        }
    }
}
