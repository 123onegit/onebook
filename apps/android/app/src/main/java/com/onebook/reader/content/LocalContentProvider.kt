package com.onebook.reader.content

import com.onebook.reader.data.AppDatabase
import com.onebook.reader.data.ChapterEntity
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.max
import kotlin.math.min

/**
 * 本地内容 Provider（设计 §1.2 LocalChapterProvider）。
 * L1 章节缓存：内存 LRU + 分片文件直读（O(1) 定位，保持打开速度 ≤200ms 路径）。
 */
class LocalContentProvider(
    private val db: AppDatabase,
) : BookContentProvider {

    /** L1 内存缓存：key = bookId:uid，LRU 上限 16 章 */
    private val lru = LinkedHashMap<String, String>(16, 0.75f, true)
    private val lock = Any()

    override suspend fun getToc(bookId: String, forceRefresh: Boolean): List<ChapterEntity> =
        db.chapterDao().getToc(bookId)

    override suspend fun getChapter(bookId: String, uid: String): ChapterState {
        synchronized(lock) { lru["$bookId:$uid"] }?.let { return ChapterState.Ready(it) }
        val chapter = db.chapterDao().get(bookId, uid)
            ?: return ChapterState.Failed("章节不存在", false)
        return try {
            val text = java.io.File(chapter.contentUri).readText(Charsets.UTF_8)
            synchronized(lock) {
                lru["$bookId:$uid"] = text
                if (lru.size > 16) lru.remove(lru.keys.first())
            }
            ChapterState.Ready(text)
        } catch (e: Exception) {
            ChapterState.Failed(e.message ?: "读取失败", true)
        }
    }

    override suspend fun invalidate(bookId: String) {
        synchronized(lock) {
            val it = lru.keys.iterator()
            while (it.hasNext()) if (it.next().startsWith("$bookId:")) it.remove()
        }
    }

    companion object {
        /** 章节全文 = 标题 + 正文（阅读器渲染用；标题独立展示在首页头部） */
        fun composeChapterText(title: String, body: String): String =
            if (body.startsWith(title)) body else "$title\n\n$body"

        /** clamp 工具：toc 邻章定位 */
        fun neighbor(toc: List<ChapterEntity>, idx: Int, dir: Direction): ChapterEntity? {
            val next = if (dir == Direction.FORWARD) idx + 1 else idx - 1
            return toc.getOrNull(max(0, min(next, toc.size - 1))).takeIf { next in toc.indices }
        }
    }
}
