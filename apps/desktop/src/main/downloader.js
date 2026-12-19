'use strict';
/**
 * 离线下载（对齐安卓 BookDownloader）：把书源书籍逐章抓取/读取缓存为 TXT。
 * 输出：书名 / 作者：xxx / 章节标题 + 正文（UTF-8）。
 */
const fs = require('fs');
const path = require('path');

function safeFileName(s) {
  return String(s || '未命名').replace(/[\\/:*?"<>|\r\n]+/g, ' ').trim().slice(0, 80) || '未命名';
}

/**
 * @param {object} store
 * @param {import('./importer').Library} library
 * @param {string} bookId
 * @param {string} outPath
 * @param {(p:object)=>void} onProgress
 * @param {()=>boolean} isCancelled
 */
async function downloadBook(store, library, bookId, outPath, onProgress = () => {}, isCancelled = () => false) {
  const book = store.getBook(bookId);
  if (!book) throw new Error('书籍不存在');
  if (book.type !== 'source') throw new Error('仅书源书籍支持下载全书（本地书已在本机）');
  const toc = store.getToc(bookId);
  if (!toc.length) throw new Error('目录为空，请先刷新目录');
  const total = toc.length;
  let cached = 0; let failed = 0; let done = 0; let bytes = 0;
  const lines = [];
  const head = [book.title, book.author ? `作者：${book.author}` : '', ''].filter((x, i) => x || i === 2 ? x : false);
  lines.push(...head);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });

  for (let i = 0; i < total; i++) {
    if (isCancelled()) return { ok: false, cancelled: true, total, done, cached, failed, bytes, name: book.title };
    const ch = toc[i];
    const wasCached = library.chapterCached(bookId, ch.uid);
    try {
      const text = await library.getChapterContent(bookId, ch.uid);
      if (wasCached) cached++;
      lines.push(ch.title, '', text, '', '');
      bytes += Buffer.byteLength(text, 'utf8');
    } catch (e) {
      failed++;
      lines.push(ch.title, '', `（本章下载失败：${(e && e.message) || '未知错误'}）`, '', '');
    }
    done++;
    if (onProgress) {
      onProgress({ bookId, title: book.title, done, total, cached, failed, bytes });
      await new Promise(r => setImmediate(r));
    }
  }
  fs.writeFileSync(outPath, lines.join('\n'), 'utf8');
  return { ok: true, path: outPath, total, done, cached, failed, bytes, name: book.title };
}

module.exports = { downloadBook, safeFileName };
