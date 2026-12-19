package com.onebook.reader.content

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import androidx.room.withTransaction
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.data.BookEntity
import com.onebook.reader.data.ChapterEntity
import com.onebook.reader.data.ImportTaskEntity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.security.MessageDigest

/**
 * 导入流水线（设计 §2.2）：URI → 嗅探格式 → 编码探测/解析 → 元数据 + 章节切分 →
 * 内容分片落盘 + 原文件副本（供重切分）→ 写 Room → 书架即时可见。
 * 重复导入支持三选项：跳过 / 覆盖（保留进度）/ 保留两份；每次导入写 import_tasks 任务行。
 */
class ImportManager(
    private val context: Context,
    private val db: AppDatabase,
) {
    enum class ConflictPolicy { ASK, OVERWRITE, KEEP_BOTH, SKIP }

    sealed interface Result {
        data class Success(val bookId: String, val chapterCount: Int, val title: String) : Result
        data class NeedConflict(
            val fileName: String,
            val existingBookId: String,
            val existingTitle: String,
            val existingSizeText: String,
        ) : Result
        data class Duplicated(val title: String) : Result
        data class Failure(val message: String) : Result
    }

    private data class Meta(
        val title: String?,
        val author: String?,
        val format: String,
        val charset: String,
        val chapters: List<TxtParser.RawChapter>,
    )

    suspend fun import(uri: Uri, policy: ConflictPolicy = ConflictPolicy.ASK): Result = withContext(Dispatchers.IO) {
        val fileName = queryName(uri) ?: uri.lastPathSegment?.substringAfterLast('/') ?: "unknown.txt"
        val taskId = db.importTaskDao().insert(
            ImportTaskEntity(uri = uri.toString(), name = fileName, state = "importing", progress = 4, createdAt = System.currentTimeMillis())
        )
        try {
            val ext = fileName.substringAfterLast('.', "").lowercase()
            if (ext !in setOf("txt", "epub")) {
                return@withContext failTask(taskId, "暂不支持 .${ext.ifBlank { "?" }} 格式（支持 TXT / EPUB 电子书；书源 / 书籍 JSON 请从书架或书源页导入）")
            }
            updateTask(taskId, "importing", 10, "", "")
            val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: return@withContext failTask(taskId, "无法读取文件，请确认文件仍可访问")
            if (bytes.isEmpty()) return@withContext failTask(taskId, "文件为空（0 字节）")

            val fingerprint = TxtParser.fingerprint(bytes)
            val baseOrigin = "local://$fingerprint"
            val existing = db.bookDao().getByOrigin(baseOrigin)
            var origin = baseOrigin
            var bookId = sha256(baseOrigin).take(16)

            if (existing != null) {
                when (policy) {
                    ConflictPolicy.ASK -> {
                        db.importTaskDao().update(taskId, "conflict", 100, "重复：已在书架《${existing.title}》", existing.bookId)
                        return@withContext Result.NeedConflict(
                            fileName = fileName,
                            existingBookId = existing.bookId,
                            existingTitle = existing.title,
                            existingSizeText = humanSize(existing.wordCount * 3),
                        )
                    }
                    ConflictPolicy.SKIP -> {
                        db.importTaskDao().update(taskId, "skipped", 100, "已跳过：书架已有《${existing.title}》", existing.bookId)
                        return@withContext Result.Duplicated(existing.title)
                    }
                    ConflictPolicy.OVERWRITE -> {
                        bookId = existing.bookId
                        // 保留阅读进度与标注，仅替换章节内容
                        db.chapterDao().deleteByBook(bookId)
                        File(context.filesDir, "books/$bookId/parts").deleteRecursively()
                    }
                    ConflictPolicy.KEEP_BOTH -> {
                        origin = "$baseOrigin#dup${System.currentTimeMillis() % 100000}"
                        bookId = sha256(origin).take(16)
                    }
                }
            }

            updateTask(taskId, "importing", 24, "", "")
            val meta: Meta = when (ext) {
                "txt" -> {
                    val (cs, text) = TxtParser.decode(bytes)
                    val chapters = TxtParser.splitChapters(text)
                    if (chapters.isEmpty()) return@withContext failTask(taskId, "未解析出任何章节内容")
                    Meta(TxtParser.guessTitle(fileName, text), guessAuthor(text), "txt", cs, chapters)
                }
                "epub" -> {
                    val tmp = File(context.cacheDir, "import_tmp_${System.currentTimeMillis()}.epub").also {
                        it.outputStream().use { os -> os.write(bytes) }
                    }
                    val parsed = try {
                        EpubParser.parse(tmp)
                    } finally {
                        tmp.delete()
                    }
                    Meta(
                        parsed.title ?: fileName.substringBeforeLast('.'), parsed.author, "epub", "UTF-8",
                        parsed.chapters.map { TxtParser.RawChapter(it.title, it.text, 0, it.text.length) },
                    )
                }
                else -> return@withContext failTask(taskId, "不支持格式")
            }

            updateTask(taskId, "importing", 45, "", "")
            // 原文件副本：用于元数据/章节正则编辑后重新切分
            val bookDir = File(context.filesDir, "books/$bookId").apply { mkdirs() }
            File(bookDir, "source.$ext").writeBytes(bytes)

            val chapters = ArrayList<ChapterEntity>(meta.chapters.size)
            for ((idx, raw) in meta.chapters.withIndex()) {
                val file = TxtParser.writePart(context.filesDir, bookId, idx, raw.text)
                chapters.add(
                    ChapterEntity(
                        bookId = bookId,
                        uid = "ch_$idx",
                        idx = idx,
                        title = raw.title,
                        contentUri = file.absolutePath,
                        byteOffset = raw.startChar.toLong(),
                        byteLen = file.length(),
                        cached = true,
                        updatedAt = System.currentTimeMillis(),
                    )
                )
                if (idx % 10 == 0 || idx == meta.chapters.lastIndex) {
                    val p = 45 + (45.0 * (idx + 1) / meta.chapters.size).toInt()
                    updateTask(taskId, "importing", p.coerceAtMost(92), "", "")
                }
            }

            val wordCount = chapters.sumOf { it.byteLen } / 3
            val now = System.currentTimeMillis()
            val book = BookEntity(
                bookId = bookId,
                origin = origin,
                originBookId = fileName,
                type = "local",
                format = meta.format,
                title = meta.title ?: fileName,
                author = meta.author ?: "",
                intro = "",
                coverColor = coverColor(bookId),
                wordCount = wordCount,
                addedAt = existing?.addedAt ?: now,
                lastReadAt = now,
                charset = meta.charset,
                lastChapter = chapters.lastOrNull()?.title.orEmpty(),
                sourcePath = File(bookDir, "source.$ext").absolutePath,
            )
            db.withTransaction {
                db.bookDao().insert(book)
                db.chapterDao().insertAll(chapters)
            }
            db.importTaskDao().update(taskId, "done", 100, "", bookId)
            Result.Success(bookId, chapters.size, book.title)
        } catch (e: Exception) {
            failTask(taskId, e.message ?: e.javaClass.simpleName)
        }
    }

    private suspend fun failTask(taskId: Long, message: String): Result.Failure {
        val msg = friendlyError(message)
        db.importTaskDao().update(taskId, "failed", 100, msg, "")
        return Result.Failure(msg)
    }

    private fun friendlyError(raw: String): String = when {
        raw.contains("Malformed", true) || raw.contains("zip", true) -> "文件损坏或不是有效的 EPUB（$raw）"
        raw.contains("DRM", true) || raw.contains("encrypted", true) -> "文件受 DRM/加密保护，无法导入"
        raw.contains("OutOfMemory", true) -> "文件过大，内存不足（建议拆分后导入）"
        raw.contains("ENOENT", true) || raw.contains("FileNotFound", true) -> "源文件已不存在或已被移动"
        else -> raw
    }

    private suspend fun updateTask(taskId: Long, state: String, progress: Int, error: String, bookId: String) {
        db.importTaskDao().update(taskId, state, progress, error, bookId)
    }

    /** 元数据 + 章节正则编辑：保存并可选重新切分目录（设计 29） */
    suspend fun updateMetaAndResplit(
        bookId: String,
        title: String,
        author: String,
        intro: String,
        regex: String,
        resplit: Boolean,
    ): Result = withContext(Dispatchers.IO) {
        try {
            val book = db.bookDao().getById(bookId) ?: return@withContext Result.Failure("书籍不存在")
            val t = title.trim().ifBlank { book.title }
            db.bookDao().updateMeta(bookId, t, author.trim(), intro.trim(), regex.trim())
            if (!resplit || book.type != "local" || book.sourcePath.isBlank()) {
                return@withContext Result.Success(bookId, db.chapterDao().count(bookId), t)
            }
            val src = File(book.sourcePath)
            if (!src.exists()) return@withContext Result.Failure("原始文件副本不存在，无法重新切分")
            val re = if (regex.isBlank()) null else try {
                Regex(regex)
            } catch (e: Exception) {
                return@withContext Result.Failure("章节正则语法错误：${e.message}")
            }
            val bytes = src.readBytes()
            val text: String
            val format = book.format
            val chaptersRaw: List<TxtParser.RawChapter>
            if (format == "epub") {
                val parsed = EpubParser.parse(src)
                chaptersRaw = parsed.chapters.map { TxtParser.RawChapter(it.title, it.text, 0, it.text.length) }
                text = ""
            } else {
                val (_, decoded) = TxtParser.decode(bytes)
                text = decoded
                chaptersRaw = TxtParser.splitChapters(text, if (re == null) null else regex.trim())
            }
            if (chaptersRaw.isEmpty()) return@withContext Result.Failure("按该正则未切出章节")
            val partsDir = File(context.filesDir, "books/$bookId/parts")
            partsDir.deleteRecursively()
            val chapters = chaptersRaw.mapIndexed { idx, raw ->
                val f = TxtParser.writePart(context.filesDir, bookId, idx, raw.text)
                ChapterEntity(
                    bookId = bookId, uid = "ch_$idx", idx = idx, title = raw.title,
                    contentUri = f.absolutePath, byteOffset = raw.startChar.toLong(),
                    byteLen = f.length(), cached = true, updatedAt = System.currentTimeMillis(),
                )
            }
            db.withTransaction {
                db.chapterDao().deleteByBook(bookId)
                db.chapterDao().insertAll(chapters)
            }
            // 进度若指向已不存在的章节则回到开头
            db.progressDao().get(bookId)?.let { p ->
                val idx = p.chapterUid.removePrefix("ch_").toIntOrNull() ?: 0
                if (idx !in chapters.indices) {
                    db.progressDao().upsert(p.copy(chapterUid = "ch_0", charOffset = 0, percent = 0f, updatedAt = System.currentTimeMillis()))
                }
            }
            Result.Success(bookId, chapters.size, t)
        } catch (e: Exception) {
            Result.Failure(e.message ?: e.javaClass.simpleName)
        }
    }

    suspend fun deleteBook(bookId: String) = withContext(Dispatchers.IO) {
        db.chapterDao().deleteByBook(bookId)
        db.progressDao().delete(bookId)
        db.annotationDao().deleteByBook(bookId)
        db.bookSourceBindingDao().deleteByBook(bookId)
        db.bookDao().delete(bookId)
        File(context.filesDir, "books/$bookId").deleteRecursively()
        File(context.filesDir, "cache/$bookId").deleteRecursively()
    }

    /** 清除全部数据：书、章节、进度、标注、书源、任务与落盘文件（保留合规同意状态） */
    suspend fun clearAllData() = withContext(Dispatchers.IO) {
        File(context.filesDir, "books").deleteRecursively()
        File(context.filesDir, "cache").deleteRecursively()
        db.annotationDao().deleteAll()
        db.progressDao().deleteAll()
        db.chapterDao().deleteAllRows()
        db.bookDao().deleteAll()
        db.bookSourceDao().deleteAll()
        db.bookSourceBindingDao().deleteAll()
        db.importTaskDao().deleteAll()
    }

    private fun queryName(uri: Uri): String? {
        if (uri.scheme == "file") return uri.lastPathSegment
        return context.contentResolver.query(uri, null, null, null, null)?.use { c ->
            val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && c.moveToFirst()) c.getString(idx) else null
        }
    }

    /** 从正文头部猜作者：「作者：xxx」 */
    private fun guessAuthor(text: String): String? {
        val head = text.take(500)
        return Regex("作\\s*者\\s*[：:]\\s*([^\\n\\r]{1,20})").find(head)?.groupValues?.get(1)?.trim()
    }

    private fun coverColor(seed: String): Int {
        val palette = intArrayOf(
            0xFF4A6C87.toInt(), 0xFF5B8DBE.toInt(), 0xFF67A67B.toInt(), 0xFFD98E5A.toInt(),
            0xFF9B7EBD.toInt(), 0xFFC26A6A.toInt(), 0xFF5FA8A0.toInt(), 0xFF8A7A55.toInt(),
        )
        return palette[(seed.hashCode() and 0x7FFFFFFF) % palette.size]
    }

    fun humanSize(bytes: Long): String = when {
        bytes >= 1L shl 30 -> "%.1f GB".format(bytes / 1e9)
        bytes >= 1L shl 20 -> "%.1f MB".format(bytes / 1e6)
        bytes >= 1L shl 10 -> "%.1f KB".format(bytes / 1e3)
        else -> "$bytes B"
    }

    companion object {
        fun sha256(s: String): String =
            MessageDigest.getInstance("SHA-256").digest(s.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
    }
}
