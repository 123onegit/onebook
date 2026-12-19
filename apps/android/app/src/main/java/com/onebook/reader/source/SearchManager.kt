package com.onebook.reader.source

import android.os.SystemClock
import com.onebook.reader.data.AppDatabase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.channelFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

sealed interface SearchEvent {
    data class Started(val total: Int) : SearchEvent
    data class SourceResult(val source: BookSource, val books: List<SearchBook>, val ms: Long) : SearchEvent
    data class SourceFailed(val source: BookSource, val message: String, val ms: Long) : SearchEvent
    data object Done : SearchEvent
}

/**
 * 多源并发搜索（设计 §3.5 / US-04）：
 * 已启用书源并发请求、单源按 respondTime 限时（8～15s）、结果按源流式返回，UI 侧按书名+作者去重。
 */
class SearchManager(private val db: AppDatabase, private val repo: SourceRepository) {

    fun search(query: String, sourceId: String? = null): Flow<SearchEvent> = channelFlow {
        val all = db.bookSourceDao().getAllOnce()
        val entities = if (sourceId.isNullOrBlank()) {
            all.filter { it.enabled }
        } else {
            // 指定书源搜索（书源页「用此书源搜索书籍」）：即使暂时停用也允许显式搜索
            all.filter { it.id == sourceId || it.url == sourceId }
        }
        val sources = entities.map { BookSource.fromEntity(it) }
        send(SearchEvent.Started(sources.size))
        coroutineScope {
            val jobs = ArrayList<Job>(sources.size)
            sources.forEach { source ->
                jobs += launch {
                    val start = SystemClock.elapsedRealtime()
                    val limit = source.respondTime.coerceIn(8000, 15000).toLong()
                    val res = withTimeoutOrNull(limit) {
                        withContext(Dispatchers.IO) { runCatching { repo.search(source, query) } }
                    }
                    val ms = SystemClock.elapsedRealtime() - start
                    SourceHealth.record(db, source.url, res?.isSuccess == true, ms)
                    if (res == null) {
                        send(SearchEvent.SourceFailed(source, "请求超时（单源上限 ${limit / 1000}s）", ms))
                    } else {
                        res.fold(
                            onSuccess = { send(SearchEvent.SourceResult(source, it, ms)) },
                            onFailure = { send(SearchEvent.SourceFailed(source, it.message ?: "搜索失败", ms)) },
                        )
                    }
                }
            }
            jobs.forEach { it.join() }
        }
        send(SearchEvent.Done)
    }
}
