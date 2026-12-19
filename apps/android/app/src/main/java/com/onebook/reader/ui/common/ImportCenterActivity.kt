package com.onebook.reader.ui.common

import android.content.Context
import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.isVisible
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.data.ImportTaskEntity
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * 导入中心（设计 §2.3）：三条导入通道（选择文件 / 扫描文件夹 / Wi-Fi 传书）+ 最近导入任务列表。
 * 失败任务可点击重试，重复任务给出说明。
 */
class ImportCenterActivity : AppCompatActivity() {

    private val app by lazy { application as App }
    private lateinit var content: LinearLayout
    private lateinit var tvWifiUrl: TextView
    private lateinit var tvWifiHint: TextView
    private lateinit var tvWifiReceived: TextView
    private lateinit var btnWifiToggle: TextView
    private lateinit var wifiPanel: LinearLayout
    private lateinit var taskContainer: LinearLayout
    private lateinit var tvTaskEmpty: TextView

    private val pickFile = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) ImportFlow.handle(this, content, uri) {}
    }

    private val pickTree = registerForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri != null) {
            lifecycleScope.launch {
                val items = withContext(Dispatchers.IO) { ImportFlow.scanTree(this@ImportCenterActivity, uri) }
                ImportFlow.handleBatch(this@ImportCenterActivity, content, items) {}
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!app.plugins.isEnabled(com.onebook.reader.plugin.PluginManager.LOCAL_IMPORT)) {
            android.widget.Toast.makeText(this, "「本地导入」插件未启用，可在 我的 → 插件 中开启", android.widget.Toast.LENGTH_SHORT).show()
            finish()
            return
        }
        setContentView(R.layout.activity_import_center)
        findViewById<View>(R.id.btn_back).setOnClickListener { finish() }
        findViewById<TextView>(R.id.tv_title).text = "导入中心"
        content = findViewById(R.id.content)

        buildChannels()
        buildWifiPanel()
        buildTasksSection()

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                launch {
                    app.wifiServer.running.collect { syncWifi(it) }
                }
                launch {
                    app.wifiServer.received.collect { list ->
                        tvWifiReceived.text = if (list.isEmpty()) "等待上传…" else "已接收：${list.joinToString("、")}"
                    }
                }
                launch {
                    app.db.importTaskDao().observeRecent().collect { tasks -> renderTasks(tasks) }
                }
            }
        }
    }

    override fun onDestroy() {
        // 离开导入中心不强制关闭服务，由用户显式停止或 10 分钟无操作自动关闭
        super.onDestroy()
    }

    private fun buildChannels() {
        content.addView(Ui.sectionLabel(this, "导入方式"))
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundResource(R.drawable.bg_card)
        }
        card.addView(menuRow(R.drawable.ic_folder, "选择文件", "从系统文件选择器挑选 .txt / .epub / 书源 .json") {
            pickFile.launch(ImportFlow.MIME_TYPES)
        })
        card.addView(divider())
        card.addView(menuRow(R.drawable.ic_file, "扫描文件夹", "选中整个文件夹，自动检索其中的 txt / epub / json 书源") {
            pickTree.launch(null)
        })
        card.addView(divider())
        card.addView(menuRow(R.drawable.ic_wifi, "Wi-Fi 传书", "电脑浏览器上传，需在同一局域网（10 分钟无操作自动关闭）") {
            toggleWifi()
        })
        content.addView(card)

        val tip = Ui.text(
            this,
            "支持 UTF-8 / GBK / UTF-16 编码自动探测；自动识别书源 / 书籍 JSON，导入后书源书籍会直接加入书架；重复导入时会询问「覆盖保留进度 / 保留两份 / 跳过」。",
            11f, 0xFF9A968E.toInt()
        ).apply { setPadding(0, Ui.dp(this@ImportCenterActivity, 10), 0, 0); setLineSpacing(0f, 1.15f) }
        content.addView(tip)
    }

    private fun buildWifiPanel() {
        wifiPanel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundResource(R.drawable.bg_brand_tint)
            val p = Ui.dp(this@ImportCenterActivity, 14)
            setPadding(p, p, p, p)
            visibility = View.GONE
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { topMargin = Ui.dp(this@ImportCenterActivity, 12) }
        }
        tvWifiUrl = TextView(this).apply {
            textSize = 16f
            setTextColor(0xFF0C7FD9.toInt())
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            setTextIsSelectable(true)
        }
        tvWifiHint = Ui.text(this, "在电脑浏览器打开上面的地址，把文件拖进去或点击上传；本页不经过外网。", 12f, 0xFF4A6C87.toInt()).apply {
            gravity = Gravity.CENTER
            setPadding(0, Ui.dp(this@ImportCenterActivity, 8), 0, 0)
        }
        tvWifiReceived = Ui.text(this, "等待上传…", 12f, 0xFF5C5A55.toInt()).apply {
            gravity = Gravity.CENTER
            setPadding(0, Ui.dp(this@ImportCenterActivity, 8), 0, 0)
        }
        btnWifiToggle = Ui.makeChip(this, "停止服务", selected = true).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { gravity = Gravity.CENTER_HORIZONTAL; topMargin = Ui.dp(this@ImportCenterActivity, 10) }
            setOnClickListener { app.wifiServer.stop() }
        }
        wifiPanel.addView(tvWifiUrl)
        wifiPanel.addView(tvWifiHint)
        wifiPanel.addView(btnWifiToggle)
        wifiPanel.addView(tvWifiReceived)
        content.addView(wifiPanel)
    }

    private fun buildTasksSection() {
        content.addView(Ui.sectionLabel(this, "最近导入任务"))
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundResource(R.drawable.bg_card)
        }
        taskContainer = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        card.addView(taskContainer)
        tvTaskEmpty = Ui.text(this, "还没有导入记录", 13f, 0xFF9A968E.toInt()).apply {
            gravity = Gravity.CENTER
            setPadding(0, Ui.dp(this@ImportCenterActivity, 18), 0, Ui.dp(this@ImportCenterActivity, 18))
        }
        card.addView(tvTaskEmpty)
        content.addView(card)
    }

    private fun toggleWifi() {
        if (app.wifiServer.running.value) {
            app.wifiServer.stop()
            return
        }
        val ok = app.wifiServer.start(8787)
        if (!ok) {
            Ui.snack(content, "启动失败：端口 8787 被占用，请关闭后重试")
        } else {
            Ui.snack(content, "Wi-Fi 传书已开启，请在电脑浏览器访问")
        }
    }

    private fun syncWifi(running: Boolean) {
        wifiPanel.isVisible = running
        if (running) tvWifiUrl.text = app.wifiServer.url
    }

    private fun renderTasks(tasks: List<ImportTaskEntity>) {
        taskContainer.removeAllViews()
        tvTaskEmpty.isVisible = tasks.isEmpty()
        val fmt = SimpleDateFormat("MM-dd HH:mm", Locale.getDefault())
        tasks.forEachIndexed { index, task ->
            if (index > 0) taskContainer.addView(divider())
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                val p = Ui.dp(this@ImportCenterActivity, 14)
                setPadding(p, p, p, p)
            }
            val top = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val name = Ui.text(this, task.name, 14f, 0xFF191919.toInt(), bold = true).apply {
                maxLines = 1
                ellipsize = android.text.TextUtils.TruncateAt.END
            }
            top.addView(name, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            val (stateText, color) = when (task.state) {
                "done" -> "已完成" to 0xFF5F7A55.toInt()
                "failed" -> "失败" to 0xFFC26A6A.toInt()
                "importing" -> "导入中 ${task.progress}%" to 0xFF0C7FD9.toInt()
                "skipped" -> "已跳过" to 0xFF9A7A43.toInt()
                "conflict" -> "重复待处理" to 0xFF9A7A43.toInt()
                else -> "等待中" to 0xFF78787A.toInt()
            }
            top.addView(Ui.text(this, stateText, 12f, color, bold = true))
            row.addView(top)
            val sub = buildString {
                append(fmt.format(Date(task.createdAt)))
                if (task.format.isNotBlank()) append(" · ${task.format.uppercase()}")
                if (task.state == "failed" && task.error.isNotBlank()) append(" · ${task.error}")
            }
            row.addView(Ui.text(this, sub, 12f, 0xFF78787A.toInt()).apply {
                setPadding(0, Ui.dp(this@ImportCenterActivity, 4), 0, 0)
            })
            if (task.state == "failed" && task.uri.isNotBlank()) {
                val retry = Ui.text(this, "点击重试导入", 12f, 0xFF0C7FD9.toInt(), bold = true).apply {
                    setPadding(0, Ui.dp(this@ImportCenterActivity, 6), 0, 0)
                }
                row.addView(retry)
                row.setOnClickListener {
                    runCatching { ImportFlow.handle(this, content, Uri.parse(task.uri)) {} }
                }
            }
            taskContainer.addView(row)
        }
    }

    private fun menuRow(iconRes: Int, title: String, sub: String, onClick: () -> Unit): View {
        val a = android.util.TypedValue()
        theme.resolveAttribute(android.R.attr.selectableItemBackground, a, true)
        val ripple = ContextCompat.getDrawable(this@ImportCenterActivity, a.resourceId)
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            val p = Ui.dp(this@ImportCenterActivity, 14)
            setPadding(p, p, p, p)
            isClickable = true
            isFocusable = true
            setOnClickListener { onClick() }
            background = ripple
        }
        row.addView(ImageView(this).apply {
            setImageResource(iconRes)
            setColorFilter(0xFF4A6C87.toInt())
            layoutParams = LinearLayout.LayoutParams(Ui.dp(this@ImportCenterActivity, 22), Ui.dp(this@ImportCenterActivity, 22))
        })
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = Ui.dp(this@ImportCenterActivity, 12)
            }
        }
        col.addView(Ui.text(this, title, 15f, 0xFF191919.toInt(), bold = true))
        col.addView(Ui.text(this, sub, 12f, 0xFF78787A.toInt()).apply {
            setPadding(0, Ui.dp(this@ImportCenterActivity, 2), 0, 0)
        })
        row.addView(col)
        row.addView(ImageView(this).apply {
            setImageResource(R.drawable.ic_chevron_right)
            setColorFilter(0xFF9A968E.toInt())
            layoutParams = LinearLayout.LayoutParams(Ui.dp(this@ImportCenterActivity, 18), Ui.dp(this@ImportCenterActivity, 18))
        })
        return row
    }

    private fun divider(): View = View(this).apply {
        layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this@ImportCenterActivity, 8))
    }

    companion object {
        fun start(ctx: Context) {
            ctx.startActivity(Intent(ctx, ImportCenterActivity::class.java))
        }
    }
}
