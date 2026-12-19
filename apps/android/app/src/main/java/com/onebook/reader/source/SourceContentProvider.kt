package com.onebook.reader.source

import android.content.Context
import android.os.SystemClock
import androidx.room.withTransaction
import com.onebook.reader.content.BookContentProvider
import com.onebook.reader.content.ChapterState
import com.onebook.reader.content.Direction
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.data.ChapterEntity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/** 书源健康度记录：不自动联网探测未启用源，只记录真实请求结果 */
object SourceHealth {
    suspend fun record(db: AppDatabase, sourceId: String, ok: Boolean, ms: Long) {
        val entity = db.bookSourceDao().getById(sourceId) ?: return
        val rate = if (entity.lastCheckAt == 0L) (if (ok) 100f else 0f) else entity.successRate * 0.7f + (if (ok) 100f else 0f) * 0.3f
        val p75 = if (entity.p75Ms == 0L) ms else (entity.p75Ms * 0.7 + ms * 0.3).toLong()
        val health = when {
            !ok && entity.health == "failed" -> "failed"
            !ok -> "failed"
            p75 > 4000 -> "slow"
            else -> "ok"
        }
        db.bookSourceDao().updateHealth(sourceId, rate, p75, health, System.currentTimeMillis())
    }
}

/**
 * 书源内容 Provider（设计 §1.2 SourceChapterProvider）：
 * 已缓存章节直读 L1 缓存文件；未命中执行 ruleContent → 净化 → 落盘 → Ready。
 * 失败返回可重试的 Failed，不白屏、不阻塞已缓存章节翻页。
 */
class SourceContentProvider(
    private val context: Context,
    private val db: AppDatabase,
    private val repo: SourceRepository = SourceRepository(db),
) : BookContentProvider {

    override suspend fun getToc(bookId: String, forceRefresh: Boolean): List<ChapterEntity> {
        if (forceRefresh) {
            runCatching { repo.refreshToc(bookId) }
        }
        return db.chapterDao().getToc(bookId)
    }

    override suspend fun getChapter(bookId: String, uid: String): ChapterState = withContext(Dispatchers.IO) {
        val chapter = db.chapterDao().get(bookId, uid)
            ?: return@withContext ChapterState.Failed("章节不存在", false)

        if (chapter.cached && chapter.contentUri.isNotBlank()) {
            val f = File(chapter.contentUri)
            if (f.exists()) {
                return@withContext try {
                    ChapterState.Ready(f.readText(Charsets.UTF_8))
                } catch (e: Exception) {
                    ChapterState.Failed("缓存读取失败，可重试", true)
                }
            }
        }

        val book = db.bookDao().getById(bookId)
            ?: return@withContext ChapterState.Failed("书籍不存在", false)
        val entity = db.bookSourceDao().getById(book.origin)
            ?: return@withContext ChapterState.Failed("书源已删除，无法加载未缓存章节", false)
        val app = context.applicationContext as? com.onebook.reader.App
        if (app != null && !app.plugins.isSourceEnabled(entity.id)) {
            return@withContext ChapterState.Failed("「书源」插件未启用（或所属扩展插件已停用），可到 我的 → 插件 开启后重试", true)
        }
        if (!entity.enabled) {
            return@withContext ChapterState.Failed("书源已停用，可在书源页重新启用后重试", true)
        }
        val url = chapter.sourceUrl
        if (url.isBlank()) return@withContext ChapterState.Failed("章节地址为空", false)
        val source = BookSource.fromEntity(entity)
        val start = SystemClock.elapsedRealtime()
        return@withContext try {
            val content = repo.content(source, url)
            val text = content.text.ifBlank { "（本章正文为空）" }
            val dir = File(context.filesDir, "cache/$bookId").apply { mkdirs() }
            val f = File(dir, "${uid}.txt")
            f.writeText(text, Charsets.UTF_8)
            db.chapterDao().markCached(bookId, uid, f.absolutePath, System.currentTimeMillis())
            SourceHealth.record(db, source.url, true, SystemClock.elapsedRealtime() - start)
            ChapterState.Ready(text)
        } catch (e: Exception) {
            SourceHealth.record(db, source.url, false, SystemClock.elapsedRealtime() - start)
            ChapterState.Failed(e.message ?: "正文加载失败", true)
        }
    }

    override suspend fun prefetch(bookId: String, aroundUid: String, direction: Direction, depth: Int) {
        // 预取：低优先级后台执行，失败静默（不弹窗、不进首帧）
        val toc = db.chapterDao().getToc(bookId)
        val idx = toc.indexOfFirst { it.uid == aroundUid }
        if (idx < 0) return
        val step = if (direction == Direction.FORWARD) 1 else -1
        var count = 0
        var i = idx + step
        while (i in toc.indices && count < depth) {
            val ch = toc[i]
            if (!ch.cached) {
                val state = getChapter(bookId, ch.uid)
                if (state is ChapterState.Ready) count++
            }
            i += step
        }
    }

    override suspend fun invalidate(bookId: String) {
        val dir = File(context.filesDir, "cache/$bookId")
        dir.deleteRecursively()
        db.chapterDao().getToc(bookId).forEach { ch ->
            if (ch.cached) {
                db.chapterDao().insertAll(listOf(ch.copy(cached = false, contentUri = "")))
            }
        }
    }

    /** 清理某书全部正文缓存文件（保留目录与已读进度） */
    suspend fun clearCache(bookId: String): Long {
        val dir = File(context.filesDir, "cache/$bookId")
        var bytes = 0L
        if (dir.exists()) {
            dir.walkBottomUp().filter { it.isFile }.forEach { bytes += it.length(); it.delete() }
        }
        val toc = db.chapterDao().getToc(bookId)
        val cleared = toc.map { it.copy(cached = false, contentUri = "") }
        db.chapterDao().deleteByBook(bookId)
        db.chapterDao().insertAll(cleared)
        return bytes
    }
}
