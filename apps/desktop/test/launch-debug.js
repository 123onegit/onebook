'use strict';
/** 调试用：以分离进程启动 Electron（清除 ELECTRON_RUN_AS_NODE），随后打印启动日志与调试端口状态 */
const { spawn } = require('child_process');
const fs = require('fs'); const path = require('path'); const os = require('os');
const electron = require('electron');
const dataDir = process.env.YD_DATA || path.join(os.tmpdir(), 'onebook-dev');
fs.mkdirSync(dataDir, { recursive: true });
const logFile = path.join(dataDir, 'electron-out.log');
const fd = fs.openSync(logFile, 'w');
const env = { ...process.env, ONEBOOK_DATA_DIR: dataDir, ELECTRON_ENABLE_LOGGING: '1' };
delete env.ELECTRON_RUN_AS_NODE;
const port = process.env.YD_PORT || '9333';
const child = spawn(electron, ['.', `--remote-debugging-port=${port}`, '--disable-gpu'], {
  cwd: path.join(__dirname, '..'), env, detached: true, stdio: ['ignore', fd, fd], windowsHide: false,
});
child.unref();
console.log('spawned pid', child.pid, 'dataDir', dataDir);
setTimeout(async () => {
  console.log('--- startup.log ---');
  try { console.log(fs.readFileSync(path.join(dataDir, 'startup.log'), 'utf8')); } catch (e) { console.log('(no startup.log)'); }
  console.log('--- electron-out.log (tail) ---');
  try { console.log(fs.readFileSync(logFile, 'utf8').split('\n').slice(-25).join('\n')); } catch (e) { /* ignore */ }
  try {
    const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
    console.log('--- debug targets ---');
    for (const t of list) console.log(t.type, '|', t.title, '|', t.url.slice(0, 80));
  } catch (e) { console.log('debug port not reachable:', e.message); }
  process.exit(0);
}, 6000);
