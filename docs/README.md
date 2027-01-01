# 文档导航

## 架构 `architecture/`

先看总览与架构图，再按需进入各专题。

| 文档 | 内容 |
| --- | --- |
| [architecture/README.md](architecture/README.md) | 整体架构图、设计原则、分层、关键架构决策 |
| [architecture/android.md](architecture/android.md) | Android 包结构、启动与导航、界面与能力协作、插件门控、性能取舍 |
| [architecture/desktop.md](architecture/desktop.md) | Windows 版进程边界、主进程模块、与 Android 的对应关系、测试架构 |
| [architecture/macos.md](architecture/macos.md) | macOS 原生版（SwiftUI）：复用 iOS 核心的方式、`Mac*.swift` 界面层、存储与备份、朗读与 mili 静态库、CI 构建与发布 |
| [architecture/reader-engine.md](architecture/reader-engine.md) | 阅读链路：内容抽象、章节加载、排版配置、`ReaderView`、自动阅读与听读、标注、进度回写 |
| [architecture/source-engine.md](architecture/source-engine.md) | 书源引擎：解析与存储、调度、URL 模板、HTTP、规则求值、发现页、三段测试与健康度 |
| [architecture/data-model.md](architecture/data-model.md) | 七张表、关系、文件布局、备份格式与数据生命周期 |

架构图源文件（SVG）在 [architecture/diagrams/](architecture/diagrams/)。

## 指南 `guides/`

| 文档 | 内容 |
| --- | --- |
| [guides/building.md](guides/building.md) | Android / Windows / iOS / macOS / HarmonyOS / 官网的环境要求、构建、签名、测试与发布检查清单 |
| [guides/book-sources.md](guides/book-sources.md) | 书源 JSON 字段、规则语法支持范围、发现页写法、不支持的能力 |
| [guides/plugins.md](guides/plugins.md) | 内置插件开关与扩展书源插件包格式 |
| [guides/screenshots.md](guides/screenshots.md) | 网站截图、界面示意与品牌素材索引 |

## 其他

| 文档 | 内容 |
| --- | --- |
| [privacy.md](privacy.md) | 数据与隐私：存储位置、网络行为、权限、备份与合规边界 |
| [faq.md](faq.md) | 使用与开发常见问题 |
| [assets/brand/README.md](assets/brand/README.md) | LOGO 源文件、配色、字体与使用规范 |
| [assets/screenshots/](assets/screenshots/) | 网站截图（桌面端 / 移动端）与界面示意图 |
| [../apps/macos/README.md](../apps/macos/README.md) | macOS 原生版目录结构、功能清单、构建与已知说明（v0.3.5） |
| [../apps/harmony/README.md](../apps/harmony/README.md) | HarmonyOS NEXT 版（P0）目录结构、功能清单、DevEco 编译步骤与已知差异（v0.3.5） |

仓库级文档：[../README.md](../README.md) · [../CHANGELOG.md](../CHANGELOG.md) · [../CONTRIBUTING.md](../CONTRIBUTING.md) · [../SECURITY.md](../SECURITY.md) · [../LICENSE](../LICENSE)
