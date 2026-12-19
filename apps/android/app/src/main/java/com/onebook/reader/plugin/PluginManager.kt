package com.onebook.reader.plugin

import android.content.Context
import com.onebook.reader.R
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.source.BookSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * 插件管理中心：把有声朗读、书源、离线下载、本地导入、数据备份等能力做成可启停的插件。
 * 内置插件默认启用；扩展插件支持导入 JSON 书源插件包（type = book_source，sources 为开源阅读书源数组），
 * 启停扩展插件会同步启停其包含的书源，卸载会删除其书源。
 */
class PluginManager(context: Context, private val db: AppDatabase) {

    data class PluginInfo(
        val id: String,
        val name: String,
        val version: String,
        val description: String,
        val iconRes: Int,
        val builtIn: Boolean,
        val sourceIds: List<String> = emptyList(),
    )

    data class InstallResult(
        val ok: Boolean,
        val pluginName: String = "",
        val added: Int = 0,
        val updated: Int = 0,
        val message: String = "",
    )

    private val sp = context.applicationContext.getSharedPreferences("onebook_plugins", Context.MODE_PRIVATE)

    @Volatile
    private var extCache: List<PluginInfo>? = null

    fun builtIns(): List<PluginInfo> = BUILT_INS

    fun externals(): List<PluginInfo> = extCache ?: loadExternals().also { extCache = it }

    fun all(): List<PluginInfo> = builtIns() + externals()

    fun isBuiltIn(id: String): Boolean = BUILT_INS.any { it.id == id }

    /** 插件是否启用：内置看 prefs，扩展看 ext_<id>_enabled（默认启用） */
    fun isEnabled(id: String): Boolean {
        if (isBuiltIn(id)) return sp.getBoolean("${id}_enabled", true)
        val ext = externals().firstOrNull { it.id == id } ?: return true
        return sp.getBoolean("ext_${ext.id}_enabled", true)
    }

    /** 某个书源当前是否可用：书源插件启用，且所属扩展插件（若有）也启用 */
    fun isSourceEnabled(sourceId: String): Boolean {
        if (!isEnabled(SOURCE)) return false
        val ext = externals().firstOrNull { sourceId in it.sourceIds } ?: return true
        return isEnabled(ext.id)
    }

    suspend fun setEnabled(id: String, enabled: Boolean) = withContext(Dispatchers.IO) {
        val ext = externals().firstOrNull { it.id == id }
        if (ext != null) {
            sp.edit().putBoolean("ext_${ext.id}_enabled", enabled).apply()
            for (sid in ext.sourceIds) db.bookSourceDao().setEnabled(sid, enabled)
        } else {
            sp.edit().putBoolean("${id}_enabled", enabled).apply()
        }
    }

    suspend fun installExternal(text: String): InstallResult = withContext(Dispatchers.IO) {
        val raw = text.removePrefix("\uFEFF").trim()
        if (raw.isEmpty()) return@withContext InstallResult(false, message = "插件文件内容为空")
        val obj = runCatching { JSONObject(raw) }.getOrNull()
            ?: return@withContext InstallResult(false, message = "不是有效的插件 JSON（需为一个 JSON 对象）")
        val type = obj.optString("type").trim()
        if (type.isNotBlank() && type != "book_source" && type != "source") {
            return@withContext InstallResult(false, message = "不支持的插件类型「$type」，当前支持 book_source 书源插件")
        }
        val arr = obj.optJSONArray("sources") ?: obj.optJSONArray("bookSources")
            ?: return@withContext InstallResult(false, message = "插件缺少 sources 书源数组")
        val parsed = runCatching { BookSource.parseAll(arr.toString()) }
            .getOrElse { return@withContext InstallResult(false, message = "书源解析失败：${it.message}") }
            .filter { it.url.isNotBlank() }
        if (parsed.isEmpty()) {
            return@withContext InstallResult(false, message = "sources 中没有有效书源（需包含 bookSourceUrl）")
        }
        val existing = db.bookSourceDao().getAllOnce().associateBy { it.id }
        var added = 0
        var updated = 0
        val now = System.currentTimeMillis()
        val ids = ArrayList<String>()
        for (s in parsed) {
            if (s.url in ids) continue
            ids.add(s.url)
            val old = existing[s.url]
            val fresh = s.toEntity()
            val entity = if (old != null) {
                fresh.copy(
                    enabled = old.enabled,
                    successRate = old.successRate,
                    p75Ms = old.p75Ms,
                    health = old.health,
                    lastCheckAt = old.lastCheckAt,
                    lastUpdateTime = now,
                )
            } else fresh
            db.bookSourceDao().insert(entity)
            if (old != null) updated++ else added++
        }
        var id = obj.optString("id").trim().ifBlank { "ext_" + sanitizeId(ids.first()) }
        if (isBuiltIn(id)) id = "ext_$id"
        val name = obj.optString("name").trim().ifBlank { obj.optString("pluginName").trim().ifBlank { "书源插件" } }
        val version = obj.optString("version").trim().ifBlank { "1.0.0" }
        val desc = obj.optString("description").trim().ifBlank { "外部书源插件包 · 含 ${ids.size} 个书源" }
        val list = loadExternals().filter { it.id != id }.toMutableList()
        list.add(PluginInfo(id, name, version, desc, R.drawable.ic_plugin, false, ids))
        saveExternals(list)
        // 新装/更新的扩展插件默认启用，并同步启用其书源
        sp.edit().putBoolean("ext_${id}_enabled", true).apply()
        for (sid in ids) db.bookSourceDao().setEnabled(sid, true)
        InstallResult(
            ok = true,
            pluginName = name,
            added = added,
            updated = updated,
            message = "含 ${ids.size} 个书源（新增 $added 个，更新 $updated 个）",
        )
    }

    suspend fun uninstallExternal(id: String) = withContext(Dispatchers.IO) {
        val ext = externals().firstOrNull { it.id == id } ?: return@withContext
        for (sid in ext.sourceIds) db.bookSourceDao().delete(sid)
        saveExternals(loadExternals().filter { it.id != id })
        sp.edit().remove("ext_${id}_enabled").apply()
    }

    private fun loadExternals(): List<PluginInfo> {
        val raw = sp.getString(KEY_EXTERNAL, "") ?: ""
        if (raw.isBlank()) return emptyList()
        return runCatching {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { i ->
                val o = arr.optJSONObject(i) ?: return@mapNotNull null
                val sidArr = o.optJSONArray("sourceIds") ?: JSONArray()
                val ids = (0 until sidArr.length()).map { sidArr.optString(it) }.filter { it.isNotBlank() }
                PluginInfo(
                    id = o.optString("id").ifBlank { return@mapNotNull null },
                    name = o.optString("name").ifBlank { "书源插件" },
                    version = o.optString("version").ifBlank { "1.0.0" },
                    description = o.optString("description").ifBlank { "外部书源插件包" },
                    iconRes = R.drawable.ic_plugin,
                    builtIn = false,
                    sourceIds = ids,
                )
            }
        }.getOrDefault(emptyList())
    }

    private fun saveExternals(list: List<PluginInfo>) {
        val arr = JSONArray()
        for (p in list) {
            arr.put(JSONObject().apply {
                put("id", p.id)
                put("name", p.name)
                put("version", p.version)
                put("description", p.description)
                put("sourceIds", JSONArray(p.sourceIds))
            })
        }
        sp.edit().putString(KEY_EXTERNAL, arr.toString()).apply()
        extCache = list
    }

    private fun sanitizeId(raw: String): String =
        raw.replace(Regex("[^A-Za-z0-9_.-]"), "_").take(40).ifBlank { "source_pack" }

    companion object {
        const val TTS = "tts"
        const val SOURCE = "source"
        const val DOWNLOAD = "download"
        const val LOCAL_IMPORT = "local_import"
        const val BACKUP = "backup"

        private const val KEY_EXTERNAL = "external_plugins"

        private val BUILT_INS = listOf(
            PluginInfo(
                id = TTS, name = "有声朗读引擎", version = "1.0",
                description = "系统离线 TTS 听书：听这一章、选句朗读与朗读引擎设置",
                iconRes = R.drawable.ic_volume, builtIn = true,
            ),
            PluginInfo(
                id = SOURCE, name = "书源", version = "1.0",
                description = "书源导入与管理、书城发现、多源搜索加书、正文按需抓取",
                iconRes = R.drawable.ic_sources, builtIn = true,
            ),
            PluginInfo(
                id = DOWNLOAD, name = "离线下载", version = "1.0",
                description = "把书源书籍逐章下载为 TXT，保存到本地 Download/ONEBOOK 文件夹",
                iconRes = R.drawable.ic_download, builtIn = true,
            ),
            PluginInfo(
                id = LOCAL_IMPORT, name = "本地导入", version = "1.0",
                description = "导入 TXT / EPUB 电子书、导入中心与 Wi-Fi 传书",
                iconRes = R.drawable.ic_folder, builtIn = true,
            ),
            PluginInfo(
                id = BACKUP, name = "数据备份", version = "1.0",
                description = "单文件 zip 备份导出与恢复（书架、进度、标注、书源）",
                iconRes = R.drawable.ic_backup, builtIn = true,
            ),
        )
    }
}
