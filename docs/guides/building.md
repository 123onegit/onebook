# 构建与运行

## 环境要求

| 部分 | 目录 | 需要 |
| --- | --- | --- |
| Android | `apps/android` | JDK 17（Android Studio 自带 JBR 即可）、Android SDK Platform 35、Build-Tools；Gradle 由 wrapper 自动下载 8.13 |
| Windows 桌面版 | `apps/desktop` | Node.js 20+（开发时使用 v24）、npm |
| 官网 | `apps/web` | 任意静态服务器（如 `python -m http.server`） |

---

## Android 客户端

### 1. 准备 SDK 路径

在 `apps/android/` 下新建 `local.properties`（不要提交）：

```properties
sdk.dir=C\:\\Users\\<you>\\AppData\\Local\\Android\\Sdk
```

或设置环境变量 `ANDROID_HOME`。`JAVA_HOME` 指向 JDK 17：

```powershell
# Windows PowerShell 示例
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
```

### 2. 调试构建

```bash
cd apps/android
./gradlew :app:assembleDebug          # Windows: gradlew.bat :app:assembleDebug
```

产物：`apps/android/app/build/outputs/apk/debug/app-debug.apk`（包名 `com.onebook.reader`，minSdk 26 / targetSdk 35）。

首次构建需要联网下载 Gradle 与依赖；依赖缓存后可加 `--offline`。

### 3. 发布构建与签名

仓库不包含任何签名密钥。要发布自己的版本：

```bash
cd apps/android
keytool -genkeypair -v -keystore keystore/onebook-release.jks -alias onebook \
  -keyalg RSA -keysize 2048 -validity 36500
```

复制 `keystore.properties.example` 为 `keystore.properties` 并填写：

```properties
storeFile=keystore/onebook-release.jks
storePassword=<你的密码>
keyAlias=onebook
keyPassword=<你的密码>
```

然后：

```bash
./gradlew :app:assembleRelease
```

产物：`apps/android/app/build/outputs/apk/release/app-release.apk`。若没有 `keystore.properties`，release 产物为未签名 APK（`app-release-unsigned.apk`），可用于本地验证但无法上架或覆盖安装正式版。

> 之后每次升级必须使用同一个 keystore，否则无法覆盖安装。`keystore.properties`、`*.jks`、`local.properties` 已在 `.gitignore` 中忽略。

版本号在 `apps/android/app/build.gradle.kts` 的 `defaultConfig` 中修改（`versionCode` / `versionName`）。架构说明见 [../architecture/android.md](../architecture/android.md)。

### 4. 说明

- release 默认关闭 R8 与资源压缩（`isMinifyEnabled = false`），避免 QuickJS JS 桥、Gson、OkHttp 的反射与 JNI 被裁剪。若要开启，请完整回归书源搜索 / 目录 / 正文、导入与备份恢复。
- 听读使用系统 TTS，模拟器若没有中文语音包请先在系统设置中安装。

---

## Windows 桌面版

```bash
cd apps/desktop
npm install
npm start            # 启动 Electron
```

### 测试

```bash
npm test             # = node test/run-tests.js
```

离线自测不依赖 Electron：脚本会启动本地 mock 书源站点，覆盖规则引擎、书源解析与三段测试、发现页、TXT / EPUB 导入与去重、结构化导入、文件嗅探、下载全书、备份恢复、插件安装 / 卸载，共 31 项。

可选：设置 `ONEBOOK_REAL_SOURCES=书源1.json;书源2.json` 追加真实站点测试（结果取决于站点当时是否可用）。测试架构见 [../architecture/desktop.md](../architecture/desktop.md)。

### 打包

```bash
npm run build        # NSIS 安装包 + portable 便携版，输出到 apps/desktop/release/
npm run build:dir    # 仅生成未打包目录
```

`package.json` 的 `build` 字段配置了 `appId`、产物命名（`ONEBOOK-<version>-setup.exe`、`ONEBOOK-<version>-portable.exe`）与安装器选项。应用图标由 `npm run icon`（`scripts/make-icon.js`，纯 Node、无外部依赖）生成到 `apps/desktop/build/icon.ico` 与 `icon.png`。

### 数据目录

默认 `%APPDATA%\OneBookDesktop`（存储、设置、备份、启动诊断日志 `startup.log`）。设置环境变量 `ONEBOOK_DATA_DIR` 可指向其他目录，便于测试或多份数据隔离。

---

## 官网

`apps/web/` 是纯静态站点，无需构建：

```bash
cd apps/web
python -m http.server 8080
# 浏览器打开 http://localhost:8080
```

也可以直接双击 `index.html`（全部为相对路径）。部署时把 `apps/web/` 目录整体上传到任意静态托管即可。

发布新版本时的检查清单：

1. 更新 `apps/web/download/` 下的安装包（当前为 `onebook-0.3.0.apk`、`onebook-0.3.0-setup.exe`、`onebook-0.3.0-portable.exe`）。
2. 更新 `apps/web/index.html`、`download.html`、`compliance.html` 中的版本号、体积、SHA-256、更新日志与下载链接（搜索 `0.2.0`、`0.1.0`、`onebook-`）。
3. 重新生成 `docs/assets/screenshots/website/` 下的网站截图（见 [screenshots.md](screenshots.md)）。
4. 校验：桌面 1440 宽与移动 390 宽下首页、功能、界面、下载、FAQ、合规六个页面无横向滚动与错位。
