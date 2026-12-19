package com.onebook.reader.ui.common

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.util.LruCache
import com.onebook.reader.data.BookEntity

/**
 * 程序化封面（合规：不内置、不生成真实书籍封面图片）：
 * 渐变书封 + 书名/作者排版，像一本书的色卡，缓存复用。
 */
object CoverArt {
    /** 以字节数计量的 LRU：书架滚动时不再整表清空重绘封面 */
    private val cache = object : LruCache<String, Bitmap>(
        (Runtime.getRuntime().maxMemory() / 16).toInt().coerceIn(4 * 1024 * 1024, 16 * 1024 * 1024)
    ) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.byteCount
    }

    fun cover(book: BookEntity, widthPx: Int, heightPx: Int): Bitmap =
        render(book.title, book.author, book.coverColor, book.type, widthPx, heightPx, book.bookId)

    fun render(
        title: String,
        author: String,
        color: Int,
        type: String,
        widthPx: Int,
        heightPx: Int,
        seed: String,
    ): Bitmap {
        val key = "${seed}:${color}:${widthPx}x$heightPx:$title:$author"
        cache.get(key)?.let { return it }
        val w = widthPx.coerceAtLeast(1)
        val h = heightPx.coerceAtLeast(1)
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)

        val base = Color.rgb(
            (Color.red(color) * 0.82f).toInt().coerceIn(0, 255),
            (Color.green(color) * 0.82f).toInt().coerceIn(0, 255),
            (Color.blue(color) * 0.82f).toInt().coerceIn(0, 255),
        )
        val light = Color.rgb(
            (Color.red(color) * 1.08f).toInt().coerceIn(0, 255),
            (Color.green(color) * 1.08f).toInt().coerceIn(0, 255),
            (Color.blue(color) * 1.08f).toInt().coerceIn(0, 255),
        )
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(0f, 0f, w.toFloat(), h.toFloat(), light, base, Shader.TileMode.CLAMP)
        }
        c.drawRoundRect(RectF(0f, 0f, w.toFloat(), h.toFloat()), w * 0.06f, w * 0.06f, bgPaint)

        // 左侧书脊
        val spinePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = 0x26000000 }
        c.drawRect(0f, 0f, w * 0.055f, h.toFloat(), spinePaint)

        val titlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.color = Color.WHITE
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val maxWidth = w * 0.78f
        var lines: List<String> = emptyList()
        var size = w * 0.145f
        while (true) {
            titlePaint.textSize = size
            lines = wrapTitle(title.ifBlank { "未命名" }, titlePaint, maxWidth, 2)
            if (lines.size <= 2 || size <= w * 0.085f) break
            size *= 0.88f
        }
        var y = h * 0.28f + titlePaint.textSize
        for (line in lines) {
            c.drawText(line, w * 0.14f, y, titlePaint)
            y += titlePaint.textSize * 1.3f
        }

        cache.put(key, bmp)
        return bmp
    }

    /** 标题折行：英文数字整词 + 中文逐字，超出 maxLines 末行省略 */
    private fun wrapTitle(title: String, paint: Paint, maxWidth: Float, maxLines: Int): List<String> {
        val tokens = ArrayList<String>()
        var i = 0
        while (i < title.length) {
            val c = title[i]
            if (c.isWhitespace()) { i++; continue }
            val ascii = c.code in 0x21..0x7E
            if (ascii) {
                var j = i
                while (j < title.length && title[j].code in 0x21..0x7E) j++
                val word = title.substring(i, j)
                // 连字符 / 下划线作为优先断点，长英文词自然折行
                var start = 0
                for (k in word.indices) {
                    if ((word[k] == '-' || word[k] == '_') && k > start) {
                        tokens.add(word.substring(start, k + 1))
                        start = k + 1
                    }
                }
                if (start < word.length) tokens.add(word.substring(start))
                i = j
            } else {
                tokens.add(c.toString())
                i++
            }
        }
        val lines = ArrayList<String>()
        val sb = StringBuilder()
        for (t in tokens) {
            // 超长英文整词（如 sample-book）按字符回退，避免书名溢出封面
            val units = if (t.length > 8 && t.all { it.code in 0x21..0x7E }) t.map { it.toString() } else listOf(t)
            for (u in units) {
                val candidate = if (sb.isEmpty()) u else sb.toString() + u
                if (sb.isNotEmpty() && paint.measureText(candidate) > maxWidth) {
                    lines.add(sb.toString())
                    sb.setLength(0)
                    sb.append(u)
                } else {
                    sb.append(u)
                }
            }
        }
        if (sb.isNotEmpty()) lines.add(sb.toString())
        if (lines.size <= maxLines) return lines
        val kept = lines.take(maxLines).toMutableList()
        var last = kept.last()
        while (last.isNotEmpty() && paint.measureText("$last…") > maxWidth) last = last.dropLast(1)
        kept[kept.size - 1] = "$last…"
        return kept
    }
}
