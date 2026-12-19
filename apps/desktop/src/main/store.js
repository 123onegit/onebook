'use strict';
/**
 * 本地数据仓库：单文件 JSON（data.json）+ 原子写入 + 防抖落盘。
 * 数据全部保存在本机用户数据目录，无账号、无云端、无遥测。
 * 表结构对齐安卓版 Room schema：books / chapters / reading_progress /
 * book_sources / book_source_bindings / annotations / import_tasks / prefs / plugins。
 */
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const SCHEMA_VERSION = 1;

function emptyDb() {
  return {
    schemaVersion: SCHEMA_VERSION,
    books: {},
    chapters: {},      // bookId -> { uid: chapter }
    progress: {},      // bookId -> progress
    sources: {},       // id -> source entity
    bindings: {},      // bookId -> { sourceId: binding }
    annotations: [],   // list
    tasks: [],         // list
    prefs: {},
    plugins: { toggles: {}, externals: [] },
    seq: { annotation: 0, task: 0 },
  };
}

class Store {
  constructor(dataDir) {
    this.dataDir = dataDir;
    this.file = path.join(dataDir, 'data.json');
    this.booksDir = path.join(dataDir, 'books');   // 本地书分片 / 原文件副本
    this.cacheDir = path.join(dataDir, 'cache');   // 书源章节缓存
    this.tmpDir = path.join(dataDir, 'tmp');
    for (const d of [dataDir, this.booksDir, this.cacheDir, this.tmpDir]) fs.mkdirSync(d, { recursive: true });
    this.db = this._load();
    this._timer = null;
  }

  _load() {
    try {
      if (fs.existsSync(this.file)) {
        const raw = JSON.parse(fs.readFileSync(this.file, 'utf8'));
        const base = emptyDb();
        return {
          ...base, ...raw,
          prefs: { ...raw.prefs },
          plugins: { toggles: {}, externals: [], ...(raw.plugins || {}) },
          seq: { ...base.seq, ...(raw.seq || {}) },
          books: raw.books || {},
          chapters: raw.chapters || {},
          progress: raw.progress || {},
          sources: raw.sources || {},
          bindings: raw.bindings || {},
          annotations: raw.annotations || [],
          tasks: raw.tasks || [],
        };
      }
    } catch (e) {
      // 数据损坏时保留坏文件备份，避免静默丢数据
      try { fs.copyFileSync(this.file, this.file + '.corrupt-' + Date.now()); } catch (_) { /* ignore */ }
    }
    return emptyDb();
  }

  save() {
    if (this._timer) return;
    this._timer = setTimeout(() => { this._timer = null; this.flush(); }, 150);
  }

  flush() {
    if (this._timer) { clearTimeout(this._timer); this._timer = null; }
    const tmp = this.file + '.tmp';
    fs.writeFileSync(tmp, JSON.stringify(this.db), 'utf8');
    fs.renameSync(tmp, this.file);
  }

  // ---------------- books ----------------
  listBooks() { return Object.values(this.db.books); }
  getBook(id) { return this.db.books[id] || null; }
  putBook(book) { this.db.books[book.bookId] = book; this.save(); }
  patchBook(id, patch) {
    const b = this.db.books[id];
    if (!b) return null;
    Object.assign(b, patch);
    this.save();
    return b;
  }
  deleteBook(id) {
    delete this.db.books[id];
    delete this.db.chapters[id];
    delete this.db.progress[id];
    delete this.db.bindings[id];
    this.db.annotations = this.db.annotations.filter(a => a.bookId !== id);
    this.save();
  }

  // ---------------- chapters ----------------
  getToc(bookId) {
    const m = this.db.chapters[bookId] || {};
    return Object.values(m).sort((a, b) => a.idx - b.idx);
  }
  getChapter(bookId, uid) { return (this.db.chapters[bookId] || {})[uid] || null; }
  setChapters(bookId, list) {
    const m = {};
    for (const ch of list) m[ch.uid] = ch;
    this.db.chapters[bookId] = m;
    this.save();
  }
  putChapter(bookId, ch) {
    if (!this.db.chapters[bookId]) this.db.chapters[bookId] = {};
    this.db.chapters[bookId][ch.uid] = ch;
    this.save();
  }
  chapterCount(bookId) { return Object.keys(this.db.chapters[bookId] || {}).length; }
  allChapters() {
    const out = [];
    for (const m of Object.values(this.db.chapters)) out.push(...Object.values(m));
    return out;
  }

  // ---------------- progress ----------------
  getProgress(bookId) { return this.db.progress[bookId] || null; }
  putProgress(p) { this.db.progress[p.bookId] = p; this.save(); return p; }
  deleteProgress(bookId) { delete this.db.progress[bookId]; this.save(); }
  allProgress() { return Object.values(this.db.progress); }

  // ---------------- sources ----------------
  listSources() { return Object.values(this.db.sources); }
  getSource(id) { return this.db.sources[id] || null; }
  putSource(entity) { this.db.sources[entity.id] = entity; this.save(); return entity; }
  deleteSource(id) { delete this.db.sources[id]; this.save(); }
  updateSourceHealth(id, patch) {
    const s = this.db.sources[id];
    if (!s) return null;
    Object.assign(s, patch);
    this.save();
    return s;
  }

  // ---------------- bindings ----------------
  getBindings(bookId) { return Object.values(this.db.bindings[bookId] || {}); }
  allBindings() {
    const out = [];
    for (const m of Object.values(this.db.bindings)) out.push(...Object.values(m));
    return out;
  }
  putBinding(b) {
    if (!this.db.bindings[b.bookId]) this.db.bindings[b.bookId] = {};
    this.db.bindings[b.bookId][b.sourceId] = b;
    this.save();
  }
  setActiveBinding(bookId, sourceId) {
    const m = this.db.bindings[bookId] || {};
    for (const b of Object.values(m)) b.active = b.sourceId === sourceId;
    this.save();
  }

  // ---------------- annotations ----------------
  listAnnotations(filter = {}) {
    return this.db.annotations.filter(a =>
      (!filter.bookId || a.bookId === filter.bookId) &&
      (!filter.chapterUid || a.chapterUid === filter.chapterUid) &&
      (!filter.type || a.type === filter.type));
  }
  addAnnotation(a) {
    const id = ++this.db.seq.annotation;
    const row = { ...a, id };
    this.db.annotations.push(row);
    this.save();
    return row;
  }
  deleteAnnotation(id) {
    const n = this.db.annotations.length;
    this.db.annotations = this.db.annotations.filter(a => a.id !== id);
    this.save();
    return this.db.annotations.length !== n;
  }

  // ---------------- tasks ----------------
  listTasks() { return [...this.db.tasks].sort((a, b) => b.id - a.id).slice(0, 60); }
  addTask(t) {
    const id = ++this.db.seq.task;
    const row = { id, createdAt: Date.now(), state: 'importing', progress: 0, error: '', bookId: '', format: '', ...t };
    this.db.tasks.push(row);
    if (this.db.tasks.length > 300) this.db.tasks.splice(0, this.db.tasks.length - 300);
    this.save();
    return row;
  }
  updateTask(id, patch) {
    const t = this.db.tasks.find(x => x.id === id);
    if (t) { Object.assign(t, patch); this.save(); }
    return t;
  }
  clearTasks() { this.db.tasks = []; this.save(); }

  // ---------------- prefs / plugins ----------------
  getPrefs() { return { ...this.db.prefs }; }
  setPrefs(patch) { Object.assign(this.db.prefs, patch); this.save(); return this.getPrefs(); }

  getPluginState() { return this.db.plugins; }
  setPluginToggle(id, enabled) {
    this.db.plugins.toggles[id] = !!enabled;
    if (id.startsWith('ext_')) {
      // 扩展插件同步启停其书源
      const ext = this.db.plugins.externals.find(e => e.id === id);
      if (ext) for (const sid of ext.sourceIds) { const s = this.db.sources[sid]; if (s) s.enabled = !!enabled; }
    }
    this.save();
  }
  setPluginExternals(list) { this.db.plugins.externals = list; this.save(); }

  // ---------------- maintenance ----------------
  allAnnotations() { return [...this.db.annotations]; }
  allSources() { return Object.values(this.db.sources); }

  clearAllData() {
    this.db.books = {};
    this.db.chapters = {};
    this.db.progress = {};
    this.db.sources = {};
    this.db.bindings = {};
    this.db.annotations = [];
    this.db.tasks = [];
    this.db.plugins.externals = [];
    this.save();
    fs.rmSync(this.booksDir, { recursive: true, force: true });
    fs.rmSync(this.cacheDir, { recursive: true, force: true });
    fs.mkdirSync(this.booksDir, { recursive: true });
    fs.mkdirSync(this.cacheDir, { recursive: true });
  }

  sha256(s) { return crypto.createHash('sha256').update(String(s), 'utf8').digest('hex'); }
}

module.exports = { Store, SCHEMA_VERSION };
