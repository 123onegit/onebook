package com.onebook.reader.source

import com.onebook.reader.content.TxtParser
import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.nio.charset.Charset
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit

/**
 * 书源 HTTP 客户端（设计 §3.5）：只访问用户在书源中显式填写的域名；
 * 按源复用连接池、保存 Cookie、支持 URL 尾部 ,{method/body/headers} 选项与 JS 同步请求。
 */
object SourceHttp {
    private const val UA = "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Mobile Safari/537.36"
    private val clients = ConcurrentHashMap<String, OkHttpClient>()

    private class MemoryCookieJar : CookieJar {
        private val cookies = CopyOnWriteArrayList<Cookie>()
        override fun saveFromResponse(url: HttpUrl, list: List<Cookie>) {
            cookies.removeAll(list)
            cookies.addAll(list)
        }
        override fun loadForRequest(url: HttpUrl): List<Cookie> {
            val now = System.currentTimeMillis()
            cookies.removeAll { it.expiresAt < now }
            return cookies.filter { it.matches(url) }
        }
    }

    private fun clientFor(source: BookSource?): OkHttpClient {
        val key = source?.url.orEmpty().ifBlank { "__anonymous__" }
        val timeout = (source?.respondTime ?: 15000).coerceIn(6000, 20000).toLong()
        return clients.getOrPut(key) {
            OkHttpClient.Builder()
                .connectTimeout(6000, TimeUnit.MILLISECONDS)
                .readTimeout(timeout, TimeUnit.MILLISECONDS)
                .writeTimeout(10000, TimeUnit.MILLISECONDS)
                .followRedirects(true)
                .followSslRedirects(true)
                .retryOnConnectionFailure(true)
                .cookieJar(MemoryCookieJar())
                .build()
        }
    }

    fun get(url: String, source: BookSource, referer: String = source.url): String =
        executeUrl(source, url, referer, null)

    fun post(
        url: String,
        source: BookSource,
        body: String,
        contentType: String = "application/x-www-form-urlencoded",
        referer: String = source.url,
    ): String = executeUrl(source, url, referer, JSONObject().put("method", "POST").put("body", body)
        .put("headers", JSONObject().put("Content-Type", contentType)).toString())

    /** JS 环境 java.ajax(url[, options]) 的同步实现 */
    fun ajax(source: BookSource?, urlWithOptions: String, optsJson: String?): String =
        executeUrl(source, urlWithOptions, source?.url.orEmpty(), optsJson)

    private fun executeUrl(source: BookSource?, urlRaw: String, referer: String, extraOptsJson: String?): String {
        val (rawUrl, baseOpts) = RuleEngine.splitRequestOptions(urlRaw)
        val opts = JSONObject()
        baseOpts?.let { o -> o.keys().forEach { k -> opts.put(k, o.opt(k)) } }
        if (!extraOptsJson.isNullOrBlank()) {
            runCatching { JSONObject(extraOptsJson) }.getOrNull()?.let { o ->
                o.keys().forEach { k ->
                    if (k == "headers" && opts.optJSONObject("headers") != null && o.optJSONObject("headers") != null) {
                        val merged = JSONObject(opts.optJSONObject("headers").toString())
                        val h2 = o.optJSONObject("headers")!!
                        h2.keys().forEach { hk -> merged.put(hk, h2.opt(hk)) }
                        opts.put("headers", merged)
                    } else {
                        opts.put(k, o.opt(k))
                    }
                }
            }
        }
        val url = rawUrl.trim()
        if (url.startsWith("data:")) return decodeDataUri(url)
        if (opts.optBoolean("webView", false)) {
            throw RuleException("该请求需要内置网页（webView）执行，当前版本暂不支持；建议更换书源")
        }
        val method = opts.optString("method", "GET").uppercase().ifBlank { "GET" }
        val body = opts.optString("body", "")
        val charsetOpt = opts.optString("charset", "").takeIf { it.isNotBlank() }

        val hb = Request.Builder().url(url)
        val headers = JSONObject()
        // 默认头
        headers.put("User-Agent", UA)
        headers.put("Accept", "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8")
        headers.put("Accept-Language", "zh-CN,zh;q=0.9")
        if (referer.isNotBlank()) runCatching { headers.put("Referer", referer) }
        // 书源 header
        if (source != null && source.header.isNotBlank()) {
            runCatching { JSONObject(source.header) }.getOrNull()?.let { h ->
                h.keys().forEach { k -> if (h.optString(k).isNotBlank()) headers.put(k, h.optString(k)) }
            }
        }
        // 请求选项 headers
        opts.optJSONObject("headers")?.let { h ->
            h.keys().forEach { k -> if (h.optString(k).isNotBlank()) headers.put(k, h.optString(k)) }
        }
        headers.keys().forEach { k ->
            runCatching { hb.header(k, headers.optString(k)) }
        }
        if (method == "POST" || method == "PUT") {
            val ct = headers.optString("Content-Type").ifBlank { "application/x-www-form-urlencoded" }
            hb.method(method, body.toRequestBody(ct.toMediaTypeOrNull()))
        } else {
            hb.get()
        }
        try {
            clientFor(source).newCall(hb.build()).execute().use { resp ->
                val bytes = resp.body?.bytes() ?: ByteArray(0)
                if (!resp.isSuccessful) {
                    val snippet = String(bytes, 0, minOf(bytes.size, 1500), Charsets.UTF_8)
                    if (resp.code in 520..525) {
                        throw RuleException("HTTP ${resp.code}（站点源站不可用或维护中，非书源规则问题）")
                    }
                    val shield = resp.code == 403 || resp.code == 503
                    val cf = snippet.contains("Just a moment", true) || snippet.contains("cf-", true) || snippet.contains("challenge", true)
                    val hint = if (shield) "（站点可能启用了 Cloudflare / 人机验证，或需要登录）" else ""
                    throw RuleException("HTTP ${resp.code}${if (cf) " · 人机验证" else ""}$hint")
                }
                val charset = if (charsetOpt != null) {
                    runCatching { Charset.forName(charsetOpt) }.getOrDefault(Charsets.UTF_8)
                } else {
                    detectCharset(resp.header("Content-Type") ?: "", bytes)
                }
                return String(bytes, charset)
            }
        } catch (e: RuleException) {
            throw e
        } catch (e: SocketTimeoutException) {
            val t = (source?.respondTime ?: 15000).coerceIn(6000, 20000)
            throw RuleException("请求超时（${t / 1000} 秒）：站点响应过慢或当前网络无法访问")
        } catch (e: javax.net.ssl.SSLException) {
            throw RuleException("TLS/SSL 连接失败：站点可能限制非浏览器访问或证书异常")
        } catch (e: UnknownHostException) {
            throw RuleException("无法解析域名：${e.message ?: "未知主机"}")
        } catch (e: IOException) {
            throw RuleException("网络错误：${e.message ?: e.javaClass.simpleName}")
        } catch (e: IllegalArgumentException) {
            throw RuleException("地址或请求头不合法：${e.message ?: ""}")
        }
    }

    private fun decodeDataUri(uri: String): String {
        val comma = uri.indexOf(',')
        if (comma < 0) throw RuleException("无效的 data: 地址")
        val meta = uri.substring(5, comma)
        val payload = uri.substring(comma + 1)
        if (meta.contains("base64", true)) {
            val bytes = runCatching { Base64.getMimeDecoder().decode(payload) }.getOrNull()
                ?: throw RuleException("data: base64 解析失败")
            return String(bytes, Charsets.UTF_8)
        }
        return runCatching { java.net.URLDecoder.decode(payload, "UTF-8") }.getOrDefault(payload)
    }

    private fun detectCharset(contentType: String, bytes: ByteArray): Charset {
        val ctMatch = Regex("charset=([\\w\\-]+)", RegexOption.IGNORE_CASE).find(contentType)?.groupValues?.get(1)
        if (!ctMatch.isNullOrBlank()) runCatching { return Charset.forName(ctMatch) }
        val head = String(bytes, 0, minOf(bytes.size, 4096), Charsets.ISO_8859_1)
        val meta = Regex("charset\\s*=\\s*[\"']?([\\w\\-]+)", RegexOption.IGNORE_CASE).find(head)?.groupValues?.get(1)
        if (!meta.isNullOrBlank()) runCatching { return Charset.forName(meta) }
        return runCatching { Charset.forName(TxtParser.detectCharset(bytes)) }.getOrElse { Charsets.UTF_8 }
    }

    fun clear() {
        clients.clear()
    }
}
