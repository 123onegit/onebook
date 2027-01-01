# ONEBOOK macOS 版（原生 SwiftUI）

> 现代化简约电子书阅读器 · 无账号、无广告、无遥测。安装包**不内置任何书源**，由你自己添加 Legado 格式书源。

- 版本：**v0.3.5**（build 9），Bundle ID `com.onebook.reader.macos`，最低系统 **macOS 14.0**，通用二进制（arm64 + x86_64）
- 形态：**原生 SwiftUI 桌面应用**（不是 Electron），与 iOS 版共用同一套核心源码

## 结构

```
app-macos/
├── project.yml                       # XcodeGen 工程描述（macOS target，引用 ../ios/ONEBOOK 的核心源码）
├── Support/Info.plist                # macOS Info.plist（NSAllowsArbitraryLoads 等）
└── ONEBOOK/                          # macOS 专属界面
    ├── OneBookMacApp.swift           # @main、AppDelegate
    ├── MacRootView.swift             # 侧边栏（书架/书城/搜索/书源管理/我的）+ 详情弹层 + 阅读器全屏层 + Toast + 侧栏朗读控制
    ├── MacShelfView.swift            # 书架（自适应网格、继续阅读卡片、右键菜单移出）
    ├── MacStoreView.swift            # 书城（书源菜单、栏目条、每页 24 本自动翻页、缓存先显后刷、关闭书源提示）
    ├── MacSearchView.swift           # 搜索
    ├── MacDetailView.swift           # 书籍详情（居中卡片弹层）
    ├── MacReaderView.swift           # 阅读器（5 主题、字号/行距/字体、目录侧栏、设置侧栏、朗读状态条；Esc 退出、←/→ 章节）
    ├── MacSourcesView.swift          # 书源管理（开关、检测、删除、全部检测、清理失效、添加书源表单）
    ├── MacMineView.swift             # 我的（默认字号、引擎/音色、备份导出/导入 NSSavePanel/NSOpenPanel、检查更新、官网）
    ├── MacSupport.swift              # NSSavePanel / NSOpenPanel / 打开外链
    └── Assets.xcassets               # AppIcon（16–1024 全尺寸）与 AccentColor
```

**与 iOS 共用（单一源码在 `apps/ios/ONEBOOK`，由 `project.yml` 的 `sources: ../ios/ONEBOOK` 引入，无拷贝）：**
`TextUtil.swift`、`Models.swift`、`HTTP.swift`、`HTML.swift`、`RuleEngine.swift`、`Sources.swift`、`TTS.swift`（`AVAudioSession` 加 `#if os(iOS)` 守卫）、`MiliEngine.swift`、`AppModel.swift`、`AppAlert.swift`、`Support.swift`（`UIKit` 加 `canImport` 守卫）、`MiliBridge.h`（桥接头）、`mili/*.gguf`（4 个离线朗读模型，作为 Resources 打包）。

## 功能（与 iOS v0.3.4/0.3.5 对齐）

- 书架 / 书城 / 搜索 / 详情 / 阅读器 / 书源管理 / 我的（桌面侧边栏布局）
- 阅读器：纸白 / 护眼 / 米黄 / 夜间 / 纯黑 5 套主题，字号 13–30，行距 2–20，系统 / 宋体（Songti SC）/ 楷体（Kaiti SC），目录侧栏定位当前章，阅读进度按「章节 + 滚动比例」保存
- 全局朗读：**mili 端侧离线朗读（内置，默认）**、微软 Edge（官网中转动态签名）、思必驰 AI、系统离线（AVSpeechSynthesizer）；按标点切句、预取下一句、读完自动续读下一章；离开阅读器后侧边栏仍有暂停 / 停止；在线引擎连续失败 3 次降级系统朗读
- 书源：极简添加（地址 + 名称 + 备注），深度检测（发现/搜索 → 详情 → 目录 → 正文），失败标红、一键清理失效
- 备份：导出 JSON（NSSavePanel）/ 导入（NSOpenPanel），不覆盖当前设置
- 检查更新（`onebookreader.click/update.json`）

## 构建

产物由 GitHub Actions 的 `.github/workflows/macos.yml` 在 `macos-15` 上生成（推送 `macos-build` 分支或手动 `workflow_dispatch`）：

1. `brew install xcodegen`
2. 编译 mili 静态库：`cargo build --release --lib --target aarch64-apple-darwin` 与 `x86_64-apple-darwin`，`lipo -create` 合成通用 `apps/macos/native/libmili_engine.a`
3. `cd apps/macos && xcodegen generate`
4. `xcodebuild -project ONEBOOK.xcodeproj -scheme ONEBOOK -configuration Release -destination 'generic/platform=macOS' ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO ...`
5. 打包 `onebook-0.3.5-macos-universal.zip` 与 `.dmg`，上传到 GitHub Release `macos-v0.3.5`

本机（macOS）构建：

```bash
brew install xcodegen
# 先按 CI 的方式编译 libmili_engine.a 放到 apps/macos/native/
cd apps/macos && xcodegen generate
open ONEBOOK.xcodeproj    # 或 xcodebuild ... build
```

## 已知说明

- **未签名未公证**（与 Windows 版一致，开源构建不做商业签名）：首次打开若提示「已损坏」或「无法验证开发者」，执行
  `xattr -cr /Applications/ONEBOOK.app` 后再打开，或右键 → 打开。
- 朗读时结束本章自动续读依赖 `TTSPlayer.onNeedNextChapter`，离开阅读器后当前章读完即停（与 iOS 行为一致）；语速滑块对 mili / 在线引擎（`AVAudioPlayer.rate`）与系统朗读（`AVSpeechUtterance.rate`）均生效。
- 阅读界面点击正文不会隐藏工具栏（保持桌面端操作直观），返回请点左上角返回按钮或按 `Esc`；`←` / `→` 切换上一章 / 下一章。

## 版本

- **0.3.5**（build 9）：macOS 原生版首个版本；产物见 Release `macos-v0.3.5`
  （`onebook-0.3.5-macos-universal.dmg` ≈ 25.0 MB、`onebook-0.3.5-macos-universal.zip` ≈ 24.3 MB）。
