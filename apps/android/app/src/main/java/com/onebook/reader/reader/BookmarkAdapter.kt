package com.onebook.reader.reader

import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.recyclerview.widget.RecyclerView
import com.onebook.reader.R
import com.onebook.reader.data.AnnotationEntity
import com.onebook.reader.ui.common.Ui
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

data class BookmarkItem(
    val bookmark: AnnotationEntity,
    val chapterTitle: String,
    val chapterIdx: Int,
)

/** 书签列表适配器：点击跳转原位置，右侧「删除」移除书签 */
class BookmarkAdapter(
    private val items: List<BookmarkItem>,
    private val onOpen: (BookmarkItem) -> Unit,
    private val onDelete: (BookmarkItem) -> Unit,
) : RecyclerView.Adapter<BookmarkAdapter.Holder>() {

    class Holder(view: View) : RecyclerView.ViewHolder(view) {
        val chapter: TextView = view.findViewById(R.id.tv_bookmark_chapter)
        val meta: TextView = view.findViewById(R.id.tv_bookmark_meta)
        val delete: TextView = view.findViewById(R.id.btn_bookmark_delete)
    }

    private val fmt = SimpleDateFormat("MM-dd HH:mm", Locale.getDefault())

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): Holder {
        val v = LayoutInflater.from(parent.context).inflate(R.layout.item_bookmark, parent, false)
        Ui.rippleForeground(v, 0)
        return Holder(v)
    }

    override fun getItemCount(): Int = items.size

    override fun onBindViewHolder(holder: Holder, position: Int) {
        val item = items[position]
        val b = item.bookmark
        holder.chapter.text = item.chapterTitle.ifBlank { "第 ${b.chapterUid.removePrefix("ch_").toIntOrNull()?.plus(1) ?: 1} 章" }
        val summary = b.content.trim()
        val time = fmt.format(Date(b.createdAt))
        holder.meta.text = if (summary.isBlank()) time else "$summary · $time"
        holder.itemView.setOnClickListener { onOpen(item) }
        holder.delete.setOnClickListener { onDelete(item) }
    }
}
