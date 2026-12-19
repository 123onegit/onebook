package com.onebook.reader.source

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import com.onebook.reader.data.AppDatabase
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.util.zip.ZipInputStream

/** 从 JSON 中识别出的「书籍」（兼容阅读类 App 的书架 / 书籍备份格式） */
data class ImportedBook(
    val name: String,
    val author: String = "",
    val bookUrl: String,
    val sourceId: String = "",
    val sourceName: String = "",
    val kind: String = "",
    val wordCount: String = "",
    val lastChapter: String = "",
    val intro: String = "",
    val coverUrl: String = "",
)

/** 统一导入结果：书源 + 书源书籍，便于书架 / 书源页给出完整状态提示 */
data class SourceImportOutcome(
    val addedSources: Int = 0,
    val updatedSources: Int = 0,
    val skippedSources: Int = 0,
    val warnings: Int = 0,
    val addedBooks: Int = 0,
    val existingBooks: Int = 0,
    val skippedBooks: Int = 0,
    val detectedBooks: Int = 0,
    val bookTitles: List<String> = emptyList(),
    val messages: List<String> = emptyList(),
    val fatal: String = "",
) {
    val importedSources: Int get() = addedSources + updatedSources
    val hasImportSuccess: Boolean get() = importedSources > 0 || addedBooks > 0 || existingBooks > 0
}

/** 书架 / 导入中心选择文件后的嗅探结果 */
sealed interface FileSniff {
    /** 本地电子书：走 TXT / EPUB 导入 */
    data class LocalBook(val fileName: String) : FileSniff

    /** 书源 / 书籍 JSON 文本：走统一书源导入 */
    data class Structured(val text: String, val fileName: String) : FileSniff

    /** ONEBOOK 备份包（zip 内包含 backup.json） */
    data class Backup(val fileName: String) : FileSniff

    /** 无法识别的文件 */
    data class Unsupported(val fileName: String, val message: String) : FileSniff
}

/**
 * 统一导入器：
 * 1) 智能识别本地文件（TXT / EPUB / 书源 JSON / 书籍 JSON / 备份包）；
 * 2) 导入书源的同时，自动把 JSON 中附带的「书源书籍」加入书架并绑定对应书源；
 * 3) 所有状态（读取中 / 无数据 / 部分跳过 / 成功）都返回结构化结果，由 UI 给出提示。
 */
class SourceImportManager(
    private val context: Context,
    private val db: AppDatabase,
    private val repo: SourceRepository,
) {

    private data class ParsedPayload(
        val sources: List<BookSource>,
        val books: List<ImportedBook>,
    )

    // ---------- 文件嗅探 ----------

    suspend fun sniff(uri: Uri): FileSniff = withContext(Dispatchers.IO) {
        val fileName = queryName(uri) ?: uri.lastPathSegment?.substringAfterLast('/').orEmpty()
        val ext = fileName.substringAfterLast('.', "").lowercase()
        when (ext) {
            "epub" -> FileSniff.LocalBook(fileName.ifBlank { "book.epub" })
            "zip" -> sniffZip(uri, fileName)
            "json" -> readStructured(uri, fileName)
            "txt" -> {
                val head = readHeadDecoded(uri, 16 * 1024)
                if (looksLikeStructured(head)) readStructured(uri, fileName)
                else FileSniff.LocalBook(fileName.ifBlank { "book.txt" })
            }
            "" -> {
                val head = readHeadDecoded(uri, 16 * 1024)
                if (looksLikeStructured(head)) readStructured(uri, fileName.ifBlank { "source.json" })
                else FileSniff.LocalBook(fileName)
            }
            else -> FileSniff.Unsupported(
                fileName,
                "暂不支持 .$ext 格式（支持 TXT / EPUB 电子书、书源 JSON、书籍 JSON 与 ONEBOOK 备份包）"
            )
        }
    }

    private fun readStructured(uri: Uri, fileName: String): FileSniff {
        val opened = runCatching { context.contentResolver.openInputStream(uri) }.getOrNull()
            ?: return FileSniff.Unsupported(fileName, "无法读取文件，请确认文件仍然存在且有访问权限")
        val bytes = opened.use { readLimited(it) }
            ?: return FileSniff.Unsupported(fileName, "文件过大（超过 30MB），无法作为书源 / 书籍数据导入")
        if (bytes.isEmpty()) return FileSniff.Unsupported(fileName, "文件为空（0 字节）")
        val text = decodeRawBytes(bytes)
        if (text.isBlank()) return FileSniff.Unsupported(fileName, "文件内容为空或无法解码为文本")
        return FileSniff.Structured(text, fileName)
    }

    private fun sniffZip(uri: Uri, fileName: String): FileSniff {
        val input = runCatching { context.contentResolver.openInputStream(uri) }.getOrNull()
            ?: return FileSniff.Unsupported(fileName, "无法读取压缩包")
        input.use { ins ->
            ZipInputStream(ins).use { zip ->
                var candidate: String? = null
                var sawJson = false
                while (true) {
                    val entry = runCatching { zip.nextEntry }.getOrNull() ?: break
                    if (entry.isDirectory) continue
                    val name = entry.name.lowercase()
                    if (name == "backup.json" || name.endsWith("/backup.json")) {
                        return FileSniff.Backup(fileName)
                    }
                    if (name.endsWith(".json") || name.endsWith(".txt")) {
                        sawJson = true
                        val out = ByteArrayOutputStream()
                        val ok = runCatching { copyLimited(zip, out) }.getOrDefault(false)
                        if (ok) {
                            val entryText = decodeRawBytes(out.toByteArray())
                            if (looksLikeStructured(entryText)) candidate = entryText
                        }
                    }
                }
                if (candidate != null) return FileSniff.Structured(candidate, fileName)
                if (sawJson) return FileSniff.Unsupported(fileName, "压缩包内的文件不是可识别的书源 / 书籍数据")
                return FileSniff.Unsupported(fileName, "压缩包内未找到书源 JSON、书籍 JSON 或 ONEBOOK 备份（backup.json）")
            }
        }
    }

    private fun readHeadDecoded(uri: Uri, max: Int): String {
        val buf = ByteArray(max)
        var n = 0
        runCatching {
            context.contentResolver.openInputStream(uri)?.use { ins ->
                while (n < max) {
                    val r = ins.read(buf, n, max - n)
                    if (r < 0) break
                    n += r
                }
            }
        }
        return decodeRawBytes(buf.copyOf(n))
    }

    private fun readLimited(ins: InputStream, max: Int = MAX_BYTES): ByteArray? {
        val out = ByteArrayOutputStream()
        if (!copyLimited(ins, out, max)) return null
        return out.toByteArray()
    }

    private fun copyLimited(ins: InputStream, out: ByteArrayOutputStream, max: Int = MAX_BYTES): Boolean {
        val buf = ByteArray(16 * 1024)
        var total = 0
        while (true) {
            val r = ins.read(buf)
            if (r < 0) break
            total += r
            if (total > max) return false
            out.write(buf, 0, r)
        }
        return true
    }

    private fun queryName(uri: Uri): String? {
        if (uri.scheme == "file") return uri.lastPathSegment
        return runCatching {
            context.contentResolver.query(uri, null, null, null, null)?.use { c ->
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
            }
        }.getOrNull()
    }

    // ---------- 文本解码（UTF-8 / BOM / UTF-16 / GB18030 / zip 夹带） ----------

    fun decodeSourceBytes(bytes: ByteArray): String {
        val isZip = bytes.size > 4 && bytes[0] == 0x50.toByte() && bytes[1] == 0x4B.toByte()
        if (isZip) {
            runCatching {
                ZipInputStream(ByteArrayInputStream(bytes)).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        if (entry.isDirectory) continue
                        val name = entry.name.lowercase()
                        if (name == "backup.json" || name.endsWith("/backup.json")) continue
                        if (name.endsWith(".json") || name.endsWith(".txt")) {
                            val out = ByteArrayOutputStream()
                            if (!copyLimited(zip, out)) continue
                            val entryText = decodeRawBytes(out.toByteArray())
                            if (looksLikeStructured(entryText)) return entryText
                        }
                    }
                }
            }
        }
        return decodeRawBytes(bytes)
    }

    fun decodeRawBytes(bytes: ByteArray): String {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) {
            return String(bytes, 3, bytes.size - 3, Charsets.UTF_8)
        }
        if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) {
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16LE)
        }
        if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) {
            return String(bytes, 2, bytes.size - 2, Charsets.UTF_16BE)
        }
        val strictUtf8 = runCatching {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes))
                .toString()
        }.getOrNull()
        if (strictUtf8 != null) return strictUtf8
        return runCatching { String(bytes, Charset.forName("GB18030")) }
            .getOrElse { String(bytes, Charsets.UTF_8) }
    }

    // ---------- 导入入口 ----------

    suspend fun importFromUri(uri: Uri): SourceImportOutcome = withContext(Dispatchers.IO) {
        try {
            val opened = context.contentResolver.openInputStream(uri)
                ?: return@withContext SourceImportOutcome(fatal = "无法读取文件，请确认文件仍然存在且有访问权限")
            val bytes = opened.use { readLimited(it) }
                ?: return@withContext SourceImportOutcome(fatal = "文件过大（超过 30MB），无法导入")
            if (bytes.isEmpty()) return@withContext SourceImportOutcome(fatal = "文件为空（0 字节）")
            val text = decodeSourceBytes(bytes)
            if (text.isBlank()) return@withContext SourceImportOutcome(fatal = "文件内容为空或无法解码为文本")
            importParsedText(text)
        } catch (e: Exception) {
            SourceImportOutcome(fatal = e.message ?: "读取文件失败")
        }
    }

    suspend fun importFromText(text: String): SourceImportOutcome = withContext(Dispatchers.IO) {
        try {
            if (text.isBlank()) return@withContext SourceImportOutcome(fatal = "内容为空，无法导入")
            importParsedText(text)
        } catch (e: Exception) {
            SourceImportOutcome(fatal = e.message ?: "解析失败")
        }
    }

    private suspend fun importParsedText(text: String): SourceImportOutcome {
        val parsed = parsePayload(text)
        if (parsed.sources.isEmpty() && parsed.books.isEmpty()) {
            return SourceImportOutcome(
                fatal = "未识别到书源或书籍数据。\n需要开源阅读书源 JSON（bookSourceUrl / ruleSearch / searchUrl）或书籍 JSON（bookUrl / name / origin）。"
            )
        }

        var addedSources = 0
        var updatedSources = 0
        var skippedSources = 0
        var warnings = 0
        val messages = ArrayList<String>()

        val existingSources = db.bookSourceDao().getAllOnce().associateBy { it.id }
        for (raw in parsed.sources) {
            val fixed = raw.copy(
                name = raw.name.ifBlank { SourceRepository.hostOf(raw.url).ifBlank { "未命名书源" } }
            )
            val issues = SourceValidator.validate(fixed)
            val fatalIssues = issues.filter { it.fatal }
            if (fatalIssues.isNotEmpty()) {
                skippedSources++
                messages.add("书源「${fixed.name}」跳过：${fatalIssues.first().message}")
                continue
            }
            warnings += issues.count { !it.fatal }
            val old = existingSources[fixed.url]
            val fresh = fixed.toEntity()
            val entity = if (old != null) {
                fresh.copy(
                    enabled = old.enabled,
                    successRate = old.successRate,
                    p75Ms = old.p75Ms,
                    health = old.health,
                    lastCheckAt = old.lastCheckAt,
                    lastUpdateTime = System.currentTimeMillis(),
                )
            } else fresh
            db.bookSourceDao().insert(entity)
            if (old != null) updatedSources++ else addedSources++
        }

        val allSources = db.bookSourceDao().getAllOnce()
        val sourceById = allSources.associateBy { it.id }
        val importedSourceIds = parsed.sources.map { it.url }.filter { it.isNotBlank() }.distinct()
        val singleImportedSource = importedSourceIds.singleOrNull()

        var addedBooks = 0
        var existingBooks = 0
        var skippedBooks = 0
        val bookTitles = ArrayList<String>()
        for (b in parsed.books) {
            val source = resolveSource(b, sourceById, singleImportedSource)
            if (source == null) {
                skippedBooks++
                val why = if (b.sourceId.isNotBlank()) {
                    "未找到对应书源（${b.sourceId}）"
                } else {
                    "缺少对应书源"
                }
                messages.add("《${b.name}》未加入书架：$why，请先导入对应书源")
                continue
            }
            when (repo.addImportedBook(BookSource.fromEntity(source), b)) {
                BookImportResult.ADDED -> {
                    addedBooks++
                    bookTitles.add(b.name)
                }
                BookImportResult.EXISTING -> existingBooks++
            }
        }

        return SourceImportOutcome(
            addedSources = addedSources,
            updatedSources = updatedSources,
            skippedSources = skippedSources,
            warnings = warnings,
            addedBooks = addedBooks,
            existingBooks = existingBooks,
            skippedBooks = skippedBooks,
            detectedBooks = parsed.books.size,
            bookTitles = bookTitles,
            messages = messages,
        )
    }

    private fun resolveSource(
        book: ImportedBook,
        sourceById: Map<String, com.onebook.reader.data.BookSourceEntity>,
        singleImportedSource: String?,
    ): com.onebook.reader.data.BookSourceEntity? {
        val directId = book.sourceId.trim()
        if (directId.isNotBlank()) sourceById[directId]?.let { return it }
        val byName = book.sourceName.trim()
        if (byName.isNotBlank()) {
            sourceById.values.firstOrNull { it.name.trim() == byName }?.let { return it }
        }
        val host = SourceRepository.hostOf(book.bookUrl)
        if (host.isNotBlank()) {
            val hostMatches = sourceById.values.filter { SourceRepository.hostOf(it.url) == host }
            if (hostMatches.size == 1) return hostMatches[0]
        }
        if (singleImportedSource != null) return sourceById[singleImportedSource]
        return null
    }

    // ---------- JSON 解析：书源 + 书籍 ----------

    private fun parsePayload(text: String): ParsedPayload {
        val trimmed = text.removePrefix("\uFEFF").trim()
        if (trimmed.isEmpty()) return ParsedPayload(emptyList(), emptyList())
        val sources = ArrayList<BookSource>()
        val books = ArrayList<ImportedBook>()

        // 1) 标准 JSON 块（容忍前后夹带说明文字 / 多个 JSON 片段）
        val candidates = extractJsonCandidates(trimmed)
        for (raw in candidates) {
            val src = ArrayList<BookSource>()
            val bks = ArrayList<ImportedBook>()
            val ok = runCatching { collectFromJsonText(raw, src, bks) }.isSuccess
            if (ok && (src.isNotEmpty() || bks.isNotEmpty())) {
                sources.addAll(src)
                books.addAll(bks)
                break
            }
        }

        // 2) 兜底：逐行 / 分享文本里的独立 JSON 数组（例如每个书源一行）
        if (sources.isEmpty() && books.isEmpty()) {
            for (line in trimmed.lines()) {
                val l = line.trim()
                if (!(l.startsWith("{") || l.startsWith("["))) continue
                val src = ArrayList<BookSource>()
                val bks = ArrayList<ImportedBook>()
                if (runCatching { collectFromJsonText(l, src, bks) }.isSuccess) {
                    sources.addAll(src)
                    books.addAll(bks)
                }
            }
        }

        // 去重：书源按 url，书籍按 name|author|bookUrl（归一化失败时不阻断书源导入）
        val distinctSources = sources.distinctBy { it.url.ifBlank { it.name + "|" + it.searchUrl } }
        val distinctBooks = runCatching {
            books.distinctBy { SourceRepository.bookKey(it.name, it.author) + "|" + it.bookUrl }
        }.getOrDefault(books)
        if (distinctSources.isEmpty() && distinctBooks.isEmpty() && trimmed.contains("bookSource") && candidates.isEmpty()) {
            throw IllegalArgumentException("不是有效的书源 JSON")
        }
        return ParsedPayload(distinctSources, distinctBooks)
    }

    private fun extractJsonCandidates(text: String): List<String> {
        val starts = listOf(text.indexOf('['), text.indexOf('{')).filter { it >= 0 }.sorted()
        if (starts.isEmpty()) return emptyList()
        val out = ArrayList<String>(2)
        for (start in starts) {
            val block = extractJsonValue(text, start) ?: continue
            if (out.none { it == block }) out.add(block)
            if (out.size >= 2) break
        }
        return out
    }

    private fun collectFromJsonText(raw: String, sources: MutableList<BookSource>, books: MutableList<ImportedBook>) {
        val body = raw.trim()
        when {
            body.startsWith("[") -> {
                val arr = JSONArray(body)
                for (i in 0 until arr.length()) {
                    when (val v = arr.opt(i)) {
                        is JSONObject -> handleObject(v, sources, books)
                        is JSONArray -> collectValue(v, sources, books)
                        is String -> {
                            val s = v.trim()
                            if (s.startsWith("{") || s.startsWith("[")) {
                                runCatching { collectFromJsonText(s, sources, books) }
                            }
                        }
                    }
                }
            }
            body.startsWith("{") -> handleObject(JSONObject(body), sources, books)
        }
    }

    private fun collectValue(value: Any?, sources: MutableList<BookSource>, books: MutableList<ImportedBook>) {
        when (value) {
            is JSONArray -> for (i in 0 until value.length()) collectValue(value.opt(i), sources, books)
            is JSONObject -> handleObject(value, sources, books)
            is String -> {
                val s = value.trim()
                if (s.startsWith("{") || s.startsWith("[")) {
                    runCatching { collectFromJsonText(s, sources, books) }
                }
            }
        }
    }

    private val sourceSkipKeys = setOf(
        "ruleSearch", "ruleBookInfo", "ruleToc", "ruleContent", "ruleExplore", "ruleBook",
        "header", "jsLib", "loginUi", "loginUrl", "loginCheckJs", "eventListener", "variableComment",
    )

    private fun handleObject(
        o: JSONObject,
        sources: MutableList<BookSource>,
        books: MutableList<ImportedBook>,
    ) {
        if (looksLikeSource(o)) {
            runCatching { BookSource.parse(o.toString()) }.getOrNull()?.let { sources.add(it) }
            // 兼容「书源对象 + 附带 books 数组」的混合结构，跳过规则字段避免误判
            val keys = o.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                if (k in sourceSkipKeys || k.startsWith("rule")) continue
                when (val v = o.opt(k)) {
                    is JSONObject, is JSONArray -> collectValue(v, sources, books)
                }
            }
            return
        }
        if (looksLikeBook(o)) {
            parseBook(o)?.let { books.add(it) }
            return
        }
        val keys = o.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            when (val v = o.opt(k)) {
                is JSONObject, is JSONArray -> collectValue(v, sources, books)
            }
        }
    }

    private fun looksLikeSource(o: JSONObject): Boolean {
        if (o.has("bookSourceUrl")) return true
        if (o.has("bookSourceName") && (o.has("ruleSearch") || o.has("searchUrl"))) return true
        // 旧版书源：含 url + searchUrl / ruleSearch / ruleToc
        return o.has("url") && (o.has("searchUrl") || o.has("ruleSearch") || o.has("ruleToc") || o.has("ruleContent"))
    }

    private fun looksLikeBook(o: JSONObject): Boolean {
        // 带书源规则字段的对象是规则片段（如 ruleExplore），不是书籍
        if (o.has("bookList") || o.has("searchUrl") || o.has("bookSourceUrl") || o.has("ruleSearch")) return false
        val name = o.str("name").ifBlank { o.str("title") }.ifBlank { o.str("bookName") }.trim()
        if (name.isBlank() || looksLikeRuleValue(name)) return false
        val bookUrl = o.str("bookUrl").ifBlank { o.str("tocUrl") }.ifBlank { o.str("url") }.trim()
        if (bookUrl.isBlank() || looksLikeRuleValue(bookUrl)) return false
        if (o.has("bookUrl") || o.has("tocUrl")) return true
        val hasSourceHint = o.has("origin") || o.has("sourceUrl") || o.has("sourceId") ||
            o.has("bookSourceUrl") || o.has("originName")
        val hasAuthorHint = o.has("author") || o.has("authorName")
        return o.has("url") && (hasSourceHint || hasAuthorHint)
    }

    /** 判断一个值是否是书源规则表达式（选择器 / 模板 / JS），避免把规则字段误认成书名或链接 */
    private fun looksLikeRuleValue(v: String): Boolean {
        val t = v.trim()
        if (t.isEmpty()) return false
        val prefixes = listOf(
            "css:", "@css:", "@xpath:", "xpath:", "$.", "$[", "json:", "@json:",
            "<js>", "@js:", "{{", "##", "//", "regex:",
        )
        if (prefixes.any { t.startsWith(it, true) }) return true
        if (t.startsWith(".") || t.startsWith("#")) return true
        if (t.startsWith("@") && t.length > 1) return true
        return t.contains("@text") || t.contains("@href") || t.contains("@html") ||
            t.contains("@src") || t.contains("@ownText") || t.contains("<js>")
    }

    private fun parseBook(o: JSONObject): ImportedBook? {
        val name = o.str("name").ifBlank { o.str("title") }.ifBlank { o.str("bookName") }.trim()
        val bookUrl = o.str("bookUrl").ifBlank { o.str("tocUrl") }.ifBlank { o.str("url") }.trim()
        if (name.isBlank() || bookUrl.isBlank() || looksLikeRuleValue(name) || looksLikeRuleValue(bookUrl)) return null
        return ImportedBook(
            name = name,
            author = o.str("author").ifBlank { o.str("authorName") }.trim(),
            bookUrl = bookUrl,
            sourceId = o.str("origin").ifBlank { o.str("sourceId") }
                .ifBlank { o.str("sourceUrl") }.ifBlank { o.str("bookSourceUrl") }.trim(),
            sourceName = o.str("originName").ifBlank { o.str("sourceName") }
                .ifBlank { o.str("bookSourceName") }.trim(),
            kind = o.str("kind").ifBlank { o.str("category") }.trim(),
            wordCount = o.str("wordCount").trim(),
            lastChapter = o.str("lastChapter").ifBlank { o.str("latestChapter") }.trim(),
            intro = o.str("intro").ifBlank { o.str("description") }.ifBlank { o.str("summary") }.trim(),
            coverUrl = o.str("coverUrl").trim(),
        )
    }

    private fun JSONObject.str(key: String): String = optString(key).takeIf { it != "null" } ?: ""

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

    private fun looksLikeStructured(text: String): Boolean {
        if (text.isBlank()) return false
        val markers = listOf(
            "bookSourceUrl", "bookSourceName", "\"ruleSearch\"", "\"searchUrl\"",
            "\"bookUrl\"", "\"tocUrl\"", "\"books\"", "\"bookList\"",
        )
        return markers.any { text.contains(it) }
    }

    companion object {
        private const val MAX_BYTES = 30 * 1024 * 1024
    }
}
