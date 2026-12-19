package com.onebook.reader.ui.common

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.view.View
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.MainActivity
import com.onebook.reader.content.ImportManager
import com.onebook.reader.source.FileSniff
import com.onebook.reader.source.SearchActivity
import com.onebook.reader.source.SourceImportOutcome
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * §2 本地导入的公共流程：单文件导入 / 文件夹扫描导入 / 冲突三选项 / 失败重试。
 * 书架、导入中心与书源页共用：
 * - TXT / EPUB 电子书 → ImportManager
 * - 书源 JSON / 书籍 JSON → SourceImportManager（导入书源并自动把书源书籍加入书架）
 */
object ImportFlow {
    val MIME_TYPES = arrayOf(
        "text/plain",
        "application/json",
        "application/epub+zip",
        "application/octet-stream",
        "*/*",
    )

    /** 从 SAF 树 URI 递归扫描可导入的文件（txt / epub / json 书源） */
    fun scanTree(ctx: Context, treeUri: Uri, maxDepth: Int = 4): List<Pair<Uri, String>> {
        val out = ArrayList<Pair<Uri, String>>()
        val rootId = runCatching { DocumentsContract.getTreeDocumentId(treeUri) }.getOrNull() ?: return out
        fun walk(parentId: String, depth: Int) {
            if (depth > maxDepth) return
            val children = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentId)
            val cursor = runCatching {
                ctx.contentResolver.query(
                    children,
                    arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                    ),
                    null, null, null,
                )
            }.getOrNull() ?: return
            cursor.use { c ->
                while (c.moveToNext()) {
                    val id = c.getString(0) ?: continue
                    val name = c.getString(1) ?: continue
                    val mime = c.getString(2) ?: ""
                    if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        walk(id, depth + 1)
                    } else {
                        val ext = name.substringAfterLast('.', "").lowercase()
                        if (ext == "txt" || ext == "epub" || ext == "json") {
                            out.add(DocumentsContract.buildDocumentUriUsingTree(treeUri, id) to name)
                        }
                    }
                }
            }
        }
        runCatching { walk(rootId, 0) }
        return out
    }

    /** 单文件导入：先嗅探文件类型，再分发到书源 / 书籍 / 本地电子书导入，并给出完整状态提示 */
    fun handle(activity: AppCompatActivity, anchor: View?, uri: Uri, onChanged: () -> Unit) {
        val app = activity.application as App
        val toastAnchor = anchor ?: activity.window.decorView
        Ui.snack(toastAnchor, "正在识别文件…")
        activity.lifecycleScope.launch {
            val sniff = withContext(Dispatchers.IO) {
                runCatching { app.sourceImporter.sniff(uri) }
                    .getOrElse { FileSniff.Unsupported("", it.message ?: "无法读取文件") }
            }
            when (sniff) {
                is FileSniff.Structured -> importStructured(
                    activity, toastAnchor, sniff.text, onChanged,
                    onRetry = { handle(activity, anchor, uri, onChanged) },
                )
                is FileSniff.Backup -> {
                    if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.BACKUP)) {
                        Ui.snack(toastAnchor, "「数据备份」插件未启用，可在 我的 → 插件 中开启")
                        return@launch
                    }
                    MaterialAlertDialogBuilder(activity)
                        .setTitle("检测到 ONEBOOK 备份包")
                        .setMessage(
                            "「${sniff.fileName.ifBlank { "备份包" }}」是 ONEBOOK 备份包（含书架、阅读进度与书源）。\n\n" +
                                "为避免误覆盖当前数据，请到「我的 → 备份与恢复 → 恢复备份」进行恢复。"
                        )
                        .setPositiveButton("去我的") { _, _ -> (activity as? MainActivity)?.goMine() }
                        .setNegativeButton("关闭", null)
                        .show()
                }
                is FileSniff.Unsupported -> {
                    MaterialAlertDialogBuilder(activity)
                        .setTitle("无法导入该文件")
                        .setMessage(
                            "${sniff.message}\n\n支持格式：\n" +
                                "· TXT / EPUB 电子书\n" +
                                "· 开源阅读书源 JSON（bookSourceUrl / ruleSearch）\n" +
                                "· 书籍 JSON（bookUrl / name / origin，含书源书籍会自动加入书架）\n" +
                                "· ONEBOOK 备份包（.zip）"
                        )
                        .setPositiveButton("知道了", null)
                        .show()
                }
                is FileSniff.LocalBook -> importLocal(activity, toastAnchor, uri, onChanged)
            }
        }
    }

    /** 文本形式的书源 / 书籍数据导入（本地文件、剪贴板、分享文本共用） */
    fun importStructured(
        activity: AppCompatActivity,
        anchor: View,
        text: String,
        onChanged: () -> Unit,
        onRetry: (() -> Unit)? = null,
    ) {
        val app = activity.application as App
        if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.SOURCE)) {
            Ui.snack(anchor, "「书源」插件未启用，可在 我的 → 插件 中开启")
            return
        }
        Ui.snack(anchor, "正在导入书源 / 书籍数据…")
        activity.lifecycleScope.launch {
            val outcome = withContext(Dispatchers.IO) { app.sourceImporter.importFromText(text) }
            onChanged()
            showSourceOutcome(
                activity, outcome,
                onRetry = onRetry,
                onViewShelf = { (activity as? MainActivity)?.goShelf() },
                onSearch = { SearchActivity.start(activity) },
            )
        }
    }

    private fun importLocal(activity: AppCompatActivity, toastAnchor: View, uri: Uri, onChanged: () -> Unit) {
        val app = activity.application as App
        if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.LOCAL_IMPORT)) {
            Ui.snack(toastAnchor, "「本地导入」插件未启用，可在 我的 → 插件 中开启")
            return
        }
        Ui.snack(toastAnchor, "正在导入电子书…")
        activity.lifecycleScope.launch {
            val result = withContext(Dispatchers.IO) {
                runCatching { app.importManager.import(uri, ImportManager.ConflictPolicy.ASK) }
                    .getOrElse { ImportManager.Result.Failure(it.message ?: "未知错误") }
            }
            when (result) {
                is ImportManager.Result.Success -> {
                    Ui.snack(toastAnchor, "已导入《${result.title}》· ${result.chapterCount} 章")
                    onChanged()
                }
                is ImportManager.Result.Duplicated -> {
                    Ui.snack(toastAnchor, "《${result.title}》已在书架")
                    onChanged()
                }
                is ImportManager.Result.NeedConflict -> showConflict(activity, toastAnchor, uri, result, onChanged)
                is ImportManager.Result.Failure ->
                    MaterialAlertDialogBuilder(activity)
                        .setTitle("导入失败")
                        .setMessage(
                            "${result.message}\n\n" +
                                "若是电子书：可尝试转为 UTF-8 编码的 .txt 后重新导入。\n" +
                                "若是书源 / 书籍数据：请确认文件内容为合法 JSON，且包含 bookSourceUrl / ruleSearch / bookUrl 等字段。"
                        )
                        .setPositiveButton("重试") { _, _ -> handle(activity, toastAnchor, uri, onChanged) }
                        .setNegativeButton("关闭", null)
                        .show()
            }
        }
    }

    /** 书源 / 书籍导入结果统一弹窗：覆盖成功、仅书源、部分跳过、全部跳过、失败等状态 */
    fun showSourceOutcome(
        activity: AppCompatActivity,
        outcome: SourceImportOutcome,
        onRetry: (() -> Unit)? = null,
        onViewShelf: (() -> Unit)? = null,
        onSearch: (() -> Unit)? = null,
    ) {
        val title = when {
            outcome.fatal.isNotBlank() -> "导入失败"
            outcome.importedSources > 0 || outcome.addedBooks > 0 -> "导入完成"
            outcome.existingBooks > 0 -> "书籍已在书架"
            else -> "未导入任何内容"
        }
        val builder = MaterialAlertDialogBuilder(activity)
            .setTitle(title)
            .setMessage(buildOutcomeMessage(outcome))
        when {
            outcome.fatal.isNotBlank() ||
                (outcome.importedSources == 0 && outcome.addedBooks == 0 && outcome.existingBooks == 0) -> {
                if (onRetry != null) {
                    builder.setPositiveButton("重新选择") { _, _ -> onRetry() }
                    builder.setNegativeButton("关闭", null)
                } else {
                    builder.setPositiveButton("知道了", null)
                }
            }
            outcome.addedBooks > 0 -> {
                builder.setPositiveButton("查看书架") { _, _ -> onViewShelf?.invoke() }
                if (onSearch != null) builder.setNeutralButton("搜索书籍") { _, _ -> onSearch() }
                builder.setNegativeButton("关闭", null)
            }
            outcome.importedSources > 0 -> {
                if (onSearch != null) {
                    builder.setPositiveButton("搜索书籍") { _, _ -> onSearch() }
                    builder.setNegativeButton("关闭", null)
                } else {
                    builder.setPositiveButton("知道了", null)
                }
            }
            else -> {
                builder.setPositiveButton("查看书架") { _, _ -> onViewShelf?.invoke() }
                builder.setNegativeButton("关闭", null)
            }
        }
        builder.show()
    }

    fun buildOutcomeMessage(o: SourceImportOutcome): String = buildString {
        if (o.fatal.isNotBlank()) append(o.fatal)

        if (o.importedSources > 0 || o.skippedSources > 0) {
            if (isNotEmpty()) append("\n\n")
            append("书源：")
            val parts = ArrayList<String>()
            if (o.addedSources > 0) parts.add("新增 ${o.addedSources} 个")
            if (o.updatedSources > 0) parts.add("更新 ${o.updatedSources} 个")
            if (o.skippedSources > 0) parts.add("跳过 ${o.skippedSources} 个")
            append(parts.joinToString("，"))
            if (o.warnings > 0) {
                append("\n${o.warnings} 处规则提示（不阻断导入，可到书源编辑页测试修正）")
            }
        }

        if (o.addedBooks > 0 || o.existingBooks > 0 || o.skippedBooks > 0) {
            if (isNotEmpty()) append("\n")
            append("书籍：")
            val parts = ArrayList<String>()
            if (o.addedBooks > 0) parts.add("已加入书架 ${o.addedBooks} 本")
            if (o.existingBooks > 0) parts.add("已在书架 ${o.existingBooks} 本")
            if (o.skippedBooks > 0) parts.add("跳过 ${o.skippedBooks} 本")
            append(parts.joinToString("，"))
            if (o.bookTitles.isNotEmpty()) {
                append("\n已上架：")
                append(o.bookTitles.take(5).joinToString("、"))
                if (o.bookTitles.size > 5) append(" 等")
            }
        }

        if (o.importedSources > 0 && o.addedBooks == 0 && o.existingBooks == 0 &&
            o.skippedBooks == 0 && o.detectedBooks == 0
        ) {
            if (isNotEmpty()) append("\n\n")
            append("提示：书源只是搜索/阅读规则，不包含书籍，书架不会自动新增。\n书源状态会自动检测；点击「搜索书籍」按书名搜索，或在书源页点书源菜单「用此书源搜索书籍」，搜到后加入书架。")
        }

        if (o.messages.isNotEmpty()) {
            if (isNotEmpty()) append("\n\n")
            append(o.messages.take(5).joinToString("\n"))
            if (o.messages.size > 5) append("\n… 另有 ${o.messages.size - 5} 条")
        }
    }

    private fun showConflict(
        activity: AppCompatActivity,
        anchor: View,
        uri: Uri,
        conflict: ImportManager.Result.NeedConflict,
        onChanged: () -> Unit,
    ) {
        val app = activity.application as App
        val items = arrayOf(
            "覆盖已有书籍（保留阅读进度）",
            "保留两份（副本以「（副本）」命名）",
            "跳过（已在书架）",
        )
        val policies = arrayOf(
            ImportManager.ConflictPolicy.OVERWRITE,
            ImportManager.ConflictPolicy.KEEP_BOTH,
            ImportManager.ConflictPolicy.SKIP,
        )
        MaterialAlertDialogBuilder(activity)
            .setTitle("《${conflict.existingTitle}》已在书架")
            .setMessage("检测到相同内容（${conflict.existingSizeText}）。请选择处理方式：")
            .setItems(items) { _, which ->
                activity.lifecycleScope.launch {
                    val r = withContext(Dispatchers.IO) {
                        runCatching { app.importManager.import(uri, policies[which]) }
                            .getOrElse { ImportManager.Result.Failure(it.message ?: "未知错误") }
                    }
                    when (r) {
                        is ImportManager.Result.Success -> {
                            Ui.snack(anchor, "已导入《${r.title}》· ${r.chapterCount} 章")
                            onChanged()
                        }
                        is ImportManager.Result.Duplicated -> Ui.snack(anchor, "已跳过：${r.title} 已在书架")
                        is ImportManager.Result.Failure -> Ui.snack(anchor, "导入失败：${r.message}")
                        else -> {}
                    }
                }
            }
            .setNegativeButton("取消", null)
            .show()
    }

    /** 批量导入（扫描文件夹的结果），逐个识别文件类型并顺序导入，最后汇总提示 */
    fun handleBatch(
        activity: AppCompatActivity,
        anchor: View?,
        items: List<Pair<Uri, String>>,
        onChanged: () -> Unit,
    ) {
        val app = activity.application as App
        val toastAnchor = anchor ?: activity.window.decorView
        if (items.isEmpty()) {
            Ui.snack(toastAnchor, "文件夹中没有可导入的文件（支持 .txt / .epub / .json 书源）")
            return
        }
        Ui.snack(toastAnchor, "发现 ${items.size} 个文件，正在识别并导入…")
        activity.lifecycleScope.launch {
            var okBooks = 0
            var skipped = 0
            var failed = 0
            var sourcesAdded = 0
            var booksAdded = 0
            var lastError = ""
            for ((uri, _) in items) {
                val sniff = withContext(Dispatchers.IO) {
                    runCatching { app.sourceImporter.sniff(uri) }.getOrNull()
                }
                when (sniff) {
                    is FileSniff.Structured -> {
                        val o = withContext(Dispatchers.IO) { app.sourceImporter.importFromText(sniff.text) }
                        sourcesAdded += o.importedSources
                        booksAdded += o.addedBooks
                        skipped += o.existingBooks
                        if (o.fatal.isNotBlank()) {
                            failed++
                            lastError = o.fatal
                        } else if (o.importedSources == 0 && o.addedBooks == 0) {
                            skipped++
                        }
                    }
                    is FileSniff.LocalBook, null -> {
                        val r = withContext(Dispatchers.IO) {
                            runCatching { app.importManager.import(uri, ImportManager.ConflictPolicy.SKIP) }
                                .getOrElse { ImportManager.Result.Failure(it.message ?: "未知错误") }
                        }
                        when (r) {
                            is ImportManager.Result.Success -> okBooks++
                            is ImportManager.Result.Duplicated, is ImportManager.Result.NeedConflict -> skipped++
                            is ImportManager.Result.Failure -> {
                                failed++
                                lastError = r.message
                            }
                        }
                    }
                    is FileSniff.Backup -> skipped++
                    is FileSniff.Unsupported -> {
                        skipped++
                        if (lastError.isBlank()) lastError = sniff.message
                    }
                }
            }
            val msg = buildString {
                append("导入完成：书籍 ${okBooks + booksAdded} 本")
                if (sourcesAdded > 0) append("，书源 $sourcesAdded 个")
                if (skipped > 0) append("，跳过 $skipped 项")
                if (failed > 0) append("，失败 $failed 项（$lastError）")
            }
            Ui.snack(toastAnchor, msg)
            onChanged()
        }
    }
}
