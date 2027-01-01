# ONEBOOK（一书）阅读器

**现代化简约电子书阅读器** —— 界面干净克制，插件功能丰富：导入 TXT / EPUB，用自己的书源找书。不登录，不卖书，不推内容，所有数据留在本机。

Android 8.0+（v0.3.4）· Windows 10 / 11（v0.3.4）· Apache-2.0 License

GitHub 仓库：[123onegit/onebook](https://github.com/123onegit/onebook) · 官方网站：[onebookreader.click](https://onebookreader.click/)

## 它是什么

ONEBOOK 是一款现代化简约的电子书阅读器，内置丰富的插件功能：

- **本地导入** TXT / EPUB，自动识别 UTF-8、GBK 等编码并按章节切分；支持选文件、扫描文件夹、Wi-Fi 传书，也能从文件管理器或其他应用直接「用 ONEBOOK 打开」。
- **书源** 兼容开源阅读（Legado）格式的 JSON 规则，由你自行导入与维护；导入后自动检测可用状态，搜索、目录、正文三段可单独测试。书城聚合所有可用书源的发现页。
- **自研阅读器** Canvas 自绘排版，进度按字符位置锚定 —— 改字号、换主题、重新分页都不丢位置。默认上下连续滚动，另有覆盖、左右滑动、无动画三种翻页；四套纸色主题。
- **听读与自动阅读** 调用系统离线 TTS，整段高亮跟随，语速 0.25–3×；自动阅读按段落推进，也可 0.25–3× 调速。
- **下载全书** 书源书籍逐章缓存并导出为 TXT 到 `Download/ONEBOOK/`，之后断网也能读。
- **书签 · 划线 · 想法** 统一汇总在「笔记与书签」，点击直达原文位置；整库可备份为单个 zip。
- **丰富的插件功能** 有声朗读、书源、离线下载、本地导入、数据备份五个内置插件可按需独立开关，每个模块都能单独关掉；扩展插件是一个 JSON 文件，导入后即可补上一组书源。
- **三无** 无账号、无广告 / 无书城、无遥测。没有统计埋点，没有崩溃上报，网络请求只发往你在书源里填写的域名。

仓库同时包含 **Windows 桌面版**（Electron，核心功能与 Android 版对齐）、**macOS 原生版**（SwiftUI，与 iOS 共用核心源码，`apps/macos`）、**HarmonyOS NEXT 版**（ArkTS / ArkUI，P0 核心闭环，`apps/harmony`）和 **官网静态站点** 的完整源码。

**书源下载推荐**：[gooj.top](https://gooj.top/) —— 第三方小说书源下载与可用性检测站点。书源由该站独立维护，与本项目无隶属关系，请自行甄别并合法使用。

## 下载

| 平台 | 文件 | 版本 | 大小 |
| --- | --- | --- | --- |
| Android 8.0+ | [`onebook-0.3.4.apk`](apps/web/download/onebook-0.3.4.apk) | v0.3.4 | 30.0 MB |
| Windows 10 / 11（x64）安装版 | [`onebook-0.3.4-setup.exe`](apps/web/download/onebook-0.3.4-setup.exe) | v0.3.4 | 96.6 MB |
| Windows 10 / 11（x64）便携版 | [`onebook-0.3.4-portable.exe`](apps/web/download/onebook-0.3.4-portable.exe) | v0.3.4 | 96.5 MB |
| macOS 14+（arm64 + x86_64） | [`onebook-0.3.5-macos-universal.dmg`](https://github.com/123onegit/onebook/releases/download/macos-v0.3.5/onebook-0.3.5-macos-universal.dmg) · [`.zip`](https://github.com/123onegit/onebook/releases/download/macos-v0.3.5/onebook-0.3.5-macos-universal.zip) | v0.3.5 | 25.0 MB |
| HarmonyOS NEXT（API 12+） | 源码见 `apps/harmony`，用 DevEco Studio 编译 HAP（详见 `apps/harmony/README.md`） | v0.3.5 | — |

下载页：`apps/web/download.html`。Windows 版为开源构建，未做商业代码签名，首次运行若出现「未知发布者」提示，选择「更多信息 → 仍要运行」。macOS 版同样未签名未公证，首次打开若提示「已损坏」或「无法验证开发者」，请在终端执行 `xattr -cr /Applications/ONEBOOK.app` 后再打开（或右键 → 打开）。

SHA-256：

- Android APK：`D1750918E3DB1A918326AB7BDFEDB879EE359CD0A950B46AA80561C82B29DD9E`
- Windows 安装版：`928D16A4FD5BEF25F2D4B184FA4D91F08BCCD037D7FC5DFA1C92E76F6B652217`
- Windows 便携版：`4BB49E6D3D96F73AF0B8B631A7FAC7084E277FD9FCFCF7B4C29B35695EBC51DF`

## 导入教程

### 一、导入本地书籍（TXT / EPUB）

**Android**

1. 打开书架，点右上角「导入」（书架为空时点「导入书籍 / 书源」），进入导入中心。
2. 选择导入方式：
   - **选择文件**：从系统文件选择器挑选 `.txt` / `.epub` 文件（可多选）。
   - **扫描文件夹**：选中整个文件夹，自动检索其中的 txt / epub / 书源 json 并批量导入。
   - **Wi-Fi 传书**：手机与电脑连同一 Wi-Fi，在电脑浏览器打开页面显示的地址，把文件拖进去或点击上传。
3. 导入时自动识别编码（UTF-8 / GBK / GB18030 / UTF-16）并按章节切分；完成后书籍出现在书架，点开即可阅读。失败的任务可在导入中心「最近导入任务」里点击重试。
4. 也可以在文件管理器、微信等应用里对文件选择「用其他应用打开 → ONEBOOK」，直接交给应用导入。

**Windows 桌面版**

1. 点书架右上角「导入」（空书架点「导入书籍 / 书源」）进入「导入中心」，点「选择文件」多选 TXT / EPUB；或用「扫描文件夹」批量导入；也可以直接把文件拖进窗口。
2. 导入完成后书籍自动上架书架。遇到同名书籍会询问跳过、保留副本等处理方式。

### 二、导入书源并找书

书源是兼容开源阅读（Legado）格式的 JSON 规则，应用不内置任何书源。可到 [gooj.top](https://gooj.top/) 等第三方站点下载书源文件（`.json` / `.txt` / `.zip`），再按下面步骤导入。

**Android**

1. 点底部「书源」Tab（页面顶部为「书城 / 书源管理」），点右上角「导入书源」（还没有书源时，空态页也有「导入书源」按钮），选择本地书源文件。书源文件里如果附带书籍，会自动上架到书架。
2. 导入后自动检测书源状态：待检测 → 检测中 → 健康 / 偏慢 / 失败。点击状态标签可对单个书源「运行三段测试（搜索 → 目录 → 正文）」，查看每段的结果与耗时。
3. 找书：
   - 点右上角「多源搜索」输入书名或作者，已启用的书源会并发检索，结果按「书名 + 作者」合并；点结果查看详情后「加入书架」或「开始阅读」。
   - 或在「书城」按书源 / 栏目浏览各书源的发现页，「换一批」翻页，点卡片直达详情。
   - 也可在书源列表中点某个书源的菜单「用此书源搜索书籍」，只用这一个源搜索。
4. 阅读书源书籍时，可在阅读设置里「切换书源」，切换后按章节标题 / 百分比同步阅读进度；「下载全书」会把所有章节缓存并导出 TXT 到 `Download/ONEBOOK/`。

**Windows 桌面版**

1. 在左侧「书源管理」或「书城」页点右上角「导入书源」，选择本地 `.json` / `.txt` / `.zip` 书源文件；导入后自动检测状态，文件内含书籍时会自动上架。
2. 找书：点右上角搜索进行多源搜索，或在书源菜单选「用此书源搜索书籍」；点结果查看目录后加入书架。
3. 阅读中同样支持「切换书源」与「下载全书」（默认导出到「下载/ONEBOOK」）。

> 书源规则由使用者自行导入与维护；请确保来源合法，勿用于破解 DRM 或绕过付费墙。书源 JSON 字段与规则语法见 [docs/guides/book-sources.md](docs/guides/book-sources.md)。

## 架构

![整体架构](docs/architecture/diagrams/system-overview.svg)

- `apps/android`：Kotlin · 原生 View · 单 Activity + Fragment · Room · QuickJS · OkHttp · Jsoup
- `apps/desktop`：Electron 32 · 主进程（Node）· 原生 DOM 渲染层
- `apps/ios` · `apps/macos`：SwiftUI 原生端，共享 `apps/ios/ONEBOOK` 核心源码（规则引擎 / 书源 / 朗读 / mili），JSON 文件存储
- `apps/harmony`：ArkTS / ArkUI · HarmonyOS NEXT（P0 核心闭环）
- `apps/web`：原生 HTML / CSS / JS 静态站点

各端共用同一套分层：**界面层 → 能力层（导入 / 书源 / 听读 / 插件）→ 内容抽象 `BookContentProvider` → 数据层（Room / 本地 JSON 仓库）**。完整架构图与设计决策见 [docs/architecture/README.md](docs/architecture/README.md)；macOS 原生版（复用 iOS 核心、mili 通用静态库、CI 构建）见 [docs/architecture/macos.md](docs/architecture/macos.md)。

## 仓库结构

```
.
├── apps/
│   ├── android/                 Android 客户端（Kotlin · 单 :app 模块）
│   │   ├── app/src/main/java/com/onebook/reader/
│   │   │   ├── reader/          自绘阅读器（ReaderView / ReaderFragment / PageSplitter）
│   │   │   ├── source/          书源模型、规则引擎、HTTP、仓储、搜索、测试、导入
│   │   │   ├── content/         导入、内容抽象、下载全书、备份、Wi-Fi 传书
│   │   │   ├── tts/             系统 TTS 听读
│   │   │   ├── plugin/          插件管理
│   │   │   ├── data/            Room 数据库、Prefs、SecureStore
│   │   │   └── ui/              书架、书城、我的、导入中心、插件中心
│   │   └── app/src/main/res/    布局、图标、主题、文案
│   │
│   ├── desktop/                 Windows 桌面版（Electron 32）
│   │   ├── src/main/            主进程：存储、书源仓储、规则引擎、HTTP、导入、备份、下载、传书
│   │   ├── src/renderer/        渲染层：书架、书城、书源管理、阅读器、我的
│   │   ├── scripts/             图标生成脚本
│   │   └── test/                核心逻辑离线自测（31 项）
│   │
│   ├── ios/                     iOS 原生版（SwiftUI；ONEBOOK/ 为共享核心与界面，native/ 为 mili 引擎）
│   ├── macos/                   macOS 原生版（SwiftUI 桌面界面 Mac*.swift，XcodeGen 复用 ios/ONEBOOK 核心）
│   ├── harmony/                 HarmonyOS NEXT 版（ArkTS / ArkUI；entry/ 工程 + tools/ 离线逻辑测试）
│   └── web/                     官网静态站点（HTML + CSS + 原生 JS）
│       └── download/            Android APK · Windows 安装版 / 便携版（v0.3.4）
│
├── docs/
│   ├── architecture/            架构文档与架构图（diagrams/*.svg）
│   ├── guides/                  构建、书源格式、插件、截图索引
│   ├── assets/brand/            LOGO 源文件、各尺寸导出、社交预览图、品牌规范
│   ├── assets/screenshots/      网站截图（桌面端 / 移动端）与界面示意
│   ├── privacy.md               数据与隐私
│   └── faq.md                   常见问题
│
├── .github/                     Issue / PR 模板、CI
├── README.md · README.en.md
├── CHANGELOG.md · CONTRIBUTING.md · SECURITY.md · LICENSE
```

## 快速开始

```bash
# Android —— 需要 JDK 17 与 Android SDK Platform 35
cd apps/android
./gradlew :app:assembleDebug          # Windows: gradlew.bat :app:assembleDebug
# 产物：app/build/outputs/apk/debug/app-debug.apk

# Windows 桌面版 —— 需要 Node.js 20+
cd apps/desktop
npm install
npm start                             # 启动 Electron 应用
npm test                              # 核心逻辑离线自测（31 项）
npm run build                         # 打包到 apps/desktop/release/

# macOS 原生版 —— 需要 macOS + XcodeGen（mili 通用库与打包步骤见 docs/guides/building.md；CI 产物见 Release macos-v0.3.5）
cd apps/macos
xcodegen generate                     # 引用 ../ios/ONEBOOK 核心源码，见 project.yml

# HarmonyOS NEXT 版 —— 用 DevEco Studio 5.0.5+ 打开 apps/harmony 编译 HAP；无需 SDK 的离线逻辑测试：
cd apps/harmony/tools/logic-test && npm install && node run.mjs

# 官网 —— 纯静态站点
cd apps/web
python -m http.server 8080            # 打开 http://localhost:8080
```

发布构建需要你自己的签名：复制 `apps/android/keystore.properties.example` 为 `keystore.properties` 并填入 keystore 信息，然后执行 `./gradlew :app:assembleRelease`；未提供时产出未签名 APK。详见 [docs/guides/building.md](docs/guides/building.md)。

## 文档

| 文档 | 内容 |
| --- | --- |
| [docs/README.md](docs/README.md) | 文档总索引与推荐阅读顺序 |
| [docs/architecture/README.md](docs/architecture/README.md) | 整体架构、设计原则、分层、关键架构决策 |
| [docs/architecture/android.md](docs/architecture/android.md) | Android 模块划分、启动与导航、界面与能力协作、插件门控 |
| [docs/architecture/macos.md](docs/architecture/macos.md) | macOS 原生版：复用 iOS 核心的方式、`Mac*.swift` 界面层、存储备份、朗读与 mili 静态库、CI 构建与发布 |
| [docs/architecture/desktop.md](docs/architecture/desktop.md) | Windows 版进程边界、主进程模块、与 Android 的对应、测试架构 |
| [docs/architecture/reader-engine.md](docs/architecture/reader-engine.md) | 阅读链路：内容抽象、排版配置、ReaderView、自动阅读与听读、进度回写 |
| [docs/architecture/source-engine.md](docs/architecture/source-engine.md) | 书源引擎：调度、URL 模板、HTTP、规则求值、发现页、健康度 |
| [docs/architecture/data-model.md](docs/architecture/data-model.md) | 七张表、关系、文件布局、备份格式与数据生命周期 |
| [docs/guides/building.md](docs/guides/building.md) | 各端（Android / Windows / iOS / macOS / HarmonyOS / 官网）的环境要求、构建、签名、测试与发布检查清单 |
| [docs/guides/book-sources.md](docs/guides/book-sources.md) | 书源 JSON 字段、规则语法支持范围、不支持的能力 |
| [docs/guides/plugins.md](docs/guides/plugins.md) | 内置插件开关与扩展书源插件包格式 |
| [docs/guides/screenshots.md](docs/guides/screenshots.md) | 截图与品牌素材索引 |
| [docs/assets/brand/README.md](docs/assets/brand/README.md) | LOGO 源文件、配色、字体与使用规范 |
| [docs/privacy.md](docs/privacy.md) | 数据与隐私、权限清单、合规边界 |
| [docs/faq.md](docs/faq.md) | 使用与开发常见问题 |
| [CHANGELOG.md](CHANGELOG.md) · [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) | 版本记录、贡献指南、安全说明 |

## 书源与合规

- 本仓库 **不包含任何书源地址、书籍内容或书籍封面**；官网与文档中的书名、作者、封面、书源名称均为示意内容。
- 书源是通用的网页 / 文本解析规则，由使用者自行导入与维护。请确保来源合法，并遵守目标网站的使用条款与所在地法律法规。
- 不破解 DRM，不绕过付费墙。请仅导入、下载与阅读你拥有合法权利或已获授权的内容。
- 首次启动会展示「版权与合规提示」，确认知悉后方可使用。

## 贡献

欢迎提交 Issue 与 Pull Request。请先阅读 [CONTRIBUTING.md](CONTRIBUTING.md)。安全相关问题请按 [SECURITY.md](SECURITY.md) 的方式反馈。

## 许可

[Apache License 2.0](LICENSE) © 2026 ONEBOOK contributors
