package com.onebook.reader.source

import android.content.Context
import android.content.Intent
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.text.Editable
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.lifecycle.lifecycleScope
import com.google.android.material.button.MaterialButton
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.ui.common.Ui
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/**
 * 书源编辑（设计 §3.2 / 页面 06-08）：
 * 表单式编辑基础信息与规则 + 原始 JSON 兜底 + 字段级校验 + 三段测试（搜索 → 目录 → 正文）。
 */
class SourceEditActivity : AppCompatActivity() {

    private val app by lazy { application as App }
    private lateinit var content: LinearLayout
    private lateinit var testContainer: LinearLayout

    private var sourceId: String? = null
    private var existingEntity: com.onebook.reader.data.BookSourceEntity? = null
    private var baseSource: BookSource? = null
    private var rawLoaded: String = ""

    private lateinit var etName: EditText
    private lateinit var etGroup: EditText
    private lateinit var etUrl: EditText
    private lateinit var etHeader: EditText
    private lateinit var etKeyword: EditText
    private lateinit var cbEnabled: CheckBox
    private lateinit var etSearchUrl: EditText
    private lateinit var etBookList: EditText
    private lateinit var etBookName: EditText
    private lateinit var etBookAuthor: EditText
    private lateinit var etBookUrl: EditText
    private lateinit var etTocList: EditText
    private lateinit var etTocName: EditText
    private lateinit var etTocUrl: EditText
    private lateinit var etNextToc: EditText
    private lateinit var etContent: EditText
    private lateinit var etNextContent: EditText
    private lateinit var etReplace: EditText
    private lateinit var etRaw: EditText

    private var rawDirty = false
    private var testing = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_source_edit)
        sourceId = intent.getStringExtra(EXTRA_SOURCE_ID)
        val initialJson = intent.getStringExtra(EXTRA_INITIAL_JSON)
        val autoTest = intent.getBooleanExtra(EXTRA_AUTO_TEST, false)

        content = findViewById(R.id.content)
        findViewById<View>(R.id.btn_back).setOnClickListener { finish() }
        val tvTitle = findViewById<TextView>(R.id.tv_title)
        tvTitle.text = if (sourceId == null) "新建书源" else "编辑书源"
        val tvAction = findViewById<TextView>(R.id.tv_action)
        tvAction.visibility = View.VISIBLE
        tvAction.text = "保存"
        tvAction.setOnClickListener { save(closeAfter = true) }

        buildForm(initialJson)

        if (autoTest) content.post { runTest() }
    }

    private fun buildForm(initialJson: String?) {
        val seq = lifecycleScope.launch {
            val entity = sourceId?.let { withContext(Dispatchers.IO) { app.db.bookSourceDao().getById(it) } }
            existingEntity = entity
            val parsed: BookSource? = when {
                entity != null -> BookSource.fromEntity(entity)
                !initialJson.isNullOrBlank() -> runCatching { BookSource.parse(initialJson) }.getOrNull()
                else -> null
            }
            baseSource = parsed
            renderForm(parsed)
        }
        // 立即渲染空表单，数据到达后填充（本地查询极快）
        seq.start()
    }

    private fun renderForm(s: BookSource?) {
        val ctx = this
        val base = s ?: BookSource(url = "", name = "")
        val storedRaw = existingEntity?.json ?: s?.toJson()?.toString(2) ?: base.toJson().toString(2)
        rawLoaded = storedRaw

        content.removeAllViews()
        content.addView(Ui.sectionLabel(ctx, "基础信息"))
        etName = Ui.addField(content, ctx, "书源名称 *", base.name, "例如：示例站点")
        etGroup = Ui.addField(content, ctx, "分组", base.group, "例如：小说 / 出版")
        etUrl = Ui.addField(content, ctx, "书源 URL *", base.url, "https://example.com", mono = true)
        etHeader = Ui.addField(content, ctx, "请求头（JSON，可选）", base.header, "{\"User-Agent\":\"...\"}", mono = true, multiline = true)
        cbEnabled = CheckBox(ctx).apply {
            text = "启用该源（参与多源并发搜索）"
            textSize = 13f
            setTextColor(0xFF5C5A55.toInt())
            isChecked = base.enabled
            setPadding(0, Ui.dp(ctx, 10), 0, 0)
        }
        content.addView(cbEnabled)

        content.addView(Ui.sectionLabel(ctx, "搜索规则 ruleSearch"))
        etKeyword = Ui.addField(content, ctx, "测试关键词", "的", "用于三段测试")
        etSearchUrl = Ui.addField(content, ctx, "搜索 URL（支持 {{key}} / {{page}}）", base.searchUrl, "https://example.com/search?q={{key}}", mono = true)
        etBookList = Ui.addField(content, ctx, "书籍列表 bookList", base.ruleSearch.bookList, "css:.result-item", mono = true)
        etBookName = Ui.addField(content, ctx, "书名 name", base.ruleSearch.name, "css:.title@text", mono = true)
        etBookAuthor = Ui.addField(content, ctx, "作者 author", base.ruleSearch.author, "css:.author@text", mono = true)
        etBookUrl = Ui.addField(content, ctx, "书籍链接 bookUrl", base.ruleSearch.bookUrl, "css:a@href", mono = true)

        content.addView(Ui.sectionLabel(ctx, "目录规则 ruleToc"))
        etTocList = Ui.addField(content, ctx, "章节列表 chapterList", base.ruleToc.chapterList, "css:#list dd a", mono = true)
        etTocName = Ui.addField(content, ctx, "章节名 chapterName", base.ruleToc.chapterName, "text", mono = true)
        etTocUrl = Ui.addField(content, ctx, "章节链接 chapterUrl", base.ruleToc.chapterUrl, "href", mono = true)
        etNextToc = Ui.addField(content, ctx, "下一页目录 nextTocUrl（可选）", base.ruleToc.nextTocUrl, "css:.next@href", mono = true)

        content.addView(Ui.sectionLabel(ctx, "正文规则 ruleContent"))
        etContent = Ui.addField(content, ctx, "正文 content", base.ruleContent.content, "css:#content@html", mono = true)
        etNextContent = Ui.addField(content, ctx, "下一页正文 nextContentUrl（可选）", base.ruleContent.nextContentUrl, "css:.next@href", mono = true)
        etReplace = Ui.addField(content, ctx, "净化替换 replaceRegex（可选）", base.ruleContent.replaceRegex, "##广告##", mono = true)

        MaterialButton(ctx).apply {
            text = "运行三段测试（搜索 → 目录 → 正文）"
            textSize = 14f
            isAllCaps = false
            cornerRadius = Ui.dp(ctx, 12)
            setBackgroundColor(0xFFE7F1FA.toInt())
            setTextColor(0xFF0C7FD9.toInt())
            setOnClickListener { runTest() }
            val lp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(ctx, 44))
            lp.topMargin = Ui.dp(ctx, 18)
            content.addView(this, lp)
        }

        testContainer = LinearLayout(ctx).apply { orientation = LinearLayout.VERTICAL }
        content.addView(testContainer)

        MaterialButton(ctx).apply {
            text = "保存书源"
            textSize = 14f
            isAllCaps = false
            cornerRadius = Ui.dp(ctx, 12)
            setBackgroundColor(0xFF0C7FD9.toInt())
            setTextColor(0xFFFFFFFF.toInt())
            setOnClickListener { save(closeAfter = true) }
        }.also { btn ->
            val lp = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(ctx, 46))
            lp.topMargin = Ui.dp(ctx, 22)
            content.addView(btn, lp)
        }

        // 原始 JSON 收起到末尾：超大书源（100KB+）直接展开会让页面极长、滚动困难且卡顿
        content.addView(Ui.sectionLabel(ctx, "高级：原始 JSON"))
        val rawToggle = MaterialButton(ctx).apply {
            text = "展开原始 JSON 编辑"
            textSize = 13f
            isAllCaps = false
            cornerRadius = Ui.dp(ctx, 10)
            setBackgroundColor(0xFFF2F1ED.toInt())
            setTextColor(0xFF5C5A55.toInt())
        }
        content.addView(rawToggle, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(ctx, 40)))
        val rawBox = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
        }
        content.addView(rawBox)
        rawToggle.setOnClickListener {
            val show = rawBox.visibility != View.VISIBLE
            rawBox.visibility = if (show) View.VISIBLE else View.GONE
            rawToggle.text = if (show) "收起原始 JSON" else "展开原始 JSON 编辑"
        }
        rawBox.addView(Ui.text(ctx, "可直接编辑完整书源 JSON；修改后保存将优先使用这里的 JSON。", 11f, 0xFF9A968E.toInt()))
        etRaw = Ui.addField(rawBox, ctx, "", storedRaw, mono = true, multiline = true).apply {
            minLines = 8
            textSize = 12f
            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    if (s != null && s.toString() != rawLoaded) rawDirty = true
                }
            })
        }

        val foot = Ui.text(ctx, "规则语法：css: / @css: / json: / @json: / $ / regex: / ##替换## / @js: / {{key}} {{page}}；兼容开源阅读常用语法与 JS 沙箱（单次上限 3s，支持 java.ajax 与 org.jsoup 解析）。", 11f, 0xFF9A968E.toInt())
        foot.setLineSpacing(0f, 1.15f)
        foot.setPadding(0, Ui.dp(ctx, 12), 0, 0)
        content.addView(foot)
    }

    private fun buildFromForm(): BookSource {
        if (rawDirty) {
            return BookSource.parse(etRaw.text.toString().trim())
        }
        val root = (baseSource?.toJson() ?: JSONObject()).apply {
            put("bookSourceName", etName.text.toString().trim())
            put("bookSourceGroup", etGroup.text.toString().trim())
            put("bookSourceUrl", etUrl.text.toString().trim())
            put("header", etHeader.text.toString().trim())
            put("enabled", cbEnabled.isChecked)
            put("searchUrl", etSearchUrl.text.toString().trim())
            put("ruleSearch", (optJSONObject("ruleSearch") ?: JSONObject()).apply {
                put("bookList", etBookList.text.toString().trim())
                put("name", etBookName.text.toString().trim())
                put("author", etBookAuthor.text.toString().trim())
                put("bookUrl", etBookUrl.text.toString().trim())
            })
            put("ruleToc", (optJSONObject("ruleToc") ?: JSONObject()).apply {
                put("chapterList", etTocList.text.toString().trim())
                put("chapterName", etTocName.text.toString().trim())
                put("chapterUrl", etTocUrl.text.toString().trim())
                put("nextTocUrl", etNextToc.text.toString().trim())
            })
            put("ruleContent", (optJSONObject("ruleContent") ?: JSONObject()).apply {
                put("content", etContent.text.toString().trim())
                put("nextContentUrl", etNextContent.text.toString().trim())
                put("replaceRegex", etReplace.text.toString().trim())
            })
        }
        if (root.optString("bookSourceUrl").isBlank()) root.put("bookSourceUrl", etUrl.text.toString().trim())
        return BookSource.parse(root.toString())
    }

    private fun runTest() {
        if (testing) return
        val source = runCatching { buildFromForm() }.getOrElse {
            showError("无法测试", listOf(it.message ?: "规则解析失败"))
            return
        }
        val keyword = etKeyword.text.toString().trim().ifBlank { "的" }
        testing = true
        testContainer.removeAllViews()
        testContainer.addView(Ui.text(this, "正在测试…", 13f, 0xFF78787A.toInt()).apply {
            setPadding(0, Ui.dp(this@SourceEditActivity, 12), 0, 0)
        })
        lifecycleScope.launch {
            val stages = withContext(Dispatchers.IO) {
                runCatching { SourceTester(app.sourceRepo).runAll(source, keyword) }
                    .getOrElse { listOf(TestStage("error", "测试异常", false, 0, error = it.message ?: "未知错误")) }
            }
            testing = false
            renderStages(stages)
            content.postDelayed({ scrollToResults() }, 120)
            // 三段测试结果同步回书源健康度，书源页状态随之更新
            withContext(Dispatchers.IO) {
                val searchStage = stages.firstOrNull { it.key == "search" || it.key == "error" }
                runCatching {
                    SourceHealth.record(
                        app.db,
                        source.url,
                        searchStage?.ok == true,
                        stages.firstOrNull()?.ms ?: 0L,
                    )
                }
            }
        }
    }

    private fun scrollToResults() {
        val sc = findViewById<android.widget.ScrollView>(R.id.scroll) ?: return
        val top = testContainer.top - Ui.dp(this, 12)
        sc.smoothScrollTo(0, top.coerceAtLeast(0))
    }

    private fun renderStages(stages: List<TestStage>) {
        testContainer.removeAllViews()
        testContainer.addView(Ui.sectionLabel(this, "测试结果"))
        for (st in stages) {
            val card = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                val p = Ui.dp(this@SourceEditActivity, 12)
                setPadding(p, p, p, p)
                background = GradientDrawable().apply {
                    setColor(0xFFFFFFFF.toInt())
                    cornerRadius = Ui.dp(this@SourceEditActivity, 12).toFloat()
                }
                layoutParams = LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
                ).apply { bottomMargin = Ui.dp(this@SourceEditActivity, 8) }
            }
            val head = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val dot = TextView(this).apply {
                text = if (st.ok) "通过" else "失败"
                textSize = 10f
                setTextColor(if (st.ok) 0xFF5F7A55.toInt() else 0xFFC26A6A.toInt())
                background = GradientDrawable().apply {
                    setColor(if (st.ok) 0xFFEAF2E8.toInt() else 0xFFF7EAE8.toInt())
                    cornerRadius = Ui.dp(this@SourceEditActivity, 6).toFloat()
                }
                setPadding(Ui.dp(this@SourceEditActivity, 6), Ui.dp(this@SourceEditActivity, 2), Ui.dp(this@SourceEditActivity, 6), Ui.dp(this@SourceEditActivity, 2))
            }
            head.addView(dot)
            head.addView(Ui.text(this, "  ${st.title}", 14f, 0xFF191919.toInt(), bold = true).apply {
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
            })
            head.addView(Ui.text(this, "${st.ms}ms${if (st.hits > 0) " · ${st.hits} 条" else ""}", 12f, 0xFF78787A.toInt()))
            card.addView(head)
            val body = if (st.ok) st.snippet else st.error
            if (body.isNotBlank()) {
                card.addView(Ui.text(this, body, 12f, 0xFF5C5A55.toInt()).apply {
                    setPadding(0, Ui.dp(this@SourceEditActivity, 6), 0, 0)
                    maxLines = 6
                    ellipsize = android.text.TextUtils.TruncateAt.END
                })
            }
            testContainer.addView(card)
        }
    }

    private fun save(closeAfter: Boolean): Boolean {
        val source = runCatching { buildFromForm() }.getOrElse {
            showError("书源格式错误", listOf(it.message ?: "JSON 解析失败"))
            return false
        }
        val issues = SourceValidator.validate(source)
        val fatal = issues.filter { it.fatal }
        if (fatal.isNotEmpty()) {
            showError("校验未通过", fatal.map { "${it.field}：${it.message}" })
            return false
        }
        val entity = existingEntity?.let {
            source.toEntity(it.successRate, it.p75Ms, it.health, it.lastCheckAt)
        } ?: source.toEntity()
        lifecycleScope.launch {
            withContext(Dispatchers.IO) { app.db.bookSourceDao().insert(entity) }
            Ui.snack(content, "已保存书源「${source.name}」")
            if (closeAfter) {
                content.postDelayed({ finish() }, 350)
            }
        }
        return true
    }

    private fun showError(title: String, messages: List<String>) {
        MaterialAlertDialogBuilder(this)
            .setTitle(title)
            .setMessage(messages.joinToString("\n"))
            .setPositiveButton("知道了", null)
            .show()
    }

    companion object {
        private const val EXTRA_SOURCE_ID = "sourceId"
        private const val EXTRA_INITIAL_JSON = "initialJson"
        private const val EXTRA_AUTO_TEST = "autoTest"

        fun start(ctx: Context, sourceId: String? = null, initialJson: String? = null, autoTest: Boolean = false) {
            ctx.startActivity(Intent(ctx, SourceEditActivity::class.java).apply {
                putExtra(EXTRA_SOURCE_ID, sourceId)
                putExtra(EXTRA_INITIAL_JSON, initialJson)
                putExtra(EXTRA_AUTO_TEST, autoTest)
            })
        }
    }
}
