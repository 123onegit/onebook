'use strict';
/**
 * 规则引擎（Windows 版，对齐安卓 RuleEngine.kt）：
 * 兼容开源阅读（Legado）书源规则语法：
 *  CSS / 默认 JSoup 规则（class. tag. id. text. children、索引、!排除）、XPath（基础子集）、
 *  JSONPath、@js / <js>、{{模板}}、##正则替换、||备选、&&合并，以及 result / src / baseUrl 上下文。
 * JS 沙箱使用 Node vm：java.ajax 同步请求通过「中断 → 子进程 HTTP → 重放脚本」桥接；
 * org.jsoup / md5 / setContent / getElement 等宿主能力由 cheerio 同步实现。
 */
const vm = require('vm');
const cheerio = require('cheerio');
const textutil = require('./textutil');
const http = require('./httpclient');
const { RuleError } = http;

// ---------------------------------------------------------------------------
// JsonPath（轻量：$.a.b、[0]、[-1]、[*]、['key']、[start:end] 切片）
// ---------------------------------------------------------------------------
const JsonPath = {
  query(root, path) { const all = this.queryAll(root, path); return all.length ? all[0] : undefined; },
  queryAll(root, path) {
    let p = String(path || '').trim();
    if (p.startsWith('$')) p = p.slice(1);
    const tokens = this.tokenize(p);
    let current = [root];
    for (const t of tokens) {
      const next = [];
      for (const node of current) {
        if (node === null || node === undefined) continue;
        if (t === '[*]' || t === '[*].*') {
          if (Array.isArray(node)) next.push(...node);
          else if (typeof node === 'object') next.push(...Object.values(node));
          continue;
        }
        if (t.startsWith('[') && t.endsWith(']')) {
          const inner = t.slice(1, -1).trim();
          if (Array.isArray(node) && inner.includes(':')) {
            const seg = inner.split(':');
            const len = node.length;
            let start = parseInt(seg[0], 10); let end = parseInt(seg[1], 10);
            if (Number.isNaN(start)) start = 0;
            if (Number.isNaN(end)) end = len;
            if (start < 0) start = len + start;
            if (end < 0) end = len + end;
            start = Math.max(0, Math.min(len, start)); end = Math.max(0, Math.min(len, end));
            for (let i = start; i < end; i++) if (node[i] !== undefined) next.push(node[i]);
          } else if (Array.isArray(node)) {
            const idx = parseInt(inner, 10);
            if (!Number.isNaN(idx)) {
              const i = idx < 0 ? node.length + idx : idx;
              if (i >= 0 && i < node.length) next.push(node[i]);
            }
          } else if (typeof node === 'object') {
            const key = inner.replace(/^['"]|['"]$/g, '');
            if (Object.prototype.hasOwnProperty.call(node, key)) next.push(node[key]);
          }
          continue;
        }
        if (Array.isArray(node)) {
          for (const item of node) {
            if (item && typeof item === 'object' && !Array.isArray(item) && Object.prototype.hasOwnProperty.call(item, t)) next.push(item[t]);
          }
        } else if (typeof node === 'object') {
          if (Object.prototype.hasOwnProperty.call(node, t)) next.push(node[t]);
        }
      }
      current = next;
    }
    return current;
  },
  tokenize(path) {
    const out = []; let i = 0; let sb = '';
    while (i < path.length) {
      const c = path[i];
      if (c === '.') { if (sb) { out.push(sb); sb = ''; } i++; }
      else if (c === '[') {
        if (sb) { out.push(sb); sb = ''; }
        const end = path.indexOf(']', i);
        if (end < 0) i++; else { out.push(path.slice(i, end + 1)); i = end + 1; }
      } else { sb += c; i++; }
    }
    if (sb) out.push(sb);
    return out;
  },
};

// ---------------------------------------------------------------------------
// DOM 引用（cheerio 封装）
// ---------------------------------------------------------------------------
class Ref {
  constructor($, sel, isDoc) { this.$ = $; this.sel = sel; this.isDoc = !!isDoc; }
  get length() { return this.sel.length; }
  first() { return new Ref(this.$, this.sel.eq(0), false); }
  toArray() { return this.sel.toArray(); }
}

function loadHtml(html, fragment) {
  const $ = cheerio.load(String(html == null ? '' : html), null, !fragment);
  return new Ref($, $.root(), true);
}

function selectRef(ref, selector) {
  let sel;
  try {
    sel = ref.isDoc ? ref.$.root().find(selector) : ref.sel.find(selector);
  } catch (e) {
    throw new RuleError('CSS 选择器语法错误：' + String(selector).slice(0, 80));
  }
  return new Ref(ref.$, sel, false);
}

function outerOf(ref) {
  const $ = ref.$;
  return ref.toArray().map(el => $.html(el)).join('\n');
}

function textOfRef(ref) {
  if (!ref || !ref.sel) return '';
  return ref.toArray().map(el => textutil.htmlToText(ref.$.html(el))).filter(Boolean).join('\n').trim();
}

function ownTextOf(ref) {
  const out = [];
  for (const el of ref.toArray()) {
    try {
      const clone = ref.$(el).clone();
      clone.children().remove();
      out.push(clone.text().replace(/[ \t\u00a0]+/g, ' ').trim());
    } catch (_) { /* ignore */ }
  }
  return out.filter(Boolean).join('\n');
}

// ---------------------------------------------------------------------------
// JS 沙箱（vm + 重放式同步 ajax）
// ---------------------------------------------------------------------------
const JS_PRELUDE = `
var __ydSVOut = '';
var cookie = {
  getCookie: function(u){ return __HOST.cookieGet(String(u)); },
  getKey: function(u, k){ var s = cookie.getCookie(u); var m = s.match(new RegExp('(?:^|;\\\\s*)' + k + '=([^;]*)')); return m ? m[1] : ''; },
  removeCookie: function(u){}, replaceCookie: function(u, v){}, setCookie: function(u, v){}, putCookie: function(){}
};
var cache = { get: function(k){ return __svars['cache:'+k]; }, put: function(k, v){ __svars['cache:'+k] = String(v); }, delete: function(k){ delete __svars['cache:'+k]; } };
function __ydAjax(url, opts){
  var o = opts ? (typeof opts === 'string' ? opts : JSON.stringify(opts)) : '';
  var key = String(url) + '\\u0001' + o;
  if (__acache.hasOwnProperty(key)) {
    var r = __acache[key];
    if (typeof r === 'string' && r.indexOf('\\u0000ERR\\u0000') === 0) throw new Error(r.slice(5));
    return r;
  }
  throw new Error('__YD_AJAX__' + __HOST.b64enc(key) + '__END__');
}
function __ydGetString(rule){
  var r = String(rule == null ? '' : rule).trim();
  var o = null;
  try { o = (typeof result === 'object' && result) ? result : JSON.parse(String(result)); } catch(e) {}
  if (o == null) throw new Error('__YD_UNSUPPORTED__在 JS 中执行页面规则 java.getString__END__');
  if (r.indexOf('$') === 0) {
    var path = r.replace(/^\\$\\.?/, '').split('.');
    var cur = o;
    for (var i=0;i<path.length;i++){
      var p = path[i];
      if (!p) continue;
      var m = p.match(/^([^\\[]*)\\[(\\d+|\\*)\\]/);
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
  base64Encode: function(s){ return __HOST.b64enc(String(s)); },
  base64Decode: function(s){ return __HOST.b64dec(String(s)); },
  hexDecodeToString: function(s){ return __HOST.hexDecode(String(s)); },
  hexEncodeToString: function(s){ return __HOST.hexEncode(String(s)); },
  getWebViewUA: function(){ return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'; },
  androidId: function(){ return 'onebook-desktop'; },
  md5Encode: function(s){ return __HOST.md5(String(s == null ? '' : s)); },
  md5Encode16: function(s){ return __HOST.md5(String(s == null ? '' : s)).substring(8, 24); },
  setContent: function(html){ __HOST.setContent(String(html == null ? '' : html)); return ''; },
  getElement: function(rule){ return new YdEl(__HOST.getElement(String(rule == null ? '' : rule))); },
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
var __global = (typeof globalThis !== 'undefined') ? globalThis : this;
try { __global.source = source; __global.java = java; __global.cookie = cookie; __global.cache = cache; __global.book = __book; __global.chapter = __chapter; } catch(e) {}
function __ydOut(v){ if (v && typeof v === 'object' && v._h) return __HOST.outer(v._h); if (v && typeof v === 'object' && typeof v.__ydHtml === 'string') return v.__ydHtml; return v; }
if (!Array.prototype.toArray) { Array.prototype.toArray = function(){ return this.slice(); }; }
if (!Array.prototype.size) { Array.prototype.size = function(){ return this.length; }; }
if (!Array.prototype.get) { Array.prototype.get = function(i){ return this[i]; }; }
if (!Array.prototype.first) { Array.prototype.first = function(){ return this[0]; }; }
if (!Array.prototype.last) { Array.prototype.last = function(){ return this[this.length - 1]; }; }
if (!String.prototype.trim) { String.prototype.trim = function(){ return String(this).replace(/^\\s+|\\s+$/g, ''); }; }
function YdEl(handle){ this._h = handle; }
YdEl.prototype.text = function(){ return __HOST.text(this._h); };
YdEl.prototype.ownText = function(){ return __HOST.ownText(this._h); };
YdEl.prototype.html = function(){ return __HOST.html(this._h); };
YdEl.prototype.outerHtml = function(){ return __HOST.outer(this._h); };
YdEl.prototype.attr = function(n){ return __HOST.attr(this._h, String(n)); };
YdEl.prototype.hasAttr = function(n){ return __HOST.hasAttr(this._h, String(n)); };
YdEl.prototype.select = function(s){ return new YdEls(__HOST.find(this._h, String(s))); };
YdEl.prototype.children = function(){ return new YdEls(__HOST.children(this._h)); };
YdEl.prototype.parent = function(){ var p = __HOST.parent(this._h); return p == null ? null : new YdEl(p); };
YdEl.prototype.toString = function(){ return __HOST.outer(this._h); };
YdEl.prototype.getAllElements = function(){ return new YdEls(__HOST.findAll(this._h)); };
function YdEls(handle){ this._h = handle; }
YdEls.prototype.size = function(){ return __HOST.size(this._h); };
YdEls.prototype.length = function(){ return this.size(); };
YdEls.prototype.text = function(){ return __HOST.elsText(this._h); };
YdEls.prototype.html = function(){ return __HOST.outer(this._h); };
YdEls.prototype.outerHtml = function(){ return __HOST.outer(this._h); };
YdEls.prototype.first = function(){ var h = __HOST.get(this._h, 0); return h == null ? null : new YdEl(h); };
YdEls.prototype.last = function(){ var h = __HOST.last(this._h); return h == null ? null : new YdEl(h); };
YdEls.prototype.get = function(i){ var h = __HOST.get(this._h, Number(i)); return h == null ? null : new YdEl(h); };
YdEls.prototype.eq = function(i){ var h = __HOST.get(this._h, Number(i)); return new YdEls(h == null ? __HOST.emptyEls() : h); };
YdEls.prototype.attr = function(n){ return __HOST.elsAttr(this._h, String(n)); };
YdEls.prototype.eachText = function(){ var t = __HOST.elsText(this._h); return t ? t.split('\\n') : []; };
YdEls.prototype.toString = function(){ return __HOST.outer(this._h); };
YdEls.prototype._h__isEls = true;
function YdDoc(handle){ this._h = handle; }
YdDoc.prototype.text = function(){ return __HOST.docText(this._h); };
YdDoc.prototype.html = function(){ return __HOST.docHtml(this._h); };
YdDoc.prototype.select = function(s){ return new YdEls(__HOST.find(this._h, String(s))); };
YdDoc.prototype.toString = function(){ return __HOST.outer(this._h); };
var org = { jsoup: { Jsoup: {
  parse: function(html){ return new YdDoc(__HOST.parse(String(html == null ? '' : html))); },
  parseBodyFragment: function(html){ return new YdDoc(__HOST.parseBody(String(html == null ? '' : html))); }
} } };
`.trim();

function b64urlEncode(s) { return Buffer.from(String(s), 'utf8').toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''); }
function decodeMarker(s) {
  try { return Buffer.from(String(s).replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8'); } catch (_) { return ''; }
}

function lastExpressionReturn(code) {
  const trimmed = String(code).trimEnd();
  if (!trimmed) return code;
  const lines = trimmed.split('\n');
  let lastIdx = -1;
  for (let i = lines.length - 1; i >= 0; i--) if (lines[i].trim()) { lastIdx = i; break; }
  if (lastIdx < 0) return code;
  const rawLine = lines[lastIdx].trim();
  const line = rawLine.replace(/;+$/, '').trimEnd();
  if (!line) return code;
  const first = (/^[A-Za-z]+/.exec(line) || [''])[0];
  const kw = ['var', 'let', 'const', 'function', 'if', 'for', 'while', 'switch', 'try', 'return', 'throw', 'else', 'do'];
  if (kw.includes(first)) return code;
  if (line.startsWith('}') || line.startsWith('{') || line.startsWith('//') || line.startsWith('/*') || line.endsWith('{')) return code;
  const before = lines.slice(0, lastIdx).join('\n');
  return `${before}\nreturn __ydOut((${line}));`;
}

const sourceVars = new Map(); // sourceUrl -> {k: v}
function varsOf(source) {
  if (!source || !source.url) return {};
  if (!sourceVars.has(source.url)) sourceVars.set(source.url, {});
  return sourceVars.get(source.url);
}

function cleanJsError(msg) {
  let s = String(msg || '').replace(/__YD_AJAX__[A-Za-z0-9+/=_-]+__END__/g, '（JS 网络请求）');
  s = s.replace(/__YD_HOST__[A-Za-z0-9+/=_-]+__END__/g, '（JS 页面解析）');
  s = s.replace(/__YD_ERR__/g, '');
  const first = s.split('\n').map(x => x.trim()).find(Boolean) || s.trim();
  if (/^(网络错误|HTTP \d{3}|请求超时|无法解析域名|TLS\/SSL|CSS 选择器语法错误|该书源|该请求需要内置网页|当前版本暂不支持)/.test(first)) return first.slice(0, 200);
  if (/['"]?Packages['"]?\s+is not defined/.test(first)) return '该书源依赖开源阅读的高级 JS 接口（Packages.*：Java 类 / 加解密 / 本地能力），当前版本暂不支持';
  const nd = /'([^']+)'\s+is not defined/.exec(first);
  if (nd) return `JS 引用了当前环境不支持的对象「${nd[1]}」`;
  const compact = s.split('\n').map(x => x.trim()).filter(Boolean).join(' | ');
  return compact.slice(0, 300);
}

function buildScript(code, { vars, result, srcRaw, host, sVars, cache, jsLib, evalMode }) {
  const J = (v) => JSON.stringify(v);
  const g = [];
  g.push("var __svars = " + J(sVars) + ";");
  g.push("var __acache = " + J(cache || {}) + ";");
  g.push("var __srcUrl = " + J((host.source && host.source.url) || '') + ";");
  g.push("var __book = { bookUrl: " + J(host.bookUrl || '') + ", name: " + J(host.bookName || '') + ", getVariable: function(){ return ''; }, putVariable: function(){}, getVariableMap: function(){ return {}; } };");
  g.push("var __chapter = { title: " + J(host.chapterTitle || '') + ", url: " + J(host.chapterUrl || '') + " };");
  g.push(JS_PRELUDE);
  g.push("try { source.bookSourceName = " + J((host.source && host.source.name) || '') + "; source.bookSourceComment = " + J((host.source && host.source.comment) || '') + "; source.bookSourceGroup = " + J((host.source && host.source.group) || '') + "; } catch(e){}");
  if (jsLib && String(jsLib).trim()) g.push('/* ---- 书源 jsLib ---- */\n' + jsLib + '\n/* ---- jsLib end ---- */');
  g.push("var result = " + J(result) + ";");
  g.push("if (typeof result === 'string' && result.charAt(0) === '[') { try { var __ydArr = JSON.parse(result); if (Array.isArray(__ydArr)) result = __ydArr; } catch (__e2) {} }");
  g.push("var __ydResultInit = result;");
  g.push("var src = " + J(srcRaw == null ? result : srcRaw) + ";");
  g.push("var baseUrl = " + J(host.baseUrl || ((host.source && host.source.url) || '')) + ";");
  g.push("var $ = null; try { $ = JSON.parse(result); } catch (__e) {}");
  const reserved = new Set(['result', 'src', 'srcRaw', 'baseUrl', '$', 'source', 'java', 'cookie', 'cache', 'book', 'chapter', 'Map', 'globalThis', 'org', 'Packages', 'console', 'undefined', 'NaN', 'Infinity']);
  const allVars = { ...(host.extra || {}), ...(vars || {}) };
  const declared = new Set();
  for (const k of Object.keys(allVars)) {
    if (reserved.has(k)) continue;
    if (/^[A-Za-z_$][A-Za-z0-9_$]*$/.test(k) && !declared.has(k)) {
      declared.add(k);
      let v = allVars[k];
      if (v === null || v === undefined) v = '';
      g.push("var " + k + " = " + (typeof v === 'string' ? J(v) : (typeof v === 'object' ? J(v) : String(v))) + ";");
    }
  }
  g.push("var __ydRet, __ydJSERR = '';");
  g.push("try {");
  if (evalMode) {
    g.push("__ydRet = (function(){ return __ydOut(eval(" + J(code) + ")); })();");
  } else {
    g.push("__ydRet = (function(){\n" + code + "\n})();");
  }
  g.push("if (__ydRet === undefined && result !== __ydResultInit) __ydRet = result;");
  g.push("} catch (__ydE) {");
  g.push("  var __ydEMsg = String((__ydE && __ydE.message) || '');");
  g.push("  var __ydMsg = (__ydEMsg ? __ydEMsg + '\\n' : '') + String((__ydE && __ydE.stack) || __ydE);");
  g.push("  if (__ydEMsg.indexOf('__YD_') >= 0) throw __ydE;");
  g.push("  __ydJSERR = __ydMsg;");
  g.push("}");
  g.push("__ydSVOut = JSON.stringify(__svars);");
  g.push("(__ydJSERR ? ('\\u0003__YD_ERR__' + __ydJSERR) : __ydOut(__ydRet));");
  return g.join('\n');
}

function makeHostApi(host) {
  const $0 = cheerio.load('<div></div>');
  const handles = new Map();
  let seq = 0;
  const put = (ref) => { const h = 'h' + (++seq); handles.set(h, ref); return h; };
  const get = (h) => handles.get(h) || null;
  const emptyRef = () => { const $ = cheerio.load(''); return new Ref($, $.root(), false); };
  const single = (ref, idx) => {
    if (!ref) return null;
    const arr = ref.toArray();
    if (idx < 0 || idx >= arr.length) return null;
    return new Ref(ref.$, ref.$(arr[idx]), false);
  };
  let contentRef = null;
  const api = {
    parse(html) { return put(loadHtml(html, false)); },
    parseBody(html) { return put(loadHtml(html, true)); },
    docText(h) { return textOfRef(get(h)); },
    docHtml(h) { const r = get(h); return r ? (r.isDoc ? r.$.html() : outerOf(r)) : ''; },
    find(h, sel) { const r = get(h); if (!r) return put(emptyRef()); return put(selectRef(r, sel)); },
    findAll(h) { const r = get(h); if (!r) return put(emptyRef()); const $ = r.$; const els = r.sel.find('*').toArray(); return put(new Ref($, $(els), false)); },
    children(h) { const r = get(h); if (!r) return put(emptyRef()); return put(new Ref(r.$, r.sel.children(), false)); },
    parent(h) { const r = get(h); if (!r) return null; const p = r.sel.parent(); if (!p.length) return null; return put(new Ref(r.$, p.eq(0), false)); },
    text(h) { return textOfRef(get(h)); },
    ownText(h) { return ownTextOf(get(h)); },
    html(h) { const r = get(h); if (!r) return ''; return r.sel.length ? (r.sel.first().html() || '') : ''; },
    outer(h) { const r = get(h); return r ? outerOf(r) : ''; },
    attr(h, n) { const r = get(h); if (!r || !r.sel.length) return ''; const v = r.sel.first().attr(n); return v == null ? '' : String(v); },
    hasAttr(h, n) { const r = get(h); if (!r || !r.sel.length) return false; return r.sel.first().attr(n) !== undefined; },
    size(h) { const r = get(h); return r ? r.sel.length : 0; },
    get(h, i) { const r = get(h); if (!r) return null; const el = single(r, Number(i) || 0); return el ? put(el) : null; },
    last(h) { const r = get(h); if (!r) return null; const el = single(r, r.sel.length - 1); return el ? put(el) : null; },
    elsText(h) { const r = get(h); if (!r) return ''; return r.toArray().map(el => textutil.htmlToText(r.$.html(el)).trim()).filter(Boolean).join('\n').trim(); },
    elsAttr(h, n) { const r = get(h); if (!r || !r.sel.length) return ''; const v = r.sel.first().attr(n); return v == null ? '' : String(v); },
    emptyEls() { return put(emptyRef()); },
    md5(s) { return textutil.md5(s); },
    b64enc(s) { return Buffer.from(String(s), 'utf8').toString('base64'); },
    b64dec(s) { try { return Buffer.from(String(s).replace(/[^A-Za-z0-9+/=]/g, ''), 'base64').toString('utf8'); } catch (_) { return ''; } },
    hexEncode(s) { return Buffer.from(String(s), 'utf8').toString('hex'); },
    hexDecode(s) {
      const h = String(s || '').replace(/[^0-9a-fA-F]/g, '');
      const buf = Buffer.alloc(h.length / 2);
      for (let i = 0; i + 1 < h.length; i += 2) buf[i / 2] = parseInt(h.substr(i, 2), 16);
      return buf.toString('utf8');
    },
    cookieGet(u) { return http.cookieString((host.source && host.source.url) || '__anonymous__'); },
    setContent(html) { contentRef = loadHtml(html, false); },
    getElement(rule) {
      if (!contentRef) throw new RuleError('java.getElement 需先调用 java.setContent');
      const e = RuleEngine.selectFirstElement(rule, contentRef);
      if (!e) throw new RuleError('java.getElement 未命中：' + String(rule).slice(0, 40));
      return put(e);
    },
  };
  return api;
}

const JsSandbox = {
  varsOf,
  eval(code, vars = {}, result = '', host = {}, srcRaw = null) {
    let cleaned = String(code == null ? '' : code).trim();
    if (cleaned.startsWith('<js>')) cleaned = cleaned.replace(/^<js>/, '').replace(/<\/js>$/, '');
    if (!cleaned.trim()) return result;
    const sVars = varsOf(host.source);
    const cache = {}; // 本次求值内的同步请求缓存（重放用）
    const hostApi = makeHostApi(host);
    const deadline = Date.now() + 20000;
    const variants = [[false, cleaned]];
    const withRet = lastExpressionReturn(cleaned);
    if (withRet !== cleaned) variants.push([false, withRet]);
    variants.push([true, cleaned]);
    let vi = 0;
    let outText = '';
    for (let round = 0; round < 44; round++) {
      if (Date.now() > deadline) throw new RuleError('书源 JS 执行超时（规则总耗时上限 20 秒）');
      const [evalMode, body] = variants[vi];
      const script = buildScript(body, { vars, result, srcRaw: srcRaw == null ? result : srcRaw, host, sVars, cache, jsLib: host.source && host.source.jsLib, evalMode });
      const sandbox = { __HOST: hostApi, console: { log() {}, warn() {}, error() {}, info() {} }, setTimeout: undefined, setInterval: undefined };
      const ctx = vm.createContext(sandbox, { codeGeneration: { strings: true, wasm: false } });
      let raw;
      try {
        raw = vm.runInContext(script, ctx, { timeout: 3000, filename: 'rule.js' });
      } catch (e) {
        const msg = String((e && e.message) || e);
        const ajax = /__YD_AJAX__([A-Za-z0-9+/=_-]+)__END__/.exec(msg);
        if (ajax) {
          const key = decodeMarker(ajax[1]);
          const sep = key.indexOf('\u0001');
          const url = sep >= 0 ? key.slice(0, sep) : key;
          const opts = sep >= 0 ? key.slice(sep + 1) : '';
          try {
            cache[key] = http.ajaxSync(host.source, url, opts || null);
          } catch (err) {
            cache[key] = '\u0000ERR\u0000' + ((err && err.message) || '请求失败');
          }
          vi = 0; // 重放时从默认包装重新开始（缓存已带结果）
          continue;
        }
        if (/__YD_UNSUPPORTED__([\s\S]*?)__END__/.test(msg)) {
          const m = /__YD_UNSUPPORTED__([\s\S]*?)__END__/.exec(msg);
          throw new RuleError((m[1] || '').trim() || '该书源使用了当前版本暂不支持的 JS 能力');
        }
        if (/Script execution timed out/i.test(msg)) throw new RuleError('JS 执行超时（上限 3000ms）');
        if (vi < variants.length - 1) { vi++; continue; }
        const detail = cleanJsError(msg);
        if (/^(该书源|JS 引用了|网络错误|HTTP \d{3}|请求超时|无法解析域名|TLS\/SSL|CSS 选择器|该请求需要内置网页|当前版本暂不支持)/.test(detail)) throw new RuleError(detail);
        throw new RuleError('JS 执行错误：' + detail);
      }
      let value;
      if (raw === undefined) value = 'undefined';
      else if (raw === null) value = '';
      else if (typeof raw === 'number') value = Number.isInteger(raw) ? String(raw) : String(raw);
      else if (typeof raw === 'object') value = JSON.stringify(raw);
      else value = String(raw);
      // 回写书源变量
      try {
        const sv = typeof sandbox.__ydSVOut === 'string' && sandbox.__ydSVOut ? JSON.parse(sandbox.__ydSVOut) : null;
        if (sv) {
          for (const k of Object.keys(sv)) {
            const v = sv[k] == null ? '' : String(sv[k]);
            if (v !== '' || Object.prototype.hasOwnProperty.call(sVars, k)) sVars[k] = v;
          }
        }
      } catch (_) { /* 忽略变量回写失败 */ }
      if (value.charCodeAt(0) === 3) { // 错误标记
        const msg = value.slice(1);
        const ajax = /__YD_AJAX__([A-Za-z0-9+/=_-]+)__END__/.exec(msg);
        if (ajax) {
          const key = decodeMarker(ajax[1]);
          const sep = key.indexOf('\u0001');
          const url = sep >= 0 ? key.slice(0, sep) : key;
          const opts = sep >= 0 ? key.slice(sep + 1) : '';
          try { cache[key] = http.ajaxSync(host.source, url, opts || null); } catch (err) { cache[key] = '\u0000ERR\u0000' + ((err && err.message) || '请求失败'); }
          vi = 0;
          continue;
        }
        const uns = /__YD_UNSUPPORTED__([\s\S]*?)__END__/.exec(msg);
        if (uns) throw new RuleError((uns[1] || '').trim() || '该书源使用了当前版本暂不支持的 JS 能力');
        if (vi < variants.length - 1) { vi++; continue; }
        const detail = cleanJsError(msg);
        if (/^(该书源|JS 引用了|网络错误|HTTP \d{3}|请求超时|无法解析域名|TLS\/SSL|CSS 选择器|该请求需要内置网页|当前版本暂不支持)/.test(detail)) throw new RuleError(detail);
        throw new RuleError('JS 执行错误：' + detail);
      }
      if (value === 'undefined' && vi < variants.length - 1) { vi++; continue; }
      outText = value === 'undefined' ? '' : value;
      break;
    }
    return outText;
  },
};

// ---------------------------------------------------------------------------
// RuleEngine
// ---------------------------------------------------------------------------
const ATTR_NAMES = new Set([
  'text', 'owntext', 'html', 'all', 'outerhtml', 'textnodes',
  'href', 'src', 'value', 'content', 'alt', 'title', 'datetime',
  'data-original', 'data-src', 'data-lazy-src', 'data-srcset', 'srcset',
  'action', 'poster', 'placeholder', 'aria-label',
]);
const TAG_NAMES = /^(div|span|a|p|li|ul|ol|dl|dt|dd|img|h[1-6]|article|section|body|html|tr|td|th|table|pre|code|em|strong|b|i)$/;

function hostOf(source, baseUrl, vars = {}) {
  const extra = {};
  for (const k of Object.keys(vars)) if (!['bookUrl', 'bookName', 'chapterTitle', 'chapterUrl'].includes(k)) extra[k] = vars[k];
  return {
    source: source || null,
    baseUrl: baseUrl || (source && source.url) || '',
    bookUrl: vars.bookUrl || '',
    bookName: vars.bookName || '',
    chapterTitle: vars.chapterTitle || '',
    chapterUrl: vars.chapterUrl || '',
    extra,
  };
}

function parseIntSafe(v) { const n = parseInt(v, 10); return Number.isNaN(n) ? null : n; }

const RuleEngine = {
  JsonPath, RuleError, JsSandbox,

  fillTemplate(tpl, vars) {
    return String(tpl).replace(/\{\{\s*([\w.]+)\s*\}\}/g, (m, k) => (vars[k] !== undefined ? vars[k] : m));
  },

  /** 构建 URL / 发现页地址模板：支持 {{key}}（自动编码）、{{page}} 与任意 JS 片段 */
  fillUrlTemplate(tpl, vars, source, baseUrl) {
    const raw = String(tpl || '').trim();
    if (!raw) return '';
    const js = parseJsRule(raw);
    if (js && !js.prefix.trim() && !js.tail.trim()) {
      return JsSandbox.eval(js.code, vars, '', hostOf(source, baseUrl, vars), '').trim();
    }
    let out = '';
    let i = 0;
    while (i < raw.length) {
      const open = raw.indexOf('{{', i);
      if (open < 0) { out += raw.slice(i); break; }
      out += raw.slice(i, open);
      const close = raw.indexOf('}}', open + 2);
      if (close < 0) { out += raw.slice(open); break; }
      const inner = raw.slice(open + 2, close).trim();
      out += evalUrlBlock(inner, vars, source, baseUrl);
      i = close + 2;
    }
    return out.trim();
  },

  /** 解析 URL 后的 ,{...} 请求选项（method / body / headers / charset / webView） */
  splitRequestOptions(raw) {
    const s = String(raw || '').trim();
    const positions = [];
    const re = /,\s*\{/g; let m;
    while ((m = re.exec(s))) positions.push(m.index);
    for (let k = positions.length - 1; k >= 0; k--) {
      const idx = positions[k];
      const comma = s.indexOf(',', idx);
      const jsonPart = s.slice(comma + 1).trim();
      let obj = null;
      try { obj = JSON.parse(jsonPart); } catch (_) { continue; }
      if (!obj || typeof obj !== 'object') continue;
      const keys = Object.keys(obj);
      if (keys.some(x => ['method', 'body', 'headers', 'charset', 'webView', 'retry', 'type', 'js'].includes(x))) {
        return [s.slice(0, comma).trim(), obj];
      }
    }
    return [s, null];
  },

  hasJs(rule) { return parseJsRule(rule) !== null; },

  isJsonRule(rule) {
    const r = String(rule || '').trim();
    return /^json:/i.test(r) || /^@json:/i.test(r) || r.startsWith('$.') || r.startsWith('$[') || r.startsWith('$ ');
  },

  /** 选出一组节点（bookList / chapterList） */
  evalList(rule, root, baseUrl = '', vars = {}, source = null) {
    const r = String(rule || '').trim();
    if (!r || root == null) return [];
    const alts = splitTopLevel(r, '||');
    if (alts.length > 1 && parseJsRule(r) === null) {
      for (const a of alts) {
        const res = this.evalList(a, root, baseUrl, vars, source);
        if (res.length) return res;
      }
      return [];
    }
    const js = parseJsRule(r);
    if (js) {
      let baseResult = js.prefix.trim() ? this.eval(js.prefix, root, baseUrl, vars, source) : defaultText(root);
      if (!baseResult.trim() && js.prefix.trim()) baseResult = '[]';
      let out = JsSandbox.eval(js.code, { ...vars, baseUrl }, baseResult, hostOf(source, baseUrl, vars), baseResult);
      if (js.tail.trim()) out = this.eval(js.tail, out, baseUrl, vars, source);
      return parseListOutput(out);
    }
    const repIdx = findTopLevelReplaceIndex(r);
    const core = repIdx >= 0 ? r.slice(0, repIdx).trim() : r;
    if (core.startsWith('//') || /^@?xpath:/i.test(core)) {
      const el = toElement(root);
      if (!el) return [];
      const path = core.startsWith('//') ? core : core.slice(core.indexOf(':') + 1).trim();
      return evalXPathElements(path, el);
    }
    if (/^css:/i.test(core) || /^@css:/i.test(core)) {
      const el = toElement(root);
      if (!el) return [];
      const body = core.slice(core.indexOf(':') + 1).trim();
      const [sel] = splitCssAttr(body);
      if (!sel) return [el];
      return selectRef(el, sel).toArray().map(node => new Ref(el.$, el.$(node), false));
    }
    if (this.isJsonRule(core)) {
      const jn = toJsonNode(root);
      if (jn == null) return [];
      const path = core.replace(/^@json:/i, '').replace(/^json:/i, '').trim();
      const all = JsonPath.queryAll(jn, path);
      const res = [];
      for (const item of all) {
        if (Array.isArray(item)) { for (const v of item) if (v !== null && v !== undefined) res.push(v); }
        else if (item !== null && item !== undefined) res.push(item);
      }
      return res;
    }
    const el = toElement(root);
    if (!el) return [];
    const tokens = splitSteps(core).map(x => x.trim()).filter(Boolean);
    const selTokens = (tokens.length && isAttrToken(tokens[tokens.length - 1], el)) ? tokens.slice(0, -1) : tokens;
    return selectDefault(el, selTokens).map(node => new Ref(el.$, el.$(node), false));
  },

  selectFirstElement(rule, root) {
    const el = toElement(root);
    if (!el) return null;
    const tokens = splitSteps(String(rule).trim().replace(/^@@/, '')).map(x => x.trim()).filter(Boolean);
    if (!tokens.length) return el;
    const sel = isAttrToken(tokens[tokens.length - 1], el) ? tokens.slice(0, -1) : tokens;
    const list = selectDefault(el, sel);
    return list.length ? new Ref(el.$, el.$(list[0]), false) : null;
  },

  /** 抽取单个字符串（name/author/bookUrl/content…） */
  eval(rule, node, baseUrl = '', vars = {}, source = null) {
    const r = String(rule || '').trim();
    if (!r || node == null) return '';
    try {
      const jsRule = parseJsRule(r);
      if (r.includes('{{') && (jsRule === null || jsRule.prefix.includes('{{'))) {
        return evalTemplateRule(r, node, baseUrl, vars, source);
      }
      const alts = splitTopLevel(r, '||');
      if (alts.length > 1) {
        for (const a of alts) {
          const v = this.eval(a, node, baseUrl, vars, source).trim();
          if (v) return v;
        }
        return '';
      }
      const joints = splitTopLevel(r, '&&');
      if (joints.length > 1) {
        return joints.map(j => this.eval(j, node, baseUrl, vars, source).trim()).filter(Boolean).join('\n');
      }
      const repIdx = findTopLevelReplaceIndex(r);
      if (repIdx >= 0) {
        const base = r.slice(0, repIdx).trim();
        const spec = r.slice(repIdx);
        const out = base ? this.eval(base, node, baseUrl, vars, source) : defaultText(node);
        return applyReplaceSpec(out, spec);
      }
      const js = jsRule;
      if (js) {
        const baseResult = js.prefix.trim() ? this.eval(js.prefix, node, baseUrl, vars, source) : defaultText(node);
        let out = JsSandbox.eval(js.code, { ...vars, baseUrl }, baseResult, hostOf(source, baseUrl, vars), baseResult);
        if (out === 'undefined') out = '';
        if (js.tail.trim()) out = this.eval(js.tail, out, baseUrl, vars, source);
        return out;
      }
      return evalCore(r, node, baseUrl, vars, source);
    } catch (e) {
      if (e && e.isRuleError) throw e;
      throw new RuleError(`规则「${String(rule).slice(0, 24)}」执行失败：${(e && e.message) || e}`);
    }
  },

  applyReplace(text, rule) { return applyReplaceSpec(text, rule); },
  resolveUrl,
  nodeText(node) { return node == null ? '' : (node instanceof Ref ? textOfRef(node) : typeof node === 'string' ? node : JSON.stringify(node)); },
};

// ---------- 模板 {{}} ----------
function evalTemplateRule(r, node, baseUrl, vars, source) {
  let out = '';
  let i = 0;
  while (i < r.length) {
    const open = r.indexOf('{{', i);
    if (open < 0) { out += r.slice(i); break; }
    out += r.slice(i, open);
    const close = r.indexOf('}}', open + 2);
    if (close < 0) { out += r.slice(open); break; }
    const inner = r.slice(open + 2, close).trim();
    out += evalTemplateBlock(inner, node, baseUrl, vars, source);
    i = close + 2;
  }
  return out; // 整串结果再支持 ## 替换
}

function evalTemplateBlock(inner0, node, baseUrl, vars, source) {
  const inner = inner0.trim();
  if (!inner) return '';
  const repIdx = findTopLevelReplaceIndex(inner);
  let expr = repIdx >= 0 ? inner.slice(0, repIdx).trim() : inner;
  let spec = repIdx >= 0 ? inner.slice(repIdx) : null;
  // 模板尾部的 ## 替换（{{...}}##a##b）
  const tailRep = findTopLevelReplaceIndex(spec || '');
  let value;
  if (expr.startsWith('@@')) {
    value = RuleEngine.eval(expr.slice(2), node, baseUrl, vars, source);
  } else if (/^[A-Za-z_][A-Za-z0-9_]*$/.test(expr) && Object.prototype.hasOwnProperty.call(vars, expr)) {
    value = vars[expr] == null ? '' : String(vars[expr]);
  } else {
    const h = hostOf(source, baseUrl, vars);
    const resStr = node == null ? '' : (typeof node === 'string' ? node : (node instanceof Ref ? outerOf(node) : JSON.stringify(node)));
    const r = JsSandbox.eval(expr, { ...vars, baseUrl }, resStr, h, resStr);
    value = r === 'undefined' ? '' : r;
  }
  if (spec) value = applyReplaceSpec(value, spec);
  return value;
}

// ---------- ## 替换 ----------
function findTopLevelReplaceIndex(s) {
  let i = 0; let inJs = false;
  while (i < s.length - 1) {
    if (!inJs) {
      if (s.startsWith('<js>', i)) { inJs = true; i += 4; continue; }
      if (s.startsWith('@js:', i)) return -1;
      if (s.startsWith('{{', i)) { const close = s.indexOf('}}', i + 2); if (close > 0) { i = close + 2; continue; } }
      if (s[i] === '#' && s[i + 1] === '#') return i;
      i++;
    } else {
      const end = s.indexOf('</js>', i);
      if (end < 0) return -1;
      inJs = false; i = end + 5;
    }
  }
  return -1;
}

function regexReplace(text, pattern, replacement) {
  if (!pattern) return text;
  try {
    let flags = 'g';
    let pat = pattern;
    const m = /^\(\?([imsux]+)\)/.exec(pat);
    if (m) { flags = m[1].includes('g') ? m[1] : m[1] + 'g'; pat = pat.slice(m[0].length); }
    return text.replace(new RegExp(pat, flags), replacement);
  } catch (_) { return text; }
}

function applyReplaceSpec(text, spec) {
  if (!spec || !spec.startsWith('##')) return text;
  const body = spec.slice(2);
  if (!body) return text;
  const parts = body.split('##');
  let out = text;
  if (parts.length === 1) out = regexReplace(out, parts[0], '');
  else {
    let i = 0;
    while (i + 1 < parts.length) { out = regexReplace(out, parts[i], parts[i + 1]); i += 2; }
    if (parts.length % 2 === 1 && parts[parts.length - 1] && i < parts.length) out = regexReplace(out, parts[parts.length - 1], '');
  }
  return out;
}

// ---------- JS 规则解析 ----------
function parseJsRule(rule) {
  const r = String(rule || '').trim();
  const startTag = r.indexOf('<js>');
  const atJs = r.indexOf('@js:');
  const idxs = [startTag, atJs].filter(x => x >= 0);
  if (!idxs.length) return null;
  const idx = Math.min(...idxs);
  if (idx === startTag) {
    const end = r.indexOf('</js>', startTag + 4);
    const code = end >= 0 ? r.slice(startTag + 4, end) : r.slice(startTag + 4);
    const tail = end >= 0 ? r.slice(end + 5).trim() : '';
    return { prefix: r.slice(0, startTag).trim(), code, tail };
  }
  return { prefix: r.slice(0, atJs).trim(), code: r.slice(atJs + 4), tail: '' };
}

function evalUrlBlock(inner0, vars, source, baseUrl) {
  const inner = String(inner0 || '').trim();
  if (!inner) return '';
  if (/^[A-Za-z_][A-Za-z0-9_]*$/.test(inner) && Object.prototype.hasOwnProperty.call(vars, inner)) {
    const v = vars[inner] == null ? '' : String(vars[inner]);
    return inner === 'key' ? encodeURIComponent(v) : v;
  }
  if (inner === 'true' || inner === 'false') return inner;
  const leading = /^([A-Za-z_][A-Za-z0-9_]*)\s*;/.exec(inner);
  if (leading && Object.prototype.hasOwnProperty.call(vars, leading[1])) {
    const name = leading[1];
    const v = vars[name] == null ? '' : String(vars[name]);
    const rest = inner.slice(leading[0].length).trim();
    if (rest) { try { JsSandbox.eval(rest, { ...vars, baseUrl }, '', hostOf(source, baseUrl, vars), ''); } catch (_) { /* ignore */ } }
    return name === 'key' ? encodeURIComponent(v) : v;
  }
  const h = hostOf(source, baseUrl, vars);
  const r = JsSandbox.eval(inner, { ...vars, baseUrl }, '', h, '');
  if (r !== 'undefined') return r.trim();
  return '';
}

function parseListOutput(out) {
  const t = String(out || '').trim();
  if (!t || t === 'undefined') return [];
  if (t.startsWith('[')) {
    try {
      const arr = JSON.parse(t);
      if (Array.isArray(arr)) return arr.filter(v => v !== null && v !== undefined);
    } catch (_) { /* fallthrough */ }
  }
  if (t.startsWith('{')) {
    try { return [JSON.parse(t)]; } catch (_) { /* fallthrough */ }
  }
  if (t.startsWith('<')) {
    try {
      const ref = loadHtml(t, true);
      const kids = ref.$.root().children().toArray();
      if (kids.length) return kids.map(el => new Ref(ref.$, ref.$(el), false));
    } catch (_) { /* ignore */ }
    return [t];
  }
  return [t];
}

// ---------- 核心抽取 ----------
function normalizeJsonPath(r) {
  const t = String(r).trim().replace(/^@json:/i, '').replace(/^json:/i, '').trim();
  if (t.startsWith('$')) return t;
  if (/^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)*$/.test(t)) return '$.' + t;
  return null;
}

function jsonToString(v) {
  if (v === null || v === undefined) return '';
  if (typeof v === 'string') return v;
  if (typeof v === 'object') return JSON.stringify(v);
  return String(v);
}

function defaultText(node) {
  if (node === null || node === undefined) return '';
  if (typeof node === 'string') return node;
  if (node instanceof Ref) return outerOf(node);
  return typeof node === 'object' ? JSON.stringify(node) : String(node);
}

function toElement(node) {
  if (node instanceof Ref) return node;
  if (typeof node === 'string' && node.trimStart().startsWith('<')) return loadHtml(node, false);
  return null;
}

function toJsonNode(node) {
  if (node === null || node === undefined) return null;
  if (node instanceof Ref) { try { return JSON.parse(textOfRef(node)); } catch (_) { return null; } }
  if (typeof node === 'string') {
    const t = node.trim();
    if (!t) return null;
    try { return JSON.parse(t); } catch (_) { return null; }
  }
  if (typeof node === 'object') return node;
  return null;
}

function splitCssAttr(body) {
  const b = String(body || '').trim();
  const m = /^(.*)@([A-Za-z][A-Za-z0-9_-]*)$/.exec(b);
  if (m) return [m[1].trim(), m[2]];
  return [b, ''];
}

function extractCss(ref, body, baseUrl) {
  const [sel, attr] = splitCssAttr(body);
  const targets = sel ? selectRef(ref, sel).toArray().map(el => new Ref(ref.$, ref.$(el), false)) : [ref];
  if (!targets.length) return '';
  return targets.map(t => attrOf(t, attr || 'text', baseUrl)).filter(Boolean).join('\n').trim();
}

function evalCore(r0, node, baseUrl, vars, source) {
  const r = String(r0 || '').trim();
  if (!r) return '';
  if (/^@?css:/i.test(r)) {
    const body = r.slice(r.indexOf(':') + 1).trim();
    const el = toElement(node);
    if (!el) return '';
    return extractCss(el, body, baseUrl);
  }
  if (/^@?xpath:/i.test(r) || r.startsWith('//')) {
    const path = r.startsWith('//') ? r : r.slice(r.indexOf(':') + 1).trim();
    const el = toElement(node);
    if (!el) return '';
    return evalXPathString(path, el);
  }
  if (RuleEngine.isJsonRule(r)) {
    const jn = toJsonNode(node);
    if (jn == null) return '';
    const path = r.replace(/^@json:/i, '').replace(/^json:/i, '').trim();
    const all = JsonPath.queryAll(jn, path);
    if (!all.length) return '';
    if (all.length === 1) return jsonToString(all[0]);
    if (all.every(x => x && typeof x === 'object')) return JSON.stringify(all);
    return all.map(jsonToString).join('\n');
  }
  if (/^regex:/i.test(r)) {
    const pattern = r.slice(r.indexOf(':') + 1).trim();
    const src = node instanceof Ref ? outerOf(node) : RuleEngine.nodeText(node);
    try {
      const m = new RegExp(pattern, 's').exec(src);
      if (!m) return '';
      return (m[1] && m[1].length) ? m[1] : m[0];
    } catch (_) { return ''; }
  }
  if (node instanceof Ref) return evalDefault(r, node, baseUrl);
  if (typeof node === 'object' && node !== null) {
    const path = normalizeJsonPath(r);
    if (path) return jsonToString(JsonPath.query(node, path));
    return evalDefault(r, loadHtml(JSON.stringify(node), false), baseUrl);
  }
  if (typeof node === 'string') {
    const t = node.trim();
    if (t.startsWith('<')) return evalDefault(r, loadHtml(node, false), baseUrl);
    if (t.startsWith('{') || t.startsWith('[')) {
      const jn = toJsonNode(t);
      const path = normalizeJsonPath(r);
      if (jn != null && path) return jsonToString(JsonPath.query(jn, path));
      if (jn != null) return evalDefault(r, loadHtml('<pre></pre>', false), baseUrl);
      return r;
    }
    const low = r.toLowerCase();
    if (low === 'text' || low === 'owntext' || low === 'html') return t;
    return r;
  }
  return r;
}

// ---------- CSS / 默认规则 ----------
function splitSteps(spec) {
  const out = []; let sb = ''; let bracket = 0; let quote = '';
  for (let i = 0; i < spec.length; i++) {
    const c = spec[i];
    if (quote) {
      sb += c;
      if (c === quote && (i === 0 || spec[i - 1] !== '\\')) quote = '';
      continue;
    }
    if (c === '\'' || c === '"') { quote = c; sb += c; continue; }
    if (c === '[' || c === '(') { bracket++; sb += c; continue; }
    if (c === ']' || c === ')') { if (bracket > 0) bracket--; sb += c; continue; }
    if (c === '@' && bracket === 0) { out.push(sb); sb = ''; continue; }
    sb += c;
  }
  out.push(sb);
  return out;
}

function isAttrToken(token, ref) {
  const t = String(token || '').trim().toLowerCase();
  if (!t) return false;
  if (ATTR_NAMES.has(t)) return true;
  if (ref && /^[a-z][a-z0-9_-]*$/.test(t)) {
    const first = ref.sel.first();
    if (first.length && first.attr(t) !== undefined && !TAG_NAMES.test(t)) return true;
  }
  return false;
}

function evalDefault(rule, root, baseUrl) {
  const tokens = splitSteps(rule).map(x => x.trim()).filter(Boolean);
  if (!tokens.length) return textOfRef(root);
  let attrIndex = -1;
  for (let i = tokens.length - 1; i >= 0; i--) {
    if (isAttrToken(tokens[i], root)) { attrIndex = i; break; }
  }
  const attr = attrIndex >= 0 ? tokens[attrIndex] : 'text';
  const selTokens = attrIndex >= 0 ? tokens.slice(0, attrIndex) : tokens;
  const targets = selTokens.length ? selectDefault(root, selTokens) : root.toArray();
  if (!targets.length) return '';
  const $ = root.$;
  return targets.map(el => attrOf(new Ref($, $(el), false), attr, baseUrl)).filter(Boolean).join('\n').trim();
}

function selectDefault(root, tokens) {
  let current = root.toArray();
  const $ = root.$;
  for (const token of tokens) {
    const next = []; const seen = new Set();
    for (const el of current) {
      const ref = new Ref($, $(el), false);
      for (const e of applyStep(ref, token)) {
        if (!seen.has(e)) { seen.add(e); next.push(e); }
      }
    }
    current = next;
    if (!current.length) break;
  }
  return current;
}

function applyStep(ref, token0) {
  let token = String(token0 || '').trim();
  if (!token) return [];
  let index = null; let exclude = null;
  let m = /^(.*?)!(\d+)$/.exec(token);
  if (m) { token = m[1]; exclude = parseIntSafe(m[2]); }
  if (exclude === null) {
    m = /^(.*)\.(-?\d+)$/.exec(token);
    if (m && m[1].trim() && !m[1].endsWith('.')) { token = m[1]; index = parseIntSafe(m[2]); }
  }
  const $ = ref.$;
  let selected = [];
  if (token === 'children') selected = ref.sel.children().toArray();
  else if (token.startsWith('class.')) {
    const classes = token.slice(6).split('.').filter(Boolean);
    selected = selectRef(ref, classes.map(c => '.' + c).join('')).toArray();
  } else if (token.startsWith('tag.')) {
    const tag = token.slice(4).trim();
    if (tag) selected = selectRef(ref, tag).toArray();
  } else if (token.startsWith('id.')) {
    const id = token.slice(3).trim();
    if (id) selected = selectRef(ref, '#' + id).toArray();
  } else if (token.startsWith('text.')) {
    const needle = token.slice(5).trim();
    const all = ref.sel.find('*').toArray().filter(e => $(e).text().includes(needle));
    const selfText = ref.sel.text();
    const allWithSelf = selfText.includes(needle) ? [ref.sel.get(0), ...all] : all;
    const leaf = allWithSelf.filter(e => $(e).children().toArray().every(c => !$(c).text().includes(needle)));
    selected = leaf.length ? leaf : allWithSelf.slice(0, 1);
  } else if (token === '*') {
    selected = ref.sel.find('*').toArray();
  } else {
    selected = selectRef(ref, token).toArray();
  }
  if (!selected.length) return [];
  if (exclude !== null) return selected.filter((_, i) => i !== exclude);
  if (index !== null) {
    const i = index < 0 ? selected.length + index : index;
    return (i >= 0 && i < selected.length) ? [selected[i]] : [];
  }
  return selected;
}

function attrOf(ref, attrRaw, baseUrl) {
  const attr = String(attrRaw || '').trim();
  const low = attr.toLowerCase();
  if (low === 'text') return textOfRef(ref);
  if (low === 'owntext') return ownTextOf(ref);
  if (low === 'textnodes') {
    const out = [];
    for (const el of ref.toArray()) {
      const kids = ref.$(el).contents().toArray().filter(n => n.type === 'text');
      for (const n of kids) { const t = String(n.data || '').trim(); if (t) out.push(t); }
    }
    return out.join('\n');
  }
  if (low === 'html') return ref.sel.length ? (ref.sel.first().html() || '').trim() : '';
  if (low === 'all' || low === 'outerhtml' || low === 'outerhtml()') return outerOf(ref);
  if (['href', 'src', 'data-original', 'data-src', 'data-lazy-src', 'poster', 'action', 'srcset'].includes(low)) {
    if (!ref.sel.length) return '';
    const v = ref.sel.first().attr(attr) || ref.sel.first().attr(low) || '';
    const raw = String(v).trim();
    if (!raw) return '';
    if (/^(https?:|data:|mailto:|javascript:)/i.test(raw)) return raw;
    return resolveUrl(baseUrl, raw);
  }
  if (!ref.sel.length) return '';
  const v = ref.sel.first().attr(attr);
  return v == null ? '' : String(v).trim();
}

// ---------- XPath（基础子集，沿用安卓实现） ----------
function xpathToCss(path0) {
  let path = String(path0 || '').trim();
  let attr = ''; let textMode = false;
  const mAttr = /\/@([A-Za-z_][\w:-]*)$/.exec(path);
  if (mAttr) { attr = mAttr[1]; path = path.slice(0, mAttr.index); }
  else if (path.endsWith('/text()')) { textMode = true; path = path.slice(0, -7); }
  path = path.replace(/^\/+/, '');
  path = path.replace(/\/\//g, ' \u0001 ');
  const parts = path.split('/').map(x => x.trim()).filter(Boolean);
  const out = [];
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i].replace(/\u0001/g, ' ').trim();
    if (!p) continue;
    const segs = p.split(/\s+/).filter(Boolean);
    const joined = segs.map(seg => {
      let t = seg.trim();
      let pred = '';
      const lb = t.indexOf('[');
      if (lb >= 0) { pred = t.slice(lb + 1, t.lastIndexOf(']')); t = t.slice(0, lb); }
      let base = (t === '*' || !t) ? '*' : t;
      let s = base;
      if (pred) {
        const cssPred = pred
          .replace(/@([A-Za-z_][\w-]*)\s*=\s*'([^']*)'/g, "[$1='$2']")
          .replace(/@([A-Za-z_][\w-]*)\s*=\s*"([^"]*)"/g, "[$1='$2']")
          .replace(/@([A-Za-z_][\w-]*)/g, '[$1]')
          .replace(/\[([A-Za-z_][\w-]*)\s*=\s*([^\]'"[^]]*)\]/g, "[$1='$2']");
        s += cssPred;
      }
      return s;
    }).join(' ');
    if (i > 0 && out.length) out.push('>');
    out.push(joined);
  }
  return [out.join(' ').trim(), attr, textMode];
}

function evalXPathElements(path, root) {
  const [css, attr] = xpathToCss(path);
  if (attr) return [];
  const sel = css || '*';
  return selectRef(root, sel).toArray().filter(el => el !== root.sel.get(0)).map(el => new Ref(root.$, root.$(el), false));
}

function evalXPathString(path, root) {
  const [css, attr, textMode] = xpathToCss(path);
  const nodes = selectRef(root, css || '*').toArray().filter(el => el !== root.sel.get(0));
  if (!nodes.length) return '';
  return nodes.map(e => {
    const r = new Ref(root.$, root.$(e), false);
    if (attr) return String(root.$(e).attr(attr) || '').trim();
    return textOfRef(r);
  }).filter(Boolean).join('\n').trim();
}

// ---------- 工具 ----------
function splitTopLevel(s, sep) {
  const out = []; let sb = ''; let i = 0; let bracket = 0; let quote = '';
  while (i < s.length) {
    if (s.startsWith('<js>', i)) {
      const end = s.indexOf('</js>', i + 4);
      const stop = end >= 0 ? end + 5 : s.length;
      sb += s.slice(i, stop); i = stop; continue;
    }
    if (s.startsWith('@js:', i)) { sb += s.slice(i); break; }
    if (s.startsWith('{{', i)) {
      const close = s.indexOf('}}', i + 2);
      const stop = close >= 0 ? close + 2 : s.length;
      sb += s.slice(i, stop); i = stop; continue;
    }
    const c = s[i];
    if (quote) {
      sb += c;
      if (c === quote && (i === 0 || s[i - 1] !== '\\')) quote = '';
      i++; continue;
    }
    if (c === '\'' || c === '"' || c === '`') { quote = c; sb += c; i++; continue; }
    if (c === '[' || c === '(') { bracket++; sb += c; i++; continue; }
    if (c === ']' || c === ')') { if (bracket > 0) bracket--; sb += c; i++; continue; }
    if (bracket === 0 && s.startsWith(sep, i)) { out.push(sb); sb = ''; i += sep.length; continue; }
    sb += c; i++;
  }
  out.push(sb);
  return out;
}

function resolveUrl(base, url) {
  if (!url) return '';
  const u = String(url).trim();
  if (/^(https?:\/\/|data:)/i.test(u)) return u;
  try {
    const b = String(base || '').trim();
    if (!b) return u;
    if (u.startsWith('//')) {
      const m = /^(https?:)/i.exec(b);
      return (m ? m[1] : 'https:') + u;
    }
    return new URL(u, b.endsWith('/') ? b : b + '/').toString();
  } catch (_) {
    return String(base || '').replace(/#.*$/, '').replace(/\/+$/, '') + '/' + u.replace(/^\/+/, '');
  }
}

module.exports = { RuleEngine, JsonPath, JsSandbox, Ref, RuleError, resolveUrl, hostOf, loadHtml };
