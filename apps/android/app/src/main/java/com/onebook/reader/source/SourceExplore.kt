package com.onebook.reader.source

import org.json.JSONArray

/** 发现页（书城）栏目：标题 + 相对/绝对地址（可含 {{page}} 或 @js: 片段） */
data class ExploreCategory(val title: String, val url: String)

/**
 * 解析开源阅读书源的 exploreUrl（发现页配置）。兼容三种常见写法：
 * 1) 纯文本行：`分类名::/path/{{page}}`（可夹带 `————分类————` 分组说明行）
 * 2) JSON 数组：`[{"title":"分类名","url":"/path/{{page}}","style":{...}}]`
 * 3) 整段 JS：`@js: ...` / `<js>...</js>`，执行结果再按 1/2 解析
 */
object SourceExplore {

    private val PREFER_KEYWORDS = listOf("排行", "热门", "最新", "书库", "全部", "推荐", "总榜", "人气")

    fun categories(source: BookSource): List<ExploreCategory> {
        val raw = source.exploreUrl.trim()
        if (raw.isEmpty()) return emptyList()
        val text = if (looksLikeJs(raw)) {
            runCatching {
                RuleEngine.eval(
                    raw,
                    "",
                    source.url.substringBefore('#'),
                    mapOf("page" to "1", "key" to ""),
                    source,
                )
            }.getOrElse {
                // 发现页 JS 依赖登录态 / 高级接口时解析失败：不阻断书城，跳过该书源
                return emptyList()
            }.trim()
        } else {
            raw
        }
        if (text.isEmpty()) return emptyList()
        val list = if (text.startsWith("[")) parseJson(text).ifEmpty { parseLines(text) } else parseLines(text)
        return list.distinctBy { it.url }
    }

    /** 默认栏目：优先「排行/热门/最新/书库/全部/推荐」，找不到则用第一个栏目 */
    fun defaultIndex(list: List<ExploreCategory>): Int {
        if (list.isEmpty()) return -1
        for (kw in PREFER_KEYWORDS) {
            val idx = list.indexOfFirst { it.title.contains(kw) }
            if (idx >= 0) return idx
        }
        return 0
    }

    private fun looksLikeJs(raw: String): Boolean {
        val t = raw.trimStart()
        return t.startsWith("@js:") || t.startsWith("<js>") || t.contains("<js>")
    }

    private fun parseJson(text: String): List<ExploreCategory> {
        val arr = runCatching { JSONArray(text) }.getOrNull() ?: return emptyList()
        val out = ArrayList<ExploreCategory>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val title = o.optString("title").ifBlank { o.optString("name") }.trim()
            val url = o.optString("url").trim()
            if (title.isBlank() || url.isBlank()) continue
            out.add(ExploreCategory(title, url))
        }
        return out
    }

    private fun parseLines(text: String): List<ExploreCategory> {
        val out = ArrayList<ExploreCategory>()
        for (rawLine in text.lines()) {
            val line = rawLine.trim()
            if (line.isEmpty()) continue
            val idx = line.indexOf("::")
            if (idx <= 0) continue // 分组说明行（————分类————、以下是xxx）直接跳过
            val title = line.substring(0, idx).trim().trim('—', '-', '=', ' ', '\u3000')
            val url = line.substring(idx + 2).trim()
            if (title.isEmpty() || url.isEmpty()) continue
            out.add(ExploreCategory(title, url))
        }
        return out
    }
}
