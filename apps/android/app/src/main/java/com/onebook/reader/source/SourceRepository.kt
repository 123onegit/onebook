package com.onebook.reader.source

import android.text.Html
import androidx.room.withTransaction
import com.onebook.reader.content.ImportManager
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.data.BookEntity
import com.onebook.reader.data.BookSourceBindingEntity
import com.onebook.reader.data.ChapterEntity
import com.onebook.reader.data.ProgressEntity
import org.jsoup.Jsoup
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder

data class SearchBook(
    val name: String,
    val author: String = "",
    val kind: String = "",
    val wordCount: String = "",
    val lastChapter: String = "",
    val intro: String = "",
    val coverUrl: String = "",
    val bookUrl: String = "",
    val sourceId: String = "",
    val sourceName: String = "",
)

data class BookDetailInfo(
    val name: String = "",
    val author: String = "",
    val kind: String = "",
    val wordCount: String = "",
    val lastChapter: String = "",
    val intro: String = "",
    val coverUrl: String = "",
    val tocUrl: String = "",
    val bookUrl: String = "",
)

data class TocItem(val title: String, val url: String)

data class ChapterContent(val title: String = "", val text: String = "")

/** 书籍 JSON 导入结果：新加入书架 / 已在书架（含补充绑定） */
enum class BookImportResult { ADDED, EXISTING }

/** 切换书源后的结果：新目录 + 对应到的章节下标 */
data class SourceSwitchResult(
    val toc: List<ChapterEntity>,
    val chapterIdx: Int,
    val sourceName: String,
    val book: BookEntity,
)

/**
 * 书源链路编排（设计 §3.5）：
 * searchUrl → ruleSearch → ruleBookInfo + ruleToc → 加入书架（不下载全文）→ ruleContent 按需拉取。
 * 所有请求只发往 source.url 所指域名或其显式规则中的 URL。
 */
class SourceRepository(private val db: AppDatabase) {

    fun search(source: BookSource, key: String, page: Int = 1): List<SearchBook> {
        val vars = mapOf(
            "key" to key,
            "page" to page.toString(),
            "host" to hostOf(source.url),
        )
        val urlTpl = source.searchUrl.trim()
        if (urlTpl.isBlank()) {
            throw RuleException("该书源未配置搜索地址（searchUrl），无法搜索；可到书源编辑页补充或换一个书源")
        }
        val rawUrl = RuleEngine.fillUrlTemplate(urlTpl, vars, source, source.url.substringBefore('#'))
        if (rawUrl.isBlank()) throw RuleException("searchUrl 模板未生成有效地址（模板返回为空，请检查书源规则）")
        val absUrl = RuleEngine.resolveUrl(source.url.substringBefore('#'), rawUrl)
        val rule = source.ruleSearch
        if (rule.bookList.isBlank()) throw RuleException("书源缺少搜索列表规则（ruleSearch.bookList / list）")
        val html = SourceHttp.get(absUrl, source, referer = source.url.substringBefore('#'))
        return parseRuleList(source, rule, html, absUrl, vars)
    }

    /**
     * 发现页 / 书城：按 exploreUrl 给出的栏目地址 + ruleExplore 规则拉取书籍列表。
     * 未配置 ruleExplore 时回退到 ruleSearch（部分书源发现页与搜索页结构一致）。
     */
    fun explore(source: BookSource, categoryUrl: String, page: Int = 1): List<SearchBook> {
        val rule = if (source.ruleExplore.bookList.isNotBlank()) source.ruleExplore else source.ruleSearch
        if (rule.bookList.isBlank()) {
            throw RuleException("该书源缺少发现页列表规则（ruleExplore.bookList），可在书源编辑页补充或改用搜索")
        }
        val tpl = categoryUrl.trim()
        if (tpl.isBlank()) throw RuleException("发现页栏目地址为空（exploreUrl）")
        val vars = mapOf("key" to "", "page" to page.toString(), "host" to hostOf(source.url))
        val base = source.url.substringBefore('#')
        val rawUrl = RuleEngine.fillUrlTemplate(tpl, vars, source, base)
        if (rawUrl.isBlank()) throw RuleException("发现页地址模板未生成有效地址（请检查 exploreUrl）")
        val absUrl = RuleEngine.resolveUrl(base, rawUrl)
        val html = SourceHttp.get(absUrl, source, referer = base)
        return parseRuleList(source, rule, html, absUrl, vars)
    }

    private fun parseRuleList(
        source: BookSource,
        r: SearchRule,
        html: String,
        absUrl: String,
        vars: Map<String, String>,
    ): List<SearchBook> {
        val doc = Jsoup.parse(html, absUrl)
        val root: Any = if (isJsonRule(r.bookList) || RuleEngine.hasJs(r.bookList)) html else doc
        val nodes = RuleEngine.evalList(r.bookList, root, absUrl, vars, source)
        val out = ArrayList<SearchBook>(nodes.size)
        for (node in nodes) {
            val name = RuleEngine.eval(r.name, node, absUrl, vars, source).trim()
            if (name.isBlank()) continue
            val bookUrl = RuleEngine.eval(r.bookUrl, node, absUrl, vars, source).trim()
            if (bookUrl.isBlank()) continue
            val resolvedBookUrl = RuleEngine.resolveUrl(absUrl, bookUrl).let { u ->
                if (u.startsWith("http://") || u.startsWith("https://") || u.startsWith("data:")) u
                else RuleEngine.resolveUrl(source.url.substringBefore('#'), bookUrl)
            }
            out.add(
                SearchBook(
                    name = name,
                    author = RuleEngine.eval(r.author, node, absUrl, vars, source).trim(),
                    kind = RuleEngine.eval(r.kind, node, absUrl, vars, source).trim(),
                    wordCount = RuleEngine.eval(r.wordCount, node, absUrl, vars, source).trim(),
                    lastChapter = RuleEngine.eval(r.lastChapter, node, absUrl, vars, source).trim(),
                    intro = cleanBrief(RuleEngine.eval(r.intro, node, absUrl, vars, source)),
                    coverUrl = RuleEngine.eval(r.coverUrl, node, absUrl, vars, source).trim()
                        .let { if (it.isBlank()) "" else RuleEngine.resolveUrl(absUrl, it) },
                    bookUrl = resolvedBookUrl,
                    sourceId = source.url,
                    sourceName = source.name,
                )
            )
        }
        return out
    }

    fun bookInfo(source: BookSource, bookUrl: String, fallback: SearchBook? = null): BookDetailInfo {
        val info = BookDetailInfo(
            name = fallback?.name.orEmpty(),
            author = fallback?.author.orEmpty(),
            kind = fallback?.kind.orEmpty(),
            wordCount = fallback?.wordCount.orEmpty(),
            lastChapter = fallback?.lastChapter.orEmpty(),
            intro = fallback?.intro.orEmpty(),
            coverUrl = fallback?.coverUrl.orEmpty(),
            tocUrl = bookUrl,
            bookUrl = bookUrl,
        )
        val r = source.ruleBookInfo
        val hasAny = listOf(r.init, r.name, r.author, r.intro, r.coverUrl, r.tocUrl, r.kind, r.wordCount, r.lastChapter).any { it.isNotBlank() }
        if (!hasAny) return info
        return try {
            val html = SourceHttp.get(bookUrl, source)
            val doc = Jsoup.parse(html, bookUrl)
            val vars = mapOf("key" to info.name, "page" to "1")
            // init 规则：JSON 接口型书源先产出 JSON 根节点
            var jsonRoot: Any? = null
            if (r.init.isNotBlank()) {
                val initBase: Any = if (isJsonRule(r.init) || RuleEngine.hasJs(r.init)) html else doc
                val out = RuleEngine.eval(r.init, initBase, bookUrl, vars, source).trim()
                jsonRoot = when {
                    out.startsWith("{") -> runCatching { JSONObject(out) }.getOrNull()
                    out.startsWith("[") -> runCatching { JSONArray(out) }.getOrNull()
                    else -> null
                }
            }
            fun pick(rule: String, cur: String): String {
                if (rule.isBlank()) return cur
                val node: Any = when {
                    jsonRoot != null -> jsonRoot
                    isJsonRule(rule) || RuleEngine.hasJs(rule) -> html
                    else -> doc
                }
                return runCatching { RuleEngine.eval(rule, node, bookUrl, vars, source).trim() }.getOrDefault("").ifBlank { cur }
            }
            val evalAll = listOf(r.name, r.author, r.kind, r.wordCount, r.lastChapter, r.intro, r.coverUrl, r.tocUrl)
            if (evalAll.all { it.isBlank() }) return info
            info.copy(
                name = pick(r.name, info.name),
                author = pick(r.author, info.author),
                kind = pick(r.kind, info.kind),
                wordCount = pick(r.wordCount, info.wordCount),
                lastChapter = pick(r.lastChapter, info.lastChapter),
                intro = cleanBrief(pick(r.intro, info.intro)),
                coverUrl = pick(r.coverUrl, info.coverUrl).let {
                    if (it.isBlank()) it else RuleEngine.resolveUrl(bookUrl, it)
                },
                tocUrl = RuleEngine.resolveUrl(bookUrl, pick(r.tocUrl, info.tocUrl).ifBlank { bookUrl }),
            )
        } catch (e: RuleException) {
            if (info.name.isBlank()) throw e else info
        }
    }

    fun toc(source: BookSource, tocUrl: String, maxPages: Int = 30): List<TocItem> {
        val rule = source.ruleToc
        if (rule.chapterList.isBlank()) {
            throw RuleException("书源缺少目录规则（ruleToc.chapterList / list）")
        }
        val visited = LinkedHashSet<String>()
        val out = ArrayList<TocItem>()
        var current = tocUrl
        var page = 0
        val vars = mapOf("page" to "1")
        while (current.isNotBlank() && visited.add(current) && page < maxPages) {
            page++
            val html = SourceHttp.get(current, source)
            val doc = Jsoup.parse(html, current)
            val listRoot: Any = if (isJsonRule(rule.chapterList) || RuleEngine.hasJs(rule.chapterList)) html else doc
            val nodes = RuleEngine.evalList(rule.chapterList, listRoot, current, vars, source)
            for (node in nodes) {
                val name = RuleEngine.eval(rule.chapterName, node, current, vars, source).trim()
                if (name.isBlank()) continue
                val u = RuleEngine.eval(rule.chapterUrl, node, current, vars, source).trim()
                if (u.isBlank()) continue
                out.add(TocItem(name, RuleEngine.resolveUrl(current, u)))
            }
            if (visited.size >= maxPages) break
            if (rule.nextTocUrl.isBlank()) break
            val nextRoot: Any = if (isJsonRule(rule.nextTocUrl) || RuleEngine.hasJs(rule.nextTocUrl)) html else doc
            val next = RuleEngine.eval(rule.nextTocUrl, nextRoot, current, vars, source).trim()
            current = if (next.isBlank()) "" else RuleEngine.resolveUrl(current, next)
        }
        if (out.isEmpty()) throw RuleException("目录规则未命中任何章节，请检查 ruleToc（书源站点结构可能已变更）")
        return out
    }

    fun content(source: BookSource, url: String, maxPages: Int = 10): ChapterContent {
        val rule = source.ruleContent
        if (rule.content.isBlank()) {
            throw RuleException("书源缺少正文规则（ruleContent.content）")
        }
        val visited = LinkedHashSet<String>()
        val parts = ArrayList<String>()
        var title = ""
        var current = url
        var page = 0
        while (current.isNotBlank() && visited.add(current) && page < maxPages) {
            page++
            val html = SourceHttp.get(current, source)
            val doc = Jsoup.parse(html, current)
            val vars = mapOf("page" to page.toString(), "chapterUrl" to current, "chapterTitle" to title)
            if (title.isBlank() && rule.title.isNotBlank()) {
                val tRoot: Any = if (isJsonRule(rule.title) || RuleEngine.hasJs(rule.title)) html else doc
                title = RuleEngine.eval(rule.title, tRoot, current, vars, source).trim()
            }
            val root: Any = if (isJsonRule(rule.content) || RuleEngine.hasJs(rule.content)) html else doc
            var raw = RuleEngine.eval(rule.content, root, current, vars, source)
            if (rule.sourceRegex.isNotBlank()) raw = extractByRegex(raw, rule.sourceRegex)
            var body = if (raw.contains('<')) htmlToText(raw) else raw
            if (rule.replaceRegex.isNotBlank()) {
                val rr = rule.replaceRegex.trim()
                body = if (rr.startsWith("<js>") || rr.startsWith("@js:") || rr.contains("<js>")) {
                    runCatching { RuleEngine.eval(rr, body, current, vars, source) }.getOrDefault(body)
                } else {
                    applyReplaceRules(body, rr)
                }
            }
            val cleaned = cleanContent(body)
            if (cleaned.isNotBlank()) parts.add(cleaned)
            if (visited.size >= maxPages || rule.nextContentUrl.isBlank()) break
            val nextRoot: Any = if (isJsonRule(rule.nextContentUrl) || RuleEngine.hasJs(rule.nextContentUrl)) html else doc
            val next = RuleEngine.eval(rule.nextContentUrl, nextRoot, current, vars, source).trim()
            current = if (next.isBlank()) "" else RuleEngine.resolveUrl(current, next)
        }
        if (parts.isEmpty()) throw RuleException("正文规则未命中内容，请检查 ruleContent（书源站点可能变更或需要登录）")
        return ChapterContent(title, parts.joinToString("\n"))
    }

    /**
     * 多书源统一管理：同一本书（书名 + 作者归一化后相同）只保留 1 条书架记录，
     * 不同书源作为绑定保存，共享同一 bookId 与阅读进度。
     */
    suspend fun findExistingSourceBook(name: String, author: String): BookEntity? {
        val key = bookKey(name, author)
        if (key == "|") return null
        return db.bookDao().getAllOnce().firstOrNull {
            it.type == "source" && bookKey(it.title, it.author) == key
        }
    }

    suspend fun addToShelf(
        source: BookSource,
        bookUrl: String,
        info: BookDetailInfo,
        toc: List<TocItem>,
        candidates: List<SearchBook> = emptyList(),
    ): String {
        val title = info.name.ifBlank { "未命名" }
        val existing = findExistingSourceBook(title, info.author)
        val bookId = existing?.bookId ?: unifiedBookId(title, info.author, source.url + "|" + bookUrl)
        val bindings = buildBindings(bookId, source, bookUrl, info, toc, candidates)
        if (existing != null) {
            // 已有统一书籍：补充绑定关系；若当前选择的是不同书源，则切换活动书源并替换目录（保留进度）
            db.bookSourceBindingDao().insertAll(bindings)
            db.bookSourceBindingDao().setActive(bookId, source.url)
            val same = existing.origin == source.url && existing.originBookId == bookUrl
            if (!same) applySourceSelection(bookId, source, bookUrl, info, toc)
            return bookId
        }
        val now = System.currentTimeMillis()
        val book = BookEntity(
            bookId = bookId,
            origin = source.url,
            originBookId = bookUrl,
            type = "source",
            format = "source",
            title = title,
            author = info.author,
            intro = info.intro,
            coverColor = coverColorFor(bookId),
            wordCount = parseWordCount(info.wordCount),
            addedAt = now,
            lastReadAt = now,
            kind = info.kind,
            lastChapter = toc.lastOrNull()?.title ?: info.lastChapter,
        )
        val chapters = toc.mapIndexed { idx, t ->
            ChapterEntity(
                bookId = bookId,
                uid = "ch_$idx",
                idx = idx,
                title = t.title,
                contentUri = "",
                cached = false,
                updatedAt = now,
                sourceUrl = t.url,
            )
        }
        db.withTransaction {
            db.bookDao().insert(book)
            db.chapterDao().insertAll(chapters)
            db.bookSourceBindingDao().insertAll(bindings)
            db.bookSourceBindingDao().setActive(bookId, source.url)
        }
        return bookId
    }

    private fun buildBindings(
        bookId: String, source: BookSource, bookUrl: String,
        info: BookDetailInfo, toc: List<TocItem>, candidates: List<SearchBook>,
    ): List<BookSourceBindingEntity> {
        val now = System.currentTimeMillis()
        val map = LinkedHashMap<String, BookSourceBindingEntity>()
        for (c in candidates) {
            if (c.sourceId.isBlank() || c.bookUrl.isBlank()) continue
            map[c.sourceId] = BookSourceBindingEntity(
                bookId = bookId,
                sourceId = c.sourceId,
                sourceName = c.sourceName,
                bookUrl = c.bookUrl,
                lastChapter = c.lastChapter,
                updatedAt = now,
                active = false,
            )
        }
        map[source.url] = BookSourceBindingEntity(
            bookId = bookId,
            sourceId = source.url,
            sourceName = source.name,
            bookUrl = bookUrl,
            lastChapter = toc.lastOrNull()?.title ?: info.lastChapter,
            updatedAt = now,
            active = true,
        )
        return map.values.toList()
    }

    /**
     * 切换活动书源（网络拉取目录版）：拉取失败时不做任何修改。
     * 进度按原标题优先匹配章节，匹配不到时按整体百分比回退。
     */
    suspend fun switchSource(bookId: String, sourceId: String, bookUrlOverride: String? = null): SourceSwitchResult {
        val book = db.bookDao().getById(bookId) ?: throw RuleException("书籍不存在")
        val binding = db.bookSourceBindingDao().getByBook(bookId).firstOrNull { it.sourceId == sourceId }
        val targetUrl = bookUrlOverride?.takeIf { it.isNotBlank() } ?: binding?.bookUrl
            ?: throw RuleException("缺少书源地址")
        val entity = db.bookSourceDao().getById(sourceId) ?: throw RuleException("书源不存在或已删除")
        val sc = BookSource.fromEntity(entity)
        val tocItems = toc(sc, targetUrl)
        val info = BookDetailInfo(
            name = book.title, author = book.author, intro = book.intro, kind = book.kind,
            lastChapter = tocItems.lastOrNull()?.title.orEmpty(), bookUrl = targetUrl,
        )
        val newIdx = applySourceSelection(bookId, sc, targetUrl, info, tocItems)
        val updated = db.bookDao().getById(bookId) ?: book
        return SourceSwitchResult(
            toc = db.chapterDao().getToc(bookId),
            chapterIdx = newIdx,
            sourceName = sc.name,
            book = updated,
        )
    }

    /**
     * 确保书源书籍拥有完整的书源绑定列表，并兼容历史版本：
     * 旧数据里同一本书可能按不同书源存了多条记录，这里把同书名/作者的其他书源记录也合并进来。
     */
    suspend fun ensureBindings(bookId: String): List<BookSourceBindingEntity> {
        val book = db.bookDao().getById(bookId) ?: return emptyList()
        if (book.type != "source") return emptyList()
        val now = System.currentTimeMillis()
        val existing = db.bookSourceBindingDao().getByBook(bookId)
        val map = LinkedHashMap<String, BookSourceBindingEntity>()
        existing.forEach { map[it.sourceId] = it }
        val sourceNames = db.bookSourceDao().getAllOnce().associate { it.id to it.name }
        if (book.origin.isNotBlank() && book.originBookId.isNotBlank()) {
            map[book.origin] = BookSourceBindingEntity(
                bookId = bookId, sourceId = book.origin,
                sourceName = sourceNames[book.origin] ?: book.origin,
                bookUrl = book.originBookId, lastChapter = book.lastChapter,
                updatedAt = now, active = true,
            )
        }
        val key = bookKey(book.title, book.author)
        if (key != "|") {
            db.bookDao().getAllOnce()
                .filter { it.type == "source" && it.bookId != bookId && bookKey(it.title, it.author) == key }
                .forEach { dup ->
                    if (dup.origin.isNotBlank() && dup.originBookId.isNotBlank() && !map.containsKey(dup.origin)) {
                        map[dup.origin] = BookSourceBindingEntity(
                            bookId = bookId, sourceId = dup.origin,
                            sourceName = sourceNames[dup.origin] ?: dup.origin,
                            bookUrl = dup.originBookId, lastChapter = dup.lastChapter,
                            updatedAt = now, active = false,
                        )
                    }
                }
        }
        val activeId = book.origin
        val toInsert = map.values.map { it.copy(active = it.sourceId == activeId) }
        val missing = toInsert.filter { b -> existing.none { it.sourceId == b.sourceId && it.bookUrl == b.bookUrl && it.active == b.active } }
        if (missing.isNotEmpty()) db.bookSourceBindingDao().insertAll(missing)
        db.bookSourceBindingDao().setActive(bookId, activeId)
        return toInsert.sortedWith(
            compareByDescending<BookSourceBindingEntity> { it.active }.thenBy { it.sourceName }
        )
    }

    /** 用已加载的目录直接切换书源（书籍详情页已拉取目录时使用，避免重复请求） */
    suspend fun applySourceWithToc(
        bookId: String, source: BookSource, bookUrl: String,
        info: BookDetailInfo, tocItems: List<TocItem>,
    ): Int {
        val linkName = source.name
        db.bookSourceBindingDao().insert(
            BookSourceBindingEntity(
                bookId = bookId, sourceId = source.url, sourceName = linkName,
                bookUrl = bookUrl, lastChapter = tocItems.lastOrNull()?.title ?: info.lastChapter,
                updatedAt = System.currentTimeMillis(), active = true,
            )
        )
        return applySourceSelection(bookId, source, bookUrl, info, tocItems)
    }

    private suspend fun applySourceSelection(
        bookId: String, source: BookSource, bookUrl: String,
        info: BookDetailInfo, tocItems: List<TocItem>,
    ): Int {
        if (tocItems.isEmpty()) throw RuleException("新书源目录为空")
        val book = db.bookDao().getById(bookId) ?: throw RuleException("书籍不存在")
        val oldToc = db.chapterDao().getToc(bookId)
        val progress = db.progressDao().get(bookId)
        val oldIdx = oldToc.indexOfFirst { it.uid == progress?.chapterUid }.let { if (it >= 0) it else 0 }
        val newIdx = mapChapterIndex(oldToc, oldIdx, tocItems, progress?.percent)
        val now = System.currentTimeMillis()
        // 统一书籍的书名/作者保持稳定（避免不同书源标题后缀差异导致再次去重失败）
        val title = book.title.ifBlank { info.name.ifBlank { "未命名" } }
        val author = book.author.ifBlank { info.author }
        val intro = info.intro.ifBlank { book.intro }
        val kind = info.kind.ifBlank { book.kind }
        val words = parseWordCount(info.wordCount).takeIf { it > 0 } ?: book.wordCount
        val lastCh = tocItems.lastOrNull()?.title ?: info.lastChapter.ifBlank { book.lastChapter }
        val chapters = tocItems.mapIndexed { idx, t ->
            ChapterEntity(
                bookId = bookId, uid = "ch_$idx", idx = idx, title = t.title,
                contentUri = "", cached = false, updatedAt = now, sourceUrl = t.url,
            )
        }
        db.withTransaction {
            db.chapterDao().deleteByBook(bookId)
            db.chapterDao().insertAll(chapters)
            db.bookDao().updateSourceInfo(bookId, source.url, bookUrl, title, author, intro, kind, words, lastCh)
            db.bookSourceBindingDao().insert(
                BookSourceBindingEntity(
                    bookId = bookId, sourceId = source.url, sourceName = source.name,
                    bookUrl = bookUrl, lastChapter = lastCh, updatedAt = now, active = true,
                )
            )
            db.bookSourceBindingDao().setActive(bookId, source.url)
            db.progressDao().upsert(
                ProgressEntity(
                    bookId = bookId,
                    chapterUid = "ch_$newIdx",
                    charOffset = 0,
                    percent = (newIdx + 1f) / tocItems.size,
                    updatedAt = now,
                )
            )
        }
        return newIdx
    }

    private fun mapChapterIndex(
        oldToc: List<ChapterEntity>, oldIdx: Int,
        newToc: List<TocItem>, percent: Float?,
    ): Int {
        if (newToc.isEmpty()) return 0
        val oldTitle = oldToc.getOrNull(oldIdx)?.title.orEmpty()
        val normOld = normalizeBookText(oldTitle)
        if (normOld.isNotBlank()) {
            val exact = newToc.indexOfFirst { normalizeBookText(it.title) == normOld }
            if (exact >= 0) return exact
            val loose = newToc.indexOfFirst {
                val n = normalizeBookText(it.title)
                n.isNotBlank() && (n.contains(normOld) || normOld.contains(n))
            }
            if (loose >= 0) return loose
        }
        val p = (percent ?: if (oldToc.isEmpty()) 0f else (oldIdx + 1f) / oldToc.size).coerceIn(0f, 1f)
        return ((p * newToc.size).toInt() - 1).coerceIn(0, newToc.size - 1)
    }

    /** 强制刷新目录：保留已缓存正文与进度（按标题匹配 uid） */
    suspend fun refreshToc(bookId: String): Int {
        val book = db.bookDao().getById(bookId) ?: throw RuleException("书籍不存在")
        val entity = db.bookSourceDao().getById(book.origin) ?: throw RuleException("书源已删除")
        val source = BookSource.fromEntity(entity)
        val old = db.chapterDao().getToc(bookId)
        val oldByTitle = old.associateBy { it.title to it.sourceUrl }
        val items = toc(source, book.originBookId)
        val now = System.currentTimeMillis()
        val chapters = items.mapIndexed { idx, t ->
            val prev = oldByTitle[t.title to t.url] ?: old.firstOrNull { it.sourceUrl == t.url }
            ChapterEntity(
                bookId = bookId, uid = "ch_$idx", idx = idx, title = t.title,
                contentUri = prev?.contentUri.orEmpty(),
                byteOffset = prev?.byteOffset ?: 0,
                byteLen = prev?.byteLen ?: 0,
                cached = prev?.cached ?: false,
                updatedAt = now,
                sourceUrl = t.url,
            )
        }
        db.withTransaction {
            db.chapterDao().deleteByBook(bookId)
            db.chapterDao().insertAll(chapters)
            db.bookDao().updateLastChapter(bookId, items.lastOrNull()?.title.orEmpty())
        }
        return chapters.size
    }

    /**
     * 书源 / 书籍 JSON 导入：把书源附带的书籍自动加入书架并绑定书源。
     * 不联网拉目录，首次打开阅读器时再按需拉取目录与正文。
     */
    suspend fun addImportedBook(source: BookSource, book: ImportedBook): BookImportResult {
        // 同书源同链接已存在
        db.bookDao().getByOriginBook(source.url, book.bookUrl)?.let { return BookImportResult.EXISTING }
        // 统一书籍模型中同名同作者已存在：补充该书源绑定，不重复上架
        var existing = findExistingSourceBook(book.name, book.author)
        if (existing == null && book.author.isBlank()) {
            val key = normalizeBookText(book.name)
            existing = db.bookDao().getAllOnce().firstOrNull {
                it.type == "source" && normalizeBookText(it.title) == key
            }
        }
        if (existing != null) {
            val binding = db.bookSourceBindingDao().getByBook(existing.bookId)
                .firstOrNull { it.sourceId == source.url }
            if (binding == null) {
                db.bookSourceBindingDao().insert(
                    BookSourceBindingEntity(
                        bookId = existing.bookId,
                        sourceId = source.url,
                        sourceName = source.name,
                        bookUrl = book.bookUrl,
                        lastChapter = book.lastChapter.ifBlank { existing.lastChapter },
                        updatedAt = System.currentTimeMillis(),
                        active = false,
                    )
                )
            }
            return BookImportResult.EXISTING
        }
        val now = System.currentTimeMillis()
        val bookId = unifiedBookId(book.name, book.author, source.url + "|" + book.bookUrl)
        val entity = BookEntity(
            bookId = bookId,
            origin = source.url,
            originBookId = book.bookUrl,
            type = "source",
            format = "source",
            title = book.name.ifBlank { "未命名" },
            author = book.author,
            intro = book.intro,
            coverColor = coverColorFor(bookId),
            wordCount = parseWordCount(book.wordCount),
            addedAt = now,
            lastReadAt = now,
            kind = book.kind,
            lastChapter = book.lastChapter,
        )
        val binding = BookSourceBindingEntity(
            bookId = bookId,
            sourceId = source.url,
            sourceName = source.name,
            bookUrl = book.bookUrl,
            lastChapter = book.lastChapter,
            updatedAt = now,
            active = true,
        )
        db.withTransaction {
            db.bookDao().insert(entity)
            db.bookSourceBindingDao().insert(binding)
        }
        return BookImportResult.ADDED
    }

    companion object {
        /** 书名/作者归一化：保留字母数字（含中文），去掉空白、标点与书名号，用于多书源合并去重 */
        fun normalizeBookText(s: String): String {
            if (s.isEmpty()) return ""
            val out = StringBuilder(s.length)
            val lower = s.lowercase(java.util.Locale.ROOT)
            for (ch in lower) {
                if (ch.isLetterOrDigit()) out.append(ch)
            }
            return out.toString()
        }

        fun bookKey(name: String, author: String): String =
            normalizeBookText(name) + "|" + normalizeBookText(author)

        fun unifiedBookId(name: String, author: String, fallback: String = ""): String {
            val key = bookKey(name, author)
            val payload = if (key == "|") "srcbook|fallback|$fallback" else "srcbook|$key"
            return ImportManager.sha256(payload).take(16)
        }

        fun isJsonRule(rule: String): Boolean {
            val r = rule.trim()
            return r.startsWith("json:", true) || r.startsWith("@json:", true) || r.startsWith("$")
        }

        fun hostOf(url: String): String = runCatching { java.net.URI(url).host.orEmpty() }.getOrDefault("")

        fun extractByRegex(text: String, pattern: String): String {
            val m = runCatching { Regex(pattern, RegexOption.DOT_MATCHES_ALL).find(text) }.getOrNull() ?: return text
            return m.groupValues.getOrNull(1)?.takeIf { it.isNotBlank() } ?: m.value
        }

        fun applyReplaceRules(text: String, rules: String): String {
            var out = text
            for (line in rules.lines()) {
                val l = line.trim()
                if (l.isEmpty()) continue
                out = if (l.startsWith("##")) {
                    runCatching { RuleEngine.applyReplace(out, l) }.getOrDefault(out)
                } else {
                    runCatching { Regex(l).replace(out, "") }.getOrDefault(out)
                }
            }
            return out
        }

        fun htmlToText(html: String): String {
            var s = html.replace(Regex("(?is)<(script|style)[^>]*>[\\s\\S]*?</(script|style)>"), "")
            s = s.replace(Regex("(?i)<(br|/p|/div|/h[1-6]|/li|/tr)[^>]*>"), "\n")
            s = s.replace(Regex("<[^>]+>"), "")
            val decoded = try {
                Html.fromHtml(s, Html.FROM_HTML_MODE_LEGACY).toString()
            } catch (e: Exception) {
                s
            }
            return decoded
        }

        private val AD_PATTERN = Regex("(请收藏|最新网址|手机阅读|本章未完|点击下一页|加入书签|推荐票|月票|一秒记住|天才一秒|首发地址|www\\.|https?://|\\.com|\\.net|\\.org)")

        fun cleanContent(text: String): String {
            val lines = text.replace('\u00A0', ' ').replace('\u3000', ' ')
                .split('\n')
                .map { it.trim() }
                .filter { it.isNotEmpty() }
                .filter { line -> !(line.length < 36 && AD_PATTERN.containsMatchIn(line)) }
            return lines.joinToString("\n")
        }

        fun cleanBrief(text: String): String = text.replace(Regex("\\s+"), " ").trim()

        fun parseWordCount(s: String): Long {
            val t = s.trim()
            if (t.isEmpty()) return 0
            val num = Regex("[0-9]+(\\.[0-9]+)?").find(t)?.value?.toDoubleOrNull() ?: return 0
            return when {
                t.contains("亿") -> (num * 100_000_000).toLong()
                t.contains("万") -> (num * 10_000).toLong()
                t.contains("千") -> (num * 1_000).toLong()
                else -> num.toLong()
            }
        }

        fun coverColorFor(seed: String): Int {
            val palette = intArrayOf(
                0xFF4A6C87.toInt(), 0xFF5B8DBE.toInt(), 0xFF67A67B.toInt(), 0xFFD98E5A.toInt(),
                0xFF9B7EBD.toInt(), 0xFFC26A6A.toInt(), 0xFF5FA8A0.toInt(), 0xFF8A7A55.toInt(),
            )
            return palette[(seed.hashCode() and 0x7FFFFFFF) % palette.size]
        }
    }
}
