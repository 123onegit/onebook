'use strict';
/** 核心逻辑离线自测（不依赖 Electron）：node test/run-tests.js */
const assert = require('assert');
const http = require('http');
const fs = require('fs');
const os = require('os');
const path = require('path');
const AdmZip = require('adm-zip');

const textutil = require('../src/main/textutil');
const epub = require('../src/main/epub');
const { RuleEngine } = require('../src/main/rule-engine');
const sourcesMod = require('../src/main/sources');
const importer = require('../src/main/importer');
const { Store } = require('../src/main/store');
const { PluginManager } = require('../src/main/plugins');
const backup = require('../src/main/backup');
const { downloadBook } = require('../src/main/downloader');

let passed = 0; let failed = 0;
async function test(name, fn) {
  try { await fn(); passed++; console.log('  ok  ' + name); }
  catch (e) { failed++; console.error('FAIL  ' + name + '\n      ' + (e && e.stack ? e.stack.split('\n').slice(0, 3).join('\n      ') : e)); }
}

// ---------------- mock 书源站点（独立子进程，供同步 java.ajax 访问） ----------------
const { spawn } = require('child_process');
let serverProc = null;
let base = '';
function startMockServer() {
  return new Promise((resolve, reject) => {
    serverProc = spawn(process.execPath, [path.join(__dirname, 'mock-server.js')], { stdio: ['ignore', 'pipe', 'inherit'] });
    let buf = '';
    serverProc.stdout.on('data', (c) => {
      buf += c.toString();
      const m = /PORT=(\d+)/.exec(buf);
      if (m) { base = 'http://127.0.0.1:' + m[1]; resolve(base); }
    });
    serverProc.on('error', reject);
  });
}
const SEARCH_HTML = '<div class="book-list"><div class="book-item"><a class="name" href="/book/1">星海拾遗</a><span class="author">林间</span></div></div>';
const API_JSON = JSON.stringify({ code: 0, data: { list: [{ name: '接口之书', author: '甲' }, { name: '数据之书', author: '乙' }] } });

function mockSource(base) {
  return sourcesMod.parseBookSource({
    bookSourceUrl: base + '/', bookSourceName: '本地测试源', enabled: true, searchUrl: '/search?q={{key}}&p={{page}}',
    header: JSON.stringify({ 'X-Test': '1' }),
    ruleSearch: { bookList: 'class.book-list@class.book-item', name: 'tag.a.0@text', author: 'class.author@text', kind: 'class.kind@text', bookUrl: 'tag.a.0@href' },
    ruleBookInfo: { name: 'tag.h1@text', author: 'class.author@text', intro: 'class.intro@text', coverUrl: 'class.cover@src' },
    ruleToc: { chapterList: 'class.chapters@tag.dd', chapterName: 'tag.a@text', chapterUrl: 'tag.a@href', nextTocUrl: 'class.next@href' },
    ruleContent: { content: 'id.content@html', title: '' },
  });
}

(async () => {
  await startMockServer();
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'onebook-test-'));

  console.log('\n[textutil]');
  await test('GBK 解码', () => {
    const { charset, text } = textutil.decode(Buffer.from([0xD6, 0xD0, 0xCE, 0xC4]));
    assert.strictEqual(charset, 'GBK'); assert.strictEqual(text, '中文');
  });
  await test('UTF-8 BOM 解码', () => {
    const b = Buffer.concat([Buffer.from([0xEF, 0xBB, 0xBF]), Buffer.from('你好世界', 'utf8')]);
    const { charset, text } = textutil.decode(b);
    assert.strictEqual(charset, 'UTF-8'); assert.strictEqual(text, '你好世界');
  });
  await test('章节正则切分（中文/英文/序章）', () => {
    const text = ['序章 起点', '内容一', '第一章 初见', '内容二', '第二章 风波', '内容三', 'Chapter 3 The End', '内容四'].join('\n');
    const chs = textutil.splitChapters(text);
    assert.strictEqual(chs.length, 4);
    assert.strictEqual(chs[0].title, '序章 起点');
    assert.strictEqual(chs[3].title, 'Chapter 3 The End');
    assert.ok(chs[1].text.includes('内容二') && !chs[1].text.includes('内容三'));
  });
  await test('无章节结构按 35KB 分片', () => {
    const text = '一段没有章节标题的文字。\n'.repeat(4000);
    const chs = textutil.splitChapters(text);
    assert.ok(chs.length >= 2);
    assert.ok(chs[0].title.startsWith('第1部分'));
  });
  await test('htmlToText 保留段落并解码实体', () => {
    const t = textutil.htmlToText('<div><p>A &amp; B</p><p>第二段&lt;1&gt;</p><script>x()</script><br>尾</div>');
    assert.deepStrictEqual(t.split('\n'), ['A & B', '第二段<1>', '尾']);
  });

  console.log('\n[epub]');
  await test('解析 EPUB（container → opf → spine）', () => {
    const zip = new AdmZip();
    zip.addFile('mimetype', Buffer.from('application/epub+zip'));
    zip.addFile('META-INF/container.xml', Buffer.from('<?xml version="1.0"?><container><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'));
    zip.addFile('OEBPS/content.opf', Buffer.from('<?xml version="1.0"?><package><metadata><dc:title>测试之书</dc:title><dc:creator>作者甲</dc:creator></metadata><manifest><item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/><item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>'));
    zip.addFile('OEBPS/Text/ch1.xhtml', Buffer.from('<html><body><h2>第一章 开始</h2><p>正文一。</p></body></html>'));
    zip.addFile('OEBPS/Text/ch2.xhtml', Buffer.from('<html><body><title>第二章 继续</title><p>正文二。</p></body></html>'));
    const parsed = epub.parse(zip.toBuffer());
    assert.strictEqual(parsed.title, '测试之书');
    assert.strictEqual(parsed.author, '作者甲');
    assert.strictEqual(parsed.chapters.length, 2);
    assert.strictEqual(parsed.chapters[0].title, '第一章 开始');
    assert.ok(parsed.chapters[0].text.includes('正文一'));
  });

  console.log('\n[rule-engine]');
  await test('CSS 默认规则（class. / tag. / 索引 / 属性）', () => {
    const doc = RuleEngine; const { loadHtml } = require('../src/main/rule-engine');
    const root = loadHtml(SEARCH_HTML.replace('</div></div>', '</div><div class="book-item"><a class="name" href="/book/2">山海夜行</a><span class="author">白鹿</span></div><div class="book-item"><a class="name" href="/book/3">无作者之书</a></div></div>'), false);
    const nodes = RuleEngine.evalList('class.book-list@class.book-item', root, base + '/', {}, null);
    assert.strictEqual(nodes.length, 3);
    assert.strictEqual(RuleEngine.eval('tag.a.0@text', nodes[0], base + '/', {}, null), '星海拾遗');
    assert.strictEqual(RuleEngine.eval('class.author@text', nodes[1], base + '/', {}, null), '白鹿');
    assert.strictEqual(RuleEngine.eval('tag.a.0@href', nodes[0], base + '/', {}, null), base + '/book/1');
  });
  await test('CSS 选择器与排除 !N、索引 .N', () => {
    const { loadHtml } = require('../src/main/rule-engine');
    const root = loadHtml('<div id="l"><p class="x">a</p><p class="x">b</p><p class="x">c</p></div>', false);
    assert.strictEqual(RuleEngine.eval('id.l@class.x.1@text', root, '', {}, null), 'b');
    assert.strictEqual(RuleEngine.eval('id.l@class.x!0@text', root, '', {}, null), 'b\nc');
    assert.strictEqual(RuleEngine.eval('css:#l > p.x:last-child@text', root, '', {}, null), 'c');
  });
  await test('JSONPath 规则', () => {
    const data = JSON.parse(API_JSON);
    assert.deepStrictEqual(RuleEngine.JsonPath.queryAll(data, '$.data.list[*].name'), ['接口之书', '数据之书']);
    assert.strictEqual(RuleEngine.eval('$.data.list[1].name', API_JSON, '', {}, null), '数据之书');
    assert.strictEqual(RuleEngine.eval('$.data.list[-1].author', data, '', {}, null), '乙');
  });
  await test('|| 备选、&& 合并、## 正则替换、{{模板}}', () => {
    const { loadHtml } = require('../src/main/rule-engine');
    const root = loadHtml('<div><span class="a"></span><span class="b">你好啊</span><div class="c">x</div></div>', false);
    assert.strictEqual(RuleEngine.eval('class.a@text||class.b@text', root, '', {}, null), '你好啊');
    assert.strictEqual(RuleEngine.eval('class.b@text&&class.c@text', root, '', {}, null), '你好啊\nx');
    assert.strictEqual(RuleEngine.eval('class.b@text##啊|呀##o', root, '', {}, null), '你好o');
    assert.strictEqual(RuleEngine.eval('{{page}}-{{key}}', root, '', { page: '3', key: 'ab' }, null), '3-ab');
  });
  await test('JS 规则 + org.jsoup 宿主能力', () => {
    const html = '<div class="x"><p>第一段</p><p>第二段</p></div>';
    const out = RuleEngine.eval('<js>org.jsoup.Jsoup.parse(result).select("p").text()</js>', html, '', {}, null);
    assert.ok(out.includes('第一段') && out.includes('第二段'), out);
    const out2 = RuleEngine.eval('@js:result.split("|").length', 'a|b|c', '', {}, null);
    assert.strictEqual(out2.trim(), '3');
    const out3 = RuleEngine.eval('@js:java.md5Encode("abc")', '', '', {}, null);
    assert.strictEqual(out3.trim(), '900150983cd24fb0d6963f7d28e17f72');
  });
  await test('JS 规则内同步 java.ajax（子进程 HTTP + 重放）', () => {
    const src = mockSource(base);
    const r = RuleEngine.fillUrlTemplate("@js:java.ajax(baseUrl + 'api/list') + '|' + page", { page: '2' }, src, base + '/');
    assert.ok(r.startsWith('{"code":0'), r.slice(0, 80));
    assert.ok(r.endsWith('|2'));
    const names = RuleEngine.evalList('@js:var d = JSON.parse(java.ajax(baseUrl + "api/list")); d.data.list.map(x => x.name).join("|").split("|")', '', base + '/', {}, src);
    assert.deepStrictEqual(names.map(String), ['接口之书', '数据之书']);
  });
  await test('XPath 基础子集', () => {
    const { loadHtml } = require('../src/main/rule-engine');
    const root = loadHtml('<div><div class="row"><a href="/x">甲</a></div><div class="row"><a href="/y">乙</a></div></div>', false);
    assert.strictEqual(RuleEngine.eval('//div[@class="row"]/a/text()', root, '', {}, null), '甲\n乙');
    assert.strictEqual(RuleEngine.eval('//div[@class="row"]/a/@href', root, '', {}, null), '/x\n/y');
  });

  console.log('\n[sources repository]');
  const { Store } = require('../src/main/store');
  const store = new Store(path.join(tmpDir, 'store'));
  const repo = new sourcesMod.SourceRepository(store);
  const src = mockSource(base);
  let shelfBookId = '';
  await test('搜索解析（多结果 + 相对地址解析）', async () => {
    const list = await repo.search(src, '星海');
    assert.strictEqual(list.length, 3);
    assert.strictEqual(list[0].name, '星海拾遗');
    assert.strictEqual(list[0].bookUrl, base + '/book/1');
    assert.strictEqual(list[1].author, '白鹿');
  });
  await test('书籍详情（书名/作者/简介/封面）', async () => {
    const info = await repo.bookInfo(src, base + '/book/1', { name: '星海拾遗' });
    assert.strictEqual(info.name, '星海拾遗');
    assert.strictEqual(info.author, '林间');
    assert.ok(info.intro.includes('一片星海'));
    assert.strictEqual(info.coverUrl, base + '/img/cover.jpg');
  });
  await test('目录（含 nextTocUrl 翻页）', async () => {
    const toc = await repo.toc(src, base + '/toc/1');
    assert.strictEqual(toc.length, 4);
    assert.strictEqual(toc[3].title, '第四章 归途');
    assert.strictEqual(toc[0].url, base + '/read/1');
  });
  await test('正文（@html → 纯文本 + 广告行清洗）', async () => {
    const c = await repo.content(src, base + '/read/1');
    assert.ok(c.text.includes('夜色像潮水一样漫上来'));
    assert.ok(c.text.includes('“你听。”她说。'));
    assert.ok(!c.text.includes('请收藏'));
    assert.strictEqual(c.text.split('\n').length, 3);
  });
  await test('加入书架 → 章节缓存读取（先缓存后阅读）', async () => {
    store.putSource(sourcesMod.toEntity(src));
    const info = await repo.bookInfo(src, base + '/book/1', { name: '星海拾遗' });
    const toc = await repo.toc(src, base + '/toc/1');
    shelfBookId = repo.addToShelf(src, base + '/book/1', info, toc, []);
    const book = store.getBook(shelfBookId);
    assert.strictEqual(book.type, 'source');
    assert.strictEqual(store.getToc(shelfBookId).length, 4);
    const plugins = new PluginManager(store);
    const lib = new importer.Library(store, repo, { isPluginEnabled: (id) => plugins.isEnabled(id) });
    const text = await lib.getChapterContent(shelfBookId, 'ch_0');
    assert.ok(text.includes('夜色'));
    assert.ok(lib.chapterCached(shelfBookId, 'ch_0'));
    assert.ok(fs.existsSync(store.getChapter(shelfBookId, 'ch_0').contentUri));
  });
  await test('书源三段式测试', async () => {
    const stages = await sourcesMod.testSource(repo, src, '星海');
    assert.strictEqual(stages.length, 3);
    assert.ok(stages.every(s => s.ok), JSON.stringify(stages));
    assert.strictEqual(stages[0].hits, 3);
    assert.strictEqual(stages[1].hits, 3);
    assert.ok(stages[2].hits > 20);
  });
  await test('书源健康度记录', () => {
    store.putSource(sourcesMod.toEntity(src));
    repo.recordHealth(src.url, true, 800);
    const s = store.getSource(src.url);
    assert.strictEqual(s.health, 'ok');
    assert.strictEqual(s.successRate, 100);
  });
  await test('书源解析：数组 / 包装结构 / 分享文本夹杂', () => {
    const arr = sourcesMod.parseAll(JSON.stringify([{ bookSourceUrl: 'https://a.example/', bookSourceName: 'A', searchUrl: '/s?q={{key}}' }, { bookSourceUrl: 'https://b.example', bookSourceName: 'B' }]));
    assert.strictEqual(arr.length, 2);
    const wrapped = sourcesMod.parseAll(JSON.stringify({ data: { bookSources: [{ bookSourceUrl: 'https://c.example', bookSourceName: 'C' }] } }));
    assert.strictEqual(wrapped.length, 1);
    const shared = sourcesMod.parseAll('分享一个书源：{"bookSourceUrl":"https://d.example","bookSourceName":"D"} 拿走不谢');
    assert.strictEqual(shared[0].name, 'D');
  });
  await test('发现页栏目解析（文本行 / JSON 数组）', () => {
    const a = sourcesMod.exploreCategories({ url: 'https://x.example', exploreUrl: '——分类——\n排行::/rank/{{page}}\n玄幻::/cat/1/{{page}}' });
    assert.deepStrictEqual(a.map(c => c.title), ['排行', '玄幻']);
    const b = sourcesMod.exploreCategories({ url: 'https://x.example', exploreUrl: '[{"title":"热门","url":"/hot"},{"title":"最新","url":"/new"}]' });
    assert.strictEqual(b.length, 2);
  });

  console.log('\n[import / library]');
  const plugins = new PluginManager(store);
  const lib = new importer.Library(store, repo, { isPluginEnabled: (id) => plugins.isEnabled(id) });
  let localBookId = '';
  await test('导入 TXT（UTF-8、章节切分、分片落盘）', () => {
    const txt = ['书名：测试小说', '作者：测试君', '第一章 开端', '这是第一章正文。', '第二章 发展', '这是第二章正文。', '第三章 结尾', '这是第三章正文。'].join('\n');
    const res = importer.importLocalBook(store, { fileName: '测试小说.txt', bytes: Buffer.from(txt, 'utf8') });
    assert.strictEqual(res.type, 'success');
    assert.strictEqual(res.chapterCount, 3);
    localBookId = res.bookId;
    const b = store.getBook(localBookId);
    assert.strictEqual(b.author, '测试君');
    assert.strictEqual(b.type, 'local');
    assert.ok(fs.existsSync(store.getChapter(localBookId, 'ch_0').contentUri));
  });
  await test('本地书章节读取', async () => {
    const t = await lib.getChapterContent(localBookId, 'ch_1');
    assert.strictEqual(t, '这是第二章正文。');
  });
  await test('重复导入：ASK → 冲突；SKIP → 跳过；KEEP_BOTH → 副本', () => {
    const txt = ['书名：测试小说', '作者：测试君', '第一章 开端', '这是第一章正文。', '第二章 发展', '这是第二章正文。', '第三章 结尾', '这是第三章正文。'].join('\n');
    const r1 = importer.importLocalBook(store, { fileName: '测试小说.txt', bytes: Buffer.from(txt, 'utf8'), policy: 'ASK' });
    assert.strictEqual(r1.type, 'need_conflict');
    const r2 = importer.importLocalBook(store, { fileName: '测试小说.txt', bytes: Buffer.from(txt, 'utf8'), policy: 'SKIP' });
    assert.strictEqual(r2.type, 'duplicated');
    const r3 = importer.importLocalBook(store, { fileName: '测试小说.txt', bytes: Buffer.from(txt, 'utf8'), policy: 'KEEP_BOTH' });
    assert.strictEqual(r3.type, 'success');
    assert.notStrictEqual(r3.bookId, localBookId);
  });
  await test('元数据 + 自定义正则重新切分', () => {
    const txt = ['书名：测试小说', '作者：测试君', '第一章 开端', '这是第一章正文。', '第二章 发展', '这是第二章正文。', '第三章 结尾', '这是第三章正文。'].join('\n');
    const res = importer.importLocalBook(store, { fileName: '重切.txt', bytes: Buffer.from(txt + '\n番外 后日谈\n番外正文', 'utf8') });
    const up = importer.updateMetaAndResplit(store, res.bookId, { title: '新书名', author: '新作者', intro: '简介', regex: '^第[一二三]章.*$|^番外 .*$', resplit: true });
    assert.strictEqual(up.type, 'success');
    assert.strictEqual(up.chapterCount, 4);
    assert.strictEqual(store.getBook(res.bookId).title, '新书名');
    assert.ok(store.getToc(res.bookId)[3].title.includes('番外'));
  });
  await test('结构化导入：书源 JSON + 附带书籍自动上架', () => {
    const payload = JSON.stringify({
      sources: [{ bookSourceUrl: base + '/', bookSourceName: '本地测试源', searchUrl: '/search?q={{key}}', ruleSearch: { bookList: 'class.book-list@class.book-item', name: 'tag.a.0@text', bookUrl: 'tag.a.0@href' }, ruleToc: { chapterList: 'class.chapters@tag.dd' }, ruleContent: { content: 'id.content@html' },
        books: [{ name: '自带之书', author: '某人', bookUrl: base + '/book/2', lastChapter: '第四章 归途' }] }],
    });
    const o = importer.importStructured(store, repo, payload);
    assert.ok(!o.fatal, o.fatal);
    assert.ok(o.addedSources + o.updatedSources === 1);
    assert.strictEqual(o.addedBooks, 1);
    const book = store.listBooks().find(b => b.title === '自带之书');
    assert.ok(book && book.type === 'source');
  });
  await test('嗅探：TXT 书本 vs 书源 JSON vs 备份包', () => {
    assert.strictEqual(importer.sniffBuffer('a.txt', Buffer.from('第一章 开始\n正文')).kind, 'local_book');
    assert.strictEqual(importer.sniffBuffer('s.json', Buffer.from('{"bookSourceUrl":"https://x","bookSourceName":"x"}')).kind, 'structured');
    assert.strictEqual(importer.sniffBuffer('s.txt', Buffer.from('{"bookSourceUrl":"https://x","bookSourceName":"x"}')).kind, 'structured');
    const zip = new AdmZip(); zip.addFile('backup.json', Buffer.from('{}'));
    assert.strictEqual(importer.sniffBuffer('b.zip', zip.toBuffer()).kind, 'backup');
  });

  console.log('\n[download / backup / plugins]');
  await test('下载全书为 TXT', async () => {
    const out = path.join(tmpDir, 'out', '星海拾遗.txt');
    const res = await downloadBook(store, lib, shelfBookId, out);
    assert.ok(res.ok);
    assert.strictEqual(res.total, 4);
    const content = fs.readFileSync(out, 'utf8');
    assert.ok(content.includes('星海拾遗') && content.includes('第一章 启航') && content.includes('夜色像潮水'));
  });
  await test('备份导出 → 清空 → 恢复（书籍/进度/标注/书源/正文）', () => {
    store.putProgress({ bookId: localBookId, chapterUid: 'ch_1', charOffset: 3, percent: 0.5, updatedAt: Date.now() });
    const ann = store.addAnnotation({ bookId: localBookId, chapterUid: 'ch_0', startOff: 0, endOff: 2, type: 'note', color: 'amber', content: '想法内容', contentHash: '', createdAt: Date.now() });
    const zipPath = path.join(tmpDir, 'backup.zip');
    const sum = backup.exportBackup(store, zipPath);
    const before = { books: store.listBooks().length, sources: store.listSources().length, anns: store.allAnnotations().length };
    assert.ok(sum.contentFiles > 0);
    store.clearAllData();
    assert.strictEqual(store.listBooks().length, 0);
    const r = backup.restoreBackup(store, zipPath);
    assert.strictEqual(store.listBooks().length, before.books);
    assert.strictEqual(store.listSources().length, before.sources);
    assert.strictEqual(store.allAnnotations().length, before.anns);
    const p = store.getProgress(localBookId);
    assert.strictEqual(p.chapterUid, 'ch_1');
    assert.ok(fs.existsSync(store.getChapter(localBookId, 'ch_1').contentUri));
    assert.ok(fs.existsSync(store.getBook(localBookId).sourcePath));
    assert.ok(r.chapters >= 6);
  });
  await test('插件：启停、扩展插件安装 / 卸载', () => {
    const pm = new PluginManager(store);
    assert.strictEqual(pm.builtIns().length, 5);
    assert.strictEqual(pm.isEnabled('tts'), true);
    pm.setEnabled('tts', false);
    assert.strictEqual(pm.isEnabled('tts'), false);
    pm.setEnabled('tts', true);
    const r = pm.installExternal(JSON.stringify({ type: 'book_source', name: '测试插件包', version: '1.0.0', sources: [{ bookSourceUrl: 'https://plug.example', bookSourceName: '插件源' }] }));
    assert.ok(r.ok, r.message);
    assert.ok(pm.externals().some(e => e.name === '测试插件包'));
    assert.ok(store.getSource('https://plug.example'));
    const ext = pm.externals().find(e => e.name === '测试插件包');
    pm.setEnabled(ext.id, false);
    assert.strictEqual(store.getSource('https://plug.example').enabled, false);
    assert.strictEqual(pm.isSourceEnabled('https://plug.example'), false);
    pm.uninstallExternal(ext.id);
    assert.strictEqual(store.getSource('https://plug.example'), null);
  });

  // ---------------- 真实书源（可选：存在 .json 才跑） ----------------
  console.log('\n[real sources]');
  const realEnv = process.env.ONEBOOK_REAL_SOURCES || '';
  const realFiles = realEnv ? realEnv.split(';').map(s => s.trim()).filter(s => s && fs.existsSync(s)) : [];
  if (!realFiles.length) console.log('  (跳过：设置 ONEBOOK_REAL_SOURCES=书源.json;... 可跑真实站点)');
  else {
    for (const f of realFiles) {
      await test('真实书源：' + path.basename(f), async () => {
        const parsed = sourcesMod.parseAll(fs.readFileSync(f, 'utf8')).filter(s => s.url && s.searchUrl)[0];
        assert.ok(parsed, '没有可用书源');
        const stages = await sourcesMod.testSource(repo, parsed, '剑来');
        console.log('      →', parsed.name, stages.map(s => `${s.title.replace(/[①②③]\s*/, '')}:${s.ok ? 'ok' : 'fail'}(hits=${s.hits},${s.ms}ms${s.error ? ',' + s.error.slice(0, 40) : ''})`).join(' | '));
        // 至少验证不会抛异常；是否 ok 取决于站点可用性
      });
    }
  }

  try { if (serverProc) serverProc.kill(); } catch (_) {}
  try { fs.rmSync(tmpDir, { recursive: true, force: true }); } catch (_) { /* ignore */ }
  console.log(`\n结果：通过 ${passed}，失败 ${failed}`);
  process.exit(failed ? 1 : 0);
})().catch(e => { console.error(e); process.exit(1); });
