# macOS 原生版架构

`apps/macos` 是 ONEBOOK 的 macOS 原生桌面应用：**SwiftUI + AppKit 少量胶水**，不是 Electron 套壳。它与 iOS 版（`apps/ios`）共用同一套核心源码——单一源码放在 `apps/ios/ONEBOOK`，macOS 工程通过 XcodeGen 直接引用，不做文件拷贝；macOS 专属的只有界面层。

- Bundle ID：`com.onebook.reader.macos`；最低系统 macOS 14.0；通用二进制 `arm64 + x86_64`
- 版本：`0.3.5`（build 9），与 iOS 共用 `MARKETING_VERSION / CURRENT_PROJECT_VERSION` 体系
- 数据目录：`~/Library/Application Support/ONEBOOK/`

## 源码复用（XcodeGen）

`apps/macos/project.yml` 的 target `ONEBOOK` 由三部分组成：

| 来源 | 内容 |
| --- | --- |
| `ONEBOOK/`（本目录） | macOS 专属界面 `Mac*.swift`、`OneBookMacApp.swift`、`Assets.xcassets`（AppIcon 16–1024、AccentColor） |
| `../ios/ONEBOOK/*.swift`（`includes` 白名单 11 个） | 核心逻辑与通用组件，见下表 |
| `../ios/ONEBOOK/MiliBridge.h` 与 `../ios/ONEBOOK/mili/` | C 桥接头（`SWIFT_OBJC_BRIDGING_HEADER`）；4 个 mili GGUF 权重（`buildPhase: resources`） |

共享文件及职责：

| 文件 | 作用 | macOS 适配 |
| --- | --- | --- |
| `TextUtil.swift` | 正则、时间与字数格式化 | 无 |
| `Models.swift` | `Chapter / BookMeta / Book / BookSource / AppSettings / StoreCacheEntry / BackupFile / UpdateInfo`，Legado 书源解析 `BookSource.parse` | 无 |
| `HTTP.swift` | `URLSession` 封装、GBK / GB18030 / Big5 解码、相对地址解析、header 解析 | 无（`#if os(iOS) \|\| os(macOS)` 已覆盖） |
| `HTML.swift` | 轻量 DOM `HNode` + 解析器 + 实体 + CSS 子集 + Legado / JSoup 选择器语法 | 无 |
| `RuleEngine.swift` | Legado 规则求值（`@text / @ownText / @html / @abs:`、`\|\|`、`&&`、`##替换`）、JSONPath、`URLAnalyzer` | 无 |
| `Sources.swift` | `SourceEngine`：搜索、发现页、详情、目录、正文分页、深度检测 | 无 |
| `TTS.swift` | 音色表（Edge 24 + 思必驰 68 + mili 3）、`TTSAuth` 动态签名、全局 `TTSPlayer` | `AVAudioSession` 用 `#if os(iOS)` 守卫；`AVAudioPlayer` / `AVSpeechSynthesizer` macOS 原生可用 |
| `MiliEngine.swift` | 调 Rust 静态库 `libmili_engine.a` 合成 24 kHz WAV；权重首启释放到 Application Support | 无 |
| `AppModel.swift` | `@MainActor` 单例：书架 / 书源 / 设置 / 书城缓存 / 备份 / 检查更新，JSON 文件持久化 | 无 |
| `AppAlert.swift` | 自绘弹窗 `appAlert(...)`（暗色遮罩 + 白色圆角卡片 + 胶囊按钮） | 无 |
| `Support.swift` | `Palette` 配色、`CoverView`（`AsyncImage`）、`TagChip`、`PrimaryButtonStyle`、`EmptyStateView`、`LoadingRow` | `import UIKit` 用 `canImport(UIKit)` 守卫 |

macOS 专属界面文件：

| 文件 | 职责 |
| --- | --- |
| `OneBookMacApp.swift` | `@main`、`OneBookAppDelegate`（窗口关闭即退出）、窗口默认尺寸 1240×820、最小 980×660 |
| `MacRootView.swift` | 侧边栏（书架 / 书城 / 搜索 / 书源管理 / 我的，带数量角标）+ 内容区切换；全局 Toast；**书籍详情覆盖层**；侧边栏底部朗读控制（朗读中显示当前句 + 暂停 / 停止）；监听 `onebook.mac.openSources` 通知跳转书源管理 |
| `MacShelfView.swift` | 书架：继续阅读卡片、`LazyVGrid` 自适应封面网格（132–170）、右键菜单（继续阅读 / 移出书架）、未加载目录的旧书点击时先拉目录 |
| `MacStoreView.swift` | 书城：书源 `Menu` 选择、已关闭书源提示条、栏目条（横向隐藏滚动条）、每页 24 本、滚动到底自动翻页并在末页显示「已加载全部 N 本」、缓存键 `书源 + 栏目名|栏目地址` 先显后刷 |
| `MacSearchView.swift` | 搜索：并发搜索已启用且带搜索地址的书源，结果行显示来源标签与最新章 |
| `MacDetailView.swift` | 详情居中卡片：详情规则补全、加入书架 / 开始阅读（先拉目录再打开阅读器） |
| `MacReaderView.swift` | 阅读器全屏覆盖层：顶栏（书名 + 章节进度）、正文 `ScrollView` + 中心列宽 860、章节底部「下一章 / 上一章」、底栏（上一章 / 目录 / 朗读 / 下一章 / 设置）、目录右侧面板（自动滚到当前章）、设置右侧面板（主题色块、字号 / 行距滑块、字体分段、引擎 / 音色、语速、自动续读）；`Esc` 退出、`←` / `→` 切章；点击面板外关闭；滚动比例 + 章节号写入阅读进度 |
| `MacSourcesView.swift` | 书源管理：列表卡片（健康度标签、检测 / 删除按钮、开关）、底部「全部检测 / 清理失效」、添加书源居中弹层（地址必填 + 名称 / 备注选填，`TextEditor` 多行） |
| `MacMineView.swift` | 我的：默认字号、朗读引擎 / 音色、自动续读、备份导出（`NSSavePanel`）/ 导入（`NSOpenPanel`）、检查更新（`update.json` 对比版本）、官网与开源仓库链接 |
| `MacSupport.swift` | `MacPanels`：`saveJSON` / `openJSON` / `openExternal`（`NSOpenPanel` / `NSSavePanel` / `NSWorkspace`） |

## 分层与数据流

```
Mac*View（SwiftUI，@EnvironmentObject AppModel / @StateObject TTSPlayer.shared）
   │  调用
   ▼
AppModel（@MainActor 单例：books / sources / settings / storeCache，JSON 文件持久化）
TTSPlayer（@MainActor 单例：chunks[i] → 引擎合成 → AVAudioPlayer / AVSpeechSynthesizer → 预取 i+1）
   │  调用
   ▼
SourceEngine（搜索 / 发现页 / 详情 / 目录 / 正文 / 深度检测）
   → RuleEngine（EvalContext + JsonPath + URLAnalyzer） → CSS / HTMLParser（HNode）
   → HTTP（URLSession，User-Agent / 编码嗅探）
TTSPlayer → TTSAuth（CryptoKit HMAC-SHA256 签名）→ HTTP(S) 官网中转 / dds.dui.ai
          → MiliEngine（FFI）→ libmili_engine.a（Rust + GGUF，纯 CPU）
```

## 存储与备份

- `library.json`（`[Book]`：含 `chapters`、`chapterIndex`、`charOffset`）、`sources.json`（`[BookSource]`）、`settings.json`（`AppSettings`）、`cache.json`（`[String: StoreCacheEntry]`，书城缓存 30 分钟语义由刷新逻辑控制）。
- 备份文件 `BackupFile { app, version, exportedAt, books, sources, settings }`；导出走 `NSSavePanel`（默认文件名 `onebook-backup-YYYYMMDD-HHmm.json`），导入走 `NSOpenPanel` 合并（书按 `updatedAt` 取新，书源只补 `health == unknown` 或新增，不覆盖设置）——与 iOS 的备份格式互通。
- 打开外部网页（官网 / 开源仓库 / 更新页）走 `NSWorkspace.shared.open`。

## 朗读链路（与 iOS 共用）

1. `TTSPlayer.splitText`：按 `。！？；…!?;\n` 切句，单句上限 120 字符。
2. 引擎按 `settings.ttsEngine` 分支：`mili`（默认，离线）/ `edge`（`onebookreader.click/tts?voice=&text=`，头 `X-OB-App / X-OB-Ts / X-OB-Nonce / X-OB-Sign`）/ `sibichi`（`dds.dui.ai`）/ `system`（`AVSpeechSynthesizer`）。
3. 合成成功 → `AVAudioPlayer`（`enableRate`，语速 0.5–2.0）→ 播放同时 `prefetch(i + 1)`；播完 `finishedCurrent()` → 下一句；整章结束 `finishChapter()` → 若 `ttsAutoNext` 且阅读器注册了 `onNeedNextChapter`，自动加载下一章并继续朗读。
4. 连续 3 次合成失败自动降级系统朗读；离开阅读器只保留当前章继续播完（`onNeedNextChapter` 置空）。
5. mili：CI 用 `cargo build --release --lib --target aarch64-apple-darwin / x86_64-apple-darwin` 后 `lipo -create` 合成通用 `apps/macos/native/libmili_engine.a`；`.app/Contents/Resources/mili-*.gguf` 首启拷贝到 `Application Support/ONEBOOK/mili/.v<版本>-<build>` 标记目录后 `mili_pool_new`。

## 构建与发布

`.github/workflows/macos.yml`（push `macos-build` 分支或 `workflow_dispatch`）：

1. `syntax`（ubuntu + swift:6.0 容器）：`swiftc -typecheck TextUtil / Models / HTTP / HTML / RuleEngine / Sources`。
2. `dmg`（`macos-15`）：`brew install xcodegen` → Rust 交叉编译 mili 两架构 + `lipo` → `cd apps/macos && xcodegen generate` → `xcodebuild ... ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO` → `ditto` 出 zip、`hdiutil create -format UDZO` 出 dmg → `gh release upload` 到 Release `macos-v0.3.5`。
3. 失败时把 `xcodebuild.log` 的 `error:` 行与尾部日志写入 `macos-ci-log` 分支。

本地产物：`apps/macos/build/Build/Products/Release/ONEBOOK.app`；发布产物：`onebook-0.3.5-macos-universal.dmg`（≈25.1 MB）、`onebook-0.3.5-macos-universal.zip`（≈24.3 MB）。**未签名未公证**，首次打开需 `xattr -cr /Applications/ONEBOOK.app` 或右键 → 打开。

## 与 iOS 版的差异

| 项 | iOS | macOS |
| --- | --- | --- |
| 导航 | `TabView` 4 个底部标签 + `NavigationStack` | 侧边栏 5 项（多出「书源管理」直达）+ 内容区切换 |
| 详情 / 添加书源 | `.sheet` | 居中卡片弹层（点击遮罩关闭） |
| 阅读器 | `fullScreenCover`，点击屏幕中部显隐工具栏 | 全屏覆盖层，工具栏常显；右侧目录 / 设置面板；`Esc` 退出、`←` / `→` 切章 |
| 阅读器字体 | 系统 / Songti SC / Kaiti SC | 同上（macOS 自带这两款字体） |
| 备份 | `UIActivityViewController` 分享 + `fileImporter` | `NSSavePanel` 导出 + `NSOpenPanel` 导入 |
| 窗口 | 手机 / iPad 全屏 | 默认 1240×820，最小 980×660，关窗即退出 |
| 朗读会话 | 需配置 `AVAudioSession`（`.playback / .spokenAudio`） | 无需音频会话，`AVAudioPlayer` 直接播放 |

## 已知说明

- 构建产物经 CI 编译成功并核对了 zip 内容（`ONEBOOK.app/Contents/MacOS/ONEBOOK` 通用二进制、`AppIcon.icns`、4 个 mili GGUF），**尚未在 macOS 真机上逐项点按实测**。
- 阅读器内点击正文不会隐藏工具栏；`TTSPlayer.onNeedNextChapter` 只在阅读器打开时注册，离开后当前章读完即停。
- macOS 版本轮未同步升级 Android / Windows / iOS 安装包；macOS 版单独编号 `0.3.5`。
