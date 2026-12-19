package com.onebook.reader.ui.shelf

import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.view.isVisible
import androidx.recyclerview.widget.DiffUtil
import androidx.recyclerview.widget.RecyclerView
import com.onebook.reader.R
import com.onebook.reader.data.BookEntity
import com.onebook.reader.ui.common.CoverArt
import com.onebook.reader.ui.common.Ui

/**
 * 书架适配器：网格（封面墙）/ 列表（带进度条）两种密度，
 * 统一封面用程序化色卡，角标区分本地 / 书源（设计 §5.2 #1）。
 */
class ShelfAdapter(
    private val onClick: (BookEntity) -> Unit,
    private val onLongClick: (BookEntity) -> Unit,
    private val onMore: (BookEntity, View) -> Unit,
) : RecyclerView.Adapter<RecyclerView.ViewHolder>() {

    private val items = ArrayList<BookEntity>()
    private var listMode = false
    private var progress: Map<String, Float> = emptyMap()
    private var bindingCounts: Map<String, Int> = emptyMap()

    fun submit(
        books: List<BookEntity>,
        listMode: Boolean,
        progress: Map<String, Float>,
        bindingCounts: Map<String, Int> = emptyMap(),
    ) {
        val oldProgress = this.progress
        if (listMode != this.listMode) {
            items.clear(); items.addAll(books)
            this.listMode = listMode
            this.progress = progress
            this.bindingCounts = bindingCounts
            notifyDataSetChanged()
            return
        }
        val old = ArrayList(items)
        val diff = DiffUtil.calculateDiff(object : DiffUtil.Callback() {
            override fun getOldListSize() = old.size
            override fun getNewListSize() = books.size
            override fun areItemsTheSame(o: Int, n: Int) = old[o].bookId == books[n].bookId
            override fun areContentsTheSame(o: Int, n: Int) = old[o] == books[n]
        })
        items.clear(); items.addAll(books)
        this.progress = progress
        this.bindingCounts = bindingCounts
        diff.dispatchUpdatesTo(this)
        // 仅进度变化：payload 局部刷新进度条，避免整卡重绑与闪烁
        if (old.size == books.size && old.map { it.bookId } == books.map { it.bookId }) {
            books.forEachIndexed { i, b ->
                if ((oldProgress[b.bookId] ?: 0f) != (progress[b.bookId] ?: 0f)) {
                    notifyItemChanged(i, PAYLOAD_PROGRESS)
                }
            }
        }
    }

    override fun getItemViewType(position: Int) = if (listMode) TYPE_LIST else TYPE_GRID

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): RecyclerView.ViewHolder {
        val inf = LayoutInflater.from(parent.context)
        return if (viewType == TYPE_LIST) {
            val v = inf.inflate(R.layout.item_shelf_list, parent, false)
            Ui.pressFeedback(v, cornerDp = 14, scale = 0.985f)
            ListHolder(v)
        } else {
            val v = inf.inflate(R.layout.item_shelf, parent, false)
            Ui.pressFeedback(v, cornerDp = 10, scale = 0.96f)
            GridHolder(v)
        }
    }

    override fun getItemCount() = items.size

    override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int, payloads: MutableList<Any>) {
        if (payloads.isNotEmpty() && holder is ListHolder) {
            bindListProgress(holder, items[position])
            return
        }
        super.onBindViewHolder(holder, position, payloads)
    }

    private fun bindListProgress(holder: ListHolder, book: BookEntity) {
        val pct = progress[book.bookId] ?: 0f
        holder.pb.progress = (pct * 100).toInt().coerceIn(0, 100)
        holder.tvProgress.text = if (pct > 0f) "${(pct * 100).toInt()}%" else "未读"
    }

    override fun onBindViewHolder(holder: RecyclerView.ViewHolder, position: Int) {
        val book = items[position]
        val pct = progress[book.bookId] ?: 0f
        val dm = holder.itemView.resources.displayMetrics
        val density = dm.density
        when (holder) {
            is GridHolder -> {
                // 设计 02：三列封面墙，单列 110dp，封面 110x120(r8)
                val w = ((dm.widthPixels - 60 * density) / 3).toInt().coerceAtLeast(80)
                val h = (120 * density).toInt()
                holder.cover.setImageBitmap(CoverArt.cover(book, w, h))
                holder.top.isVisible = book.isTop
                val origin = if (book.type == "source") {
                    val cnt = bindingCounts[book.bookId] ?: 1
                    if (cnt > 1) "书源 · $cnt 源" else "书源 · 自建"
                } else "本地 · ${book.format.uppercase()}"
                holder.title.text = "${book.title}\n$origin"
                holder.itemView.setOnClickListener { onClick(book) }
                holder.itemView.setOnLongClickListener { onLongClick(book); true }
            }
            is ListHolder -> {
                holder.cover.setImageBitmap(CoverArt.cover(book, (50 * density).toInt(), (68 * density).toInt()))
                holder.title.text = book.title
                holder.top.isVisible = book.isTop
                holder.author.text = buildString {
                    append(book.author.ifBlank { "未知作者" })
                    append(" · ")
                    append(if (book.type == "source") "书源" else "本地")
                    if (book.type == "source") {
                        val cnt = bindingCounts[book.bookId] ?: 1
                        if (cnt > 1) append("（$cnt 源）")
                    }
                    if (book.lastChapter.isNotBlank()) append(" · ${book.lastChapter}")
                }
                bindListProgress(holder, book)
                holder.itemView.setOnClickListener { onClick(book) }
                holder.itemView.setOnLongClickListener { onLongClick(book); true }
                holder.more.setOnClickListener { onMore(book, it) }
            }
        }
    }

    class GridHolder(view: View) : RecyclerView.ViewHolder(view) {
        val cover: ImageView = view.findViewById(R.id.iv_cover)
        val badge: TextView = view.findViewById(R.id.tv_badge)
        val top: TextView = view.findViewById(R.id.tv_top)
        val title: TextView = view.findViewById(R.id.tv_title)
        val sub: TextView = view.findViewById(R.id.tv_sub)
    }

    class ListHolder(view: View) : RecyclerView.ViewHolder(view) {
        val cover: ImageView = view.findViewById(R.id.iv_cover)
        val title: TextView = view.findViewById(R.id.tv_title)
        val top: TextView = view.findViewById(R.id.tv_top)
        val author: TextView = view.findViewById(R.id.tv_author)
        val pb: ProgressBar = view.findViewById(R.id.pb_progress)
        val tvProgress: TextView = view.findViewById(R.id.tv_progress)
        val more: ImageButton = view.findViewById(R.id.btn_more)
    }

    companion object {
        private const val TYPE_GRID = 0
        private const val TYPE_LIST = 1
        private const val PAYLOAD_PROGRESS = "progress"
    }
}
