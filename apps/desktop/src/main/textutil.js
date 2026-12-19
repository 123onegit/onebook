'use strict';
/** 文本工具：编码探测与解码（UTF-8 / UTF-16 / GBK / GB18030）、章节正则切分、HTML 转纯文本、指纹 */
const crypto = require('crypto');
const iconv = require('iconv-lite');
const cheerio = require('cheerio');

const DEFAULT_CHAPTER_REGEX_SRC =
  '^(第\\s*[0-9一二三四五六七八九十百千万零两]+\\s*[章节卷回部集][^\\n]{0,30}|[Cc]hapter\\s+[0-9IVXLCivxlc]+[^\\n]{0,40}|(序章?|楔子|前言|序言|后记|番外)[^\\n]{0,20})\\s*$';

function defaultRegex() { return new RegExp(DEFAULT_CHAPTER_REGEX_SRC); }

/** 编码探测：BOM 优先，UTF-8 严格解码失败回退 GBK（与安卓版一致） */
function detectCharset(bytes) {
  if (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) return 'UTF-8';
  if (bytes.length >= 2 && bytes[0] === 0xFF && bytes[1] === 0xFE) return 'UTF-16LE';
  if (bytes.length >= 2 && bytes[0] === 0xFE && bytes[1] === 0xFF) return 'UTF-16BE';
  const sample = bytes.subarray(0, Math.min(bytes.length, 64 * 1024));
  try {
    new TextDecoder('utf-8', { fatal: true }).decode(sample);
    return 'UTF-8';
  } catch (e) {
    return 'GBK';
  }
}

function decodeWithCharset(bytes, charset) {
  const cs = (charset || 'UTF-8').toLowerCase().replace(/[^a-z0-9]/g, '');
  if (cs === 'utf8') {
    const clean = (bytes.length >= 3 && bytes[0] === 0xEF && bytes[1] === 0xBB && bytes[2] === 0xBF) ? bytes.subarray(3) : bytes;
    return new TextDecoder('utf-8').decode(clean);
  }
  if (cs === 'utf16le' || cs === 'utf16') return iconv.decode(bytes, 'utf16-le');
  if (cs === 'utf16be') return iconv.decode(bytes, 'utf16-be');
  if (cs === 'gbk' || cs === 'gb2312' || cs === 'gb18030') return iconv.decode(bytes, 'gb18030');
  if (iconv.encodingExists(charset)) return iconv.decode(bytes, charset);
  return new TextDecoder('utf-8').decode(bytes);
}

/** 解码字节 → {charset, text}；charsetHint 可为 HTTP 头或 meta 中读到的编码 */
function decode(bytes, charsetHint) {
  if (charsetHint) {
    const norm = String(charsetHint).trim().toLowerCase();
    if (norm && (iconv.encodingExists(norm) || norm === 'utf8')) {
      try { return { charset: norm.toUpperCase(), text: decodeWithCharset(bytes, norm) }; } catch (_) { /* fallthrough */ }
    }
  }
  const charset = detectCharset(bytes);
  const text = decodeWithCharset(bytes, charset);
  return { charset, text };
}

function pickCharsetFromHead(bytes, contentType) {
  const ct = String(contentType || '');
  const m1 = /charset\s*=\s*["']?([\w-]+)/i.exec(ct);
  if (m1) return m1[1];
  const head = Buffer.from(bytes.subarray(0, Math.min(bytes.length, 4096))).toString('latin1');
  const m2 = /charset\s*=\s*["']?([\w-]+)/i.exec(head);
  return m2 ? m2[1] : '';
}

/** 章节切分：命中 <3 章按 ~35KB 分片（纯净文本模式） */
function splitChapters(text, customRegex) {
  let regex = defaultRegex();
  if (customRegex && String(customRegex).trim()) {
    try { regex = new RegExp(String(customRegex).trim(), 'm'); } catch (_) { regex = defaultRegex(); }
  }
  const marks = [];
  let lineStart = 0;
  const len = text.length;
  for (let i = 0; i <= len; i++) {
    if (i === len || text.charCodeAt(i) === 10) {
      const line = text.slice(lineStart, i).trim();
      if (line.length > 0 && line.length <= 50 && regex.test(line)) marks.push({ start: lineStart, end: i, title: line });
      lineStart = i + 1;
    }
  }
  const chapters = [];
  if (marks.length >= 3) {
    for (let m = 0; m < marks.length; m++) {
      const mk = marks[m];
      const bodyStart = mk.end + 1;
      const bodyEnd = m + 1 < marks.length ? marks[m + 1].start : len;
      chapters.push({
        title: mk.title,
        text: text.slice(Math.min(bodyStart, len), bodyEnd).trim(),
        startChar: mk.start,
        endChar: bodyEnd,
      });
    }
  } else {
    const chunk = 35000;
    let idx = 0;
    let s = 0;
    while (s < len) {
      let e = Math.min(s + chunk, len);
      if (e < len) {
        const nl = text.lastIndexOf('\n', e);
        if (nl > s + chunk / 2) e = nl + 1;
      }
      const seg = text.slice(s, e);
      const firstLine = (seg.split('\n').find(x => x.trim()) || '').trim().slice(0, 30) || `第${idx + 1}部分`;
      chapters.push({ title: `第${idx + 1}部分 · ${firstLine}`, text: seg, startChar: s, endChar: e });
      idx++;
      s = e;
    }
  }
  return chapters;
}

function stripTags(html) {
  return String(html).replace(/<[^>]+>/g, '');
}

/** HTML → 纯文本（去 script/style，块级标签换行，实体解码，去空行） */
function htmlToText(html) {
  let s = String(html)
    .replace(/<(script|style)[^>]*>[\s\S]*?<\/\1>/gi, '')
    .replace(/<(br|\/p|\/div|\/h[1-6]|\/li|\/tr)[^>]*>/gi, '\n');
  s = stripTags(s);
  let decoded = s;
  try {
    const $ = cheerio.load('<body>' + s + '</body>');
    decoded = $('body').text();
  } catch (_) { /* 保留未解码文本 */ }
  return decoded.split('\n').map(x => x.trim()).filter(Boolean).join('\n');
}

function decodeEntities(s) {
  try {
    const $ = cheerio.load('<body>' + String(s) + '</body>');
    return $('body').text();
  } catch (_) { return String(s); }
}

/** 从正文头部猜作者：「作者：xxx」 */
function guessAuthor(text) {
  const head = text.slice(0, 600);
  const m = /作\s*者\s*[：:]\s*([^\n\r]{1,20})/.exec(head);
  return m ? m[1].trim() : '';
}

function guessTitle(fileName, text) {
  const fromName = String(fileName).replace(/\.[^.]+$/, '').trim();
  if (fromName && fromName.length <= 40) return fromName;
  const line = text.split('\n').find(x => x.trim());
  return line ? line.trim().slice(0, 30) : null;
}

/** 快速指纹：长度 + 头/中采样哈希 */
function fingerprint(bytes) {
  const h = crypto.createHash('sha1');
  h.update(String(bytes.length));
  h.update(bytes.subarray(0, Math.min(1024, bytes.length)));
  if (bytes.length > 2048) h.update(bytes.subarray(Math.floor(bytes.length / 2), Math.floor(bytes.length / 2) + 1024));
  return `${bytes.length}:${h.digest('hex').slice(0, 16)}`;
}

function sha256(s) { return crypto.createHash('sha256').update(String(s), 'utf8').digest('hex'); }
function md5(s) { return crypto.createHash('md5').update(String(s), 'utf8').digest('hex'); }

function humanSize(bytes) {
  const n = Number(bytes) || 0;
  if (n >= 1024 * 1024 * 1024) return (n / 1073741824).toFixed(1) + ' GB';
  if (n >= 1024 * 1024) return (n / 1048576).toFixed(1) + ' MB';
  if (n >= 1024) return (n / 1024).toFixed(1) + ' KB';
  return n + ' B';
}

const COVER_PALETTE = ['#4A6C87', '#5B8DBE', '#67A67B', '#D98E5A', '#9B7EBD', '#C26A6A', '#5FA8A0', '#8A7A55'];
function coverColorFor(seed) {
  const hex = crypto.createHash('md5').update(String(seed)).digest('hex').slice(0, 6);
  return COVER_PALETTE[parseInt(hex, 16) % COVER_PALETTE.length];
}

function normalizeBookText(s) {
  if (!s) return '';
  let out = '';
  for (const ch of String(s).toLowerCase()) {
    if (/[\p{L}\p{N}]/u.test(ch)) out += ch;
  }
  return out;
}

function parseWordCount(s) {
  const t = String(s || '').trim();
  if (!t) return 0;
  const m = /[0-9]+(\.[0-9]+)?/.exec(t);
  if (!m) return 0;
  const num = parseFloat(m[0]);
  if (t.includes('亿')) return Math.floor(num * 1e8);
  if (t.includes('万')) return Math.floor(num * 1e4);
  if (t.includes('千')) return Math.floor(num * 1e3);
  return Math.floor(num);
}

/** 粗略中文常用字判断：用于在 UTF-8 解码失败/乱码时回退（仅作辅助） */
function looksLikeMojibake(text) {
  const sample = String(text).slice(0, 2000);
  if (!sample) return false;
  const bad = (sample.match(/[\uFFFD]/g) || []).length;
  return bad > sample.length * 0.05;
}

module.exports = {
  DEFAULT_CHAPTER_REGEX_SRC, defaultRegex, detectCharset, decode, decodeWithCharset, pickCharsetFromHead,
  splitChapters, stripTags, htmlToText, decodeEntities, guessAuthor, guessTitle, fingerprint,
  sha256, md5, humanSize, coverColorFor, COVER_PALETTE, normalizeBookText, parseWordCount, looksLikeMojibake,
};
