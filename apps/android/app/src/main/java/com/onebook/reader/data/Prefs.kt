package com.onebook.reader.data

import android.content.Context
import com.onebook.reader.reader.ReaderTheme

/**
 * KV 设置存储（对齐设计 §6.1 kv 表；SharedPreferences 实现）。
 * 持有排版配置、书架偏好、听读配置与全局开关；排版配置变更即换 configHash。
 */
class Prefs(context: Context) {
    private val appContext = context.applicationContext
    private val sp = appContext.getSharedPreferences("onebook_prefs", Context.MODE_PRIVATE)
    private val secure = SecureStore(appContext)

    init {
        // 默认字号由 16 调整为 22：旧安装若把旧默认值 16 持久化过，一次性升级到 22
        if (!sp.getBoolean("font_default_22_migrated", false)) {
            val e = sp.edit().putBoolean("font_default_22_migrated", true)
            if (sp.getInt(KEY_FONT_SIZE, 22) == 16) e.putInt(KEY_FONT_SIZE, 22)
            e.apply()
        }
        // 默认翻页方式改为「上下滚动」（对标微信读书连续滚动瀑布流）：旧的 cover 一次性迁移
        if (!sp.getBoolean("default_scroll_migrated", false)) {
            val e = sp.edit().putBoolean("default_scroll_migrated", true)
            if ((sp.getString(KEY_PAGE_MODE, PageModeCover) ?: PageModeCover) == PageModeCover) {
                e.putString(KEY_PAGE_MODE, PageModeScroll)
            }
            e.apply()
        }
        // 0.2.2 再次兜底：默认阅读翻页方式统一为「上下滚动」
        if (!sp.getBoolean("default_scroll_migrated_v2", false)) {
            val e = sp.edit().putBoolean("default_scroll_migrated_v2", true)
            if (sp.getString(KEY_PAGE_MODE, PageModeScroll) == PageModeCover) {
                e.putString(KEY_PAGE_MODE, PageModeScroll)
            }
            e.apply()
        }
        // 0.3.9 自动阅读速度由「慢/标准/快」档位改为 0.25~3.0 倍率（步进 0.25）
        if (!sp.getBoolean("auto_read_rate_migrated", false)) {
            val e = sp.edit().putBoolean("auto_read_rate_migrated", true)
            if (!sp.contains(KEY_AUTO_READ_RATE)) {
                val rate = when (sp.getString("auto_read_speed", "normal")) {
                    "slow" -> 0.75f
                    "fast" -> 1.75f
                    else -> 1.0f
                }
                e.putFloat(KEY_AUTO_READ_RATE, rate)
            }
            e.apply()
        }
    }

    // ---------- 合规 ----------
    var complianceAgreed: Boolean
        get() = sp.getBoolean(KEY_COMPLIANCE, false)
        set(v) = sp.edit().putBoolean(KEY_COMPLIANCE, v).apply()

    // ---------- 阅读排版 ----------
    var fontSizeSp: Int
        get() = sp.getInt(KEY_FONT_SIZE, 22)
        set(v) = sp.edit().putInt(KEY_FONT_SIZE, v).apply()

    var lineSpacing: Float
        get() = sp.getFloat(KEY_LINE_SPACING, 1.8f)
        set(v) = sp.edit().putFloat(KEY_LINE_SPACING, v).apply()

    var paraSpacing: Float
        get() = sp.getFloat(KEY_PARA_SPACING, 0.6f)
        set(v) = sp.edit().putFloat(KEY_PARA_SPACING, v).apply()

    var marginDp: Int
        get() = sp.getInt(KEY_MARGIN, 24)
        set(v) = sp.edit().putInt(KEY_MARGIN, v).apply()

    var theme: String
        get() = sp.getString(KEY_THEME, ReaderTheme.WHITE.name) ?: ReaderTheme.WHITE.name
        set(v) = sp.edit().putString(KEY_THEME, v).apply()

    var pageMode: String
        get() = sp.getString(KEY_PAGE_MODE, PageModeScroll) ?: PageModeScroll
        set(v) = sp.edit().putString(KEY_PAGE_MODE, v).apply()

    // ---------- 书架偏好 ----------
    var shelfMode: String                     // grid | list
        get() = sp.getString("shelf_mode", "grid") ?: "grid"
        set(v) = sp.edit().putString("shelf_mode", v).apply()

    var shelfSort: String                     // recent | added | title | words
        get() = sp.getString("shelf_sort", "recent") ?: "recent"
        set(v) = sp.edit().putString("shelf_sort", v).apply()

    var shelfFilter: String                   // all | local | source
        get() = sp.getString("shelf_filter", "all") ?: "all"
        set(v) = sp.edit().putString("shelf_filter", v).apply()

    // ---------- 听读（§9） ----------
    /** 引擎档位：A 系统离线保底 / B 自建 / C BYOK 云 */
    var ttsTier: String
        get() = sp.getString("tts_tier", "A") ?: "A"
        set(v) = sp.edit().putString("tts_tier", v).apply()

    var ttsRate: Float                        // 语速倍率 0.25 ~ 3.0（步进 0.25）
        get() = sp.getFloat("tts_rate", 1.0f).coerceIn(RATE_MIN, RATE_MAX)
        set(v) = sp.edit().putFloat("tts_rate", v.coerceIn(RATE_MIN, RATE_MAX)).apply()

    var ttsEmotion: Float                     // 情绪强度 0 ~ 1，默认 0.35
        get() = sp.getFloat("tts_emotion", 0.35f)
        set(v) = sp.edit().putFloat("tts_emotion", v).apply()

    var ttsNarrDiff: Float                    // 旁白/对白语速差 0 ~ 0.3
        get() = sp.getFloat("tts_narr_diff", 0.08f)
        set(v) = sp.edit().putFloat("tts_narr_diff", v).apply()

    var ttsPrefetch: Boolean
        get() = sp.getBoolean("tts_prefetch", true)
        set(v) = sp.edit().putBoolean("tts_prefetch", v).apply()

    /** 网络外发总开关：默认关闭（永不出端） */
    var ttsOutbound: Boolean
        get() = sp.getBoolean("tts_outbound", false)
        set(v) = sp.edit().putBoolean("tts_outbound", v).apply()

    var ttsNoticeShown: Boolean
        get() = sp.getBoolean("tts_notice_shown", false)
        set(v) = sp.edit().putBoolean("tts_notice_shown", v).apply()

    var ttsAutoPage: Boolean
        get() = sp.getBoolean("tts_auto_page", true)
        set(v) = sp.edit().putBoolean("tts_auto_page", v).apply()

    var ttsEndpoint: String
        get() = sp.getString("tts_endpoint", "") ?: ""
        set(v) = sp.edit().putString("tts_endpoint", v).apply()

    var ttsVoice: String
        get() = sp.getString("tts_voice", "") ?: ""
        set(v) = sp.edit().putString("tts_voice", v).apply()

    /** BYOK Key 经 Android Keystore 加密后落盘，不外传、不遥测 */
    var ttsKey: String
        get() = secure.get("tts_key")
        set(v) = secure.put("tts_key", v)

    // ---------- 阅读辅助 ----------
    /** 标注/划线显隐（关闭后正文不画叠加层） */
    var showAnnotations: Boolean
        get() = sp.getBoolean("show_annotations", true)
        set(v) = sp.edit().putBoolean("show_annotations", v).apply()

    /** 自动阅读：按页自动翻页 */
    var autoRead: Boolean
        get() = sp.getBoolean("auto_read", false)
        set(v) = sp.edit().putBoolean("auto_read", v).apply()

    /** 左手模式：点击左侧翻下一页（微信读书「点击左侧翻到下一页」） */
    var tapLeftForward: Boolean
        get() = sp.getBoolean("tap_left_forward", false)
        set(v) = sp.edit().putBoolean("tap_left_forward", v).apply()

    /** 自动阅读速度倍率 0.25 ~ 3.0（步进 0.25；1.0 为基线，约 6 秒滚动一段） */
    var autoReadRate: Float
        get() = sp.getFloat(KEY_AUTO_READ_RATE, 1.0f).coerceIn(RATE_MIN, RATE_MAX)
        set(v) = sp.edit().putFloat(KEY_AUTO_READ_RATE, v.coerceIn(RATE_MIN, RATE_MAX)).apply()

    /** 阅读亮度 0~100（窗口亮度覆盖，不改系统全局亮度） */
    var brightness: Int
        get() = sp.getInt("reader_brightness", 100)
        set(v) = sp.edit().putInt("reader_brightness", v.coerceIn(0, 100)).apply()

    // ---------- 数据 ----------
    var lastBackupAt: Long
        get() = sp.getLong("last_backup_at", 0L)
        set(v) = sp.edit().putLong("last_backup_at", v).apply()

    fun snapshot(): Map<String, Any> = mapOf(
        "fontSizeSp" to fontSizeSp,
        "lineSpacing" to lineSpacing,
        "paraSpacing" to paraSpacing,
        "marginDp" to marginDp,
        "theme" to theme,
        "pageMode" to pageMode,
        "shelfMode" to shelfMode,
        "shelfSort" to shelfSort,
        "ttsTier" to ttsTier,
        "ttsRate" to ttsRate,
        "ttsEmotion" to ttsEmotion,
        "ttsNarrDiff" to ttsNarrDiff,
        "ttsPrefetch" to ttsPrefetch,
        "ttsOutbound" to ttsOutbound,
        "ttsAutoPage" to ttsAutoPage,
        "ttsEndpoint" to ttsEndpoint,
        "ttsVoice" to ttsVoice,
        "tapLeftForward" to tapLeftForward,
        "autoReadRate" to autoReadRate,
    )

    fun restore(map: Map<String, Any?>) {
        fun d(k: String) = (map[k] as? Number)?.toDouble()
        val e = sp.edit()
        (map["fontSizeSp"] as? Number)?.let { e.putInt(KEY_FONT_SIZE, it.toInt()) }
        d("lineSpacing")?.let { e.putFloat(KEY_LINE_SPACING, it.toFloat()) }
        d("paraSpacing")?.let { e.putFloat(KEY_PARA_SPACING, it.toFloat()) }
        (map["marginDp"] as? Number)?.let { e.putInt(KEY_MARGIN, it.toInt()) }
        (map["theme"] as? String)?.let { e.putString(KEY_THEME, it) }
        (map["pageMode"] as? String)?.let { e.putString(KEY_PAGE_MODE, it) }
        (map["shelfMode"] as? String)?.let { e.putString("shelf_mode", it) }
        (map["shelfSort"] as? String)?.let { e.putString("shelf_sort", it) }
        (map["ttsTier"] as? String)?.let { e.putString("tts_tier", it) }
        d("ttsRate")?.let { e.putFloat("tts_rate", it.toFloat()) }
        d("ttsEmotion")?.let { e.putFloat("tts_emotion", it.toFloat()) }
        d("ttsNarrDiff")?.let { e.putFloat("tts_narr_diff", it.toFloat()) }
        (map["ttsPrefetch"] as? Boolean)?.let { e.putBoolean("tts_prefetch", it) }
        (map["ttsOutbound"] as? Boolean)?.let { e.putBoolean("tts_outbound", it) }
        (map["ttsAutoPage"] as? Boolean)?.let { e.putBoolean("tts_auto_page", it) }
        (map["ttsEndpoint"] as? String)?.let { e.putString("tts_endpoint", it) }
        (map["ttsVoice"] as? String)?.let { e.putString("tts_voice", it) }
        (map["tapLeftForward"] as? Boolean)?.let { e.putBoolean("tap_left_forward", it) }
        d("autoReadRate")?.let { e.putFloat(KEY_AUTO_READ_RATE, it.toFloat()) }
        e.apply()
    }

    companion object {
        /** 语速 / 自动阅读速度的统一步进范围：0.25× ~ 3×，最小步进 0.25× */
        const val RATE_MIN = 0.25f
        const val RATE_MAX = 3.0f
        const val RATE_STEP = 0.25f
        const val RATE_STEPS = 11

        fun rateToStep(v: Float): Int =
            ((v.coerceIn(RATE_MIN, RATE_MAX) - RATE_MIN) / RATE_STEP + 0.0001f).toInt().coerceIn(0, RATE_STEPS)

        fun stepToRate(step: Int): Float =
            (RATE_MIN + step.coerceIn(0, RATE_STEPS) * RATE_STEP).coerceIn(RATE_MIN, RATE_MAX)

        private const val KEY_COMPLIANCE = "compliance_agreed"
        private const val KEY_AUTO_READ_RATE = "auto_read_rate"
        private const val KEY_FONT_SIZE = "font_size_sp"
        private const val KEY_LINE_SPACING = "line_spacing"
        private const val KEY_PARA_SPACING = "para_spacing"
        private const val KEY_MARGIN = "margin_dp"
        private const val KEY_THEME = "reader_theme"
        private const val KEY_PAGE_MODE = "page_mode"

        const val PageModeCover = "cover"
        const val PageModeSlide = "slide"
        const val PageModeScroll = "scroll"
        const val PageModeNone = "none"
    }
}
