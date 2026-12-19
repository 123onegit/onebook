'use strict';
/**
 * net-helper.js — 子进程同步请求助手。
 * stdin: { source, url, opts, cookie }；stdout: 一行 JSON { ok, text, cookies } 或 { ok:false, error }
 * 由 httpclient.ajaxSync 调用（供 vm 沙箱的同步 java.ajax）。
 */
const { executeUrl } = require('./httpclient');

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => { input += chunk; });
process.stdin.on('end', async () => {
  let out;
  try {
    const req = JSON.parse(input);
    const cookies = [];
    const text = await executeUrl(req.source, req.url, (req.source && req.source.url) || '', req.opts || null, null, {
      cookie: () => req.cookie || '',
      onSetCookies: (_key, arr) => { if (arr && arr.length) cookies.push(...arr); },
    });
    out = { ok: true, text, cookies };
  } catch (e) {
    out = { ok: false, error: (e && e.message) || String(e), cookies: [] };
  }
  process.stdout.write(JSON.stringify(out));
});
