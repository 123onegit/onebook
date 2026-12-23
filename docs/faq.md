# 常见问题

## 使用

**需要注册或登录吗？**
不需要。没有账号体系，书架、进度、书签与笔记都保存在本机。卸载前可在「我的 → 备份与恢复」导出备份。

**收费吗？有广告吗？**
免费，没有广告、会员或内购。应用是纯工具，不卖书，不提供内容。

**书源从哪里来？**
应用不内置、不分发任何书源。你可以导入自己保存的书源 JSON（兼容开源阅读格式），也可以在书源管理点「＋」填书源地址（名称、备注选填）自动从地址获取规则，或逐条编辑规则；检测为「失败」的书源可在书源页一键清理。需要现成书源可到第三方站点 [gooj.top](https://gooj.top/)（小说书源下载与可用性检测）查找，请自行甄别并合法使用。详见 [book-sources.md](guides/book-sources.md)。

**支持哪些本地格式？**
TXT 与 EPUB。可以选择单个文件、扫描文件夹、通过 Wi-Fi 传书，或在文件管理器 / 微信等应用里用「其他应用打开」直接交给 ONEBOOK。导入时自动识别 UTF-8、GBK / GB18030、UTF-16 与 BOM，并按章节切分。

**下载的书保存在哪？**
书源书籍在阅读器右上角点击下载；全部章节缓存后导出为 TXT，保存在手机 `Download/ONEBOOK/`。已缓存章节断网也能读。

**支持哪些 Android 版本？**
Android 8.0（API 26）及以上。听读使用系统朗读引擎，若手机没有中文语音包，可在系统设置中安装后再用。

**会收集我的数据吗？**
不会。没有统计埋点，没有崩溃上报；网络请求只发往你在书源里填写的域名。详见 [privacy.md](privacy.md)。

**为什么有的书源测试失败？**
常见原因：源站返回 5xx、超时、TLS / 连接被重置、站点需要登录或浏览器验证（Cloudflare 等）、书源使用了当前不支持的能力（`webView`、`Packages.*` 等）。书源编辑页的三段测试会给出具体中文原因；详见 [book-sources.md](guides/book-sources.md) 的「不支持的能力」。

**书城为什么是空的？**
书城只汇总启用且配置了发现页（`exploreUrl`、`enabledExplore`）的可用书源。没有这样的书源时，可以改用书架右上角搜索，或先导入带发现页的书源。

## 开发与构建

**Android 构建报找不到 SDK / JDK？**
在 `apps/android/local.properties` 写入 `sdk.dir=...`（或设置 `ANDROID_HOME`），并让 `JAVA_HOME` 指向 JDK 17。见 [building.md](guides/building.md)。

**没有 keystore 能构建吗？**
可以。`./gradlew :app:assembleDebug` 直接可用；`assembleRelease` 在缺少 `keystore.properties` 时产出未签名 APK。签名步骤见 [building.md](guides/building.md)。

**Windows 版测试为什么不需要 Electron？**
`apps/desktop/test/run-tests.js` 只加载主进程的纯 Node 模块（规则引擎、书源仓储、导入、备份、插件等），并启动一个本地 mock 书源站点，所以 `npm test` 在安装好依赖后即可运行。

**Web 版 / iOS 版有吗？**
仓库目前包含 Android 客户端、Windows 桌面版与官网静态站点。其他平台没有官方实现，欢迎在 Issue 中讨论。

**为什么 release 包没有开启代码压缩？**
QuickJS 的 JS 桥、Gson、OkHttp 依赖反射与 JNI，裁剪配置不完整时容易在书源引擎上出问题；当前版本选择关闭 R8 / 资源压缩以确保行为一致。开启前请完整回归相关路径。
