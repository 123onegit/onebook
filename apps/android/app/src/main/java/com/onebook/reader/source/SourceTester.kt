package com.onebook.reader.source

import android.os.SystemClock

data class TestStage(
    val key: String,
    val title: String,
    val ok: Boolean,
    val ms: Long,
    val hits: Int = 0,
    val snippet: String = "",
    val error: String = "",
)

/** 书源三段式测试（设计 §3.4 / 页面 08）：搜索 → 目录 → 正文，逐段给出耗时/命中/片段/错误 */
class SourceTester(private val repo: SourceRepository) {

    suspend fun runAll(source: BookSource, keyword: String, bookUrl: String = "", chapterUrl: String = ""): List<TestStage> {
        val stages = mutableListOf<TestStage>()
        var derivedBookUrl = bookUrl.trim()
        var derivedChapterUrl = chapterUrl.trim()

        // 1. 搜索
        val t1 = SystemClock.elapsedRealtime()
        val searchStage = try {
            val list = repo.search(source, keyword.ifBlank { "测试" })
            if (derivedBookUrl.isBlank()) derivedBookUrl = list.firstOrNull()?.bookUrl.orEmpty()
            TestStage(
                key = "search", title = "① 测试搜索", ok = list.isNotEmpty(),
                ms = SystemClock.elapsedRealtime() - t1, hits = list.size,
                snippet = list.take(3).joinToString("\n") { "${it.name} · ${it.author.ifBlank { "佚名" }}" }
                    .ifBlank { "规则命中 0 条（关键词无结果、站点防爬或书源需要登录）" },
                error = if (list.isEmpty()) "规则命中 0 条（关键词无结果、站点防爬或书源需要登录）" else "",
            )
        } catch (e: Exception) {
            TestStage("search", "① 测试搜索", false, SystemClock.elapsedRealtime() - t1, error = e.message ?: "搜索失败")
        }
        stages += searchStage

        // 2. 目录
        val t2 = SystemClock.elapsedRealtime()
        val tocStage = if (derivedBookUrl.isBlank()) {
            TestStage("toc", "② 测试目录", false, 0, error = "缺少书籍地址：请填写详情页 URL 或先让搜索命中")
        } else {
            try {
                val toc = repo.toc(source, derivedBookUrl)
                if (derivedChapterUrl.isBlank()) derivedChapterUrl = toc.firstOrNull()?.url.orEmpty()
                TestStage(
                    key = "toc", title = "② 测试目录", ok = toc.isNotEmpty(),
                    ms = SystemClock.elapsedRealtime() - t2, hits = toc.size,
                    snippet = toc.take(3).joinToString("\n") { it.title },
                )
            } catch (e: Exception) {
                TestStage("toc", "② 测试目录", false, SystemClock.elapsedRealtime() - t2, error = e.message ?: "目录失败")
            }
        }
        stages += tocStage

        // 3. 正文
        val t3 = SystemClock.elapsedRealtime()
        val contentStage = if (derivedChapterUrl.isBlank()) {
            TestStage("content", "③ 测试正文", false, 0, error = "缺少章节地址：请填写章节 URL 或先让目录命中")
        } else {
            try {
                val content = repo.content(source, derivedChapterUrl)
                TestStage(
                    key = "content", title = "③ 测试正文", ok = content.text.isNotBlank(),
                    ms = SystemClock.elapsedRealtime() - t3, hits = content.text.length,
                    snippet = content.text.take(140),
                )
            } catch (e: Exception) {
                TestStage("content", "③ 测试正文", false, SystemClock.elapsedRealtime() - t3, error = e.message ?: "正文失败")
            }
        }
        stages += contentStage
        return stages
    }
}
