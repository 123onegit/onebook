package com.onebook.reader.source

import com.onebook.reader.data.BookSourceEntity
import org.json.JSONArray
import org.json.JSONObject

data class SearchRule(
    val bookList: String = "",
    val name: String = "",
    val author: String = "",
    val kind: String = "",
    val wordCount: String = "",
    val lastChapter: String = "",
    val intro: String = "",
    val coverUrl: String = "",
    val bookUrl: String = "",
)

data class BookInfoRule(
    val init: String = "",
    val name: String = "",
    val author: String = "",
    val kind: String = "",
    val wordCount: String = "",
    val lastChapter: String = "",
    val intro: String = "",
    val coverUrl: String = "",
    val tocUrl: String = "",
)

data class TocRule(
    val chapterList: String = "",
    val chapterName: String = "",
    val chapterUrl: String = "",
    val nextTocUrl: String = "",
)

data class ContentRule(
    val content: String = "",
    val title: String = "",
    val nextContentUrl: String = "",
    val webJs: String = "",
    val sourceRegex: String = "",
    val replaceRegex: String = "",
)

/**
 * 书源规则（兼容主流开源阅读书源 schema，设计 §3.2）。
 * 仅描述「如何解析」，不包含任何内置站点或内容。
 */
data class BookSource(
    val url: String,
    val name: String,
    val group: String = "",
    val comment: String = "",
    val enabled: Boolean = true,
    val enabledExplore: Boolean = false,
    val weight: Int = 0,
    val header: String = "",
    val searchUrl: String = "",
    val exploreUrl: String = "",
    val jsLib: String = "",
    val ruleSearch: SearchRule = SearchRule(),
    val ruleExplore: SearchRule = SearchRule(),
    val ruleBookInfo: BookInfoRule = BookInfoRule(),
    val ruleToc: TocRule = TocRule(),
    val ruleContent: ContentRule = ContentRule(),
    val concurrentRate: String = "",
    val respondTime: Int = 15000,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("bookSourceUrl", url)
        put("bookSourceName", name)
        put("bookSourceGroup", group)
        put("bookSourceComment", comment)
        put("enabled", enabled)
        put("enabledExplore", enabledExplore)
        put("weight", weight)
        put("header", header)
        put("searchUrl", searchUrl)
        put("exploreUrl", exploreUrl)
        put("jsLib", jsLib)
        put("ruleSearch", JSONObject().apply {
            put("bookList", ruleSearch.bookList); put("name", ruleSearch.name)
            put("author", ruleSearch.author); put("kind", ruleSearch.kind)
            put("wordCount", ruleSearch.wordCount); put("lastChapter", ruleSearch.lastChapter)
            put("intro", ruleSearch.intro); put("coverUrl", ruleSearch.coverUrl)
            put("bookUrl", ruleSearch.bookUrl)
        })
        put("ruleExplore", JSONObject().apply {
            put("bookList", ruleExplore.bookList); put("name", ruleExplore.name)
            put("author", ruleExplore.author); put("kind", ruleExplore.kind)
            put("wordCount", ruleExplore.wordCount); put("lastChapter", ruleExplore.lastChapter)
            put("intro", ruleExplore.intro); put("coverUrl", ruleExplore.coverUrl)
            put("bookUrl", ruleExplore.bookUrl)
        })
        put("ruleBookInfo", JSONObject().apply {
            put("init", ruleBookInfo.init)
            put("name", ruleBookInfo.name); put("author", ruleBookInfo.author)
            put("kind", ruleBookInfo.kind); put("wordCount", ruleBookInfo.wordCount)
            put("lastChapter", ruleBookInfo.lastChapter); put("intro", ruleBookInfo.intro)
            put("coverUrl", ruleBookInfo.coverUrl); put("tocUrl", ruleBookInfo.tocUrl)
        })
        put("ruleToc", JSONObject().apply {
            put("chapterList", ruleToc.chapterList); put("chapterName", ruleToc.chapterName)
            put("chapterUrl", ruleToc.chapterUrl); put("nextTocUrl", ruleToc.nextTocUrl)
        })
        put("ruleContent", JSONObject().apply {
            put("content", ruleContent.content); put("title", ruleContent.title)
            put("nextContentUrl", ruleContent.nextContentUrl); put("webJs", ruleContent.webJs)
            put("sourceRegex", ruleContent.sourceRegex); put("replaceRegex", ruleContent.replaceRegex)
        })
        put("concurrentRate", concurrentRate)
        put("respondTime", respondTime)
    }

    fun toEntity(successRate: Float = 0f, p75Ms: Long = 0, health: String = "unknown", lastCheckAt: Long = 0, lastUpdateTime: Long = System.currentTimeMillis()) =
        BookSourceEntity(
            id = url, url = url, name = name, groupName = group, enabled = enabled,
            weight = weight, json = toJson().toString(), successRate = successRate, p75Ms = p75Ms,
            health = health, lastCheckAt = lastCheckAt, enabledExplore = enabledExplore,
            lastUpdateTime = lastUpdateTime,
        )

    companion object {
        fun parse(json: String): BookSource {
            val o = JSONObject(json)
            val search = o.optJSONObject("ruleSearch") ?: JSONObject()
            val explore = o.optJSONObject("ruleExplore") ?: JSONObject()
            val info = o.optJSONObject("ruleBookInfo") ?: JSONObject()
            val toc = o.optJSONObject("ruleToc") ?: JSONObject()
            val content = o.optJSONObject("ruleContent") ?: JSONObject()
            val url = o.optString("bookSourceUrl").ifBlank { o.optString("url") }
            return BookSource(
                url = url.trim(),
                name = o.optString("bookSourceName").ifBlank { o.optString("name") }.trim(),
                group = o.strOrArray("bookSourceGroup").ifBlank { o.strOrArray("group") },
                comment = o.optString("bookSourceComment").takeIf { it != "null" }.orEmpty(),
                enabled = o.optBoolean("enabled", true),
                enabledExplore = o.optBoolean("enabledExplore", false),
                weight = o.optInt("weight", 0),
                header = o.optString("header").takeIf { it != "null" }.orEmpty(),
                searchUrl = o.optString("searchUrl").takeIf { it != "null" }.orEmpty(),
                exploreUrl = o.optString("exploreUrl").takeIf { it != "null" }.orEmpty(),
                jsLib = o.optString("jsLib").takeIf { it != "null" }.orEmpty(),
                ruleSearch = SearchRule(
                    bookList = search.str("bookList").ifBlank { search.str("list") },
                    name = search.str("name"),
                    author = search.str("author"), kind = search.str("kind"),
                    wordCount = search.str("wordCount"), lastChapter = search.str("lastChapter"),
                    intro = search.str("intro"),
                    coverUrl = search.str("coverUrl").ifBlank { search.str("cover") },
                    bookUrl = search.str("bookUrl").ifBlank { search.str("detail") },
                ),
                ruleExplore = SearchRule(
                    bookList = explore.str("bookList").ifBlank { explore.str("list") },
                    name = explore.str("name"),
                    author = explore.str("author"), kind = explore.str("kind"),
                    wordCount = explore.str("wordCount"), lastChapter = explore.str("lastChapter"),
                    intro = explore.str("intro"),
                    coverUrl = explore.str("coverUrl").ifBlank { explore.str("cover") },
                    bookUrl = explore.str("bookUrl").ifBlank { explore.str("detail") },
                ),
                ruleBookInfo = BookInfoRule(
                    init = info.str("init"),
                    name = info.str("name"), author = info.str("author"), kind = info.str("kind"),
                    wordCount = info.str("wordCount"), lastChapter = info.str("lastChapter"),
                    intro = info.str("intro"),
                    coverUrl = info.str("coverUrl").ifBlank { info.str("cover") },
                    tocUrl = info.str("tocUrl"),
                ),
                ruleToc = TocRule(
                    chapterList = toc.str("chapterList").ifBlank { toc.str("list") },
                    chapterName = toc.str("chapterName").ifBlank { toc.str("name") },
                    chapterUrl = toc.str("chapterUrl").ifBlank { toc.str("url") },
                    nextTocUrl = toc.str("nextTocUrl").ifBlank { toc.str("next") },
                ),
                ruleContent = ContentRule(
                    content = content.str("content"), title = content.str("title"),
                    nextContentUrl = content.str("nextContentUrl").ifBlank { content.str("next") },
                    webJs = content.str("webJs"),
                    sourceRegex = content.str("sourceRegex"), replaceRegex = content.str("replaceRegex"),
                ),
                concurrentRate = o.optString("concurrentRate").takeIf { it != "null" }.orEmpty(),
                respondTime = o.optInt("respondTime", 15000).coerceIn(3000, 60000),
            )
        }

        private fun JSONObject.str(key: String): String = optString(key).takeIf { it != "null" } ?: ""

        private fun JSONObject.strOrArray(key: String): String {
            val v = opt(key) ?: return ""
            return when (v) {
                is JSONArray -> (0 until v.length()).joinToString(",") { v.optString(it) }
                is JSONObject -> v.toString()
                else -> v.toString().takeIf { it != "null" } ?: ""
            }
        }

        /** 支持单条对象或数组，也容忍分享文本里夹带 JSON、BOM / 首尾说明文字 / 嵌套数组 */
        fun parseAll(text: String): List<BookSource> {
            val trimmed = text.removePrefix("\uFEFF").trim()
            if (trimmed.isEmpty()) throw IllegalArgumentException("文件内容为空")
            val starts = listOf(trimmed.indexOf('['), trimmed.indexOf('{'))
                .filter { it >= 0 }.sorted()
            for (start in starts) {
                val raw = extractJsonValue(trimmed, start) ?: continue
                val parsed = runCatching { parseValue(raw) }.getOrNull()
                if (!parsed.isNullOrEmpty()) {
                    return parsed.distinctBy { it.url.ifBlank { it.name + "|" + it.searchUrl } }
                }
            }
            throw IllegalArgumentException("不是有效的书源 JSON")
        }

        private fun parseValue(raw: String): List<BookSource> {
            val body = raw.trim()
            if (body.startsWith("[")) {
                val arr = JSONArray(body)
                return (0 until arr.length()).mapNotNull { i ->
                    when (val v = arr.opt(i)) {
                        is JSONObject -> if (looksLikeSource(v)) parse(v.toString()) else null
                        is String -> runCatching { parse(v) }.getOrNull()
                        else -> null
                    }
                }
            }
            val o = JSONObject(body)
            if (looksLikeSource(o)) return listOf(parse(body))
            val found = ArrayList<BookSource>()
            collectSourceObjects(o, found)
            return found
        }

        private fun looksLikeSource(o: JSONObject): Boolean =
            o.has("bookSourceUrl") || o.has("url") ||
                (o.has("bookSourceName") && (o.has("ruleSearch") || o.has("searchUrl")))

        /** 兼容 {"sources":[...]} / {"data":{"bookSources":[...]}} 等包装结构 */
        private fun collectSourceObjects(o: JSONObject, out: MutableList<BookSource>) {
            val keys = o.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                when (val v = o.opt(key)) {
                    is JSONArray -> {
                        for (i in 0 until v.length()) {
                            val item = v.optJSONObject(i) ?: continue
                            if (looksLikeSource(item)) {
                                runCatching { parse(item.toString()) }.getOrNull()?.let { out.add(it) }
                            }
                        }
                    }
                    is JSONObject -> {
                        if (looksLikeSource(v)) {
                            runCatching { parse(v.toString()) }.getOrNull()?.let { out.add(it) }
                        } else {
                            collectSourceObjects(v, out)
                        }
                    }
                    else -> {}
                }
            }
        }

        /** 从 start 处的 [ 或 { 起，按括号配对提取完整 JSON（忽略字符串内的括号与转义） */
        private fun extractJsonValue(s: String, start: Int): String? {
            val open = s.getOrNull(start) ?: return null
            if (open != '[' && open != '{') return null
            val stack = ArrayDeque<Char>()
            var inString = false
            var escaped = false
            for (i in start until s.length) {
                val c = s[i]
                if (inString) {
                    when {
                        escaped -> escaped = false
                        c == '\\' -> escaped = true
                        c == '"' -> inString = false
                    }
                    continue
                }
                when (c) {
                    '"' -> inString = true
                    '{', '[' -> stack.addLast(c)
                    '}', ']' -> {
                        val expected = if (c == '}') '{' else '['
                        if (stack.isEmpty() || stack.last() != expected) return null
                        stack.removeLast()
                        if (stack.isEmpty()) return s.substring(start, i + 1)
                    }
                }
            }
            return null
        }

        fun fromEntity(entity: BookSourceEntity): BookSource = try {
            parse(entity.json)
        } catch (e: Exception) {
            BookSource(url = entity.url, name = entity.name, group = entity.groupName, enabled = entity.enabled)
        }
    }
}

data class ValidationIssue(val field: String, val message: String, val fatal: Boolean = true)

object SourceValidator {
    /**
     * 校验书源。仅「bookSourceUrl 为空」视为致命错误（无法作为唯一标识入库）；
     * 缺字段 / 规则语法差异等作为提示，不阻断导入，便于导入后到编辑页测试修正。
     */
    fun validate(s: BookSource): List<ValidationIssue> {
        val list = mutableListOf<ValidationIssue>()
        if (s.url.isBlank()) list.add(ValidationIssue("bookSourceUrl", "缺少 bookSourceUrl，无法导入", true))
        if (s.name.isBlank()) list.add(ValidationIssue("bookSourceName", "书源名称为空，将使用域名代替", false))
        if (s.url.isNotBlank() && !s.url.startsWith("http://") && !s.url.startsWith("https://")) {
            list.add(ValidationIssue("bookSourceUrl", "bookSourceUrl 不是 http(s) 地址", false))
        }
        if (s.searchUrl.isBlank()) list.add(ValidationIssue("searchUrl", "缺少 searchUrl，可稍后在编辑页补充", false))
        if (s.ruleSearch.bookList.isBlank()) {
            list.add(ValidationIssue("ruleSearch.bookList", "缺少 ruleSearch.bookList", false))
        } else if (s.ruleSearch.name.isBlank()) {
            list.add(ValidationIssue("ruleSearch.name", "缺少 ruleSearch.name", false))
        }
        if (s.ruleToc.chapterList.isBlank()) {
            list.add(ValidationIssue("ruleToc.chapterList", "缺少 ruleToc.chapterList", false))
        } else {
            if (s.ruleToc.chapterName.isBlank()) list.add(ValidationIssue("ruleToc.chapterName", "缺少 ruleToc.chapterName", false))
            if (s.ruleToc.chapterUrl.isBlank()) list.add(ValidationIssue("ruleToc.chapterUrl", "缺少 ruleToc.chapterUrl", false))
        }
        if (s.ruleContent.content.isBlank()) {
            list.add(ValidationIssue("ruleContent.content", "缺少 ruleContent.content", false))
        }
        if (s.header.isNotBlank()) {
            try {
                JSONObject(s.header)
            } catch (e: Exception) {
                list.add(ValidationIssue("header", "header 不是合法 JSON 对象", false))
            }
        }
        // 规则语法预检：CSS 选择器可解析（部分源使用 js/正则扩展语法，仅提示）
        list.addAll(checkRuleSyntax("ruleSearch.bookList", s.ruleSearch.bookList, isList = true))
        list.addAll(checkRuleSyntax("ruleToc.chapterList", s.ruleToc.chapterList, isList = true))
        list.addAll(checkRuleSyntax("ruleContent.content", s.ruleContent.content, isList = false))
        return list
    }

    private fun checkRuleSyntax(field: String, rule: String, isList: Boolean): List<ValidationIssue> {
        val r = rule.trim()
        if (r.isBlank()) return emptyList()
        val issue = mutableListOf<ValidationIssue>()
        if (r.startsWith("css:", true) || r.startsWith("@css:", true) || r.startsWith(".") || r.startsWith("#")) {
            val body = r.removePrefix("@css:").removePrefix("css:").trim()
            val sel = if (isList) body else body.substringBeforeLast('@', body)
            try {
                org.jsoup.Jsoup.parse("<div></div>").select(sel)
            } catch (e: Exception) {
                issue.add(ValidationIssue(field, "CSS 选择器语法可能不被内置解析器支持：${sel.take(60)}", false))
            }
        }
        if (r.contains("<js>") && !r.contains("</js>")) {
            issue.add(ValidationIssue(field, "JS 代码块缺少 </js>", false))
        }
        return issue
    }
}
