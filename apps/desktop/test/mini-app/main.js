const fs = require('fs');
const path = require('path');
const { app, BrowserWindow } = require('electron');
const logFile = path.join(__dirname, 'log.txt');
const log = (m) => fs.appendFileSync(logFile, `${new Date().toISOString()} ${m}\n`);
log('main start, node=' + process.versions.node + ' electron=' + process.versions.electron);
app.whenReady().then(() => {
  log('ready');
  const w = new BrowserWindow({ width: 640, height: 420 });
  w.loadURL('data:text/html,<h1>mini ok</h1>');
  log('window created');
});
