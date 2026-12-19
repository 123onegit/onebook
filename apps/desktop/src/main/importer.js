'use strict';
/**
 * 导入流水线 + 书库访问（对齐安卓 ImportManager / SourceImportManager / SourceContentProvider / LocalContentProvider）
 * 本地电子书（TXT / EPUB）→ 编码探测 → 章节切分 → 分片落盘 + 原文件副本 → 写库。
 * 结构化 JSON（书源 / 书籍）→ 书源入库 + 书籍自动上架。
 * 阅读器章节读取：本地分片直读；书源命中缓存直读，否则按需抓取 → 净化 → 落盘缓存。
 */
const fs = require('fs');
const path = require('path');
const AdmZip = require('adm-zip');
const textutil = require('./textutil');
const epub = require('./epub');
const sourcesMod = require('./sources');
const { RuleError } = require('./rule-engine');

const MAX_STRUCTURED_BYTES = 30 * 1024 * 1024;

function partsDir(store, bookId) { return path.join(store.booksDir, bookId, 'parts'); }
function bookDir(store, bookId) { return path.join(store.booksDir, bookId); }
function cacheDirOf(store, bookId) { return path.join(store.cacheDir, bookId); }
function partFile(store, bookId, idx) { return path.join(partsDir(store, bookId), `ch_${String(idx).padStart(5, '0')}.txt`); }

function guessFormatByName(fileName) {
  const ext = String(fileName || '').split('.').pop().toLowerCase();
  if (ext === 'txt') return 'txt';
  if (ext === 'epub') return 'epub';
  return '';
}

/** 导入本地电子书（txt / epub）。policy: ASK | OVERWRITE | KEEP_BOTH | SKIP */
function importLocalBook(store, { fileName, bytes, policy = 'ASK' }) {
  const name = fileName || 'unknown.txt';
  const ext = guessFormatByName(name);
  const task = store.addTask({ name, format: ext || '?', state: 'importing', progress: 4 });
  const fail = (msg) => { store.updateTask(task.id, { state: 'failed', progress: 100, error: msg }); return { type: 'failure', message: msg }; };
  try {
    if (!ext) return fail(`暂不支持 .${(name.split('.').pop() || '?').toLowerCase()} 格式（支持 TXT / EPUB 电子书；书源 / 书籍 JSON 请从书架或书源页导入）`);
    store.updateTask(task.id, { state: 'importing', progress: 10 });
    if (!bytes || !bytes.length) return fail('文件为空（0 字节）');

    const fingerprint = textutil.fingerprint(bytes);
    const baseOrigin = 'local://' + fingerprint;
    const existing = store.listBooks().find(b => b.origin === baseOrigin) || null;
    let origin = baseOrigin;
    let bookId = textutil.sha256(baseOrigin).slice(0, 16);

    if (existing) {
      if (policy === 'ASK') {
        store.updateTask(task.id, { state: 'conflict', progress: 100, error: `重复：已在书架《${existing.title}》`, bookId: existing.bookId });
        return {
          type: 'need_conflict', fileName: name, existingBookId: existing.bookId, existingTitle: existing.title,
          existingSizeText: textutil.humanSize((existing.wordCount || 0) * 3),
        };
      }
      if (policy === 'SKIP') {
        store.updateTask(task.id, { state: 'skipped', progress: 100, error: `已跳过：书架已有《${existing.title}》`, bookId: existing.bookId });
        return { type: 'duplicated', title: existing.title };
      }
      if (policy === 'OVERWRITE') {
        bookId = existing.bookId;
        store.setChapters(bookId, []);
        fs.rmSync(partsDir(store, bookId), { recursive: true, force: true });
      } else { // KEEP_BOTH
        origin = `${baseOrigin}#dup${Date.now() % 100000}`;
        bookId = textutil.sha256(origin).slice(0, 16);
      }
    }

    store.updateTask(task.id, { state: 'importing', progress: 24 });
    let meta;
    if (ext === 'txt') {
      const { charset, text } = textutil.decode(bytes);
      const chapters = textutil.splitChapters(text);
      if (!chapters.length) return fail('未解析出任何章节内容');
      meta = { title: textutil.guessTitle(name, text), author: textutil.guessAuthor(text) || '', format: 'txt', charset, chapters };
    } else {
      const parsed = epub.parse(bytes);
      meta = {
        title: parsed.title || name.replace(/\.[^.]+$/, ''), author: parsed.author || '', format: 'epub', charset: 'UTF-8',
        chapters: parsed.chapters.map(c => ({ title: c.title, text: c.text, startChar: 0, endChar: c.text.length })),
      };
    }
    store.updateTask(task.id, { state: 'importing', progress: 45 });

    const dir = bookDir(store, bookId);
    fs.mkdirSync(partsDir(store, bookId), { recursive: true });
    const sourcePath = path.join(dir, 'source.' + ext);
    fs.writeFileSync(sourcePath, bytes);

    const now = Date.now();
    const chapters = [];
    let totalBytes = 0;
    for (let idx = 0; idx < meta.chapters.length; idx++) {
      const raw = meta.chapters[idx];
      const file = partFile(store, bookId, idx);
      fs.writeFileSync(file, raw.text || '', 'utf8');
      const len = Buffer.byteLength(raw.text || '', 'utf8');
      totalBytes += len;
      chapters.push({
        bookId, uid: 'ch_' + idx, idx, title: raw.title, contentUri: file, byteOffset: raw.startChar || 0,
        byteLen: len, cached: true, updatedAt: now, sourceUrl: '',
      });
      if (idx % 10 === 0 || idx === meta.chapters.length - 1) {
        const p = 45 + Math.floor(45 * (idx + 1) / meta.chapters.length);
        store.updateTask(task.id, { progress: Math.min(92, p) });
      }
    }
    const book = {
      bookId, origin, originBookId: name, type: 'local', format: meta.format,
      title: meta.title || name, author: meta.author || '', intro: '',
      coverColor: textutil.coverColorFor(bookId), wordCount: Math.floor(totalBytes / 3),
      groupId: 0, isTop: existing && existing.bookId === bookId ? !!existing.isTop : false,
      addedAt: existing ? existing.addedAt : now, lastReadAt: now, charset: meta.charset,
      chapterRegex: existing && existing.bookId === bookId ? (existing.chapterRegex || '') : '',
      kind: '', lastChapter: (chapters[chapters.length - 1] || {}).title || '', sourcePath,
    };
    store.putBook(book);
    store.setChapters(bookId, chapters);
    store.updateTask(task.id, { state: 'done', progress: 100, bookId });
    return { type: 'success', bookId, chapterCount: chapters.length, title: book.title };
  } catch (e) {
    const raw = (e && e.message) || String(e);
    let msg = raw;
    if (/Malformed|zip|invalid|End of central directory/i.test(raw) && ext === 'epub') msg = `文件损坏或不是有效的 EPUB（${raw}）`;
    else if (/DRM|encrypted/i.test(raw)) msg = '文件受 DRM/加密保护，无法导入';
    else if (/ENOENT|FileNotFound/i.test(raw)) msg = '源文件已不存在或已被移动';
    return fail(msg);
  }
}

/** 元数据 + 章节正则编辑：保存并可选重新切分目录 */
function updateMetaAndResplit(store, bookId, { title, author, intro, regex, resplit }) {
  try {
    const book = store.getBook(bookId);
    if (!book) return { type: 'failure', message: '书籍不存在' };
    const t = String(title || '').trim() || book.title;
    const a = String(author || '').trim();
    const introT = String(intro || '').trim();
    const re = String(regex || '').trim();
    store.patchBook(bookId, { title: t, author: a, intro: introT, chapterRegex: re });
    if (!resplit || book.type !== 'local' || !book.sourcePath) {
      return { type: 'success', bookId, chapterCount: store.chapterCount(bookId), title: t };
    }
    const src = book.sourcePath;
    if (!fs.existsSync(src)) return { type: 'failure', message: '原始文件副本不存在，无法重新切分' };
    if (re) { try { new RegExp(re); } catch (e) { return { type: 'failure', message: '章节正则语法错误：' + e.message }; } }
    const bytes = fs.readFileSync(src);
    let chaptersRaw;
    if (book.format === 'epub') {
      const parsed = epub.parse(bytes);
      chaptersRaw = parsed.chapters.map(c => ({ title: c.title, text: c.text, startChar: 0, endChar: c.text.length }));
    } else {
      const { text } = textutil.decode(bytes);
      chaptersRaw = textutil.splitChapters(text, re || undefined);
    }
    if (!chaptersRaw.length) return { type: 'failure', message: '按该正则未切出章节' };
    fs.rmSync(partsDir(store, bookId), { recursive: true, force: true });
    fs.mkdirSync(partsDir(store, bookId), { recursive: true });
    const now = Date.now();
    const chapters = chaptersRaw.map((raw, idx) => {
      const file = partFile(store, bookId, idx);
      fs.writeFileSync(file, raw.text || '', 'utf8');
      return {
        bookId, uid: 'ch_' + idx, idx, title: raw.title, contentUri: file, byteOffset: raw.startChar || 0,
        byteLen: Buffer.byteLength(raw.text || '', 'utf8'), cached: true, updatedAt: now, sourceUrl: '',
      };
    });
    store.setChapters(bookId, chapters);
    store.patchBook(bookId, { lastChapter: (chapters[chapters.length - 1] || {}).title || book.lastChapter });
    const p = store.getProgress(bookId);
    if (p) {
      const idx = parseInt(String(p.chapterUid || '').replace('ch_', ''), 10) || 0;
      if (idx < 0 || idx >= chapters.length) store.putProgress({ ...p, chapterUid: 'ch_0', charOffset: 0, percent: 0, updatedAt: now });
    }
    return { type: 'success', bookId, chapterCount: chapters.length, title: t };
  } catch (e) {
    return { type: 'failure', message: (e && e.message) || String(e) };
  }
}

function deleteBook(store, bookId) {
  store.deleteBook(bookId);
  fs.rmSync(bookDir(store, bookId), { recursive: true, force: true });
  fs.rmSync(cacheDirOf(store, bookId), { recursive: true, force: true });
  return true;
}

function clearCache(store, bookId) {
  let freed = 0;
  const dir = cacheDirOf(store, bookId);
  if (fs.existsSync(dir)) {
    for (const f of fs.readdirSync(dir)) { try { freed += fs.statSync(path.join(dir, f)).size; } catch (_) { /* ignore */ } }
    fs.rmSync(dir, { recursive: true, force: true });
  }
  const toc = store.getToc(bookId).map(ch => ({ ...ch, cached: false, contentUri: '' }));
  store.setChapters(bookId, toc);
  return freed;
}

function tempCacheSize(store) {
  let total = 0;
  const walk = (d) => {
    if (!fs.existsSync(d)) return;
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) walk(p); else { try { total += fs.statSync(p).size; } catch (_) { /* ignore */ } }
    }
  };
  walk(store.cacheDir);
  walk(store.tmpDir);
  return total;
}

function clearTempCache(store) {
  const freed = tempCacheSize(store);
  fs.rmSync(store.cacheDir, { recursive: true, force: true });
  fs.rmSync(store.tmpDir, { recursive: true, force: true });
  fs.mkdirSync(store.cacheDir, { recursive: true });
  fs.mkdirSync(store.tmpDir, { recursive: true });
  // 书源章节缓存被清空：标记未缓存
  for (const b of store.listBooks()) {
    if (b.type !== 'source') continue;
    const toc = store.getToc(b.bookId);
    if (toc.some(c => c.cached)) store.setChapters(b.bookId, toc.map(c => ({ ...c, cached: false, contentUri: '' })));
  }
  return freed;
}

// ---------------------------------------------------------------------------
// 文件嗅探 + 结构化导入（书源 / 书籍 JSON / 插件 zip）
// ---------------------------------------------------------------------------
function decodeStructured(bytes) {
  // UTF-8 BOM / UTF-16 / GB18030 统一解码
  const { text } = textutil.decode(bytes);
  return text.replace(/^\uFEFF/, '');
}

/** 嗅探：local_book | structured | backup | plugin | unsupported */
function sniffBuffer(fileName, bytes) {
  const name = String(fileName || '');
  const ext = (name.split('.').pop() || '').toLowerCase();
  if (!bytes || !bytes.length) return { kind: 'unsupported', format: ext, name, message: '文件为空（0 字节）' };
  if (ext === 'epub') return { kind: 'local_book', format: 'epub', name };
  if (ext === 'zip') {
    try {
      const zip = new AdmZip(bytes);
      const names = zip.getEntries().map(e => e.entryName);
      if (names.includes('backup.json')) return { kind: 'backup', format: 'zip', name };
      const jsonEntry = names.find(n => /\.json$/i.test(n));
      if (jsonEntry) {
        const txt = zip.readAsText(jsonEntry);
        try {
          const o = JSON.parse(txt);
          if (o && (o.sources || o.bookSources || o.type === 'book_source')) return { kind: 'plugin', format: 'zip', name, text: txt };
          return { kind: 'structured', format: 'zip', name, text: txt };
        } catch (_) { /* fallthrough */ }
      }
      return { kind: 'unsupported', format: 'zip', name, message: '压缩包内未找到书源 JSON、书籍 JSON 或 ONEBOOK 备份（backup.json）' };
    } catch (e) { return { kind: 'unsupported', format: 'zip', name, message: '无法读取压缩包' }; }
  }
  if (ext === 'json') {
    if (bytes.length > MAX_STRUCTURED_BYTES) return { kind: 'unsupported', format: ext, name, message: '文件过大（超过 30MB），无法作为书源 / 书籍数据导入' };
    const text = decodeStructured(bytes);
    if (!text.trim()) return { kind: 'unsupported', format: ext, name, message: '文件内容为空或无法解码为文本' };
    try {
      const o = JSON.parse(text);
      if (o && typeof o === 'object' && !Array.isArray(o) && (o.type === 'book_source' || o.type === 'source') && (o.sources || o.bookSources)) {
        return { kind: 'plugin', format: 'json', name, text };
      }
    } catch (_) { /* 继续按书源解析，给出具体错误 */ }
    return { kind: 'structured', format: 'json', name, text };
  }
  if (ext === 'txt') {
    const head = textutil.decode(bytes.subarray(0, Math.min(bytes.length, 4096))).text.replace(/^\uFEFF/, '').trimStart();
    if ((head.startsWith('{') || head.startsWith('[')) && /"(bookSourceUrl|bookSourceName|ruleSearch|bookUrl|sources|bookSources)"/.test(head)) {
      return { kind: 'structured', format: 'txt', name, text: decodeStructured(bytes) };
    }
    return { kind: 'local_book', format: 'txt', name };
  }
  return { kind: 'unsupported', format: ext || '?', name, message: `暂不支持 .${ext || '?'} 格式（支持 TXT / EPUB 电子书、书源 JSON、书籍 JSON 与 ONEBOOK 备份包）` };
}

function looksLikeBook(o) {
  if (!o || typeof o !== 'object' || Array.isArray(o)) return false;
  if (sourcesMod.looksLikeSource(o)) return false;
  return typeof o.bookUrl === 'string' && o.bookUrl.trim() !== '' && (typeof o.name === 'string' || typeof o.title === 'string');
}

/** 从任意 JSON 结构收集书源与书籍对象 */
function collectPayload(o, acc) {
  if (Array.isArray(o)) { for (const it of o) collectPayload(it, acc); return; }
  if (!o || typeof o !== 'object') return;
  if (sourcesMod.looksLikeSource(o)) {
    acc.sourceRaw.push(o);
    if (Array.isArray(o.books)) for (const b of o.books) collectPayload(b, acc);
    return;
  }
  if (looksLikeBook(o)) { acc.bookRaw.push(o); return; }
  for (const k of Object.keys(o)) {
    const v = o[k];
    if (v && typeof v === 'object') collectPayload(v, acc);
  }
}

function importStructured(store, repo, text) {
  const outcome = {
    addedSources: 0, updatedSources: 0, skippedSources: 0, addedBooks: 0, existingBooks: 0, skippedBooks: 0,
    messages: [], warnings: 0, fatal: '', addedBookNames: [], primarySourceUrl: '', newSourceIds: [],
  };
  if (!text || !String(text).trim()) { outcome.fatal = '内容为空，无法导入'; return outcome; }
  let root;
  try { root = JSON.parse(String(text).replace(/^\uFEFF/, '').trim()); }
  catch (e) {
    // 容忍首尾说明文字：尝试提取第一个 JSON 值
    const t = String(text).trim();
    const starts = [t.indexOf('['), t.indexOf('{')].filter(x => x >= 0).sort((a, b) => a - b);
    let raw = null;
    for (const st of starts) { raw = sourcesMod.extractJsonValue(t, st); if (raw) break; }
    if (!raw) { outcome.fatal = '不是有效的书源 / 书籍 JSON'; return outcome; }
    try { root = JSON.parse(raw); } catch (e2) { outcome.fatal = '不是有效的书源 / 书籍 JSON'; return outcome; }
  }
  const acc = { sourceRaw: [], bookRaw: [] };
  collectPayload(root, acc);

  const existing = new Map(store.listSources().map(s => [s.id, s]));
  const parsedSources = [];
  for (const raw of acc.sourceRaw) {
    let s;
    try { s = sourcesMod.parseBookSource(raw); } catch (e) { outcome.skippedSources++; outcome.messages.push('书源解析失败：' + e.message); continue; }
    const issues = sourcesMod.validate(s);
    const fatal = issues.filter(i => i.fatal);
    if (fatal.length) { outcome.skippedSources++; outcome.messages.push(`书源「${s.name || s.url || '未命名'}」跳过：${fatal[0].message}`); continue; }
    if (!s.name) s.name = (() => { try { return new URL(s.url).host; } catch (_) { return '未命名书源'; } })();
    outcome.warnings += issues.filter(i => !i.fatal).length;
    const old = existing.get(s.url);
    if (old) {
      // 更新时保留用户启停状态与健康度
      const ent = sourcesMod.toEntity(s, {
        enabled: old.enabled, successRate: old.successRate, p75Ms: old.p75Ms, health: old.health,
        lastCheckAt: old.lastCheckAt, lastUpdateTime: Date.now(),
      });
      ent.enabled = old.enabled;
      store.putSource(ent);
      outcome.updatedSources++;
    } else {
      store.putSource(sourcesMod.toEntity(s));
      outcome.addedSources++;
      outcome.newSourceIds.push(s.url);
      existing.set(s.url, { id: s.url });
    }
    parsedSources.push(s);
    if (!outcome.primarySourceUrl) outcome.primarySourceUrl = s.url;
  }

  // 书籍
  const allSources = store.listSources();
  for (const raw of acc.bookRaw) {
    const book = {
      name: String(raw.name || raw.title || '').trim(), author: String(raw.author || '').trim(),
      bookUrl: String(raw.bookUrl || '').trim(), intro: String(raw.intro || '').trim(),
      kind: String(raw.kind || '').trim(), wordCount: String(raw.wordCount || ''), lastChapter: String(raw.lastChapter || '').trim(),
    };
    if (!book.name || !book.bookUrl) { outcome.skippedBooks++; continue; }
    let src = null;
    const sid = raw.sourceId || raw.origin || raw.sourceUrl;
    if (sid && typeof sid === 'string') src = allSources.find(s => s.id === sid) || parsedSources.find(s => s.url === sid) || null;
    if (!src && raw.sourceName) src = allSources.find(s => s.name === raw.sourceName) || parsedSources.find(s => s.name === raw.sourceName) || null;
    if (!src && parsedSources.length === 1) src = parsedSources[0];
    if (!src) {
      try {
        const h = new URL(book.bookUrl).host;
        src = allSources.find(s => { try { return new URL(s.url).host === h; } catch (_) { return false; } }) || null;
      } catch (_) { src = null; }
    }
    if (!src) { outcome.skippedBooks++; outcome.messages.push(`《${book.name}》未加入书架：缺少对应书源，请先导入对应书源`); continue; }
    const res = repo.addImportedBook(sourcesMod.fromEntity(src), book);
    if (res === 'ADDED') { outcome.addedBooks++; outcome.addedBookNames.push(book.name); } else outcome.existingBooks++;
  }
  if (!acc.sourceRaw.length && !acc.bookRaw.length) {
    outcome.fatal = '未识别到书源或书籍数据。\n需要开源阅读书源 JSON（bookSourceUrl / ruleSearch / searchUrl）或书籍 JSON（bookUrl / name / origin）。';
  }
  outcome.messages = outcome.messages.slice(0, 20);
  return outcome;
}

// ---------------------------------------------------------------------------
// 阅读器章节读取
// ---------------------------------------------------------------------------
class Library {
  constructor(store, repo, opts = {}) {
    this.store = store;
    this.repo = repo;
    this.isPluginEnabled = opts.isPluginEnabled || (() => true);
  }

  /** 读取章节正文（已净化纯文本，不含标题） */
  async getChapterContent(bookId, uid, opts = {}) {
    const book = this.store.getBook(bookId);
    if (!book) throw new RuleError('书籍不存在');
    const chapter = this.store.getChapter(bookId, uid);
    if (!chapter) throw new RuleError('章节不存在');
    if (book.type === 'local') {
      if (!chapter.contentUri) throw new RuleError('章节内容为空');
      try { return fs.readFileSync(chapter.contentUri, 'utf8'); }
      catch (e) { throw new RuleError('读取章节失败：' + e.message); }
    }
    // 书源书
    if (chapter.cached && chapter.contentUri && fs.existsSync(chapter.contentUri)) {
      try { return fs.readFileSync(chapter.contentUri, 'utf8'); } catch (_) { /* 重新抓取 */ }
    }
    if (opts.cacheOnly) throw new RuleError('章节尚未缓存');
    const entity = this.store.getSource(book.origin);
    if (!entity) throw new RuleError('书源已删除，无法加载未缓存章节');
    if (!this.isPluginEnabled('source')) throw new RuleError('「书源」插件未启用（或所属扩展插件已停用），可到 我的 → 插件 开启后重试');
    const ext = this.store.getPluginState().externals.find(e => (e.sourceIds || []).includes(entity.id));
    if (ext && !this.isPluginEnabled(ext.id)) throw new RuleError('「书源」插件未启用（或所属扩展插件已停用），可到 我的 → 插件 开启后重试');
    if (!entity.enabled) throw new RuleError('书源已停用，可在书源页重新启用后重试');
    if (!chapter.sourceUrl) throw new RuleError('章节地址为空');
    const source = sourcesMod.fromEntity(entity);
    const started = Date.now();
    try {
      const content = await this.repo.content(source, chapter.sourceUrl);
      const text = (content.text && content.text.trim()) ? content.text : '（本章正文为空）';
      const dir = cacheDirOf(this.store, bookId);
      fs.mkdirSync(dir, { recursive: true });
      const file = path.join(dir, `${uid}.txt`);
      fs.writeFileSync(file, text, 'utf8');
      this.store.putChapter(bookId, { ...chapter, cached: true, contentUri: file, byteLen: Buffer.byteLength(text, 'utf8'), updatedAt: Date.now() });
      this.repo.recordHealth(source.url, true, Date.now() - started);
      return text;
    } catch (e) {
      this.repo.recordHealth(source.url, false, Date.now() - started);
      throw new RuleError((e && e.message) || '正文加载失败');
    }
  }

  chapterCached(bookId, uid) {
    const ch = this.store.getChapter(bookId, uid);
    return !!(ch && ch.cached && ch.contentUri && fs.existsSync(ch.contentUri));
  }
}

module.exports = {
  importLocalBook, updateMetaAndResplit, deleteBook, clearCache, tempCacheSize, clearTempCache,
  sniffBuffer, importStructured, decodeStructured, Library, partsDir, cacheDirOf, partFile,
};
