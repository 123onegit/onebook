package com.onebook.reader.tts

/**
 * 剧本化：Text → Script（设计 §9.3.1）
 * 本地规则快路径（零延迟、零外发）：标点断句、引号识别对白、关键词判定情绪、
 * 句长与标点决定节奏与停顿；每条 Utterance 携带全局 charOffset。
 */
object ScriptDirector {
    private val endMarks = charArrayOf('。', '！', '？', '!', '?', '…', '；', ';')
    private val closers = "”’」』\"')）】".toSet()

    private val joyWords = listOf("笑", "喜", "哈哈", "欢", "乐", "快活", "兴")
    private val sadWords = listOf("哭", "泪", "悲", "呜", "哀", "痛", "叹")
    private val angerWords = listOf("怒", "吼", "骂", "喝", "拍案", "咬牙", "恨")
    private val fearWords = listOf("怕", "颤", "抖", "惊", "慌", "恐", "噩")
    private val tenderWords = listOf("轻声", "低语", "温柔", "柔声", "悄悄", "微微", "轻轻")
    private val ironyWords = listOf("冷笑", "讥", "哼", "嘲", "讽")
    private val suspenseWords = listOf("突然", "猛地", "骤然", "黑暗", "寂静", "阴", "森", "忽然")

    fun build(text: String, maxUtterances: Int = 900): List<Utterance> {
        val out = ArrayList<Utterance>()
        val n = text.length
        var i = 0
        while (i < n && out.size < maxUtterances) {
            val paraEnd = text.indexOf('\n', i).let { if (it < 0) n else it }
            var s = i
            while (s < paraEnd && out.size < maxUtterances) {
                while (s < paraEnd && text[s].isWhitespace()) s++
                if (s >= paraEnd) break
                var e = s + 1
                while (e < paraEnd) {
                    val c = text[e]
                    if (c in endMarks) {
                        e++
                        while (e < paraEnd && (text[e] in endMarks || text[e] in closers)) e++
                        break
                    }
                    if (c in closers) {
                        e++
                        break
                    }
                    e++
                }
                val sentence = text.substring(s, e).trim()
                if (sentence.isNotEmpty()) out.add(analyze(sentence, s))
                s = e
            }
            i = paraEnd + 1
        }
        return out
    }

    fun analyze(sentence: String, offset: Int): Utterance {
        val hasQuote = sentence.any { it == '“' || it == '”' || it == '「' || it == '」' || it == '『' || it == '』' }
        val isDialogue = hasQuote || sentence.contains("：\"") || sentence.contains("：“")
        var emotion = Emotion.NEUTRAL
        when {
            ironyWords.any { sentence.contains(it) } -> emotion = Emotion.IRONY
            angerWords.any { sentence.contains(it) } -> emotion = Emotion.ANGER
            fearWords.any { sentence.contains(it) } -> emotion = Emotion.FEAR
            sadWords.any { sentence.contains(it) } -> emotion = Emotion.SAD
            joyWords.any { sentence.contains(it) } -> emotion = Emotion.JOY
            tenderWords.any { sentence.contains(it) } -> emotion = Emotion.TENDER
            suspenseWords.any { sentence.contains(it) } -> emotion = Emotion.SUSPENSE
            sentence.contains('！') || sentence.contains('!') -> emotion = Emotion.JOY
        }
        var strength = 0.35f
        if (sentence.contains('！') || sentence.contains('!')) strength += 0.12f
        if (emotion != Emotion.NEUTRAL) strength += 0.05f
        strength = strength.coerceIn(0.15f, 0.6f)

        var pace = if (isDialogue) 1.05f else 0.98f
        if (sentence.length > 60) pace *= 0.94f
        if (sentence.length < 8 && isDialogue) pace *= 1.06f

        val last = sentence.lastOrNull()
        val pause = when (last) {
            '？', '?' -> 430
            '！', '!' -> 400
            '…' -> 520
            '；', ';' -> 280
            '。' -> 340
            '”', '」', '』' -> 360
            else -> 220
        }
        return Utterance(
            charOffset = offset,
            text = sentence,
            speaker = if (isDialogue) Speaker.DIALOGUE else Speaker.NARRATOR,
            emotion = emotion,
            strength = strength,
            pace = pace,
            pauseMsAfter = pause,
            isDialogue = isDialogue,
        )
    }
}
