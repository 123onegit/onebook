# 截图与品牌素材索引

所有截图均由仓库内的站点与界面示意在本地渲染生成（Chromium，桌面 1440×900 / 移动 390×844 @2x，界面示意 @2x），可随版本更新重新截取。素材目录：`docs/assets/`。

## 官网截图 — 桌面端

目录：`docs/assets/screenshots/website/desktop/`

| 文件 | 尺寸 | 内容 |
| --- | --- | --- |
| `index-hero.png` | 1440×900 | 首页首屏：主标题、下载按钮、阅读器示意与封面墙背景 |
| `index.png` | 1440×3668 | 首页整页：首屏、三个「无」、功能概览、四个界面、下载 CTA、合规说明、页脚 |
| `features.png` | 1440×2851 | 功能页：六张功能卡、插件中心、四步流程 |
| `preview.png` | 1440×2184 | 界面页：书架 / 书城 / 阅读器 / 我的四个示意与四套阅读主题 |
| `download.png` | 1440×2077 | 下载页：版本信息、SHA-256、安装步骤、更新日志、升级说明 |
| `faq.png` | 1440×1492 | 常见问题页 |
| `compliance.png` | 1440×2022 | 合规与版权页 |

## 官网截图 — 移动端

目录：`docs/assets/screenshots/website/mobile/`（390 视口 @2x，宽 780）

| 文件 | 内容 |
| --- | --- |
| `index-hero.png` / `index.png` | 首页首屏 / 整页（含移动端折叠菜单形态） |
| `features.png` | 功能页整页 |
| `preview.png` | 界面与阅读主题整页 |
| `download.png` | 下载页整页 |
| `faq.png` | 常见问题整页 |
| `compliance.png` | 合规与版权整页 |

## 应用界面示意

目录：`docs/assets/screenshots/app-ui/`（来自官网界面页的 HTML/CSS 示意图，实际界面以应用为准）

| 文件 | 内容 |
| --- | --- |
| `01-shelf.png` | 书架：继续阅读、筛选、三列封面墙、底部 Tab |
| `02-store.png` | 书城：书源筛选、栏目筛选、书源角标 |
| `03-reader.png` | 阅读器：正文、顶栏、悬浮朗读钮、底栏五项 |
| `04-mine.png` | 我的：本地数据状态条、笔记与书签、插件管理、备份与恢复 |
| `05-reading-themes.png` | 四套阅读主题色卡（白 / 绿 / 黄 / 黑） |

## LOGO 与品牌素材

目录：`docs/assets/brand/`，说明见 [assets/brand/README.md](../assets/brand/README.md)。

| 文件 | 说明 |
| --- | --- |
| `logo.svg` | 主 LOGO 矢量源文件（64×64 viewBox，圆角矩形 `rx=16`） |
| `favicon.svg` | 站点 / 应用图标矢量源文件（圆角更大 `rx=20`） |
| `logo-{1024,512,256,128,64,32}.png` | 主 LOGO 各尺寸 PNG（透明圆角） |
| `favicon-{512,256,128,64,48,32,16}.png` | 图标各尺寸 PNG |
| `favicon.ico` | 多尺寸 ICO（16 / 24 / 32 / 48 / 64） |
| `logo-lockup.png` | 横版组合标（图标 + ONEBOOK + 一书阅读器 · ONEBOOK READER，透明底） |
| `social-preview.png` | 社交分享 / 仓库封面图 1280×640 |

## 重新截图

```python
# 伪代码：需要 Python 3 + playwright（已安装 chromium）
# 1. 打开 file:///<repo>/apps/web/<page>.html
# 2. 注入样式关闭入场动画：.reveal{opacity:1!important;transform:none!important}
# 3. 桌面 1440×900 整页截图 → docs/assets/screenshots/website/desktop/<page>.png
# 4. 移动 390×844、deviceScaleFactor=2、is_mobile=True 整页截图 → docs/assets/screenshots/website/mobile/<page>.png
# 5. 在 preview.html 对 .screens .phone 逐个元素截图（@2x）→ docs/assets/screenshots/app-ui/0N-*.png
```

需要更新截图的场景：官网改版、版本号 / 下载页信息变更、界面示意调整。
