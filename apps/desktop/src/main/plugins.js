'use strict';
/**
 * 插件管理（对齐安卓 PluginManager）：
 * 内置插件（有声朗读 / 书源 / 离线下载 / 本地导入 / 数据备份）可启停；
 * 扩展插件支持导入 JSON 书源插件包（type = book_source，sources 为书源数组）；
 * 启停扩展插件会同步启停其包含的书源，卸载会删除其书源。
 */
const sourcesMod = require('./sources');

const TTS = 'tts';
const SOURCE = 'source';
const DOWNLOAD = 'download';
const LOCAL_IMPORT = 'local_import';
const BACKUP = 'backup';

const BUILT_INS = [
  { id: TTS, name: '有声朗读引擎', version: '1.0', icon: 'volume', description: '系统离线 TTS 听书：听这一章、选句朗读与朗读引擎设置' },
  { id: SOURCE, name: '书源', version: '1.0', icon: 'sources', description: '书源导入与管理、书城发现、多源搜索加书、正文按需抓取' },
  { id: DOWNLOAD, name: '离线下载', version: '1.0', icon: 'download', description: '把书源书籍逐章下载为 TXT，保存到 文档/ONEBOOK 文件夹' },
  { id: LOCAL_IMPORT, name: '本地导入', version: '1.0', icon: 'folder', description: '导入 TXT / EPUB 电子书、导入中心与 Wi-Fi 传书' },
  { id: BACKUP, name: '数据备份', version: '1.0', icon: 'backup', description: '单文件 zip 备份导出与恢复（书架、进度、标注、书源）' },
];

class PluginManager {
  constructor(store) {
    this.store = store;
  }
  builtIns() { return BUILT_INS.map(p => ({ ...p, builtIn: true, sourceIds: [] })); }
  externals() {
    return (this.store.getPluginState().externals || []).map(e => ({
      id: e.id, name: e.name || '书源插件', version: e.version || '1.0.0',
      description: e.description || '外部书源插件包', icon: 'plugin', builtIn: false, sourceIds: e.sourceIds || [],
    }));
  }
  all() { return [...this.builtIns(), ...this.externals()]; }
  isBuiltIn(id) { return BUILT_INS.some(p => p.id === id); }
  isEnabled(id) {
    const toggles = this.store.getPluginState().toggles || {};
    if (this.isBuiltIn(id)) return toggles[id] !== false;
    const ext = this.externals().find(e => e.id === id);
    if (!ext) return true;
    return toggles[ext.id.startsWith('ext_') ? ext.id : 'ext_' + ext.id] !== false;
  }
  isSourceEnabled(sourceId) {
    if (!this.isEnabled(SOURCE)) return false;
    const ext = this.externals().find(e => (e.sourceIds || []).includes(sourceId));
    if (!ext) return true;
    return this.isEnabled(ext.id);
  }
  setEnabled(id, enabled) {
    if (this.isBuiltIn(id)) this.store.setPluginToggle(id, enabled);
    else {
      this.store.setPluginToggle(id.startsWith('ext_') ? id : 'ext_' + id, enabled);
    }
    return this.snapshot();
  }
  snapshot() {
    return this.all().map(p => ({ ...p, enabled: this.isEnabled(p.id) }));
  }

  /** 安装扩展插件（JSON 文本） */
  installExternal(text) {
    const raw = String(text || '').replace(/^\uFEFF/, '').trim();
    if (!raw) return { ok: false, message: '插件文件内容为空' };
    let obj;
    try { obj = JSON.parse(raw); } catch (_) { return { ok: false, message: '不是有效的插件 JSON（需为一个 JSON 对象）' }; }
    if (!obj || typeof obj !== 'object' || Array.isArray(obj)) return { ok: false, message: '不是有效的插件 JSON（需为一个 JSON 对象）' };
    const type = String(obj.type || '').trim();
    if (type && type !== 'book_source' && type !== 'source') return { ok: false, message: `不支持的插件类型「${type}」，当前支持 book_source 书源插件` };
    const arr = obj.sources || obj.bookSources;
    if (!Array.isArray(arr)) return { ok: false, message: '插件缺少 sources 书源数组' };
    let parsed;
    try { parsed = sourcesMod.parseAll(JSON.stringify(arr)); } catch (e) { return { ok: false, message: '书源解析失败：' + e.message }; }
    parsed = parsed.filter(s => s.url);
    if (!parsed.length) return { ok: false, message: 'sources 中没有有效书源（需包含 bookSourceUrl）' };
    const existing = new Map(this.store.listSources().map(s => [s.id, s]));
    let added = 0; let updated = 0;
    const now = Date.now();
    const ids = [];
    for (const s of parsed) {
      if (ids.includes(s.url)) continue;
      ids.push(s.url);
      const old = existing.get(s.url);
      const ent = sourcesMod.toEntity(s, old ? {
        enabled: old.enabled, successRate: old.successRate, p75Ms: old.p75Ms, health: old.health,
        lastCheckAt: old.lastCheckAt, lastUpdateTime: now,
      } : { lastUpdateTime: now });
      if (old) { ent.enabled = old.enabled; updated++; } else added++;
      this.store.putSource(ent);
    }
    let id = String(obj.id || '').trim() || ('ext_' + ids[0].replace(/[^A-Za-z0-9_.-]/g, '_').slice(0, 40));
    if (this.isBuiltIn(id)) id = 'ext_' + id;
    if (!/^ext_/.test(id)) id = 'ext_' + id;
    const name = String(obj.name || obj.pluginName || '').trim() || '书源插件';
    const version = String(obj.version || '').trim() || '1.0.0';
    const description = String(obj.description || '').trim() || `外部书源插件包 · 含 ${ids.length} 个书源`;
    const list = this.store.getPluginState().externals.filter(e => e.id !== id);
    list.push({ id, name, version, description, sourceIds: ids });
    this.store.setPluginExternals(list);
    this.store.setPluginToggle(id.startsWith('ext_') ? id : 'ext_' + id, true);
    for (const sid of ids) { const s = this.store.getSource(sid); if (s) { s.enabled = true; this.store.save(); } }
    return { ok: true, pluginName: name, added, updated, id, message: `含 ${ids.length} 个书源（新增 ${added} 个，更新 ${updated} 个）` };
  }

  uninstallExternal(id) {
    const extId = id.startsWith('ext_') ? id : 'ext_' + id;
    const ext = this.externals().find(e => e.id === extId || e.id === id);
    if (!ext) return false;
    for (const sid of ext.sourceIds || []) this.store.deleteSource(sid);
    this.store.setPluginExternals(this.store.getPluginState().externals.filter(e => e.id !== ext.id));
    return true;
  }
}

module.exports = { PluginManager, BUILT_INS, TTS, SOURCE, DOWNLOAD, LOCAL_IMPORT, BACKUP };
