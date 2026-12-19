'use strict';
/** 调试：以最小干净环境（不含 ELECTRON_RUN_AS_NODE）前台启动 Electron，实时打印输出 */
const { spawn } = require('child_process');
const fs = require('fs'); const path = require('path'); const os = require('os');
const electron = require('electron');
const dataDir = process.env.YD_DATA || path.join(os.tmpdir(), 'onebook-dev2');
fs.mkdirSync(dataDir, { recursive: true });
const env = {
  SystemRoot: process.env.SystemRoot, windir: process.env.windir, ComSpec: process.env.ComSpec,
  TEMP: process.env.TEMP, TMP: process.env.TMP, PATH: process.env.PATH,
  APPDATA: process.env.APPDATA, LOCALAPPDATA: process.env.LOCALAPPDATA, USERPROFILE: process.env.USERPROFILE,
  ProgramData: process.env.ProgramData, NUMBER_OF_PROCESSORS: process.env.NUMBER_OF_PROCESSORS,
 ONEBOOK_DATA_DIR: dataDir, ELECTRON_ENABLE_LOGGING: '1',
};
const port = process.env.YD_PORT || '9335';
console.log('env keys:', Object.keys(env).join(','));
const child = spawn(electron, ['.', `--remote-debugging-port=${port}`], { cwd: path.join(__dirname, '..'), env, stdio: ['ignore', 'pipe', 'pipe'] });
child.stdout.on('data', d => process.stdout.write('[out] ' + d.toString()));
child.stderr.on('data', d => process.stdout.write('[err] ' + d.toString()));
child.on('exit', (code, sig) => console.log('EXIT', code, sig));
child.on('error', (e) => console.log('SPAWN ERROR', e.message));
setTimeout(async () => {
  console.log('--- startup.log ---');
  try { console.log(fs.readFileSync(path.join(dataDir, 'startup.log'), 'utf8')); } catch (e) { console.log('(no startup.log)'); }
  try {
    const list = await (await fetch(`http://127.0.0.1:${port}/json/list`)).json();
    console.log('--- debug targets ---');
    for (const t of list) console.log(t.type, '|', t.title, '|', t.url.slice(0, 90));
  } catch (e) { console.log('debug port not reachable:', e.message); }
  try { child.kill(); } catch (_) {}
  setTimeout(() => process.exit(0), 600);
}, 7000);
