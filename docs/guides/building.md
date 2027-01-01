# 构建与运行

## 环境要求

| 部分 | 目录 | 需要 |
| --- | --- | --- |
| Android | `apps/android` | JDK 17（Android Studio 自带 JBR 即可）、Android SDK Platform 35、Build-Tools；Gradle 由 wrapper 自动下载 8.13 |
| Windows 桌面版 | `apps/desktop` | Node.js 20+（开发时使用 v24）、npm |
| iOS 原生版 | `apps/ios` | macOS + Xcode、XcodeGen、Rust（CI 用 `ios.yml` 在 macOS runner 上编译） |
| macOS 原生版 | `apps/macos` | macOS 14+ + Xcode 15+、XcodeGen、Rust（CI 用 `macos.yml` 的 `macos-15` runner） |
| HarmonyOS NEXT 版 | `apps/harmony` | DevEco Studio 5.0.5+（HarmonyOS NEXT，API 12 SDK）；离线逻辑测试只需 Node.js 20+ |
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

## macOS 原生版

`apps/macos` 是 SwiftUI 原生应用，核心源码直接引用 `apps/ios/ONEBOOK`（见 `apps/macos/project.yml` 的 `sources: ../ios/ONEBOOK`），不需要拷贝文件；只有 `Mac*.swift` 界面层是本目录独有的。

### 1. 准备 mili 通用静态库（在 macOS 上）

```bash
rustup target add aarch64-apple-darwin x86_64-apple-darwin
cd apps/ios/native/mili-engine/ios-ffi
cargo build --release --lib --target aarch64-apple-darwin
cargo build --release --lib --target x86_64-apple-darwin
mkdir -p ../../../../macos/native
lipo -create \
  target/aarch64-apple-darwin/release/libmili_engine.a \
  target/x86_64-apple-darwin/release/libmili_engine.a \
  -output ../../../../macos/native/libmili_engine.a
```

### 2. 生成工程并编译

```bash
brew install xcodegen
cd apps/macos
xcodegen generate
xcodebuild -project ONEBOOK.xcodeproj -scheme ONEBOOK -configuration Release \
  -destination 'generic/platform=macOS' ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

产物：`apps/macos/build/Build/Products/Release/ONEBOOK.app`（通用二进制，未签名）。也可以 `open ONEBOOK.xcodeproj` 后用 Xcode 运行（调试时需自行在 Build Settings 里签名，或选择 "Sign to Run Locally"）。

### 3. CI 构建与发布

`.github/workflows/macos.yml`（推送 `macos-build` 分支或手动 `workflow_dispatch`）：

1. `syntax`：Linux 容器里 `swiftc -typecheck` 核心逻辑文件（`TextUtil / Models / HTTP / HTML / RuleEngine / Sources`）。
2. `dmg`（`macos-15`）：`brew install xcodegen` → 按上面第 1 步编译 mili 通用库 → `xcodegen generate` → `xcodebuild`（通用二进制、不签名）→ `ditto -c -k --sequesterRsrc --keepParent` 出 zip、`hdiutil create -volname "ONEBOOK" -format UDZO` 出 dmg → `gh release upload` 到 Release `macos-v0.3.5`（`onebook-0.3.5-macos-universal.dmg` / `.zip`）。
3. 失败时把 `xcodebuild.log` 里的 `error:` 行与日志尾部写入 `macos-ci-log` 分支，便于排查。

### 4. 说明

- 分发包**未签名未公证**（与 Windows 版一致）：首次打开若提示「已损坏」或「无法验证开发者」，执行 `xattr -cr /Applications/ONEBOOK.app` 后再打开，或右键 → 打开。要正式分发需自行配置 Developer ID 签名与公证。
- 版本号与产物名在 `apps/macos/project.yml`（`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`）与 `macos.yml`（文件名、`TAG`）中同步修改。
- mili 权重不做拷贝，随包引用 `apps/ios/ONEBOOK/mili/*.gguf`（XcodeGen `buildPhase: resources`）。

架构见 [../architecture/macos.md](../architecture/macos.md)，目录说明见 [../../apps/macos/README.md](../../apps/macos/README.md)。

---

## HarmonyOS NEXT 版（P0）

`apps/harmony` 是 ArkTS / ArkUI 工程（Stage 模型，`compatibleSdkVersion 5.0.0(12)`，`runtimeOS: HarmonyOS`，包名 `com.onebook.reader.harmony`）。

1. 用 **DevEco Studio 5.0.5+** 打开 `apps/harmony`，等待 hvigor 同步完成（若提示插件版本不匹配，按 IDE 提示 Sync）。
2. `File → Project Structure → Signing Configs` 勾选 *Automatically generate signature* 并登录华为开发者账号。
3. 选中 `entry` 模块，`Build → Build Hap(s)/APP(s) → Build Hap(s)`，产物在 `entry/build/default/outputs/default/entry-default-signed.hap`；`hdc install entry-default-signed.hap` 安装到真机。

命令行（已安装 Command Line Tools 时）：

```bash
hvigorw assembleHap --mode module -p product=default -p buildMode=release --no-daemon
```

不需要鸿蒙 SDK 的离线自检（Node 20+）：

```bash
cd apps/harmony/tools/logic-test
npm install           # esbuild + typescript
node run.mjs          # tsc 类型检查 + 178 项核心逻辑断言（@kit.* 用模拟实现）
node ../check-ets.mjs # 24 个 .ets 的括号配平与导入导出自检
```

说明：本仓库未附带 HAP 产物；P0 不含 mili 端侧模型、本地 TXT / EPUB 导入与漫画。详见 [../../apps/harmony/README.md](../../apps/harmony/README.md)。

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

1. 更新 `apps/web/download/` 下的安装包（当前为 `onebook-0.3.4.apk`、`onebook-0.3.4-setup.exe`、`onebook-0.3.4-portable.exe`）。
2. 更新 `apps/web/index.html`、`download.html`、`compliance.html` 中的版本号、体积、SHA-256、更新日志与下载链接（搜索 `0.2.0`、`0.1.0`、`onebook-`）。
3. 重新生成 `docs/assets/screenshots/website/` 下的网站截图（见 [screenshots.md](screenshots.md)）。
4. 校验：桌面 1440 宽与移动 390 宽下首页、功能、界面、下载、FAQ、合规六个页面无横向滚动与错位。
