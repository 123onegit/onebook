package com.onebook.reader.tts

import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.RadioButton
import android.widget.RadioGroup
import android.widget.SeekBar
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.materialswitch.MaterialSwitch
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.data.Prefs
import com.onebook.reader.ui.common.Ui

/**
 * 朗读引擎设置（设计 §9 / 页面 17-19）：
 * A 系统离线 TTS（保底）/ B 自建 / C BYOK 云；情绪强度、语速、旁白对白差、
 * 预取、自动翻页、永不出端总开关，以及首次启用 B/C 档的「内容外发告知」。
 */
class TtsSettingsActivity : AppCompatActivity() {

    private val app by lazy { application as App }
    private val prefs by lazy { app.prefs }
    private lateinit var content: LinearLayout
    private lateinit var tvEffective: TextView
    private lateinit var radioGroup: RadioGroup
    private lateinit var swOutbound: MaterialSwitch
    private var binding = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_tts_settings)
        content = findViewById(R.id.content)
        findViewById<android.view.View>(R.id.btn_back).setOnClickListener { finish() }
        findViewById<TextView>(R.id.tv_title).text = "朗读引擎"
        build()
    }

    private fun build() {
        // ----- 当前生效 -----
        tvEffective = Ui.text(this, "", 12f, 0xFF4A6C87.toInt()).apply {
            background = resources.getDrawable(R.drawable.bg_brand_tint, null)
            val p = Ui.dp(this@TtsSettingsActivity, 10)
            setPadding(p, p, p, p)
            setLineSpacing(0f, 1.2f)
        }
        content.addView(tvEffective)

        // ----- 引擎档位 -----
        content.addView(Ui.sectionLabel(this, "引擎档位"))
        radioGroup = RadioGroup(this).apply { orientation = RadioGroup.VERTICAL }
        val tiers = listOf(
            Triple("A", "A · 系统离线 TTS（默认保底）", "调用系统自带语音引擎，完全离线、零成本；韵律映射为近似实现。"),
            Triple("B", "B · 自建服务", "把章节文本发送到你自己部署的服务，需要填写地址；未就绪时自动回落 A 档并提示。"),
            Triple("C", "C · BYOK 云端合成", "填入你自己的云端合成服务地址与 Key，Key 经 Android Keystore 加密存储。"),
        )
        tiers.forEach { (tier, title, desc) ->
            val col = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(Ui.dp(this@TtsSettingsActivity, 4), Ui.dp(this@TtsSettingsActivity, 2), 0, Ui.dp(this@TtsSettingsActivity, 6))
            }
            val rb = RadioButton(this).apply {
                id = ViewGroup.generateViewId()
                text = title
                textSize = 14f
                setTextColor(0xFF191919.toInt())
                tag = tier
                isChecked = prefs.ttsTier == tier
            }
            col.addView(rb)
            col.addView(Ui.text(this, desc, 12f, 0xFF78787A.toInt()).apply {
                setPadding(Ui.dp(this@TtsSettingsActivity, 32), 0, 0, Ui.dp(this@TtsSettingsActivity, 4))
                setLineSpacing(0f, 1.2f)
            })
            radioGroup.addView(col)
        }
        radioGroup.setOnCheckedChangeListener { group, checkedId ->
            if (binding) return@setOnCheckedChangeListener
            val checked = group.findViewById<RadioButton>(checkedId)
            val tier = checked?.tag as? String ?: "A"
            onTierSelected(tier)
        }
        content.addView(radioGroup)

        // ----- 朗读参数 -----
        content.addView(Ui.sectionLabel(this, "朗读参数（A 档近似韵律）"))
        addSlider("语速（0.25× ~ 3×，步进 0.25×）", 0, Prefs.RATE_STEPS, Prefs.rateToStep(prefs.ttsRate),
            { Ui.formatRate(Prefs.stepToRate(it)) }) { p ->
            app.ttsManager.setRate(Prefs.stepToRate(p))
        }
        addSlider("情绪强度", 0, 100, (prefs.ttsEmotion * 100).toInt().coerceIn(0, 100),
            { "${it}%（0 为平稳朗读）" }) { p ->
            prefs.ttsEmotion = (p / 100f).coerceIn(0f, 1f)
        }
        addSlider("旁白 / 对白语速差", 0, 30, (prefs.ttsNarrDiff * 100).toInt().coerceIn(0, 30),
            { "${"%.2f".format(it * 0.01f)}×" }) { p ->
            prefs.ttsNarrDiff = (p / 100f).coerceIn(0f, 0.3f)
        }

        // ----- 流程开关 -----
        content.addView(Ui.sectionLabel(this, "听读流程"))
        addSwitch("自动翻页（读完当前页自动翻页并继续读）", prefs.ttsAutoPage) { prefs.ttsAutoPage = it }
        addSwitch("预取下一章（Wi-Fi / 流量充足时提前缓存）", prefs.ttsPrefetch) { prefs.ttsPrefetch = it }
        swOutbound = addSwitch("允许内容外发（永不出端总开关，默认关闭）", prefs.ttsOutbound) { on ->
            prefs.ttsOutbound = on
            refreshEffective()
        }

        // ----- B/C 配置 -----
        content.addView(Ui.sectionLabel(this, "B / C 档服务配置"))
        val etEndpoint = Ui.addField(content, this, "服务地址（Endpoint）", prefs.ttsEndpoint, "https://your-tts.example.com/synthesize", mono = true)
        val etVoice = Ui.addField(content, this, "音色 Voice（可选）", prefs.ttsVoice, "例如：zh-CN-female-warm")
        val etKey = Ui.addField(content, this, "API Key（BYOK，可选）", "", if (prefs.ttsKey.isNotBlank()) "已保存（Keystore 加密），留空表示不修改" else "仅保存在本机 Keystore，不上报")
        etKey.inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_VARIATION_PASSWORD

        val save = com.google.android.material.button.MaterialButton(this).apply {
            text = "保存 B / C 配置"
            textSize = 14f
            isAllCaps = false
            cornerRadius = Ui.dp(this@TtsSettingsActivity, 12)
            setBackgroundColor(0xFF0C7FD9.toInt())
            setTextColor(0xFFFFFFFF.toInt())
            setOnClickListener {
                prefs.ttsEndpoint = etEndpoint.text.toString().trim()
                prefs.ttsVoice = etVoice.text.toString().trim()
                val key = etKey.text.toString().trim()
                if (key.isNotEmpty()) prefs.ttsKey = key
                etKey.setText("")
                etKey.hint = if (prefs.ttsKey.isNotBlank()) "已保存（Keystore 加密），留空表示不修改" else "仅保存在本机 Keystore，不上报"
                refreshEffective()
                Ui.snack(content, "已保存 B / C 配置")
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this@TtsSettingsActivity, 46)
            ).apply { topMargin = Ui.dp(this@TtsSettingsActivity, 14) }
        }
        content.addView(save)

        val foot = Ui.text(
            this,
            "说明：情绪 → 音高（喜悦 1.06 / 悲伤 0.93 / 愤怒 1.08 / 恐惧 1.06 / 温柔 0.96 / 反讽 0.97 / 悬念 0.94），对白 +0.03；强度钳制 0.75~1.3。\nB / C 档当前为可配置占位：未就绪时自动回落 A 档并在听读面板给出回落提示，不会静默失败。",
            11f, 0xFF9A968E.toInt()
        ).apply {
            setPadding(0, Ui.dp(this@TtsSettingsActivity, 16), 0, 0)
            setLineSpacing(0f, 1.25f)
        }
        content.addView(foot)

        refreshEffective()
    }

    private fun onTierSelected(tier: String) {
        if ((tier == "B" || tier == "C") && !prefs.ttsNoticeShown) {
            MaterialAlertDialogBuilder(this)
                .setTitle("内容外发告知")
                .setMessage("B / C 档会把当前章节的正文文本发送到所选服务进行语音合成。\n\n· 只发送当前朗读的章节正文，不包含账号或设备信息；\n· 服务地址与 Key 由你自行填写，Key 经 Keystore 加密保存在本机；\n· 可随时切回 A 档，A 档完全离线。")
                .setCancelable(false)
                .setPositiveButton("同意并启用") { _, _ ->
                    prefs.ttsNoticeShown = true
                    prefs.ttsOutbound = true
                    prefs.ttsTier = tier
                    binding = true
                    swOutbound.isChecked = true
                    binding = false
                    refreshEffective()
                }
                .setNegativeButton("暂不启用") { _, _ ->
                    prefs.ttsTier = "A"
                    binding = true
                    radioGroup.findViewWithTag<RadioButton>("A")?.isChecked = true
                    binding = false
                    refreshEffective()
                }
                .show()
            return
        }
        prefs.ttsTier = tier
        refreshEffective()
    }

    private fun refreshEffective() {
        val tier = prefs.ttsTier
        val effective = when {
            tier == "B" || tier == "C" -> when {
                !prefs.ttsOutbound -> "当前生效：A · 系统离线 TTS（已回落：永不出端开启）"
                prefs.ttsEndpoint.isBlank() -> "当前生效：A · 系统离线 TTS（已回落：未填写服务地址）"
                else -> "当前生效：A · 系统离线 TTS（已回落：${if (tier == "B") "自建服务" else "云端合成"}暂未就绪）"
            }
            else -> "当前生效：A · 系统离线 TTS（完全离线）"
        }
        tvEffective.text = effective
    }

    private fun addSlider(
        label: String,
        min: Int,
        max: Int,
        initial: Int,
        fmt: (Int) -> String,
        onChange: (Int) -> Unit,
    ) {
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, Ui.dp(this@TtsSettingsActivity, 8), 0, 0)
        }
        val head = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val tvLabel = Ui.text(this, label, 13f, 0xFF191919.toInt())
        val tvValue = Ui.text(this, fmt(initial), 12f, 0xFF0C7FD9.toInt(), bold = true)
        head.addView(tvLabel, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        head.addView(tvValue)
        row.addView(head)
        val seek = SeekBar(this).apply {
            this.max = max - min
            progress = (initial - min).coerceIn(0, this.max)
            progressTintList = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
            thumbTintList = android.content.res.ColorStateList.valueOf(0xFF0C7FD9.toInt())
            setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                override fun onProgressChanged(sb: SeekBar?, p: Int, fromUser: Boolean) {
                    val v = p + min
                    tvValue.text = fmt(v)
                    if (fromUser) onChange(v)
                }
                override fun onStartTrackingTouch(sb: SeekBar?) {}
                override fun onStopTrackingTouch(sb: SeekBar?) {}
            })
        }
        row.addView(seek)
        content.addView(row)
    }

    private fun addSwitch(label: String, initial: Boolean, onChange: (Boolean) -> Unit): MaterialSwitch {
        val sw = MaterialSwitch(this).apply {
            text = label
            textSize = 13f
            setTextColor(0xFF191919.toInt())
            isChecked = initial
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, Ui.dp(this@TtsSettingsActivity, 10), 0, 0)
            setOnCheckedChangeListener { _, checked -> if (!binding) onChange(checked) }
        }
        content.addView(sw)
        return sw
    }
}
