# 架构总览

ONEBOOK（一书）阅读器由多个可独立构建的应用（`apps/android`、`apps/desktop`、`apps/ios`、`apps/macos`、`apps/harmony`、`apps/web`）和一套贯穿各端的产品原则组成。没有自有后端，没有账号体系；书架、进度、标注、书源与设置全部保存在本机。

![ONEBOOK 整体架构](diagrams/system-overview.svg)

## 设计原则

1. **本地优先**：所有业务数据只写本机存储；网络只在用户配置的书源或主动操作时发生。
2. **内容与工具分离**：应用不内置书源与书籍；官网、文档、截图中的书名、作者、封面、书源名均为示意内容。
3. **阅读内核不感知来源**：本地书与书源书通过同一个 `BookContentProvider` 接口提供目录与章节正文，共用排版、进度与标注逻辑。
4. **进度按字符位置锚定**：`charOffset` 是进度的唯一锚点；改字号、换主题、重新分页、切换书源后都能回到原句。
5. **模块可关闭**：朗读、书源、离线下载、本地导入、备份是五个可独立启停的插件，关闭即切断对应入口与外部访问。
6. **各端规则语义对齐**：Android、Windows、iOS / macOS（共用同一套 Swift 核心）与 HarmonyOS 各自实现同一套书源规则求值语义，测试用例与错误提示保持一致。

## 分层

```
┌────────────────────────────────────────────────────────────────────┐
│ 界面层   ui/ · reader/（Android）       renderer/js/（Desktop）     │
│          书架 · 书城 · 阅读器 · 我的 · 导入中心 · 插件中心 · 设置   │
├────────────────────────────────────────────────────────────────────┤
│ 能力层   content/（导入·下载·备份·传书·内容抽象实现）              │
│          source/（书源仓储·规则引擎·HTTP·搜索·测试·导入）          │
│          tts/（系统听读）  plugin/（插件开关）                      │
├────────────────────────────────────────────────────────────────────┤
│ 内容抽象 BookContentProvider                                        │
│          LocalContentProvider（本地书）                             │
│          SourceContentProvider（书源书：缓存命中即离线）            │
├────────────────────────────────────────────────────────────────────┤
│ 数据层   Room onebook.db · Prefs · 章节分片 · 正文缓存文件          │
│          （Desktop 为本地 JSON 仓库 + 同样的文件布局语义）          │
└────────────────────────────────────────────────────────────────────┘
         │ 只通过用户配置的边界访问外部
         ▼
   用户书源站点 · 系统 TTS · SAF / MediaStore · 局域网 Wi-Fi 传书 · 用户主动导出
```

## 各端应用

| 应用 | 目录 | 技术栈 | 架构文档 |
| --- | --- | --- | --- |
| Android 客户端 | `apps/android` | Kotlin 2.2 · View 体系 · Room · QuickJS · OkHttp · Jsoup | [android.md](android.md) |
| Windows 桌面版 | `apps/desktop` | Electron 32 · 原生 DOM · Node 主进程（cheerio · adm-zip） | [desktop.md](desktop.md) |
| iOS 原生版 | `apps/ios` | SwiftUI · 纯 Foundation 规则引擎 / HTML 解析 · mili Rust 静态库 | [macos.md](macos.md)（共享核心与朗读链路）· [../../apps/ios/README.md](../../apps/ios/README.md) |
| macOS 原生版 | `apps/macos` | SwiftUI + 少量 AppKit（`NSSavePanel` / `NSOpenPanel` / `NSWorkspace`）· XcodeGen 工程 · 复用 `apps/ios/ONEBOOK` 核心 | [macos.md](macos.md) |
| HarmonyOS NEXT 版（P0） | `apps/harmony` | ArkTS / ArkUI · Stage 模型 · NetworkKit · CoreSpeechKit · AVPlayer | [../../apps/harmony/README.md](../../apps/harmony/README.md) |
| 官网 | `apps/web` | 原生 HTML / CSS / JS，无构建步骤；`download/` 存放 Android APK 与 Windows 安装版 / 便携版 | [../guides/building.md#官网](../guides/building.md#官网) |

三端共同的视觉与文案基线：暖纸底 `#F7F5F1`、白卡 `#FFFFFF`、品牌蓝 `#0C7FD9`、正文 `#191919`；界面不画灰色边框线，用底色与白卡区分层级。品牌素材见 [../assets/brand/README.md](../assets/brand/README.md)。

## 核心链路

四条链路覆盖了绝大部分代码，建议按顺序阅读：

| 链路 | 要解决的问题 | 文档 |
| --- | --- | --- |
| 阅读链路 | 一次点击如何变成画布上的文字，排版、翻页、标注、听读如何协同 | [reader-engine.md](reader-engine.md) |
| 书源引擎 | 一条 Legado 规则如何被解析、请求、求值并变成书籍与章节 | [source-engine.md](source-engine.md) |
| 数据模型 | 七张表、文件布局、备份格式与迁移 | [data-model.md](data-model.md) |
| 客户端整体结构 | Android 模块划分、Windows 进程边界、macOS 原生版结构 | [android.md](android.md) · [desktop.md](desktop.md) · [macos.md](macos.md) |

## 关键架构决策

| 决策 | 取舍 |
| --- | --- |
| 原生 View，不引入 Compose / RN / WebView | 包体小、冷启动快、自绘阅读器完全可控；代价是界面代码更接近传统 Android |
| 书源 JS 用 QuickJS（Android）/ Node `vm`（Desktop） | 不依赖 WebView；不支持 `webView`、浏览器验证、`Packages.*` 等能力，并明确报错 |
| 发布包关闭 R8 / 资源压缩 | 避开 QuickJS JS 桥、Gson、OkHttp 的反射与 JNI 风险；开启前需完整回归书源与导入路径 |
| 内容抽象 `BookContentProvider` | 新增内容来源只需实现 `getToc` / `getChapter` / `prefetch` / `invalidate` |
| 书源书按需缓存正文 | 不预下载整本，控制流量与存储；「下载全书」或读过之后可离线阅读 |
| 书源结果按「书名 + 作者」归一 | 搜到一本书可绑定多个书源并切换，进度按章节标题 / 百分比映射 |
| 插件即开关 | 功能门控集中在一个管理器，关闭插件不卸载数据 |
| macOS 版复用 iOS Swift 核心 | `apps/macos/project.yml` 用 XcodeGen 的 `sources: ../ios/ONEBOOK` 白名单引用 11 个共享文件与 mili 权重，书源引擎 / 规则 / 朗读只维护一份源码；代价是共享文件要保持跨平台可编译（`#if os(iOS)`、`canImport(UIKit)` 守卫） |

## 文档导航

- **架构**：[android.md](android.md) · [desktop.md](desktop.md) · [macos.md](macos.md) · [reader-engine.md](reader-engine.md) · [source-engine.md](source-engine.md) · [data-model.md](data-model.md)
- **指南**：[构建与运行](../guides/building.md) · [书源格式](../guides/book-sources.md) · [插件](../guides/plugins.md) · [截图与素材](../guides/screenshots.md)
- **其他**：[数据与隐私](../privacy.md) · [常见问题](../faq.md)
