package com.onebook.reader.ui.common

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import android.widget.ImageView
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * 书源远程封面加载：异步拉取图片，内存 LRU 缓存，失败或未加载时显示程序化占位封面。
 * 兼容开源阅读封面规则里的请求选项（`url,{"headers":{"Referer":"..."}}`）。
 * 通过 view.tag 记录当前绑定的 URL，避免列表复用导致的错位。
 */
object RemoteCover {
    private const val UA =
        "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36"

    private val cache = object : LruCache<String, Bitmap>(
        (Runtime.getRuntime().maxMemory() / 1024 / 10).toInt().coerceIn(4 * 1024, 24 * 1024)
    ) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.byteCount / 1024
    }

    private val client = OkHttpClient.Builder()
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .callTimeout(20, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val pool = Executors.newFixedThreadPool(8) { r ->
        Thread(r, "cover-load").apply { isDaemon = true }
    }
    private val main = Handler(Looper.getMainLooper())

    private data class CoverReq(val url: String, val headers: Map<String, String>)

    fun load(url: String, view: ImageView, placeholder: () -> Bitmap) {
        val req = parse(url)
        val key = req?.url.orEmpty()
        view.tag = key
        if (req == null) {
            view.setImageBitmap(placeholder())
            return
        }
        cache.get(key)?.let {
            view.setImageBitmap(it)
            return
        }
        // 先显示占位封面，避免复用视图残留旧图
        view.setImageBitmap(placeholder())
        pool.execute {
            // 并发绑定同一本书时复用已完成的缓存，避免重复请求
            val bmp = cache.get(key) ?: runCatching { fetch(req) }.getOrNull()
            main.post {
                if (view.tag == key) {
                    if (bmp != null) view.setImageBitmap(bmp) else view.setImageBitmap(placeholder())
                }
            }
        }
    }

    /** 拆出纯地址与 Legado 风格请求选项：`http://x/a.jpg,{"headers":{"Referer":"..."}}` */
    private fun parse(raw: String): CoverReq? {
        var u = raw.trim()
        if (u.isEmpty()) return null
        var headers = emptyMap<String, String>()
        val optIdx = u.indexOf(",{")
        if (optIdx > 0 && u.endsWith("}")) {
            val opt = u.substring(optIdx + 1)
            u = u.substring(0, optIdx).trim()
            runCatching {
                val h = JSONObject(opt).optJSONObject("headers")
                if (h != null) {
                    val map = LinkedHashMap<String, String>()
                    val keys = h.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        val v = h.optString(k)
                        if (v.isNotBlank()) map[k] = v
                    }
                    headers = map
                }
            }
        }
        if (u.startsWith("//")) u = "https:$u"
        if (!u.startsWith("http://", true) && !u.startsWith("https://", true)) return null
        return CoverReq(u, headers)
    }

    private fun fetch(req: CoverReq): Bitmap? {
        val builder = Request.Builder()
            .url(req.url)
            .header("User-Agent", UA)
            .header("Accept", "image/avif,image/webp,image/apng,image/*,*/*;q=0.8")
        req.headers.forEach { (k, v) ->
            if (!k.equals("User-Agent", true) && !k.equals("Accept", true)) builder.header(k, v)
        }
        client.newCall(builder.build()).execute().use { resp ->
            if (!resp.isSuccessful) return null
            val bytes = resp.body?.bytes() ?: return null
            if (bytes.isEmpty()) return null
            val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
            if (opts.outWidth <= 0 || opts.outHeight <= 0) return null
            // 封面在列表中仅约 100~180dp 宽，按 360px 采样即可
            var sample = 1
            while (opts.outWidth / (sample * 2) >= 360) sample *= 2
            val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
            val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts) ?: return null
            cache.put(req.url, bmp)
            return bmp
        }
    }
}
