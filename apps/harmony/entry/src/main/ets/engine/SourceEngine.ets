// 书源引擎：搜索 / 发现页（书城）/ 详情 / 目录 / 正文 / 深度检测（从 iOS 版 Sources.swift 迁移）

import {
  BookMeta,
  BookSource,
  Chapter,
  newBookMeta,
  SearchRule
} from '../model/Models';
import { HNode, HTMLParser } from './Html';
import { EvalContext, RuleEngine, URLAnalyzer } from './RuleEngine';
import { HttpUtil } from '../net/HttpUtil';
import { Http } from '../net/Http';
import { JVal, parseJson } from '../common/Json';
import { mapLimit, regexFirst, regexReplace, withTimeout } from '../common/Util';

export class SourceError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'SourceError';
  }
}

export class Channel {
  name: string = '';
  url: string = '';

  constructor(name: string, url: string) {
    this.name = name;
    this.url = url;
  }
}

export class TocResult {
  chapters: Chapter[] = [];
  tocUrl: string = '';
}

export class SearchAllResult {
  results: BookMeta[] = [];
  failed: number = 0;
}

export class CheckResult {
  ok: boolean = false;
  msg: string = '';
}

class SearchPage {
  html: string = '';
  url: string = '';
  json: JVal = undefined;
}

class TextRes {
  text: string = '';
  url: string = '';
  contentType: string = '';
}

export class SourceEngine {
  // MARK: - 编码 / 解析工具

  /** 按字节做 URL 编码（不再二次编码） */
  static percentEncodeBytes(bytes: Uint8Array): string {
    let out = '';
    for (let i = 0; i < bytes.length; i++) {
      const b = bytes[i];
      if ((b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b === 0x2D || b === 0x2E || b === 0x5F || b === 0x7E) {
        out += String.fromCharCode(b);
      } else {
        const h = b.toString(16).toUpperCase();
        out += '%' + (h.length === 1 ? '0' + h : h);
      }
    }
    return out;
  }

  /**
   * 搜索词 URL 编码。说明：鸿蒙 P0 未内置 GBK 编码表，GBK 站点关键词按 UTF-8 发送（大多站点仍可识别），
   * 页面解码（GBK/GB18030/Big5）由 util.TextDecoder 正常处理。
   */
  static encodeKey(key: string, charset: string): string {
    const cs = charset.toLowerCase();
    if (cs.indexOf('gb') >= 0) {
      return SourceEngine.percentEncodeBytes(HttpUtil.encodeText(key));
    }
    return SourceEngine.percentEncodeBytes(HttpUtil.encodeText(key));
  }

  static charsetOf(raw: string): string {
    const m = regexFirst(raw, '"charset"\\s*:\\s*"([^"]+)"');
    return m === null ? '' : m;
  }

  static parseJSONIfAny(text: string): JVal {
    const t = text.trim();
    if (t.length === 0 || !(t.startsWith('{') || t.startsWith('['))) {
      return undefined;
    }
    return parseJson(t);
  }

  static dedupe(list: BookMeta[]): BookMeta[] {
    const seen = new Set<string>();
    const out: BookMeta[] = [];
    for (let i = 0; i < list.length; i++) {
      const m = list[i];
      const k = m.title.toLowerCase() + '|' + m.author.toLowerCase() + '|' + m.sourceUrl;
      if (seen.has(k)) {
        continue;
      }
      seen.add(k);
      out.push(m);
    }
    return out;
  }

  // MARK: - 列表解析

  static parseBooks(rule: SearchRule, html: string, url: string, json: JVal, vars: Map<string, string>, source: BookSource): BookMeta[] {
    const doc = HTMLParser.parse(html);
    const ctx = new EvalContext(url, vars);
    ctx.json = json;
    ctx.document = doc;
    const items = RuleEngine.evalList(rule.bookList, ctx);
    const out: BookMeta[] = [];
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      const title = RuleEngine.evalString(rule.name, it);
      if (title.length === 0) {
        continue;
      }
      const meta = newBookMeta();
      meta.title = title;
      meta.author = RuleEngine.evalString(rule.author, it);
      meta.kind = RuleEngine.evalString(rule.kind, it);
      meta.wordCount = RuleEngine.evalString(rule.wordCount, it);
      meta.lastChapter = RuleEngine.evalString(rule.lastChapter, it);
      meta.intro = RuleEngine.evalString(rule.intro, it);
      const cover = RuleEngine.evalString(rule.coverUrl, it);
      meta.cover = HttpUtil.resolve(cover, it.baseUrl);
      const bu = RuleEngine.evalString(rule.bookUrl, it);
      meta.bookUrl = HttpUtil.resolve(bu, it.baseUrl);
      meta.sourceUrl = source.url;
      meta.sourceName = source.name;
      out.push(meta);
    }
    return out;
  }

  // MARK: - 搜索

  private static async fetchSearchPage(source: BookSource, key: string, page: number, rawURL: string | null = null): Promise<SearchPage> {
    const raw = rawURL !== null ? rawURL : source.searchUrl;
    if (raw.trim().length === 0) {
      throw new SourceError('该源没有搜索地址');
    }
    const cs = SourceEngine.charsetOf(raw);
    const encKey = SourceEngine.encodeKey(key, cs);
    const urlVars = new Map<string, string>();
    urlVars.set('key', encKey);
    urlVars.set('searchKey', encKey);
    urlVars.set('page', String(page));
    urlVars.set('searchPage', String(page));
    const rawVars = new Map<string, string>();
    rawVars.set('key', key);
    rawVars.set('searchKey', key);
    rawVars.set('page', String(page));
    rawVars.set('searchPage', String(page));
    const a = URLAnalyzer.analyze(raw, source, urlVars, rawVars);
    if (a === null) {
      throw new SourceError('搜索地址无效');
    }
    const res = await Http.text(a.url, a.headers, a.method, a.body, 12, a.charset);
    const sp = new SearchPage();
    sp.html = res.text;
    sp.url = res.url;
    sp.json = SourceEngine.parseJSONIfAny(res.text);
    return sp;
  }

  static async search(source: BookSource, key: string, page: number = 1): Promise<BookMeta[]> {
    const k = key.trim();
    if (k.length === 0) {
      return [];
    }
    if (source.searchUrl.trim().length === 0) {
      throw new SourceError('该源没有搜索地址');
    }
    const sp = await SourceEngine.fetchSearchPage(source, k, page, null);
    const vars = new Map<string, string>();
    vars.set('searchKey', k);
    vars.set('key', k);
    vars.set('page', String(page));
    vars.set('searchPage', String(page));
    let list = SourceEngine.parseBooks(source.ruleSearch, sp.html, sp.url, sp.json, vars, source);
    const ck = source.ruleSearch.checkKeyWord.trim();
    if (ck.length > 0 && list.length > 0) {
      const filtered: BookMeta[] = [];
      const ckLow = ck.toLowerCase();
      const kLow = k.toLowerCase();
      for (let i = 0; i < list.length; i++) {
        const hay = (list[i].title + ' ' + list[i].author).toLowerCase();
        if (hay.indexOf(ckLow) >= 0 || hay.indexOf(kLow) >= 0) {
          filtered.push(list[i]);
        }
      }
      if (filtered.length > 0) {
        list = filtered;
      }
    }
    return SourceEngine.dedupe(list);
  }

  static async searchAll(sources: BookSource[], key: string): Promise<SearchAllResult> {
    const res = new SearchAllResult();
    const k = key.trim();
    if (k.length === 0) {
      return res;
    }
    const list: BookSource[] = [];
    for (let i = 0; i < sources.length; i++) {
      const s = sources[i];
      if (s.enabled && s.searchUrl.trim().length > 0) {
        list.push(s);
      }
    }
    if (list.length === 0) {
      return res;
    }
    const outs = await mapLimit<BookSource, BookMeta[] | null>(list, 4, async (s: BookSource): Promise<BookMeta[] | null> => {
      return await withTimeout<BookMeta[]>(14000, SourceEngine.search(s, k));
    });
    const all: BookMeta[] = [];
    let failed = 0;
    for (let i = 0; i < outs.length; i++) {
      const o = outs[i];
      if (o === null) {
        failed += 1;
      } else {
        for (let k2 = 0; k2 < o.length; k2++) {
          all.push(o[k2]);
        }
      }
    }
    res.results = SourceEngine.dedupe(all);
    res.failed = failed;
    return res;
  }

  // MARK: - 发现页（书城）

  static exploreChannels(s: BookSource): Channel[] {
    const out: Channel[] = [];
    const raw = s.exploreUrl.trim();
    if (raw.length === 0) {
      if (s.searchUrl.length > 0) {
        let k = s.ruleExplore.checkKeyWord;
        if (k.length === 0) {
          k = s.ruleSearch.checkKeyWord.length === 0 ? '我的' : s.ruleSearch.checkKeyWord;
        }
        out.push(new Channel('热门', '__search__:' + k));
      }
      return out;
    }
    if (raw.startsWith('[')) {
      const parsed = parseJson(raw);
      if (parsed !== undefined && parsed !== null && Array.isArray(parsed)) {
        const arr = parsed as Object[];
        for (let i = 0; i < arr.length; i++) {
          const item = arr[i];
          if (item === null || typeof item !== 'object' || Array.isArray(item)) {
            continue;
          }
          const d = item as Record<string, Object>;
          const title = d['title'] === undefined ? '' : String(d['title']);
          const name = d['name'] === undefined ? '' : String(d['name']);
          const n = title.length > 0 ? title : name;
          const u = d['url'] === undefined ? '' : String(d['url']);
          if (u.length > 0) {
            out.push(new Channel(n.length > 0 ? n : '栏目', u));
          }
        }
      }
      return out;
    }
    const lines = raw.split('\n');
    for (let li = 0; li < lines.length; li++) {
      const t = lines[li].trim();
      if (t.length === 0) {
        continue;
      }
      const idx = t.indexOf('::');
      if (idx >= 0) {
        const n = t.substring(0, idx).trim();
        const u = t.substring(idx + 2).trim();
        if (u.length > 0) {
          out.push(new Channel(n.length > 0 ? n : '栏目', u));
        }
      } else {
        const comma = t.indexOf(',');
        if (comma > 0 && (t.indexOf('://') < 0 || !t.startsWith('http'))) {
          const n = t.substring(0, comma).trim();
          const u = t.substring(comma + 1).trim();
          if (n.length > 0 && (u.startsWith('/') || u.startsWith('http'))) {
            out.push(new Channel(n, u));
          }
        }
      }
    }
    if (out.length === 0 && s.searchUrl.length > 0) {
      out.push(new Channel('热门', '__search__:我的'));
    }
    return out;
  }

  static async explore(source: BookSource, channel: Channel, page: number): Promise<BookMeta[]> {
    if (channel.url.startsWith('__search__:')) {
      const k = channel.url.substring('__search__:'.length);
      const rule = source.ruleExplore.bookList.length === 0 ? source.ruleSearch : source.ruleExplore;
      const sp = await SourceEngine.fetchSearchPage(source, k, page, null);
      const vars = new Map<string, string>();
      vars.set('searchKey', k);
      vars.set('key', k);
      vars.set('page', String(page));
      vars.set('searchPage', String(page));
      return SourceEngine.dedupe(SourceEngine.parseBooks(rule, sp.html, sp.url, sp.json, vars, source));
    }
    const rawVars = new Map<string, string>();
    rawVars.set('page', String(page));
    rawVars.set('searchPage', String(page));
    rawVars.set('searchKey', source.ruleExplore.checkKeyWord);
    rawVars.set('key', source.ruleExplore.checkKeyWord);
    const urlVars = new Map<string, string>();
    urlVars.set('page', String(page));
    urlVars.set('searchPage', String(page));
    urlVars.set('searchKey', HttpUtil.encode(source.ruleExplore.checkKeyWord));
    urlVars.set('key', HttpUtil.encode(source.ruleExplore.checkKeyWord));
    const a = URLAnalyzer.analyze(channel.url, source, urlVars, rawVars);
    if (a === null) {
      throw new SourceError('栏目地址无效');
    }
    const res = await Http.text(a.url, a.headers, a.method, a.body, 12, a.charset);
    const rule = source.ruleExplore.bookList.length === 0 ? source.ruleSearch : source.ruleExplore;
    const list = SourceEngine.parseBooks(rule, res.text, res.url, SourceEngine.parseJSONIfAny(res.text), rawVars, source);
    return SourceEngine.dedupe(list);
  }

  // MARK: - 详情 / 目录 / 正文

  static async bookInfo(source: BookSource, bookUrl: string): Promise<BookMeta | null> {
    const headers = HttpUtil.parseHeaders(source.header);
    let res: TextRes;
    try {
      res = await Http.text(bookUrl, headers, 'GET', null, 15, '');
    } catch (e) {
      return null;
    }
    const doc = HTMLParser.parse(res.text);
    const vars = new Map<string, string>();
    vars.set('bookUrl', res.url);
    const ctx = new EvalContext(res.url, vars);
    ctx.document = doc;
    const info = source.ruleBookInfo;
    const meta = newBookMeta();
    meta.bookUrl = res.url;
    meta.sourceUrl = source.url;
    meta.sourceName = source.name;
    meta.title = RuleEngine.evalString(info.name, ctx);
    meta.author = RuleEngine.evalString(info.author, ctx);
    meta.kind = RuleEngine.evalString(info.kind, ctx);
    meta.wordCount = RuleEngine.evalString(info.wordCount, ctx);
    meta.lastChapter = RuleEngine.evalString(info.lastChapter, ctx);
    meta.intro = RuleEngine.evalString(info.intro, ctx);
    const cover = RuleEngine.evalString(info.coverUrl, ctx);
    meta.cover = HttpUtil.resolve(cover, res.url);
    if (meta.title.length === 0 && meta.author.length === 0 && meta.intro.length === 0) {
      return null;
    }
    return meta;
  }

  static parseToc(source: BookSource, html: string, url: string, bookUrl: string): Chapter[] {
    const doc = HTMLParser.parse(html);
    const vars = new Map<string, string>();
    vars.set('bookUrl', bookUrl);
    const ctx = new EvalContext(url, vars);
    ctx.document = doc;
    const items = RuleEngine.evalList(source.ruleToc.chapterList, ctx);
    const out: Chapter[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      const name = RuleEngine.evalString(source.ruleToc.chapterName, it);
      const u = RuleEngine.evalString(source.ruleToc.chapterUrl, it);
      if (name.length === 0 && u.length === 0) {
        continue;
      }
      const full = HttpUtil.resolve(u, it.baseUrl);
      const key = name + '|' + full;
      if (seen.has(key)) {
        continue;
      }
      seen.add(key);
      const ch: Chapter = {
        index: out.length,
        title: name.length === 0 ? '第 ' + (out.length + 1) + ' 章' : name,
        url: full
      };
      out.push(ch);
    }
    return out;
  }

  static async toc(source: BookSource, bookUrl: string): Promise<TocResult> {
    const headers = HttpUtil.parseHeaders(source.header);
    let finalTocUrl = '';
    let detailHTML = '';
    let detailURL = bookUrl;
    const info = source.ruleBookInfo;
    const cl = source.ruleToc.chapterList.trim();

    // 1) 目录与详情同页，或需要从详情页取目录地址
    let detailRes: TextRes | null = null;
    try {
      detailRes = await Http.text(bookUrl, headers, 'GET', null, 15, '');
    } catch (e) {
      detailRes = null;
    }
    if (detailRes !== null) {
      detailHTML = detailRes.text;
      detailURL = detailRes.url;
      const doc = HTMLParser.parse(detailRes.text);
      const vars = new Map<string, string>();
      vars.set('bookUrl', detailRes.url);
      const ctx = new EvalContext(detailRes.url, vars);
      ctx.document = doc;
      if (info.tocUrl.trim().length > 0) {
        const tu = RuleEngine.evalString(info.tocUrl, ctx, false).trim();
        const tuLow = tu.toLowerCase();
        if (tuLow.startsWith('http') || tu.startsWith('/')) {
          finalTocUrl = HttpUtil.resolve(tu, detailRes.url);
        }
      }
      if (finalTocUrl.length === 0) {
        const chapters = SourceEngine.parseToc(source, detailRes.text, detailRes.url, bookUrl);
        if (chapters.length > 0) {
          const r = new TocResult();
          r.chapters = chapters;
          r.tocUrl = detailRes.url;
          return r;
        }
        // chapterList 直接写成了目录地址
        const clLow = cl.toLowerCase();
        if (cl.length > 0 && cl.indexOf('@') < 0 && cl.indexOf(' ') < 0 && (clLow.startsWith('http') || cl.startsWith('/'))) {
          finalTocUrl = HttpUtil.resolve(cl, detailRes.url);
        }
      }
    }
    if (finalTocUrl.length === 0) {
      finalTocUrl = bookUrl;
    }

    // 2) 拉目录页
    let res: TextRes | null = null;
    try {
      res = await Http.text(finalTocUrl, headers, 'GET', null, 15, '');
    } catch (e) {
      res = null;
    }
    if (res === null) {
      throw new SourceError('目录加载失败：网络请求失败');
    }
    let chapters = SourceEngine.parseToc(source, res.text, res.url, bookUrl);
    if (chapters.length === 0 && finalTocUrl !== detailURL && detailHTML.length > 0) {
      const c2 = SourceEngine.parseToc(source, detailHTML, detailURL, bookUrl);
      if (c2.length > 0) {
        chapters = c2;
      }
    }
    if (chapters.length === 0) {
      throw new SourceError('目录为空：书源规则不兼容（可能含 JS 规则）或站点已改版');
    }
    const r = new TocResult();
    r.chapters = chapters;
    r.tocUrl = res.url.length === 0 ? finalTocUrl : res.url;
    return r;
  }

  static polishContent(raw: string): string {
    const text = HTMLParser.cleanText(raw);
    const junk: string[] = ['请记住本书', '请记住本站', '最新章节', '手机版阅读网址', '笔趣阁', '本章未完', '点击下一页继续阅读', '加入书签', '投推荐票'];
    const lines = text.split('\n');
    const kept: string[] = [];
    for (let i = 0; i < lines.length; i++) {
      const t = lines[i].trim();
      if (t.length === 0) {
        continue;
      }
      if (t.length <= 28) {
        let hit = false;
        for (let j = 0; j < junk.length; j++) {
          if (t.indexOf(junk[j]) >= 0) {
            hit = true;
            break;
          }
        }
        if (hit) {
          continue;
        }
      }
      kept.push(t);
    }
    return kept.join('\n');
  }

  static async content(source: BookSource, chapter: Chapter, bookUrl: string): Promise<string> {
    const url = chapter.url;
    if (url.length === 0) {
      throw new SourceError('章节地址为空');
    }
    const headers = HttpUtil.parseHeaders(source.header);
    let res: TextRes;
    try {
      res = await Http.text(url, headers, 'GET', null, 15, '');
    } catch (e) {
      throw new SourceError('正文加载失败：' + (e instanceof Error ? e.message : String(e)));
    }
    const doc = HTMLParser.parse(res.text);
    const vars = new Map<string, string>();
    vars.set('bookUrl', bookUrl);
    vars.set('chapterUrl', url);
    vars.set('title', chapter.title);
    const ctx = new EvalContext(res.url, vars);
    ctx.document = doc;
    let text = RuleEngine.evalString(source.ruleContent.content, ctx);
    if (text.length === 0) {
      throw new SourceError('正文为空：书源规则不兼容（可能含 JS 规则）或站点已改版');
    }
    // 正文分页：只追一页
    const nextRule = source.ruleContent.nextContentUrl.trim();
    if (nextRule.length > 0) {
      const nextRaw = RuleEngine.evalString(nextRule, ctx).trim();
      const nextURL = HttpUtil.resolve(nextRaw, res.url);
      if (nextURL.length > 0 && nextURL !== res.url) {
        try {
          const r2 = await Http.text(nextURL, headers, 'GET', null, 15, '');
          const doc2 = HTMLParser.parse(r2.text);
          const ctx2 = new EvalContext(r2.url, vars);
          ctx2.document = doc2;
          const more = RuleEngine.evalString(source.ruleContent.content, ctx2);
          if (more.length > 0) {
            text += '\n' + more;
          }
        } catch (e) {
          // 忽略分页失败
        }
      }
    }
    // 源自定义替换规则（Legado：##正则##替换，批量用 ### 分隔）
    const rr = source.ruleContent.replaceRegex.trim();
    if (rr.length > 0) {
      let rest = rr;
      if (rest.startsWith('##')) {
        rest = rest.substring(2);
      }
      const parts = rest.split('###');
      for (let i = 0; i < parts.length; i++) {
        const part = parts[i];
        if (part.length === 0) {
          continue;
        }
        const segs = part.split('##');
        if (segs.length > 0 && segs[0].length > 0) {
          const rep = segs.length > 1 ? segs[1] : '';
          text = regexReplace(text, segs[0], rep);
        }
      }
    }
    return SourceEngine.polishContent(text);
  }

  // MARK: - 深度检测

  static async deepCheck(s: BookSource): Promise<CheckResult> {
    const res = new CheckResult();
    let picked: BookMeta | null = null;
    const channels = SourceEngine.exploreChannels(s);
    const hasExplore = s.enabledExplore && s.exploreUrl.trim().length > 0;
    if (hasExplore && channels.length > 0) {
      const list = await withTimeout<BookMeta[]>(14000, SourceEngine.explore(s, channels[0], 1));
      if (list !== null && list.length > 0) {
        picked = list[0];
      }
    }
    if (picked === null && s.searchUrl.trim().length > 0) {
      const key = s.ruleSearch.checkKeyWord.length === 0 ? '我的' : s.ruleSearch.checkKeyWord;
      const list = await withTimeout<BookMeta[]>(14000, SourceEngine.search(s, key));
      if (list !== null && list.length > 0) {
        picked = list[0];
      }
    }
    if (picked === null) {
      res.ok = false;
      res.msg = '搜索/发现页没有结果';
      return res;
    }
    const book = picked;
    let tocRes: TocResult | null = null;
    try {
      tocRes = await withTimeout<TocResult>(16000, SourceEngine.toc(s, book.bookUrl));
    } catch (e) {
      tocRes = null;
    }
    if (tocRes === null || tocRes.chapters.length === 0) {
      res.ok = false;
      res.msg = tocRes === null ? '目录加载失败或超时' : '目录为空';
      return res;
    }
    const firstChapter = tocRes.chapters[0];
    let body = await withTimeout<string>(16000, SourceEngine.content(s, firstChapter, book.bookUrl));
    if (body === null || body.length < 20) {
      res.ok = false;
      res.msg = '正文加载失败或为空';
      return res;
    }
    res.ok = true;
    res.msg = '正常 · 目录 ' + tocRes.chapters.length + ' 章';
    return res;
  }
}
