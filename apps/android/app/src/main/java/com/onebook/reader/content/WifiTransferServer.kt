package com.onebook.reader.content

import android.content.Context
import android.net.Uri
import com.onebook.reader.data.AppDatabase
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.nio.charset.StandardCharsets
import java.util.Collections

/**
 * Wi-Fi 传书（设计 §2.1 / 页面 05）：本机启动局域网 HTTP 服务，仅绑定 Wi-Fi 地址，
 * 手动开关、10 分钟无操作自动关闭；不依赖账号/云端；上传文件按本地导入流水线入库。
 */
class WifiTransferServer(
    private val context: Context,
    private val importManager: ImportManager,
    private val db: AppDatabase,
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var serverSocket: ServerSocket? = null
    private var acceptJob: Job? = null
    private var idleJob: Job? = null

    private val _running = MutableStateFlow(false)
    val running: StateFlow<Boolean> = _running

    private val _received = MutableStateFlow<List<String>>(emptyList())
    val received: StateFlow<List<String>> = _received

    var port: Int = 8787
        private set

    val url: String get() = "http://${localIpAddress() ?: "127.0.0.1"}:$port"

    fun start(port: Int = 8787): Boolean {
        if (_running.value) return true
        this.port = port
        return try {
            val ss = ServerSocket()
            ss.reuseAddress = true
            ss.bind(InetSocketAddress(port), 8)
            serverSocket = ss
            _running.value = true
            acceptJob = scope.launch { acceptLoop(ss) }
            touchIdle()
            true
        } catch (e: Exception) {
            _running.value = false
            false
        }
    }

    fun stop() {
        runCatching { serverSocket?.close() }
        serverSocket = null
        acceptJob?.cancel()
        acceptJob = null
        idleJob?.cancel()
        idleJob = null
        _running.value = false
    }

    private fun touchIdle() {
        idleJob?.cancel()
        idleJob = scope.launch {
            kotlinx.coroutines.delay(10 * 60 * 1000L)
            stop()
        }
    }

    private suspend fun acceptLoop(ss: ServerSocket) {
        while (kotlin.coroutines.coroutineContext.isActive) {
            val socket = runCatching { ss.accept() }.getOrNull() ?: break
            touchIdle()
            scope.launch { runCatching { handle(socket) } }
        }
    }

    private suspend fun handle(socket: Socket) {
        socket.use { s ->
            s.soTimeout = 15000
            val input = BufferedInputStream(s.getInputStream())
            val output = BufferedOutputStream(s.getOutputStream())
            val requestLine = readLine(input) ?: return
            val parts = requestLine.split(" ")
            val method = parts.getOrNull(0) ?: return
            val path = parts.getOrNull(1)?.substringBefore('?') ?: "/"
            val headers = HashMap<String, String>()
            while (true) {
                val line = readLine(input) ?: break
                if (line.isEmpty()) break
                val idx = line.indexOf(':')
                if (idx > 0) headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }

            when {
                method == "GET" && path == "/" -> respondHtml(output, uploadPage())
                method == "GET" && path == "/api/status" -> respond(output, 200, "application/json", "{\"ok\":true,\"name\":\"onebook\"}")
                method == "POST" && path == "/upload" -> handleUpload(input, output, headers)
                else -> respond(output, 404, "text/plain; charset=utf-8", "404 Not Found")
            }
        }
    }

    private suspend fun handleUpload(input: InputStream, output: OutputStream, headers: Map<String, String>) {
        val len = headers["content-length"]?.toLongOrNull() ?: 0L
        if (len <= 0 || len > 300L * 1024 * 1024) {
            respond(output, 413, "text/plain; charset=utf-8", "文件过大或内容为空")
            return
        }
        val body = readExactly(input, len.toInt())
        val contentType = headers["content-type"] ?: ""
        val boundary = Regex("boundary=([^;]+)").find(contentType)?.groupValues?.get(1)?.trim('"')
        if (boundary.isNullOrBlank()) {
            respondHtml(output, resultPage(listOf("上传失败：缺少 multipart boundary")))
            return
        }
        val results = mutableListOf<String>()
        val tmpDir = File(context.cacheDir, "wifi_upload").apply { mkdirs() }
        for (part in splitParts(body, boundary)) {
            val name = part.first
            val data = part.second
            if (name.isBlank() || data.isEmpty()) continue
            val safe = name.replace(Regex("[\\\\/:*?\"<>|]"), "_").take(120)
            val ext = safe.substringAfterLast('.', "").lowercase()
            if (ext !in setOf("txt", "epub")) {
                results.add("$safe：不支持的格式（仅 TXT / EPUB）")
                continue
            }
            val file = File(tmpDir, "${System.currentTimeMillis()}_$safe")
            file.writeBytes(data)
            try {
                val uri = Uri.fromFile(file)
                val r = importManager.import(uri, ImportManager.ConflictPolicy.ASK)
                when (r) {
                    is ImportManager.Result.Success -> results.add("$safe：已导入《${r.title}》，共 ${r.chapterCount} 章")
                    is ImportManager.Result.Duplicated -> results.add("$safe：已在书架《${r.title}》，已跳过")
                    is ImportManager.Result.NeedConflict -> results.add("$safe：重复与《${r.existingTitle}》冲突，请在手机端「导入中心」确认处理方式")
                    is ImportManager.Result.Failure -> results.add("$safe：导入失败 - ${r.message}")
                }
            } catch (e: Exception) {
                results.add("$safe：导入失败 - ${e.message}")
            } finally {
                file.delete()
            }
        }
        _received.value = _received.value + results
        respondHtml(output, resultPage(results))
    }

    private fun readExactly(input: InputStream, len: Int): ByteArray {
        val buf = ByteArray(len)
        var off = 0
        while (off < len) {
            val n = input.read(buf, off, len - off)
            if (n < 0) break
            off += n
        }
        return if (off == len) buf else buf.copyOf(off)
    }

    private fun readLine(input: InputStream): String? {
        val sb = StringBuilder()
        var prev = -1
        while (true) {
            val b = input.read()
            if (b < 0) return if (sb.isEmpty()) null else sb.toString()
            if (b == '\n'.code) {
                if (sb.isNotEmpty() && sb.last() == '\r') sb.setLength(sb.length - 1)
                return sb.toString()
            }
            sb.append(b.toChar())
            prev = b
        }
    }

    /** 极简 multipart 解析：返回 (文件名, 内容) 列表 */
    private fun splitParts(body: ByteArray, boundary: String): List<Pair<String, ByteArray>> {
        val delimiter = "--$boundary".toByteArray(StandardCharsets.ISO_8859_1)
        val out = ArrayList<Pair<String, ByteArray>>()
        var pos = indexOf(body, delimiter, 0)
        while (pos >= 0) {
            var start = pos + delimiter.size
            if (start + 2 <= body.size && body[start] == '\r'.code.toByte() && body[start + 1] == '\n'.code.toByte()) start += 2
            else if (start + 1 <= body.size && body[start] == '\n'.code.toByte()) start += 1
            val next = indexOf(body, delimiter, start)
            if (next < 0) break
            var end = next
            if (end >= 2 && body[end - 2] == '\r'.code.toByte() && body[end - 1] == '\n'.code.toByte()) end -= 2
            else if (end >= 1 && body[end - 1] == '\n'.code.toByte()) end -= 1
            if (start < end) {
                val part = body.copyOfRange(start, end)
                val headerEnd = indexOf(part, "\r\n\r\n".toByteArray(StandardCharsets.ISO_8859_1), 0)
                val headerBytes = if (headerEnd > 0) part.copyOfRange(0, headerEnd) else ByteArray(0)
                val data = if (headerEnd > 0) part.copyOfRange(headerEnd + 4, part.size) else part
                val headerStr = String(headerBytes, StandardCharsets.UTF_8)
                val fileName = Regex("filename=\"([^\"]*)\"").find(headerStr)?.groupValues?.get(1)?.trim().orEmpty()
                if (fileName.isNotEmpty()) out.add(fileName to data)
            }
            pos = next
        }
        return out
    }

    private fun indexOf(haystack: ByteArray, needle: ByteArray, from: Int): Int {
        if (needle.isEmpty()) return -1
        val last = haystack.size - needle.size
        outer@ for (i in from..last) {
            for (j in needle.indices) {
                if (haystack[i + j] != needle[j]) continue@outer
            }
            return i
        }
        return -1
    }

    private fun respondHtml(output: OutputStream, html: String) =
        respond(output, 200, "text/html; charset=utf-8", html)

    private fun respond(output: OutputStream, code: Int, type: String, body: String) {
        val bytes = body.toByteArray(StandardCharsets.UTF_8)
        val status = when (code) { 200 -> "OK"; 404 -> "Not Found"; 413 -> "Payload Too Large"; else -> "Error" }
        val head = "HTTP/1.1 $code $status\r\nContent-Type: $type\r\nContent-Length: ${bytes.size}\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n"
        output.write(head.toByteArray(StandardCharsets.ISO_8859_1))
        output.write(bytes)
        output.flush()
    }

    private val pageStyle = """
        <style>
        body{margin:0;background:#F7F5F1;color:#191919;font-family:-apple-system,"PingFang SC","Microsoft YaHei",sans-serif;padding:28px 20px;}
        .card{max-width:560px;margin:0 auto;background:#fff;border-radius:16px;padding:24px;}
        h1{font-size:22px;margin:0 0 6px;} p{color:#5C5A55;font-size:14px;line-height:1.7;}
        .brand{display:inline-block;background:#E7F1FA;color:#4A6C87;font-size:12px;padding:4px 10px;border-radius:10px;margin-bottom:12px;}
        input[type=file]{width:100%;box-sizing:border-box;padding:14px;background:#F2EFE9;border-radius:12px;border:0;margin:14px 0;}
        button{width:100%;background:#0C7FD9;color:#fff;border:0;border-radius:12px;padding:14px;font-size:15px;font-weight:600;}
        ul{padding-left:18px;color:#191919;font-size:14px;line-height:1.9;} a{color:#0C7FD9;text-decoration:none;display:inline-block;margin-top:14px;}
        .ok{background:#EAF2E8;color:#5F7A55;border-radius:10px;padding:10px 12px;font-size:13px;margin-bottom:12px;}
        </style>
    """.trimIndent()

    private fun uploadPage(): String = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>Wi-Fi 传书 · ONEBOOK</title>$pageStyle</head><body><div class="card">
        <div class="brand">ONEBOOK · 本机直连</div>
        <h1>Wi-Fi 传书</h1>
        <p>把 TXT / EPUB 文件上传到手机书架。文件只在当前局域网内传输，不经过任何服务器，也不会上传到云端。</p>
        <form method="post" action="/upload" enctype="multipart/form-data">
        <input type="file" name="file" multiple accept=".txt,.epub">
        <button type="submit">上传到书架</button></form>
        <p style="margin-top:16px;color:#9A968E;font-size:12px;">支持多选；上传后手机端立即入库。服务 10 分钟无操作自动关闭。</p>
        </div></body></html>
    """.trimIndent()

    private fun resultPage(results: List<String>): String = """
        <!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>上传结果 · ONEBOOK</title>$pageStyle</head><body><div class="card">
        <div class="brand">ONEBOOK · Wi-Fi 传书</div>
        <h1>上传结果</h1>
        ${if (results.isEmpty()) "<p>未收到有效文件。</p>" else "<div class=\"ok\">共处理 ${results.size} 个文件</div><ul>${results.joinToString("") { "<li>${escapeHtml(it)}</li>" }}</ul>"}
        <a href="/">← 继续上传</a>
        </div></body></html>
    """.trimIndent()

    private fun escapeHtml(s: String): String = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

    companion object {
        fun localIpAddress(): String? {
            return try {
                Collections.list(NetworkInterface.getNetworkInterfaces())
                    .filter { it.isUp && !it.isLoopback && !it.name.startsWith("rmnet") && !it.name.startsWith("tun") }
                    .flatMap { Collections.list(it.inetAddresses) }
                    .firstOrNull { !it.isLoopbackAddress && it is java.net.Inet4Address && it.isSiteLocalAddress }
                    ?.hostAddress
            } catch (e: Exception) {
                null
            }
        }
    }
}
