'use strict';
/** 测试用 mock 书源站点（独立进程运行，供 java.ajax 子进程同步请求访问） */
const http = require('http');

const SEARCH_HTML = `<!doctype html><html><body>
<div class="book-list">
  <div class="book-item"><a class="name" href="/book/1">星海拾遗</a><span class="author">林间</span><span class="kind">科幻</span></div>
  <div class="book-item"><a class="name" href="/book/2">山海夜行</a><span class="author">白鹿</span><span class="kind">奇幻</span></div>
  <div class="book-item"><a class="name" href="/book/3">无作者之书</a><span class="kind">玄幻</span></div>
</div></body></html>`;
const INFO_HTML = `<!doctype html><html><body><h1 class="title">星海拾遗</h1><span class="author">林间</span>
<div class="intro">一艘船，<b>一片星海</b>。</div><img class="cover" src="/img/cover.jpg"/><dl class="chapters">
<dd><a href="/read/1">第一章 启航</a></dd><dd><a href="/read/2">第二章 暗流</a></dd><dd><a href="/read/3">第三章 彼岸</a></dd>
</dl></body></html>`;
const TOC_LIST = `<dl class="chapters">
<dd><a href="/read/1">第一章 启航</a></dd><dd><a href="/read/2">第二章 暗流</a></dd><dd><a href="/read/3">第三章 彼岸</a></dd>
</dl>`;
const TOC_HTML = `<!doctype html><html><body>${TOC_LIST}<a class="next" href="/toc/2">下一页</a></body></html>`;
const TOC2_HTML = `<!doctype html><html><body><dl class="chapters"><dd><a href="/read/4">第四章 归途</a></dd></dl></body></html>`;
const CONTENT_HTML = `<html><body><div id="content"><p>夜色像潮水一样漫上来，甲板上只剩下风声。</p><p>“你听。”她说。<br>远处传来钟声。</p></div>
<div class="ad">请收藏本站最新网址</div></body></html>`;
const API_JSON = JSON.stringify({ code: 0, data: { list: [{ name: '接口之书', author: '甲', url: '/book/9' }, { name: '数据之书', author: '乙', url: '/book/10' }] } });

const server = http.createServer((req, res) => {
  const u = new URL(req.url, 'http://localhost');
  const send = (code, body, type = 'text/html; charset=utf-8') => { res.writeHead(code, { 'Content-Type': type }); res.end(body); };
  if (u.pathname === '/search') return send(200, SEARCH_HTML);
  if (u.pathname === '/book/1') return send(200, INFO_HTML);
  if (u.pathname === '/toc/1') return send(200, TOC_HTML);
  if (u.pathname === '/toc/2') return send(200, TOC2_HTML);
  if (u.pathname.startsWith('/read/')) return send(200, CONTENT_HTML);
  if (u.pathname === '/api/list') return send(200, API_JSON, 'application/json');
  if (u.pathname === '/set-cookie') { res.writeHead(200, { 'Set-Cookie': ['sid=abc123; Path=/', 'theme=dark; Path=/'], 'Content-Type': 'text/plain' }); res.end('cookie:' + (req.headers.cookie || '')); return; }
  if (u.pathname === '/echo-cookie') return send(200, 'cookie:' + (req.headers.cookie || ''), 'text/plain');
  if (u.pathname === '/echo-header') return send(200, 'xh:' + (req.headers['x-test'] || '') + '|' + (req.headers['x-extra'] || ''), 'text/plain');
  if (u.pathname === '/post') { let b = ''; req.on('data', c => b += c); req.on('end', () => send(200, 'post:' + b + '|' + (req.headers['content-type'] || ''), 'text/plain')); return; }
  if (u.pathname === '/status/403') return send(403, 'Just a moment...');
  if (u.pathname === '/status/521') return send(521, 'origin down');
  return send(404, 'not found');
});
server.listen(0, '127.0.0.1', () => {
  process.stdout.write('PORT=' + server.address().port + '\n');
});
