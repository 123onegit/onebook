'use strict';
/**
 * ONEBOOK Windows 版 · 主进程入口
 * Electron + Node：原生窗口、文件/文件夹访问、规则引擎、HTTP、本地 JSON 仓库。
 * 数据全部保存在本机用户数据目录（无账号、无云端、无遥测）。
 */
const { app, BrowserWindow, ipcMain, dialog, shell, Menu, nativeImage, clipboard } = require('electron');
const path = require('path');
const fs = require('fs');
const crypto = require('crypto');

const dataDirOverride = process.env.ONEBOOK_DATA_DIR;
if (dataDirOverride) app.setPath('userData', dataDirOverride);
else app.setPath('userData', path.join(app.getPath('appData'), 'OneBookDesktop'));

// 启动诊断日志：主进程异常写入用户数据目录，便于排查（不收集任何用户数据）
const startupLogFile = path.join(app.getPath('userData'), 'startup.log');
function logStartup(msg) {
  try { fs.mkdirSync(path.dirname(startupLogFile), { recursive: true }); fs.appendFileSync(startupLogFile, `[${new Date().toISOString()}] ${msg}\n`); } catch (_) { /* ignore */ }
}
process.on('uncaughtException', (err) => { logStartup('uncaughtException: ' + ((err && err.stack) || err)); });
process.on('unhandledRejection', (err) => { logStartup('unhandledRejection: ' + ((err && err.stack) || err)); });
logStartup('main.js loaded, electron=' + process.versions.electron + ', dataDir=' + app.getPath('userData') + ', runAsNode=' + (process.env.ELECTRON_RUN_AS_NODE || ''));

const { Store } = require('./store');
const textutil = require('./textutil');
const sourcesMod = require('./sources');
const importer = require('./importer');
const { PluginManager } = require('./plugins');
const backup = require('./backup');
const { WifiTransferServer } = require('./wifitransfer');
const { downloadBook, safeFileName } = require('./downloader');
const http = require('./httpclient');

let mainWindow = null;
let store = null; let repo = null; let plugins = null; let library = null; let wifi = null;
const pendingConflicts = new Map();   // token -> {fileName, buffer, filePath}
const downloadJobs = new Map();       // bookId -> {cancelled}
const coverCache = new Map();         // url -> dataUrl
const searchJobs = new Map();
const sourceTimes = new Map();

function initCore() {
  store = new Store(path.join(app.getPath('userData'), 'store'));
  repo = new sourcesMod.SourceRepository(store);
  plugins = new PluginManager(store);
  library = new importer.Library(store, repo, { isPluginEnabled: (id) => plugins.isEnabled(id) });
  wifi = new WifiTransferServer();
  wifi.onMessage = (info) => sendEvent('wifi:state', info);
}

function sendEvent(channel, payload) {
  try { if (mainWindow && !mainWindow.isDestroyed()) mainWindow.webContents.send(channel, payload); } catch (_) { /* ignore */ }
}

// ---------------------------------------------------------------------------
// 窗口
// ---------------------------------------------------------------------------
function createWindow() {
  const iconPath = path.join(__dirname, '..', '..', 'build', 'icon.ico');
  mainWindow = new BrowserWindow({
    width: 1320, height: 860, minWidth: 1020, minHeight: 680,
    backgroundColor: '#F7F5F1',
    title: 'ONEBOOK',
    icon: fs.existsSync(iconPath) ? iconPath : undefined,
    show: false,
    autoHideMenuBar: false,
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
      spellcheck: false,
    },
  });
  mainWindow.once('ready-to-show', () => { mainWindow.show(); });
  mainWindow.loadFile(path.join(__dirname, '..', 'renderer', 'index.html'));
  mainWindow.on('closed', () => { mainWindow = null; });
  mainWindow.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:\/\//i.test(url)) shell.openExternal(url);
    return { action: 'deny' };
  });

  // 开发调试：F12 已由菜单快捷键处理
  if (process.env.ONEBOOK_DEVTOOLS === '1') mainWindow.webContents.openDevTools({ mode: 'detach' });
}

function buildMenu() {
  const template = [
    {
      label: '文件',
      submenu: [
        { label: '导入书籍 / 书源…', accelerator: 'CmdOrCtrl+O', click: () => sendEvent('menu:action', 'import') },
        { label: '导入书源…', click: () => sendEvent('menu:action', 'import-source') },
        { type: 'separator' },
        { label: '退出', role: 'quit' },
      ],
    },
    {
      label: '查看',
      submenu: [
        { label: '书架', click: () => sendEvent('menu:action', 'nav:shelf') },
        { label: '书城', click: () => sendEvent('menu:action', 'nav:store') },
        { label: '书源管理', click: () => sendEvent('menu:action', 'nav:sources') },
        { label: '我的', click: () => sendEvent('menu:action', 'nav:mine') },
        { type: 'separator' },
        { label: '搜索书籍', accelerator: 'CmdOrCtrl+K', click: () => sendEvent('menu:action', 'search') },
        { type: 'separator' },
        { label: '重新加载', role: 'reload' },
        { label: '切换开发者工具', role: 'toggleDevTools' },
        { type: 'separator' },
        { label: '重置缩放', role: 'resetZoom' },
        { label: '放大', role: 'zoomIn' },
        { label: '缩小', role: 'zoomOut' },
        { label: '全屏', role: 'togglefullscreen' },
      ],
    },
    {
      label: '帮助',
      submenu: [
        { label: '版权与合规说明', click: () => sendEvent('menu:action', 'about') },
        { label: '数据目录', click: () => shell.openPath(app.getPath('userData')) },
      ],
    },
  ];
  Menu.setApplicationMenu(Menu.buildFromTemplate(template));
}

// ---------------------------------------------------------------------------
// 工具
// ---------------------------------------------------------------------------
function bookSummary(b) {
  const p = store.getProgress(b.bookId);
  const toc = store.getToc(b.bookId);
  const src = b.type === 'source' ? store.getSource(b.origin) : null;
  const bindings = b.type === 'source' ? repo.ensureBindings(b.bookId) : [];
  const anns = store.listAnnotations({ bookId: b.bookId });
  return {
    ...b,
    percent: p ? Number(p.percent) || 0 : 0,
    chapterUid: p ? p.chapterUid : '',
    currentChapterIdx: p ? Math.max(0, toc.findIndex(c => c.uid === p.chapterUid)) : 0,
    chapterCount: toc.length,
    sourceName: src ? src.name : '',
    boundSources: bindings.map(x => ({ sourceId: x.sourceId, sourceName: x.sourceName, active: x.active, bookUrl: x.bookUrl })),
    bookmarkCount: anns.filter(a => a.type === 'bookmark').length,
    noteCount: anns.filter(a => a.type === 'note').length,
    underlineCount: anns.filter(a => a.type === 'underline' || a.type === 'highlight').length,
    isCached: b.type === 'source' ? (toc.length > 0 && toc.every(c => c.cached)) : true,
  };
}

function readFileSafe(filePath) {
  const st = fs.statSync(filePath);
  if (st.isDirectory()) throw new Error('这是一个文件夹');
  return fs.readFileSync(filePath);
}

function processBuffer(fileName, bytes, policy, filePath) {
  const sniff = importer.sniffBuffer(fileName, bytes);
  if (sniff.kind === 'unsupported') return [{ type: 'failure', fileName, message: sniff.message || '不支持的格式' }];
  if (sniff.kind === 'backup') return [{ type: 'backup', fileName, message: '检测到 ONEBOOK 备份包，请到「我的 → 备份与恢复 → 恢复备份」进行恢复' }];
  if (sniff.kind === 'plugin' || (sniff.kind === 'structured' && /^plugin$/.test(sniff.kind))) {
    if (!plugins.isEnabled('source')) return [{ type: 'failure', fileName, message: '「书源」插件未启用，可在 我的 → 插件 中开启' }];
    const res = plugins.installExternal(sniff.text);
    return [{ type: 'plugin', fileName, ...res }];
  }
  if (sniff.kind === 'structured') {
    if (!plugins.isEnabled('source')) return [{ type: 'failure', fileName, message: '「书源」插件未启用，可在 我的 → 插件 中开启' }];
    const outcome = importer.importStructured(store, repo, sniff.text);
    return [{ type: 'structured', fileName, outcome }];
  }
  // local book
  if (!plugins.isEnabled('local_import')) return [{ type: 'failure', fileName, message: '「本地导入」插件未启用，可在 我的 → 插件 中开启' }];
  const res = importer.importLocalBook(store, { fileName, bytes, policy });
  if (res.type === 'need_conflict') {
    const token = crypto.randomUUID();
    pendingConflicts.set(token, { fileName, bytes, filePath });
    return [{ ...res, fileName, token }];
  }
  return [{ ...res, fileName }];
}

async function handlePaths(filePaths, policy = 'ASK') {
  const results = [];
  for (const fp of filePaths) {
    try {
      const name = path.basename(fp);
      const st = fs.statSync(fp);
      if (st.size > 400 * 1024 * 1024) { results.push({ type: 'failure', fileName: name, message: '文件过大（超过 400MB）' }); continue; }
      const bytes = fs.readFileSync(fp);
      results.push(...processBuffer(name, bytes, policy, fp));
    } catch (e) {
      results.push({ type: 'failure', fileName: path.basename(fp), message: (e && e.message) || '读取文件失败' });
    }
  }
  return results;
}

function scanFolder(dir, depth = 0, out = []) {
  if (depth > 6 || out.length > 600) return out;
  let entries = [];
  try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch (_) { return out; }
  for (const e of entries) {
    if (e.name.startsWith('.')) continue;
    const p = path.join(dir, e.name);
    if (e.isDirectory()) scanFolder(p, depth + 1, out);
    else if (/\.(txt|epub|json|zip)$/i.test(e.name)) out.push(p);
  }
  return out;
}

function pushHistory(limit = 80) {
  const all = [];
  for (const b of store.listBooks()) all.push({ bookId: b.bookId, title: b.title, lastReadAt: b.lastReadAt || b.addedAt || 0, addedAt: b.addedAt || 0 });
  all.sort((a, b) => (b.lastReadAt || 0) - (a.lastReadAt || 0));
  const out = [];
  for (const h of all.slice(0, limit)) {
    const p = store.getProgress(h.bookId);
    out.push({ bookId: h.bookId, title: h.title, percent: p ? Number(p.percent) || 0 : 0, at: h.lastReadAt, chapterUid: p ? p.chapterUid : '' });
  }
  return out;
}

// ---------------------------------------------------------------------------
// API
// ---------------------------------------------------------------------------
const api = {
  // ---------- app ----------
  'app.info': () => ({
    version: app.getVersion(), name: 'ONEBOOK', platform: process.platform,
    dataDir: app.getPath('userData'), isPackaged: app.isPackaged,
    prefs: store.getPrefs(),
  }),
  'app.prefs': () => store.getPrefs(),
  'app.setPrefs': (patch) => { const p = store.setPrefs(patch || {}); if (patch && patch.brightness !== undefined) { /* noop */ } return p; },
  'app.openPath': (p) => shell.openPath(p),
  'app.openExternal': (url) => { if (/^https?:\/\//i.test(String(url))) shell.openExternal(url); return true; },
  'app.revealFile': (p) => { if (p && fs.existsSync(p)) shell.showItemInFolder(p); return true; },
  'app.clipboardWrite': (text) => { clipboard.writeText(String(text || '')); return true; },

  // ---------- shelf ----------
  'shelf.list': () => store.listBooks().map(bookSummary),
  'shelf.setTop': (bookId, isTop) => { store.patchBook(bookId, { isTop: !!isTop }); return true; },
  'shelf.remove': (bookId) => importer.deleteBook(store, bookId),
  'shelf.summary': (bookId) => { const b = store.getBook(bookId); return b ? bookSummary(b) : null; },

  // ---------- book ----------
  'book.get': (bookId) => {
    const b = store.getBook(bookId);
    if (!b) return null;
    const summary = bookSummary(b);
    const p = store.getProgress(bookId);
    return { book: summary, progress: p || { bookId, chapterUid: 'ch_0', charOffset: 0, percent: 0 }, annotations: store.listAnnotations({ bookId }) };
  },
  'book.updateMeta': (bookId, meta) => importer.updateMetaAndResplit(store, bookId, meta),
  'book.clearCache': (bookId) => importer.clearCache(store, bookId),

  // ---------- import ----------
  'import.chooseFiles': async () => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: '选择要导入的文件',
      properties: ['openFile', 'multiSelections'],
      filters: [
        { name: '支持的格式 (TXT / EPUB / 书源 JSON / 备份 ZIP)', extensions: ['txt', 'epub', 'json', 'zip'] },
        { name: '所有文件', extensions: ['*'] },
      ],
    });
    if (r.canceled || !r.filePaths.length) return { cancelled: true, results: [] };
    return { cancelled: false, results: await handlePaths(r.filePaths, 'ASK') };
  },
  'import.paths': async (filePaths, policy) => handlePaths(filePaths || [], policy || 'ASK'),
  'import.conflictResolve': (token, policy) => {
    const item = pendingConflicts.get(token);
    if (!item) return { type: 'failure', message: '导入会话已过期，请重新选择文件' };
    pendingConflicts.delete(token);
    if (item.filePath) {
      try { item.bytes = fs.readFileSync(item.filePath); } catch (_) { /* 使用内存副本 */ }
    }
    const res = importer.importLocalBook(store, { fileName: item.fileName, bytes: item.bytes, policy });
    return { ...res, fileName: item.fileName };
  },
  'import.scanFolder': async () => {
    const r = await dialog.showOpenDialog(mainWindow, { title: '选择要扫描的文件夹', properties: ['openDirectory'] });
    if (r.canceled || !r.filePaths.length) return { cancelled: true, results: [] };
    const files = scanFolder(r.filePaths[0]);
    if (!files.length) return { cancelled: false, results: [], empty: true };
    const results = await handlePaths(files, 'SKIP');
    return { cancelled: false, results, scanned: files.length };
  },
  'import.history': () => store.listTasks(),
  'import.clearHistory': () => { store.clearTasks(); return true; },

  // ---------- sources ----------
  'sources.list': () => store.listSources().map(s => ({
    ...s, enabled: s.enabled !== false,
    pluginEnabled: plugins.isSourceEnabled(s.id),
    sourcePluginEnabled: plugins.isEnabled('source'),
  })).sort((a, b) => String(a.name).localeCompare(String(b.name), 'zh')),
  'sources.save': (sourceObj) => {
    let s;
    try { s = sourcesMod.parseBookSource(sourceObj); } catch (e) { return { ok: false, message: e.message, issues: [] }; }
    const issues = sourcesMod.validate(s);
    if (issues.some(i => i.fatal)) return { ok: false, message: issues.find(i => i.fatal).message, issues };
    if (!s.name) { try { s.name = new URL(s.url).host; } catch (_) { s.name = '未命名书源'; } }
    const old = store.getSource(s.url);
    const ent = sourcesMod.toEntity(s, old ? {
      enabled: old.enabled, successRate: old.successRate, p75Ms: old.p75Ms, health: old.health,
      lastCheckAt: old.lastCheckAt, lastUpdateTime: Date.now(),
    } : {});
    store.putSource(ent);
    return { ok: true, id: s.url, issues, created: !old };
  },
  'sources.delete': (id) => { store.deleteSource(id); return true; },
  'sources.setEnabled': (id, enabled) => {
    const s = store.getSource(id);
    if (!s) return false;
    s.enabled = !!enabled; store.save();
    return true;
  },
  'sources.importDialog': async () => {
    const r = await dialog.showOpenDialog(mainWindow, {
      title: '导入书源 / 书籍数据',
      properties: ['openFile', 'multiSelections'],
      filters: [{ name: '书源 / 书籍 JSON、TXT、ZIP', extensions: ['json', 'txt', 'zip'] }, { name: '所有文件', extensions: ['*'] }],
    });
    if (r.canceled || !r.filePaths.length) return { cancelled: true };
    const outcomes = [];
    for (const fp of r.filePaths) {
      const name = path.basename(fp);
      try {
        const sniff = importer.sniffBuffer(name, fs.readFileSync(fp));
        if (sniff.kind === 'plugin') outcomes.push({ fileName: name, kind: 'plugin', ...plugins.installExternal(sniff.text) });
        else if (sniff.kind === 'structured') outcomes.push({ fileName: name, kind: 'structured', outcome: importer.importStructured(store, repo, sniff.text) });
        else if (sniff.kind === 'backup') outcomes.push({ fileName: name, kind: 'failure', ok: false, message: '这是 ONEBOOK 备份包，请到「我的 → 备份与恢复」恢复' });
        else outcomes.push({ fileName: name, kind: 'failure', ok: false, message: '不是书源 / 书籍 JSON 文件' });
      } catch (e) { outcomes.push({ fileName: name, kind: 'failure', ok: false, message: (e && e.message) || '读取失败' }); }
    }
    return { cancelled: false, outcomes };
  },
  'sources.importText': (text) => {
    const outcome = importer.importStructured(store, repo, text);
    if (!outcome.fatal && outcome.newSourceIds && outcome.newSourceIds.length) {
      // 后台探测新导入书源健康度（不阻塞返回）
      probeSources(outcome.newSourceIds);
    }
    return outcome;
  },
  'sources.test': async (sourceObj, params) => {
    const s = sourcesMod.parseBookSource(sourceObj);
    if (!s.url) throw new Error('缺少 bookSourceUrl');
    return sourcesMod.testSource(repo, s, (params && params.keyword) || '测试', (params && params.bookUrl) || '', (params && params.chapterUrl) || '');
  },
  'sources.categories': (sourceId) => {
    const e = store.getSource(sourceId);
    if (!e) return [];
    return sourcesMod.exploreCategories(sourcesMod.fromEntity(e));
  },
  'sources.probe': async (ids) => { probeSources(ids); return true; },

  // ---------- store（书城 / 发现页） ----------
  'store.sources': () => store.listSources().filter(s => s.enabled !== false && plugins.isSourceEnabled(s.id)).map(s => {
    const src = sourcesMod.fromEntity(s);
    const cats = sourcesMod.exploreCategories(src);
    return { id: s.id, name: s.name, categories: cats, hasExplore: cats.length > 0 || !!(src.ruleExplore && src.ruleExplore.bookList) };
  }).filter(x => x.hasExplore),
  'store.load': async ({ sourceId = '', categoryTitle = '', page = 1 }) => {
    const started = Date.now();
    const all = store.listSources().filter(s => s.enabled !== false && plugins.isSourceEnabled(s.id));
    const failed = [];
    let targets = [];
    if (sourceId) {
      const s = all.find(x => x.id === sourceId);
      if (s) targets = [s];
    } else {
      for (const s of all) {
        const src = sourcesMod.fromEntity(s);
        const cats = sourcesMod.exploreCategories(src);
        if (!cats.length) continue;
        if (!categoryTitle || categoryTitle === '推荐') {
          const idx = sourcesMod.defaultCategoryIndex(cats);
          if (idx >= 0) targets.push({ ...s, __cat: cats[idx] });
        } else {
          const cat = cats.find(c => c.title === categoryTitle);
          if (cat) targets.push({ ...s, __cat: cat });
          else if (cats.some(c => c.title === categoryTitle)) targets.push({ ...s, __cat: cats.find(c => c.title === categoryTitle) });
        }
      }
      // 当选中具体类型且没有源含该栏目时，不再请求
    }
    const tasks = targets.map(async (s) => {
      const src = sourcesMod.fromEntity(s);
      let cats = sourcesMod.exploreCategories(src);
      if (!cats.length) cats = [{ title: '推荐', url: s.url }];
      const cat = s.__cat || cats[sourcesMod.defaultCategoryIndex(cats)] || cats[0];
      const t0 = Date.now();
      try {
        const books = await Promise.race([
          repo.explore(src, cat.url, page),
          new Promise((_, rej) => setTimeout(() => rej(new Error('请求超时（单源上限 18s）')), 18000)),
        ]);
        repo.recordHealth(s.id, true, Date.now() - t0);
        return { ok: true, sourceId: s.id, sourceName: s.name, books: books.map(b => ({ ...b })) };
      } catch (e) {
        repo.recordHealth(s.id, false, Date.now() - t0);
        return { ok: false, sourceId: s.id, sourceName: s.name, message: (e && e.message) || '加载失败' };
      }
    });
    const settled = await Promise.all(tasks);
    const books = [];
    const seen = new Set();
    const okSources = [];
    for (const r of settled) {
      if (r.ok && r.books.length) {
        okSources.push(r.sourceName);
        for (const b of r.books) {
          const key = (b.name || '') + '|' + (b.sourceId || '');
          if (seen.has(key)) continue;
          seen.add(key);
          books.push(b);
        }
      } else if (!r.ok) failed.push({ sourceId: r.sourceId, sourceName: r.sourceName, message: r.message });
    }
    return { books, okSources, failed, sourcesQueried: tasks.length, ms: Date.now() - started };
  },

  // ---------- search（多源并发，流式事件） ----------
  'search.start': ({ query, sourceId = '' }) => {
    const jobId = crypto.randomUUID();
    const all = store.listSources();
    const entities = sourceId ? all.filter(s => s.id === sourceId) : all.filter(s => s.enabled !== false && plugins.isSourceEnabled(s.id));
    searchJobs.set(jobId, true);
    sendEvent('search:event', { jobId, type: 'started', total: entities.length });
    (async () => {
      await Promise.all(entities.map(async (ent) => {
        if (!searchJobs.get(jobId)) return;
        const src = sourcesMod.fromEntity(ent);
        const limit = Math.min(15000, Math.max(8000, src.respondTime || 15000));
        const started = Date.now();
        let timer;
        try {
          const books = await Promise.race([
            repo.search(src, query),
            new Promise((_, rej) => { timer = setTimeout(() => rej(new Error(`请求超时（单源上限 ${Math.round(limit / 1000)}s）`)), limit); }),
          ]);
          clearTimeout(timer);
          const ms = Date.now() - started;
          repo.recordHealth(ent.id, true, ms);
          if (searchJobs.get(jobId)) sendEvent('search:event', { jobId, type: 'result', sourceId: ent.id, sourceName: ent.name, books, ms });
        } catch (e) {
          clearTimeout(timer);
          const ms = Date.now() - started;
          repo.recordHealth(ent.id, false, ms);
          if (searchJobs.get(jobId)) sendEvent('search:event', { jobId, type: 'failed', sourceId: ent.id, sourceName: ent.name, message: (e && e.message) || '搜索失败', ms });
        }
      }));
      if (searchJobs.get(jobId)) sendEvent('search:event', { jobId, type: 'done' });
      searchJobs.delete(jobId);
    })();
    return { jobId, total: entities.length };
  },
  'search.cancel': (jobId) => { searchJobs.delete(jobId); return true; },

  // ---------- book detail / add to shelf ----------
  'sources.bookDetail': async ({ sourceId, bookUrl, fallback }) => {
    const ent = store.getSource(sourceId);
    if (!ent) throw new Error('书源不存在或已删除');
    const src = sourcesMod.fromEntity(ent);
    let info;
    try { info = await repo.bookInfo(src, bookUrl, fallback || null); }
    catch (e) { if (fallback && fallback.name) info = { ...fallback, tocUrl: bookUrl, bookUrl }; else throw e; }
    let toc = [];
    let tocError = '';
    try { toc = await repo.toc(src, info.tocUrl || bookUrl); } catch (e) { tocError = (e && e.message) || '目录加载失败'; }
    const existing = repo.findExistingSourceBook(info.name || (fallback && fallback.name) || '', info.author || (fallback && fallback.author) || '');
    return { info, toc, tocError, existingBookId: existing ? existing.bookId : '', sourceId, sourceName: src.name, bookUrl };
  },
  'sources.addToShelf': ({ sourceId, bookUrl, info, toc, candidates }) => {
    const ent = store.getSource(sourceId);
    if (!ent) throw new Error('书源不存在或已删除');
    const src = sourcesMod.fromEntity(ent);
    const bookId = repo.addToShelf(src, bookUrl, info, toc || [], candidates || []);
    return { bookId, book: bookSummary(store.getBook(bookId)) };
  },
  'sources.switch': async (bookId, sourceId) => {
    const res = await repo.switchSource(bookId, sourceId);
    return { chapterIdx: res.chapterIdx, sourceName: res.sourceName, tocCount: res.toc.length, book: bookSummary(store.getBook(bookId)) };
  },

  // ---------- reader ----------
  'reader.open': (bookId) => {
    const b = store.getBook(bookId);
    if (!b) throw new Error('书籍不存在');
    const toc = store.getToc(bookId);
    const p = store.getProgress(bookId) || { bookId, chapterUid: toc[0] ? toc[0].uid : 'ch_0', charOffset: 0, percent: 0 };
    let idx = toc.findIndex(c => c.uid === p.chapterUid);
    if (idx < 0) { idx = 0; }
    if (b.type === 'source') repo.ensureBindings(bookId);
    return {
      book: bookSummary(b), toc, progress: p, chapterIdx: idx,
      bindings: b.type === 'source' ? store.getBindings(bookId).map(x => ({ ...x, exists: !!store.getSource(x.sourceId) })) : [],
    };
  },
  'reader.chapter': async (bookId, uid) => {
    const ch = store.getChapter(bookId, uid);
    if (!ch) throw new Error('章节不存在');
    const text = await library.getChapterContent(bookId, uid);
    const fresh = store.getChapter(bookId, uid);
    const b = store.getBook(bookId);
    return { uid, title: ch.title, text, cached: !!(fresh && fresh.cached), sourceUrl: fresh ? fresh.sourceUrl : '', book: b ? bookSummary(b) : null };
  },
  'reader.refreshToc': async (bookId) => ({ count: await repo.refreshToc(bookId) }),
  'reader.progress': (bookId, p) => {
    const existing = store.getProgress(bookId) || {};
    const row = {
      bookId, chapterUid: p.chapterUid || existing.chapterUid || 'ch_0',
      charOffset: Math.max(0, Math.round(p.charOffset || 0)),
      percent: Math.min(1, Math.max(0, Number(p.percent) || 0)),
      updatedAt: Date.now(),
    };
    store.putProgress(row);
    const b = store.getBook(bookId);
    if (b) { store.patchBook(bookId, { lastReadAt: Date.now() }); }
    return row;
  },
  'reader.annotations': (bookId, chapterUid) => store.listAnnotations({ bookId, chapterUid: chapterUid || undefined }),
  'reader.addAnnotation': (a) => {
    const row = store.addAnnotation({
      bookId: a.bookId, chapterUid: a.chapterUid, startOff: a.startOff || 0, endOff: a.endOff || 0,
      contentHash: a.contentHash || '', type: a.type || 'highlight', color: a.color || 'amber',
      content: a.content || '', createdAt: Date.now(),
    });
    return row;
  },
  'reader.deleteAnnotation': (id) => store.deleteAnnotation(id),
  'reader.clearCache': (bookId) => importer.clearCache(store, bookId),
  'reader.download': async (bookId) => {
    const b = store.getBook(bookId);
    if (!b) return { ok: false, message: '书籍不存在' };
    if (!plugins.isEnabled('download')) return { ok: false, message: '「离线下载」插件未启用，可在 我的 → 插件 中开启' };
    const downloads = app.getPath('downloads');
    const dir = path.join(downloads, 'ONEBOOK');
    const fileName = `${safeFileName(b.title)}${b.author ? ' - ' + safeFileName(b.author) : ''}.txt`;
    const r = await dialog.showSaveDialog(mainWindow, {
      title: '下载全书', defaultPath: path.join(dir, fileName),
      filters: [{ name: 'TXT 文本', extensions: ['txt'] }],
    });
    if (r.canceled || !r.filePath) return { ok: false, cancelled: true };
    const job = { cancelled: false };
    downloadJobs.set(bookId, job);
    try {
      const res = await downloadBook(store, library, bookId, r.filePath, (p) => sendEvent('download:progress', { ...p }), () => job.cancelled);
      return res;
    } catch (e) {
      return { ok: false, message: (e && e.message) || '下载失败' };
    } finally { downloadJobs.delete(bookId); }
  },
  'reader.cancelDownload': (bookId) => { const j = downloadJobs.get(bookId); if (j) j.cancelled = true; return true; },
  'covers.get': async (url, referer) => {
    if (!url) return '';
    const key = url;
    if (coverCache.has(key)) return coverCache.get(key);
    try {
      const headers = { Accept: 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8' };
      if (referer) headers.Referer = referer;
      const res = await http.rawRequest(url, { headers, timeoutMs: 12000 });
      if (res.status !== 200 || !res.body.length) return '';
      const ct = String(res.headers['content-type'] || 'image/jpeg').split(';')[0];
      const dataUrl = `data:${ct};base64,${res.body.toString('base64')}`;
      if (coverCache.size > 240) { const first = coverCache.keys().next().value; coverCache.delete(first); }
      coverCache.set(key, dataUrl);
      return dataUrl;
    } catch (_) { return ''; }
  },

  // ---------- notes / mine ----------
  'notes.list': (filter) => {
    const type = (filter && filter.type) || 'all';
    const books = new Map(store.listBooks().map(b => [b.bookId, b]));
    const tocTitles = new Map();
    const list = store.listAnnotations({}).map(a => {
      const b = books.get(a.bookId);
      let chTitle = '';
      const k = a.bookId + '|' + a.chapterUid;
      if (tocTitles.has(k)) chTitle = tocTitles.get(k);
      else { const ch = store.getChapter(a.bookId, a.chapterUid); chTitle = ch ? ch.title : ''; tocTitles.set(k, chTitle); }
      return { ...a, bookTitle: b ? b.title : '（已删除的书籍）', bookAuthor: b ? b.author : '', chapterTitle: chTitle, bookExists: !!b };
    }).filter(a => type === 'all' || (type === 'underline' ? (a.type === 'underline' || a.type === 'highlight') : a.type === type))
      .sort((a, b) => (b.createdAt || 0) - (a.createdAt || 0));
    const counts = { all: 0, bookmark: 0, underline: 0, note: 0 };
    for (const a of store.listAnnotations({})) {
      counts.all++;
      if (a.type === 'bookmark') counts.bookmark++;
      else if (a.type === 'note') counts.note++;
      else counts.underline++;
    }
    return { list, counts };
  },
  'mine.stats': () => {
    const books = store.listBooks();
    const sources = store.listSources();
    const anns = store.listAnnotations({});
    const allPlugins = plugins.snapshot();
    return {
      books: books.length, sources: sources.length, enabledSources: sources.filter(s => s.enabled !== false).length,
      annotations: anns.length,
      notes: anns.filter(a => a.type === 'note').length,
      bookmarks: anns.filter(a => a.type === 'bookmark').length,
      underlines: anns.filter(a => a.type === 'underline' || a.type === 'highlight').length,
      enabledPlugins: allPlugins.filter(p => p.enabled).length, allPlugins: allPlugins.length,
      lastBackupAt: store.getPrefs().lastBackupAt || 0,
      tempCacheSize: importer.tempCacheSize(store),
      dataDir: app.getPath('userData'),
    };
  },

  // ---------- plugins ----------
  'plugins.list': () => plugins.snapshot().map(p => ({ ...p, sourceCount: p.builtIn ? 0 : (p.sourceIds || []).length })),
  'plugins.setEnabled': (id, enabled) => { plugins.setEnabled(id, enabled); return plugins.snapshot(); },
  'plugins.installDialog': async () => {
    const r = await dialog.showOpenDialog(mainWindow, { title: '选择扩展插件 JSON', properties: ['openFile'], filters: [{ name: '插件 JSON', extensions: ['json'] }] });
    if (r.canceled || !r.filePaths.length) return { cancelled: true };
    try {
      const text = fs.readFileSync(r.filePaths[0], 'utf8');
      return { cancelled: false, ...plugins.installExternal(text) };
    } catch (e) { return { cancelled: false, ok: false, message: (e && e.message) || '读取失败' }; }
  },
  'plugins.uninstall': (id) => { plugins.uninstallExternal(id); return true; },

  // ---------- backup / data ----------
  'backup.exportDialog': async () => {
    if (!plugins.isEnabled('backup')) return { ok: false, message: '「数据备份」插件未启用，可在 我的 → 插件 中开启' };
    const d = new Date();
    const pad = (n) => String(n).padStart(2, '0');
    const stamp = `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(d.getHours())}${pad(d.getMinutes())}`;
    const r = await dialog.showSaveDialog(mainWindow, {
      title: '导出备份', defaultPath: path.join(app.getPath('documents'), `onebook-backup-${stamp}.zip`),
      filters: [{ name: 'ONEBOOK 备份包 (zip)', extensions: ['zip'] }],
    });
    if (r.canceled || !r.filePath) return { ok: false, cancelled: true };
    try { return { ok: true, path: r.filePath, summary: backup.exportBackup(store, r.filePath, true) }; }
    catch (e) { return { ok: false, message: '写入备份包失败：' + ((e && e.message) || '未知错误') }; }
  },
  'backup.pickRestore': async () => {
    if (!plugins.isEnabled('backup')) return { ok: false, message: '「数据备份」插件未启用，可在 我的 → 插件 中开启' };
    const r = await dialog.showOpenDialog(mainWindow, { title: '选择备份包', properties: ['openFile'], filters: [{ name: 'ONEBOOK 备份包 (zip)', extensions: ['zip'] }] });
    if (r.canceled || !r.filePaths.length) return { cancelled: true };
    return { ok: true, path: r.filePaths[0] };
  },
  'backup.restore': (zipPath) => {
    try { return { ok: true, summary: backup.restoreBackup(store, zipPath) }; }
    catch (e) { return { ok: false, message: (e && e.message) || '恢复失败' }; }
  },
  'data.clearTempCache': () => ({ freed: importer.clearTempCache(store) }),
  'data.clearAll': () => { store.clearAllData(); coverCache.clear(); return true; },

  // ---------- wifi ----------
  'wifi.info': () => wifi.info(),
  'wifi.start': async () => {
    if (!plugins.isEnabled('local_import')) return { ok: false, message: '「本地导入」插件未启用', running: false, urls: [] };
    const res = await wifi.start(8787, async (name, buf) => {
      const results = processBuffer(name, buf, 'SKIP', '');
      const r = results[0] || { type: 'failure', message: '导入失败' };
      if (r.type === 'success') return { ok: true, message: `已导入《${r.title}》· ${r.chapterCount} 章` };
      if (r.type === 'duplicated') return { ok: true, message: `《${r.title}》已在书架` };
      if (r.type === 'structured') {
        const o = r.outcome;
        if (o.fatal) return { ok: false, message: o.fatal };
        return { ok: true, message: `书源 +${o.addedSources}/~${o.updatedSources} · 书籍 +${o.addedBooks}` };
      }
      if (r.type === 'plugin') return { ok: !!r.ok, message: r.message };
      return { ok: false, message: r.message || '导入失败' };
    });
    return res;
  },
  'wifi.stop': () => { wifi.stop(); return wifi.info(); },
};

async function probeSources(ids) {
  const list = Array.isArray(ids) ? ids : [];
  const queue = list.filter(id => { const s = store.getSource(id); return s && s.enabled !== false && s.health === 'unknown' && !s.lastCheckAt; });
  const worker = async () => {
    while (queue.length) {
      const id = queue.shift();
      const ent = store.getSource(id);
      if (!ent) continue;
      const src = sourcesMod.fromEntity(ent);
      const t0 = Date.now();
      try {
        const res = await Promise.race([
          repo.search(src, '测试'),
          new Promise((_, rej) => setTimeout(() => rej(new Error('timeout')), 8000)),
        ]);
        repo.recordHealth(id, true, Date.now() - t0);
        sendEvent('sources:health', { id, health: store.getSource(id).health, ms: Date.now() - t0, hits: res.length });
      } catch (e) {
        repo.recordHealth(id, false, Date.now() - t0);
        sendEvent('sources:health', { id, health: 'failed', ms: Date.now() - t0, error: (e && e.message) || '' });
      }
    }
  };
  await Promise.all([worker(), worker()]);
}

// ---------------------------------------------------------------------------
ipcMain.handle('api:call', async (_event, method, args) => {
  const fn = api[method];
  if (!fn) throw new Error('未知接口：' + method);
  try {
    return await fn(...(args || []));
  } catch (e) {
    throw new Error((e && e.message) || String(e));
  }
});
ipcMain.handle('api:pathForFile', (_event, file) => {
  try { const { webUtils } = require('electron'); return webUtils.getPathForFile(file); } catch (_) { return ''; }
});

// ---------------------------------------------------------------------------
const gotLock = app.requestSingleInstanceLock();
if (!gotLock) {
  app.quit();
} else {
  app.on('second-instance', () => {
    if (mainWindow) { if (mainWindow.isMinimized()) mainWindow.restore(); mainWindow.focus(); }
  });
  app.whenReady().then(() => {
    logStartup('app ready');
    initCore();
    buildMenu();
    createWindow();
    logStartup('window created');
    if (mainWindow) {
      mainWindow.webContents.on('did-finish-load', () => logStartup('renderer did-finish-load'));
      mainWindow.webContents.on('did-fail-load', (_e, code, desc) => logStartup('renderer did-fail-load ' + code + ' ' + desc));
      mainWindow.webContents.on('render-process-gone', (_e, details) => logStartup('render-process-gone ' + JSON.stringify(details)));
    }
    app.on('activate', () => { if (BrowserWindow.getAllWindows().length === 0) createWindow(); });
  }).catch((e) => { logStartup('whenReady error: ' + ((e && e.stack) || e)); });
  app.on('before-quit', () => {
    try { if (wifi) wifi.stop(); } catch (_) { /* ignore */ }
    try { if (store) store.flush(); } catch (_) { /* ignore */ }
  });
  app.on('window-all-closed', () => { if (process.platform !== 'darwin') app.quit(); });
  app.on('web-contents-created', (_e, contents) => {
    contents.on('will-navigate', (event, url) => {
      if (!url.startsWith('file://')) { event.preventDefault(); if (/^https?:\/\//i.test(url)) shell.openExternal(url); }
    });
  });
}

module.exports = { api };
