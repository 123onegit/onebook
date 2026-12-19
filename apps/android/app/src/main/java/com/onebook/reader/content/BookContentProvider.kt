package com.onebook.reader.content

/**
 * 统一内容抽象（V2 设计 §1.2 核心接口）。
 * 阅读器内核只依赖此接口，不感知内容来源（本地文件 / 书源）。
 */
interface BookContentProvider {
    /** 目录（本地实现为 O(1) 查库；书源实现含网络与 TTL 缓存） */
    suspend fun getToc(bookId: String, forceRefresh: Boolean = false): List<com.onebook.reader.data.ChapterEntity>

    /** 取章节正文（净化后纯文本） */
    suspend fun getChapter(bookId: String, uid: String): ChapterState

    /** 预取相邻章节（方向感知，MVP 对本地实现为空操作——分片文件本身即索引） */
    suspend fun prefetch(bookId: String, aroundUid: String, direction: Direction, depth: Int) {}

    suspend fun invalidate(bookId: String) {}
}

enum class Direction { FORWARD, BACKWARD }

sealed interface ChapterState {
    /** 已就绪（本地命中分片 / 书源缓存命中后可立即排版） */
    data class Ready(val text: String) : ChapterState
    data object Loading : ChapterState
    data class Failed(val reason: String, val retryable: Boolean) : ChapterState
}
