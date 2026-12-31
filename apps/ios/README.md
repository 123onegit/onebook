# ONEBOOK iOS（原生 SwiftUI，自签安装）

> 现代化简约电子书阅读器 · iOS 版为个人自签版本（未签名 IPA），用自己 Apple ID 在手机上签名安装，7 天有效。

## 功能（P0，v0.3.1）

- **书架**：三列封面网格、继续阅读卡片、进度与章节记忆、长按移出书架。
- **书城**：按书源发现页栏目展示；3 列瀑布流分页（每页 24 本，滑到底自动加载下一批，末页显示「已加载全部 N 本」）；「书源 + 栏目」本地缓存 30 分钟，先显示缓存再后台刷新；顶部提示未参与书城的已关闭书源数量；没有发现页、只有搜索地址的书源会自动生成「热门」栏目。
- **搜索**：并发聚合全部已启用、带搜索地址的书源，显示每本来源与最新章；详情页可刷新简介 / 字数 / 封面并提供「加入书架 / 开始阅读」。
- **阅读器**：TXT / 在线章节阅读；主题（纸白 / 护眼 / 米黄 / 夜间 / 纯黑）、字号 / 行距 / 字体（系统 / 宋体 / 楷体）；中间点击显隐菜单；章末「下一章」与「上一章」、目录跳转；阅读进度按章节 + 滚动位置保存。
- **朗读（全局）**：微软 Edge 中转（`onebookreader.click/tts`，带动态签名）、思必驰 AI 朗读、系统离线朗读三选一；24 个 Edge 音色 + 68 个思必驰音色；语速调节；读完本章自动续读下一章；退出阅读器后迷你控制条继续播放。
- **书源管理**：极简添加（地址必填 + 名称 / 备注选填，支持单个书源 JSON 网址、订阅链接或直接粘贴 Legado JSON）；启用开关；深度检测（发现 / 搜索 → 目录 → 正文）；失败标红并可「清理失效」；全部检测。
- **我的**：默认字号、朗读引擎 / 音色、备份导出（分享 JSON）/ 导入恢复、检查更新（读取官网 `update.json`）、官网与开源仓库入口。
- 安装包**不内置任何书源**，全部由用户自行添加。

## 书源规则支持范围

原生实现 Legado 规则子集：JSoup 默认选择器（`class.` / `tag.` / `id.` / `text.` / `children` / 索引）、原生 CSS 选择器、`@属性` / `@text` / `@html` / `@ownText` / `@abs:`、JSONPath（`$.a.b[0][*]`）、`##正则##替换`（`###` 串联）、`||` 备选、`&&` 合并、`{{key}}` / `{{searchKey}}` / `{{page}}` 模板、URL 选项 `,{"method":"POST","body":"...","charset":"gbk","headers":{}}`、GBK / GB18030 / Big5 解码、正文分页（`nextContentUrl` 追一页）。

**不支持**：`@js:` / `<js>` 自定义脚本、XPath、WebView 类书源、音频 / 漫画 / 文件类书源。含 JS 规则的书源会在深度检测中失败并给出原因。

## 工程结构

```
app-ios/
├── project.yml            # XcodeGen 工程描述（bundle id: com.onebook.reader）
├── Support/Info.plist     # 允许 HTTP 明文书源、后台音频、后台朗读
└── ONEBOOK/
    ├── Models.swift       # 书籍 / 书源 / 规则 / 设置 / 缓存 / 备份
    ├── AppModel.swift     # 本地持久化（Application Support/ONEBOOK）、书架 / 书源 / 缓存 / 备份 / 更新
    ├── HTTP.swift         # URLSession 封装、编码探测（GBK/Big5）、header 清洗
    ├── HTML.swift         # 轻量 HTML DOM 解析 + CSS 选择器 + JSoup 选择器兼容
    ├── RuleEngine.swift   # Legado 规则求值、JSONPath、URL 选项解析
    ├── Sources.swift      # 搜索 / 发现 / 详情 / 目录 / 正文 / 深度检测
    ├── TTS.swift          # 音色表、官网朗读签名、全局 TTSPlayer
    ├── RootView.swift / ShelfView.swift / StoreView.swift / SearchView.swift
    ├── BookDetailView.swift / ReaderView.swift / SourcesView.swift / MineView.swift
    └── Assets.xcassets    # AppIcon（1024）与品牌色 AccentColor #0C7FD9
```

## 构建（未签名 IPA）

本机为 Windows，无法直接编译 iOS；构建在 GitHub Actions 的 `macos-15` 机器上完成：`.github/workflows/ios.yml`（push 到 `ios-build` 分支或手动 `workflow_dispatch` 触发）。

```bash
cd apps/ios
brew install xcodegen
xcodegen generate
xcodebuild -project ONEBOOK.xcodeproj -scheme ONEBOOK -configuration Release -sdk iphoneos \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
mkdir -p Payload && cp -R build/Build/Products/Release-iphoneos/ONEBOOK.app Payload/
ditto -c -k --sequesterRsrc --keepParent Payload onebook-0.3.4-unsigned.ipa
```

产物为**未签名 IPA**，不能直接安装：需在 iPhone 上用轻松签等自签工具登录自己的 Apple ID 签名（免费账号 7 天有效、最多 3 个 App），或用 Windows 端 Sideloadly / AltStore 输入自己的 Apple ID 签名安装。

## 版本

- 0.3.4（build 8）：同步三端 v0.3.4 —— 内置 mili 端侧离线朗读（苏晴 / 林溪 / 陆川，正文不出端、断网可用，libmili_engine.a 静态库随 CI 编译 + 4 个 GGUF 随包）；弹窗改为 `appAlert` 自绘圆角卡片 + 胶囊按钮；onebook-0.3.4-unsigned.ipa（20.3 MB）。
- 0.3.1（build 5）：iOS 首个版本，功能对齐双端 0.3.1 的核心阅读链路（书架 / 书城 / 搜索 / 阅读 / 朗读 / 书源管理 / 备份 / 检查更新）。
