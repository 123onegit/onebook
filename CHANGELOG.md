# 更新日志

本项目遵循语义化版本。Android 正式版自 v0.2.0 起编号（此前 0.1.0–0.4.1 为开发期迭代版本）。

## 官网 — 2027-01-02（书源教程：步骤 01 增加「下载书源」按钮）

- `apps/web/booksource.html`「四步完成书源配置」流程模块的第 01 步「准备书源文件」卡片内新增蓝色小按钮「下载书源」（带下载图标，`.flow-btn`），点击在新标签页打开 `https://gooj.top/`（`target="_blank" rel="noopener"`）。
- `css/style.css` 增加 `.flow-step .flow-btn { margin-top: 14px; }`，全站样式引用升至 `style.css?v=11`。

## 官网 — 2027-01-02（下载页重设计：紧凑下载列表）

下载页 `apps/web/download.html` 改版，去掉每端一张的大号 `download-card` 与各端重复的 6 格 `info-grid` 基础信息块（版本 / 大小 / 系统要求 / 包名 / 发布日期 / 签名），改为一行一端的紧凑列表（不涉及客户端版本变更）：

- 新增 `.dl-list` / `.dl-row` 下载行（`css/style.css`）：左侧平台标签 + 标题（版本号品牌色）+ 一行元信息（系统要求 · 格式 · 体积），右侧为下载按钮（Android：下载 APK；Windows：下载安装版 / 下载便携版；iOS：下载 iOS 版 IPA / 安装教程）。
- 每行的 SHA-256 校验（含复制按钮）、安装步骤与注意事项收进行内 `<details class="dl-more">`，默认折叠，点开显示在浅底圆角区块中；`#android` / `#windows` / `#ios` 锚点保留（首页与教程页的跳转不受影响）。
- 三端共用的基础信息合并为一条 `.dl-common` 信息条（版本 v0.3.4、发布日期 2026-12-31、下载方式=夸克网盘统一入口、安装包不内置任何书源与内容）；删除 Hero 区重复的 `plat-links` 快捷链接。
- 更新日志与「安装前看一眼」升级说明保留原样；全站样式引用升至 `style.css?v=10`。
- 修复 `js/main.js` 的 SHA-256 复制按钮只绑定第一个 `.copy-btn` 的问题（改为绑定页面内全部复制按钮，此前 Windows 安装版 / 便携版与 iOS IPA 的复制按钮不可用），全站脚本引用升至 `js/main.js?v=3`。
- 桌面整页高度由约 4446px 降到约 2104px，移动端由约 7994px 降到约 3106px（均无横向滚动）。

## 官网 — 2027-01-02（iOS 安装教程改为外链视频 / 文字教程）

按用户提供的教程来源替换官网的 IPA 安装教程内容（不涉及客户端版本变更）：

- `apps/web/ios-sign.html` 重写为「iOS 安装教程 — 安装 ONEBOOK for iOS（未签名 IPA）」：先下载 IPA（`/go/dl4` + SHA-256）与准备事项，再分「电脑端安装 IPA」和「iOS 端安装 IPA（无需电脑）」两种方式给出外链：电脑端 B 站视频 `BV1Jg4y1n7hi` + 文字教程 `https://designshidai.com/34343.html`；iOS 端 B 站视频 `BV1Zmgj66E9b`。保留通用安装常见问题与安全合规章节（注明外链为第三方内容、与官方无隶属关系）。
- 移除站内自制教程资源：`download/onebook-ios-sign-tutorial.mp4`、`download/onebook-ios-sign-tutorial.docx` 与 `assets/ios-sign/01_install.png…08_renew.png`（服务器同步删除），`style.css` 去掉不再使用的教程图文 / 表格样式（新增 `.tut-actions` 按钮组；`.prose-card a` 改为 `:not(.btn)` 避免覆盖按钮文字颜色，`.steps a` 补品牌色），引用版本号升到 `style.css?v=9`。
- `download.html`：iOS 区块「查看自签教程」改为「查看安装教程」，说明文案与安装第 2 步改为电脑端 / iOS 端任选其一并链到安装教程；平台快捷链接与更新日志同步改名。
- `faq.html`、`compliance.html`：iOS 安装说明与站点说明改为引用新的安装教程页，并声明外链属第三方内容（哔哩哔哩、designshidai.com）。
- `sitemap.xml` 各页 `lastmod` 更新为 2027-01-02；`apps/web/README.md` 同步页面说明与下载目录；线上 `/update.json` 的 `notes[0]` 与 `ios.notes` 文案改为「安装教程（电脑端 / iOS 端视频 + 文字教程）」。

## 官网 — 2027-01-01（iOS 版上线：下载模块与自签教程）

iOS 版（v0.3.4 build 8，未签名 IPA，20.3 MB，SHA-256 `824939AC…70C7030`）正式上线官网，不涉及客户端版本变更。

**下载模块（`apps/web/download.html`）**
- 新增「ONEBOOK for iOS」区块：版本 v0.3.4（build 8）、iOS 16.0 及以上、20.3 MB（21,273,511 字节）、包名 `com.onebook.reader`、未签名 IPA 需自签；下载按钮 `/go/dl4`（与 Android / Windows 同一个夸克网盘入口），并提供 IPA SHA-256 校验与复制、三步安装说明与自签教程入口。
- 页头 / 标题 / 描述 / og / Twitter 卡片改为「Android / Windows / iOS」，平台快捷链接新增「iOS 未签名 IPA」「iOS 自签教程」，更新日志补充 iOS 版上线条目。
- 下载中转新增第 4 个链接位 `/go/dl4`（`onebook-feedback` 的 `DEFAULT_LINKS.dl4`，后台「下载链接」可编辑，默认同为夸克网盘；nginx 规则改为 `^/go/dl[1-4]$`；访问统计 `collector.py` 契约同步识别 `dl4`）。

**iOS 自签教程（`apps/web/ios-sign.html`，新增页面）**
- 按官网风格的图文教程：原理与免费 Apple ID 自签限制表、准备清单、8 步「轻松签」图文步骤（示意图 `assets/ios-sign/01_install.png…08_renew.png`）、三种签名模式对比、满 7 天续签、Windows 电脑端替代工具（爱思助手 / Sideloadly / AltStore）、常见问题与安全合规提示。
- 附件下载：`download/onebook-ios-sign-tutorial.mp4`（5.6 MB，8 步流程演示）、`download/onebook-ios-sign-tutorial.docx`（672 KB，Word 版）。
- `sitemap.xml` 收录 `ios-sign.html` 并刷新各页 `lastmod`；`apps/web/README.md` 同步页面表、下载目录表与发版步骤。

**相关文案同步**
- 首页（`index.html`）：首屏与下载 CTA 新增 iOS 版入口、`iOS 16.0+` 标签、JSON-LD 的 `operatingSystem` / `softwareVersion` / `fileSize` 补 iOS；全站页脚改为「提供 Android、Windows 与 iOS 客户端」。
- 常见问题（`faq.html`）：新增「有 iOS 版吗？怎么安装？」「iOS 版和 Android / Windows 版功能一样吗？」两条，明确 iOS 版能力范围（不含本地导入、漫画与插件中心）。
- 书源教程（`booksource.html`）：新增「iOS 版」导入与深度检测步骤，说明 iOS 原生规则子集（不含 `@js:`、XPath、WebView 类书源）。
- 合规与版权（`compliance.html`）：更新站点说明（iOS 未签名 IPA 与自签教程、与第三方签名工具无隶属关系）与开源许可范围；`css/style.css?v=7` 追加教程样式（步骤网格、表格、附件卡片）。
- 线上 `/update.json` 新增 `ios` 区块（version / build / minOS / size / sha256 / url / notes），并在 `notes` 顶部条目补充 iOS 版上线说明。

## macOS 原生版 v0.3.5 — 2027-01-01

新增 **macOS 原生版**（SwiftUI，`apps/macos`，`com.onebook.reader.macos`，最低 macOS 14.0，通用二进制 arm64 + x86_64，`0.3.5 (build 9)`）；同仓库新增 **HarmonyOS NEXT 版**（ArkTS / ArkUI，P0 核心闭环，`apps/harmony`，`0.3.5 / versionCode 9`，源码交付，HAP 需用 DevEco Studio 编译）。Android / Windows / iOS 未随本轮重新打包，仍为 v0.3.4。

**macOS 原生版（新增）**
- 与 iOS 共用同一套核心源码：`apps/ios/ONEBOOK` 的 `TextUtil / Models / HTTP / HTML / RuleEngine / Sources / TTS / MiliEngine / AppModel / AppAlert / Support` 共 11 个文件，由 `apps/macos/project.yml`（XcodeGen）直接引用、不做拷贝；共享文件只补了跨平台守卫（`Support.swift` 的 `import UIKit` → `canImport(UIKit)`，`TTS.swift` 的 `AVAudioSession` → `#if os(iOS)`）。
- 桌面界面（`Mac*.swift`）：左侧边栏（书架 / 书城 / 搜索 / 书源管理 / 我的，带数量角标）+ 内容区；书籍详情与「添加书源」为居中卡片弹层，点击遮罩关闭；阅读器为全屏覆盖层，带右侧目录面板（自动定位当前章）与设置面板，`Esc` 退出、`←` / `→` 切换章节；弹窗继续使用自绘 `appAlert`，全局 Toast 位于内容区底部。
- 功能与 iOS 版对齐：书架（继续阅读卡片 + 进度条、自适应封面网格、右键菜单「继续阅读 / 移出书架」、未加载目录的旧书点击时先拉目录）、书城（书源菜单、已关闭书源提示条、栏目条、每页 24 本滚动到底自动翻页、末页「已加载全部 N 本」、先显缓存再后台刷新）、搜索（并发 4、单源超时 14s）、详情（按书源规则补全字段）、阅读器（纸白 / 护眼 / 米黄 / 夜间 / 纯黑 5 套主题，字号 13–30，行距 2–20，系统 / 宋体（Songti SC）/ 楷体（Kaiti SC））、书源管理（极简三项添加、开关、单源 / 全部深度检测、清理失效、删除）、我的（默认字号、朗读引擎 / 音色、自动续读、备份导出 `NSSavePanel` / 导入 `NSOpenPanel`、检查更新、官网与仓库链接）。
- 朗读：mili 端侧离线朗读（内置，默认）、微软 Edge（官网中转 `onebookreader.click/tts` + HMAC-SHA256 动态签名）、思必驰 AI（`dds.dui.ai`）、系统离线（`AVSpeechSynthesizer`）；按标点切句、预取下一句、读完自动续读下一章；离开阅读器后侧边栏仍保留「朗读中」迷你控制（暂停 / 停止）；在线引擎连续失败 3 次自动降级系统朗读。
- mili 静态库由 CI 在 macOS 上用 Rust 交叉编译 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 后 `lipo -create` 合成通用 `apps/macos/native/libmili_engine.a`；4 个 GGUF 权重作为 `.app/Contents/Resources` 资源随包发布，首次使用时释放到 `~/Library/Application Support/ONEBOOK/mili`。

**构建与产物**
- 新增 `.github/workflows/macos.yml`：推送 `macos-build` 分支或手动 `workflow_dispatch` 触发；`syntax`（Linux 容器 `swiftc -typecheck` 核心逻辑）+ `dmg`（`macos-15`：`brew install xcodegen` → mili 通用库 → `xcodegen generate` → `xcodebuild -destination 'generic/platform=macOS' ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO` → `ditto` 出 zip、`hdiutil create -format UDZO` 出 dmg → `gh release upload` 到 Release `macos-v0.3.5`）；失败时把错误写入 `macos-ci-log` 分支。共运行 3 次均成功（`03a0e3c` 首个可运行包、`dc5275d` 补打 mili GGUF 权重、`f3ea516` 增加键盘快捷键与文档）。
- `onebook-0.3.5-macos-universal.dmg`：26,293,379 字节（25.1 MB），SHA-256 `a6402040d2c9f205468be732aadb8741d86ec18d66891a084a01a774846e4073`
- `onebook-0.3.5-macos-universal.zip`：25,458,156 字节（24.3 MB），SHA-256 `dee9ad577de659a315722462d809e8990ba4d2ad6c8c3c54a7ce3bc50b17045d`
- 下载：GitHub Release `macos-v0.3.5`（免登录）。**未签名未公证**：首次打开若提示「已损坏」或「无法验证开发者」，执行 `xattr -cr /Applications/ONEBOOK.app` 后再打开，或右键 → 打开。
- 验证：CI 编译成功；核对 zip 内容为 `ONEBOOK.app` 通用二进制（`Contents/MacOS/ONEBOOK`）、`AppIcon.icns` 与 4 个 mili GGUF（`mili-tts-zh-suqing / linxi / luchuan` 各 5,054,688 字节，`mili-yomi-zh` 3,003,648 字节）；**未在 macOS 真机上逐项点按实测**。架构说明见 `docs/architecture/macos.md`，构建说明见 `docs/guides/building.md`，目录说明见 `apps/macos/README.md`。

**HarmonyOS NEXT 版（新增，P0 源码）**
- `apps/harmony`（ArkTS / ArkUI，`compatibleSdkVersion 5.0.0(12)`，`com.onebook.reader.harmony`，`0.3.5 / versionCode 9`）：书架、书城（每页 24 本自动加载、缓存先显后刷、筛选超过 3 项收进「更多」左弹层）、搜索（并发 4）、详情、阅读器（5 主题、字号 / 行距 / 字体、目录面板、滚动比例进度）、全局朗读（Edge 签名中转 / 思必驰 / CoreSpeechKit 系统朗读，连续失败 3 次降级，迷你控制条）、书源管理（极简三项、深度检测、全部检测、清理失效）、我的（备份导出 / 粘贴导入、检查更新、外链）。
- 逻辑层从 iOS 版逐函数迁移；Node 侧 `tools/logic-test`（`tsc` 类型检查 + 178 项断言，`@kit.*` 用模拟实现：HTTP / util / fileIo / crypto）全部通过，`tools/check-ets.mjs` 对 24 个 `.ets` 做括号配平与导入导出自检 0 问题。
- 不含 mili 端侧模型、本地 TXT / EPUB 导入与漫画；GBK 站点搜索关键词按 UTF-8 发送（页面解码 GBK / GB18030 / Big5 正常）。本机无鸿蒙 SDK，未产出 HAP：用 DevEco Studio 5.0.5+ 打开 `apps/harmony` 自动签名后 `Build Hap`，详见 `apps/harmony/README.md`。

## Android / Windows / iOS v0.3.4 — 2026-12-31

三端统一为 **v0.3.4**（Android `versionCode = 8` / `versionName = "0.3.4"`，Windows `0.3.4`，iOS `0.3.4 (build 8)`）：内置 **mili 端侧离线朗读引擎**，并把 Android / iOS 弹窗重做为与应用整体风格一致的自绘卡片。

**mili 端侧离线朗读（新增，三端内置）**
- 基于 Apache-2.0 的 mili-tts（纯 Rust + GGUF，纯 CPU）：内置苏晴 / 林溪（女声）与陆川（男声）三个 24 kHz 音色（各 4.82 MiB）+ `mili-yomi-zh` 多音字 / 停顿小模型（2.86 MiB），共约 19 MB 随包内置；**正文不出端、断网可用**，关闭「允许内容外发」也照常可用。
- 引擎源码在 `mili-engine/`：封装官方 `zh_frontend` + `chibi-core/chibi-tts`（vendored，Apache-2.0），暴露 C ABI（`src/capi.rs`）、Android JNI（`java.com.yueduqi.reader.tts.MiliNative`）与常驻子进程 `mili-speak`（stdin JSON 请求 + 原始 WAV 响应）。
- Android：交叉编译为 `arm64-v8a/libmili_engine.so`（NDK r27c，16 KB 页对齐），权重放 `assets/mili/` 首次使用释放到 `filesDir/mili`；最多常驻 2 个音色引擎。
- Windows：`resources/mili/mili-speak.exe` + 权重随安装包内置，主进程 `mili://<voice>?text=…` 走现有 `tts.audio` 通道合成 WAV；三音色常驻（约 113 MB），切换音色约 0.3 秒。
- iOS：`apps/ios/native/mili-engine` 由 `ios.yml` 在 macOS runner 上编译 `libmili_engine.a`，`ONEBOOK/MiliBridge.h` 桥接 Swift（`MiliEngine.swift`），权重放 `ONEBOOK/mili/` 首次使用释放到 Application Support；引擎选择新增「mili 离线朗读（内置·离线）」。
- 多角色：旁白默认跟随主音色（苏晴 温柔），男声默认陆川 沉稳，女声默认苏晴 温柔；在线 / 离线引擎失败时按 思必驰 → Edge → mili → 导入源 顺序自动降级，全部不可用才回落系统 TTS。

**弹窗统一（Android / iOS）**
- Android：新增 `ui/common/AppDialogBuilder`（`AppDialog`）自绘弹窗——24dp 圆角白卡、深色标题 + 灰色正文、底部并排胶囊按钮（取消浅灰底 / 确认品牌蓝实心 / 危险操作红色）、单选与列表行高亮、缩放淡入淡出动画；全仓库 54 处 `MaterialAlertDialogBuilder` 调用直接替换为同 API 的自绘实现，原有 `getButton / setButton / setOnShowListener` 流程保持可用。
- iOS：新增 `AppAlert.swift`（`.appAlert(...)`），暗色遮罩 + 24pt 圆角卡片 + 胶囊按钮，替代「我的」页的系统 `.alert`（发现新版本 / 提示）。

**构建与产物**
- Android 正式签名包：`app-android/release/ONEBOOK-0.3.4.apk`（31,426,651 字节，30.0 MB），SHA-256 `D1750918E3DB1A918326AB7BDFEDB879EE359CD0A950B46AA80561C82B29DD9E`
- Windows 安装版：`app-windows/release/ONEBOOK-0.3.4-setup.exe`（101,321,067 字节，96.6 MB），SHA-256 `928D16A4FD5BEF25F2D4B184FA4D91F08BCCD037D7FC5DFA1C92E76F6B652217`
- Windows 便携版：`app-windows/release/ONEBOOK-0.3.4-portable.exe`（101,190,256 字节，96.5 MB），SHA-256 `4BB49E6D3D96F73AF0B8B631A7FAC7084E277FD9FCFCF7B4C29B35695EBC51DF`
- iOS 未签名 IPA：`app-ios/release/onebook-0.3.4-unsigned.ipa`（21,273,511 字节，20.3 MB），SHA-256 `824939AC6DA503A3124A5B5F4E57CC5902A166DA68CC0A2BAE822BB0ED7C7030`，GitHub Release `ios-v0.3.4`（`ios-build` 分支 CI 构建成功，包内含 4 个 mili 模型与 `libmili_engine.a` 链接产物）。
- 体积：三端安装包相比 v0.3.3 各增加约 20 MB（离线模型权重 + 原生引擎）。

**验证**
- Windows：渲染层冒烟 48/48 通过（新增 mili 引擎可选 / 3 音色 / 三角色默认 / 关闭外发仍可用用例）；Electron 实机 CDP 验证三音色经 `tts.audio` 返回 WAV，关闭外发后 mili 仍可合成。
- Android：`:app:assembleRelease` 成功，`aapt` 校验 `versionCode=8 / versionName=0.3.4`；APK 含 `lib/arm64-v8a/libmili_engine.so` 与 `assets/mili/*.gguf`（未在真机点按实测）。
- 引擎本地基准（桌面 x64）：三音色常驻约 113 MB 内存；热态合成 3–4 秒音频约 0.2–0.3 秒。

## 官网 — 2026-12-31（留言页与后台管理）

官网 `onebookreader.click` 新增留言页面与后台管理（服务端 `/opt/onebook-feedback`，Node 服务 127.0.0.1:18874，由 nginx 反代；不涉及客户端版本变更）。

**留言页面（`feedback.html`）**
- 填写邮箱 → 获取 6 位邮箱验证码（QQ SMTP 发信，10 分钟有效、一次性、错 5 次作废）→ 填写留言内容（2–2000 字）提交。
- 防滥用：同邮箱 60 秒冷却 / 5 次每小时 / 10 次每天，同 IP 8 次每小时 / 20 次每天；每步动作前取一次性动态校验令牌（HMAC 签名 + 绑定 IP）；蜜罐字段；存储仅保留 IP 的 HMAC 摘要。
- 提交成功展示确认卡片，可「再写一条」；全站导航与页脚新增「留言 / 留言反馈」入口，`sitemap.xml`、`apps/web/README.md` 同步更新。
- **留言板**：页面下方新增「大家的声音」，仅展示后台审核通过（`approved`）的留言（内容 + 打码邮箱 + 日期，分页加载更多，`/api/feedback/board`）；未通过审核的留言不公开。

**后台管理（隐藏路径 + 密码登录，12 小时会话）**
- 留言管理：按全部 / 未读 / 已读 / 已通过筛选、搜索邮箱或内容、分页、**审核「通过展示 / 取消展示」**（单条与批量，通过时同时标为已读）、标记已读 / 未读、单条 / 批量删除、导出 CSV。
- 统计信息：留言总数、今日、近 7 天、未读、已通过展示、独立邮箱、验证码发送数、近 14 天留言趋势、下载中转点击（今日 / 近 7 天 / 累计）。
- 下载链接：编辑 `/go/dl1`（Android APK）、`/go/dl2`（Windows 安装版）、`/go/dl3`（Windows 便携版）的跳转目标，保存立即生效，可一键恢复默认。

**下载中转与访问统计**
- nginx 的 `/go/dlN` 由静态 302 改为反代到 onebook-feedback 服务，按 `data/links.json` 动态 302，仍保留访问日志供访问统计看板计数。
- `/opt/onebook-stats/collector.py` 适配动态中转：自动读取 `links.json` 作为下载目标做契约比对，告警清零。

## Android / Windows v0.3.3 — 2026-12-31

双端统一为 **v0.3.3**（Android `versionCode = 7` / `versionName = "0.3.3"`，Windows `0.3.3`）：安卓端补齐多角色朗读与在线合成失败自动降级，Windows 朗读器同步降级逻辑。

**Android 多角色朗读（新增）**
- 「朗读引擎设置」新增「多角色朗读（旁白 / 男声 / 女声）」区块：总开关（默认开启）+ 旁白音色（默认跟随主音色）/ 男声音色（对白）/ 女声音色（对白），点按弹出分组音色列表选择，恢复首项可回到跟随主音色 / 默认推荐。
- 朗读时自动把段落拆成旁白与引号内对白（`“”`、`「」`、`『』`、`""`），对白按上下文（她 / 姑娘 / 小姐…或他 / 先生 / 公子…）分配女声或男声，上下文不明显时在男声 / 女声间交替；超长片段按句末标点与逗号切短。
- 内置推荐默认音色（与 Windows 一致）：思必驰男声「俞师 精品」/ 女声「安宁 精品」；Edge 男声「云希 阳光」/ 女声「晓晓 温柔」；导入的 Legado 朗读源按音色分组自动匹配男女声。
- 朗读面板显示当前 provider / 句序号 / 当前角色（旁白 · 男声 · 女声）；换音色 / 换引擎 / 改角色分配在线朗读时不打断当前音频，从下一句生效。
- 修复朗读引擎单选组嵌套在列布局里导致的「多项同时选中、点击 Edge 等引擎无响应」问题；引擎切换后多角色音色区块即时刷新。
- 备份 `snapshot` / `restore` 纳入 `ttsMultiRole`、`ttsNarratorVoice`、`ttsMaleVoice`、`ttsFemaleVoice`，与 Windows 字段同名可互导。

**在线合成失败自动降级（双端）**
- 多角色朗读时某个音色在线合成失败（502 / 超时 / 未返回音频 / 播放失败等）：先在同一引擎里换成同性别备用音色重试当前句；仍失败则按「默认内置思必驰 → 内置 Edge → 其它导入的在线引擎」顺序自动切换引擎，角色音色按新引擎重新分配并保持旁白 / 男声 / 女声的性别区分，不再直接卡住报 502，也不会一次失败就整体退回单一系统离线 TTS。
- 只有所有在线引擎都不可用时才最后回落系统离线 TTS，并提示原因；用户重新选择引擎 / 音色或重新开始朗读时恢复按设置首选引擎尝试。
- 验证（Android 15 模拟器，真实在线接口 + 本地书源）：Edge 多角色朗读第 3/4/5 句「旁白 / 女声 / 旁白」正常；在线合成失败后自动切换到思必驰并保持多角色，继续播报「男声 / 旁白 / 女声」，`logcat` 崩溃缓冲区为空。
- Windows：`node test/run-tests.js` 41 项通过、`node test/renderer-smoke.js` 47 项通过。

**产物与回归**
- Android 正式签名包：`app-android/release/ONEBOOK-0.3.3.apk`（9,820,684 字节，9.4 MB），SHA-256 `05172C77E314A8E67384813D411D855772DE794E643649F0D2EA7963738FC150`，`aapt` 校验 `versionCode=7 / versionName=0.3.3`，`apksigner` v2 签名通过。
- Windows 安装版：`app-windows/release/ONEBOOK-0.3.3-setup.exe`（80,914,732 字节，77.2 MB），SHA-256 `B5EF481F32E3A4822912B1E4B0E3BEDECB5BE031E84E315E7BB558009A8049A9`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.3.3-portable.exe`（80,783,917 字节，77.0 MB），SHA-256 `AC83357F5DB7B8117EA146A11275A2FE6D926DC8DEA65E65CDBAAF9F0EF26DDA`。

## Android / Windows v0.3.2 — 2026-12-31

双端统一为 **v0.3.2**（Android `versionCode = 6` / `versionName = "0.3.2"`，Windows `0.3.2`）：修复 Android 打开书源小说闪退，并让安卓书架显示书源真实封面。

**修复 Android 打开书源小说闪退**
- 根因：`tts/TtsEngines.kt` 的 `LEGACY_TEXT_FIX` 正则 `\{\{[^{}]*speakText[^{}]*}}|%25?\{\{[^{}]*}}` 第二段 `{` 未转义，Android 运行时（ICU 正则）在 `TtsEngines` 静态初始化时抛 `PatternSyntaxException` → `ExceptionInInitializerError`；阅读器 `ReaderFragment.onViewCreated` 访问 `app.ttsManager` 触发 `TtsManager` 初始化，进程直接退出（新装 / 清数据后打开任意书都必现）。
- 修复：正则补全花括号转义 `\{\{[^{}]*speakText[^{}]*\}\}|%25?\{\{[^{}]*\}\}`，不影响 Legado TTS 模板归一化逻辑。
- 验证：Android 15 模拟器安装正式包，从书源搜索 → 详情 → 加入书架 → 打开阅读，连续下滑跨章（第 1 章 → 第 4 章，相邻章节预加载生效），logcat 崩溃缓冲区为空，进程保持前台。

**Android 书架显示书源真实封面**
- 书籍表 `books` 新增 `coverUrl` 字段（Room v3 → v4 无损迁移 `ALTER TABLE`，保留原有书架 / 进度 / 笔记 / 书源）。
- 加入书架（`SourceRepository.addToShelf`）、切换书源（`applySourceSelection`）、书源 JSON 导入自动上架（`addImportedBook`）都会保存封面地址；已在书架的老书在详情页再次打开时自动补写封面地址。
- 书架网格、列表与「继续阅读」卡片统一走 `ComicCovers.bindBookCover`：漫画取首张页面图，书源书籍通过 `RemoteCover` 加载真实封面（携带书页 Referer，内存 LRU，失败回退程序化色卡封面）；`RemoteCover` 增加可选 `referer` 参数，并清理复用 ImageView 的 tag 防止错位。
- 备份恢复时对旧备份缺失的 `coverUrl` 做空串兜底。
- 验证：Android 15 模拟器网格 / 列表 / 继续阅读卡均显示远程封面；新加书与老书补写两条路径都实测通过。

**回归与产物**
- Windows：`node test/run-tests.js` 41 项通过、`node test/renderer-smoke.js` 47 项通过（代码未改动，仅版本号统一）。
- Android 正式签名包：`app-android/release/ONEBOOK-0.3.2.apk`（9,820,684 字节，9.4 MB），SHA-256 `57E5EBF3636AD2FD352664CD9D4B188138188ED6B602FB53D771021C9F59E7F4`，`aapt` 校验 `versionCode=6 / versionName=0.3.2`，`apksigner` v2 签名通过。
- Windows 安装版：`app-windows/release/ONEBOOK-0.3.2-setup.exe`（80,913,593 字节，77.2 MB），SHA-256 `04876755ABC54A35A3ADF8BDFD224FF5CDFD819CDE90589CCB2DF179DBAE5F80`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.3.2-portable.exe`（80,782,773 字节，77.0 MB），SHA-256 `859BAB002B905FDEB36A23887F274F4046D8AF6B4976C3A09BF58833140CE35A`。
- 站点 `apps/web/download/` 与 `download.html`、`index.html`、`features.html`、`preview.html`、`compliance.html` 及 README / README.en / apps/web/README / building.md / release.yml 已同步至 v0.3.2。

## Android / Windows v0.3.1 — 2026-12-27

双端统一为 **v0.3.1**（Android `versionCode = 5` / `versionName = "0.3.1"`，Windows `0.3.1`）：漫画阅读器 P0 体验升级，两端设置字段同名同默认值（`comic*`），备份可互导。

**漫画阅读（双端）**
- 阅读设置面板重做为 4 个分页（翻页 / 显示 / 手势 / 高级），顶部可切「全局默认 / 仅当前漫画」，每本书按 bookId 单独记忆覆盖。
- 双页并排、横屏自动双页（竖屏回单页）、双页无缝、首张留白、每侧留白（0/5/10/15%）。
- 阅读亮度（仅阅读页生效，遮罩实现，不改系统亮度）、背景（深色 / 纯黑 AMOLED / 灰色 / 米白）、夜间阅读滤镜强度。
- 信息条 HUD：页码 / 章节名 / 时间 / 全书进度 / 电量 / 网络，可放顶部或底部，显示项可逐项开关。
- 关闭页面切换动画；双击可切换「适应屏幕 / 适应宽度」或改为呼出菜单；左手 / 右手模式；RTL 下交换左右方向键。
- 音量键翻页（Android：音量下下一页、音量上上一页）。
- 自动阅读（3–20 秒间隔，屏幕出现「自动阅读中 · 点击暂停」胶囊）。
- 预加载图片数（0–4）、预加载后续章节（0–2）、章末自动下一章（可关）、章节过渡卡片（点击立即继续或 1.5 秒自动进入）。
- 页码跳转；条漫到顶/底继续滚轮（Windows）或拖动（Android）切换上一章/下一章；条漫滚动幅度 60/80/100% 与甩动限制。
- 保存当前页：Android 存到相册 `Pictures/ONEBOOK`（Android 10+ 免权限，9 及以下申请写存储）；Windows 另存为原图。
- 缓存上限 256/512/1024 MB，超出自动清理最旧的已缓存章节，可手动清理（保留当前章节）；设置面板显示缓存占用。
- 备份：`comic*` 新设置与单本覆盖纳入备份（两端备份 schema 3 互导；版本校验与已下载漫画页面打包沿用原实现）。
- 说明：书架文件夹分组 / 本地漫画编辑 / 下载队列增强 / 详情页增强 / CBR·CB7 导入等 P0 剩余项尚未实现，已记入 `Breeze-3.1.5-APK解析与ONEBOOK可借鉴功能.md` 7.3 节。

**远程检查更新（双端）**
- 官网新增版本清单 `https://onebookreader.click/update.json`（`latest` / `releasedAt` / `android` / `windows`，含版本、体积、SHA-256、更新要点，下载链接走官网网盘中转 `https://onebookreader.click/go/dl1`（Android）、`/go/dl2`（Windows 安装版）、`/go/dl3`（便携版）→ 夸克网盘，清单 `no-cache` 每次回源）。
- Android：`update/UpdateChecker.kt` 启动后静默检查（6 小时内不重复，新版本首次提示一次），「我的 → 关于与合规 → 检查更新」手动检查；发现新版本弹窗显示更新要点与 SHA-256，点击「前往官网下载」用浏览器打开官网网盘链接；已是最新提示「当前已是最新版本」。
- Windows：主进程 `update.check` 读取同一清单；「我的 → 设置 → 检查更新」手动检查，启动 2.5 秒后静默检查（6 小时内不重复）；发现新版本弹窗，点击「前往官网下载」用系统浏览器打开官网网盘链接。

**同步与验证**
- 两端漫画设置字段 30 项完全同名对齐（脚本比对 onlyWin / onlyKt 均为空）。
- Windows：`node test/run-tests.js` 41/41、`node test/renderer-smoke.js` 46/46 通过（新增 P0 漫画冒烟：双页 / 信息条 / 亮度滑块 / 仅本漫覆盖 / 首张留白 / 保存 / 跳页 / 自动阅读）。
- Android：`:app:assembleRelease` 构建成功，`aapt` 校验 `versionCode=5 / versionName=0.3.1`，`apksigner` v2 签名通过；未在模拟器 / 真机点按实测。

**产物**
- Android 正式签名包：`app-android/release/ONEBOOK-0.3.1.apk`（9,820,688 字节，9.4 MB），SHA-256 `6CB9C3E1BA953F17377C7F8683EE58A70D0E2D03420D15700C20D6F554D9E572`
- Windows 安装版：`app-windows/release/ONEBOOK-0.3.1-setup.exe`（80,913,791 字节，77.2 MB），SHA-256 `4D44E14A906BD48184538BA6859FD5CA89D3243282575EF600B7C5D9429C65E8`
- Windows 便携版：`app-windows/release/ONEBOOK-0.3.1-portable.exe`（80,782,975 字节，77.0 MB），SHA-256 `7DEA307BFA6D85DB330EA4D73705C55A2F98414A9BEDA13C66874DA9BD89D738`
- 官网 `https://onebookreader.click/update.json` 已上线（0.3.1）；站点 `download/` 与 `index.html`、`download.html`、`features.html`、`preview.html`、`compliance.html` 及 README / CHANGELOG / building.md / release.yml 已同步至 v0.3.1。

## Android / Windows v0.3.0 — 2026-12-25

双端统一为正式版 **v0.3.0**：Android `versionCode = 4` / `versionName = "0.3.0"`，Windows `0.3.0`。本次把 Windows v0.2.3–v0.2.9 的改进与书城翻页引擎同步到 Android，双端行为对齐。

**书城翻页（双端）**
- **修复书城只显示 20 本、下滑不再加载新书**：部分书源的列表接口不支持翻页（GOOJ 等只有搜索的书源，单个关键词固定返回 20 本且忽略 `page`；米读发现页第 2 页起返回空）——之前第 2 页请求拿不到新书就被判定「已加载全部」。新增书城聚合翻页引擎（Windows `src/main/storefeed.js`、Android `source/StoreFeed.kt`）：发现页翻页到头（空页 / 全重复）时，在「推荐 / 全部」聚合模式下自动回落到搜索，并按关键词池轮换（一个关键词翻完或接口忽略 page 就换下一个关键词）；只有搜索的书源（「热门」）同样轮换关键词。每页书跨页去重，第 1 页来自本地缓存时也会跳过缓存里已有的书。
- **安卓书城同步为 24 本一页瀑布流**：首屏展示 24 本，下滑靠近底部自动展示下一批 24 本，已加载的书展示完后自动请求下一页；末页提示「已加载全部 N 本」，仍可点「加载更多」。
- **安卓书城纳入搜索型书源**：只有搜索地址、没有发现页的书源（如 GOOJ）在书城里生成「热门」栏目（用 `checkKeyWord` 作为首个关键词，随后轮换）；`SearchRule` 保留 `checkKeyWord` 字段，编辑保存书源不再丢失。
- **修复指定书源 + 指定栏目被默认栏目覆盖（Windows）**：选择具体书源再切某个栏目时，之前仍请求该书的默认栏目；现在严格按所选栏目加载，翻页到头即止，不混入其它栏目或搜索结果。安卓缓存键也改为按「书源 + 栏目」保存。
- Windows 实测（真实书源数据 + CDP）：GOOJ 书源「推荐」第 1 页 20 本，连续下滑依次加载到 40 / 59 / 79 本；切「全部书源」后聚合 4 个书源共 120 本，下滑继续展示到 108 本且仍可加载。

**Android 端保留并协同的能力**
- 书城本地缓存（先显示上次缓存，再后台刷新替换）、书源筛选条最多 3 项 + 「更多」左侧弹层。
- 书源管理：一键清理「失败」书源、深度检测（发现页 / 搜索 → 详情 → 目录 → 正文）与详情页目录失败时换源。
- 朗读：思必驰 / Edge / 系统三档引擎与多角色音色分配（v0.2.2 起已内置）。

**发布产物**
- Android 正式签名包：`app-android/release/ONEBOOK-0.3.0.apk`（9,719,552 字节，9.3 MB），SHA-256 `F9BAE5E319FDD81EC7BA4E97071848E400C6143AD0C1E6E543139BAECD1020A6`，`versionCode=4` / `versionName=0.3.0`，v2 签名校验通过。
- Windows 安装版：`app-windows/release/ONEBOOK-0.3.0-setup.exe`（80,890,215 字节，77.1 MB），SHA-256 `D15F016DB7063418E2A1354802BDE3BF48DDBAC990CAF142D7F3DFE356F81174`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.3.0-portable.exe`（80,759,404 字节，77.0 MB），SHA-256 `043D90C47807DCFFCF01E83DD288A18D08F909C1ED0236CD098AF26DEF661176`。
- 回归：Windows `npm test` 35 项、`npm run test:renderer` 44 项通过；Android `:app:assembleRelease` 构建成功（aapt / apksigner 体检通过）；官网 `download/` 与 `index.html`、`download.html`、`compliance.html`、`features.html`、`preview.html`、README、CHANGELOG、`.github/workflows/release.yml` 已更新到 v0.3.0。

## Windows v0.2.8 — 2026-12-24

Windows 端搜索修复（Android 仍为 v0.2.2）：

- **修复搜索结果丢失 / 状态计数为 0**：主进程 `search.start` 改为让出事件循环后再发送 `started` 事件，渲染层同时缓冲早到事件，避免快书源结果与总数事件在拿到 jobId 前被丢弃（之前状态可能显示“已启用 0 个书源”，或只看到部分书源结果）。
- **搜索不读缓存**：明确说明搜索为实时网络检索；默认只检索已启用书源，并新增搜索范围切换「已启用书源 (N) / 全部书源 (M)」。
- **全部书源搜索**：当已启用书源较少时，搜索页提示还有多少个已关闭书源未参与；可一键切到「全部书源」把已关闭书源一并检索（主进程以 10 路并发、单源 6–10 秒超时执行，边搜边显示，失败书源汇总展示）。
- **超时不直接判死书源**：搜索单源超时记为失败展示但不更新书源健康度为 failed。
- 安装包：`ONEBOOK-0.2.8-setup.exe`（80,888,039 字节，SHA-256 `019FC5059B4B33015D027CEC89AB9C3AE42F8B7B2BFCAF05164DE6854F5FAEA2`）；`ONEBOOK-0.2.8-portable.exe`（80,757,224 字节，SHA-256 `3506FF6BF6B90C8AC937367F2EFDCBD224A403F698FA26E8DC6B9885A963D120`）；`npm run test:renderer` 44 项通过。

## Windows v0.2.7 — 2026-12-24

Windows 端修复（Android 仍为 v0.2.2）：

- **书城瀑布流改为每页 24 本**：首屏展示 24 本，下滑到底自动加载/展示下一批 24 本，加载完自动请求下一页（无新书时停止，末尾会把不足一页的剩余书籍一并展示完）。
- **已关闭书源在书城可见性提示**：书城页有已关闭书源时显示提示条「有 N 个已关闭书源未参与书城（名称…），去书源管理开启」，点击可直接跳到书源管理；避免添加了书源但因默认关闭而在书城找不到。
- **添加书源超限时可立即替换开启**：添加书源时若因已开启上限（5 个）被默认关闭，弹窗提供「立即开启…」，列出当前已开启书源，点「关闭并开启」即可立刻关闭一个并启用新书源、随后在书城看到它；同时提示搜索型书源会以「热门」栏目进入书城。
- 安装包：`ONEBOOK-0.2.7-setup.exe`（80,887,129 字节，SHA-256 `5B343351251EA19C81E9FA84E674FC8C1D91E15F8D1B696CDCD7A24BCB84595E`）；`ONEBOOK-0.2.7-portable.exe`（80,756,324 字节，SHA-256 `F155F7F91269EADB5DCB57E98B5CCBA9519641684766A2CEA58CBD784995E709`）；`npm run test:renderer` 43 项通过。

## Windows v0.2.6 — 2026-12-24

Windows 端修复（Android 仍为 v0.2.2）：

- **书架看起来空白**：修复上次筛选项停留在「本地」（而书架里只有书源书籍）导致顶部显示「共 2 本 · 书源 2」但列表空白的问题：进入书架时若当前筛选下没有书而其它分类有书，自动切回「全部」并持久化；筛选为空时的空状态新增「查看全部书籍」按钮；彻底避免“明明有书却看不到”。
- **书籍详情按钮说明**：已在书架的书明确显示「已在书架」徽标与提示文字「这本书已在书架中（可在左侧书架查看）」，保留「开始阅读」与「切换 / 更新当前书源」按钮；未加入书架的书保持「加入书架」。避免误以为“只有开始阅读、没有加入书架”。
- **下载全书入口**：书籍详情页新增「下载全书」按钮（保存为 TXT，首次点击会自动加入书架再导出）；书架右键菜单（书源书籍）新增「下载全书 (TXT)」；阅读器顶栏下载图标与「阅读设置 → 下载全书」继续保留。
- **安装包与回归**：Windows 安装版 `app-windows/release/ONEBOOK-0.2.6-setup.exe`（80,886,484 字节，77.1 MB，SHA-256 `4DD10B6BEF9D0E277A47BDEE0F87DFB709AFA9503ED4014B1141EDACA108D198`）；便携版 `ONEBOOK-0.2.6-portable.exe`（80,755,676 字节，77.0 MB，SHA-256 `01F119435812A8132620AAD8BD6692D95E2487075703C4D14C66D8144A5D3988`）；`npm test` 31 项、`npm run test:renderer` 42 项全部通过。

## Windows v0.2.5 — 2026-12-24

Windows 端修复与优化（Android 仍为 v0.2.2）：

**书城瀑布流**
- 书城改为每页 **30 本**：首屏只渲染 30 本；向下滚动到接近底部自动展示已加载的下一批 30 本；已加载的书全部展示完后自动向后端请求下一页（最多 30 页，无新书即停止），状态栏显示「已加载 N 本」，底部显示「继续下滑加载更多 / 正在加载更多… / 已加载全部 N 本」；保留「加载更多」按钮作为兜底，屏幕未填满时自动补载。单源书城加载超时缩短为 10 秒，避免慢源拖住翻页。

**搜索型书源进入书城（gooj.top 聚合源等）**
- 只有搜索地址、没有发现页的书源（如 https://gooj.top/tvb/s/n_1d472cc75c567d43/novel/source ）现在会在书城生成一个「热门」栏目（用书源的 `checkKeyWord` 或默认关键词执行搜索），书源管理标注「书城可搜索」，切换到书城 / 点刷新即可看到该源。
- 修复添加书源时因已开启数量达到上限（5 个）被默认关闭导致书城看不到新源：添加结果弹窗会明确提示「书源已添加（当前默认关闭）」并说明原因，提供「去书源管理」按钮；提示需先关闭一个已开启书源或使用「只开启 N 个书源」后再开启它。
- 深度检测对「搜索/发现页超时」做软失败（标记偏慢而不直接判死），书城单源加载超时也记为偏慢，避免 gooj 这类聚合慢源被误标失败后从书城消失。

**换声音弹窗优化（多角色）**
- 重做朗读「换声音」弹窗：顶部显示引擎切换（系统离线 / 思必驰 / Edge / 自定义）与角色切换（旁白 / 男声（对白）/ 女声（对白））及「多角色朗读」开关；下方按男声 / 女声 / 童声 / 方言等分组列出当前引擎全部音色，可在朗读过程中分别为旁白、男声、女声指定音色（或恢复跟随主音色 / 默认推荐），切换从下一句生效、不中断当前音频；弹窗采用固定头尾 + 列表内部滚动，完整显示不再截断。
- 阅读器「更多 → 阅读设置」弹窗中的下拉改为「主音色」，并新增「多角色音色分配」入口（打开同一个换声音弹窗）。

**安装包与回归**
- Windows 安装版：`app-windows/release/ONEBOOK-0.2.5-setup.exe`（80,886,148 字节，77.1 MB），SHA-256 `8BC28B602934900D6153A2B64FE46CBA6CDA956AFD8610481FAEA9E9B8CFC953`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.2.5-portable.exe`（80,755,336 字节，77.0 MB），SHA-256 `8D9C3281418582509DD59D048B01A05CF8E933BEC06C8E7BD0213FAC629833A9`。
- 回归：`npm test` 31 项通过、`npm run test:renderer` 40 项通过；真机 CDP 实测瀑布流 30→60 本递增加载、搜索型书源出现在书城、换声音弹窗 700×740 完整显示且列表可滚动。

## Windows v0.2.4 — 2026-12-24

Windows 端修复与优化（Android 仍为 v0.2.2）：

**书源深度检测与失效换源**
- 书源管理新增「深度检测已启用书源」与服务端 `sources.deepCheck`：按「发现页/搜索 → 详情 → 目录 → 正文」全链路检测；目录或正文失效的书源（如站点改版后的爱巴士）直接标记为「失败」，记录失败原因（`healthError`）并展示在书源卡片上；失败书源自动从书城移除。新导入 / 新开启 / 精简保留的书源也会自动做深度检测，已开启书源不超过 5 个时启动后自动检测过期结果。
- 书籍详情目录加载失败时：立即显示「该书源已失效：目录加载失败」并自动把该书源标记为失败；同时在其它已启用且非失败的书源中按书名 + 作者搜索并验证目录，列出可用候选，点「换成此书源」即可一键换源并继续阅读。

**书籍封面**
- 修复远程封面全部加载失败：主进程 `covers.get` 与书源请求统一清洗 Referer（去掉 `#🎃 / #@遇知` 等中文片段、去掉行内 JSON 请求参数、转 ASCII），并带浏览器 UA、排除防盗链返回的 HTML 占位页；书城、搜索、书籍详情、书架均可正常显示真实封面。
- 添加书架 / 切换书源时保存 `coverUrl`；书架新增远程封面加载（并发 3），详情页也会为已存在的书籍回填封面地址。

**全局朗读（离开阅读器继续播放）与不中断切换声音**
- 朗读从阅读器页面解耦为全局 `TtsPlayer`：按 Esc/返回或切到书架、书城、我的等其它页面后朗读不中断，页面底部显示全局迷你朗读条（书名/章节/当前角色、上一段、暂停/继续、下一段、切换声音、停止）。
- 朗读自动翻页跨章节由全局朗读器通过 `reader.chapter` 加载下一章并同步阅读进度；阅读器打开时画面跟随当前朗读章节与段落高亮。
- 阅读器「更多 → 阅读设置」弹窗新增「朗读声音」下拉（覆盖所有在线引擎与音色），朗读面板新增「换声音」按钮打开声音选择弹层；迷你朗读条也有「声音」按钮。切换声音 / 引擎不停止当前音频，从下一句开始生效。
- 修复在线朗读预取音频被提前释放的问题。

**书源添加**
- 「添加书源」填地址获取 JSON 时失败自动重试 1 次；输入框提示与说明支持 `https://gooj.top/tvb/s/…/novel/source` 这类直接返回 Legado 书源 JSON 的地址（如 https://gooj.top/tvb/s/n_1d472cc75c567d43/novel/source ），填入后点「添加」即可；Legado 的 `checkKeyWord` 字段会保留用于检测。

**安装包与回归**
- Windows 安装版：`app-windows/release/ONEBOOK-0.2.4-setup.exe`（80,883,516 字节，77.1 MB），SHA-256 `085CC8A362EA609DD3AB3B8227A9E4F2D1AAD7CE27F4ABCF2868CA421D4143ED`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.2.4-portable.exe`（80,752,698 字节，77.0 MB），SHA-256 `BBC7F78706D55D80E7D554B7271B50F2F58773F357A9C8FE6AA708A7F6394DE9`。
- 回归：`npm test` 31 项通过、`npm run test:renderer` 39 项通过；真机 CDP 实测：深度检测标记爱巴士失败（目录）、米读通过；书城/详情/书架封面加载正常；米读详情 220 章展示 + 封面正常。

## Windows v0.2.3 — 2026-12-24

Windows 端修复与优化（Android 仍为 v0.2.2，本次仅更新 Windows）：

**书城缓存与加载**
- 书城结果缓存到本地（按「书源 + 栏目」保存，30 分钟内进入书城直接复用本地缓存，不再每次重复跑书源）；缓存过期时先显示上次缓存再后台更新；状态栏提供「刷新」按钮手动更新；记住上次选择的书源与栏目；缓存写入后立即落盘。
- 修复书城加载为空 / 书籍加载失败：
  - 内置 XPath 子集支持 `text()="…"`、`parent::a`、`ancestor::`、`following-sibling::`、`contains()`、`last()`、`@attr="…"` 等常见写法，修复部分书源详情页目录地址取不到、目录加载失败的问题；
  - 修复 JS 发现页规则里的数组解构箭头参数（`[a, b] =>`）、行内请求参数（`,{"method":"POST",...}`）被当成 URL 路径、JSONPath 递归取值（`$..key`）与模板内 `{{$..key}}` 不被支持的问题，米读、推书君等书源的发现页可以正常加载；
  - 书城书源列表只列出真正能解析出发现页栏目的书源；书源管理标注「书城可发现 / 仅搜索」，避免选到没有发现页的书源只看到空白。

**书源管理**
- 默认最多同时开启 **5 个**书源；尝试开启第 6 个时会提示同时开启过多会导致书城 / 搜索卡顿，并列出当前已开启书源，可一键「关闭并开启」完成替换；新导入书源超过上限时默认关闭。
- 自动排序：已关闭的书源自动排到列表最下方（保留原有相对顺序）。
- 书源超过 10 个时新增「只开启 N 个书源」按钮（N 为 1–5，默认 5），一键关闭多余书源；优先保留当前已开启、健康度「可用」、带书城发现页的书源。

**多角色朗读**
- 「朗读引擎设置」新增「多角色朗读」区块：总开关（默认开启）+ 旁白 / 男声 / 女声三套音色下拉；旁白默认跟随主音色，男声 / 女声未单独指定时使用引擎推荐音色（思必驰：俞师 精品 / 安宁 精品；Edge：云希 阳光 / 晓晓 温柔）。
- 阅读器在线朗读按段落切分旁白与引号内对白，对白按上下文自动切换男声 / 女声；「对白与旁白语速差」「情绪强度」真正作用于每段播放语速；预取下一段音频并支持多角色切换。

**界面**
- 重绘左侧菜单图标：书架（打开的书）、书城（店铺）、书源管理（层叠数据源）、我的（人物轮廓），统一 24×24 线性风格。
- 修复「我的」等列表圆形图标偏上、与文字不对齐的问题（`.row-icon.brand` 与顶部 `.brand` 的 padding / gap 冲突），所有圆形图标容器改为 flex 居中。

**安装包与回归**
- Windows 安装版：`app-windows/release/ONEBOOK-0.2.3-setup.exe`（80,876,321 字节，77.1 MB），SHA-256 `4479A8CB9A840B2DC89C868113811998094AAB7FFCBB210B3786D167978A78A7`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.2.3-portable.exe`（80,745,503 字节，77.0 MB），SHA-256 `07D746593C2F60CD7069F7502CCEA1C4DA20D35D5EAD99EC33E05A10C082436D`。
- 回归：`npm test` 31 项通过、`npm run test:renderer` 36 项通过；打包版 CDP 实测版本 0.2.3、图标居中、书城加载正常。

## Android / Windows v0.2.2 — 2026-12-24

双端版本统一为 **v0.2.2**：Android `versionCode = 3` / `versionName = "0.2.2"`，Windows `0.2.2`。

**听读：新增微软 Edge 朗读引擎（内置第二个在线引擎）**
- 新增内置引擎「微软 Edge 朗读」，提供 **24 个中文音色**（女声 10 / 男声 8 / 方言 6：东北话、陕西话、粤语、台湾腔），默认「晓晓 温柔」；与思必驰一样在朗读设置里直接切换，多音色可用于多角色朗读。
- Edge 音频经官网中转 `https://onebookreader.click/tts`（POST `/v1/audio/speech` 亦兼容 OpenAI 格式）获取，不占客户端密钥。
- 中转启用 **HMAC 动态签名**：请求带 `X-OB-App / X-OB-Ts / X-OB-Nonce / X-OB-Sign`（时间戳 ±5 分钟 + nonce 防重放），Android（`TtsAuth.kt`）与 Windows（`ttsauth.js`）内置同一套签名，仅自家软件可调用；非官网地址的引擎（思必驰、导入源）不受影响。
- 同一引擎失败仍自动回落到系统离线 TTS；「允许内容外发」关闭时一律走系统档。
- 官网部署：`/opt/onebook-tts/server.mjs`（systemd `onebook-tts`，127.0.0.1:18873）+ nginx `location = /tts`、`/v1/audio/speech`，与官网同机、不改 DNS、不污染访问统计。

**发布产物**
- Android 正式签名包：`app-android/release/ONEBOOK-0.2.2.apk`（9,703,168 字节，9.2 MB），SHA-256 `DA8864B15ABA10651E356FEEB9152FFB6BD8BA0CEC2AA9D7914F80B2158FC990`，v2 签名校验通过。
- Windows 安装版：`app-windows/release/ONEBOOK-0.2.2-setup.exe`（80,867,600 字节，77.1 MB），SHA-256 `2F66A32AA78A4782EC1D1E1C021AF23A2DBD8715403D083D9C4A18BF3BA305AF`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.2.2-portable.exe`（80,736,789 字节，77.0 MB），SHA-256 `2CA7ACA1F6C7C0825125B7B01BC2E89FE667EBD4367A5C4A88B5B55874364682`。
- 回归：Windows `npm test` 31 项通过、`npm run test:renderer` 33 项通过；官网 `download/` 与 `index.html`、`download.html`、`compliance.html`、`features.html`、`preview.html` 已更新到 v0.2.2。

## Android / Windows v0.2.1 — 2026-12-23

双端版本号首次统一为 **v0.2.1**（Android `versionCode = 2` / `versionName = "0.2.1"`，Windows `0.2.1`）。

**听读：内置在线朗读引擎（默认）**
- 新增内置「思必驰 AI 朗读」在线引擎（Legado 朗读源 `19db2f5e`，接口 `dds.dui.ai`），共 **68 个音色**：男声 / 女声 / 童声 / 方言（粤语、上海、山东、四川、河南、东北、闽南）/ 英文，默认音色「麻豆 温柔」。
- 在线合成连续失败 2 次，或关闭「允许内容外发」、所选引擎无可用音色时，**自动回落系统离线 TTS** 并在朗读面板提示原因，不静默失败。
- 朗读引擎设置新增：切换引擎（内置在线 / 系统离线 / 自定义）、更换音色（按分组列出）、**导入 Legado 朗读源**（粘贴 JSON 或填地址拉取，支持 `{{…speakText…}}` 模板）、删除自定义引擎。
- 首次启用在线朗读会弹出「内容外发告知」；关闭「允许内容外发」后朗读一律走系统离线 TTS，正文不出端。
- Android：新增 `TtsEngines` / `OnlineTtsPlayer`（OkHttp 取 WAV → 缓存 → MediaPlayer 播放，逐字高亮按真实音频时长驱动）。
- Windows：在线音频由主进程下载后以 blob 交给 `<audio>` 播放（CSP 仅放行 blob:/data:），支持预取下一段。

**书源**
- 简化「添加书源」：Android 书源页右上角「＋」、Windows 书城/书源管理页「＋」改为简单弹窗——填**书源地址**（必填，如 `https://gooj.top/tvb/novel/source.json`）+ **名称**（选填）+ **备注**（选填）即可，规则自动从地址返回的 JSON 获取；名称 / 备注会覆盖书源自带的 `bookSourceName` / `bookSourceComment`。原有「导入书源文件」与「编辑规则」保留。
- 「一键清理失效书源」：Android 书源页顶部清理按钮、Windows 书源管理页按钮，确认后删除全部健康度为「失败」的书源（已加入书架的书籍保留）。
- 书城筛选条不再横向滚动：最多直接显示 3 项 + 「更多」，点击「更多」从左侧弹层（Android 左侧弹窗 / Windows 左侧抽屉）选择书源或栏目，当前选中项高亮且始终可见。

**书城**
- 书城结果缓存：按「书源 + 栏目」保存上次成功加载的书籍（最近 12 个筛选组合、每组最多 90 本）；进入书城先直接显示上次缓存，同时在后台重新跑书源，拿到新结果后整体替换并写回缓存；后台暂无更新时保留缓存并提示。
- 书城加载防卡顿（书源较多时界面不再卡死）：
  - Android：同时最多抓 4 个书源（Semaphore），单源 HTTP 超时收紧到 8 秒、整源超时 12 秒；一次最多聚合 120 本并提前停止等待剩余慢源；列表刷新节流到 150ms 一次；书源筛选解析与缓存读写移出主线程，「换一批 / 按书源筛选 / 搜索」可继续看更多；
  - Windows：主进程按 4 个一批并发抓取，每批之间让出事件循环保持窗口响应，最多聚合 120 本；远程封面限 4 并发并跳过已重绘的旧卡片。

**发布**
- Android 正式签名包：`app-android/release/ONEBOOK-0.2.1.apk`，9,703,168 字节，SHA-256 `D48187E0F468D5BA472755A064DE86079454B40193EE5E887944595F558324DB`（v2 签名，zipalign 通过）。
- Windows 安装版：`app-windows/release/ONEBOOK-0.2.1-setup.exe`，80,866,401 字节（77.1 MB），SHA-256 `05E07552767CD3F9A462CE40E5C84305C1B9BA466A29090D45BF3DA57AA0D0C7`。
- Windows 便携版：`app-windows/release/ONEBOOK-0.2.1-portable.exe`，80,735,592 字节（77.0 MB），SHA-256 `450693A90BCA0A86DE7D7F30ED15850C425B611CB1AC8A38D993A9D1366B22D0`。

## 介绍文案调整 — 2026-12-20

- README（中/英）、桌面版 `package.json`、品牌规范与社交预览图统一为「现代化简约电子书阅读器 · 丰富的插件功能」定位，不再以「本地优先的 Android 与 Windows 阅读器」自称。

## 书源下载推荐 — 2026-12-19

- 项目介绍（README 中英文）、书源文档、官网 FAQ 与文档 FAQ 增加第三方小说书源站点 [gooj.top](https://gooj.top/) 的推荐说明（独立第三方，与本项目无隶属关系）。
- README 去掉官网截图与 App 界面截图，功能介绍改为纯文字；新增「导入教程」：Android / Windows 下导入本地书籍（TXT / EPUB）与导入书源、搜索找书的步骤。

## 更名 ONEBOOK（一书）阅读器 — 2026-12-19

- 软件更名为 **ONEBOOK（一书）阅读器**：应用显示名、官网、文档、品牌素材与截图同步更新。
- 技术标识一并更换：
  - Android 包名 `com.onebook.reader`，应用名 `ONEBOOK`，数据库 `onebook.db`；
  - 书源书籍下载目录 `Download/ONEBOOK/`，备份包命名 `onebook-backup-*.zip`；
  - Windows 安装包 `ONEBOOK-<version>-setup.exe` / `ONEBOOK-<version>-portable.exe`，数据目录 `%APPDATA%\OneBookDesktop`，环境变量 `ONEBOOK_DATA_DIR`。
- 因包名变更，更名前安装的旧版无法覆盖升级：请先在旧版「我的 → 备份与恢复」导出备份，卸载后安装新版并恢复备份。
- 重新签名打包 v0.2.0（v2 签名，证书不变）：9,670,292 字节，SHA-256 `473EE4296AC28792499C521AA37DF5A160E12503DE2F4C44BDC4F47704165635`。

## Android v0.2.0 — 2026-12-18

首个正式版，汇总开发期全部功能。

**阅读**
- Canvas 自绘阅读器：上下连续滚动（默认）、覆盖、左右滑动、无动画四种翻页；惯性、越界阻尼与跨章续滚。
- 排版可调：字号 14–30、行距、段距、页边距；进度按字符位置锚定，重排后回到原句。
- 白、绿、黄、黑四套主题；夜间模式一键在黑色与上一个日间主题间切换。
- 工具层重排：顶栏返回 / 书名 / 书内搜索 / 下载全书；底栏目录 / 书签 / 自动阅读 / 亮度 / 更多；悬浮朗读钮。
- 「原进度」圆钮：目录、进度条、搜索、书签跳转后可一键回到跳转前位置。
- 书内搜索、选区高亮、划线、写想法；标注可整体隐藏。
- 自动阅读按段推进并整段高亮，速度 0.25–3×。

**书源与书城**
- 兼容开源阅读格式的书源 JSON 导入（支持分享文本中夹杂的 JSON 与编码 / zip 包装），自动检测可用状态，搜索 / 目录 / 正文三段测试。
- 书城聚合可用书源发现页，支持按书源、栏目筛选与换一批。
- 多书源统一：同一本书合并为一条，支持切换书源并按章节标题 / 百分比同步进度。
- 规则引擎：CSS、默认 JSoup 规则、基础 XPath、JSONPath、`@js` / QuickJS 沙箱、`{{模板}}`、`##` 替换、`||` / `&&` 组合。

**导入、下载与数据**
- TXT / EPUB 导入：编码识别、章节切分、分片落盘与索引；选文件、扫描文件夹、Wi-Fi 传书、「用其他应用打开」。
- 统一导入：自动嗅探电子书、书源 / 书籍 JSON、备份 zip；书籍 JSON 可直接上架。
- 下载全书：逐章缓存并导出 TXT 到 `Download/ONEBOOK/`，断网可继续阅读。
- 单文件 zip 备份 / 恢复（书架、进度、标注、书源、设置、正文缓存）。
- 笔记与书签页：按书签 / 划线 / 想法筛选，点击直达原文位置。

**系统与性能**
- 插件中心：有声朗读、书源、离线下载、本地导入、数据备份五个内置插件可独立开关；支持 JSON 扩展书源插件包。
- 系统离线 TTS 听读，语速 0.25–3×。
- 启动与切换优化：管理器懒加载、三个 Tab 常驻、书架并发查询、封面字节级 LRU 缓存；冷启动约 0.6–0.9s。
- 移除界面中的灰色边框线，以底色与白卡区分层级；修复滑动翻页卡死、听读引擎发现失败、书源导入正则崩溃等问题。

**发布**
- 新增正式签名流程（v2 签名 + zipalign 校验）；更名后重新打包的 v0.2.0 APK 为 9,670,292 字节。

## Windows v0.1.0 下载包 — 2026-12-19

- 官网下载页新增 Windows 桌面版：提供安装版（NSIS）与便携版两个下载，附大小、SHA-256 与安装步骤；首页、FAQ、合规页同步加入 Windows 入口与说明。
- 下载文件随仓库提供：`apps/web/download/onebook-0.1.0-setup.exe`（80,854,437 字节，SHA-256 `A80EA207…E116`）、`onebook-0.1.0-portable.exe`（80,723,659 字节，SHA-256 `B9972471…8756`）。
- Windows 包为开源构建、未做商业代码签名，首次运行可能出现「未知发布者」提示。

## Windows v0.1.0 — 2026-12

- Electron 32 桌面版：书架、书城、书源管理、阅读器、我的、导入中心、笔记与书签、插件管理、朗读设置。
- 与 Android 对齐的规则引擎、多源统一、TXT / EPUB 导入、下载全书、zip 备份恢复、Wi-Fi 传书（端口 8787）。
- 核心逻辑离线自测 31 项（`npm test`）。

## 官网

- 六个页面：首页、功能、界面、下载、常见问题、合规与版权，桌面与移动端响应式。
- 下载页提供版本信息、SHA-256 校验值与安装 / 升级说明。
