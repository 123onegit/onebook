package com.onebook.reader.content

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.plugin.PluginManager
import com.onebook.reader.source.SourceContentProvider
import com.onebook.reader.source.SourceRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.BufferedWriter
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStreamWriter
import kotlin.coroutines.coroutineContext

/**
 * 书源书籍下载：逐章通过书源抓取正文（已缓存章节直接复用），
 * 合并为单个 UTF-8 TXT 保存到手机本地文件夹 Download/ONEBOOK/，同时章节缓存落库，
 * 断网后仍可在书架继续阅读。
 */
class BookDownloader(
    private val context: Context,
    private val db: AppDatabase,
    private val provider: SourceContentProvider,
) {
    data class Progress(val done: Int, val total: Int, val cached: Int, val failed: Int)

    data class Result(
        val displayPath: String,
        val total: Int,
        val ok: Int,
        val failedCount: Int,
        val failedTitles: List<String>,
        val bytes: Long,
        val fromCache: Int,
    )

    suspend fun download(
        bookId: String,
        onProgress: (Progress) -> Unit = {},
    ): Result = withContext(Dispatchers.IO) {
        val book = db.bookDao().getById(bookId) ?: throw IOException("书籍不存在")
        if (book.type != "source") throw IOException("仅书源书籍支持下载")
        val app = context.applicationContext as? com.onebook.reader.App
        if (app != null && (!app.plugins.isEnabled(PluginManager.DOWNLOAD) || !app.plugins.isSourceEnabled(book.origin))) {
            throw IOException("「离线下载」或「书源」插件未启用，可在 我的 → 插件 中开启")
        }
        var toc = db.chapterDao().getToc(bookId)
        if (toc.isEmpty()) {
            runCatching { SourceRepository(db).refreshToc(bookId) }
            toc = db.chapterDao().getToc(bookId)
        }
        if (toc.isEmpty()) throw IOException("目录为空，请刷新目录后再下载")
        val total = toc.size

        // 清理上次取消/中断遗留的临时文件
        runCatching {
            context.cacheDir.listFiles { f -> f.isFile && f.name.startsWith("download_") && f.name.endsWith(".txt") }
                ?.forEach { it.delete() }
        }
        val temp = File(context.cacheDir, "download_${bookId}_${System.currentTimeMillis()}.txt")
        var ok = 0
        var cached = 0
        var failed = 0
        var firstError: String? = null
        val failedTitles = ArrayList<String>()
        val writer = BufferedWriter(OutputStreamWriter(FileOutputStream(temp), Charsets.UTF_8))
        try {
            writer.write(safeText(book.title.ifBlank { "未命名" }))
            writer.write("\n")
            if (book.author.isNotBlank()) {
                writer.write("作者：${safeText(book.author)}\n")
            }

            for (chapter in toc) {
                coroutineContext.ensureActive()
                val heading = safeText(chapter.title.trim()).ifBlank { "第 ${chapter.idx + 1} 章" }
                val wasCached = chapter.cached && chapter.contentUri.isNotBlank() && File(chapter.contentUri).exists()
                var state = provider.getChapter(bookId, chapter.uid)
                if (state is ChapterState.Failed && state.retryable) {
                    delay(500)
                    state = provider.getChapter(bookId, chapter.uid)
                }
                when (state) {
                    is ChapterState.Ready -> {
                        val body = state.text.trim()
                        writer.write("\n\n")
                        if (body.startsWith(heading)) {
                            writer.write(body)
                        } else {
                            writer.write(heading)
                            writer.write("\n\n")
                            writer.write(body)
                        }
                        writer.write("\n")
                        ok++
                        if (wasCached) cached++
                    }
                    is ChapterState.Failed -> {
                        val msg = state.reason.ifBlank { "网络错误" }
                        if (firstError == null) firstError = msg
                        // 书源级错误（被删/停用）继续跑没有意义，直接中止
                        if (msg.contains("书源已删除") || msg.contains("书源不存在") || msg.contains("书源已停用")) {
                            throw IOException(msg)
                        }
                        failed++
                        failedTitles.add(heading)
                        writer.write("\n\n")
                        writer.write(heading)
                        writer.write("\n\n（本章下载失败，请稍后重新下载）\n")
                    }
                    ChapterState.Loading -> Unit
                }
                onProgress(Progress(chapter.idx + 1, total, cached, failed))
                if (!wasCached && state is ChapterState.Ready) delay(60)
            }
            writer.flush()
        } catch (e: Exception) {
            writer.close()
            temp.delete()
            throw e
        }
        writer.close()

        if (ok == 0) {
            temp.delete()
            throw IOException("全部章节下载失败：${firstError ?: "网络错误"}")
        }
        try {
            val fileName = buildFileName(book.title, book.author)
            val displayPath = exportToDownloads(temp, fileName)
            val bytes = temp.length()
            Result(
                displayPath = displayPath,
                total = total,
                ok = ok,
                failedCount = failed,
                failedTitles = failedTitles,
                bytes = bytes,
                fromCache = cached,
            )
        } finally {
            temp.delete()
        }
    }

    /** 写入手机本地文件夹 Download/ONEBOOK/（同名文件覆盖），返回展示用相对路径 */
    private fun exportToDownloads(temp: File, fileName: String): String {
        val folder = FOLDER_NAME
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val collection = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val relPath = "${Environment.DIRECTORY_DOWNLOADS}/$folder/"
            var existing: Uri? = null
            resolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                "${MediaStore.MediaColumns.DISPLAY_NAME}=? AND (${MediaStore.MediaColumns.RELATIVE_PATH}=? OR ${MediaStore.MediaColumns.RELATIVE_PATH}=?)",
                arrayOf(fileName, relPath, "${Environment.DIRECTORY_DOWNLOADS}/$folder"),
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    existing = Uri.withAppendedPath(collection, c.getLong(0).toString())
                }
            }
            if (existing != null) {
                val written = runCatching {
                    resolver.openOutputStream(existing!!, "wt")?.use { out ->
                        temp.inputStream().use { it.copyTo(out) }
                    } != null
                }.getOrDefault(false)
                if (written) return "${Environment.DIRECTORY_DOWNLOADS}/$folder/$fileName"
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, "text/plain")
                put(MediaStore.MediaColumns.RELATIVE_PATH, relPath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(collection, values)
                ?: throw IOException("无法在本地文件夹创建文件（Download 目录不可写）")
            try {
                val out = resolver.openOutputStream(uri) ?: throw IOException("无法写入本地文件夹")
                out.use { temp.inputStream().use { input -> input.copyTo(it) } }
                val done = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
                resolver.update(uri, done, null, null)
            } catch (e: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw e
            }
            return "${Environment.DIRECTORY_DOWNLOADS}/$folder/$fileName"
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), folder)
            if (!dir.exists() && !dir.mkdirs()) throw IOException("无法创建本地文件夹：${dir.absolutePath}")
            val out = File(dir, fileName)
            temp.inputStream().use { input -> out.outputStream().use { input.copyTo(it) } }
            MediaScannerConnection.scanFile(context, arrayOf(out.absolutePath), arrayOf("text/plain"), null)
            return "${Environment.DIRECTORY_DOWNLOADS}/$folder/$fileName"
        }
    }

    private fun safeText(s: String): String = s.replace(Regex("[\\r\\n\\t]+"), " ").trim()

    private fun buildFileName(title: String, author: String): String {
        val raw = buildString {
            append(title.ifBlank { "未命名" })
            if (author.isNotBlank()) append(" - ").append(author)
        }
        val cleaned = raw
            .replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
            .trimEnd('.')
        val capped = cleaned.take(80).trim().ifBlank { "未命名" }
        return "$capped.txt"
    }

    companion object {
        const val FOLDER_NAME = "ONEBOOK"
    }
}
