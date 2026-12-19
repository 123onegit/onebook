const Module = require('module');
const orig = Module._load;
const stub = {
  app: { setPath(){}, getPath(){ return require('os').tmpdir(); }, getVersion(){ return '0.1.0'; }, whenReady(){ return new Promise(()=>{}); }, requestSingleInstanceLock(){ return false; }, quit(){ console.log('quit called'); }, on(){}, isPackaged: false },
  BrowserWindow: class {}, ipcMain: { handle(){} }, dialog: {}, shell: {}, Menu: { buildFromTemplate(){ return {}; }, setApplicationMenu(){} }, nativeImage: {}, clipboard: {},
};
Module._load = function (request, parent, isMain) { if (request === 'electron') return stub; return orig.apply(this, arguments); };
try { require('../src/main/main.js'); console.log('main.js loaded OK'); } catch (e) { console.error('LOAD ERROR:', e); }
process.exit(0);
