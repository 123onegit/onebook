'use strict';
/**
 * 单文件 zip 备份（对齐安卓 BackupManager，schemaVersion = 3，可与安卓版互相恢复）：
 * backup.json（书籍/章节/进度/标注/书源/绑定/设置）+ 已缓存正文与原文件副本。
 * 恢复：同 bookId 进度取较新者，标注去重合并，书源同 URL 覆盖。
 */
const fs = require('fs');
const path = require('path');
const AdmZip = require('adm-zip');
const textutil = require('./textutil');
const sourcesMod = require('./sources');
const crypto = require('crypto');

const SCHEMA_VERSION = 3;
const PREF_KEYS = ['fontSizeSp', 'lineSpacing', 'paraSpacing', 'marginDp', 'theme', 'pageMode', 'shelfMode', 'shelfSort', 'ttsTier', 'ttsRate', 'ttsEmotion', 'ttsNarrDiff', 'ttsPrefetch', 'ttsOutbound', 'ttsAutoPage', 'ttsEndpoint', 'ttsVoice', 'tapLeftForward', 'autoReadRate', 'fontFamily', 'showAnnotations', 'autoRead', 'brightness'];

function snapshotPrefs(store) {
  const p = store.getPrefs();
  const out = {};
  for (const k of PREF_KEYS) if (p[k] !== undefined) out[k] = p[k];
  return out;
}

function exportBackup(store, destPath, includeContent = true) {
  const books = store.listBooks();
  const chapters = store.allChapters();
  const progress = store.allProgress();
  const annotations = store.allAnnotations();
  const sources = store.listSources().map(s => { try { return JSON.parse(s.json); } catch (_) { return { bookSourceUrl: s.url, bookSourceName: s.name }; } });
  const bindings = store.allBindings();
  const manifest = {
    schemaVersion: SCHEMA_VERSION, exportedAt: Date.now(), app: 'onebook',
    books, chapters, progress, annotations, sourceBindings: bindings, sources, prefs: snapshotPrefs(store),
  };
  const zip = new AdmZip();
  zip.addFile('backup.json', Buffer.from(JSON.stringify(manifest), 'utf8'));
  let fileCount = 0;
  if (includeContent) {
    for (const ch of chapters) {
      if (!ch.cached || !ch.contentUri) continue;
      if (!fs.existsSync(ch.contentUri)) continue;
      zip.addFile(`content/${ch.bookId}/${ch.uid}.txt`, fs.readFileSync(ch.contentUri));
      fileCount++;
    }
    for (const b of books) {
      if (!b.sourcePath || !fs.existsSync(b.sourcePath)) continue;
      const ext = (b.sourcePath.split('.').pop() || b.format || 'txt').toLowerCase();
      zip.addFile(`source/${b.bookId}.${ext}`, fs.readFileSync(b.sourcePath));
      fileCount++;
    }
  }
  fs.mkdirSync(path.dirname(destPath), { recursive: true });
  zip.writeZip(destPath);
  store.setPrefs({ lastBackupAt: Date.now() });
  return {
    books: books.length, chapters: chapters.length, sources: sources.length,
    annotations: annotations.length, progress: progress.length, contentFiles: fileCount,
  };
}

function restoreBackup(store, srcPath) {
  const zip = new AdmZip(srcPath);
  const entries = zip.getEntries();
  const manifestEntry = entries.find(e => e.entryName === 'backup.json');
  if (!manifestEntry) throw new Error('不是有效的 ONEBOOK 备份包（缺少 backup.json）');
  const m = JSON.parse(zip.readAsText(manifestEntry));
  const version = Number(m.schemaVersion) || 1;
  if (version > SCHEMA_VERSION) throw new Error(`备份版本 ${version} 高于当前应用支持的 ${SCHEMA_VERSION}，请升级应用后再恢复`);

  const books = Array.isArray(m.books) ? m.books : [];
  const chapters = Array.isArray(m.chapters) ? m.chapters : [];
  const progress = Array.isArray(m.progress) ? m.progress : [];
  const annotations = Array.isArray(m.annotations) ? m.annotations : [];
  const bindings = Array.isArray(m.sourceBindings) ? m.sourceBindings : [];
  const sources = Array.isArray(m.sources) ? m.sources : [];

  let sourceCount = 0;
  for (const raw of sources) {
    try {
      const parsed = sourcesMod.parseBookSource(raw);
      if (!parsed.url) continue;
      store.putSource(sourcesMod.toEntity(parsed, { successRate: 0, p75Ms: 0, health: 'unknown', lastCheckAt: 0, lastUpdateTime: Date.now() }));
      sourceCount++;
    } catch (_) { /* skip */ }
  }

  const entryMap = new Map(entries.map(e => [e.entryName.replace(/\\/g, '/'), e]));
  const chaptersByBook = new Map();
  for (const ch of chapters) {
    if (!chaptersByBook.has(ch.bookId)) chaptersByBook.set(ch.bookId, []);
    chaptersByBook.get(ch.bookId).push(ch);
  }

  let contentCount = 0;
  let restoredChapters = 0;
  for (const b of books) {
    if (!b || !b.bookId) continue;
    const isSource = b.type === 'source';
    const list = chaptersByBook.get(b.bookId) || [];
    const now = Date.now();
    const newChapters = [];
    for (const ch of list) {
      const tmpEntry = entryMap.get(`content/${b.bookId}/${ch.uid}.txt`);
      let contentUri = '';
      let cached = false;
      if (tmpEntry && ch.cached) {
        const targetDir = isSource ? path.join(store.cacheDir, b.bookId) : path.join(store.booksDir, b.bookId, 'parts');
        fs.mkdirSync(targetDir, { recursive: true });
        const target = path.join(targetDir, `${ch.uid}.txt`);
        fs.writeFileSync(target, tmpEntry.getData());
        contentUri = target; cached = true; contentCount++;
      } else if (!isSource && ch.cached) {
        // 旧备份只带 source 原文件或未带正文分片：尝试从原文件重新切分（在下面处理）
      }
      newChapters.push({
        bookId: b.bookId, uid: ch.uid, idx: ch.idx, title: ch.title || '', contentUri,
        byteOffset: ch.byteOffset || 0, byteLen: ch.byteLen || 0, cached, updatedAt: ch.updatedAt || now,
        sourceUrl: ch.sourceUrl || '',
      });
    }
    // 原文件副本（source/<bookId>.<ext>）
    let sourcePath = '';
    const srcEntry = entries.find(e => {
      const n = e.entryName.replace(/\\/g, '/');
      return n.startsWith(`source/${b.bookId}.`) && n.indexOf('/', `source/`.length) < 0;
    });
    if (srcEntry) {
      const ext = (srcEntry.entryName.split('.').pop() || b.format || 'txt').toLowerCase();
      const dir = path.join(store.booksDir, b.bookId);
      fs.mkdirSync(dir, { recursive: true });
      sourcePath = path.join(dir, `source.${ext}`);
      fs.writeFileSync(sourcePath, srcEntry.getData());
    } else if (b.sourcePath && !isSource && fs.existsSync(b.sourcePath) && b.sourcePath.startsWith(store.booksDir)) {
      sourcePath = b.sourcePath;
    }
    // 本地书缺少分片但备份里有原文件：用原文件重新切分补齐分片
    if (!isSource && newChapters.length && newChapters.every(c => !c.cached) && sourcePath && fs.existsSync(sourcePath)) {
      try {
        const textutilMod = textutil;
        const epub = require('./epub');
        const bytes = fs.readFileSync(sourcePath);
        let raw;
        if ((b.format || '').toLowerCase() === 'epub') raw = epub.parse(bytes).chapters.map(c => ({ title: c.title, text: c.text }));
        else raw = textutilMod.splitChapters(textutilMod.decode(bytes).text, b.chapterRegex || undefined);
        if (raw.length) {
          const pdir = path.join(store.booksDir, b.bookId, 'parts');
          fs.mkdirSync(pdir, { recursive: true });
          for (let i = 0; i < raw.length; i++) {
            const f = path.join(pdir, `ch_${String(i).padStart(5, '0')}.txt`);
            fs.writeFileSync(f, raw[i].text || '', 'utf8');
            newChapters.push({
              bookId: b.bookId, uid: 'ch_' + i, idx: i, title: raw[i].title, contentUri: f,
              byteOffset: 0, byteLen: Buffer.byteLength(raw[i].text || '', 'utf8'), cached: true, updatedAt: now, sourceUrl: '',
            });
            contentCount++;
          }
        }
      } catch (_) { /* 保留原状态 */ }
    }
    const finalBook = {
      bookId: b.bookId, origin: b.origin || '', originBookId: b.originBookId || '', type: b.type || 'local',
      format: b.format || 'txt', title: b.title || '未命名', author: b.author || '', intro: b.intro || '',
      coverColor: b.coverColor != null ? b.coverColor : textutil.coverColorFor(b.bookId),
      wordCount: b.wordCount || 0, groupId: b.groupId || 0, isTop: !!b.isTop, addedAt: b.addedAt || Date.now(),
      lastReadAt: b.lastReadAt || 0, charset: b.charset || '', chapterRegex: b.chapterRegex || '',
      kind: b.kind || '', lastChapter: b.lastChapter || '', sourcePath: sourcePath || '',
    };
    store.putBook(finalBook);
    if (newChapters.length) {
      const unique = new Map();
      for (const c of newChapters) if (!unique.has(c.uid)) unique.set(c.uid, c);
      store.setChapters(b.bookId, Array.from(unique.values()));
      restoredChapters += unique.size;
    }
  }

  const bookIds = new Set(books.map(b => b.bookId));
  for (const bd of bindings) {
    if (!bd || !bookIds.has(bd.bookId) || !bd.sourceId || !bd.bookUrl) continue;
    store.putBinding({ bookId: bd.bookId, sourceId: bd.sourceId, sourceName: bd.sourceName || '', bookUrl: bd.bookUrl, lastChapter: bd.lastChapter || '', updatedAt: bd.updatedAt || Date.now(), active: !!bd.active });
  }

  let progressCount = 0; let skipped = 0;
  for (const p of progress) {
    if (!p || !bookIds.has(p.bookId)) continue;
    const local = store.getProgress(p.bookId);
    if (local && (local.updatedAt || 0) >= (p.updatedAt || 0)) skipped++;
    else { store.putProgress({ bookId: p.bookId, chapterUid: p.chapterUid || 'ch_0', charOffset: p.charOffset || 0, percent: p.percent || 0, updatedAt: p.updatedAt || Date.now() }); progressCount++; }
  }

  const existingKeys = new Set(store.allAnnotations().map(a => `${a.bookId}|${a.chapterUid}|${a.startOff}|${a.endOff}|${a.type}`));
  let annCount = 0;
  for (const a of annotations) {
    if (!a || !bookIds.has(a.bookId)) continue;
    const key = `${a.bookId}|${a.chapterUid}|${a.startOff}|${a.endOff}|${a.type}`;
    if (existingKeys.has(key)) continue;
    existingKeys.add(key);
    store.addAnnotation({
      bookId: a.bookId, chapterUid: a.chapterUid || '', startOff: a.startOff || 0, endOff: a.endOff || 0,
      contentHash: a.contentHash || '', type: a.type || 'highlight', color: a.color || 'amber',
      content: a.content || '', createdAt: a.createdAt || Date.now(),
    });
    annCount++;
  }

  if (m.prefs && typeof m.prefs === 'object') {
    const patch = {};
    for (const k of PREF_KEYS) if (m.prefs[k] !== undefined && m.prefs[k] !== null) patch[k] = m.prefs[k];
    store.setPrefs(patch);
  }
  return { books: books.length, chapters: restoredChapters, sources: sourceCount, annotations: annCount, progress: progressCount, contentFiles: contentCount, skippedProgress: skipped };
}

module.exports = { exportBackup, restoreBackup, SCHEMA_VERSION, snapshotPrefs };
