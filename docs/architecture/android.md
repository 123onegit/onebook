# Android 客户端架构

Kotlin 2.2 · Android Gradle Plugin 8.13 · Gradle 8.13 · minSdk 26 / targetSdk 35 · 单 `:app` 模块 · 无 Compose / RN / WebView。

![Android 客户端架构](diagrams/android-architecture.svg)

## 模块划分

源码根：`apps/android/app/src/main/java/com/onebook/reader/`

| 包 | 职责 | 关键类 |
| --- | --- | --- |
| （根） | 应用入口与主容器 | `App`、`MainActivity` |
| `reader/` | 自绘阅读器 | `ReaderView`、`ReaderFragment`、`ReaderConfig`、`PageSplitter`、`TocAdapter`、`BookmarkAdapter` |
| `source/` | 书源模型、引擎与仓储 | `BookSource`、`RuleEngine`、`SourceHttp`、`SourceRepository`、`SearchManager`、`SourceTester`、`SourceExplore`、`SourceImportManager`、`SourceContentProvider` |
| `content/` | 导入、内容抽象、下载、备份、传书 | `BookContentProvider`、`LocalContentProvider`、`ImportManager`、`TxtParser`、`EpubParser`、`BookDownloader`、`BackupManager`、`WifiTransferServer` |
| `tts/` | 系统 TTS 听读 | `TtsManager`、`ScriptDirector`、`TtsModels`、`TtsSettingsActivity` |
| `plugin/` | 插件管理 | `PluginManager` |
| `data/` | 持久化 | `AppDatabase`、`Entities`、`Daos`、`Prefs`、`SecureStore` |
| `ui/shelf/` | 书架 | `ShelfFragment`、`ShelfAdapter` |
| `ui/sources/` | 书城与书源管理 | `SourcesFragment`；书源编辑、搜索、书籍详情页面在 `source/` 包：`SourceEditActivity`、`SearchActivity`、`BookDetailActivity` |
| `ui/mine/` | 我的、笔记与书签 | `MineFragment`、`NotesActivity` |
| `ui/common/` | 导入中心、下载进度框、封面、通用组件 | `ImportCenterActivity`、`ImportFlow`、`BookDownloadDialog`、`CoverArt`、`RemoteCover`、`Ui` |
| `ui/plugin/` | 插件中心 | `PluginCenterActivity` |

布局、图标、颜色、主题与文案在 `app/src/main/res/`（`colors.xml` 中的颜色 token 与官网、桌面版一致）。

## 启动与导航

- `App.onCreate` 只创建 `AppDatabase`、`Prefs`、`SourceRepository`、`PluginManager`；`ImportManager`、`BackupManager`、`TtsManager`、`SourceImportManager`、`SearchManager`、`SourceContentProvider`、`BookDownloader`、`LocalContentProvider`、`WifiTransferServer` 均为 `by lazy`，首次使用时初始化。
- `MainActivity` 是唯一 Activity，承载三个常驻 Tab Fragment（书架、书城、我的）：`add / show / hide` 切换并缓存实例，切 Tab 不重建视图。
- 应用内可启动的独立页面（导入中心、笔记与书签、插件中心、书源编辑、搜索、书籍详情、朗读设置）均 `exported=false`，由 `MainActivity` 或 Fragment 显式启动。
- 对外入口：`MAIN/LAUNCHER`；`VIEW`（`content://`、`file://` 的 `text/plain`、`application/epub+zip`、`application/octet-stream`）；`SEND`（`text/plain`，用于接收分享的书源 / 书籍 JSON）。

## 界面层要点

- **书架**：三列封面墙 / 列表两种布局；「继续阅读」卡；筛选（全部 / 本地 / 书源）与排序；长按菜单（置顶、删除、切换书源等）；封面使用按字节计量的 `LruCache`，书源封面异步加载并带 `view.tag` 防错位。
- **书城**：聚合所有启用且带发现页的书源，支持书源筛选、栏目筛选、换一批；点卡片进入 `BookDetailActivity`（详情、目录、加入书架 / 开始阅读、书源切换）。
- **阅读器**：见 [reader-engine.md](reader-engine.md)。阅读器顶栏仅保留返回、书名、书内搜索、下载全书；底栏目录、书签、自动阅读、亮度、更多；朗读为右下角悬浮圆钮，随工具栏显隐。
- **我的**：本地数据状态条、笔记与书签入口（实时统计书签 / 划线 / 想法数量）、插件管理（已启用 x/y）、朗读设置、备份与恢复、关于与合规。
- **设置面板**：`sheet_reader_settings.xml`，包含进度（上一章 / 进度条 / 下一章）、字号、字体、行距、段距、页边距、主题亮度、翻页方式、左手模式、自动阅读与语速、标注显隐、书内搜索、书源切换、下载全书、朗读引擎。

界面约定：不加灰色描边分隔线，只用底色与白卡建立层级；颜色统一取 `colors.xml` 的 token；四套阅读主题为白 `#FFFFFF`、绿 `#E8F0E4`、黄 `#F4EDD0`、黑 `#1A1A1A`。

## 能力层协作

| 能力 | 入口 | 协作方式 |
| --- | --- | --- |
| 本地导入 | 书架导入、导入中心、`VIEW` / `SEND`、Wi-Fi 传书 | `ImportFlow` 先嗅探文件类型，再分发到 `ImportManager`（电子书）或 `SourceImportManager`（书源 / 书籍 JSON） |
| 书源搜索加书 | 书城、搜索页、书架空态 | `SearchManager` 并发调用各书源，`SourceRepository` 合并为统一书籍并保存书源绑定 |
| 阅读 | 书架 / 书城 / 书签 / 笔记 | `ReaderFragment` 只依赖 `BookContentProvider`；书源书未缓存章节由 `SourceContentProvider` 调 `SourceRepository.content()` |
| 下载全书 | 阅读器顶栏下载按钮 | `BookDownloader` 逐章走 `SourceContentProvider` 并复用缓存，`BookDownloadDialog` 展示进度 |
| 备份 | 我的 → 备份与恢复 | `BackupManager` 读 Room 与文件，打包为单个 zip；恢复时按 `schemaVersion` 迁移 |
| 听读 / 自动阅读 | 悬浮朗读钮、底栏自动阅读 | `TtsManager` 与 `ReaderFragment` 通过回调同步整段高亮、自动翻屏与进度 |

完整的表结构与文件布局见 [data-model.md](data-model.md)，书源规则细节见 [source-engine.md](source-engine.md) 与 [../guides/book-sources.md](../guides/book-sources.md)。

## 插件门控

`PluginManager` 提供 `isEnabled(id)`；各入口在展示或执行前检查对应插件：

| 插件 id | 门控点 |
| --- | --- |
| `tts` | 悬浮朗读钮显隐、选句朗读、我的页朗读设置 |
| `source` | 书城 Tab、搜索、书源导入、书源书阅读与切换书源 |
| `download` | 阅读器「下载全书」与 `BookDownloader` |
| `local_import` | 导入入口、`ImportFlow` 本地导入、导入中心 |
| `backup` | 备份导出 / 恢复入口与备份包分支 |

扩展书源插件包的安装、启停与卸载见 [../guides/plugins.md](../guides/plugins.md)。

## 并发与性能

- 数据库与文件操作用 `Dispatchers.IO`；书架派生数据用协程并发查询，新一次刷新会取消上一次任务。
- 章节正文按需缓存：本地书在导入时分片落盘并建立索引；书源书读过或下载后落盘，再次打开直接读文件。
- 封面与远程封面都有内存缓存；列表刷新使用 `DiffUtil`（书架支持进度 payload 局部更新）。
- 书源健康探测最多 2 并发，单个请求有超时；书城按书源并发拉取、流式追加。
- 发布构建关闭 R8 / 资源压缩，原因见 [README.md](README.md) 的「关键架构决策」。

## 权限与外部边界

只申请 `INTERNET` 与 Android 9 及以下的 `WRITE_EXTERNAL_STORAGE`；系统 TTS 通过 `<queries>` 声明 `TTS_SERVICE` 可见性。网络请求只发往书源里填写的域名与封面地址。详见 [../privacy.md](../privacy.md)。
