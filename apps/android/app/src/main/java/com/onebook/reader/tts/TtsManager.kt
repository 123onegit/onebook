package com.onebook.reader.tts

import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import com.onebook.reader.data.Prefs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.Locale

/**
 * 朗读运行时（设计 §9.2 / §9.4）：
 * A 档系统 TextToSpeech 全链路（零包体、零外发）；B/C 档未就绪时自动回落 A 档并提示；
 * 逐字高亮用「按字均分 + 句长/语速估计」时间戳驱动（无能力时的估算降级），
 * 并通过 StateFlow 把 charOffset 回写给阅读器与自动翻页。
 */
class TtsManager(context: Context, private val prefs: Prefs) {
    private val appContext = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _state = MutableStateFlow(TtsState())
    val state: StateFlow<TtsState> = _state

    private var tts: TextToSpeech? = null
    private var initializing = false
    private var ready = false
    private var initFailed = false
    private var pendingStart: (() -> Unit)? = null

    private var script: List<Utterance> = emptyList()
    private var bookId = ""
    var chapterUid: String = ""
        private set
    private var chapterTitle = ""
    private var currentIndex = 0
    private var currentUtterId = ""
    private var speakStartAt = 0L
    private var pausedAtOffset = -1
    private var ticker: Job? = null
    private var pauseJob: Job? = null
    private var providerLabel = "A · 系统离线 TTS"
    private var notice: String? = null

    /** 整章读完回调（可用于自动续章，默认不打扰） */
    var onChapterEnd: (() -> Unit)? = null
    /** 是否处于听读激活态（用于保持屏幕常亮 / 工具栏联动） */
    var onActiveChanged: ((Boolean) -> Unit)? = null

    fun currentBookId(): String = bookId

    // ---------- 初始化 ----------

    private fun ensureInit(forceRetry: Boolean = false) {
        if (forceRetry && initFailed) {
            // 允许在用户安装/切换 TTS 引擎后重新探测，避免必须杀进程重启
            tts?.shutdown()
            tts = null
            initFailed = false
            ready = false
            initializing = false
        }
        if (tts != null || initFailed || initializing) return
        initializing = true
        try {
            tts = TextToSpeech(appContext) { status -> onInit(status) }
        } catch (e: Throwable) {
            initializing = false
            initFailed = true
            tts = null
            _state.value = _state.value.copy(supported = false, notice = "未检测到系统朗读引擎（可在系统设置中安装 TTS）")
        }
    }

    private fun onInit(status: Int) {
        main.post {
            initializing = false
            if (status != TextToSpeech.SUCCESS) {
                initFailed = true
                ready = false
                tts?.shutdown()
                tts = null
                _state.value = _state.value.copy(playing = false, supported = false, notice = "未检测到系统朗读引擎（可在系统设置中安装 TTS）")
                return@post
            }
            val t = tts
            var res = t?.setLanguage(Locale.CHINA) ?: TextToSpeech.LANG_NOT_SUPPORTED
            if (res == TextToSpeech.LANG_MISSING_DATA || res == TextToSpeech.LANG_NOT_SUPPORTED) {
                res = t?.setLanguage(Locale.getDefault()) ?: TextToSpeech.LANG_NOT_SUPPORTED
            }
            ready = res != TextToSpeech.LANG_MISSING_DATA && res != TextToSpeech.LANG_NOT_SUPPORTED
            if (!ready) {
                initFailed = true
                tts?.shutdown()
                tts = null
                _state.value = _state.value.copy(playing = false, supported = false, notice = "系统缺少中文语音包，请在系统设置中安装 TTS 引擎")
                return@post
            }
            t?.setOnUtteranceProgressListener(progressListener)
            t?.setPitch(1.0f)
            t?.setSpeechRate(prefs.ttsRate)
            val pending = pendingStart
            pendingStart = null
            pending?.invoke()
        }
    }

    // ---------- 外部控制 ----------

    fun start(bookId: String, chapterUid: String, chapterTitle: String, text: String, fromOffset: Int = 0) {
        val built = ScriptDirector.build(text)
        if (built.isEmpty()) return
        stopInternal(notify = false)
        this.bookId = bookId
        this.chapterUid = chapterUid
        this.chapterTitle = chapterTitle
        script = built
        currentIndex = built.indexOfFirst { fromOffset < it.charOffset + it.text.length }
            .let { if (it < 0) built.lastIndex else it }
        resolveProvider()
        ensureInit(forceRetry = true)
        _state.value = TtsState(
            active = true, playing = false, count = built.size, autoPage = prefs.ttsAutoPage,
            providerLabel = providerLabel, notice = notice, supported = !initFailed,
        )
        onActiveChanged?.invoke(true)
        val speak = { speakCurrent() }
        if (ready && tts != null) {
            speak()
        } else if (!initFailed) {
            _state.value = _state.value.copy(notice = notice ?: "正在准备朗读引擎…")
            pendingStart = speak
        } else {
            _state.value = _state.value.copy(supported = false, notice = "未检测到系统朗读引擎（可在系统设置中安装 TTS）")
        }
    }

    private fun resolveProvider() {
        val tier = prefs.ttsTier
        if (tier == "B" || tier == "C") {
            val service = if (tier == "B") "自建服务" else "云端合成"
            notice = when {
                !prefs.ttsOutbound -> "永不出端已开启 · 已回落系统 TTS"
                prefs.ttsEndpoint.isBlank() -> "未填写${service}地址 · 已回落系统 TTS"
                else -> "${service}暂未就绪 · 已回落系统 TTS"
            }
            providerLabel = "系统 TTS（已回落 A 档）"
        } else {
            notice = null
            providerLabel = "A · 系统离线 TTS"
        }
    }

    fun pause() {
        pauseJob?.cancel()
        ticker?.cancel()
        tts?.stop()
        if (_state.value.active) {
            pausedAtOffset = _state.value.charOffset
            _state.value = _state.value.copy(playing = false, charLen = 0)
        }
    }

    fun resume() {
        if (!_state.value.active) return
        if (_state.value.finished) {
            currentIndex = 0
            _state.value = _state.value.copy(finished = false)
        }
        ensureInit(forceRetry = true)
        if (ready) {
            speakCurrent()
        } else if (!initFailed) {
            pendingStart = { speakCurrent() }
            _state.value = _state.value.copy(notice = "正在准备朗读引擎…")
        } else {
            _state.value = _state.value.copy(supported = false, notice = "未检测到系统朗读引擎（可在系统设置中安装 TTS）")
        }
    }

    fun toggle() {
        if (_state.value.playing) pause() else resume()
    }

    fun next() {
        if (script.isEmpty()) return
        if (currentIndex < script.lastIndex) {
            currentIndex++
            if (ready) speakCurrent()
        }
    }

    fun prev() {
        if (script.isEmpty()) return
        if (currentIndex > 0) {
            currentIndex--
            if (ready) speakCurrent()
        }
    }

    /** 从指定 charOffset 开始读（长按选句「从这句开始读」） */
    fun seekToOffset(offset: Int) {
        if (script.isEmpty()) return
        val idx = script.indexOfLast { it.charOffset <= offset }.coerceAtLeast(0)
        currentIndex = idx
        if (ready) speakCurrent() else resume()
    }

    fun setAutoPage(enabled: Boolean) {
        prefs.ttsAutoPage = enabled
        _state.value = _state.value.copy(autoPage = enabled)
    }

    /** 调整朗读语速（0.25× ~ 3×，步进 0.25×）：正在朗读时立即按新语速重读当前句 */
    fun setRate(rate: Float) {
        prefs.ttsRate = rate.coerceIn(Prefs.RATE_MIN, Prefs.RATE_MAX)
        val t = tts ?: return
        if (!ready) return
        if (_state.value.active && _state.value.playing) {
            speakCurrent()
        } else {
            t.setSpeechRate(prefs.ttsRate)
            if (_state.value.active) _state.value = _state.value.copy(rate = prefs.ttsRate)
        }
    }

    fun stop() = stopInternal(notify = true)

    private fun stopInternal(notify: Boolean) {
        pauseJob?.cancel()
        ticker?.cancel()
        pendingStart = null
        tts?.stop()
        script = emptyList()
        currentIndex = 0
        currentUtterId = ""
        pausedAtOffset = -1
        _state.value = TtsState()
        if (notify) onActiveChanged?.invoke(false)
    }

    fun shutdown() {
        stopInternal(notify = false)
        tts?.shutdown()
        tts = null
        ready = false
    }

    // ---------- 单句朗读 ----------

    private fun speakCurrent() {
        val t = tts ?: return
        val u = script.getOrNull(currentIndex) ?: return finishChapter()
        val dialogueBoost = if (u.isDialogue) 1f + prefs.ttsNarrDiff * 0.5f else 1f - prefs.ttsNarrDiff * 0.5f
        val rate = (prefs.ttsRate * u.pace * dialogueBoost).coerceIn(Prefs.RATE_MIN, Prefs.RATE_MAX)
        t.setSpeechRate(rate)
        t.setPitch(pitchFor(u))
        val id = "u${currentIndex}_${SystemClock.elapsedRealtime()}"
        currentUtterId = id
        speakStartAt = 0L
        val params = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1f) }
        val ret = t.speak(u.text, TextToSpeech.QUEUE_FLUSH, params, id)
        if (ret != TextToSpeech.SUCCESS) {
            _state.value = _state.value.copy(playing = false, notice = "朗读启动失败，请检查系统 TTS 引擎")
            return
        }
        pausedAtOffset = -1
        _state.value = _state.value.copy(
            active = true, playing = true, index = currentIndex, count = script.size,
            charOffset = u.charOffset, charLen = 0, utteranceText = u.text, rate = rate,
            autoPage = prefs.ttsAutoPage, providerLabel = providerLabel, notice = notice,
            supported = true, finished = false,
        )
        startTicker(u, rate)
    }

    /** 情绪 → 音高映射（韵律导演层）：情绪强度上限钳制，防一惊一乍 */
    private fun pitchFor(u: Utterance): Float {
        val base = when (u.emotion) {
            Emotion.JOY -> 1.06f
            Emotion.SAD -> 0.93f
            Emotion.ANGER -> 1.08f
            Emotion.FEAR -> 1.06f
            Emotion.TENDER -> 0.96f
            Emotion.IRONY -> 0.97f
            Emotion.SUSPENSE -> 0.94f
            Emotion.NEUTRAL -> 1.0f
        }
        val k = 0.5f + u.strength
        var pitch = 1f + (base - 1f) * k
        if (u.isDialogue) pitch += 0.03f
        return pitch.coerceIn(0.75f, 1.3f)
    }

    private fun startTicker(u: Utterance, rate: Float) {
        ticker?.cancel()
        ticker = scope.launch {
            while (isActive) {
                delay(80)
                if (!_state.value.playing) continue
                val start = speakStartAt
                if (start == 0L) continue
                val elapsed = SystemClock.elapsedRealtime() - start
                val estDur = (u.text.length * 62f / rate).coerceAtLeast(400f)
                val frac = (elapsed / estDur).coerceIn(0f, 1f)
                val len = u.text.length.coerceAtLeast(1)
                val idx = (frac * len).toInt().coerceIn(0, len - 1)
                _state.value = _state.value.copy(charOffset = u.charOffset + idx, charLen = 1)
            }
        }
    }

    private val progressListener = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String?) {
            main.post {
                if (utteranceId == currentUtterId) speakStartAt = SystemClock.elapsedRealtime()
            }
        }

        override fun onDone(utteranceId: String?) {
            main.post {
                if (utteranceId != currentUtterId) return@post
                if (!_state.value.playing) return@post
                if (currentIndex < script.lastIndex) {
                    val pause = script[currentIndex].pauseMsAfter.coerceIn(120, 700)
                    pauseJob?.cancel()
                    pauseJob = scope.launch {
                        delay(pause.toLong())
                        if (_state.value.playing && _state.value.active) {
                            currentIndex++
                            speakCurrent()
                        }
                    }
                } else {
                    finishChapter()
                }
            }
        }

        @Deprecated("Deprecated in Java")
        override fun onError(utteranceId: String?) {
            onError(utteranceId, -1)
        }

        override fun onError(utteranceId: String?, errorCode: Int) {
            main.post {
                if (utteranceId != currentUtterId) return@post
                ticker?.cancel()
                _state.value = _state.value.copy(playing = false, charLen = 0, notice = "朗读出错（code $errorCode），可点重试")
            }
        }
    }

    private fun finishChapter() {
        ticker?.cancel()
        pauseJob?.cancel()
        _state.value = _state.value.copy(playing = false, finished = true, charOffset = -1, charLen = 0)
        onChapterEnd?.invoke()
    }
}
