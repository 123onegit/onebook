// 鸿蒙核心逻辑回归测试（Node 侧运行，检验与 iOS / 桌面端一致的解析与书源行为）

import { clampValue, formatWordCount, mapLimit, regexFirst, regexReplace, splitTTS, withTimeout, regexReplace as rr } from './common/Util';
import { anyStr, anyStrOrArray, jGet, parseJson } from './common/Json';
import { HttpUtil } from './net/HttpUtil';
import { Http } from './net/Http';
import { HTMLParser } from './engine/Html';
import { CSS } from './engine/Css';
import { EvalContext, JsonPath, RuleEngine, URLAnalyzer } from './engine/RuleEngine';
import { SourceEngine } from './engine/SourceEngine';
import { BookMeta, BookSource, Chapter, parseBookSource } from './model/Models';
import { Store } from './model/Store';
import { TTSVoices } from './tts/TtsVoices';
import { signHeaders, TTS_APP_SECRET, utf8Bytes, toHex } from './tts/TtsAuth';

let passed = 0;
const failures: string[] = [];

function check(name: string, cond: boolean, extra?: Object) {
  if (cond) {
    passed++;
  } else {
    failures.push(name + (extra === undefined ? '' : '  -> ' + JSON.stringify(extra)));
    console.log('  FAIL ' + name + (extra === undefined ? '' : '  -> ' + JSON.stringify(extra)));
  }
}

function eq(name: string, actual: Object | null | undefined, expected: Object | null | undefined) {
  check(name, actual === expected, { actual: actual, expected: expected });
}

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void) => {
    setTimeout(resolve, ms);
  });
}

function bytesToArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  return bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength) as ArrayBuffer;
}

function textToArrayBuffer(s: string): ArrayBuffer {
  return bytesToArrayBuffer(new TextEncoder().encode(s));
}

// MARK: - 测试数据

const SEARCH_HTML = `<!DOCTYPE html><html><head><title>搜索 斗破</title></head><body>
<div class="result">
  <div class="item">
    <a class="cover" href="/book/1"><img src="/img/1.jpg"></a>
    <h3 class="title"><a href="/book/1">斗破苍穹</a></h3>
    <p class="author">天蚕土豆</p>
    <p class="kind">玄幻,热血</p>
    <p class="last">第 1648 章 大结局</p>
    <p class="intro">这里是&amp;简介 &lt;测试&gt;</p>
  </div>
  <div class="item">
    <a class="cover" href="/book/2"><img src="/img/2.jpg"></a>
    <h3 class="title"><a href="/book/2">武动乾坤</a></h3>
    <p class="author">天蚕土豆</p>
    <p class="kind">玄幻</p>
    <p class="last">第 1300 章</p>
    <p class="intro">简介二</p>
  </div>
</div></body></html>`;

const DETAIL_HTML = `<html><body><div id="info">
<h1>斗破苍穹</h1><span class="author">天蚕土豆</span><span class="kind">玄幻</span>
<span class="words">520万字</span><a class="last" href="/book/1">第 1648 章 大结局</a>
<div id="intro">三十年河东，三十年河西。</div>
<img class="pic" src="/img/1b.jpg">
<a class="toc-link" href="/book/1/toc">查看目录</a>
</div></body></html>`;

const TOC_HTML = `<html><body><ul id="list">
<li><a href="/read/1.html">第一章 陨落的天才</a></li>
<li><a href="/read/2.html">第二章 斗气大陆</a></li>
<li><a href="/read/3.html">第三章 客人</a></li>
</ul></body></html>`;

const CHAPTER_HTML = `<html><body><div id="content">&nbsp;&nbsp;正文第一段，斗之力，三段！<br><br>第二段&nbsp;正文内容继续。<script>var x=1;</script></div>
<div class="bottem"><a href="/read/2.html">下一章</a></div></body></html>`;

const LIST_HTML = `<html><body><div class="book"><a class="name" href="/book/1">斗破苍穹</a><span class="author">天蚕土豆</span></div>
<div class="book"><a class="name" href="/book/2">武动乾坤</a><span class="author">天蚕土豆</span></div></body></html>`;

const SOURCE_JSON: Object = {
  bookSourceUrl: 'https://mock.test',
  bookSourceName: '测试源',
  bookSourceGroup: '测试',
  enabled: true,
  enabledExplore: true,
  header: '{"X-Test":"1#comment","User-Agent":"MockUA"}',
  searchUrl: '/search?q={{key}}&p={{page}}',
  exploreUrl: '玄幻::/list/xuanhuan_{{page}}.html\n都市::/list/dushi_{{page}}.html',
  ruleSearch: {
    bookList: 'class.item',
    name: 'tag.h3@tag.a@text',
    author: 'class.author@text',
    kind: 'class.kind@text',
    lastChapter: 'class.last@text',
    intro: 'class.intro@text',
    coverUrl: 'class.cover@tag.img@src',
    bookUrl: 'tag.h3@tag.a@href'
  },
  ruleExplore: {
    bookList: 'class.book',
    name: 'class.name@text',
    author: 'class.author@text',
    bookUrl: 'class.name@href'
  },
  ruleBookInfo: {
    name: 'tag.h1@text',
    author: 'class.author@text',
    kind: 'class.kind@text',
    wordCount: 'class.words@text',
    lastChapter: 'class.last@text',
    intro: 'id.intro@text',
    coverUrl: 'class.pic@src',
    tocUrl: 'class.toc-link@href'
  },
  ruleToc: { chapterList: '#list li', chapterName: 'tag.a@text', chapterUrl: 'tag.a@href' },
  ruleContent: { content: 'id.content@text', replaceRegex: '##正文第一段##第一段' }
};

// "中文测试" 的 GBK 字节
const GBK_BYTES = new Uint8Array([0xD6, 0xD0, 0xCE, 0xC4, 0xB2, 0xE2, 0xCA, 0xD4]);

const requests: string[] = [];

function installMockFetch() {
  (globalThis as any).__mockFetch = async (url: string, opts: any) => {
    requests.push(url);
    const u = new URL(url);
    const ok = (body: string | ArrayBuffer, ct: string) => ({
      responseCode: 200,
      header: { 'Content-Type': ct },
      result: typeof body === 'string' ? textToArrayBuffer(body) : body
    });
    if (u.pathname === '/search') {
      return ok(SEARCH_HTML, 'text/html; charset=utf-8');
    }
    if (u.pathname.startsWith('/list/')) {
      return ok(LIST_HTML, 'text/html; charset=utf-8');
    }
    if (u.pathname === '/book/1/toc') {
      return ok(TOC_HTML, 'text/html; charset=utf-8');
    }
    if (u.pathname === '/book/1' || u.pathname === '/book/2') {
      return ok(DETAIL_HTML, 'text/html; charset=utf-8');
    }
    if (u.pathname.startsWith('/read/')) {
      return ok(CHAPTER_HTML, 'text/html; charset=utf-8');
    }
    if (u.pathname === '/gbk') {
      return ok(bytesToArrayBuffer(GBK_BYTES), 'text/html; charset=gbk');
    }
    if (u.pathname === '/gbk-nohint') {
      return ok(bytesToArrayBuffer(GBK_BYTES), 'text/html');
    }
    if (u.pathname === '/source.json') {
      return ok(JSON.stringify([SOURCE_JSON]), 'application/json');
    }
    if (u.pathname === '/update.json') {
      return ok('{"latest":"0.3.5","releasedAt":"2026-01-01","notes":["a","b"]}', 'application/json');
    }
    return { responseCode: 404, header: {}, result: textToArrayBuffer('') };
  };
}

// MARK: - 各模块测试

function testUtil() {
  eq('regexFirst', regexFirst('abc123def', '(\\d+)'), '123');
  eq('regexReplace', regexReplace('a1b2', '\\d', 'x'), 'axbx');
  eq('regexReplace group', rr('第12章', '第(\\d+)章', '[$1]'), '[12]');
  eq('clamp', clampValue(5, 0, 3), 3);
  eq('formatWordCount 1', formatWordCount('52000'), '5.2 万字');
  eq('formatWordCount 2', formatWordCount('520万字'), '520万字');
  eq('formatWordCount 3', formatWordCount('800'), '800 字');
  const chunks = splitTTS('第一句。第二句！\n第三句');
  eq('splitTTS len', chunks.length, 3);
  eq('splitTTS 0', chunks[0], '第一句。');
  eq('splitTTS 2', chunks[2], '第三句');
}

async function testAsyncUtil() {
  const r = await mapLimit<number, number>([1, 2, 3, 4, 5], 2, async (x: number): Promise<number> => {
    await sleep(5);
    return x * 2;
  });
  eq('mapLimit', JSON.stringify(r), '[2,4,6,8,10]');
  const late = await withTimeout<string>(40, new Promise<string>((resolve: (v: string) => void) => {
    setTimeout(() => resolve('late'), 150);
  }));
  eq('withTimeout late', late, null);
  const fast = await withTimeout<string>(200, Promise.resolve('ok'));
  eq('withTimeout fast', fast, 'ok');
}

function testJson() {
  const v = parseJson('{"a":1,"b":null}');
  eq('jGet number', jGet(v, 'a'), 1);
  eq('jGet null', jGet(v, 'b'), null);
  eq('anyStr number', anyStr(1), '1');
  eq('anyStrOrArray', anyStrOrArray(['a', 'b']), 'a,b');
  eq('parseJson invalid', parseJson('not json'), undefined);
}

function testHtml() {
  const doc = HTMLParser.parse('<div id="a">Hello <b>World</b><br>Next</div>');
  const text = HTMLParser.cleanText(HTMLParser.innerText(doc));
  eq('innerText', text, 'Hello World\nNext');
  eq('entities', HTMLParser.decodeEntities('&nbsp;&amp;&lt;&#65;&#x42;&hellip;'), ' &<AB\u2026');
  const p = CSS.selectJSoup('#a b', [doc]);
  eq('outerHTML', HTMLParser.outerHTML(p[0]), '<b>World</b>');
  const c = HTMLParser.parse('<div><!-- comment --><span>ok</span></div>');
  eq('comment skip', HTMLParser.cleanText(HTMLParser.innerText(c)), 'ok');
  const s = HTMLParser.parse('<script>var a = "<b>";</script><p>t</p>');
  eq('script raw', HTMLParser.cleanText(HTMLParser.innerText(s)), 't');
  eq('cleanText', HTMLParser.cleanText('  a \r\n\r\n b\u3000c '), 'a\nb c');
  const withImg = HTMLParser.parse('<div><img src="x.png"><span>1</span><span>2</span></div>');
  eq('void img children', HTMLParser.allElements(withImg).length, 4);
  const unquoted = HTMLParser.parse('<a href=/book/9 class=btn>九</a>');
  eq('unquoted attr', CSS.selectJSoup('class.btn', [unquoted])[0].attr('href'), '/book/9');
  eq('attr entity', HTMLParser.parse('<a title="a&amp;b">x</a>').children[0].attr('title'), 'a&b');
}

function testCss() {
  const doc = HTMLParser.parse(SEARCH_HTML);
  eq('query descendant', CSS.query('.item .title', [doc]).length, 2);
  eq('query child', CSS.query('div.item > h3', [doc]).length, 2);
  eq('query attr', CSS.query('a[href^="/book"]', [doc]).length, 4);
  eq('query comma', CSS.query('p.author, p.kind', [doc]).length, 4);
  eq('jsoup class', CSS.selectJSoup('class.item', [doc]).length, 2);
  eq('jsoup class index', CSS.selectJSoup('class.item.1', [doc]).length, 1);
  const t = CSS.selectJSoup('class.item tag.h3 tag.a', [doc]);
  eq('jsoup chain', HTMLParser.innerText(t[0]).trim(), '斗破苍穹');
  eq('jsoup text.', CSS.selectJSoup('class.item text.武动乾坤', [doc]).length, 2);
  const toc = HTMLParser.parse(TOC_HTML);
  eq('jsoup id', CSS.selectJSoup('id.list tag.a', [toc]).length, 3);
  eq('jsoup children', CSS.selectJSoup('id.list children', [toc]).length, 3);
  eq('jsoup class neg index', CSS.selectJSoup('class.item.-1 tag.h3 tag.a', [doc])[0].attr('href'), '/book/2');
}

function testJsonPath() {
  const json = parseJson('{"a":{"b":[{"name":"x"},{"name":"y"}]},"c":[1,2,3,4]}');
  eq('jp basic', JSON.stringify(JsonPath.queryAll(json, '$.a.b[0].name')), '["x"]');
  eq('jp star', JSON.stringify(JsonPath.queryAll(json, '$.a.b[*].name')), '["x","y"]');
  eq('jp slice', JSON.stringify(JsonPath.queryAll(json, '$.c[1:3]')), '[2,3]');
  eq('jp deep', JSON.stringify(JsonPath.queryAll(json, '$..name')), '["x","y"]');
  eq('jp neg', JSON.stringify(JsonPath.queryAll(json, '$.c[-1]')), '[4]');
}

function testRuleEngine() {
  const doc = HTMLParser.parse(SEARCH_HTML);
  const ctx = new EvalContext('https://mock.test', new Map<string, string>());
  ctx.document = doc;
  eq('eval name', RuleEngine.evalString('class.item.0 tag.h3 tag.a@text', ctx), '斗破苍穹');
  eq('eval abs', RuleEngine.evalString('class.cover@tag.img@abs:src', ctx), 'https://mock.test/img/1.jpg');
  eq('eval intro', RuleEngine.evalString('class.item.0 class.intro@text', ctx), '这里是&简介 <测试>');
  eq('eval or', RuleEngine.evalString('class.item.0 class.author@text || id.none@text', ctx), '天蚕土豆');
  eq('eval and', RuleEngine.evalString('class.item.0 tag.h3@tag.a@text && class.item.0 class.author@text', ctx), '斗破苍穹\n天蚕土豆');
  eq('eval regex post', RuleEngine.evalString('class.item.0 class.intro@text##&##和', ctx), '这里是和简介 <测试>');
  eq('eval href attr', RuleEngine.evalString('class.item.0 tag.h3@tag.a@href', ctx), '/book/1');
  eq('eval js unsupported', RuleEngine.evalString('@js:result', ctx), '');
  const items = RuleEngine.evalList('class.item', ctx);
  eq('evalList len', items.length, 2);
  eq('evalList item name', RuleEngine.evalString('tag.h3@tag.a@text', items[0]), '斗破苍穹');
  const rev = RuleEngine.evalList('-class.item', ctx);
  eq('evalList reverse', RuleEngine.evalString('tag.h3@tag.a@text', rev[0]), '武动乾坤');

  const jctx = new EvalContext('', new Map<string, string>());
  jctx.json = parseJson('{"data":{"list":[{"title":"T1"},{"title":"T2"}]}}');
  eq('eval jsonpath', RuleEngine.evalString('$.data.list[*].title', jctx), 'T1\nT2');
  eq('eval jsonpath @text', RuleEngine.evalString('$.data.list[0].title@text', jctx), 'T1');
  eq('evalList jsonpath len', RuleEngine.evalList('$.data.list[*]', jctx).length, 2);
  eq('evalList json item', RuleEngine.evalString('$.title', RuleEngine.evalList('$.data.list[*]', jctx)[1]), 'T2');
}

function testUrlAnalyzer() {
  const src = parseBookSource(SOURCE_JSON) as BookSource;
  const urlVars = new Map<string, string>();
  urlVars.set('key', 'a%20b');
  urlVars.set('page', '1');
  const rawVars = new Map<string, string>();
  rawVars.set('key', 'a b');
  rawVars.set('page', '1');
  const a = URLAnalyzer.analyze('https://mock.test/search?q={{key}}&p={{page}}', src, urlVars, rawVars);
  eq('analyze url', a === null ? '' : a.url, 'https://mock.test/search?q=a%20b&p=1');
  eq('analyze method', a === null ? '' : a.method, 'GET');
  eq('analyze headers merged', a === null ? '' : a.headers.get('X-Test'), '1');
  eq('analyze UA override', a === null ? '' : a.headers.get('User-Agent'), 'MockUA');

  const rawVars2 = new Map<string, string>();
  rawVars2.set('key', '斗破');
  rawVars2.set('page', '2');
  const b = URLAnalyzer.analyze('/api/search,{"method":"POST","body":"k={{key}}&p={{page}}"}', src, new Map<string, string>(), rawVars2);
  eq('analyze post url', b === null ? '' : b.url, 'https://mock.test/api/search');
  eq('analyze post method', b === null ? '' : b.method, 'POST');
  eq('analyze post body', b === null || b.body === null ? '' : new TextDecoder().decode(b.body), 'k=斗破&p=2');
  eq('analyze post ct', b === null ? '' : b.headers.get('Content-Type'), 'application/x-www-form-urlencoded');
  eq('analyze bad', URLAnalyzer.analyze('/only-relative', src, new Map<string, string>(), new Map<string, string>()) === null, false);
  eq('analyze ftp null', URLAnalyzer.analyze('ftp://x/y', src, new Map<string, string>(), new Map<string, string>()) === null, true);
}

function testHttpUtil() {
  eq('encode', HttpUtil.encode('a b!'), 'a%20b%21');
  const base = 'https://a.test/x/y/z.html';
  eq('resolve ..', HttpUtil.resolve('../c.html', base), 'https://a.test/x/c.html');
  eq('resolve .', HttpUtil.resolve('./d', base), 'https://a.test/x/y/d');
  eq('resolve //', HttpUtil.resolve('//cdn.test/i.png', base), 'https://cdn.test/i.png');
  eq('resolve /', HttpUtil.resolve('/root', base), 'https://a.test/root');
  eq('resolve abs', HttpUtil.resolve('http://other/x', base), 'http://other/x');
  eq('resolve ?', HttpUtil.resolve('?page=2', base), 'https://a.test/x/y/z.html?page=2');
  eq('resolve #', HttpUtil.resolve('#top', base), 'https://a.test/x/y/z.html#top');
  eq('makeURL space', HttpUtil.makeURL(' http://a b '), 'http://a%20b');
  eq('makeURL rel', HttpUtil.makeURL('/rel'), null);
  const h = HttpUtil.parseHeaders('{"A":"1#c","B":" 2 "}');
  eq('parseHeaders A', h.get('A'), '1');
  eq('parseHeaders B', h.get('B'), '2');
}

async function testHttpGbk() {
  const t1 = await Http.text('https://mock.test/gbk', null, 'GET', null, 10, '');
  eq('gbk decode by header', t1.text, '中文测试');
  const t2 = await Http.text('https://mock.test/gbk-nohint', null, 'GET', null, 10, '');
  eq('gbk decode fallback', t2.text, '中文测试');
  const t3 = await Http.text('https://mock.test/gbk', null, 'GET', null, 10, 'gbk');
  eq('gbk decode hint', t3.text, '中文测试');
  let threw = false;
  try {
    await Http.text('https://mock.test/not-found', null, 'GET', null, 10, '');
  } catch (e) {
    threw = true;
  }
  eq('http 404 throws', threw, true);
}

async function testSourceEngine() {
  const src = parseBookSource(SOURCE_JSON) as BookSource;
  check('source parsed', src !== null);
  eq('source name', src.name, '测试源');
  eq('source group', src.group, '测试');
  eq('source enabledExplore', src.enabledExplore, true);
  eq('source enabled default', src.enabled, true);
  eq('source exploreUrl', src.exploreUrl.startsWith('玄幻::'), true);
  eq('source bad json', parseBookSource('hello') === null, true);
  eq('source non-source obj', parseBookSource({ foo: 1 }) === null, true);

  const list = await SourceEngine.search(src, '斗破');
  eq('search len', list.length, 2);
  const b0 = list[0];
  if (list.length === 2) {
    eq('search title', b0.title, '斗破苍穹');
    eq('search author', b0.author, '天蚕土豆');
    eq('search kind', b0.kind, '玄幻,热血');
    eq('search cover resolved', b0.cover, 'https://mock.test/img/1.jpg');
    eq('search bookUrl resolved', b0.bookUrl, 'https://mock.test/book/1');
    eq('search sourceName', b0.sourceName, '测试源');
    eq('search lastChapter', b0.lastChapter, '第 1648 章 大结局');
    eq('search intro', b0.intro, '这里是&简介 <测试>');
  }

  const chs = SourceEngine.exploreChannels(src);
  eq('channels len', chs.length, 2);
  eq('channel 0 name', chs[0].name, '玄幻');
  eq('channel 0 url', chs[0].url, '/list/xuanhuan_{{page}}.html');

  const ex = await SourceEngine.explore(src, chs[0], 1);
  eq('explore len', ex.length, 2);
  eq('explore title', ex[0].title, '斗破苍穹');
  eq('explore bookUrl', ex[0].bookUrl, 'https://mock.test/book/1');
  check('explore requested page url', requests.indexOf('https://mock.test/list/xuanhuan_1.html') >= 0);

  // 只有搜索地址、没有发现页 → 自动生成「热门」栏目
  const s2 = parseBookSource({
    bookSourceUrl: 'https://mock.test',
    bookSourceName: '仅搜索源',
    searchUrl: '/search?q={{key}}&p={{page}}',
    ruleSearch: { bookList: 'class.item', name: 'tag.h3@tag.a@text', author: 'class.author@text', bookUrl: 'tag.h3@tag.a@href' }
  }) as BookSource;
  const chs2 = SourceEngine.exploreChannels(s2);
  eq('channels fallback len', chs2.length, 1);
  eq('channels fallback name', chs2[0].name, '热门');
  eq('channels fallback url', chs2[0].url, '__search__:我的');
  const ex2 = await SourceEngine.explore(s2, chs2[0], 1);
  eq('explore via search', ex2.length, 2);

  // exploreUrl 为 JSON 数组格式
  const s3 = parseBookSource({
    bookSourceUrl: 'https://mock.test',
    bookSourceName: 'JSON 栏目源',
    exploreUrl: '[{"title":"排行","url":"/list/paihang_{{page}}.html"},{"name":"完本","url":"/list/wanben_{{page}}.html"}]'
  }) as BookSource;
  const chs3 = SourceEngine.exploreChannels(s3);
  eq('channels json len', chs3.length, 2);
  eq('channels json name', chs3[0].name, '排行');
  eq('channels json fallback name', chs3[1].name, '完本');

  const info = await SourceEngine.bookInfo(src, 'https://mock.test/book/1');
  if (info === null) {
    check('bookInfo not null', false);
  } else {
    eq('info title', info.title, '斗破苍穹');
    eq('info author', info.author, '天蚕土豆');
    eq('info kind', info.kind, '玄幻');
    eq('info wordCount', info.wordCount, '520万字');
    eq('info lastChapter', info.lastChapter, '第 1648 章 大结局');
    eq('info intro', info.intro, '三十年河东，三十年河西。');
    eq('info cover', info.cover, 'https://mock.test/img/1b.jpg');
  }

  const toc = await SourceEngine.toc(src, 'https://mock.test/book/1');
  eq('toc len', toc.chapters.length, 3);
  eq('toc title 0', toc.chapters[0].title, '第一章 陨落的天才');
  eq('toc url 0', toc.chapters[0].url, 'https://mock.test/read/1.html');
  eq('toc url 2', toc.chapters[2].url, 'https://mock.test/read/3.html');
  eq('toc url', toc.tocUrl, 'https://mock.test/book/1/toc');
  eq('toc index', toc.chapters[1].index, 1);

  const text = await SourceEngine.content(src, toc.chapters[0], 'https://mock.test/book/1');
  eq('content text', text, '第一段，斗之力，三段！\n第二段 正文内容继续。');

  let emptyErr = '';
  try {
    const bad: Chapter = { index: 0, title: 'x', url: '' };
    await SourceEngine.content(src, bad, '');
  } catch (e) {
    emptyErr = (e as Error).message;
  }
  eq('content empty url error', emptyErr, '章节地址为空');

  const chk = await SourceEngine.deepCheck(src);
  eq('deepCheck ok', chk.ok, true);
  eq('deepCheck msg', chk.msg, '正常 · 目录 3 章');

  const all = await SourceEngine.searchAll([src, s2], '斗破');
  eq('searchAll results', all.results.length, 2);
  eq('searchAll failed', all.failed, 0);

  const none = await SourceEngine.searchAll([src], '   ');
  eq('searchAll empty key', none.results.length, 0);
}

async function testStore() {
  const mem: Record<string, Object> = {};
  (globalThis as any).AppStorage = {
    setOrCreate: (k: string, v: Object) => {
      mem[k] = v;
    },
    get: (k: string) => mem[k]
  };
  const store = Store.get();
  store.init('/data');
  eq('store empty books', store.books.length, 0);
  eq('store default engine', store.settings.ttsEngine, 'edge');

  const m1 = await store.importSources(JSON.stringify([SOURCE_JSON]), '', '');
  check('importSources added msg', m1.indexOf('已添加 1 个书源') === 0, m1);
  eq('store sources len', store.sources.length, 1);
  eq('store source checking', store.sources[0].health, 'checking');
  await sleep(1500);
  eq('store source health after check', store.sources[0].health, 'ok');
  eq('store source health msg', store.sources[0].healthMsg, '正常 · 目录 3 章');

  const m2 = await store.importSources(JSON.stringify([SOURCE_JSON]), '重命名', '备注');
  check('importSources updated msg', m2.indexOf('已更新 1 个书源') === 0, m2);
  eq('store rename', store.sources[0].name, '重命名');
  eq('store note', store.sources[0].comment, '备注');
  eq('store still one source', store.sources.length, 1);

  const m3 = await store.importSources('not-a-url', '', '');
  eq('importSources bad url', m3, '书源地址需以 http(s):// 开头，或直接粘贴书源 JSON');
  const m4 = await store.importSources('{bad json', '', '');
  eq('importSources bad json', m4, '书源内容不是有效的 JSON');
  const m5 = await store.importSources('https://mock.test/source.json', '', '');
  check('importSources download', m5.indexOf('书源') >= 0, m5);

  // 书架
  const src = store.sources[0];
  const meta: BookMeta = {
    title: '斗破苍穹', author: '天蚕土豆', cover: 'https://mock.test/img/1.jpg', intro: '简介',
    kind: '玄幻', wordCount: '520万字', lastChapter: '第 1648 章', bookUrl: 'https://mock.test/book/1',
    sourceUrl: src.url, sourceName: src.name
  };
  const chs: Chapter[] = [{ index: 0, title: '第一章', url: 'https://mock.test/read/1.html' }];
  const b = store.addToShelf(meta, chs, 'https://mock.test/book/1/toc');
  eq('shelf len', store.books.length, 1);
  eq('shelf id', b.id, 'https://mock.test|https://mock.test/book/1');
  eq('shelf chapters', b.chapters.length, 1);
  const b2 = store.addToShelf(meta);
  eq('shelf dedupe', store.books.length, 1);
  eq('shelf keeps chapters', b2.chapters.length, 1);
  store.updateProgress(b.id, 0, 120);
  eq('progress charOffset', store.book(b.id) === null ? -1 : (store.book(b.id) as any).charOffset, 120);
  store.cacheSet(store.storeKey(src.url, '玄幻|/list/xuanhuan_{{page}}.html'), [meta]);
  const cached = store.cacheGet(store.storeKey(src.url, '玄幻|/list/xuanhuan_{{page}}.html'));
  eq('cache books', cached === null ? 0 : cached.books.length, 1);

  const json = store.makeBackupJSON();
  check('backup has books', json.indexOf('斗破苍穹') >= 0);
  eq('import own backup', store.importBackupText(json), '已恢复：新增 0 本书、0 个书源（设置未覆盖）');
  eq('import bad backup', store.importBackupText('{}'), '备份文件格式不正确');

  const upd = await store.checkUpdate();
  eq('checkUpdate latest', upd === null ? '' : upd.latest, '0.3.5');
  eq('checkUpdate notes', upd === null || upd.notes === undefined ? 0 : upd.notes.length, 2);

  store.showToast('hello');
  eq('toast set', mem['toastMsg'], 'hello');

  // 清理失效 / 开关
  store.setSourceEnabled(src.url, false);
  eq('source disabled', store.sources[0].enabled, false);
  store.setHealth(src.url, false, '坏了');
  eq('cleanFailed', store.cleanFailedSources(), 1);
  eq('sources empty after clean', store.sources.length, 0);
}

async function testAuthAndVoices() {
  const headers = await signHeaders('GET', '/tts?voice=a&text=b', new Uint8Array(0));
  eq('auth app', headers.get('X-OB-App'), 'onebook');
  const ts = headers.get('X-OB-Ts') ?? '';
  const nonce = headers.get('X-OB-Nonce') ?? '';
  const sign = headers.get('X-OB-Sign') ?? '';
  check('auth ts numeric', /^\d{10}$/.test(ts), { ts: ts });
  check('auth nonce 32 hex', /^[0-9a-f]{32}$/.test(nonce), { nonce: nonce });
  check('auth sign 64 hex', /^[0-9a-f]{64}$/.test(sign), { sign: sign });
  // 独立验签
  const emptyDigest = await crypto.subtle.digest('SHA-256', new Uint8Array(0) as any);
  const bodyHash = toHex(new Uint8Array(emptyDigest));
  const canonical = ['GET', '/tts?voice=a&text=b', 'onebook', ts, nonce, bodyHash].join('\n');
  const k = await crypto.subtle.importKey('raw', utf8Bytes(TTS_APP_SECRET) as any, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', k, utf8Bytes(canonical) as any);
  eq('auth sign verifies', sign, toHex(new Uint8Array(sig)));

  const headers2 = await signHeaders('GET', '/tts?voice=a&text=b', new Uint8Array(0));
  check('auth nonce random', headers2.get('X-OB-Nonce') !== nonce);

  eq('voices edge', TTSVoices.voices('edge').length, 24);
  eq('voices sibichi', TTSVoices.voices('sibichi').length, 68);
  eq('voices mili empty (P0)', TTSVoices.voices('mili').length, 0);
  const v = TTSVoices.voice('edge', '晓晓 温柔');
  eq('voice pick', v === null ? '' : v.id, 'zh-CN-XiaoxiaoNeural');
  const v2 = TTSVoices.voice('edge', '不存在');
  eq('voice fallback default', v2 === null ? '' : v2.name, '晓晓 温柔');
  eq('voice sibichi', TTSVoices.voice('sibichi', '麻豆 温柔') === null ? '' : (TTSVoices.voice('sibichi', '麻豆 温柔') as any).id, 'madoufp_wenrou');
  eq('engineName', TTSVoices.engineName('sibichi'), '思必驰 AI 朗读');
}

export async function runTests() {
  installMockFetch();
  testUtil();
  await testAsyncUtil();
  testJson();
  testHtml();
  testCss();
  testJsonPath();
  testRuleEngine();
  testUrlAnalyzer();
  testHttpUtil();
  await testHttpGbk();
  await testSourceEngine();
  await testStore();
  await testAuthAndVoices();

  console.log('');
  console.log('passed: ' + passed + ', failed: ' + failures.length);
  if (failures.length > 0) {
    console.log('failures:');
    for (const f of failures) {
      console.log('  - ' + f);
    }
    throw new Error('tests failed: ' + failures.length);
  }
}
