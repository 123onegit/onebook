# ONEBOOK 鸿蒙版（HarmonyOS NEXT · ArkTS / ArkUI）

> 现代化简约电子书阅读器 · 无账号、无广告、无遥测。安装包**不内置任何书源**，由你自己添加 Legado 格式书源。

- 版本：**v0.3.5**（versionCode 9），`compatibleSdkVersion: 5.0.0(12)`，`runtimeOS: HarmonyOS`
- 包名：`com.onebook.reader.harmony`
- 定位：**P0 核心闭环**（与 iOS / macOS / Windows / Android 版的核心阅读链路对齐）

## 功能（P0）

| 模块 | 说明 |
| --- | --- |
| 书架 | 按最近阅读排序、继续阅读卡片（进度条）、长按移出书架；未加载目录的旧书点开会自动拉目录 |
| 书城 | 按书源的发现页栏目浏览；每页 24 本、滚动到底自动加载下一批、末页显示「已加载全部 N 本」；先显示缓存再后台刷新；顶部提示「有 N 个已关闭书源未参与书城」；只有搜索地址的书源自动生成「热门」栏目 |
| 搜索 | 并发搜索全部已启用且带搜索地址的书源（并发 4、单源超时 14s），聚合去重并显示失败数量 |
| 详情 | 详情页字段补全（规则求值）、加入书架、开始阅读（先拉目录再进阅读器） |
| 阅读器 | 5 套主题（纸白 / 护眼 / 米黄 / 夜间 / 纯黑）、字号 13–30、行距 2–20、系统/衬线/等宽字体、章节底部「下一章 / 上一章」、目录面板（定位当前章）；阅读进度按「章节 + 滚动比例」保存 |
| 朗读（全局） | 按标点切句 → 在线合成 → 顺序播放并预取下一句；离开阅读器回到书架 / 书城仍有全局迷你控制条；读完本章自动续读下一章；换引擎 / 换音色下一句生效 |
| 朗读引擎 | `edge`（官网中转 `onebookreader.click/tts`，HMAC-SHA256 动态签名，24 个音色，默认）、`sibichi`（思必驰公开源 `dds.dui.ai`，68 个音色）、`system`（CoreSpeechKit 系统离线朗读）；在线连续失败 3 次自动降级系统朗读 |
| 书源管理 | 极简添加（地址必填 + 名称/备注选填，可填 URL 或直接粘贴 Legado JSON）；开关、单源检测、全部检测、清理失效、删除；深度检测（发现/搜索 → 详情 → 目录 → 正文），失败标红并写明原因 |
| 我的 | 书源管理入口、默认字号、朗读引擎 / 音色 / 自动续读、备份导出（写入应用文件目录）/ 导入（粘贴 JSON）、检查更新（`update.json`）、官网与开源仓库链接 |

界面规范：无横向滚动条（列表 / 面板全部纵向滚动）；弹层与左侧抽屉点击外部即关闭；全部弹窗使用自绘 `AppDialog`（暗色遮罩 + 白色圆角卡片 + 胶囊按钮），界面语言中文。

## 目录结构

```
app-harmony/
├── AppScope/app.json5                  # 应用级配置（bundleName、版本、图标、名称）
├── build-profile.json5                 # 产品 / 模块 / SDK 配置（HarmonyOS 5.0.0(12)）
├── hvigorfile.ts / oh-package.json5 / hvigor/hvigor-config.json5
├── entry/
│   └── src/main/
│       ├── module.json5                # entry 模块、EntryAbility、INTERNET 权限
│       ├── ets/
│       │   ├── entryability/EntryAbility.ets   # 初始化 Store / TtsPlayer，加载 pages/Index
│       │   ├── pages/Index.ets                 # 底部 4 Tab + 全局迷你朗读条 + Toast + 覆盖层
│       │   ├── common/                         # Util（正则/切句/并发限制）、Json（动态 JSON 访问）、Theme（阅读主题）
│       │   ├── model/Models.ets                # 数据模型 + Legado 书源解析
│       │   ├── model/Store.ets                 # 本地存储（fileIo JSON 文件）+ 极简状态总线 + 导航状态
│       │   ├── net/HttpUtil.ets                # URL 编解码/相对地址解析/header 解析/字符集嗅探（纯逻辑）
│       │   ├── net/Http.ets                    # NetworkKit 封装（二进制优先、TextDecoder 解 GBK/GB18030/Big5）
│       │   ├── engine/Html.ets                 # 轻量 HTML DOM + 解析器（与 iOS 同逻辑）
│       │   ├── engine/Css.ets                  # CSS 选择器子集 + Legado/JSoup 默认语法
│       │   ├── engine/RuleEngine.ets           # Legado 规则求值（@text/@ownText/@html/@abs:、||、&&、##替换、JSONPath、URL 模板）
│       │   ├── engine/SourceEngine.ets         # 搜索 / 发现页 / 详情 / 目录 / 正文 / 深度检测
│       │   ├── tts/TtsVoices.ets               # 音色表（24 Edge + 68 思必驰，与 iOS TTS.swift 同步）
│       │   ├── tts/TtsAuth.ets                 # 官网朗读中转动态签名（CryptoArchitectureKit）
│       │   ├── tts/TtsPlayer.ets               # 全局朗读播放器（AVPlayer + CoreSpeechKit）
│       │   └── views/                          # Widgets / ShelfPage / StorePage / SearchPage / DetailView / ReaderPage / SourcesPage / MinePage
│       └── resources/base/...                  # 图标、颜色、字符串、main_pages.json
└── tools/
    ├── check-ets.mjs                           # .ets 静态自检（括号配平、import/导出交叉校验）
    └── logic-test/                             # Node + TypeScript 逻辑回归（tsc 类型检查 + esbuild 运行，178 项断言）
```

## 如何编译安装包（DevEco Studio）

本机（Windows）未安装鸿蒙 SDK / DevEco Studio，仓库内已做的是：**Node 侧逻辑回归（tsc + 178 项断言全过）+ .ets 静态自检**。出 HAP 只需：

1. 用 **DevEco Studio 5.0.5 及以上**（HarmonyOS NEXT，API 12 SDK）打开 `app-harmony` 目录；首次打开等待 hvigor 同步完成（若提示插件版本不匹配，按 IDE 提示 Sync 即可）。
2. `File → Project Structure → Signing Configs`：勾选 *Automatically generate signature*，登录华为开发者账号（真机调试 / 自动签名均可）。
3. 选择 `entry` 模块，`Build → Build Hap(s)/APP(s) → Build Hap(s)`，产物在 `entry/build/default/outputs/default/entry-default-signed.hap`。
4. 真机安装：`hdc install entry-default-signed.hap`（或 DevEco 直接点运行）。

命令行（已装 Command Line Tools 的环境）：

```bash
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

## 本机可复现的自检

```bash
# 1) 核心逻辑回归：复制 common/model/net/engine/tts 的 .ets 为 .ts，用 @kit 模拟实现跑通
cd tools/logic-test
npm install            # 仅首次（esbuild + typescript）
node run.mjs           # tsc 类型检查 + 178 项断言

# 2) .ets 静态自检（括号配平、导入导出名）
node ../check-ets.mjs
```

逻辑回归覆盖：文本/切句工具、正则、JSON 工具、HTML 解析与实体、CSS 选择器与 JSoup 语法、JSONPath、Legado 规则求值（列表/字段/替换/JSONPath/URL 模板/header 解析）、书源解析、搜索/发现页/详情/目录/正文/深度检测（基于 Mock 站点的端到端）、GBK/GB18030 解码、LocalStore（导入、书架、进度、缓存、备份、更新检查、清理失效）、朗读签名独立验签、音色表。

## 与 iOS / 桌面版的差异（P0 范围说明）

| 项 | 说明 |
| --- | --- |
| 端侧 mili 离线朗读 | **未包含**（P0）。鸿蒙版提供 Edge / 思必驰在线朗读 + 系统离线朗读；若选到 `mili` 会自动降级系统朗读并提示。后续可把 `mili-engine` 用 NDK 交叉编译出 `arm64-v8a` `.so` 后接入 |
| 本地导入 TXT / EPUB、Wi-Fi 传书、漫画、插件中心 | 未包含（P0 仅书源链路） |
| GBK 站点搜索词编码 | 鸿蒙端未内置 GBK 编码表，GBK 站点搜索关键词按 UTF-8 发送（多数站点仍可识别）；**页面解码**（GBK / GB18030 / Big5）正常 |
| 备份导出 | 写入应用文件目录 `filesDir/onebook-backup-*.json` 并弹窗显示完整路径（P0 不接系统分享 / 文件选择器） |
| 系统朗读暂停 | CoreSpeechKit 不支持暂停续播：暂停即停止当前句，继续时重读本句（在线引擎走 AVPlayer，暂停 / 继续正常） |
| 翻页方式 | 仅上下连续滚动（P0） |

## 版本

- **0.3.5**（versionCode 9）：鸿蒙版首个版本，P0 核心闭环（书架 / 书城 / 搜索 / 详情 / 阅读器 / 全局朗读 / 书源管理 / 我的）。
