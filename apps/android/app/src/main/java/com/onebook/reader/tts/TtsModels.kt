package com.onebook.reader.tts

enum class Speaker { NARRATOR, DIALOGUE }

enum class Emotion(val label: String) {
    NEUTRAL("平静"), JOY("愉悦"), SAD("低沉"), ANGER("激愤"),
    FEAR("惊惧"), TENDER("温柔"), IRONY("讥讽"), SUSPENSE("悬疑"),
}

/** 朗读最小单元：每条都带 charOffset，与阅读进度锚定直接打通（设计 §9.3.1） */
data class Utterance(
    val charOffset: Int,
    val text: String,
    val speaker: Speaker = Speaker.NARRATOR,
    val emotion: Emotion = Emotion.NEUTRAL,
    val strength: Float = 0.35f,
    val pace: Float = 1.0f,
    val pauseMsAfter: Int = 300,
    val isDialogue: Boolean = false,
)

data class TtsState(
    val active: Boolean = false,
    val playing: Boolean = false,
    val index: Int = 0,
    val count: Int = 0,
    val charOffset: Int = -1,
    val charLen: Int = 0,
    val utteranceText: String = "",
    val rate: Float = 1.0f,
    val autoPage: Boolean = true,
    val providerLabel: String = "A · 系统离线 TTS",
    val notice: String? = null,
    val supported: Boolean = true,
    val finished: Boolean = false,
)
