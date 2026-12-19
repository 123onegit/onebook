# ONEBOOK（一书）阅读器 · Windows 桌面版

Electron 32 + 原生 HTML / CSS / JS，主进程负责文件、网络与数据，渲染层通过 `window.api.call` 调用。

## 使用

```bash
npm install
npm start            # 启动应用
npm test             # 核心逻辑离线自测（不依赖 Electron，31 项）
npm run build        # 打包 NSIS 安装包 + 便携版到 release/
npm run build:dir    # 仅生成未打包目录
npm run icon         # 重新生成 build/icon.ico 与 icon.png
```

- 数据目录：`%APPDATA%\OneBookDesktop`（可用环境变量 `ONEBOOK_DATA_DIR` 覆盖）。
- 产物命名：`ONEBOOK-<version>-setup.exe`、`ONEBOOK-<version>-portable.exe`。
- 版本号在 `package.json` 的 `version` 中修改。

完整说明见 [../../docs/guides/building.md](../../docs/guides/building.md)，架构见 [../../docs/architecture/desktop.md](../../docs/architecture/desktop.md)。

## 目录

```
src/main/       主进程：main.js、store.js、sources.js、rule-engine.js、httpclient.js、
                importer.js、epub.js、textutil.js、backup.js、downloader.js、
                wifitransfer.js、plugins.js、net-helper.js、preload.js
src/renderer/   渲染层：index.html、css/app.css、css/reader.css、
                js/{app,shelf,store,search,bookdetail,reader,mine,importcenter,ui,icons}.js
scripts/        make-icon.js
build/          icon.ico / icon.png（electron-builder 资源与窗口图标）
test/           run-tests.js、mock-server.js 等
```
