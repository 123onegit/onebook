# AcFan 鼻血 漫画阅读器 · iOS 版（原生 SwiftUI，自签安装）

> 以 ONEBOOK iOS 工程骨架（`D:\tool\Yueduqi\app-ios`：XcodeGen + SwiftUI + 自绘弹窗 `appAlert` + GitHub Actions 出未签名 IPA）为基础，
> 按 **PC 版 AcFan 鼻血 漫画阅读器 v1.1.3**（`D:\tool\manwa`）的版式与内容重写的 iOS 漫画阅读器。
> 内容源、动态验证器签名、缓存目录结构、栏目、文案、配色（Logo 橙红 `#EE5A1E` / 浅橙底 `#FFF0E3` / 亮橙 `#FF9E0B` / 页面底 `#F8F4EF`）全部与 PC 版对齐。

- 版本：`1.1.3`（build 1），bundle id `com.acfanbx.reader`，最低 iOS 16.0，iPhone / iPad 通用
- 官网：<https://acfanbx.lol/>（更新检查页 <https://acfanbx.lol/download.html>）
- 内容源：`https://gooj.top/tvb/s/m_fcd68a220a8c06aa/manga`（`/browse`、`/search`、`/detail`、`/pages`、`/i/{hash}`），每条请求实时生成 `X-GJ-Ts / X-GJ-Nonce / X-GJ-Sign`（HMAC-SHA256，±300 秒时间窗）
- 安装包**不内置任何书源**，仅内置这一条统一源地址与对应密钥

## 页面与版式（对照 PC 版侧栏：首页 / 书架 / 缓存 / 我的）

底部 TabView 四个入口 + 独立搜索页、详情页、全屏阅读器：

| PC 版 | iOS 版 | 一致点 |
| --- | --- | --- |
| 首页（书城） | `HomeView` | 打开即从源加载；21 个栏目、筛选条直显 7 项 +「更多栏目」左侧弹层（当前栏目不在前 7 时替换最后一项）；每批 24 本三列瀑布流、下滑续载、末页「已加载全部 N 本」；行状态「缓存 · 刚刚 / 正在后台刷新… / 已加载 x / y 本 · 栏目共 N 本」；每页写入本地缓存（栏目@页码，LRU 60 页），先显示缓存再后台刷新，刷新失败保留缓存；断网时后续页回退本地页面缓存 |
| 搜索 | `SearchView` | 顶部搜索条（回车搜索）+ 最近搜索 chips（清空）+ 结果卡片（封面 / 书名 / 最新章节 / 作者·题材 / 简介两行 / 题材标签 / 一键加入书架）+ 加载更多 / 已加载全部搜索结果 |
| 漫画详情 | `DetailView` | 返回 + 「漫画详情」+ 共 N 话 + 刷新；封面 / 标题 / 作者 / 标签（题材、状态、最新、共 N 话、离线缓存）；操作条「开始/继续阅读、加入书架/已在书架、缓存全部（已缓存 x/y）/取消缓存 pct%、刷新目录」；缓存进度卡；简介；目录（正序/倒序、上次读到 / 已缓存徽标）；点开即缓存（信息 + 目录，LRU 80 本），断网直接读本地详情；界面不展示内容来源 |
| 书架 | `ShelfView` | 「继续阅读」卡片（读到第 x 话 · 章节 · 第 N 页、进度条、百分比、继续阅读 ›）；「全部收藏 · N 本」三列网格（进度条、置顶标签、⋯ 菜单：继续阅读 / 查看详情 / 置顶 / 移出书架）；空书架引导去首页 / 搜索；移除二次确认 |
| 缓存 | `DownloadsView` | 已用 / 上限 / 话数 / 本数、缓存上限 256/512/1024 MB、清理全部缓存（确认）；已缓存漫画列表（正在缓存：话名 · done/total 话 / 已缓存 x/y 话 · 占用、进度条、取消缓存 pct% / 缓存剩余 N 话 / 清理） |
| 我的 | `MineView` | 品牌 + 版本 + 三项统计（书架漫画 / 已缓存章节 / 缓存占用）；阅读默认偏好（阅读模式 / 翻页方向 / 阅读背景）；离线缓存（上限、当前占用、清理全部缓存）；数据管理（数据目录、清空全部数据）；关于与声明（软件信息、官网与检查更新状态、打开官网 / 检查更新、免责声明） |
| 发现新版本弹窗 | `UpdateDialogView` | 启动 4.5 秒后静默检查官网版本号（下载页 → 官网页回退），发现新版本弹「发现新版本 vX.Y.Z / 前往官网下载 / 稍后再说」，同一版本只提醒一次，不做远程自动更新 |
| 漫画阅读器 | `ReaderScreen` + `ReaderModel` + `ReaderPanels` | 默认上下滚动（条漫），可切单页翻页（从左到右 / 从右到左）与双页并排、横屏自动双页、双页无缝、首张留白、每侧留白；页面适应（适应屏幕 / 宽度 / 高度，双击快速切换或呼出菜单）；左右手模式；阅读背景（深色 / 纯黑 / 灰色 / 米白）、阅读亮度与夜间滤镜遮罩；信息条 HUD（顶部/底部，页码 / 章节名 / 时间 / 全书进度 / 电量 / 网络）；自动阅读（3–20 秒 + 「自动阅读中 · 点击暂停」胶囊）；预加载图片 0–4 张、预加载后续章节 0–2 章；章末自动下一章 + 过渡卡片（1.5 秒）；条漫模式上一章 / 章末「下一章」；目录面板（正序 / 倒序、当前话高亮）；漫画设置面板四标签（翻页 / 显示 / 手势 / 高级）与「全局默认 / 仅当前漫画」作用范围、清除本书单独设置；跳转页码；保存当前页到相册；清理漫画缓存（保留当前话）；进度按章节 + 页码 + 全书百分比保存 |

### 原生适配（桌面专属能力不做）

- 无边框自绘顶栏 / 最小化 / 最大化 / 关闭 → iOS 用底部 TabView + 各页自绘标题区
- 快捷键（Ctrl+K / Esc / F11 / F12 / 方向键 / Ctrl+S）→ 改为触控：点击左右 30% 翻页、点击中间显隐菜单、左右滑动翻页、双击切适应方式
- 「打开目录」（资源管理器）→ iOS 沙盒没有对应入口，改为直接展示数据目录路径
- 音量键翻页、方向键交换（`comicReverseKeys` / `comicVolumeKeys`）→ 无物理按键，设置面板不展示
- 桌面滚轮到边界继续上拉 / 下拉切章 → 触屏改为条漫首尾的「上一章 / 下一章」按钮与章末自动续章（`comicPullChapter` 字段保留在偏好里，便于配置兼容）

## 相对 ONEBOOK iOS 版剔除的模块

- **朗读（TTS）整条链路**：`TTS.swift`（思必驰 / Edge 在线朗读、动态签名、24+68 音色、多角色旁白/男声/女声、全局迷你朗读条、`TTSMiniBar`）、`MiliEngine.swift` + `MiliBridge.h` + `mili/` 四个 GGUF 模型、`libmili_engine.a` 链接配置、Info.plist 的 `UIBackgroundModes: audio` 与 `NSLocalNetworkUsageDescription`、我的页「朗读引擎设置 / 音色 / 语速」全部移除
- **小说文字阅读**：TXT 分章阅读器、字体/行距/段距/页边距排版设置、书内搜索、书签、划线 / 想法 / 笔记、自动阅读（文字版）
- **书源规则体系**：`Sources.swift` / `RuleEngine.swift` / `HTML.swift` 的 Legado 规则解析（JSoup / CSS / JSONPath / `{{}}` 模板 / `@js`）、书源管理页（添加 / 编辑 / 导入 / 深度检测 / 健康度 / 一键清理 / 只开启 N 个）、多源搜索聚合、书城缓存键里的「书源」维度
- **书架增强项**：网格/列表切换、全部/本地/书源筛选、最近阅读/最近添加/字数排序、书籍信息与章节正则重切、下载全书（TXT）、书籍右键菜单里的文字功能
- **我的页减负**：备份导出 / 导入恢复（JSON）、检查更新 `update.json`、开源仓库入口、插件管理（5 个内置插件 + JSON 扩展）、笔记与书签
- **导入中心**：选择文件、扫描文件夹、Wi-Fi 传书（局域网 HTTP 上传）、TXT/EPUB/CBZ/ZIP/图片文件夹本地导入与导入任务记录

## 工程结构

```
app-ios/
├─ project.yml                 # XcodeGen：target AcFanBX，bundle id com.acfanbx.reader，v1.1.3 (1)，iOS 16.0
├─ Support/Info.plist          # 显示名「AcFan 鼻血」、允许 HTTP 明文、相册写入说明；无后台音频
└─ AcFanBX/
   ├─ AcFanApp.swift           # @main、RootView（四 Tab + Toast + 新版本弹窗 + fullScreenCover 阅读器）
   ├─ Theme.swift              # Palette（PC 橙红皮肤）、FlowLayout、Chip/Tag、AppAlert、CoverImage + CoverCache、Toast 风格组件
   ├─ Models.swift             # MangaItem / Chapter / Book / MangaInfo / Progress / Prefs(PrefValue) / ReaderDefaults / ReaderCfg / Cache*
   ├─ Gooj.swift               # 统一源客户端：HMAC-SHA256 动态签名、browse / search / detail / pages / image、字段规范化、图片类型嗅探
   ├─ AppModel.swift           # data.json 仓库（防抖 + 原子写）、书架、进度、详情缓存 LRU 80、首页分页缓存 LRU 60、偏好、搜索历史
   ├─ ComicLibrary.swift       # 章节按需缓存（6 并发、第 1 页落盘即返回、断点续传、manifest）、整本离线下载、缓存上限清理、缓存总览
   ├─ Update.swift             # 官网版本号解析与比较（只提示）
   ├─ HomeView.swift / SearchView.swift / DetailView.swift / ShelfView.swift / DownloadsView.swift / MineView.swift
   ├─ ReaderModel.swift        # 阅读器状态机（章节加载、翻页 / 双页、进度、设置作用域、HUD、自动阅读步进、预加载）
   ├─ ReaderView.swift         # 全屏阅读器（条漫滚动 / 单页翻页、顶栏、信息条、过渡卡片、跳页弹窗、自动阅读）
   ├─ ReaderPanels.swift       # 目录面板、漫画设置面板（翻页 / 显示 / 手势 / 高级）
   └─ Assets.xcassets          # AppIcon 1024（由 PC 版 build/icon.png 生成）、AccentColor #EE5A1E、Logo
```

## 数据落盘（应用沙盒 `Library/Application Support/AcFanBX/`）

```
data.json                         # 书架（含目录）/ 进度 / 偏好（全局 + 单本）/ 搜索历史 / 详情缓存 meta / 首页分页缓存 storeCache
cache/pages/<书>/<话>/0001.jpg…    # 章节图片（pages.json 图片地址表 + manifest.json：title/total/ok/failed/complete/at）
covers/<sha1(url)>.img            # 封面磁盘缓存
```

## 构建（Windows 上无法编译 iOS，需 macOS / Xcode）

`.github/workflows/ios.yml`：push 到 `ios-build` / `main`（仅 `app-ios/**` 变化）或手动 `workflow_dispatch`，在 `macos-15` 上：

```bash
cd app-ios
brew install xcodegen
xcodegen generate
xcodebuild -project AcFanBX.xcodeproj -scheme AcFanBX -configuration Release -sdk iphoneos \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/AcFanBX.app Payload/
ditto -c -k --sequesterRsrc --keepParent Payload acfanbx-1.1.3-unsigned.ipa
```

产物为**未签名 IPA**：用轻松签 / Sideloadly / AltStore 登录自己的 Apple ID 自签安装（免费账号 7 天有效）。

## 状态说明

- 本机为 Windows，没有 Xcode / Swift 工具链：工程源码按 PC 版行为逐模块移植并做过人工静态检查，**尚未经过 xcodebuild 编译与真机验证**；首次在 macOS 上构建如遇到个别 API 签名或类型推断报错，按报错位置微调即可（业务逻辑与 PC 版一一对应）。
- 文案、常量（栏目、源地址、密钥、版本号、缓存键、LRU 上限、缓存上限选项、超限 6 次连续失败停止）均取自 `D:\tool\manwa\src\main\gooj.js`、`library.js`、`store.js`、`update.js` 与 `src\renderer\js\*.js`。
