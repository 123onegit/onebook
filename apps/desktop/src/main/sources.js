'use strict';
/**
 * 书源：解析 / 校验 / 导入（对齐安卓 BookSource.kt + SourceImportManager.kt）
 * 与书源链路编排 SourceRepository：search → explore → bookInfo → toc → content → 加入书架 / 切换书源。
 * 所有网络请求只发往用户在书源中显式填写的域名。
 */
const textutil = require('./textutil');
const http = require('./httpclient');
const { RuleEngine, resolveUrl, loadHtml, Ref, RuleError } = require('./rule-engine');

// ---------------------------------------------------------------------------
// 书源解析
// ---------------------------------------------------------------------------
const str = (v) => (v === null || v === undefined || v === 'null' ? '' : (typeof v === 'string' ? v : String(v)));
const strOrArray = (v) => {
  if (v === null || v === undefined) return '';
  if (Array.isArray(v)) return v.map(x => str(x)).filter(Boolean).join(',');
  if (typeof v === 'object') return JSON.stringify(v);
  return str(v);
};

function normSearchRule(x) {
  x = x && typeof x === 'object' ? x : {};
  return {
    bookList: str(x.bookList) || str(x.list),
    name: str(x.name), author: str(x.author), kind: str(x.kind), wordCount: str(x.wordCount),
    lastChapter: str(x.lastChapter), intro: str(x.intro),
    coverUrl: str(x.coverUrl) || str(x.cover), bookUrl: str(x.bookUrl) || str(x.detail),
  };
}

/** 解析书源 JSON（对象或字符串）→ 规范化的 BookSource 对象 */
function parseBookSource(input) {
  const o = typeof input === 'string' ? JSON.parse(input) : input;
  if (!o || typeof o !== 'object') throw new Error('不是有效的书源 JSON');
  const info = o.ruleBookInfo && typeof o.ruleBookInfo === 'object' ? o.ruleBookInfo : {};
  const toc = o.ruleToc && typeof o.ruleToc === 'object' ? o.ruleToc : {};
  const content = o.ruleContent && typeof o.ruleContent === 'object' ? o.ruleContent : {};
  const url = (str(o.bookSourceUrl) || str(o.url)).trim();
  return {
    url,
    name: (str(o.bookSourceName) || str(o.name)).trim(),
    group: strOrArray(o.bookSourceGroup) || strOrArray(o.group),
    comment: str(o.bookSourceComment),
    enabled: o.enabled === undefined ? true : !!o.enabled,
    enabledExplore: !!o.enabledExplore,
    weight: Number(o.weight) || 0,
    header: str(o.header),
    searchUrl: str(o.searchUrl),
    exploreUrl: str(o.exploreUrl),
    jsLib: str(o.jsLib),
    ruleSearch: normSearchRule(o.ruleSearch),
    ruleExplore: normSearchRule(o.ruleExplore),
    ruleBookInfo: {
      init: str(info.init), name: str(info.name), author: str(info.author), kind: str(info.kind),
      wordCount: str(info.wordCount), lastChapter: str(info.lastChapter), intro: str(info.intro),
      coverUrl: str(info.coverUrl) || str(info.cover), tocUrl: str(info.tocUrl),
    },
    ruleToc: {
      chapterList: str(toc.chapterList) || str(toc.list),
      chapterName: str(toc.chapterName) || str(toc.name),
      chapterUrl: str(toc.chapterUrl) || str(toc.url),
      nextTocUrl: str(toc.nextTocUrl) || str(toc.next),
    },
    ruleContent: {
      content: str(content.content),
      title: str(content.title),
      nextContentUrl: str(content.nextContentUrl) || str(content.next),
      webJs: str(content.webJs),
      sourceRegex: str(content.sourceRegex),
      replaceRegex: str(content.replaceRegex),
    },
    concurrentRate: str(o.concurrentRate),
    respondTime: Math.min(60000, Math.max(3000, Number(o.respondTime) || 15000)),
  };
}

/** 规范化书源 → Legado 兼容 JSON 对象（落库 / 导出 / 备份） */
function sourceToJson(s) {
  return {
    bookSourceUrl: s.url, bookSourceName: s.name, bookSourceGroup: s.group, bookSourceComment: s.comment,
    enabled: s.enabled !== false, enabledExplore: !!s.enabledExplore, weight: s.weight || 0,
    header: s.header || '', searchUrl: s.searchUrl || '', exploreUrl: s.exploreUrl || '', jsLib: s.jsLib || '',
    ruleSearch: s.ruleSearch, ruleExplore: s.ruleExplore, ruleBookInfo: s.ruleBookInfo,
    ruleToc: s.ruleToc, ruleContent: s.ruleContent,
    concurrentRate: s.concurrentRate || '', respondTime: s.respondTime || 15000,
  };
}

function toEntity(s, extra = {}) {
  return {
    id: s.url, url: s.url, name: s.name, groupName: s.group || '', enabled: s.enabled !== false,
    weight: s.weight || 0, json: JSON.stringify(sourceToJson(s)),
    successRate: extra.successRate || 0, p75Ms: extra.p75Ms || 0, health: extra.health || 'unknown',
    lastCheckAt: extra.lastCheckAt || 0, enabledExplore: !!s.enabledExplore,
    lastUpdateTime: extra.lastUpdateTime || Date.now(),
  };
}

function fromEntity(entity) {
  try { return parseBookSource(entity.json); } catch (_) {
    return parseBookSource({ bookSourceUrl: entity.url, bookSourceName: entity.name, bookSourceGroup: entity.groupName, enabled: entity.enabled });
  }
}

function looksLikeSource(o) {
  return o && typeof o === 'object' && !Array.isArray(o) &&
    (Object.prototype.hasOwnProperty.call(o, 'bookSourceUrl') || Object.prototype.hasOwnProperty.call(o, 'url') ||
      (Object.prototype.hasOwnProperty.call(o, 'bookSourceName') && (o.ruleSearch || o.searchUrl)));
}

function extractJsonValue(s, start) {
  const open = s[start];
  if (open !== '[' && open !== '{') return null;
  const stack = []; let inString = false; let escaped = false;
  for (let i = start; i < s.length; i++) {
    const c = s[i];
    if (inString) {
      if (escaped) escaped = false;
      else if (c === '\\') escaped = true;
      else if (c === '"') inString = false;
      continue;
    }
    if (c === '"') { inString = true; continue; }
    if (c === '{' || c === '[') stack.push(c);
    else if (c === '}' || c === ']') {
      const expected = c === '}' ? '{' : '[';
      if (!stack.length || stack[stack.length - 1] !== expected) return null;
      stack.pop();
      if (!stack.length) return s.slice(start, i + 1);
    }
  }
  return null;
}

function collectSourceObjects(o, out) {
  for (const k of Object.keys(o)) {
    const v = o[k];
    if (Array.isArray(v)) {
      for (const item of v) if (looksLikeSource(item)) { try { out.push(parseBookSource(item)); } catch (_) { /* skip */ } }
    } else if (v && typeof v === 'object') {
      if (looksLikeSource(v)) { try { out.push(parseBookSource(v)); } catch (_) { /* skip */ } }
      else collectSourceObjects(v, out);
    }
  }
}

function parseValue(raw) {
  const body = String(raw).trim();
  const out = [];
  if (body.startsWith('[')) {
    const arr = JSON.parse(body);
    for (const v of arr) {
      if (v && typeof v === 'object' && !Array.isArray(v)) { if (looksLikeSource(v)) out.push(parseBookSource(v)); }
      else if (typeof v === 'string') { try { out.push(parseBookSource(v)); } catch (_) { /* skip */ } }
    }
  } else {
    const o = JSON.parse(body);
    if (looksLikeSource(o)) out.push(parseBookSource(o));
    else if (o && typeof o === 'object') collectSourceObjects(o, out);
  }
  return out;
}

/** 支持单条对象或数组，也容忍分享文本里夹带 JSON、BOM、嵌套数组与包装结构 */
function parseAll(text) {
  const trimmed = String(text || '').replace(/^\uFEFF/, '').trim();
  if (!trimmed) throw new Error('文件内容为空');
  const starts = [trimmed.indexOf('['), trimmed.indexOf('{')].filter(x => x >= 0).sort((a, b) => a - b);
  for (const start of starts) {
    const raw = extractJsonValue(trimmed, start);
    if (!raw) continue;
    let parsed;
    try { parsed = parseValue(raw); } catch (_) { continue; }
    if (parsed && parsed.length) {
      const seen = new Set();
      return parsed.filter(s => {
        const key = s.url || (s.name + '|' + s.searchUrl);
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
      });
    }
  }
  throw new Error('不是有效的书源 JSON');
}

function validate(s) {
  const list = [];
  if (!s.url) list.push({ field: 'bookSourceUrl', message: '缺少 bookSourceUrl，无法导入', fatal: true });
  if (!s.name) list.push({ field: 'bookSourceName', message: '书源名称为空，将使用域名代替', fatal: false });
  if (s.url && !/^https?:\/\//.test(s.url)) list.push({ field: 'bookSourceUrl', message: 'bookSourceUrl 不是 http(s) 地址', fatal: false });
  if (!s.searchUrl) list.push({ field: 'searchUrl', message: '缺少 searchUrl，可稍后在编辑页补充', fatal: false });
  if (!s.ruleSearch.bookList) list.push({ field: 'ruleSearch.bookList', message: '缺少 ruleSearch.bookList', fatal: false });
  else if (!s.ruleSearch.name) list.push({ field: 'ruleSearch.name', message: '缺少 ruleSearch.name', fatal: false });
  if (!s.ruleToc.chapterList) list.push({ field: 'ruleToc.chapterList', message: '缺少 ruleToc.chapterList', fatal: false });
  else {
    if (!s.ruleToc.chapterName) list.push({ field: 'ruleToc.chapterName', message: '缺少 ruleToc.chapterName', fatal: false });
    if (!s.ruleToc.chapterUrl) list.push({ field: 'ruleToc.chapterUrl', message: '缺少 ruleToc.chapterUrl', fatal: false });
  }
  if (!s.ruleContent.content) list.push({ field: 'ruleContent.content', message: '缺少 ruleContent.content', fatal: false });
  if (s.header) { try { JSON.parse(s.header); } catch (_) { list.push({ field: 'header', message: 'header 不是合法 JSON 对象', fatal: false }); } }
  for (const [field, rule] of [['ruleSearch.bookList', s.ruleSearch.bookList], ['ruleToc.chapterList', s.ruleToc.chapterList], ['ruleContent.content', s.ruleContent.content]]) {
    if (!rule) continue;
    if (/<js>/.test(rule) && !/<\/js>/.test(rule)) list.push({ field, message: 'JS 代码块缺少 </js>', fatal: false });
    if (/^(@?css:)?[.#]/.test(rule) && !RuleEngine.hasJs(rule) && !/\{\{/.test(rule)) {
      const body = rule.replace(/^@?css:/i, '').replace(/^(@?css:)?/, '').replace(/@[A-Za-z][\w-]*$/, '').trim();
      try { loadHtml('<div></div>').$.root().find(body); } catch (_) {
        list.push({ field, message: 'CSS 选择器语法可能不被内置解析器支持：' + body.slice(0, 60), fatal: false });
      }
    }
  }
  return list;
}

// ---------------------------------------------------------------------------
// 发现页栏目（SourceExplore）
// ---------------------------------------------------------------------------
const PREFER_KEYWORDS = ['排行', '热门', '最新', '书库', '全部', '推荐', '总榜', '人气'];
function exploreCategories(source) {
  const raw = String(source.exploreUrl || '').trim();
  if (!raw) return [];
  const looksJs = /^@js:|^<js>|<js>/.test(raw.trimStart());
  let text = raw;
  if (looksJs) {
    try {
      text = RuleEngine.eval(raw, '', source.url.split('#')[0], { page: '1', key: '' }, source).trim();
    } catch (_) { return []; }
  }
  if (!text) return [];
  let list;
  if (text.startsWith('[')) {
    list = parseExploreJson(text);
    if (!list.length) list = parseExploreLines(text);
  } else list = parseExploreLines(text);
  const seen = new Set();
  return list.filter(c => (seen.has(c.url) ? false : (seen.add(c.url), true)));
}
function defaultCategoryIndex(list) {
  if (!list.length) return -1;
  for (const kw of PREFER_KEYWORDS) {
    const idx = list.findIndex(c => c.title.includes(kw));
    if (idx >= 0) return idx;
  }
  return 0;
}
function parseExploreJson(text) {
  let arr;
  try { arr = JSON.parse(text); } catch (_) { return []; }
  if (!Array.isArray(arr)) return [];
  const out = [];
  for (const o of arr) {
    if (!o || typeof o !== 'object') continue;
    const title = (str(o.title) || str(o.name)).trim();
    const url = str(o.url).trim();
    if (title && url) out.push({ title, url });
  }
  return out;
}
function parseExploreLines(text) {
  const out = [];
  for (const rawLine of String(text).split('\n')) {
    const line = rawLine.trim();
    const idx = line.indexOf('::');
    if (idx <= 0) continue;
    const title = line.slice(0, idx).trim().replace(/^[—\-=\s\u3000]+|[—\-=\s\u3000]+$/g, '');
    const url = line.slice(idx + 2).trim();
    if (title && url) out.push({ title, url });
  }
  return out;
}

// ---------------------------------------------------------------------------
// 书源链路编排（SourceRepository）
// ---------------------------------------------------------------------------
const AD_PATTERN = /(请收藏|最新网址|手机阅读|本章未完|点击下一页|加入书签|推荐票|月票|一秒记住|天才一秒|首发地址|www\.|https?:\/\/|\.com|\.net|\.org)/;

function cleanContent(text) {
  return String(text).replace(/\u00A0/g, ' ').replace(/\u3000/g, ' ').split('\n')
    .map(x => x.trim()).filter(Boolean).filter(line => !(line.length < 36 && AD_PATTERN.test(line))).join('\n');
}
function cleanBrief(text) { return String(text).replace(/\s+/g, ' ').trim(); }
function extractByRegex(text, pattern) {
  try {
    const m = new RegExp(pattern, 's').exec(text);
    if (!m) return text;
    return (m[1] && m[1].trim()) ? m[1] : m[0];
  } catch (_) { return text; }
}
function applyReplaceRules(text, rules) {
  let out = text;
  for (const raw of String(rules).split('\n')) {
    const l = raw.trim();
    if (!l) continue;
    if (l.startsWith('##')) { try { out = RuleEngine.applyReplace(out, l); } catch (_) { /* ignore */ } }
    else { try { out = out.replace(new RegExp(l, 'g'), ''); } catch (_) { /* ignore */ } }
  }
  return out;
}

function hostOf(url) { try { return new URL(url).host || ''; } catch (_) { return ''; } }
function isJsonRule(rule) { const r = String(rule || '').trim(); return /^json:/i.test(r) || /^@json:/i.test(r) || r.startsWith('$'); }
const bookKey = (name, author) => textutil.normalizeBookText(name) + '|' + textutil.normalizeBookText(author);
function unifiedBookId(name, author, fallback = '') {
  const key = bookKey(name, author);
  const payload = key === '|' ? `srcbook|fallback|${fallback}` : `srcbook|${key}`;
  return textutil.sha256(payload).slice(0, 16);
}

class SourceRepository {
  constructor(store) { this.store = store; }

  /** 记录真实请求结果到书源健康度 */
  recordHealth(sourceId, ok, ms) {
    const s = this.store.getSource(sourceId);
    if (!s) return;
    const rate = s.lastCheckAt === 0 ? (ok ? 100 : 0) : s.successRate * 0.7 + (ok ? 100 : 0) * 0.3;
    const p75 = s.p75Ms === 0 ? ms : Math.floor(s.p75Ms * 0.7 + ms * 0.3);
    const health = !ok ? 'failed' : (p75 > 4000 ? 'slow' : 'ok');
    this.store.updateSourceHealth(sourceId, { successRate: rate, p75Ms: p75, health, lastCheckAt: Date.now() });
  }

  async search(source, key, page = 1) {
    const vars = { key, page: String(page), host: hostOf(source.url) };
    const urlTpl = String(source.searchUrl || '').trim();
    if (!urlTpl) throw new RuleError('该书源未配置搜索地址（searchUrl），无法搜索；可到书源编辑页补充或换一个书源');
    const base = source.url.split('#')[0];
    const rawUrl = RuleEngine.fillUrlTemplate(urlTpl, vars, source, base);
    if (!rawUrl) throw new RuleError('searchUrl 模板未生成有效地址（模板返回为空，请检查书源规则）');
    const absUrl = resolveUrl(base, rawUrl);
    const rule = source.ruleSearch;
    if (!rule.bookList) throw new RuleError('书源缺少搜索列表规则（ruleSearch.bookList / list）');
    const html = await http.get(absUrl, source, base);
    return this.parseRuleList(source, rule, html, absUrl, vars);
  }

  async explore(source, categoryUrl, page = 1) {
    const rule = source.ruleExplore.bookList ? source.ruleExplore : source.ruleSearch;
    if (!rule.bookList) throw new RuleError('该书源缺少发现页列表规则（ruleExplore.bookList），可在书源编辑页补充或改用搜索');
    const tpl = String(categoryUrl || '').trim();
    if (!tpl) throw new RuleError('发现页栏目地址为空（exploreUrl）');
    const vars = { key: '', page: String(page), host: hostOf(source.url) };
    const base = source.url.split('#')[0];
    const rawUrl = RuleEngine.fillUrlTemplate(tpl, vars, source, base);
    if (!rawUrl) throw new RuleError('发现页地址模板未生成有效地址（请检查 exploreUrl）');
    const absUrl = resolveUrl(base, rawUrl);
    const html = await http.get(absUrl, source, base);
    return this.parseRuleList(source, rule, html, absUrl, vars);
  }

  parseRuleList(source, r, html, absUrl, vars) {
    const doc = loadHtml(html, false);
    const root = (isJsonRule(r.bookList) || RuleEngine.hasJs(r.bookList)) ? html : doc;
    const nodes = RuleEngine.evalList(r.bookList, root, absUrl, vars, source);
    const out = [];
    for (const node of nodes) {
      const name = RuleEngine.eval(r.name, node, absUrl, vars, source).trim();
      if (!name) continue;
      const bookUrlRaw = RuleEngine.eval(r.bookUrl, node, absUrl, vars, source).trim();
      if (!bookUrlRaw) continue;
      let resolvedBookUrl = resolveUrl(absUrl, bookUrlRaw);
      if (!/^(https?:\/\/|data:)/.test(resolvedBookUrl)) resolvedBookUrl = resolveUrl(source.url.split('#')[0], bookUrlRaw);
      const coverRaw = RuleEngine.eval(r.coverUrl, node, absUrl, vars, source).trim();
      out.push({
        name,
        author: RuleEngine.eval(r.author, node, absUrl, vars, source).trim(),
        kind: RuleEngine.eval(r.kind, node, absUrl, vars, source).trim(),
        wordCount: RuleEngine.eval(r.wordCount, node, absUrl, vars, source).trim(),
        lastChapter: RuleEngine.eval(r.lastChapter, node, absUrl, vars, source).trim(),
        intro: cleanBrief(RuleEngine.eval(r.intro, node, absUrl, vars, source)),
        coverUrl: coverRaw ? resolveUrl(absUrl, coverRaw) : '',
        bookUrl: resolvedBookUrl,
        sourceId: source.url,
        sourceName: source.name,
      });
    }
    return out;
  }

  async bookInfo(source, bookUrl, fallback = null) {
    const info = {
      name: (fallback && fallback.name) || '', author: (fallback && fallback.author) || '',
      kind: (fallback && fallback.kind) || '', wordCount: (fallback && fallback.wordCount) || '',
      lastChapter: (fallback && fallback.lastChapter) || '', intro: (fallback && fallback.intro) || '',
      coverUrl: (fallback && fallback.coverUrl) || '', tocUrl: bookUrl, bookUrl,
    };
    const r = source.ruleBookInfo;
    const hasAny = [r.init, r.name, r.author, r.intro, r.coverUrl, r.tocUrl, r.kind, r.wordCount, r.lastChapter].some(Boolean);
    if (!hasAny) return info;
    let html;
    try { html = await http.get(bookUrl, source); }
    catch (e) { if (!info.name) throw e; return info; }
    try {
      const doc = loadHtml(html, false);
      const vars = { key: info.name, page: '1' };
      let jsonRoot = null;
      if (r.init) {
        const initBase = (isJsonRule(r.init) || RuleEngine.hasJs(r.init)) ? html : doc;
        const out = RuleEngine.eval(r.init, initBase, bookUrl, vars, source).trim();
        if (out.startsWith('{') || out.startsWith('[')) { try { jsonRoot = JSON.parse(out); } catch (_) { jsonRoot = null; } }
      }
      const pick = (rule, cur) => {
        if (!rule) return cur;
        const node = jsonRoot != null ? jsonRoot : ((isJsonRule(rule) || RuleEngine.hasJs(rule)) ? html : doc);
        let v = '';
        try { v = RuleEngine.eval(rule, node, bookUrl, vars, source).trim(); } catch (_) { v = ''; }
        return v || cur;
      };
      const pickRaw = (rule, cur) => pick(rule, cur);
      const evalAll = [r.name, r.author, r.kind, r.wordCount, r.lastChapter, r.intro, r.coverUrl, r.tocUrl];
      if (evalAll.every(x => !x)) return info;
      const cover = pickRaw(r.coverUrl, info.coverUrl);
      const toc = pickRaw(r.tocUrl, info.tocUrl) || bookUrl;
      return {
        ...info,
        name: pick(r.name, info.name), author: pick(r.author, info.author), kind: pick(r.kind, info.kind),
        wordCount: pick(r.wordCount, info.wordCount), lastChapter: pick(r.lastChapter, info.lastChapter),
        intro: cleanBrief(pick(r.intro, info.intro)),
        coverUrl: cover ? resolveUrl(bookUrl, cover) : '',
        tocUrl: resolveUrl(bookUrl, toc),
      };
    } catch (e) {
      if (!info.name) throw e;
      return info;
    }
  }

  async toc(source, tocUrl, maxPages = 30) {
    const rule = source.ruleToc;
    if (!rule.chapterList) throw new RuleError('书源缺少目录规则（ruleToc.chapterList / list）');
    const visited = new Set();
    const out = [];
    let current = tocUrl;
    let page = 0;
    const vars = { page: '1' };
    while (current && !visited.has(current) && page < maxPages) {
      visited.add(current); page++;
      const html = await http.get(current, source);
      const doc = loadHtml(html, false);
      const listRoot = (isJsonRule(rule.chapterList) || RuleEngine.hasJs(rule.chapterList)) ? html : doc;
      const nodes = RuleEngine.evalList(rule.chapterList, listRoot, current, vars, source);
      for (const node of nodes) {
        const name = RuleEngine.eval(rule.chapterName, node, current, vars, source).trim();
        if (!name) continue;
        const u = RuleEngine.eval(rule.chapterUrl, node, current, vars, source).trim();
        if (!u) continue;
        out.push({ title: name, url: resolveUrl(current, u) });
      }
      if (visited.size >= maxPages || !rule.nextTocUrl) break;
      const nextRoot = (isJsonRule(rule.nextTocUrl) || RuleEngine.hasJs(rule.nextTocUrl)) ? html : doc;
      const next = RuleEngine.eval(rule.nextTocUrl, nextRoot, current, vars, source).trim();
      current = next ? resolveUrl(current, next) : '';
    }
    if (!out.length) throw new RuleError('目录规则未命中任何章节，请检查 ruleToc（书源站点结构可能已变更）');
    return out;
  }

  async content(source, url, maxPages = 10) {
    const rule = source.ruleContent;
    if (!rule.content) throw new RuleError('书源缺少正文规则（ruleContent.content）');
    const visited = new Set();
    const parts = [];
    let title = '';
    let current = url;
    let page = 0;
    while (current && !visited.has(current) && page < maxPages) {
      visited.add(current); page++;
      const html = await http.get(current, source);
      const doc = loadHtml(html, false);
      const vars = { page: String(page), chapterUrl: current, chapterTitle: title };
      if (!title && rule.title) {
        const tRoot = (isJsonRule(rule.title) || RuleEngine.hasJs(rule.title)) ? html : doc;
        title = RuleEngine.eval(rule.title, tRoot, current, vars, source).trim();
      }
      const root = (isJsonRule(rule.content) || RuleEngine.hasJs(rule.content)) ? html : doc;
      let raw = RuleEngine.eval(rule.content, root, current, vars, source);
      if (rule.sourceRegex) raw = extractByRegex(raw, rule.sourceRegex);
      let body = raw.includes('<') ? textutil.htmlToText(raw) : raw;
      if (rule.replaceRegex) {
        const rr = rule.replaceRegex.trim();
        if (/<js>|@js:/.test(rr)) {
          try { body = RuleEngine.eval(rr, body, current, vars, source); } catch (_) { /* 保留原文 */ }
        } else body = applyReplaceRules(body, rr);
      }
      const cleaned = cleanContent(body);
      if (cleaned) parts.push(cleaned);
      if (visited.size >= maxPages || !rule.nextContentUrl) break;
      const nextRoot = (isJsonRule(rule.nextContentUrl) || RuleEngine.hasJs(rule.nextContentUrl)) ? html : doc;
      const next = RuleEngine.eval(rule.nextContentUrl, nextRoot, current, vars, source).trim();
      current = next ? resolveUrl(current, next) : '';
    }
    if (!parts.length) throw new RuleError('正文规则未命中内容，请检查 ruleContent（书源站点可能变更或需要登录）');
    return { title, text: parts.join('\n') };
  }

  // ---------------- 统一书架 ----------------
  findExistingSourceBook(name, author) {
    const key = bookKey(name, author);
    if (key === '|') return null;
    return this.store.listBooks().find(b => b.type === 'source' && bookKey(b.title, b.author) === key) || null;
  }

  addToShelf(source, bookUrl, info, toc, candidates = []) {
    const title = info.name || '未命名';
    const existing = this.findExistingSourceBook(title, info.author);
    const bookId = existing ? existing.bookId : unifiedBookId(title, info.author, source.url + '|' + bookUrl);
    const bindings = this.buildBindings(bookId, source, bookUrl, info, toc, candidates);
    if (existing) {
      for (const b of bindings) this.store.putBinding(b);
      this.store.setActiveBinding(bookId, source.url);
      const same = existing.origin === source.url && existing.originBookId === bookUrl;
      if (!same) this.applySourceSelection(bookId, source, bookUrl, info, toc);
      return bookId;
    }
    const now = Date.now();
    const book = {
      bookId, origin: source.url, originBookId: bookUrl, type: 'source', format: 'source',
      title, author: info.author || '', intro: info.intro || '', coverColor: textutil.coverColorFor(bookId),
      wordCount: textutil.parseWordCount(info.wordCount), groupId: 0, isTop: false,
      addedAt: now, lastReadAt: now, charset: '', chapterRegex: '', kind: info.kind || '',
      lastChapter: (toc[toc.length - 1] && toc[toc.length - 1].title) || info.lastChapter || '', sourcePath: '',
    };
    const chapters = toc.map((t, idx) => ({
      bookId, uid: 'ch_' + idx, idx, title: t.title, contentUri: '', byteOffset: 0, byteLen: 0,
      cached: false, updatedAt: now, sourceUrl: t.url,
    }));
    this.store.putBook(book);
    this.store.setChapters(bookId, chapters);
    for (const b of bindings) this.store.putBinding(b);
    this.store.setActiveBinding(bookId, source.url);
    return bookId;
  }

  buildBindings(bookId, source, bookUrl, info, toc, candidates) {
    const now = Date.now();
    const map = new Map();
    for (const c of candidates) {
      if (!c.sourceId || !c.bookUrl) continue;
      map.set(c.sourceId, { bookId, sourceId: c.sourceId, sourceName: c.sourceName || '', bookUrl: c.bookUrl, lastChapter: c.lastChapter || '', updatedAt: now, active: false });
    }
    map.set(source.url, {
      bookId, sourceId: source.url, sourceName: source.name, bookUrl,
      lastChapter: (toc[toc.length - 1] && toc[toc.length - 1].title) || info.lastChapter || '', updatedAt: now, active: true,
    });
    return Array.from(map.values());
  }

  applySourceSelection(bookId, source, bookUrl, info, tocItems) {
    if (!tocItems.length) throw new RuleError('新书源目录为空');
    const book = this.store.getBook(bookId);
    if (!book) throw new RuleError('书籍不存在');
    const oldToc = this.store.getToc(bookId);
    const progress = this.store.getProgress(bookId);
    const oldIdx = Math.max(0, oldToc.findIndex(c => c.uid === (progress && progress.chapterUid)));
    const newIdx = this.mapChapterIndex(oldToc, oldIdx, tocItems, progress && progress.percent);
    const now = Date.now();
    const title = book.title || info.name || '未命名';
    const author = book.author || info.author || '';
    const intro = info.intro || book.intro || '';
    const kind = info.kind || book.kind || '';
    const words = textutil.parseWordCount(info.wordCount) || book.wordCount || 0;
    const lastCh = (tocItems[tocItems.length - 1] && tocItems[tocItems.length - 1].title) || info.lastChapter || book.lastChapter || '';
    const chapters = tocItems.map((t, idx) => ({
      bookId, uid: 'ch_' + idx, idx, title: t.title, contentUri: '', byteOffset: 0, byteLen: 0, cached: false, updatedAt: now, sourceUrl: t.url,
    }));
    this.store.setChapters(bookId, chapters);
    this.store.patchBook(bookId, {
      origin: source.url, originBookId: bookUrl, title, author, intro, kind,
      wordCount: words, lastChapter: lastCh, format: 'source', type: 'source',
    });
    this.store.putBinding({
      bookId, sourceId: source.url, sourceName: source.name, bookUrl,
      lastChapter: lastCh, updatedAt: now, active: true,
    });
    this.store.setActiveBinding(bookId, source.url);
    this.store.putProgress({
      bookId, chapterUid: 'ch_' + newIdx, charOffset: 0,
      percent: (newIdx + 1) / tocItems.length, updatedAt: now,
    });
    return newIdx;
  }

  mapChapterIndex(oldToc, oldIdx, newToc, percent) {
    if (!newToc.length) return 0;
    const oldTitle = (oldToc[oldIdx] && oldToc[oldIdx].title) || '';
    const normOld = textutil.normalizeBookText(oldTitle);
    if (normOld) {
      const exact = newToc.findIndex(t => textutil.normalizeBookText(t.title) === normOld);
      if (exact >= 0) return exact;
      const loose = newToc.findIndex(t => {
        const n = textutil.normalizeBookText(t.title);
        return n && (n.includes(normOld) || normOld.includes(n));
      });
      if (loose >= 0) return loose;
    }
    const p = Math.min(1, Math.max(0, percent == null ? (oldToc.length ? (oldIdx + 1) / oldToc.length : 0) : percent));
    return Math.min(newToc.length - 1, Math.max(0, Math.floor(p * newToc.length) - 1));
  }

  async switchSource(bookId, sourceId, bookUrlOverride) {
    const book = this.store.getBook(bookId);
    if (!book) throw new RuleError('书籍不存在');
    const binding = this.store.getBindings(bookId).find(b => b.sourceId === sourceId);
    const targetUrl = (bookUrlOverride && bookUrlOverride.trim()) || (binding && binding.bookUrl);
    if (!targetUrl) throw new RuleError('缺少书源地址');
    const entity = this.store.getSource(sourceId);
    if (!entity) throw new RuleError('书源不存在或已删除');
    const sc = fromEntity(entity);
    const tocItems = await this.toc(sc, targetUrl);
    const info = { name: book.title, author: book.author, intro: book.intro, kind: book.kind, lastChapter: (tocItems[tocItems.length - 1] || {}).title || '', bookUrl: targetUrl };
    const newIdx = this.applySourceSelection(bookId, sc, targetUrl, info, tocItems);
    return { toc: this.store.getToc(bookId), chapterIdx: newIdx, sourceName: sc.name, book: this.store.getBook(bookId) };
  }

  ensureBindings(bookId) {
    const book = this.store.getBook(bookId);
    if (!book || book.type !== 'source') return [];
    const now = Date.now();
    const existing = this.store.getBindings(bookId);
    const map = new Map(existing.map(b => [b.sourceId, b]));
    const sources = this.store.listSources();
    const sourceNames = new Map(sources.map(s => [s.id, s.name]));
    if (book.origin && book.originBookId) {
      map.set(book.origin, {
        bookId, sourceId: book.origin, sourceName: sourceNames.get(book.origin) || book.origin,
        bookUrl: book.originBookId, lastChapter: book.lastChapter || '', updatedAt: now, active: true,
      });
    }
    const key = bookKey(book.title, book.author);
    if (key !== '|') {
      for (const dup of this.store.listBooks()) {
        if (dup.type === 'source' && dup.bookId !== bookId && bookKey(dup.title, dup.author) === key) {
          if (dup.origin && dup.originBookId && !map.has(dup.origin)) {
            map.set(dup.origin, {
              bookId, sourceId: dup.origin, sourceName: sourceNames.get(dup.origin) || dup.origin,
              bookUrl: dup.originBookId, lastChapter: dup.lastChapter || '', updatedAt: now, active: false,
            });
          }
        }
      }
    }
    const activeId = book.origin;
    const toInsert = Array.from(map.values()).map(b => ({ ...b, active: b.sourceId === activeId }));
    for (const b of toInsert) {
      const old = existing.find(x => x.sourceId === b.sourceId);
      if (!old || old.bookUrl !== b.bookUrl || old.active !== b.active) this.store.putBinding(b);
    }
    this.store.setActiveBinding(bookId, activeId);
    return toInsert.sort((a, b) => (Number(b.active) - Number(a.active)) || String(a.sourceName).localeCompare(String(b.sourceName), 'zh'));
  }

  applySourceWithToc(bookId, source, bookUrl, info, tocItems) {
    this.store.putBinding({
      bookId, sourceId: source.url, sourceName: source.name, bookUrl,
      lastChapter: (tocItems[tocItems.length - 1] && tocItems[tocItems.length - 1].title) || info.lastChapter || '',
      updatedAt: Date.now(), active: true,
    });
    return this.applySourceSelection(bookId, source, bookUrl, info, tocItems);
  }

  async refreshToc(bookId) {
    const book = this.store.getBook(bookId);
    if (!book) throw new RuleError('书籍不存在');
    const entity = this.store.getSource(book.origin);
    if (!entity) throw new RuleError('书源已删除');
    const source = fromEntity(entity);
    const old = this.store.getToc(bookId);
    const items = await this.toc(source, book.originBookId);
    const now = Date.now();
    const chapters = items.map((t, idx) => {
      const prev = old.find(c => c.sourceUrl === t.url) || old.find(c => c.title === t.title && c.sourceUrl === t.url);
      return {
        bookId, uid: 'ch_' + idx, idx, title: t.title, contentUri: (prev && prev.contentUri) || '',
        byteOffset: (prev && prev.byteOffset) || 0, byteLen: (prev && prev.byteLen) || 0,
        cached: !!(prev && prev.cached), updatedAt: now, sourceUrl: t.url,
      };
    });
    this.store.setChapters(bookId, chapters);
    this.store.patchBook(bookId, { lastChapter: (items[items.length - 1] && items[items.length - 1].title) || '' });
    return chapters.length;
  }

  /** 书源 / 书籍 JSON 导入：把书源附带的书籍自动加入书架并绑定书源（不联网） */
  addImportedBook(source, book) {
    const all = this.store.listBooks();
    if (all.some(b => b.origin === source.url && b.originBookId === book.bookUrl)) return 'EXISTING';
    let existing = this.findExistingSourceBook(book.name, book.author);
    if (!existing && !book.author) {
      const key = textutil.normalizeBookText(book.name);
      existing = all.find(b => b.type === 'source' && textutil.normalizeBookText(b.title) === key) || null;
    }
    if (existing) {
      const has = this.store.getBindings(existing.bookId).some(b => b.sourceId === source.url);
      if (!has) {
        this.store.putBinding({
          bookId: existing.bookId, sourceId: source.url, sourceName: source.name, bookUrl: book.bookUrl,
          lastChapter: book.lastChapter || existing.lastChapter || '', updatedAt: Date.now(), active: false,
        });
      }
      return 'EXISTING';
    }
    const now = Date.now();
    const bookId = unifiedBookId(book.name, book.author, source.url + '|' + book.bookUrl);
    this.store.putBook({
      bookId, origin: source.url, originBookId: book.bookUrl, type: 'source', format: 'source',
      title: book.name || '未命名', author: book.author || '', intro: book.intro || '',
      coverColor: textutil.coverColorFor(bookId), wordCount: textutil.parseWordCount(book.wordCount),
      groupId: 0, isTop: false, addedAt: now, lastReadAt: now, charset: '', chapterRegex: '',
      kind: book.kind || '', lastChapter: book.lastChapter || '', sourcePath: '',
    });
    this.store.putBinding({
      bookId, sourceId: source.url, sourceName: source.name, bookUrl: book.bookUrl,
      lastChapter: book.lastChapter || '', updatedAt: now, active: true,
    });
    return 'ADDED';
  }
}

/** 书源三段式测试（搜索 → 目录 → 正文） */
async function testSource(repo, source, keyword, bookUrl = '', chapterUrl = '') {
  const stages = [];
  let derivedBook = (bookUrl || '').trim();
  let derivedChapter = (chapterUrl || '').trim();

  let t = Date.now();
  try {
    const list = await repo.search(source, (keyword || '').trim() || '测试');
    if (!derivedBook && list.length) derivedBook = list[0].bookUrl;
    stages.push({
      key: 'search', title: '① 测试搜索', ok: list.length > 0, ms: Date.now() - t, hits: list.length,
      snippet: list.slice(0, 3).map(b => `${b.name} · ${b.author || '佚名'}`).join('\n') || '规则命中 0 条（关键词无结果、站点防爬或书源需要登录）',
      error: list.length ? '' : '规则命中 0 条（关键词无结果、站点防爬或书源需要登录）',
    });
  } catch (e) {
    stages.push({ key: 'search', title: '① 测试搜索', ok: false, ms: Date.now() - t, hits: 0, snippet: '', error: e.message || '搜索失败' });
  }

  t = Date.now();
  if (!derivedBook) {
    stages.push({ key: 'toc', title: '② 测试目录', ok: false, ms: 0, hits: 0, snippet: '', error: '缺少书籍地址：请填写详情页 URL 或先让搜索命中' });
  } else {
    try {
      // 部分书源目录地址与详情地址不同（ruleBookInfo.tocUrl），先解析详情页拿到目录地址
      let tocUrl = derivedBook;
      try {
        const info = await repo.bookInfo(source, derivedBook, null);
        if (info && info.tocUrl) tocUrl = info.tocUrl;
      } catch (_) { /* 回退到书籍地址 */ }
      const toc = await repo.toc(source, tocUrl);
      if (!derivedChapter && toc.length) derivedChapter = toc[0].url;
      stages.push({ key: 'toc', title: '② 测试目录', ok: toc.length > 0, ms: Date.now() - t, hits: toc.length, snippet: toc.slice(0, 3).map(x => x.title).join('\n'), error: '' });
    } catch (e) {
      stages.push({ key: 'toc', title: '② 测试目录', ok: false, ms: Date.now() - t, hits: 0, snippet: '', error: e.message || '目录失败' });
    }
  }

  t = Date.now();
  if (!derivedChapter) {
    stages.push({ key: 'content', title: '③ 测试正文', ok: false, ms: 0, hits: 0, snippet: '', error: '缺少章节地址：请填写章节 URL 或先让目录命中' });
  } else {
    try {
      const content = await repo.content(source, derivedChapter);
      stages.push({ key: 'content', title: '③ 测试正文', ok: !!content.text.trim(), ms: Date.now() - t, hits: content.text.length, snippet: content.text.slice(0, 140), error: '' });
    } catch (e) {
      stages.push({ key: 'content', title: '③ 测试正文', ok: false, ms: Date.now() - t, hits: 0, snippet: '', error: e.message || '正文失败' });
    }
  }
  return stages;
}

/** 新建书源模板 */
function newSourceTemplate() {
  return parseBookSource({
    bookSourceUrl: '', bookSourceName: '', bookSourceGroup: '自定义', enabled: true,
    searchUrl: '', ruleSearch: { bookList: '', name: '', author: '', bookUrl: '' },
    ruleToc: { chapterList: '', chapterName: '', chapterUrl: '' },
    ruleContent: { content: '' }, respondTime: 15000,
  });
}

module.exports = {
  parseBookSource, sourceToJson, toEntity, fromEntity, parseAll, validate,
  exploreCategories, defaultCategoryIndex,
  SourceRepository, testSource, newSourceTemplate,
  cleanContent, cleanBrief, unifiedBookId, bookKey, isJsonRule, extractByRegex, applyReplaceRules,
  looksLikeSource, extractJsonValue,
};
