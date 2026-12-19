'use strict';
/**
 * Wi-Fi 传书（对齐安卓 WifiTransferServer）：本机启动局域网 HTTP 服务，
 * 手机/平板浏览器打开地址即可上传 TXT / EPUB / 书源 JSON；
 * 手动开关、10 分钟无操作自动关闭；不依赖账号 / 云端。
 */
const http = require('http');
const os = require('os');
const { URL } = require('url');

function lanAddresses() {
  const out = [];
  const ifs = os.networkInterfaces();
  for (const name of Object.keys(ifs)) {
    for (const ni of ifs[name] || []) {
      if (ni.family === 'IPv4' && !ni.internal) out.push(ni.address);
    }
  }
  return out;
}

const PAGE = `<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ONEBOOK · Wi-Fi 传书</title>
<style>
*{box-sizing:border-box}body{margin:0;background:#F7F5F1;color:#191919;font:15px/1.6 -apple-system,"Segoe UI","Microsoft YaHei",sans-serif;padding:22px 16px 40px}
.wrap{max-width:520px;margin:0 auto}h1{font-size:22px;margin:6px 0 4px}p.sub{color:#8A857C;font-size:13px;margin:0 0 18px}
.card{background:#fff;border-radius:16px;padding:18px;margin-bottom:14px}
.drop{border:2px dashed #C9D9E8;border-radius:14px;padding:30px 14px;text-align:center;color:#5C5A55;background:#FBFCFE}
.drop.on{border-color:#0C7FD9;background:#E7F1FA}
button{appearance:none;border:0;background:#0C7FD9;color:#fff;font-size:15px;font-weight:600;padding:11px 22px;border-radius:999px;margin-top:10px}
button:active{background:#0A6BB8}button[disabled]{opacity:.45}
input[type=file]{display:none}.tip{font-size:12px;color:#9A968E;margin-top:10px}
ul{list-style:none;padding:0;margin:0}li{display:flex;justify-content:space-between;gap:10px;padding:9px 0;font-size:13px}
li+li{border-top:1px solid #F2EFE9}li span.ok{color:#5F7A55}li span.err{color:#C26A6A}
h2{font-size:13px;color:#8A857C;font-weight:400;margin:0 0 6px}
</style></head><body><div class="wrap">
<h1>ONEBOOK · Wi-Fi 传书</h1><p class="sub">手机连同一个 Wi-Fi，把书籍或书源文件传到电脑</p>
<div class="card"><div class="drop" id="drop"><div>把 TXT / EPUB / 书源 JSON 拖到这里</div><button id="pick">选择文件</button><input type="file" id="file" multiple></div>
<div class="tip">支持 TXT、EPUB 电子书与开源阅读书源 JSON；上传后自动进入电脑端 ONEBOOK。</div></div>
<div class="card"><h2>已接收</h2><ul id="list"><li><span style="color:#9A968E">还没有文件</span></li></ul></div>
</div><script>
var drop=document.getElementById('drop'),file=document.getElementById('file'),list=document.getElementById('list');
document.getElementById('pick').onclick=function(e){e.stopPropagation();file.click();};
drop.onclick=function(){file.click();};
['dragenter','dragover'].forEach(function(ev){drop.addEventListener(ev,function(e){e.preventDefault();drop.classList.add('on');});});
['dragleave','drop'].forEach(function(ev){drop.addEventListener(ev,function(e){e.preventDefault();drop.classList.remove('on');});});
drop.addEventListener('drop',function(e){upload(e.dataTransfer.files);});
file.onchange=function(){upload(file.files);file.value='';};
function upload(files){for(var i=0;i<files.length;i++)(function(f){send(f);})(files[i]);}
function send(f){
  var li=document.createElement('li');li.innerHTML='<span>'+f.name.replace(/</g,'&lt;')+'</span><span>上传中…</span>';list.insertBefore(li,list.firstChild);
  var xhr=new XMLHttpRequest();xhr.open('POST','/upload?name='+encodeURIComponent(f.name));
  xhr.onload=function(){var st=li.lastChild;try{var r=JSON.parse(xhr.responseText);st.textContent=r.ok?'已完成':(r.message||'失败');st.className=r.ok?'ok':'err';}catch(e){st.textContent='失败';st.className='err';}};
  xhr.onerror=function(){var st=li.lastChild;st.textContent='网络错误';st.className='err';};
  xhr.send(f);
}
</script></body></html>`;

class WifiTransferServer {
  constructor() {
    this.server = null;
    this.port = 8787;
    this.lastActivity = 0;
    this.received = [];
    this.timer = null;
    this.onActivity = null;
    this.onMessage = null;
  }
  isRunning() { return !!this.server; }
  info() {
    if (!this.server) return { running: false, port: this.port, urls: [], received: this.received };
    const ips = lanAddresses();
    const urls = (ips.length ? ips : ['127.0.0.1']).map(ip => `http://${ip}:${this.port}`);
    return { running: true, port: this.port, urls, received: this.received };
  }
  touch() { this.lastActivity = Date.now(); }

  start(port, handler) {
    if (this.server) return this.info();
    this.port = port || 8787;
    this.handler = handler;
    this.received = [];
    return new Promise((resolve) => {
      const server = http.createServer((req, res) => {
        this.touch();
        const u = new URL(req.url, `http://${req.headers.host || '127.0.0.1'}`);
        if (req.method === 'GET' && (u.pathname === '/' || u.pathname === '/index.html')) {
          res.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store' });
          res.end(PAGE);
          return;
        }
        if (req.method === 'GET' && u.pathname === '/api/received') {
          res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
          res.end(JSON.stringify(this.received));
          return;
        }
        if (req.method === 'POST' && u.pathname === '/upload') {
          const name = u.searchParams.get('name') || 'upload.txt';
          const chunks = []; let size = 0; let aborted = false;
          const MAX = 200 * 1024 * 1024;
          req.on('data', (c) => { size += c.length; if (size > MAX) { aborted = true; req.destroy(); return; } chunks.push(c); });
          req.on('end', async () => {
            if (aborted) return;
            const buf = Buffer.concat(chunks);
            let result;
            try { result = await this.handler(name, buf); } catch (e) { result = { ok: false, message: (e && e.message) || '导入失败' }; }
            this.received.unshift({ name, size, ok: !!result.ok, message: result.message || (result.ok ? '已完成' : '失败'), at: Date.now() });
            if (this.received.length > 50) this.received.length = 50;
            res.writeHead(200, { 'Content-Type': 'application/json; charset=utf-8' });
            res.end(JSON.stringify(result));
            if (this.onMessage) this.onMessage(this.info());
          });
          req.on('error', () => { res.destroy(); });
          return;
        }
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('Not Found');
      });
      server.on('error', (err) => {
        this.server = null;
        resolve({ ok: false, error: err.code === 'EADDRINUSE' ? `端口 ${this.port} 已被占用` : (err.message || '启动失败'), ...this.info() });
      });
      server.listen(this.port, '0.0.0.0', () => {
        this.server = server;
        this.touch();
        if (this.timer) clearInterval(this.timer);
        // 10 分钟无操作自动关闭
        this.timer = setInterval(() => {
          if (this.server && Date.now() - this.lastActivity > 10 * 60 * 1000) this.stop(), this.onMessage && this.onMessage(this.info());
        }, 30000);
        if (this.timer.unref) this.timer.unref();
        resolve({ ok: true, ...this.info() });
      });
    });
  }
  stop() {
    if (this.timer) { clearInterval(this.timer); this.timer = null; }
    if (this.server) { try { this.server.close(); } catch (_) { /* ignore */ } try { if (this.server.closeAllConnections) this.server.closeAllConnections(); } catch (_) { /* ignore */ } }
    this.server = null;
  }
}

module.exports = { WifiTransferServer, lanAddresses };
