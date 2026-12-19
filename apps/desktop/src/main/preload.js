'use strict';
/** preload：通过 contextBridge 暴露最小 API 面（contextIsolation 开启，渲染层无 Node 权限） */
const { contextBridge, ipcRenderer } = require('electron');

const listeners = new Map();
function on(channel, cb) {
  if (!listeners.has(channel)) {
    const set = new Set();
    listeners.set(channel, set);
    ipcRenderer.on(channel, (_e, payload) => { for (const fn of set) { try { fn(payload); } catch (err) { console.error(err); } } });
  }
  const set = listeners.get(channel);
  set.add(cb);
  return () => set.delete(cb);
}

contextBridge.exposeInMainWorld('api', {
  call(method, ...args) { return ipcRenderer.invoke('api:call', method, args); },
  on,
  pathForFile(file) { return ipcRenderer.invoke('api:pathForFile', file); },
});
