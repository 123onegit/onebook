package com.onebook.reader.ui.mine

import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.content.BackupManager
import com.onebook.reader.plugin.PluginManager
import com.onebook.reader.tts.TtsSettingsActivity
import com.onebook.reader.ui.common.Ui
import com.onebook.reader.ui.plugin.PluginCenterActivity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 我的（设计 §5.1 / 页面 03、26、28）：
 * 数据统计、备份导出/恢复（单文件 zip）、清除缓存、清除全部数据（二次确认 + 勾选）、
 * 朗读引擎入口、合规与隐私说明。
 */
class MineFragment : Fragment() {

    private val app by lazy { requireActivity().application as App }
    private lateinit var content: LinearLayout
    private lateinit var tvStatBooks: TextView
    private lateinit var tvStatSources: TextView
    private lateinit var tvStatNotes: TextView
    private lateinit var tvNotesSub: TextView
    private lateinit var tvPluginSub: TextView
    private lateinit var tvBackupSub: TextView
    private lateinit var tvCacheSub: TextView
    private lateinit var rowTts: View
    private lateinit var rowSourceManage: View
    private lateinit var rowBackupExport: View
    private lateinit var rowBackupRestore: View

    private val exportZip = registerForActivityResult(ActivityResultContracts.CreateDocument("application/zip")) { uri ->
        if (uri != null) doExport(uri)
    }

    private val importZip = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) confirmRestore(uri)
    }

    override fun onCreateView(
        inflater: LayoutInflater, container: ViewGroup?, savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_mine, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        content = view.findViewById(R.id.content)
        buildContent()
        refreshStats()
    }

    override fun onResume() {
        super.onResume()
        refreshStats()
    }

    private fun buildContent() {
        // ----- 统计卡 -----
        content.addView(Ui.text(requireContext(), "全部数据都在本机", 13f, 0xFF191919.toInt(), bold = true).apply {
            setPadding(0, Ui.dp(requireContext(), 2), 0, Ui.dp(requireContext(), 8))
        })
        val stats = LinearLayout(requireContext()).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundResource(R.drawable.bg_card)
            val p = Ui.dp(requireContext(), 14)
            setPadding(p, p, p, p)
        }
        fun statCol(label: String): TextView {
            val col = LinearLayout(requireContext()).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            }
            val tv = Ui.text(requireContext(), "0", 20f, 0xFF191919.toInt(), bold = true)
            col.addView(tv)
            col.addView(Ui.text(requireContext(), label, 11f, 0xFF78787A.toInt()).apply {
                setPadding(0, Ui.dp(requireContext(), 2), 0, 0)
            })
            stats.addView(col)
            return tv
        }
        tvStatBooks = statCol("在架书籍")
        tvStatSources = statCol("书源")
        tvStatNotes = statCol("标注笔记")
        content.addView(stats)

        // 设计 15：合规状态条（无账号 / 无会员 / 无云端同步 / 无遥测上报）
        val statusBar = TextView(requireContext()).apply {
            text = "无账号 · 无会员 · 无云端同步 · 无遥测上报"
            textSize = 11f
            setTextColor(0xFF5F7A55.toInt())
            gravity = Gravity.CENTER_VERTICAL
            background = Ui.pill(requireContext(), 0xFFEAF2E8.toInt(), 10)
            val p = Ui.dp(requireContext(), 12)
            setPadding(p, 0, p, 0)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(requireContext(), 40)
            ).apply { topMargin = Ui.dp(requireContext(), 10) }
        }
        content.addView(statusBar)

        // ----- 我的记录：书签 / 划线 / 想法 -----
        content.addView(Ui.sectionLabel(requireContext(), "我的记录"))
        val noteCard = sectionCard()
        noteCard.addView(menuRow(
            R.drawable.ic_bookmark, "笔记与书签", "", false
        ) {
            NotesActivity.start(requireContext())
        })
        tvNotesSub = noteCard.getChildAt(0).findViewById(R.id.tv_row_sub)
        content.addView(noteCard)

        // ----- 功能插件：有声朗读 / 书源 / 离线下载 / 本地导入 / 数据备份 按需启停 -----
        content.addView(Ui.sectionLabel(requireContext(), "功能插件"))
        val pluginCard = sectionCard()
        pluginCard.addView(menuRow(
            R.drawable.ic_plugin, "插件管理", "", false
        ) {
            startActivity(Intent(requireContext(), PluginCenterActivity::class.java))
        })
        tvPluginSub = pluginCard.getChildAt(0).findViewById(R.id.tv_row_sub)
        content.addView(pluginCard)

        // ----- 数据管理 -----
        content.addView(Ui.sectionLabel(requireContext(), "数据管理"))
        val dataCard = sectionCard()
        rowBackupExport = menuRow(
            R.drawable.ic_backup, "备份导出", "", false
        ) {
            if (!app.plugins.isEnabled(PluginManager.BACKUP)) {
                Ui.snack(content, "「数据备份」插件未启用，可在 我的 → 插件 中开启")
                return@menuRow
            }
            val name = "onebook-backup-${SimpleDateFormat("yyyyMMdd-HHmm", Locale.getDefault()).format(Date())}.zip"
            runCatching { exportZip.launch(name) }.onFailure { Ui.snack(content, "无法打开文件保存器") }
        }
        dataCard.addView(rowBackupExport)
        tvBackupSub = dataCard.getChildAt(0).findViewById(R.id.tv_row_sub)
        dataCard.addView(divider())
        rowBackupRestore = menuRow(
            R.drawable.ic_download, "备份恢复", "从 .zip 备份包恢复：进度取较新、标注去重合并、书源按 URL 覆盖", false
        ) {
            if (!app.plugins.isEnabled(PluginManager.BACKUP)) {
                Ui.snack(content, "「数据备份」插件未启用，可在 我的 → 插件 中开启")
                return@menuRow
            }
            runCatching { importZip.launch(arrayOf("application/zip", "application/octet-stream", "*/*")) }
                .onFailure { Ui.snack(content, "无法打开文件选择器") }
        }
        dataCard.addView(rowBackupRestore)
        dataCard.addView(divider())
        dataCard.addView(menuRow(
            R.drawable.ic_clean, "清除临时缓存", "", false
        ) {
            clearTempCache()
        })
        tvCacheSub = dataCard.getChildAt(4).findViewById(R.id.tv_row_sub)
        dataCard.addView(divider())
        dataCard.addView(menuRow(
            R.drawable.ic_delete, "清除全部数据", "删除全部书籍、进度、标注、书源与缓存（不可恢复）", true
        ) {
            confirmClearAll()
        })
        content.addView(dataCard)

        // ----- 阅读与朗读 -----
        content.addView(Ui.sectionLabel(requireContext(), "阅读与朗读"))
        val readCard = sectionCard()
        rowTts = menuRow(
            R.drawable.ic_volume, "朗读引擎设置", "A 系统离线 / B 自建 / C BYOK 云 · 情绪与语速参数", false
        ) {
            if (!app.plugins.isEnabled(PluginManager.TTS)) {
                Ui.snack(content, "「有声朗读引擎」插件未启用，可在 我的 → 插件 中开启")
                return@menuRow
            }
            startActivity(Intent(requireContext(), TtsSettingsActivity::class.java))
        }
        readCard.addView(rowTts)
        readCard.addView(divider())
        rowSourceManage = menuRow(
            R.drawable.ic_sources, "书源管理", "导入、编辑、三段测试书源", false
        ) {
            if (!app.plugins.isEnabled(PluginManager.SOURCE)) {
                Ui.snack(content, "「书源」插件未启用，可在 我的 → 插件 中开启")
                return@menuRow
            }
            (activity as? com.onebook.reader.MainActivity)?.goSources()
        }
        readCard.addView(rowSourceManage)
        content.addView(readCard)

        // ----- 关于与合规 -----
        content.addView(Ui.sectionLabel(requireContext(), "关于与合规"))
        val aboutCard = sectionCard()
        aboutCard.addView(menuRow(
            R.drawable.ic_shield, "版权与合规说明", "仅导入你有权使用的文件；书源规则由你自行配置", false
        ) {
            MaterialAlertDialogBuilder(requireContext())
                .setTitle(R.string.compliance_title)
                .setMessage(R.string.compliance_body)
                .setPositiveButton("我知道了", null)
                .show()
        })
        aboutCard.addView(divider())
        aboutCard.addView(menuRow(
            R.drawable.ic_lock, "数据与隐私", "无账号、无遥测；朗读默认完全离线", false
        ) {
            MaterialAlertDialogBuilder(requireContext())
                .setTitle("数据与隐私")
                .setMessage(
                    "· 本应用不要求注册登录，不采集设备信息，不做任何后台上报；\n" +
                        "· 所有书籍、进度、标注、书源与设置都只保存在本机；\n" +
                        "· 书源网络请求只发往你在书源里显式填写的域名；\n" +
                        "· 朗读默认 A 档系统离线 TTS，正文不出端；\n" +
                        "· 选择 B / C 档时需你明确同意，API Key 经 Android Keystore 加密保存；\n" +
                        "· 备份包由你自行保存到所选位置，应用不保留副本。"
                )
                .setPositiveButton("知道了", null)
                .show()
        })
        content.addView(aboutCard)

        val version = Ui.text(
            requireContext(), "ONEBOOK v0.2.0 · 本地导入与书源版 · 无账号 · 本地优先", 11f, 0xFF9A968E.toInt()
        ).apply {
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(0, Ui.dp(requireContext(), 20), 0, 0)
        }
        content.addView(version)
    }

    private fun sectionCard(): LinearLayout = LinearLayout(requireContext()).apply {
        orientation = LinearLayout.VERTICAL
        setBackgroundResource(R.drawable.bg_card)
    }

    private fun divider(): View = View(requireContext()).apply {
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(requireContext(), 8))
    }

    private fun menuRow(iconRes: Int, title: String, sub: String, danger: Boolean, onClick: () -> Unit): View {
        val ctx = requireContext()
        val row = LinearLayout(ctx).apply {
            id = ViewGroup.generateViewId()
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val p = Ui.dp(ctx, 14)
            setPadding(p, p, p, p)
            isClickable = true
            isFocusable = true
            val a = android.util.TypedValue()
            requireContext().theme.resolveAttribute(android.R.attr.selectableItemBackground, a, true)
            setBackgroundResource(a.resourceId)
            setOnClickListener { onClick() }
        }
        val icon = ImageView(ctx).apply {
            setImageResource(iconRes)
            setColorFilter(if (danger) 0xFFC26A6A.toInt() else 0xFF4A6C87.toInt())
            layoutParams = LinearLayout.LayoutParams(Ui.dp(ctx, 22), Ui.dp(ctx, 22))
        }
        row.addView(icon)
        val col = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = Ui.dp(ctx, 12)
            }
        }
        col.addView(Ui.text(ctx, title, 15f, if (danger) 0xFFC26A6A.toInt() else 0xFF191919.toInt(), bold = true))
        if (sub.isNotBlank() || true) {
            val tvSub = Ui.text(ctx, sub, 12f, 0xFF78787A.toInt()).apply {
                id = R.id.tv_row_sub
                setPadding(0, Ui.dp(ctx, 2), 0, 0)
                setLineSpacing(0f, 1.15f)
                isVisible = sub.isNotBlank()
            }
            col.addView(tvSub)
        }
        row.addView(col)
        row.addView(ImageView(ctx).apply {
            setImageResource(R.drawable.ic_chevron_right)
            setColorFilter(0xFF9A968E.toInt())
            layoutParams = LinearLayout.LayoutParams(Ui.dp(ctx, 18), Ui.dp(ctx, 18))
        })
        return row
    }

    private fun refreshStats() {
        val v = view ?: return
        viewLifecycleOwner.lifecycleScope.launch {
            val (books, sources, anns) = withContext(Dispatchers.IO) {
                Triple(
                    app.db.bookDao().getAllOnce().size,
                    app.db.bookSourceDao().getAllOnce().size,
                    app.db.annotationDao().getAllOnce(),
                )
            }
            tvStatBooks.text = books.toString()
            tvStatSources.text = sources.toString()
            tvStatNotes.text = anns.size.toString()
            val bookmarks = anns.count { it.type == "bookmark" }
            val underlines = anns.count { it.type == "underline" }
            val notes = anns.count { it.type == "note" }
            tvNotesSub.text = "书签 $bookmarks · 划线 $underlines · 想法 $notes，点击查看全部"
            tvNotesSub.isVisible = true
            val allPlugins = app.plugins.all()
            val enabledPlugins = allPlugins.count { app.plugins.isEnabled(it.id) }
            tvPluginSub.text = "已启用 $enabledPlugins/${allPlugins.size} · 有声朗读、书源、离线下载等按需启停"
            tvPluginSub.isVisible = true
            rowTts.alpha = if (app.plugins.isEnabled(PluginManager.TTS)) 1f else 0.45f
            rowSourceManage.alpha = if (app.plugins.isEnabled(PluginManager.SOURCE)) 1f else 0.45f
            val backupOn = app.plugins.isEnabled(PluginManager.BACKUP)
            rowBackupExport.alpha = if (backupOn) 1f else 0.45f
            rowBackupRestore.alpha = if (backupOn) 1f else 0.45f
            val last = app.prefs.lastBackupAt
            tvBackupSub.text = if (last > 0) {
                "上次导出：${SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.getDefault()).format(Date(last))} · 含书架、进度、标注、书源与正文"
            } else {
                "单文件 zip：书架、进度、标注、书源与正文（尚未导出）"
            }
            tvCacheSub.text = "当前临时缓存：${humanSize(tempCacheSize())}"
            tvCacheSub.isVisible = true
        }
    }

    private fun tempCacheSize(): Long {
        val ctx = requireContext().applicationContext
        return ctx.cacheDir.walkBottomUp().filter { it.isFile }.sumOf { it.length() }
    }

    private fun humanSize(bytes: Long): String = when {
        bytes >= 1L shl 20 -> "%.1f MB".format(bytes / 1e6)
        bytes >= 1L shl 10 -> "%.1f KB".format(bytes / 1e3)
        else -> "$bytes B"
    }

    private fun clearTempCache() {
        val ctx = requireContext().applicationContext
        val before = tempCacheSize()
        if (before == 0L) {
            Ui.snack(requireView(), "临时缓存已是空的")
            return
        }
        lifecycleScope.launch {
            val freed = withContext(Dispatchers.IO) {
                var sum = 0L
                ctx.cacheDir.listFiles()?.forEach { f ->
                    runCatching {
                        if (f.isDirectory) {
                            sum += f.walkBottomUp().filter { it.isFile }.sumOf { it.length() }
                            f.deleteRecursively()
                        } else {
                            sum += f.length()
                            f.delete()
                        }
                    }
                }
                sum
            }
            Ui.snack(requireView(), "已清除临时缓存 ${humanSize(freed)}")
            refreshStats()
        }
    }

    private fun confirmClearAll() {
        val ctx = requireContext()
        val box = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            val p = Ui.dp(ctx, 20)
            setPadding(p, Ui.dp(ctx, 4), p, 0)
        }
        val cb = CheckBox(ctx).apply {
            text = "我已知晓：将删除全部书籍、阅读进度、标注笔记、书源与缓存，且不可恢复"
            textSize = 13f
            setTextColor(0xFF5C5A55.toInt())
        }
        box.addView(cb)
        val dlg = MaterialAlertDialogBuilder(ctx)
            .setTitle("清除全部数据")
            .setMessage("这相当于把应用恢复到初始状态（合规同意状态与设置保留）。\n建议先到「数据管理 → 备份导出」做一份备份。")
            .setView(box)
            .setPositiveButton("确认清除", null)
            .setNegativeButton("取消", null)
            .create()
        dlg.show()
        dlg.getButton(android.app.AlertDialog.BUTTON_POSITIVE)?.apply {
            isEnabled = false
            setTextColor(0xFFC26A6A.toInt())
            cb.setOnCheckedChangeListener { _, checked -> isEnabled = checked }
            setOnClickListener {
                dlg.dismiss()
                doClearAll()
            }
        }
    }

    private fun doClearAll() {
        viewLifecycleOwner.lifecycleScope.launch {
            Ui.snack(requireView(), "正在清除…")
            val r = withContext(Dispatchers.IO) { runCatching { app.importManager.clearAllData() } }
            r.onSuccess {
                Ui.snack(requireView(), "已清除全部数据")
                refreshStats()
            }.onFailure {
                Ui.snack(requireView(), "清除失败：${it.message ?: "未知错误"}")
            }
        }
    }

    private fun doExport(uri: Uri) {
        viewLifecycleOwner.lifecycleScope.launch {
            Ui.snack(requireView(), "正在导出备份…")
            val r = withContext(Dispatchers.IO) { runCatching { app.backupManager.exportTo(uri, includeContent = true) } }
            r.onSuccess { res ->
                res.onSuccess { s ->
                    app.prefs.lastBackupAt = System.currentTimeMillis()
                    Ui.snack(
                        requireView(),
                        "已导出：${s.books} 本书 · ${s.sources} 个书源 · ${s.annotations} 条标注 · ${s.contentFiles} 个正文文件"
                    )
                    refreshStats()
                }.onFailure { e ->
                    showError("导出失败", e.message ?: "写入备份包失败，请检查存储空间")
                }
            }.onFailure { e ->
                showError("导出失败", e.message ?: "无法写入所选位置")
            }
        }
    }

    private fun confirmRestore(uri: Uri) {
        MaterialAlertDialogBuilder(requireContext())
            .setTitle("恢复备份")
            .setMessage("将读取备份包并与当前数据合并：\n· 阅读进度取较新的一份；\n· 标注按内容去重合并；\n· 书源按 URL 覆盖更新；\n· 缺失的正文文件会从备份中还原。")
            .setPositiveButton("开始恢复") { _, _ -> doRestore(uri) }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun doRestore(uri: Uri) {
        viewLifecycleOwner.lifecycleScope.launch {
            Ui.snack(requireView(), "正在恢复…")
            val r = withContext(Dispatchers.IO) { runCatching { app.backupManager.restoreFrom(uri) } }
            r.onSuccess { res ->
                res.onSuccess { s ->
                    MaterialAlertDialogBuilder(requireContext())
                        .setTitle("恢复完成")
                        .setMessage("书籍 ${s.books} 本\n章节 ${s.chapters} 条\n书源 ${s.sources} 个\n标注 ${s.annotations} 条\n进度 ${s.progress} 条（跳过较旧的 ${s.skippedProgress} 条）\n正文文件 ${s.contentFiles} 个")
                        .setPositiveButton("好的", null)
                        .show()
                    refreshStats()
                }.onFailure { e ->
                    showError("恢复失败", e.message ?: "备份包格式不正确")
                }
            }.onFailure { e ->
                showError("恢复失败", e.message ?: "无法读取备份包")
            }
        }
    }

    private fun showError(title: String, msg: String) {
        MaterialAlertDialogBuilder(requireContext())
            .setTitle(title)
            .setMessage(msg)
            .setPositiveButton("知道了", null)
            .show()
    }
}
