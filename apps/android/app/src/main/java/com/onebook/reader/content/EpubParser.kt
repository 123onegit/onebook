package com.onebook.reader.content

import android.text.Html
import java.io.File
import java.util.zip.ZipFile

/**
 * EPUB 解析（P0 最小实现）：container.xml → OPF → spine 顺序 → xhtml 提取纯文本。
 * 章节标题取 spine 项的 <title> / 首个 h1-h3 文本，缺失则用「第 i 章」。
 */
object EpubParser {

    data class SpineItem(val href: String, val title: String, val text: String)

    data class Parsed(
        val title: String?,
        val author: String?,
        val chapters: List<SpineItem>,
    )

    fun parse(file: File): Parsed {
        ZipFile(file).use { zip ->
            val containerEntry = zip.getEntry("META-INF/container.xml")
                ?: throw IllegalArgumentException("无效 EPUB：缺少 container.xml")
            val container = zip.getInputStream(containerEntry).readBytes().toString(Charsets.UTF_8)
            val opfPath = Regex("full-path\\s*=\\s*[\"']([^\"']+)[\"']").find(container)?.groupValues?.get(1)
                ?: throw IllegalArgumentException("无效 EPUB：container.xml 缺少 rootfile")
            val opfDir = opfPath.substringBeforeLast('/', "")

            val opfEntry = zip.getEntry(opfPath) ?: throw IllegalArgumentException("无效 EPUB：找不到 OPF")
            val opf = zip.getInputStream(opfEntry).readBytes().toString(Charsets.UTF_8)

            val title = Regex("<dc:title[^>]*>([^<]+)<").find(opf)?.groupValues?.get(1)?.trim()
            val author = Regex("<dc:creator[^>]*>([^<]+)<").find(opf)?.groupValues?.get(1)?.trim()

            // manifest: id -> href
            val manifest = Regex("<item\\s+[^>]*?id\\s*=\\s*[\"']([^\"']+)[\"'][^>]*?href\\s*=\\s*[\"']([^\"']+)[\"'][^>]*/?>")
                .findAll(opf).associate { it.groupValues[1] to it.groupValues[2] }
            // 反向匹配（属性顺序不同）
            val manifest2 = Regex("<item\\s+[^>]*?href\\s*=\\s*[\"']([^\"']+)[\"'][^>]*?id\\s*=\\s*[\"']([^\"']+)[\"'][^>]*/?>")
                .findAll(opf).fold(manifest) { acc, m ->
                    if (acc.containsKey(m.groupValues[2])) acc else acc + (m.groupValues[2] to m.groupValues[1])
                }

            val spineIds = Regex("<itemref\\s+[^>]*?idref\\s*=\\s*[\"']([^\"']+)[\"']").findAll(opf)
                .map { it.groupValues[1] }.toList()

            val chapters = mutableListOf<SpineItem>()
            var idx = 1
            for (id in spineIds) {
                val href = manifest2[id] ?: continue
                if (!href.endsWith(".xhtml", true) && !href.endsWith(".html", true) && !href.endsWith(".htm", true)) continue
                val entry = zip.getEntry(resolve(opfDir, href)) ?: continue
                val html = zip.getInputStream(entry).readBytes().toString(Charsets.UTF_8)
                val text = htmlToText(html)
                if (text.isBlank()) continue
                chapters.add(SpineItem(href, guessTitle(html, idx), text))
                idx++
            }
            if (chapters.isEmpty()) throw IllegalArgumentException("EPUB 中未提取到正文")
            return Parsed(title, author, chapters)
        }
    }

    private fun resolve(dir: String, href: String): String {
        val h = href.replace("\\", "/").removePrefix("/")
        return if (dir.isBlank()) h else "$dir/$h"
    }

    private fun guessTitle(html: String, idx: Int): String {
        Regex("<h[1-3][^>]*>([\\s\\S]{1,80}?)</h[1-3]>", RegexOption.IGNORE_CASE).find(html)?.let {
            val t = stripTags(it.groupValues[1]).trim()
            if (t.isNotBlank()) return t
        }
        Regex("<title[^>]*>([^<]{1,80})<", RegexOption.IGNORE_CASE).find(html)?.let {
            val t = it.groupValues[1].trim()
            if (t.isNotBlank() && !t.equals("untitled", true)) return t
        }
        return "第 $idx 章"
    }

    fun htmlToText(html: String): String {
        // 去 script/style，块级标签换行，实体解码
        var s = html.replace(Regex("(?is)<(script|style)[^>]*>[\\s\\S]*?</(script|style)>"), "")
        s = s.replace(Regex("(?i)<(br|/p|/div|/h[1-6]|/li)[^>]*>"), "\n")
        s = stripTags(s)
        s = Html.fromHtml(s, Html.FROM_HTML_MODE_LEGACY).toString()
        return s.split('\n').map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
    }

    private fun stripTags(s: String): String = s.replace(Regex("<[^>]+>"), "")
}
