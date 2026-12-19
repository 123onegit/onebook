# Windows 桌面版架构

Electron 32 应用：主进程负责全部文件、网络与数据逻辑，渲染层是没有框架与构建步骤的原生 DOM 单页应用。源码在 `apps/desktop/`。

## 进程边界

```
┌──────────────────────────── 主进程 src/main/ ────────────────────────────┐
│ main.js          窗口 · 菜单 · IPC（api:call / api:pathForFile）          │
│ store.js         本地 JSON 仓库（userData/store）                         │
│ sources.js       书源仓储：搜索 / 发现 / 详情 / 目录 / 正文 / 测试        │
│ rule-engine.js   规则引擎（cheerio + Node vm，语义对齐 Android）          │
│ httpclient.js    HTTP 客户端与错误归类                                    │
│ importer.js      本地书导入 · 去重 · 元数据    epub.js · textutil.js      │
│ backup.js        备份导出 / 恢复               downloader.js 全本下载        │
│ wifitransfer.js  局域网 Wi-Fi 传书（默认 :8787）  plugins.js 插件管理        │
│ net-helper.js    java.ajax 的同步子进程桥                                 │
└──────────────────────────────────────────────────────────────────────────┘
                     ▲  contextBridge：window.api.call(method, ...args)
                     │  （contextIsolation 开启，渲染层无 Node 权限）
┌──────────────────────────── 渲染层 src/renderer/ ─────────────────────────┐
│ app.js       外壳：启动、侧栏导航、路由、拖拽导入、合规提示                 │
│ shelf.js     书架      store.js    书城 + 书源管理 + 书源编辑 / 三段测试     │
│ search.js    多源搜索  bookdetail.js 详情 · 书源切换 · 目录                 │
│ reader.js    阅读器    importcenter.js 导入中心 · 冲突选择 · Wi-Fi 传书      │
│ mine.js      我的 · 笔记与书签 · 插件管理 · 朗读设置 · 合规                 │
│ ui.js · icons.js  基础组件与图标集（路径与 Android drawable 一致）          │
└──────────────────────────────────────────────────────────────────────────┘
```

- `preload.js` 只暴露 `window.api.call(method, ...args)` 与文件路径辅助，所有能力经 `ipcMain.handle('api:call')` 分发。
- 页面在 `App.pages` 注册，`App.show(name, params)` 负责历史栈与渲染；阅读器渲染在独立的 `#reader-root` 全屏视图中。
- `index.html` 设置了 CSP：脚本仅限 `'self'`，图片允许 `data:` / `blob:`。

## 主进程模块

| 模块 | 职责 |
| --- | --- |
| `main.js` | 窗口与图标、菜单、全部 IPC 方法（书源、导入、阅读、备份、插件、设置等）、下载任务与取消、封面缓存 |
| `store.js` | 本地 JSON 仓库：书籍、章节索引、进度、标注、书源、绑定、偏好；`userData/store` 内持久化 |
| `sources.js` | 书源解析、URL 模板、搜索、发现页、详情、目录、正文、三段测试、健康度记录 |
| `rule-engine.js` | 规则求值：默认规则 / CSS / 基础 XPath / JSONPath / `@js` / `{{模板}}` / `##` 替换 / `\|\|` / `&&`；JS 使用 Node `vm`，宿主能力由 cheerio 实现 |
| `net-helper.js` | `java.ajax` 同步请求桥：脚本中断 → 子进程 HTTP → 重放脚本（与 Android「中断 → OkHttp → 重放」同构） |
| `httpclient.js` | 请求选项解析（method / body / headers / charset / webView 判定）、超时、编码解码、错误归类 |
| `importer.js` · `epub.js` · `textutil.js` | TXT / EPUB 解析、编码探测、章节切分、分片存储、去重、元数据与重新切分 |
| `backup.js` | 备份导出与恢复（与 Android 的 zip 结构互通） |
| `downloader.js` | 逐章抓取 / 复用缓存，拼成 UTF-8 TXT；默认保存到「下载/ONEBOOK」目录（弹出保存对话框） |
| `wifitransfer.js` | 临时 HTTP 上传页（默认端口 8787），接收 TXT / EPUB / JSON 后交给统一导入流程 |
| `plugins.js` | 内置插件（`tts`、`source`、`download`、`local_import`、`backup`）与扩展书源插件包 |
| `main.js` 中的 `initCore()` | 只在启动时创建 `Store`、`SourceRepository`、`PluginManager`、`Library`、`WifiTransferServer` 五个对象 |

## 数据目录

- 默认 `%APPDATA%\OneBookDesktop`，可用环境变量 `ONEBOOK_DATA_DIR` 覆盖（测试用它隔离数据）。
- `startup.log` 只记录主进程未捕获异常，不离开本机。
- 备份包、下载的 TXT 由用户选择保存位置，应用不保留副本。

## 与 Android 版的对应关系

| 概念 | Android | Desktop |
| --- | --- | --- |
| 内容存储 | Room `onebook.db` + 文件 | `store` 目录下的 JSON + 文件 |
| 书源规则 | `RuleEngine.kt`（QuickJS） | `rule-engine.js`（Node `vm`） |
| 同步 ajax 桥 | 抛中断 → Kotlin 侧 OkHttp → 重放 | 抛中断 → 子进程 HTTP → 重放 |
| DOM 桥 | Jsoup | cheerio |
| 数据模型 | 7 张表 | 同构的 JSON 集合（书籍、章节、进度、标注、书源、绑定） |
| 听读 | 系统 `TextToSpeech` | 渲染层 `speechSynthesis` |
| 下载全书 | MediaStore → `Download/ONEBOOK/` | 保存对话框 → 默认「下载/ONEBOOK」 |

行为以 Android 版为准；规则引擎改动需同时在两侧实现并补测试。

## 测试

`npm test`（`test/run-tests.js`）不依赖 Electron：

- 启动 `test/mock-server.js` 子进程作为本地 mock 书源站点（供同步 `java.ajax` 访问）。
- 直接加载主进程纯 Node 模块（`rule-engine`、`sources`、`importer`、`store`、`plugins`、`backup`、`downloader`、`epub`、`textutil`），用 `ONEBOOK_DATA_DIR` 指向临时目录隔离数据。
- 覆盖：规则各语法与上下文、书源解析 / 搜索 / 目录 / 正文 / 发现页 / 三段测试 / 健康度、TXT 与结构化导入、冲突策略、重新切分、嗅探、下载全书、备份恢复、插件安装卸载，共 31 项断言。
- 可选 `ONEBOOK_REAL_SOURCES=书源1.json;书源2.json` 追加真实站点测试。

## 打包

`package.json` 的 `build` 字段配置 electron-builder：Windows x64 NSIS 安装包（`ONEBOOK-<version>-setup.exe`）与便携版（`ONEBOOK-<version>-portable.exe`），输出到 `release/`。图标由 `npm run icon` 生成到 `build/icon.ico` 与 `icon.png`。
