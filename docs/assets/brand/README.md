# ONEBOOK（一书）阅读器 · 品牌与 LOGO 素材

## 文件

| 文件 | 用途 |
| --- | --- |
| `logo.svg` | 主 LOGO 矢量源文件（64×64 viewBox，品牌蓝圆角矩形 + 白色打开的书） |
| `favicon.svg` | 站点 / 应用图标矢量源文件（圆角更大，适合小尺寸） |
| `logo-1024.png` … `logo-32.png` | 主 LOGO 位图导出（1024 / 512 / 256 / 128 / 64 / 32，透明圆角） |
| `favicon-512.png` … `favicon-16.png` | 图标位图导出（512 / 256 / 128 / 64 / 48 / 32 / 16） |
| `favicon.ico` | 多尺寸 ICO（16 / 24 / 32 / 48 / 64），用于 Windows 版图标与网站图标 |
| `logo-lockup.png` | 横版组合标：图标 + 「ONEBOOK」+ 「一书阅读器 · ONEBOOK READER」，透明底，900×240 |
| `social-preview.png` | 社交分享 / 仓库封面图，1280×640 |

Android 启动图标是矢量自适应图标，源码在 `apps/android/app/src/main/res/`：`drawable/ic_launcher_foreground.xml`（白色打开的书）+ `mipmap-anydpi-v26/ic_launcher.xml`（背景色 `@color/accent` = `#0C7FD9`）。
Windows 版图标由 `apps/desktop/scripts/make-icon.js` 生成到 `apps/desktop/build/icon.ico` 与 `icon.png`，可用 `npm run icon` 重新生成。

## 配色

| 名称 | 色值 | 用途 |
| --- | --- | --- |
| 品牌蓝 | `#0C7FD9` | LOGO 底色、主按钮、选中态、链接强调 |
| 品牌蓝深 | `#0A6BB8` | 按钮按下态 |
| 品牌浅蓝 | `#E7F1FA` | 品牌色浅底、标签底色 |
| 暖纸底 | `#F7F5F1` | 页面 / 卡片画布 |
| 次一级底色 | `#F0EDE6` | 分区背景 |
| 白卡 | `#FFFFFF` | 卡片、面板 |
| 主文字 | `#191919` | 标题、正文 |
| 次文字 | `#5C5A55` | 辅助说明 |
| 弱文字 | `#8A857C` | 分组标题、占位 |
| 绿（合规 / 成功） | `#5F7A55` / 底色 `#EAF2E8` | 「全部数据都在本机」、通过状态 |
| 黄（警告） | `#9A7A43` / 底色 `#F6EFDF` | 偏慢、提示 |
| 红（危险） | `#C26A6A` / 底色 `#F7EAE8` | 失败、删除 |

阅读器四套纸色：

| 主题 | 背景 | 正文 |
| --- | --- | --- |
| 白 | `#FFFFFF` | `#191919` |
| 绿 | `#E8F0E4` | `#26301F` |
| 黄 | `#F4EDD0` | `#2B2620` |
| 黑 | `#1A1A1A` | `#D8D4CC` |

## 字体

- 界面：`"PingFang SC", "HarmonyOS Sans SC", "MiSans", "Microsoft YaHei UI", "Microsoft YaHei", "Noto Sans SC", system-ui, sans-serif`
- 阅读正文：`"Songti SC", "Noto Serif SC", "Source Han Serif SC", "STSong", "SimSun", serif`
- 等宽（校验值、代码）：`ui-monospace, "SFMono-Regular", "Cascadia Mono", "Consolas", monospace`

以上均为系统字体回退链，不需要随应用分发字体文件。

## 使用规范

- **留白**：LOGO 四周至少保留图标边长的 1/4 作为净空区，不要在净空区内放文字或其他图形。
- **最小尺寸**：图标不小于 16px；小于 32px 时请使用 `favicon.svg` 版本（圆角更大、图形更清晰）。
- **颜色**：深色背景上使用原版（蓝底白书）；不要把底色改成非品牌色，不要给白色书本加描边或渐变。
- **禁止**：拉伸变形、旋转、加投影 / 发光、裁切圆角、在图标上叠加文字或角标、用其他图形替换书本。
- **组合标**：优先使用 `logo-lockup.png`；黑白印刷场景可将品牌蓝替换为纯黑，白色书本保持留白。
- **文案**：产品全称为「ONEBOOK（一书）阅读器」，可简称「ONEBOOK」或「一书阅读器」；定位为「现代化简约电子书阅读器」，主打干净克制的界面与丰富的插件功能（朗读、书源、离线下载、本地导入、数据备份可按需开关）；一句话可以使用「你的书，你的书源，一个干净的阅读器」。

## 重新生成

LOGO 位图由 SVG 源文件用 Chromium 逐尺寸渲染（透明底），再由 PNG 合成 ICO；组合标与社交预览图由固定尺寸的 HTML 模板渲染。更新 `logo.svg` / `favicon.svg` 后按同尺寸重新导出同名文件即可，无需改源码。
