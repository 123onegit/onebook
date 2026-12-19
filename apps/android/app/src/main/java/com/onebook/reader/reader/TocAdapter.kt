package com.onebook.reader.reader

import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.recyclerview.widget.RecyclerView
import com.onebook.reader.R
import com.onebook.reader.data.ChapterEntity
import com.onebook.reader.ui.common.Ui

/** 目录适配器：当前章用墨蓝粗体标识（对齐设计稿目录 BottomSheet） */
class TocAdapter(
    private val items: List<ChapterEntity>,
    private val currentUid: String,
    private val onClick: (Int) -> Unit,
) : RecyclerView.Adapter<TocAdapter.Holder>() {

    class Holder(view: View) : RecyclerView.ViewHolder(view) {
        val title: TextView = view.findViewById(R.id.tv_chapter)
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): Holder {
        val v = LayoutInflater.from(parent.context).inflate(R.layout.item_toc, parent, false)
        Ui.rippleForeground(v, 0)
        return Holder(v)
    }

    override fun getItemCount() = items.size

    override fun onBindViewHolder(holder: Holder, position: Int) {
        val ch = items[position]
        val current = ch.uid == currentUid
        holder.title.text = "${position + 1}. ${ch.title}"
        if (current) {
            holder.title.setTextColor(0xFF0C7FD9.toInt())
            holder.title.setTypeface(android.graphics.Typeface.DEFAULT, android.graphics.Typeface.BOLD)
        } else {
            holder.title.setTextColor(0xFF191919.toInt())
            holder.title.setTypeface(android.graphics.Typeface.DEFAULT, android.graphics.Typeface.NORMAL)
        }
        holder.itemView.setOnClickListener { onClick(position) }
    }
}
