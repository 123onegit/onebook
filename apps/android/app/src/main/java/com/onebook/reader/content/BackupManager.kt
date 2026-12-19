package com.onebook.reader.content

import android.content.Context
import android.net.Uri
import com.google.gson.Gson
import com.google.gson.reflect.TypeToken
import com.onebook.reader.data.AnnotationEntity
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.data.BookEntity
import com.onebook.reader.data.BookSourceBindingEntity
import com.onebook.reader.data.BookSourceEntity
import com.onebook.reader.data.ChapterEntity
import com.onebook.reader.data.Prefs
import com.onebook.reader.data.ProgressEntity
import com.onebook.reader.source.BookSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/**
 * 单文件 zip 备份（设计 §6.3 / 页面 28）：
 * backup.json（schemaVersion=2 + 书籍/章节/进度/标注/书源/设置）+ 已缓存正文与原文件副本。
 * 恢复时按 schemaVersion 迁移；同 bookId 进度取较新者，标注去重合并，书源同 URL 覆盖。
 * 全程由用户主动触发，无账号、无云端自动上传。
 */
class BackupManager(
    private val context: Context,
    private val db: AppDatabase,
    private val prefs: Prefs,
) {
    data class Summary(
        val books: Int = 0,
        val chapters: Int = 0,
        val sources: Int = 0,
        val annotations: Int = 0,
        val progress: Int = 0,
        val contentFiles: Int = 0,
        val skippedProgress: Int = 0,
    )

    private val gson = Gson()
    private val bookListType = object : TypeToken<List<BookEntity>>() {}.type
    private val chapterListType = object : TypeToken<List<ChapterEntity>>() {}.type
    private val progressListType = object : TypeToken<List<ProgressEntity>>() {}.type
    private val annotationListType = object : TypeToken<List<AnnotationEntity>>() {}.type
    private val bindingListType = object : TypeToken<List<BookSourceBindingEntity>>() {}.type

    suspend fun exportTo(uri: Uri, includeContent: Boolean = true): Result<Summary> = withContext(Dispatchers.IO) {
        try {
            val books = db.bookDao().getAllOnce()
            val chapters = db.chapterDao().getAllRows()
            val progress = db.progressDao().getAllOnce()
            val annotations = db.annotationDao().getAllOnce()
            val sources = db.bookSourceDao().getAllOnce()
            val bindings = db.bookSourceBindingDao().getAllOnce()

            val manifest = JSONObject().apply {
                put("schemaVersion", SCHEMA_VERSION)
                put("exportedAt", System.currentTimeMillis())
                put("app", "onebook")
                put("books", JSONArray(gson.toJson(books)))
                put("chapters", JSONArray(gson.toJson(chapters)))
                put("progress", JSONArray(gson.toJson(progress)))
                put("annotations", JSONArray(gson.toJson(annotations)))
                put("sourceBindings", JSONArray(gson.toJson(bindings)))
                put("sources", JSONArray().apply {
                    sources.forEach { s -> runCatching { put(JSONObject(s.json)) }.onFailure { put(JSONObject().put("bookSourceUrl", s.url).put("bookSourceName", s.name)) } }
                })
                put("prefs", JSONObject(gson.toJson(prefs.snapshot())))
            }

            var fileCount = 0
            context.contentResolver.openOutputStream(uri)?.use { os ->
                ZipOutputStream(os).use { zip ->
                    zip.putNextEntry(ZipEntry("backup.json"))
                    zip.write(manifest.toString().toByteArray(Charsets.UTF_8))
                    zip.closeEntry()

                    if (includeContent) {
                        for (ch in chapters) {
                            if (!ch.cached || ch.contentUri.isBlank()) continue
                            val f = File(ch.contentUri)
                            if (!f.exists()) continue
                            zip.putNextEntry(ZipEntry("content/${ch.bookId}/${ch.uid}.txt"))
                            f.inputStream().use { it.copyTo(zip) }
                            zip.closeEntry()
                            fileCount++
                        }
                        for (b in books) {
                            if (b.sourcePath.isBlank()) continue
                            val f = File(b.sourcePath)
                            if (!f.exists()) continue
                            val ext = f.extension.ifBlank { b.format }
                            zip.putNextEntry(ZipEntry("source/${b.bookId}.$ext"))
                            f.inputStream().use { it.copyTo(zip) }
                            zip.closeEntry()
                            fileCount++
                        }
                    }
                }
            } ?: return@withContext Result.failure(IllegalStateException("无法写入所选位置"))

            prefs.lastBackupAt = System.currentTimeMillis()
            Result.success(Summary(books.size, chapters.size, sources.size, annotations.size, progress.size, fileCount))
        } catch (e: Exception) {
            Result.failure(e)
        }
    }

    suspend fun restoreFrom(uri: Uri): Result<Summary> = withContext(Dispatchers.IO) {
        val tmpDir = File(context.cacheDir, "restore_tmp").apply { deleteRecursively(); mkdirs() }
        try {
            var manifest: JSONObject? = null
            val contentFiles = ArrayList<File>()
            context.contentResolver.openInputStream(uri)?.use { ins ->
                ZipInputStream(BufferedInputStream(ins)).use { zip ->
                    while (true) {
                        val entry = zip.nextEntry ?: break
                        when {
                            entry.name == "backup.json" -> {
                                manifest = JSONObject(zip.readBytes().toString(Charsets.UTF_8))
                            }
                            entry.name.startsWith("content/") || entry.name.startsWith("source/") -> {
                                // 防路径穿越
                                val safeName = entry.name.replace("..", "_")
                                val out = File(tmpDir, safeName)
                                out.parentFile?.mkdirs()
                                out.outputStream().use { zip.copyTo(it) }
                                contentFiles.add(out)
                            }
                        }
                        zip.closeEntry()
                    }
                }
            } ?: return@withContext Result.failure(IllegalStateException("无法读取备份文件"))

            val m = manifest ?: return@withContext Result.failure(IllegalStateException("不是有效的 ONEBOOK 备份包（缺少 backup.json）"))
            val version = m.optInt("schemaVersion", 1)
            if (version > SCHEMA_VERSION) {
                return@withContext Result.failure(IllegalStateException("备份版本 $version 高于当前应用支持的 $SCHEMA_VERSION，请升级应用后再恢复"))
            }

            val books: List<BookEntity> = gson.fromJson(m.optJSONArray("books")?.toString() ?: "[]", bookListType)
            val chapters: List<ChapterEntity> = gson.fromJson(m.optJSONArray("chapters")?.toString() ?: "[]", chapterListType)
            val progress: List<ProgressEntity> = gson.fromJson(m.optJSONArray("progress")?.toString() ?: "[]", progressListType)
            val annotations: List<AnnotationEntity> = gson.fromJson(m.optJSONArray("annotations")?.toString() ?: "[]", annotationListType)
            val bindings: List<BookSourceBindingEntity> = gson.fromJson(
                m.optJSONArray("sourceBindings")?.toString() ?: "[]", bindingListType
            )

            // 书源
            var sourceCount = 0
            m.optJSONArray("sources")?.let { arr ->
                for (i in 0 until arr.length()) {
                    val o = arr.optJSONObject(i) ?: continue
                    val parsed = runCatching { BookSource.parse(o.toString()) }.getOrNull() ?: continue
                    if (parsed.url.isBlank()) continue
                    val entity = parsed.toEntity(
                        successRate = 0f, p75Ms = 0, health = "unknown",
                        lastCheckAt = 0, lastUpdateTime = System.currentTimeMillis(),
                    )
                    db.bookSourceDao().insert(entity)
                    sourceCount++
                }
            }

            // 书籍与章节
            val bookIds = books.map { it.bookId }.toSet()
            val existingBooks = db.bookDao().getAllOnce().associateBy { it.bookId }
            val chaptersByBook = chapters.groupBy { it.bookId }

            var contentCount = 0
            val restoredChapters = ArrayList<ChapterEntity>()
            for (b in books) {
                val extractDir = File(context.filesDir, if (b.type == "source") "cache/${b.bookId}" else "books/${b.bookId}/parts")
                var sourcePath = b.sourcePath
                val newChapters = (chaptersByBook[b.bookId] ?: emptyList()).map { ch ->
                    val tmp = File(tmpDir, "content/${b.bookId}/${ch.uid}.txt")
                    if (ch.cached && tmp.exists()) {
                        extractDir.mkdirs()
                        val target = File(extractDir, "${ch.uid}.txt")
                        tmp.copyTo(target, overwrite = true)
                        contentCount++
                        ch.copy(contentUri = target.absolutePath, cached = true)
                    } else ch.copy(contentUri = if (ch.cached) "" else ch.contentUri, cached = false)
                }
                // 原文件副本
                val srcTmp = contentFiles.firstOrNull { it.parentFile?.name == "source" && it.name.startsWith("${b.bookId}.") }
                if (srcTmp != null) {
                    val dir = File(context.filesDir, "books/${b.bookId}").apply { mkdirs() }
                    val target = File(dir, "source.${srcTmp.extension.ifBlank { b.format }}")
                    srcTmp.copyTo(target, overwrite = true)
                    sourcePath = target.absolutePath
                }
                val finalBook = b.copy(sourcePath = sourcePath, coverColor = b.coverColor)
                db.bookDao().insert(finalBook)
                if (newChapters.isNotEmpty()) {
                    db.chapterDao().deleteByBook(b.bookId)
                    db.chapterDao().insertAll(newChapters)
                    restoredChapters.addAll(newChapters)
                }
            }

            // 多书源绑定
            val validBindings = bindings.filter { it.bookId in bookIds && it.sourceId.isNotBlank() && it.bookUrl.isNotBlank() }
            if (validBindings.isNotEmpty()) {
                db.bookSourceBindingDao().insertAll(validBindings)
            }

            // 进度：同 bookId 保留较新
            var progressCount = 0
            var skipped = 0
            for (p in progress) {
                if (p.bookId !in bookIds) continue
                val local = db.progressDao().get(p.bookId)
                if (local != null && local.updatedAt >= p.updatedAt) {
                    skipped++
                } else {
                    db.progressDao().upsert(p)
                    progressCount++
                }
            }

            // 标注：按 (bookId, chapterUid, startOff, endOff, type) 去重合并
            val existingKeys = db.annotationDao().getAllOnce()
                .map { "${it.bookId}|${it.chapterUid}|${it.startOff}|${it.endOff}|${it.type}" }.toMutableSet()
            var annCount = 0
            for (a in annotations) {
                if (a.bookId !in bookIds) continue
                val key = "${a.bookId}|${a.chapterUid}|${a.startOff}|${a.endOff}|${a.type}"
                if (existingKeys.add(key)) {
                    db.annotationDao().insert(a.copy(id = 0))
                    annCount++
                }
            }

            // 设置
            m.optJSONObject("prefs")?.let { p ->
                @Suppress("UNCHECKED_CAST")
                val map = gson.fromJson(p.toString(), Map::class.java) as Map<String, Any?>
                prefs.restore(map)
            }

            tmpDir.deleteRecursively()
            Result.success(Summary(books.size, restoredChapters.size, sourceCount, annCount, progressCount, contentCount, skipped))
        } catch (e: Exception) {
            tmpDir.deleteRecursively()
            Result.failure(e)
        }
    }

    companion object {
        const val SCHEMA_VERSION = 3
    }
}
