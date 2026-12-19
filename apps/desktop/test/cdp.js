'use strict';
/** 轻量 CDP 客户端（Node 24 自带 WebSocket）：启动 Electron 应用、执行 JS、截图、收集控制台错误 */
const { spawn } = require('child_process');
const fs = require('fs');
const path = require('path');
const os = require('os');

const appDir = path.join(__dirname, '..');

function electronPath() { return require('electron'); }

class Cdp {
  constructor(ws) { this.ws = ws; this.id = 0; this.pending = new Map(); this.events = []; this.consoleErrors = []; this.exceptions = [];
    ws.addEventListener('message', (ev) => {
      const msg = JSON.parse(ev.data);
      if (msg.id && this.pending.has(msg.id)) { const { resolve, reject } = this.pending.get(msg.id); this.pending.delete(msg.id); if (msg.error) reject(new Error(msg.error.message)); else resolve(msg.result); return; }
      if (msg.method === 'Runtime.exceptionThrown') { const d = msg.params.exceptionDetails; this.exceptions.push((d.exception && (d.exception.description || d.exception.value)) || d.text); }
      if (msg.method === 'Runtime.consoleAPICalled' && (msg.params.type === 'error' || msg.params.type === 'warning')) {
        this.consoleErrors.push(msg.params.type + ': ' + msg.params.args.map(a => a.value || a.description || '').join(' '));
      }
      this.events.push(msg);
    });
  }
  send(method, params = {}) {
    const id = ++this.id;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject });
      this.ws.send(JSON.stringify({ id, method, params }));
    });
  }
  async evaluate(expression, awaitPromise = true) {
    const res = await this.send('Runtime.evaluate', { expression, awaitPromise, returnByValue: true, userGesture: true });
    if (res.exceptionDetails) {
      const d = res.exceptionDetails;
      throw new Error('evaluate failed: ' + ((d.exception && (d.exception.description || d.exception.value)) || d.text));
    }
    return res.result ? res.result.value : undefined;
  }
  async screenshot(file) {
    const res = await this.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(file, Buffer.from(res.data, 'base64'));
    return file;
  }
  async click(selector) {
    return this.evaluate(`(function(){ const el = document.querySelector(${JSON.stringify(selector)}); if (!el) return 'NOT_FOUND'; el.click(); return 'ok'; })()`);
  }
  sleep(ms) { return new Promise(r => setTimeout(r, ms)); }
}

async function launch(opts = {}) {
  const port = opts.port || 9333;
  const dataDir = opts.dataDir || path.join(os.tmpdir(), 'onebook-e2e-' + Date.now());
  fs.mkdirSync(dataDir, { recursive: true });
  const env = { ...process.env, ONEBOOK_DATA_DIR: dataDir };
  delete env.ELECTRON_RUN_AS_NODE;
  if (opts.env) Object.assign(env, opts.env);
  const args = ['.', `--remote-debugging-port=${port}`, '--disable-gpu', ...(opts.args || [])];
  const child = spawn(electronPath(), args, { cwd: appDir, env, stdio: ['ignore', 'pipe', 'pipe'] });
  let stderr = ''; let stdout = '';
  child.stdout.on('data', d => { stdout += d.toString(); });
  child.stderr.on('data', d => { stderr += d.toString(); });
  let target = null;
  const deadline = Date.now() + 30000;
  while (Date.now() < deadline) {
    try {
      const res = await fetch(`http://127.0.0.1:${port}/json/list`);
      const list = await res.json();
      target = list.find(t => t.type === 'page' && /index\.html/.test(t.url || ''));
      if (target) break;
    } catch (_) { /* retry */ }
    await new Promise(r => setTimeout(r, 300));
  }
  if (!target) { try { child.kill(); } catch (_) {} throw new Error('无法连接 Electron 调试端口。stderr:\n' + stderr.slice(0, 2000)); }
  const ws = new WebSocket(target.webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { ws.addEventListener('open', resolve); ws.addEventListener('error', reject); });
  const cdp = new Cdp(ws);
  await cdp.send('Runtime.enable'); await cdp.send('Page.enable'); await cdp.send('Log.enable');
  cdp.child = child; cdp.dataDir = dataDir; cdp.stderr = () => stderr; cdp.stdout = () => stdout;
  cdp.close = async () => { try { ws.close(); } catch (_) {} try { await cdp.send('Browser.close'); } catch (_) {} try { child.kill(); } catch (_) {} };
  return cdp;
}

module.exports = { launch, appDir };

if (require.main === module) {
  (async () => {
    const cdp = await launch({});
    await cdp.sleep(2500);
    console.log('title:', await cdp.evaluate('document.title'));
    console.log('body classes:', await cdp.evaluate('document.body.className'));
    console.log('exceptions:', cdp.exceptions);
    console.log('console errors:', cdp.consoleErrors);
    const out = path.join(os.tmpdir(), 'onebook-smoke.png');
    await cdp.screenshot(out);
    console.log('screenshot:', out);
    await cdp.close();
  })().catch(e => { console.error(e); process.exit(1); });
}
