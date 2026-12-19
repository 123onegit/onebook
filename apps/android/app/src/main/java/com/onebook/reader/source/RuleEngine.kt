package com.onebook.reader.source

import app.cash.quickjs.QuickJs
import com.google.gson.Gson
import org.json.JSONArray
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import java.util.Base64
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

class RuleException(message: String) : Exception(message)

/** 轻量 JSONPath：支持 $.a.b、[0]、[-1]、[*]、['key']、[start:end] 切片 */
object JsonPath {
    fun query(root: Any?, path: String): Any? = queryAll(root, path).firstOrNull()

    fun queryAll(root: Any?, path: String): List<Any?> {
        var p = path.trim()
        if (p.startsWith("$")) p = p.substring(1)
        val tokens = tokenize(p)
        var current: List<Any?> = listOf(root)
        for (t in tokens) {
            val next = ArrayList<Any?>()
            for (node in current) {
                when {
                    t == "[*]" || t == "[*].*" -> when (node) {
                        is JSONArray -> for (i in 0 until node.length()) next.add(node.opt(i))
                        is JSONObject -> node.keys().forEach { next.add(node.opt(it)) }
                        is List<*> -> next.addAll(node)
                        is Map<*, *> -> next.addAll(node.values)
                    }
                    t.startsWith("[") && t.endsWith("]") -> {
                        val inner = t.substring(1, t.length - 1).trim()
                        val arr = when (node) {
                            is JSONArray -> node
                            is List<*> -> JSONArray(node)
                            else -> null
                        }
                        if (arr != null && inner.contains(":")) {
                            val seg = inner.split(":")
                            val startRaw = seg.getOrNull(0)?.trim().orEmpty()
                            val endRaw = seg.getOrNull(1)?.trim().orEmpty()
                            var start = startRaw.toIntOrNull() ?: 0
                            var end = endRaw.toIntOrNull() ?: arr.length()
                            if (start < 0) start = arr.length() + start
                            if (end < 0) end = arr.length() + end
                            start = start.coerceIn(0, arr.length())
                            end = end.coerceIn(0, arr.length())
                            for (i in start until end) next.add(arr.opt(i))
                        } else if (arr != null) {
                            inner.toIntOrNull()?.let { idx ->
                                val i = if (idx < 0) arr.length() + idx else idx
                                if (i in 0 until arr.length()) next.add(arr.opt(i))
                            }
                        } else if (node is JSONObject) {
                            val key = inner.trim('\'', '"')
                            if (node.has(key)) next.add(node.opt(key))
                        }
                    }
                    else -> when (node) {
                        is JSONObject -> if (node.has(t)) next.add(node.opt(t))
                        is Map<*, *> -> if (node.containsKey(t)) next.add(node[t])
                        is JSONArray -> {
                            // 隐式展开数组，兼容 $.books.name 这类写法
                            for (i in 0 until node.length()) {
                                val item = node.opt(i)
                                if (item is JSONObject && item.has(t)) next.add(item.opt(t))
                            }
                        }
                        is List<*> -> for (item in node) {
                            if (item is Map<*, *> && item.containsKey(t)) next.add(item[t])
                        }
                    }
                }
            }
            current = next
        }
        return current
    }

    private fun tokenize(path: String): List<String> {
        val out = ArrayList<String>()
        var i = 0
        val sb = StringBuilder()
        while (i < path.length) {
            val c = path[i]
            when (c) {
                '.' -> { if (sb.isNotEmpty()) { out.add(sb.toString()); sb.setLength(0) }; i++ }
                '[' -> {
                    if (sb.isNotEmpty()) { out.add(sb.toString()); sb.setLength(0) }
                    val end = path.indexOf(']', i)
                    if (end < 0) { i++ } else { out.add(path.substring(i, end + 1)); i = end + 1 }
                }
                else -> { sb.append(c); i++ }
            }
        }
        if (sb.isNotEmpty()) out.add(sb.toString())
        return out
    }
}

/** JS 执行上下文：书源 jsLib、书源变量、书籍/章节信息 */
data class JsHost(
    val source: BookSource? = null,
    val baseUrl: String = "",
    val bookUrl: String = "",
    val bookName: String = "",
    val chapterTitle: String = "",
    val chapterUrl: String = "",
    val extra: Map<String, String> = emptyMap(),
)

/**
 * QuickJS 沙箱（设计 §3.3）：单线程复用、超时保护。
 * 兼容开源阅读 JS 环境子集：source / java / cookie / cache / Map / book / chapter、jsLib，
 * 并通过「同步请求中断 → Kotlin 侧 OkHttp 拉取 → 重放脚本」桥接 java.ajax。
 */
object JsSandbox {
    private val lock = Any()
    @Volatile private var engine: QuickJs? = null
    @Volatile private var loadedLibKey: String? = null
    @Volatile private var executor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "rule-js").apply { isDaemon = true }
    }
    private val gson = Gson()
    private val sourceVars = ConcurrentHashMap<String, MutableMap<String, String>>()

    fun varsOf(source: BookSource?): MutableMap<String, String> =
        if (source == null) LinkedHashMap()
        else sourceVars.getOrPut(source.url) { java.util.Collections.synchronizedMap(LinkedHashMap()) }

    @Synchronized
    fun eval(
        code: String,
        vars: Map<String, String> = emptyMap(),
        result: String = "",
        host: JsHost = JsHost(),
        srcRaw: String? = null,
    ): String {
        val cleaned = code.trim().let {
            if (it.startsWith("<js>")) it.removePrefix("<js>").removeSuffix("</js>") else it
        }
        if (cleaned.isBlank()) return result
        val sVars = varsOf(host.source)
        val cache = LinkedHashMap<String, String>()
        val bridge = JsHostBridge()
        val deadline = System.currentTimeMillis() + 20000
        var outText = ""
        // jsLib 只在（重新）创建引擎后的第一次求值时注入全局域，之后复用全局函数，避免 const/let 重复声明
        val libKey = (host.source?.url ?: "") + "#" + (host.source?.jsLib?.hashCode() ?: 0)
        var libPending = false
        if (loadedLibKey != libKey) {
            resetEngine()
            loadedLibKey = libKey
            libPending = true
        }
        val variants = ArrayList<Pair<Boolean, String>>() // (evalMode, code)
        variants.add(false to cleaned)
        val withRet = withLastExpressionReturn(cleaned)
        if (withRet != cleaned) variants.add(false to withRet)
        variants.add(true to cleaned)
        var vi = 0
        var rounds = 0
        while (rounds < 44) {
            rounds++
            if (System.currentTimeMillis() > deadline) throw RuleException("书源 JS 执行超时（规则总耗时上限 20 秒）")
            val (evalMode, body) = variants[vi]
            val includeLib = libPending
            libPending = false
            val script = buildScript(body, vars, result, srcRaw ?: result, host, sVars.toMap(), cache, evalMode, includeLib)
            val raw = evaluateWithTimeout(script, 3000)
            val sep = raw.indexOf('\u0002')
            val value = if (sep >= 0) raw.substring(0, sep) else raw
            val sVarsJson = if (sep >= 0) raw.substring(sep + 1) else ""
            if (value.startsWith("\u0003")) { // 错误标记
                val msg = value.substring(1)
                val ajax = Regex("__YD_AJAX__([A-Za-z0-9+/=_-]+)__END__").find(msg)
                if (ajax != null) {
                    val key = decodeMarker(ajax.groupValues[1])
                    val parts = key.split("\u0001")
                    val url = parts.getOrElse(0) { "" }
                    val opts = parts.getOrNull(1)
                    val resp = runCatching { SourceHttp.ajax(host.source, url, opts) }
                    cache[key] = if (resp.isSuccess) resp.getOrThrow() else "\u0000ERR\u0000" + (resp.exceptionOrNull()?.message ?: "请求失败")
                    continue
                }
                val hostCall = Regex("__YD_HOST__([A-Za-z0-9+/=_-]+)__END__").find(msg)
                if (hostCall != null) {
                    val key = decodeMarker(hostCall.groupValues[1])
                    if (key.isEmpty()) {
                        if (vi < variants.lastIndex) { vi++; continue }
                        throw RuleException("JS 宿主调用失败")
                    }
                    val resp = runCatching { bridge.call(key) }
                    cache["H:$key"] = if (resp.isSuccess) resp.getOrThrow() else "\u0000ERR\u0000" + (resp.exceptionOrNull()?.message ?: "宿主调用失败")
                    continue
                }
                val uns = Regex("__YD_UNSUPPORTED__([\\s\\S]*?)__END__").find(msg)
                if (uns != null) {
                    throw RuleException(uns.groupValues[1].ifBlank { "该书源使用了当前版本暂不支持的 JS 能力" })
                }
                // 某些书源规则直接写裸 return / 仅表达式，换一种包装方式重试
                if (vi < variants.lastIndex) { vi++; continue }
                val detail = cleanJsError(msg)
                if (Regex("^(该书源|JS 引用了|网络错误|HTTP \\d{3}|请求超时|无法解析域名|TLS/SSL|CSS 选择器|该请求需要内置网页|当前版本暂不支持)").containsMatchIn(detail)) {
                    throw RuleException(detail)
                }
                throw RuleException("JS 执行错误：$detail")
            }
            // 回写书源变量
            if (sVarsJson.isNotBlank()) {
                runCatching {
                    val o = JSONObject(sVarsJson)
                    val keys = o.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        val v = o.optString(k)
                        if (v.isNotEmpty() || sVars.containsKey(k)) sVars[k] = v
                    }
                }
            }
            if (value == "undefined" && vi < variants.lastIndex) {
                vi++
                continue
            }
            outText = if (value == "undefined") "" else value
            break
        }
        if (outText.isEmpty() && System.currentTimeMillis() > deadline) throw RuleException("书源 JS 执行超时（规则总耗时上限 20 秒）")
        return outText
    }

    private fun evaluateWithTimeout(script: String, timeoutMs: Long): String {
        val task = executor.submit(Callable<String> {
            try {
                val q = engine ?: QuickJs.create().also { engine = it }
                val r = q.evaluate(script)
                var out = when (r) {
                    null -> "undefined"
                    is Double -> if (r == r.toLong().toDouble()) r.toLong().toString() else r.toString()
                    is Map<*, *> -> (r["__ydHtml"] ?: r["__ydhtml"])?.toString() ?: gson.toJson(r)
                    is List<*> -> gson.toJson(r)
                    else -> r.toString()
                }
                val sv = runCatching { q.evaluate("typeof __ydSV === 'string' ? __ydSV : ''") }.getOrNull()?.toString() ?: ""
                if (out.startsWith("__YD_ERR__")) out else out + "\u0002" + sv
            } catch (e: Throwable) {
                val m = e.message ?: e.javaClass.simpleName
                if (m.contains("__YD_AJAX__") || m.contains("__YD_UNSUPPORTED__") || m.contains("__YD_HOST__")) "\u0003" + m
                else "\u0003__YD_ERR__" + m
            }
        })
        return try {
            val out = task.get(timeoutMs, TimeUnit.MILLISECONDS)
            // JS 层 try/catch 捕获的错误也交回 eval 循环统一处理（记日志、尝试其它包装方式）
            out
        } catch (e: TimeoutException) {
            task.cancel(true)
            resetEngine()
            throw RuleException("JS 执行超时（上限 ${timeoutMs}ms）")
        }
    }

    private fun resetEngine() {
        synchronized(lock) {
            runCatching { engine?.close() }
            engine = null
            loadedLibKey = null
            executor = Executors.newSingleThreadExecutor { r -> Thread(r, "rule-js").apply { isDaemon = true } }
        }
    }

    private fun cleanJsError(msg: String): String {
        var s = msg.replace(Regex("__YD_AJAX__[A-Za-z0-9+/=_-]+__END__"), "（JS 网络请求）")
        s = s.replace(Regex("__YD_HOST__[A-Za-z0-9+/=_-]+__END__"), "（JS 页面解析）")
        s = s.replace("__YD_ERR__", "")
        val first = s.lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() } ?: s.trim()
        // 网络/站点类错误只保留原因本身，不附带 JS 堆栈
        if (Regex("^(网络错误|HTTP \\d{3}|请求超时|无法解析域名|TLS/SSL|CSS 选择器语法错误|该书源|该请求需要内置网页|当前版本暂不支持)").containsMatchIn(first)) {
            return first.take(200)
        }
        if (Regex("'?Packages'?\\s+is not defined").containsMatchIn(first)) {
            return "该书源依赖开源阅读的高级 JS 接口（Packages.*：Java 类 / 加解密 / 本地能力），当前版本暂不支持"
        }
        val nd = Regex("'([^']+)'\\s+is not defined").find(first)
        if (nd != null) {
            return "JS 引用了当前环境不支持的对象「${nd.groupValues[1]}」"
        }
        // 保留后续堆栈信息（若有），便于定位是哪个函数/哪一行报错
        val compact = s.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.joinToString(" | ")
        return compact.take(300)
    }

    private fun buildScript(
        code: String,
        vars: Map<String, String>,
        result: String,
        srcRaw: String,
        host: JsHost,
        sVars: Map<String, String>,
        cache: Map<String, String>,
        evalMode: Boolean = false,
        includeLib: Boolean = false,
    ): String {
        val g = gson
        val sb = StringBuilder(8192)
        // 顶层用 var / function 声明（重复求值允许重声明），规则代码自身包在函数作用域里隔离
        // jsLib 只在引擎新建后的首次求值中注入全局域：其顶层 function 必须成为全局属性，
        // 书源规则里的 this.xxx()（如 this.getHeaderMap()/this.Map()）才能正常工作。
        sb.append("var __ydSV = '';\n")
        sb.append("var __svars = ").append(g.toJson(sVars)).append(";\n")
        sb.append("var __acache = ").append(g.toJson(cache)).append(";\n")
        sb.append("var __srcUrl = ").append(g.toJson(host.source?.url ?: "")).append(";\n")
        sb.append("var __book = { bookUrl: ").append(g.toJson(host.bookUrl))
            .append(", name: ").append(g.toJson(host.bookName))
            .append(", getVariable: function(){ return ''; }, putVariable: function(){}, getVariableMap: function(){ return {}; } };\n")
        sb.append("var __chapter = { title: ").append(g.toJson(host.chapterTitle))
            .append(", url: ").append(g.toJson(host.chapterUrl)).append(" };\n")
        sb.append(JS_PRELUDE)
        sb.append("\ntry { source.bookSourceName = ").append(g.toJson(host.source?.name ?: ""))
            .append("; source.bookSourceComment = ").append(g.toJson(host.source?.comment ?: ""))
            .append("; source.bookSourceGroup = ").append(g.toJson(host.source?.group ?: "")).append("; } catch(e){}\n")
        val jsLib = host.source?.jsLib.orEmpty()
        if (includeLib && jsLib.isNotBlank()) {
            sb.append("\n/* ---- 书源 jsLib ---- */\n").append(jsLib).append("\n/* ---- jsLib end ---- */\n")
        }
        // 变量声明
        sb.append("var result = ").append(g.toJson(result)).append(";\n")
        // 列表型规则（如 $.items[:10] <js>...）在 Legado 里 result 是 List，这里转成数组以支持 .toArray()/.size()
        sb.append("if (typeof result === 'string' && result.charAt(0) === '[') { try { var __ydArr = JSON.parse(result); if (Array.isArray(__ydArr)) result = __ydArr; } catch (__e2) {} }\n")
        sb.append("var __ydResultInit = result;\n")
        sb.append("var src = ").append(g.toJson(srcRaw)).append(";\n")
        sb.append("var baseUrl = ").append(g.toJson(host.baseUrl)).append(";\n")
        sb.append("var $ = null; try { $ = JSON.parse(result); } catch (__e) {}\n")
        val declared = HashSet<String>()
        val allVars = LinkedHashMap<String, String>()
        allVars.putAll(host.extra)
        allVars.putAll(vars)
        allVars.forEach { (k, v) ->
            if (k in setOf("result", "src", "srcRaw", "baseUrl", "$", "source", "java", "cookie", "cache", "book", "chapter", "Map", "globalThis", "org", "Packages")) return@forEach
            if (k.matches(Regex("[A-Za-z_$][A-Za-z0-9_$]*")) && declared.add(k)) {
                sb.append("var ").append(k).append(" = ").append(g.toJson(v)).append(";\n")
            }
        }
        sb.append("var __ydRet, __ydJSERR = '';\n")
        sb.append("try {\n")
        if (evalMode) {
            // 直接 eval：拿到脚本的 completion value（兼容 if/else 分支里最后一条表达式）
            sb.append("__ydRet = (function(){ return __ydOut(eval(").append(g.toJson(code)).append(")); })();\n")
        } else {
            sb.append("__ydRet = (function(){\n").append(code).append("\n})();\n")
        }
        sb.append("if (__ydRet === undefined && result !== __ydResultInit) __ydRet = result;\n")
        sb.append("} catch (__ydE) {\n")
        sb.append("  var __ydEMsg = String((__ydE && __ydE.message) || '');\n")
        sb.append("  var __ydMsg = (__ydEMsg ? __ydEMsg + '\\n' : '') + String((__ydE && __ydE.stack) || __ydE);\n")
        sb.append("  if (__ydEMsg.indexOf('__YD_') >= 0) throw __ydE;\n")
        sb.append("  __ydJSERR = __ydMsg;\n")
        sb.append("}\n")
        sb.append("__ydSV = JSON.stringify(__svars);\n")
        sb.append("(__ydJSERR ? ('\\u0003__YD_ERR__' + __ydJSERR) : __ydOut(__ydRet));")
        return sb.toString()
    }

    /** Legado 的 JS 规则常把最后一个表达式当结果（无 return），这里补上 return */
    private fun withLastExpressionReturn(code: String): String {
        val trimmed = code.trimEnd()
        if (trimmed.isEmpty()) return code
        val lines = trimmed.lines()
        val lastIdx = lines.indexOfLast { it.isNotBlank() }
        if (lastIdx < 0) return code
        val rawLine = lines[lastIdx].trim()
        val line = rawLine.trimEnd(';').trimEnd()
        if (line.isEmpty()) return code
        val first = line.takeWhile { it.isLetter() }
        if (first in setOf("var", "let", "const", "function", "if", "for", "while", "switch", "try", "return", "throw", "else", "do")) return code
        if (line.startsWith("}") || line.startsWith("{") || line.startsWith("//") || line.startsWith("/*") || line.endsWith("{")) return code
        val before = lines.subList(0, lastIdx).joinToString("\n")
        return "$before\nreturn __ydOut(($line));"
    }

    private fun decodeMarker(s: String): String {
        return try {
            String(Base64.getUrlDecoder().decode(s), Charsets.UTF_8)
        } catch (e: Exception) {
            try { String(Base64.getDecoder().decode(s), Charsets.UTF_8) } catch (e2: Exception) { "" }
        }
    }

    private val JS_PRELUDE = """
var __B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
function __b64enc(str){ str = unescape(encodeURIComponent(String(str))); var out='', i=0; while(i<str.length){ var c1=str.charCodeAt(i++), c2=str.charCodeAt(i++), c3=str.charCodeAt(i++); var n=(c1<<16)|((isNaN(c2)?0:c2)<<8)|(isNaN(c3)?0:c3); out+=__B64.charAt((n>>18)&63)+__B64.charAt((n>>12)&63)+(isNaN(c2)?'=':__B64.charAt((n>>6)&63))+(isNaN(c3)?'=':__B64.charAt(n&63)); } return out; }
function __b64dec(str){ str=String(str).replace(/[^A-Za-z0-9+/=]/g,''); var out='', i=0; while(i<str.length){ var h1=__B64.indexOf(str.charAt(i++)), h2=__B64.indexOf(str.charAt(i++)), h3=__B64.indexOf(str.charAt(i++)), h4=__B64.indexOf(str.charAt(i++)); var n=(h1<<18)|(h2<<12)|((h3<0?0:h3)<<6)|(h4<0?0:h4); out+=String.fromCharCode((n>>16)&255); if(h3>=0) out+=String.fromCharCode((n>>8)&255); if(h4>=0) out+=String.fromCharCode(n&255); } try { return decodeURIComponent(escape(out)); } catch(e){ return out; } }
function __utf8(s){ return unescape(encodeURIComponent(String(s))); }
function __unutf8(s){ try { return decodeURIComponent(escape(String(s))); } catch(e) { return String(s); } }
var __ck = {};
var cookie = {
  getCookie: function(u){ return __ck[String(u)] || ''; },
  getKey: function(u, k){ var s = __ck[String(u)] || ''; var m = s.match(new RegExp('(?:^|;\\s*)' + k + '=([^;]*)')); return m ? m[1] : ''; },
  removeCookie: function(u){ delete __ck[String(u)]; },
  replaceCookie: function(u, v){ __ck[String(u)] = String(v); },
  setCookie: function(u, v){ __ck[String(u)] = String(v); },
  putCookie: function(){}
};
var cache = { get: function(k){ return __svars['cache:'+k]; }, put: function(k, v){ __svars['cache:'+k] = String(v); }, delete: function(k){ delete __svars['cache:'+k]; } };
function __ydAjax(url, opts){
  var o = opts ? (typeof opts === 'string' ? opts : JSON.stringify(opts)) : '';
  var key = String(url) + '\u0001' + o;
  if (__acache.hasOwnProperty(key)) {
    var r = __acache[key];
    if (typeof r === 'string' && r.indexOf('\u0000ERR\u0000') === 0) throw new Error(r.slice(5));
    return r;
  }
  throw new Error('__YD_AJAX__' + __b64enc(key) + '__END__');
}
function __ydGetString(rule){
  var r = String(rule == null ? '' : rule).trim();
  var o = null;
  try { o = (typeof result === 'object' && result) ? result : JSON.parse(String(result)); } catch(e) {}
  if (o == null) throw new Error('__YD_UNSUPPORTED__在 JS 中执行页面规则 java.getString__END__');
  if (r.indexOf('$') === 0) {
    var path = r.replace(/^\$\.?/, '').split('.');
    var cur = o;
    for (var i=0;i<path.length;i++){
      var p = path[i];
      if (!p) continue;
      var m = p.match(/^([^\[]*)\[(\d+|\*)\]/);
      if (m) {
        if (m[1] && cur != null) cur = cur[m[1]];
        if (cur == null) return '';
        if (m[2] === '*') return cur;
        cur = cur[Number(m[2])];
      } else if (cur != null) cur = cur[p];
    }
    if (cur == null) return '';
    return typeof cur === 'object' ? JSON.stringify(cur) : String(cur);
  }
  if (o != null && Object.prototype.hasOwnProperty.call(o, r)) {
    var v = o[r];
    return v == null ? '' : (typeof v === 'object' ? JSON.stringify(v) : String(v));
  }
  throw new Error('__YD_UNSUPPORTED__在 JS 中执行页面规则 java.getString__END__');
}
var java = {
  ajax: function(url, opts){ return __ydAjax(url, opts); },
  ajaxAll: function(urls){ var out = []; var list = urls || []; for (var i = 0; i < list.length; i++) { (function(u){ out.push({ body: function(){ return __ydAjax(u); }, url: function(){ return String(u).split(',')[0]; } }); })(list[i]); } return out; },
  get: function(k){ return __svars[String(k)]; },
  put: function(k, v){ __svars[String(k)] = String(v); },
  log: function(){}, logType: function(){}, toast: function(){}, longToast: function(){},
  refreshExplore: function(){}, open: function(){}, openUrl: function(){}, copy: function(){},
  encodeURI: function(s){ return encodeURIComponent(String(s)); },
  base64Encode: function(s){ return __b64enc(s); },
  base64Decode: function(s){ return __b64dec(s); },
  hexDecodeToString: function(s){ var h=String(s||'').replace(/[^0-9a-fA-F]/g,''); var out=''; for(var i=0;i+1<h.length;i+=2){ out+=String.fromCharCode(parseInt(h.substr(i,2),16)); } return __unutf8(out); },
  hexEncodeToString: function(s){ var b=__utf8(s); var out=''; for(var i=0;i<b.length;i++){ var c=b.charCodeAt(i).toString(16); out += c.length<2?'0'+c:c; } return out; },
  getWebViewUA: function(){ return 'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36'; },
  androidId: function(){ return 'onebook-android'; },
  md5Encode: function(s){ return __ydHost('md5', [String(s == null ? '' : s)]); },
  md5Encode16: function(s){ return __ydHost('md5', [String(s == null ? '' : s)]).substring(8, 24); },
  setContent: function(html){ return __ydHost('setContent', [String(html == null ? '' : html)]); },
  getElement: function(rule){ return __ydElFromJson(__ydHost('getElement', [String(rule == null ? '' : rule)])); },
  timeFormatUTC: function(s){ return String(s == null ? '' : s); },
  timeFormat: function(s){ var d = new Date(Number(s) || s); return isNaN(d.getTime()) ? String(s) : d.toLocaleString(); },
  htmlFormat: function(s){ return String(s == null ? '' : s); },
  getString: function(rule){ return __ydGetString(rule); },
  startBrowserAwait: function(){ throw new Error('__YD_UNSUPPORTED__浏览器验证（网页 / Cloudflare 盾）__END__'); },
  startBrowser: function(){ throw new Error('__YD_UNSUPPORTED__浏览器验证（网页 / Cloudflare 盾）__END__'); },
  showBrowser: function(){ throw new Error('__YD_UNSUPPORTED__浏览器验证（网页 / Cloudflare 盾）__END__'); },
  webView: function(){ throw new Error('__YD_UNSUPPORTED__内置网页（webView）__END__'); },
  getVerificationCode: function(){ throw new Error('__YD_UNSUPPORTED__图片验证码识别（getVerificationCode）__END__'); },
  createSymmetricCrypto: function(){ throw new Error('__YD_UNSUPPORTED__加密接口（createSymmetricCrypto）__END__'); },
  upLoginData: function(){}, reLoginView: function(){},
  getCookie: function(u){ return cookie.getCookie(u); },
  replaceCookie: function(u, v){ cookie.replaceCookie(u, v); }
};
var source = {
  getKey: function(){ return __srcUrl; },
  getUrl: function(){ return __srcUrl; },
  getVariable: function(){ return __svars['__variable'] || ''; },
  setVariable: function(v){ __svars['__variable'] = String(v); },
  getLoginInfoMap: function(){ try { return JSON.parse(__svars['__login'] || '{}') || {}; } catch(e) { return {}; } },
  getLoginInfo: function(k){ var m = source.getLoginInfoMap(); return m && m[k]; },
  putLoginInfo: function(v){ try { __svars['__login'] = (typeof v === 'string') ? v : JSON.stringify(v); } catch(e) {} },
  getLoginHeader: function(){ return __svars['__loginHeader'] || ''; },
  putLoginHeader: function(v){ __svars['__loginHeader'] = String(v); },
  removeLoginHeader: function(){ delete __svars['__loginHeader']; },
  upLoginData: function(){},
  put: function(k, v){ __svars['src:' + k] = String(v); },
  get: function(k){ if (String(k) === 'url' || String(k) === 'bookSourceUrl') return __srcUrl; return __svars['src:' + k]; },
  putVariable: function(k, v){ __svars['src:' + k] = String(v); },
  bookSourceUrl: __srcUrl,
  bookSourceName: '',
  bookSourceComment: ''
};
if (typeof Map !== 'function') { var Map = function(k){ var m = source.getLoginInfoMap(); if (k == null) return m; var v = m && (m.get ? m.get(k) : m[k]); if ((v === null || v === undefined || String(v) === '') && source.get) { try { v = source.get(k); } catch(e) {} } return (v === null || v === undefined) ? '' : String(v); }; }
var __global = (typeof globalThis !== 'undefined') ? globalThis : (function(){ return this; })();
try { __global.source = source; __global.java = java; __global.cookie = cookie; __global.cache = cache; __global.book = __book; __global.chapter = __chapter; } catch(e) {}
/* ---- 同步宿主桥（org.jsoup / md5 / setContent）：中断 → Kotlin 执行 → 重放 ---- */
function __ydHost(op, args){
  var key = op + '\u0001' + JSON.stringify(args || []);
  var ck = 'H:' + key;
  if (__acache.hasOwnProperty(ck)) {
    var r = __acache[ck];
    if (typeof r === 'string' && r.indexOf('\u0000ERR\u0000') === 0) throw new Error(r.slice(5));
    return r;
  }
  throw new Error('__YD_HOST__' + __b64enc(key) + '__END__');
}
function __ydOut(v){ if (v && typeof v === 'object' && typeof v.__ydHtml === 'string') return v.__ydHtml; return v; }
if (!Array.prototype.toArray) { Array.prototype.toArray = function(){ return this.slice(); }; }
if (!Array.prototype.size) { Array.prototype.size = function(){ return this.length; }; }
if (!Array.prototype.get) { Array.prototype.get = function(i){ return this[i]; }; }
function YdElement(handle, html){ this._h = handle; this.__ydHtml = html || ''; }
YdElement.prototype.text = function(){ return __ydHost('el.text', [this._h]); };
YdElement.prototype.ownText = function(){ return __ydHost('el.ownText', [this._h]); };
YdElement.prototype.html = function(){ return __ydHost('el.html', [this._h]); };
YdElement.prototype.outerHtml = function(){ return __ydHost('el.outerHtml', [this._h]); };
YdElement.prototype.attr = function(n){ return __ydHost('el.attr', [this._h, String(n)]); };
YdElement.prototype.hasAttr = function(n){ return __ydHost('el.hasAttr', [this._h, String(n)]) === 'true'; };
YdElement.prototype.select = function(s){ return __ydElsFromJson(__ydHost('el.select', [this._h, String(s)])); };
YdElement.prototype.children = function(){ return __ydElsFromJson(__ydHost('el.children', [this._h])); };
YdElement.prototype.parent = function(){ return __ydElFromJson(__ydHost('el.parent', [this._h])); };
YdElement.prototype.toString = function(){ return this.__ydHtml || ''; };
function __ydElFromJson(s){ if (!s || s === 'null' || s === 'undefined') return null; var o = JSON.parse(s); return new YdElement(o.handle, o.html); }
function YdElements(handle, html){ this._h = handle; this.__ydHtml = html || ''; }
function __ydElsFromJson(s){ if (!s || s === 'null' || s === 'undefined') return new YdElements('', ''); var o = JSON.parse(s); return new YdElements(o.handle, o.html); }
YdElements.prototype.size = function(){ return Number(__ydHost('els.size', [this._h])); };
YdElements.prototype.length = function(){ return this.size(); };
YdElements.prototype.text = function(){ return __ydHost('els.text', [this._h]); };
YdElements.prototype.html = function(){ return __ydHost('els.outerHtml', [this._h]); };
YdElements.prototype.outerHtml = function(){ return __ydHost('els.outerHtml', [this._h]); };
YdElements.prototype.first = function(){ return __ydElFromJson(__ydHost('els.get', [this._h, '0'])); };
YdElements.prototype.last = function(){ return __ydElFromJson(__ydHost('els.last', [this._h])); };
YdElements.prototype.get = function(i){ return __ydElFromJson(__ydHost('els.get', [this._h, String(i)])); };
YdElements.prototype.eq = function(i){ var e = this.get(i); return e ? new YdElements(e._h, e.__ydHtml) : new YdElements('', ''); };
YdElements.prototype.attr = function(n){ return __ydHost('els.attr', [this._h, String(n)]); };
YdElements.prototype.eachText = function(){ return __ydHost('els.text', [this._h]).split('\n'); };
YdElements.prototype.toString = function(){ return this.__ydHtml || ''; };
function YdDocument(handle, html){ this._h = handle; this.__ydHtml = html || ''; }
YdDocument.prototype.text = function(){ return __ydHost('doc.text', [this._h]); };
YdDocument.prototype.html = function(){ return __ydHost('doc.html', [this._h]); };
YdDocument.prototype.select = function(s){ return __ydElsFromJson(__ydHost('doc.select', [this._h, String(s)])); };
YdDocument.prototype.toString = function(){ return this.__ydHtml || ''; };
var org = { jsoup: { Jsoup: {
  parse: function(html){ var h = String(html == null ? '' : html); return new YdDocument(__ydHost('jsoup.parse', [h]), h); },
  parseBodyFragment: function(html){ var h = String(html == null ? '' : html); return new YdDocument(__ydHost('jsoup.parseBody', [h]), h); }
} } };
""".trimIndent()
}

/** JS DOM 宿主桥：把 org.jsoup / md5 / setContent 等调用交给 Kotlin 侧真实实现 */
private class JsHostBridge {
    private val objs = HashMap<String, Any>()
    private var seq = 0
    private var contentDoc: org.jsoup.nodes.Document? = null

    fun call(key: String): String {
        val op = key.substringBefore('\u0001')
        val argStr = key.substringAfter('\u0001', "")
        val args = runCatching { JSONArray(argStr.ifBlank { "[]" }) }.getOrElse { JSONArray() }
        return when (op) {
            "jsoup.parse" -> put(Jsoup.parse(args.optString(0, "")))
            "jsoup.parseBody" -> put(Jsoup.parseBodyFragment(args.optString(0, "")))
            "doc.text" -> element(args.optString(0)).text()
            "doc.html" -> element(args.optString(0)).html()
            "doc.select" -> selectJson(element(args.optString(0)), args.optString(1))
            "el.select" -> selectJson(element(args.optString(0)), args.optString(1))
            "el.children" -> put(element(args.optString(0)).children().toList())
            "el.parent" -> {
                val p = element(args.optString(0)).parent()
                if (p == null) "null" else objJson(put(p), p.outerHtml())
            }
            "el.text" -> element(args.optString(0)).text()
            "el.ownText" -> element(args.optString(0)).ownText()
            "el.html" -> element(args.optString(0)).html()
            "el.outerHtml" -> element(args.optString(0)).outerHtml()
            "el.attr" -> element(args.optString(0)).attr(args.optString(1))
            "el.hasAttr" -> element(args.optString(0)).hasAttr(args.optString(1)).toString()
            "els.size" -> list(args.optString(0)).size.toString()
            "els.text" -> list(args.optString(0)).joinToString("\n") { it.text().trim() }.trim()
            "els.outerHtml" -> list(args.optString(0)).joinToString("\n") { it.outerHtml() }
            "els.attr" -> list(args.optString(0)).firstOrNull()?.attr(args.optString(1)).orEmpty()
            "els.get" -> {
                val l = list(args.optString(0))
                val i = args.optString(1).toIntOrNull() ?: 0
                val e = l.getOrNull(i)
                if (e == null) "null" else objJson(put(e), e.outerHtml())
            }
            "els.last" -> {
                val e = list(args.optString(0)).lastOrNull()
                if (e == null) "null" else objJson(put(e), e.outerHtml())
            }
            "md5" -> md5Hex(args.optString(0))
            "setContent" -> {
                contentDoc = Jsoup.parse(args.optString(0, ""))
                ""
            }
            "getElement" -> {
                val doc = contentDoc ?: throw RuleException("java.getElement 需先调用 java.setContent")
                val e = RuleEngine.selectFirstElement(args.optString(0), doc)
                    ?: throw RuleException("java.getElement 未命中：${args.optString(0).take(40)}")
                objJson(put(e), e.outerHtml())
            }
            else -> throw RuleException("当前版本暂不支持的 JS 页面操作：${op.take(40)}")
        }
    }

    private fun put(o: Any): String {
        seq++
        val h = "h$seq"
        objs[h] = o
        return h
    }

    private fun element(h: String): Element =
        objs[h] as? Element ?: throw RuleException("JS DOM 对象已失效")

    private fun list(h: String): List<Element> = when (val o = objs[h]) {
        is List<*> -> o.filterIsInstance<Element>()
        is Element -> listOf(o)
        else -> throw RuleException("JS DOM 节点集合已失效")
    }

    private fun objJson(handle: String, html: String): String =
        JSONObject().put("handle", handle).put("html", html).toString()

    private fun selectJson(el: Element, sel: String): String {
        val es = try {
            el.select(sel)
        } catch (e: Exception) {
            throw RuleException("CSS 选择器语法错误：${sel.take(80)}")
        }
        val handle = put(es.toList())
        return objJson(handle, es.joinToString("\n") { it.outerHtml() })
    }

    private fun md5Hex(s: String): String {
        val d = java.security.MessageDigest.getInstance("MD5").digest(s.toByteArray(Charsets.UTF_8))
        return d.joinToString("") { "%02x".format(it) }
    }
}

/**
 * 规则执行引擎（设计 §3.3）：兼容开源阅读（Legado）书源规则语法。
 * 支持：CSS / 默认 JSoup 规则（class. tag. id. text. children、索引、!排除）、XPath（基础）、
 * JSONPath、@js / <js>、{{模板}}、##正则替换、||备选、&&合并，以及 result / src / baseUrl 上下文。
 */
object RuleEngine {

    private val ATTR_NAMES = setOf(
        "text", "owntext", "html", "all", "outerhtml", "textnodes",
        "href", "src", "value", "content", "alt", "title", "datetime",
        "data-original", "data-src", "data-lazy-src", "data-srcset", "srcset",
        "action", "poster", "placeholder", "aria-label",
    )

    fun fillTemplate(tpl: String, vars: Map<String, String>): String =
        Regex("\\{\\{\\s*([\\w.]+)\\s*\\}\\}").replace(tpl) { m -> vars[m.groupValues[1]] ?: m.value }

    /** 构建 URL / 发现页地址模板：支持 {{key}}（自动编码）、{{page}} 与任意 JS 片段 */
    fun fillUrlTemplate(tpl: String, vars: Map<String, String>, source: BookSource?, baseUrl: String): String {
        val raw = tpl.trim()
        if (raw.isEmpty()) return ""
        val js = parseJsRule(raw)
        if (js != null && js.prefix.isBlank() && js.tail.isBlank()) {
            return JsSandbox.eval(js.code, vars, "", hostOf(source, baseUrl, vars), srcRaw = "").trim()
        }
        val out = StringBuilder()
        var i = 0
        while (i < raw.length) {
            val open = raw.indexOf("{{", i)
            if (open < 0) { out.append(raw.substring(i)); break }
            out.append(raw.substring(i, open))
            val close = raw.indexOf("}}", open + 2)
            if (close < 0) { out.append(raw.substring(open)); break }
            val inner = raw.substring(open + 2, close).trim()
            out.append(evalUrlBlock(inner, vars, source, baseUrl))
            i = close + 2
        }
        return out.toString().trim()
    }

    private fun evalUrlBlock(inner0: String, vars: Map<String, String>, source: BookSource?, baseUrl: String): String {
        val inner = inner0.trim()
        if (inner.isEmpty()) return ""
        // 简单变量
        if (inner.matches(Regex("[A-Za-z_][A-Za-z0-9_]*")) && vars.containsKey(inner)) {
            val v = vars[inner] ?: ""
            return if (inner == "key") java.net.URLEncoder.encode(v, "UTF-8") else v
        }
        // 纯字面量
        if (inner == "true" || inner == "false") return inner
        // `key;java.put("key",key)` 这类“变量;语句”写法：取变量值
        val leading = Regex("^([A-Za-z_][A-Za-z0-9_]*)\\s*;").find(inner)
        if (leading != null) {
            val name = leading.groupValues[1]
            if (vars.containsKey(name)) {
                val v = vars[name] ?: ""
                // 先执行剩余语句（如 java.put 记录变量），再返回变量值
                val rest = inner.substring(leading.range.last + 1).trim()
                if (rest.isNotEmpty()) {
                    runCatching { JsSandbox.eval(rest, vars + ("baseUrl" to baseUrl), "", hostOf(source, baseUrl, vars), srcRaw = "") }
                }
                return if (name == "key") java.net.URLEncoder.encode(v, "UTF-8") else v
            }
        }
        // JS 片段：失败时抛出真实原因（如站点不可达），避免误报“模板未生成有效地址”
        val h = hostOf(source, baseUrl, vars)
        val r = JsSandbox.eval(inner, vars + ("baseUrl" to baseUrl), "", h, srcRaw = "")
        if (r != "undefined") return r.trim()
        return ""
    }

    /** 解析 URL 后的 ,{...} 请求选项（method / body / headers / charset / webView） */
    fun splitRequestOptions(raw: String): Pair<String, JSONObject?> {
        val s = raw.trim()
        val candidates = Regex(",\\s*\\{").findAll(s).map { it.range.first }.toList().reversed()
        for (idx in candidates) {
            val comma = s.indexOf(',', idx)
            val jsonPart = s.substring(comma + 1).trim()
            val obj = runCatching { JSONObject(jsonPart) }.getOrNull() ?: continue
            val keys = obj.keys().asSequence().toList()
            if (keys.any { it in setOf("method", "body", "headers", "charset", "webView", "retry", "type", "js") }) {
                return s.substring(0, comma).trim() to obj
            }
        }
        return s to null
    }

    private data class JsSplit(val prefix: String, val code: String, val tail: String)

    private fun parseJsRule(rule: String): JsSplit? {
        val r = rule.trim()
        val startTag = r.indexOf("<js>")
        val atJs = r.indexOf("@js:")
        val idx = listOf(startTag, atJs).filter { it >= 0 }.minOrNull() ?: return null
        return if (idx == startTag) {
            val end = r.indexOf("</js>", startTag + 4)
            val code = if (end >= 0) r.substring(startTag + 4, end) else r.substring(startTag + 4)
            val tail = if (end >= 0) r.substring(end + 5).trim() else ""
            JsSplit(r.substring(0, startTag).trim(), code, tail)
        } else {
            JsSplit(r.substring(0, atJs).trim(), r.substring(atJs + 4), "")
        }
    }

    fun hasJs(rule: String): Boolean = parseJsRule(rule) != null

    fun isJsonRule(rule: String): Boolean {
        val r = rule.trim()
        return r.startsWith("json:", true) || r.startsWith("@json:", true) ||
            r.startsWith("$.") || r.startsWith("$[") || r.startsWith("$ ")
    }

    private fun hostOf(source: BookSource?, baseUrl: String, vars: Map<String, String> = emptyMap()): JsHost =
        JsHost(
            source = source,
            baseUrl = baseUrl.ifBlank { source?.url.orEmpty() },
            bookUrl = vars["bookUrl"].orEmpty(),
            bookName = vars["bookName"].orEmpty(),
            chapterTitle = vars["chapterTitle"].orEmpty(),
            chapterUrl = vars["chapterUrl"].orEmpty(),
            extra = vars.filterKeys { it !in setOf("bookUrl", "bookName", "chapterTitle", "chapterUrl") },
        )

    /** 选出一组节点（bookList / chapterList） */
    fun evalList(
        rule: String,
        root: Any?,
        baseUrl: String = "",
        vars: Map<String, String> = emptyMap(),
        source: BookSource? = null,
    ): List<Any> {
        val r = rule.trim()
        if (r.isEmpty() || root == null) return emptyList()
        return try {
            // 1) 模板行列表？不常见，先处理备选
            val alts = splitTopLevel(r, "||")
            if (alts.size > 1 && parseJsRule(r) == null) {
                for (a in alts) {
                    val res = evalList(a, root, baseUrl, vars, source)
                    if (res.isNotEmpty()) return res
                }
                return emptyList()
            }
            // 2) JS 规则
            val js = parseJsRule(r)
            if (js != null) {
                var baseResult = if (js.prefix.isBlank()) defaultText(root) else eval(js.prefix, root, baseUrl, vars, source)
                // 列表型前缀（JSONPath/CSS）未命中时给 JS 传空数组，兼容 result.toArray() 等 Legado 写法
                if (baseResult.isBlank() && js.prefix.isNotBlank()) baseResult = "[]"
                var out = JsSandbox.eval(js.code, vars + ("baseUrl" to baseUrl), baseResult, hostOf(source, baseUrl, vars))
                if (js.tail.isNotBlank()) out = eval(js.tail, out, baseUrl, vars, source)
                return parseListOutput(out)
            }
            // 3) 替换语法不适用于列表，去掉尾部 ## 片段
            val repIdx = findTopLevelReplaceIndex(r)
            val core = if (repIdx >= 0) r.substring(0, repIdx).trim() else r
            // 4) XPath
            if (core.startsWith("//") || core.startsWith("@xpath:", true) || core.startsWith("xpath:", true)) {
                val el = toElement(root) ?: return emptyList()
                val path = if (core.startsWith("//")) core else core.substringAfter(':').trim()
                return evalXPathElements(path, el)
            }
            // 5) CSS
            if (core.startsWith("css:", true) || core.startsWith("@css:", true)) {
                val el = toElement(root) ?: return emptyList()
                val body = core.substringAfter(':').trim()
                val (sel, _) = splitCssAttr(body)
                if (sel.isBlank()) return listOf(el)
                return safeSelect(el, sel).toList()
            }
            // 6) JSONPath
            if (isJsonRule(core)) {
                val jn = toJsonNode(root) ?: return emptyList()
                val path = core.removePrefix("@json:").removePrefix("json:").trim()
                val all = JsonPath.queryAll(jn, path)
                val res = ArrayList<Any>()
                for (item in all) {
                    when (item) {
                        is JSONArray -> for (i in 0 until item.length()) {
                            val v = item.opt(i)
                            if (v != null && v != JSONObject.NULL) res.add(v)
                        }
                        is List<*> -> for (v in item) if (v != null && v != JSONObject.NULL) res.add(v)
                        null, JSONObject.NULL -> {}
                        else -> res.add(item)
                    }
                }
                return res
            }
            // 7) 默认 JSoup 规则
            val el = toElement(root) ?: return emptyList()
            val tokens = splitSteps(core).filter { it.isNotBlank() }
            val selTokens = if (tokens.isNotEmpty() && isAttrToken(tokens.last(), el)) tokens.dropLast(1) else tokens
            selectDefault(el, selTokens)
        } catch (e: RuleException) {
            throw e
        } catch (e: Exception) {
            throw RuleException("规则执行失败：${e.message ?: e.javaClass.simpleName}")
        }
    }

    private fun parseListOutput(out: String): List<Any> {
        val t = out.trim()
        if (t.isEmpty() || t == "undefined") return emptyList()
        if (t.startsWith("[")) {
            runCatching {
                val arr = JSONArray(t)
                return (0 until arr.length()).map { arr.opt(it) }.filter { it != null && it != JSONObject.NULL }
            }
        }
        if (t.startsWith("{")) {
            runCatching { JSONObject(t) }.getOrNull()?.let { return listOf(it) }
        }
        if (t.startsWith("<")) {
            // JS 直接返回 HTML 片段（例如 org.jsoup ... select("div.book-card") 的 outerHtml 拼接）
            runCatching {
                val body = Jsoup.parseBodyFragment(t).body()
                val kids = body.children().toList()
                if (kids.isNotEmpty()) return kids
            }
            return listOf(t)
        }
        return listOf(t)
    }

    /** 供 java.getElement 等宿主桥调用：按默认 JSoup 规则取首个元素 */
    fun selectFirstElement(rule: String, root: Element): Element? {
        val tokens = splitSteps(rule.trim().removePrefix("@@")).map { it.trim() }.filter { it.isNotEmpty() }
        if (tokens.isEmpty()) return root
        val sel = if (isAttrToken(tokens.last(), root)) tokens.dropLast(1) else tokens
        return selectDefault(root, sel).firstOrNull()
    }

    /** 抽取单个字符串（name/author/bookUrl/content…） */
    fun eval(
        rule: String,
        node: Any?,
        baseUrl: String = "",
        vars: Map<String, String> = emptyMap(),
        source: BookSource? = null,
    ): String {
        val r = rule.trim()
        if (r.isEmpty() || node == null) return ""
        return try {
            val jsRule = parseJsRule(r)
            // 1) 模板 {{...}}（JS 代码块内部的 {{}} 保持原样，不按模板处理）
            if (r.contains("{{") && (jsRule == null || jsRule.prefix.contains("{{"))) {
                return evalTemplateRule(r, node, baseUrl, vars, source)
            }
            // 2) 顶层 ||
            val alts = splitTopLevel(r, "||")
            if (alts.size > 1) {
                for (a in alts) {
                    val v = eval(a, node, baseUrl, vars, source).trim()
                    if (v.isNotEmpty()) return v
                }
                return ""
            }
            // 3) 顶层 &&
            val joints = splitTopLevel(r, "&&")
            if (joints.size > 1) {
                return joints.map { eval(it, node, baseUrl, vars, source).trim() }
                    .filter { it.isNotEmpty() }.joinToString("\n")
            }
            // 4) ## 替换
            val repIdx = findTopLevelReplaceIndex(r)
            if (repIdx >= 0) {
                val base = r.substring(0, repIdx).trim()
                val spec = r.substring(repIdx)
                val out = if (base.isEmpty()) defaultText(node) else eval(base, node, baseUrl, vars, source)
                return applyReplaceSpec(out, spec)
            }
            // 5) JS
            val js = jsRule
            if (js != null) {
                val baseResult = if (js.prefix.isBlank()) defaultText(node) else eval(js.prefix, node, baseUrl, vars, source)
                var out = JsSandbox.eval(js.code, vars + ("baseUrl" to baseUrl), baseResult, hostOf(source, baseUrl, vars), srcRaw = baseResult)
                if (out == "undefined") out = ""
                if (js.tail.isNotBlank()) out = eval(js.tail, out, baseUrl, vars, source)
                return out
            }
            evalCore(r, node, baseUrl, vars, source)
        } catch (e: RuleException) {
            throw e
        } catch (e: Exception) {
            throw RuleException("规则「${rule.take(24)}」执行失败：${e.message ?: e.javaClass.simpleName}")
        }
    }

    // ---------- 模板 {{}} ----------

    private fun evalTemplateRule(
        r: String, node: Any?, baseUrl: String, vars: Map<String, String>, source: BookSource?,
    ): String {
        val out = StringBuilder()
        var i = 0
        while (i < r.length) {
            val open = r.indexOf("{{", i)
            if (open < 0) { out.append(r.substring(i)); break }
            out.append(r.substring(i, open))
            val close = r.indexOf("}}", open + 2)
            if (close < 0) { out.append(r.substring(open)); break }
            val inner = r.substring(open + 2, close).trim()
            out.append(evalTemplateBlock(inner, node, baseUrl, vars, source))
            i = close + 2
        }
        return out.toString().let { if (r.contains("##") && r.substringAfterLast("}}").contains("##")) it else it }
    }

    private fun evalTemplateBlock(
        inner0: String, node: Any?, baseUrl: String, vars: Map<String, String>, source: BookSource?,
    ): String {
        val inner = inner0.trim()
        if (inner.isEmpty()) return ""
        val repIdx = findTopLevelReplaceIndex(inner)
        val expr = if (repIdx >= 0) inner.substring(0, repIdx).trim() else inner
        val spec = if (repIdx >= 0) inner.substring(repIdx) else null
        var value = when {
            expr.startsWith("@@") -> eval(expr.substring(2), node, baseUrl, vars, source)
            expr.matches(Regex("[A-Za-z_][A-Za-z0-9_]*")) && vars.containsKey(expr) -> vars[expr].orEmpty()
            else -> {
                val h = hostOf(source, baseUrl, vars)
                val resStr = when (node) {
                    null -> ""
                    is String -> node
                    is Element -> node.outerHtml()
                    else -> node.toString()
                }
                val r = JsSandbox.eval(expr, vars + ("baseUrl" to baseUrl), resStr, h, srcRaw = resStr)
                if (r == "undefined") "" else r
            }
        }
        if (spec != null) value = applyReplaceSpec(value, spec)
        return value
    }

    // ---------- ## 替换 ----------

    private fun findTopLevelReplaceIndex(s: String): Int {
        var i = 0
        var inJs = false
        while (i < s.length - 1) {
            if (!inJs) {
                if (s.startsWith("<js>", i)) { inJs = true; i += 4; continue }
                if (s.startsWith("@js:", i)) return -1
                if (s.startsWith("{{", i)) {
                    val close = s.indexOf("}}", i + 2)
                    if (close > 0) { i = close + 2; continue }
                }
                if (s[i] == '#' && s[i + 1] == '#') return i
                i++
            } else {
                val end = s.indexOf("</js>", i)
                if (end < 0) return -1
                inJs = false
                i = end + 5
            }
        }
        return -1
    }

    private fun applyReplaceSpec(text: String, spec: String): String {
        if (!spec.startsWith("##")) return text
        val body = spec.substring(2)
        if (body.isEmpty()) return text
        val parts = body.split("##")
        var out = text
        if (parts.size == 1) {
            out = regexReplace(out, parts[0], "")
        } else {
            var i = 0
            while (i + 1 < parts.size) {
                out = regexReplace(out, parts[i], parts[i + 1])
                i += 2
            }
            if (parts.size % 2 == 1 && parts.last().isNotEmpty() && i < parts.size) {
                out = regexReplace(out, parts.last(), "")
            }
        }
        return out
    }

    private fun regexReplace(text: String, pattern: String, replacement: String): String {
        if (pattern.isEmpty()) return text
        return runCatching { Regex(pattern).replace(text, replacement) }.getOrDefault(text)
    }

    fun applyReplace(text: String, rule: String): String = applyReplaceSpec(text, rule)

    // ---------- 核心抽取 ----------

    private fun evalCore(
        r0: String, node: Any?, baseUrl: String, vars: Map<String, String>, source: BookSource?,
    ): String {
        val r = r0.trim()
        if (r.isEmpty()) return ""
        if (r.startsWith("@css:", true) || r.startsWith("css:", true)) {
            val body = r.substringAfter(':').trim()
            val el = toElement(node) ?: return ""
            return extractCss(el, body, baseUrl)
        }
        if (r.startsWith("@xpath:", true) || r.startsWith("xpath:", true) || r.startsWith("//")) {
            val path = if (r.startsWith("//")) r else r.substringAfter(':').trim()
            val el = toElement(node) ?: return ""
            return evalXPathString(path, el)
        }
        if (isJsonRule(r)) {
            val jn = toJsonNode(node) ?: return ""
            val path = r.removePrefix("@json:").removePrefix("json:").trim()
            val all = JsonPath.queryAll(jn, path)
            return when {
                all.isEmpty() -> ""
                all.size == 1 -> jsonToString(all[0])
                all.all { it is JSONObject || it is JSONArray } -> JSONArray(all).toString()
                else -> all.joinToString("\n") { jsonToString(it) }
            }
        }
        if (r.startsWith("regex:", true)) {
            val pattern = r.substringAfter(':').trim()
            val src = if (node is Element) node.html() else nodeText(node)
            val m = runCatching { Regex(pattern, RegexOption.DOT_MATCHES_ALL).find(src) }.getOrNull() ?: return ""
            return m.groupValues.getOrNull(1)?.takeIf { it.isNotEmpty() } ?: m.value
        }
        return when (node) {
            is Element -> evalDefault(r, node, baseUrl)
            is JSONObject, is JSONArray -> {
                val path = normalizeJsonPath(r)
                if (path != null) jsonToString(JsonPath.query(node, path))
                else evalDefault(r, Jsoup.parse(node.toString()), baseUrl)
            }
            is String -> {
                val t = node.trim()
                if (t.startsWith("<")) {
                    evalDefault(r, Jsoup.parse(node), baseUrl)
                } else if (t.startsWith("{") || t.startsWith("[")) {
                    val jn = toJsonNode(t)
                    val path = normalizeJsonPath(r)
                    if (jn != null && path != null) jsonToString(JsonPath.query(jn, path))
                    else if (jn != null) evalDefault(r, Jsoup.parse("<pre></pre>"), baseUrl)
                    else r
                } else {
                    when (r.lowercase()) {
                        "text", "owntext", "html" -> t
                        else -> r
                    }
                }
            }
            else -> r
        }
    }

    private fun normalizeJsonPath(r: String): String? {
        val t = r.trim().removePrefix("@json:").removePrefix("json:").trim()
        if (t.startsWith("$")) return t
        if (t.matches(Regex("[A-Za-z_][A-Za-z0-9_]*(\\.[A-Za-z_][A-Za-z0-9_]*)*"))) return "$.$t"
        return null
    }

    private fun defaultText(node: Any?): String = when (node) {
        null -> ""
        is String -> node
        is Element -> node.outerHtml()
        else -> node.toString()
    }

    private fun toElement(node: Any?): Element? = when (node) {
        is Element -> node
        is String -> if (node.trimStart().startsWith("<")) Jsoup.parse(node) else null
        else -> null
    }

    private fun looksJson(t: String): Boolean = t.startsWith("{") || t.startsWith("[")

    // ---------- CSS / 默认规则 ----------

    private fun splitCssAttr(body: String): Pair<String, String> {
        val m = Regex("^(.*)@([A-Za-z][A-Za-z0-9_-]*)$").find(body.trim())
        if (m != null) return m.groupValues[1].trim() to m.groupValues[2]
        return body.trim() to ""
    }

    private fun extractCss(el: Element, body: String, baseUrl: String): String {
        val (sel, attr) = splitCssAttr(body)
        val targets = if (sel.isBlank()) listOf(el) else safeSelect(el, sel).toList()
        if (targets.isEmpty()) return ""
        return targets.map { attrOf(it, attr.ifBlank { "text" }, baseUrl) }
            .filter { it.isNotBlank() }.joinToString("\n").trim()
    }

    private fun safeSelect(el: Element, sel: String): org.jsoup.select.Elements {
        return try {
            el.select(sel)
        } catch (e: Exception) {
            throw RuleException("CSS 选择器语法错误：${sel.take(80)}")
        }
    }

    private fun splitSteps(spec: String): List<String> {
        val out = ArrayList<String>()
        val sb = StringBuilder()
        var bracket = 0
        var quote = '\u0000'
        var i = 0
        while (i < spec.length) {
            val c = spec[i]
            if (quote != '\u0000') {
                sb.append(c)
                if (c == quote && (i == 0 || spec[i - 1] != '\\')) quote = '\u0000'
                i++
                continue
            }
            when (c) {
                '\'', '"' -> { quote = c; sb.append(c) }
                '[', '(' -> { bracket++; sb.append(c) }
                ']', ')' -> { if (bracket > 0) bracket--; sb.append(c) }
                '@' -> if (bracket == 0) { out.add(sb.toString()); sb.setLength(0) } else sb.append(c)
                else -> sb.append(c)
            }
            i++
        }
        out.add(sb.toString())
        return out
    }

    private fun isAttrToken(token: String, el: Element?): Boolean {
        val t = token.trim().lowercase()
        if (t.isEmpty()) return false
        if (t in ATTR_NAMES) return true
        if (el != null && t.matches(Regex("[a-z][a-z0-9_-]*"))) {
            // 元素上存在该属性且不像标签/选择器
            if (el.hasAttr(t) && !t.matches(Regex("^(div|span|a|p|li|ul|ol|dl|dt|dd|img|h[1-6]|article|section|body|html)$"))) return true
        }
        return false
    }

    private fun evalDefault(rule: String, root: Element, baseUrl: String): String {
        val tokens = splitSteps(rule).map { it.trim() }.filter { it.isNotEmpty() }
        if (tokens.isEmpty()) return root.text().trim()
        var attrIndex = -1
        for (i in tokens.indices.reversed()) {
            if (isAttrToken(tokens[i], root)) { attrIndex = i; break }
        }
        val attr = if (attrIndex >= 0) tokens[attrIndex] else "text"
        val selTokens = if (attrIndex >= 0) tokens.take(attrIndex) else tokens
        val targets = if (selTokens.isEmpty()) listOf(root) else selectDefault(root, selTokens)
        if (targets.isEmpty()) return ""
        return targets.map { attrOf(it, attr, baseUrl) }
            .filter { it.isNotBlank() }.joinToString("\n").trim()
    }

    private fun selectDefault(root: Element, tokens: List<String>): List<Element> {
        var current: List<Element> = listOf(root)
        for (token in tokens) {
            val next = ArrayList<Element>()
            val seen = HashSet<Int>()
            for (el in current) {
                for (e in applyStep(el, token)) {
                    if (seen.add(System.identityHashCode(e))) next.add(e)
                }
            }
            current = next
            if (current.isEmpty()) break
        }
        return current
    }

    private fun applyStep(el: Element, token0: String): List<Element> {
        var token = token0.trim()
        if (token.isEmpty()) return emptyList()
        var index: Int? = null
        var exclude: Int? = null
        Regex("^(.*?)!(\\d+)$").find(token)?.let {
            token = it.groupValues[1]
            exclude = it.groupValues[2].toIntOrNull()
        }
        if (exclude == null) {
            Regex("^(.*)\\.(-?\\d+)$").find(token)?.let {
                val base = it.groupValues[1]
                if (base.isNotBlank() && !base.endsWith(".")) {
                    token = base
                    index = it.groupValues[2].toIntOrNull()
                }
            }
        }
        val selected: List<Element> = when {
            token == "children" -> el.children().toList()
            token.startsWith("class.") -> {
                val classes = token.removePrefix("class.").split(".").filter { it.isNotBlank() }
                safeSelect(el, classes.joinToString("") { ".$it" }).toList()
            }
            token.startsWith("tag.") -> {
                val tag = token.removePrefix("tag.").trim()
                if (tag.isEmpty()) emptyList() else safeSelect(el, tag).toList()
            }
            token.startsWith("id.") -> {
                val id = token.removePrefix("id.").trim()
                if (id.isEmpty()) emptyList() else safeSelect(el, "#$id").toList()
            }
            token.startsWith("text.") -> {
                val needle = token.removePrefix("text.").trim()
                val all = el.allElements.filter { it !== el || it.text().contains(needle) }
                    .filter { it.text().contains(needle) }
                all.filter { e -> e.children().none { it.text().contains(needle) } }
                    .ifEmpty { all.take(1) }
            }
            token == "*" -> el.allElements.filter { it !== el }
            isCssSelector(token) -> safeSelect(el, token).toList()
            else -> safeSelect(el, token).toList()
        }
        if (selected.isEmpty()) return emptyList()
        val ex = exclude
        if (ex != null) return selected.filterIndexed { i, _ -> i != ex }
        val idx = index
        if (idx != null) {
            val i = if (idx < 0) selected.size + idx else idx
            return if (i in selected.indices) listOf(selected[i]) else emptyList()
        }
        return selected
    }

    private fun isCssSelector(token: String): Boolean =
        token.any { it in " .#[]:>,+~(" }

    private fun attrOf(el: Element, attrRaw: String, baseUrl: String): String {
        val attr = attrRaw.trim()
        return when (attr.lowercase()) {
            "text" -> el.text().trim()
            "owntext" -> el.ownText().trim()
            "textnodes" -> el.textNodes().map { it.text().trim() }.filter { it.isNotEmpty() }.joinToString("\n")
            "html" -> el.html().trim()
            "all", "outerhtml", "outerhtml()" -> el.outerHtml()
            "href", "src", "data-original", "data-src" -> {
                val abs = el.absUrl(attr)
                if (abs.isNotBlank()) abs else el.attr(attr).trim().let { if (it.startsWith("//")) resolveUrl(baseUrl, it) else it }
            }
            else -> {
                val v = el.attr(attr).trim()
                v
            }
        }
    }

    // ---------- XPath（基础子集） ----------

    private fun xpathToCss(path0: String): Triple<String, String, Boolean>? {
        var path = path0.trim()
        var attr = ""
        var textMode = false
        val mAttr = Regex("/@([A-Za-z_][\\w:-]*)$").find(path)
        if (mAttr != null) {
            attr = mAttr.groupValues[1]
            path = path.substring(0, mAttr.range.first)
        } else if (path.endsWith("/text()")) {
            textMode = true
            path = path.removeSuffix("/text()")
        }
        if (path.startsWith("/")) path = path.substring(1)
        if (path.startsWith("/")) path = path.substring(1)
        // 统一 // 为后代空格，/ 为直接子代
        path = path.replace("//", " \u0001 ")
        val parts = path.split("/").map { it.trim() }.filter { it.isNotEmpty() }
        val sb = StringBuilder()
        for ((i, part) in parts.withIndex()) {
            var p = part.replace("\u0001", " ").trim()
            if (p.isEmpty()) continue
            // 处理 // 产生的空格分隔多级
            val segs = p.split(" ").filter { it.isNotBlank() }
            val joined = segs.joinToString(" ") { seg ->
                val t = seg.trim()
                val pred = t.substringAfter('[', "").substringBeforeLast(']', "")
                var base = t.substringBefore('[')
                if (base == "*" || base.isEmpty()) base = "*"
                var s = base
                if (pred.isNotBlank()) {
                    val cssPred = pred
                        .replace(Regex("@([A-Za-z_][\\w-]*)\\s*=\\s*'([^']*)'"), "[$1='$2']")
                        .replace(Regex("@([A-Za-z_][\\w-]*)\\s*=\\s*\"([^\"]*)\""), "[$1='$2']")
                        .replace(Regex("@([A-Za-z_][\\w-]*)")) { "[$1]" }
                        .replace(Regex("\\[([A-Za-z_][\\w-]*)\\s*=\\s*([^\\]'\"][^\\]]*)\\]"), "[$1='$2']")
                    s += cssPred
                }
                s
            }
            if (i > 0 && sb.isNotEmpty()) {
                // 判断原始是 / 还是 //
                sb.append(" > ")
            }
            sb.append(joined)
        }
        return Triple(sb.toString().trim(), attr, textMode)
    }

    private fun evalXPathElements(path: String, root: Element): List<Element> {
        val (css, attr, _) = xpathToCss(path) ?: return emptyList()
        if (attr.isNotBlank()) return emptyList()
        val sel = css.ifBlank { "*" }
        return safeSelect(root, sel).filter { it !== root }.toList()
    }

    private fun evalXPathString(path: String, root: Element): String {
        val (css, attr, textMode) = xpathToCss(path) ?: return ""
        val sel = css.ifBlank { "*" }
        val nodes = safeSelect(root, sel).filter { it !== root }.toList()
        if (nodes.isEmpty()) return ""
        return nodes.map { e ->
            when {
                attr.isNotBlank() -> e.attr(attr).trim()
                textMode -> e.text().trim()
                else -> e.text().trim()
            }
        }.filter { it.isNotBlank() }.joinToString("\n").trim()
    }

    // ---------- 工具 ----------

    private fun splitTopLevel(s: String, sep: String): List<String> {
        val out = ArrayList<String>()
        val sb = StringBuilder()
        var i = 0
        var bracket = 0
        var quote = '\u0000'
        while (i < s.length) {
            if (s.startsWith("<js>", i)) {
                val end = s.indexOf("</js>", i + 4)
                val stop = if (end >= 0) end + 5 else s.length
                sb.append(s, i, stop)
                i = stop
                continue
            }
            if (s.startsWith("@js:", i)) {
                sb.append(s.substring(i))
                break
            }
            if (s.startsWith("{{", i)) {
                val close = s.indexOf("}}", i + 2)
                val stop = if (close >= 0) close + 2 else s.length
                sb.append(s, i, stop)
                i = stop
                continue
            }
            val c = s[i]
            if (quote != '\u0000') {
                sb.append(c)
                if (c == quote && (i == 0 || s[i - 1] != '\\')) quote = '\u0000'
                i++
                continue
            }
            when (c) {
                '\'', '"', '`' -> { quote = c; sb.append(c); i++ }
                '[', '(' -> { bracket++; sb.append(c); i++ }
                ']', ')' -> { if (bracket > 0) bracket--; sb.append(c); i++ }
                else -> {
                    if (bracket == 0 && s.startsWith(sep, i)) {
                        out.add(sb.toString())
                        sb.setLength(0)
                        i += sep.length
                    } else {
                        sb.append(c); i++
                    }
                }
            }
        }
        out.add(sb.toString())
        return out
    }

    fun resolveUrl(base: String, url: String): String {
        if (url.isBlank()) return ""
        val u = url.trim()
        if (u.startsWith("http://") || u.startsWith("https://") || u.startsWith("data:")) return u
        return try {
            var cleanBase = base.substringBefore('#').substringBefore('?').trim()
            // 只有域名没有路径时补斜杠，否则 URI.resolve 会把 page/... 拼到域名后面
            val pathPart = cleanBase.substringAfter("://", "").substringAfter('/', "")
            if (pathPart.isEmpty() && !cleanBase.endsWith("/")) cleanBase += "/"
            val b = java.net.URI(cleanBase)
            if (u.startsWith("//")) "${b.scheme}:$u" else b.resolve(u).toString()
        } catch (e: Exception) {
            base.substringBefore('#').trimEnd('/') + "/" + u.trimStart('/')
        }
    }

    private fun toJsonNode(node: Any?): Any? = when (node) {
        null -> null
        is JSONObject, is JSONArray -> node
        is String -> try { JSONObject(node) } catch (e: Exception) {
            try { JSONArray(node) } catch (e2: Exception) { null }
        }
        is Element -> try { JSONObject(node.text()) } catch (e: Exception) { null }
        else -> null
    }

    private fun jsonToString(v: Any?): String = when (v) {
        null, JSONObject.NULL -> ""
        is String -> v
        is JSONArray -> v.toString()
        is JSONObject -> v.toString()
        else -> v.toString()
    }

    fun nodeText(node: Any?): String = when (node) {
        null -> ""
        is String -> node
        is Element -> node.text()
        else -> node.toString()
    }
}
