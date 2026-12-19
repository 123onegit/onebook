package com.onebook.reader.content

import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets

/**
 * TXT 解析（设计 §2.2 导入流水线）：
 * 嗅探格式 → 编码探测 → 章节正则切分 → 生成章节索引（分片落盘，O(1) 定位）。
 */
object TxtParser {

    data class RawChapter(val title: String, val text: String, val startChar: Int, val endChar: Int)

    data class Parsed(
        val charset: String,
        val chapters: List<RawChapter>,
        val title: String?,
        val author: String?,
    )

    /** 编码探测：BOM 优先，UTF-8 严格解码失败则回退 GBK（设计 §2.1） */
    fun detectCharset(bytes: ByteArray): String {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) return "UTF-8"
        if (bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte()) return "UTF-16LE"
        if (bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte()) return "UTF-16BE"
        val sample = bytes.copyOfRange(0, minOf(bytes.size, 64 * 1024))
        return try {
            StandardCharsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(sample))
            "UTF-8"
        } catch (e: CharacterCodingException) {
            "GBK"
        }
    }

    fun decode(bytes: ByteArray): Pair<String, String> {
        val charset = detectCharset(bytes)
        val cs = if (charset == "UTF-8") StandardCharsets.UTF_8 else charset(charset)
        val text = if (charset == "UTF-8") {
            // 去掉 BOM
            val clean = if (bytes.size >= 3 && bytes[0] == 0xEF.toByte()) bytes.copyOfRange(3, bytes.size) else bytes
            String(clean, cs)
        } else String(bytes, cs)
        return charset to text
    }

    /**
     * 章节正则切分。支持中文（第X章/节/卷/回/部/集）与英文（Chapter N / Roman）。
     * 命中 < 3 章视为无章节结构 → 按容量分片（纯净文本模式，设计 §2.2 失败态降级）。
     */
    fun splitChapters(text: String, customRegex: String? = null): List<RawChapter> {
        val regex = if (!customRegex.isNullOrBlank()) {
            try { Regex(customRegex) } catch (e: Exception) { defaultRegex() }
        } else defaultRegex()

        val marks = mutableListOf<Triple<Int, Int, String>>() // start, end, 标题行
        var lineStart = 0
        var i = 0
        val len = text.length
        while (i <= len) {
            if (i == len || text[i] == '\n') {
                val line = text.substring(lineStart, i).trim()
                if (line.length <= 50 && regex.matches(line)) {
                    marks.add(Triple(lineStart, i, line))
                }
                lineStart = i + 1
            }
            i++
        }

        val chapters = mutableListOf<RawChapter>()
        if (marks.size >= 3) {
            for (m in 0 until marks.size) {
                val (s, e, title) = marks[m]
                val bodyStart = e + 1
                val bodyEnd = if (m + 1 < marks.size) marks[m + 1].first else len
                chapters.add(RawChapter(title, text.substring(minOf(bodyStart, len), bodyEnd).trim(), s, bodyEnd))
            }
        } else {
            // 纯净文本模式：按 ~35KB 分片成伪章节
            val chunk = 35_000
            var idx = 0
            var s = 0
            while (s < len) {
                var e = minOf(s + chunk, len)
                if (e < len) {
                    // 尽量在换行处断开
                    val nl = text.lastIndexOf('\n', e)
                    if (nl > s + chunk / 2) e = nl + 1
                }
                val seg = text.substring(s, e)
                val firstLine = seg.lineSequence().firstOrNull { it.isNotBlank() }?.take(30) ?: "第${idx + 1}部分"
                chapters.add(RawChapter("第${idx + 1}部分 · $firstLine", seg, s, e))
                idx++
                s = e
            }
        }
        return chapters
    }

    fun defaultRegex(): Regex = Regex(
        "^(第\\s*[0-9一二三四五六七八九十百千万零两]+\\s*[章节卷回部集][^\\n]{0,30}|[Cc]hapter\\s+[0-9IVXLCivxlc]+[^\\n]{0,40}|(序章?|楔子|前言|序言|后记|番外)[^\\n]{0,20})\\s*$"
    )

    /** 从文件头猜书名 */
    fun guessTitle(fileName: String, text: String): String? {
        val fromName = fileName.substringBeforeLast('.').trim()
        if (fromName.isNotBlank() && fromName.length <= 40) return fromName
        return text.lineSequence().firstOrNull { it.isNotBlank() }?.take(30)
    }

    /** 快速指纹：长度 + 前/中采样哈希（设计 §2.2 去重，全量 hash 后台异步） */
    fun fingerprint(bytes: ByteArray): String {
        val head = bytes.slice(0 until minOf(1024, bytes.size)).map { it.toInt() }.hashCode()
        val mid = if (bytes.size > 2048)
            bytes.slice((bytes.size / 2) until (bytes.size / 2 + 1024)).map { it.toInt() }.hashCode() else 0
        return "${bytes.size}:$head:$mid"
    }

    fun writePart(dir: File, bookId: String, idx: Int, body: String): File {
        val partDir = File(dir, "books/$bookId/parts").apply { mkdirs() }
        return File(partDir, "ch_%05d.txt".format(idx)).apply { writeText(body, Charsets.UTF_8) }
    }
}
