package com.onebook.reader.ui.plugin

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
import androidx.lifecycle.lifecycleScope
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.materialswitch.MaterialSwitch
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.plugin.PluginManager
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * 插件中心：内置插件（有声朗读引擎 / 书源 / 离线下载 / 本地导入 / 数据备份）启停，
 * 以及导入 / 卸载扩展书源插件包。
 */
class PluginCenterActivity : AppCompatActivity() {

    private val app by lazy { application as App }
    private lateinit var content: LinearLayout

    private val pickPlugin = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) installPlugin(uri)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_plugin_center)
        content = findViewById(R.id.content)
        findViewById<View>(R.id.btn_back).setOnClickListener { finish() }
        findViewById<TextView>(R.id.tv_title).text = "插件"
        findViewById<TextView>(R.id.tv_action).apply {
            visibility = View.VISIBLE
            text = "导入插件"
            setOnClickListener {
                runCatching {
                    pickPlugin.launch(arrayOf("application/json", "text/plain", "application/octet-stream", "*/*"))
                }.onFailure { Ui.snack(content, "无法打开文件选择器") }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        render()
    }

    private fun render() {
        content.removeAllViews()

        content.addView(Ui.text(
            this,
            "功能按插件启用或停用，停用后对应入口隐藏或不可用。\n扩展插件：右上角「导入插件」选择 JSON 书源插件包（type=book_source，sources 为书源数组）。",
            12f, 0xFF4A6C87.toInt()
        ).apply {
            background = resources.getDrawable(R.drawable.bg_brand_tint, null)
            val p = Ui.dp(this@PluginCenterActivity, 12)
            setPadding(p, p, p, p)
            setLineSpacing(0f, 1.3f)
        })

        val builtins = app.plugins.builtIns()
        content.addView(Ui.sectionLabel(this, "内置插件（${builtins.count { app.plugins.isEnabled(it.id) }}/${builtins.size} 已启用）"))
        builtins.forEach { p ->
            content.addView(pluginCard(
                p = p,
                enabled = app.plugins.isEnabled(p.id),
                onToggle = { checked -> togglePlugin(p, checked) },
            ))
        }

        val ext = app.plugins.externals()
        content.addView(Ui.sectionLabel(this, "扩展插件（${ext.size}）"))
        if (ext.isEmpty()) {
            content.addView(Ui.text(
                this,
                "暂无扩展插件。点右上角「导入插件」添加书源插件包：\n" +
                    "{ \"id\": \"my-pack\", \"name\": \"我的书源插件\", \"version\": \"1.0.0\", \"type\": \"book_source\", \"sources\": [ …书源 JSON… ] }",
                12f, 0xFF78787A.toInt()
            ).apply {
                background = resources.getDrawable(R.drawable.bg_card, null)
                val p = Ui.dp(this@PluginCenterActivity, 14)
                setPadding(p, p, p, p)
                setLineSpacing(0f, 1.3f)
            })
        } else {
            ext.forEach { p ->
                content.addView(pluginCard(
                    p = p,
                    enabled = app.plugins.isEnabled(p.id),
                    onToggle = { checked -> togglePlugin(p, checked) },
                    onUninstall = { confirmUninstall(p) },
                ))
            }
        }
    }

    private fun togglePlugin(p: PluginManager.PluginInfo, enabled: Boolean) {
        lifecycleScope.launch {
            app.plugins.setEnabled(p.id, enabled)
            Ui.snack(content, if (enabled) "已启用「${p.name}」" else "已停用「${p.name}」")
            render()
        }
    }

    private fun confirmUninstall(p: PluginManager.PluginInfo) {
        MaterialAlertDialogBuilder(this)
            .setTitle("卸载「${p.name}」？")
            .setMessage("将同时删除该插件包含的 ${p.sourceIds.size} 个书源，已加入书架的书源书籍可能无法继续加载未缓存章节。")
            .setPositiveButton("卸载") { _, _ ->
                lifecycleScope.launch {
                    app.plugins.uninstallExternal(p.id)
                    Ui.snack(content, "已卸载「${p.name}」")
                    render()
                }
            }
            .setNegativeButton("取消", null)
            .show()
    }

    private fun installPlugin(uri: Uri) {
        lifecycleScope.launch {
            Ui.snack(content, "正在安装插件…")
            val r = withContext(Dispatchers.IO) {
                runCatching {
                    val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: error("无法读取插件文件")
                    app.plugins.installExternal(app.sourceImporter.decodeRawBytes(bytes))
                }.getOrElse { PluginManager.InstallResult(false, message = it.message ?: "读取插件失败") }
            }
            MaterialAlertDialogBuilder(this@PluginCenterActivity)
                .setTitle(if (r.ok) "插件已安装" else "安装失败")
                .setMessage(if (r.ok) "「${r.pluginName}」\n${r.message}" else r.message)
                .setPositiveButton("好的", null)
                .show()
            if (r.ok) render()
        }
    }

    private fun pluginCard(
        p: PluginManager.PluginInfo,
        enabled: Boolean,
        onToggle: (Boolean) -> Unit,
        onUninstall: (() -> Unit)? = null,
    ): View {
        val ctx = this
        val p14 = Ui.dp(ctx, 14)
        val card = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundResource(R.drawable.bg_card)
            setPadding(p14, p14, p14, p14)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply { bottomMargin = Ui.dp(ctx, 10) }
        }
        val top = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        top.addView(ImageView(ctx).apply {
            setImageResource(p.iconRes)
            setColorFilter(0xFF4A6C87.toInt())
            layoutParams = LinearLayout.LayoutParams(Ui.dp(ctx, 24), Ui.dp(ctx, 24))
        })
        val col = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = Ui.dp(ctx, 12)
                marginEnd = Ui.dp(ctx, 8)
            }
        }
        col.addView(Ui.text(ctx, "${p.name}  v${p.version}", 15f, 0xFF191919.toInt(), bold = true))
        col.addView(Ui.text(ctx, p.description, 12f, 0xFF78787A.toInt()).apply {
            setPadding(0, Ui.dp(ctx, 3), 0, 0)
            setLineSpacing(0f, 1.2f)
        })
        top.addView(col)
        val sw = MaterialSwitch(ctx).apply {
            isChecked = enabled
            setOnCheckedChangeListener { _, checked -> onToggle(checked) }
        }
        top.addView(sw)
        card.addView(top)

        if (onUninstall != null) {
            val row = LinearLayout(ctx).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(0, Ui.dp(ctx, 10), 0, 0)
            }
            row.addView(Ui.text(ctx, "含 ${p.sourceIds.size} 个书源", 12f, 0xFF78787A.toInt()).apply {
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            })
            row.addView(Ui.text(ctx, "卸载插件", 12f, 0xFFC26A6A.toInt(), bold = true).apply {
                setPadding(Ui.dp(ctx, 10), Ui.dp(ctx, 4), 0, Ui.dp(ctx, 4))
                isClickable = true
                setOnClickListener { onUninstall() }
            })
            card.addView(row)
        }
        return card
    }
}
