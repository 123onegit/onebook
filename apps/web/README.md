# ONEBOOK（一书）阅读器 · 官网

纯静态站点，无构建步骤、无外部依赖。

## 本地预览

```bash
python -m http.server 8080
# 打开 http://localhost:8080
```

也可以直接打开 `index.html`（全部使用相对路径）。

## 页面

| 文件 | 内容 |
| --- | --- |
| `index.html` | 首页：首屏、三个「无」、功能概览、四个界面示意、下载 CTA、合规说明 |
| `features.html` | 六项功能详情、插件中心、四步流程 |
| `preview.html` | 书架 / 书城 / 阅读器 / 我的界面示意与四套阅读主题 |
| `download.html` | Android / Windows / iOS 紧凑下载列表：每端一行（版本 / 系统要求 / 体积 + 下载按钮），SHA-256 与安装步骤折叠在行内；公共信息条、更新日志、升级说明 |
| `ios-sign.html` | iOS 安装教程：下载 IPA，外链电脑端（B 站视频 + designshidai.com 文字教程）与 iOS 端（B 站视频）的 IPA 安装教程，附续签与常见问题 |
| `faq.html` | 常见问题 |
| `feedback.html` | 留言反馈：邮箱 + 邮箱验证码提交留言（对接 `/api/feedback/*`） |
| `compliance.html` | 合规与版权 |
| `404.html` | 404 页 |

资源：`css/style.css`、`js/main.js`、`js/feedback.js`、`assets/logo.svg`、`assets/favicon.svg`、`assets/hero-covers.jpg`。

iOS IPA 安装教程不托管在站内，`ios-sign.html` 只列出外链：电脑端视频（B 站 `BV1Jg4y1n7hi`）、电脑端文字教程（`designshidai.com/34343.html`）、iOS 端视频（B 站 `BV1Zmgj66E9b`）。

留言页依赖线上服务 `onebook-feedback`（`/opt/onebook-feedback`，nginx 反代 `/api/feedback/`、`/go/dlN` 与后台路径）；纯静态本地预览时只有页面样式，发码/提交不可用。下载按钮统一走 `/go/dlN` 动态跳转（`dl1` Android APK、`dl2` Windows 安装版、`dl3` Windows 便携版、`dl4` iOS 未签名 IPA），目标地址由后台「下载链接」维护。

线上地址：`https://onebookreader.click/`（裸域为 canonical，`www` 301 到裸域）。各页 `<head>` 已写入 `canonical`、`og:url`、`og:image` 与 Twitter Card；`robots.txt` 指向 `sitemap.xml`，新增页面时同步更新 `sitemap.xml` 与各页 `canonical` / `og:url`。

下载目录 `download/`：

| 文件 | 平台 | 版本 / 说明 |
| --- | --- | --- |
| `onebook-0.3.4.apk` | Android 8.0+ | v0.3.4 |
| `onebook-0.3.4-setup.exe` | Windows 10 / 11（x64）安装版 | v0.3.4 |
| `onebook-0.3.4-portable.exe` | Windows 10 / 11（x64）便携版 | v0.3.4 |

iOS 未签名 IPA（`onebook-0.3.4-unsigned.ipa`，20.3 MB，SHA-256 `824939AC6DA503A3124A5B5F4E57CC5902A166DA68CC0A2BAE822BB0ED7C7030`）不随站点直链分发，与 Android / Windows 安装包一样通过夸克网盘（`/go/dl4` → links.json）提供。

## 发布新版本

1. 替换 `download/` 下对应平台的安装包文件名。
2. 更新 `index.html`、`download.html`、`ios-sign.html`、`compliance.html`、`faq.html` 中的版本号、体积、SHA-256、更新日志与下载链接（搜索 `0.2.0`、`0.1.0`、`onebook-`）。
3. 同步更新线上 `/update.json` 的 `latest` / `android` / `windows` / `ios` 版本、体积、SHA-256 与更新说明。
4. 重新生成 `docs/assets/screenshots/website/` 下的截图（见 [../../docs/guides/screenshots.md](../../docs/guides/screenshots.md)）。

品牌素材与配色规范见 [../../docs/assets/brand/README.md](../../docs/assets/brand/README.md)。
