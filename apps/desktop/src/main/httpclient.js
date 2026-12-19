'use strict';
/**
 * 书源 HTTP 客户端（Node 实现）：
 * - 仅访问用户在书源中显式填写的域名
 * - 按源复用 Cookie（内存 CookieJar）
 * - 支持 URL 尾部 ,{method/body/headers/charset} 选项
 * - 同步 java.ajax 使用子进程 net-helper.js（供 vm 沙箱的同步调用）
 */
const http = require('http');
const https = require('https');
const zlib = require('zlib');
const path = require('path');
const { spawnSync } = require('child_process');
const { decode } = require('./textutil');

const UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

class RuleError extends Error {
  constructor(message) { super(message); this.name = 'RuleError'; this.isRuleError = true; }
}

// ---------- Cookie Jar ----------
const jar = new Map(); // key -> Map(cookieName -> {name, value, expires})
function jarOf(key) {
  if (!jar.has(key)) jar.set(key, new Map());
  return jar.get(key);
}
function storeCookies(key, setCookie) {
  if (!setCookie) return;
  const list = Array.isArray(setCookie) ? setCookie : [setCookie];
  const m = jarOf(key);
  for (const line of list) {
    const parts = String(line).split(';');
    const kv = parts.shift();
    const idx = kv.indexOf('=');
    if (idx <= 0) continue;
    const name = kv.slice(0, idx).trim();
    const value = kv.slice(idx + 1).trim();
    const low = parts.join(';').toLowerCase();
    if (/max-age=0\b/.test(low)) { m.delete(name); continue; }
    const exp = /expires=([^;]+)/.exec(low);
    if (exp) {
      const t = Date.parse(parts.find(p => /^\s*expires=/i.test(p))?.split('=').slice(1).join('=') || '');
      if (!Number.isNaN(t) && t < Date.now()) { m.delete(name); continue; }
    }
    m.set(name, { name, value });
  }
}
function cookieHeader(key) {
  const m = jarOf(key);
  if (!m.size) return '';
  return Array.from(m.values()).map(c => `${c.name}=${c.value}`).join('; ');
}
function cookieString(key) { return cookieHeader(key); }

function parseHttpUrl(url) {
  let u;
  try { u = new URL(url); } catch (e) { throw new RuleError('地址或请求头不合法：' + url.slice(0, 80)); }
  if (u.protocol !== 'http:' && u.protocol !== 'https:') throw new RuleError('地址或请求头不合法：仅支持 http/https');
  return u;
}

function decodeBody(bytes, headers, charsetOpt) {
  let charset = charsetOpt;
  if (!charset) {
    const ct = String(headers['content-type'] || '');
    const m = /charset\s*=\s*["']?([\w-]+)/i.exec(ct);
    if (m) charset = m[1];
  }
  if (!charset) {
    const head = bytes.subarray(0, Math.min(bytes.length, 4096)).toString('latin1');
    const m = /charset\s*=\s*["']?([\w-]+)/i.exec(head);
    if (m) charset = m[1];
  }
  try {
    return charset ? decode(bytes, charset).text : decode(bytes).text;
  } catch (_) {
    return bytes.toString('utf8');
  }
}

/**
 * 异步请求（不处理书源选项，只发 HTTP）
 * @returns {Promise<{status:number, headers:object, body:Buffer}>}
 */
function rawRequest(url, opts = {}) {
  const maxRedirects = opts.maxRedirects == null ? 5 : opts.maxRedirects;
  const method = (opts.method || 'GET').toUpperCase();
  const headers = { ...(opts.headers || {}) };
  const timeoutMs = Math.max(1000, opts.timeoutMs || 15000);

  return new Promise((resolve, reject) => {
    let redirects = 0;
    const attempt = (targetUrl, methodNow, bodyBuf) => {
      let u;
      try { u = parseHttpUrl(targetUrl); } catch (e) { reject(e); return; }
      const lib = u.protocol === 'https:' ? https : http;
      const reqHeaders = { ...headers };
      if (!reqHeaders['User-Agent'] && !reqHeaders['user-agent']) reqHeaders['User-Agent'] = UA;
      if (bodyBuf && bodyBuf.length && !reqHeaders['Content-Length'] && !reqHeaders['content-length']) reqHeaders['Content-Length'] = bodyBuf.length;
      const req = lib.request({
        protocol: u.protocol, hostname: u.hostname, port: u.port || (u.protocol === 'https:' ? 443 : 80),
        path: u.pathname + u.search, method: methodNow, headers: reqHeaders,
        timeout: timeoutMs, rejectUnauthorized: false,
      }, (res) => {
        const status = res.statusCode || 0;
        if (status >= 300 && status < 400 && res.headers.location && redirects < maxRedirects) {
          res.resume();
          redirects++;
          let nextUrl;
          try { nextUrl = new URL(res.headers.location, targetUrl).toString(); } catch (_) { nextUrl = res.headers.location; }
          const m2 = (status === 303 || ((status === 301 || status === 302) && methodNow === 'POST')) ? 'GET' : methodNow;
          attempt(nextUrl, m2, m2 === 'GET' ? null : bodyBuf);
          return;
        }
        const chunks = [];
        res.on('data', c => chunks.push(c));
        res.on('end', () => {
          let buf = Buffer.concat(chunks);
          const enc = String(res.headers['content-encoding'] || '').toLowerCase();
          try {
            if (enc.includes('gzip')) buf = zlib.gunzipSync(buf);
            else if (enc.includes('deflate')) { try { buf = zlib.inflateSync(buf); } catch (_) { buf = zlib.inflateRawSync(buf); } }
            else if (enc.includes('br')) buf = zlib.brotliDecompressSync(buf);
          } catch (_) { /* 保留原始内容 */ }
          resolve({ status, headers: res.headers, body: buf, setCookie: res.headers['set-cookie'] || [] });
        });
        res.on('error', reject);
      });
      req.on('timeout', () => { req.destroy(Object.assign(new Error('ETIMEDOUT'), { code: 'ETIMEDOUT' })); });
      req.on('error', (err) => reject(err));
      if (bodyBuf && bodyBuf.length) req.write(bodyBuf);
      req.end();
    };
    attempt(url, method, opts.body == null ? null : (Buffer.isBuffer(opts.body) ? opts.body : Buffer.from(String(opts.body), 'utf8')));
  });
}

function splitRequestOptions(raw) {
  // 延迟加载，避免与 rule-engine 循环依赖
  const { RuleEngine } = require('./rule-engine');
  return RuleEngine.splitRequestOptions(raw);
}

function friendlyError(err, source) {
  if (err && err.isRuleError) return err;
  const code = err && err.code;
  const msg = (err && err.message) || String(err);
  const limit = Math.min(20000, Math.max(6000, Number(source && source.respondTime) || 15000));
  const seconds = Math.round(limit / 1000);
  if (code === 'ETIMEDOUT' || /timeout/i.test(msg)) return new RuleError(`请求超时（${seconds} 秒）：站点响应过慢或当前网络无法访问`);
  if (code === 'ENOTFOUND') return new RuleError('无法解析域名：' + msg);
  if (/certificate|SSL|TLS|self.signed|unable to verify/i.test(msg)) return new RuleError('TLS/SSL 连接失败：站点可能限制非浏览器访问或证书异常');
  if (code === 'ECONNRESET' || /socket hang up/i.test(msg)) return new RuleError('网络错误：连接被重置（站点可能有防爬限制或当前网络无法访问）');
  if (code === 'ECONNREFUSED') return new RuleError('网络错误：连接被拒绝');
  return new RuleError('网络错误：' + msg.slice(0, 120));
}

/**
 * 执行书源请求（对齐安卓 SourceHttp.executeUrl）
 * @param {object|null} source 解析后的书源
 * @param {string} urlRaw 可带 ,{...} 选项
 * @param {string} referer
 * @param {string|object|null} extraOpts
 * @param {number} timeoutOverride 内部用（单源限时）
 */
async function executeUrl(source, urlRaw, referer, extraOpts, timeoutOverride, hooks) {
  const { RuleEngine } = require('./rule-engine');
  const [rawUrl, baseOpts] = RuleEngine.splitRequestOptions(String(urlRaw || ''));
  const opts = { ...(baseOpts || {}) };
  if (extraOpts) {
    const extra = typeof extraOpts === 'string' ? (() => { try { return JSON.parse(extraOpts); } catch (_) { return null; } })() : extraOpts;
    if (extra) {
      for (const k of Object.keys(extra)) {
        if (k === 'headers' && opts.headers && extra.headers) opts.headers = { ...opts.headers, ...extra.headers };
        else opts[k] = extra[k];
      }
    }
  }
  const target = String(rawUrl || '').trim();
  if (target.startsWith('data:')) return decodeDataUri(target);
  if (opts.webView) throw new RuleError('该请求需要内置网页（webView）执行，当前版本暂不支持；建议更换书源');
  const method = String(opts.method || 'GET').toUpperCase() || 'GET';
  const body = opts.body == null ? '' : String(opts.body);
  const charsetOpt = opts.charset || '';

  const headers = {};
  headers['User-Agent'] = UA;
  headers['Accept'] = 'text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8';
  headers['Accept-Language'] = 'zh-CN,zh;q=0.9';
  if (referer) headers['Referer'] = referer;
  headers['Accept-Encoding'] = 'gzip, deflate, br';
  if (source && source.header) {
    try {
      const h = typeof source.header === 'string' ? JSON.parse(source.header) : source.header;
      for (const k of Object.keys(h)) if (h[k]) headers[k] = String(h[k]);
    } catch (_) { /* 忽略非法 header JSON */ }
  }
  if (opts.headers && typeof opts.headers === 'object') {
    for (const k of Object.keys(opts.headers)) if (opts.headers[k] !== '' && opts.headers[k] != null) headers[k] = String(opts.headers[k]);
  }
  const cookieKey = (source && source.url) || '__anonymous__';
  const ck = hooks ? (hooks.cookie ? hooks.cookie(cookieKey) : '') : cookieHeader(cookieKey);
  if (ck && !headers['Cookie'] && !headers['cookie']) headers['Cookie'] = ck;
  if ((method === 'POST' || method === 'PUT') && !headers['Content-Type'] && !headers['content-type']) {
    headers['Content-Type'] = 'application/x-www-form-urlencoded';
  }
  const limit = timeoutOverride || Math.min(20000, Math.max(6000, Number(source && source.respondTime) || 15000));
  let res;
  try {
    res = await rawRequest(target, { method, headers, body: (method === 'POST' || method === 'PUT') ? body : null, timeoutMs: limit, maxRedirects: 5 });
  } catch (e) {
    throw friendlyError(e, source);
  }
  if (hooks) { if (hooks.onSetCookies) hooks.onSetCookies(cookieKey, res.setCookie); } else storeCookies(cookieKey, res.setCookie);
  if (res.status < 200 || res.status >= 300) {
    const snippet = res.body.subarray(0, 1500).toString('utf8');
    if (res.status >= 520 && res.status <= 525) throw new RuleError(`HTTP ${res.status}（站点源站不可用或维护中，非书源规则问题）`);
    const shield = res.status === 403 || res.status === 503;
    const cf = /Just a moment|cf-|challenge/i.test(snippet);
    const hint = shield ? '（站点可能启用了 Cloudflare / 人机验证，或需要登录）' : '';
    throw new RuleError(`HTTP ${res.status}${cf ? ' · 人机验证' : ''}${hint}`);
  }
  return decodeBody(res.body, res.headers, charsetOpt);
}

function decodeDataUri(uri) {
  const comma = uri.indexOf(',');
  if (comma < 0) throw new RuleError('无效的 data: 地址');
  const meta = uri.slice(5, comma);
  const payload = uri.slice(comma + 1);
  if (/base64/i.test(meta)) {
    const buf = Buffer.from(payload.replace(/\s+/g, ''), 'base64');
    return buf.toString('utf8');
  }
  try { return decodeURIComponent(payload); } catch (_) { return payload; }
}

async function get(url, source, referer) { return executeUrl(source, url, referer === undefined ? (source && source.url) || '' : referer, null); }
async function post(url, source, body, contentType, referer) {
  return executeUrl(source, url, referer === undefined ? (source && source.url) || '' : referer,
    { method: 'POST', body, headers: { 'Content-Type': contentType || 'application/x-www-form-urlencoded' } });
}
async function ajax(source, urlWithOptions, opts) { return executeUrl(source, urlWithOptions, (source && source.url) || '', opts || null); }

/** 同步 ajax：供 vm 沙箱里 java.ajax 使用（子进程执行一次请求并返回结果） */
function ajaxSync(source, urlWithOptions, optsJson) {
  const cookie = cookieString((source && source.url) || '__anonymous__');
  const helper = path.join(__dirname, 'net-helper.js');
  const payload = JSON.stringify({ source: source || null, url: urlWithOptions, opts: optsJson || '', cookie });
  const env = { ...process.env };
  const r = spawnSync(process.execPath, [helper], {
    input: payload,
    env: { ...env, ELECTRON_RUN_AS_NODE: '1' },
    maxBuffer: 64 * 1024 * 1024,
    windowsHide: true,
  });
  let out;
  try { out = JSON.parse(r.stdout.toString('utf8').trim().split('\n').pop()); } catch (_) {
    throw new RuleError('JS 网络请求失败：' + (r.stderr ? r.stderr.toString('utf8').slice(0, 200) : '无响应'));
  }
  if (out.cookies && out.cookies.length) storeCookies((source && source.url) || '__anonymous__', out.cookies);
  if (!out.ok) throw new RuleError(out.error || '网络请求失败');
  return out.text;
}

function clear() { jar.clear(); }

module.exports = {
  UA, RuleError, get, post, ajax, ajaxSync, executeUrl, rawRequest, cookieString, storeCookies, clear,
};
