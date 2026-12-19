# ONEBOOK（一书）阅读器 · Android 客户端

Kotlin 2.2 · Android Gradle Plugin 8.13 · Gradle 8.13 · minSdk 26 / targetSdk 35 · 单 `:app` 模块。

## 构建

```bash
./gradlew :app:assembleDebug          # Windows: gradlew.bat :app:assembleDebug
```

- 需要 JDK 17 与 Android SDK Platform 35；在 `local.properties` 写入 `sdk.dir=...` 或设置 `ANDROID_HOME`。
- 发布签名：复制 `keystore.properties.example` 为 `keystore.properties`，填入自己的 keystore 信息后执行 `./gradlew :app:assembleRelease`。未提供时 release 产物为未签名 APK。
- 不要提交 `keystore.properties`、`*.jks`、`local.properties`。

完整说明见 [../../docs/guides/building.md](../../docs/guides/building.md)，架构见 [../../docs/architecture/android.md](../../docs/architecture/android.md)。

## 目录

```
app/src/main/java/com/onebook/reader/
├── App.kt / MainActivity.kt
├── reader/    自绘阅读器：ReaderView（Canvas）、ReaderFragment、PageSplitter、ReaderConfig
├── source/    书源模型、规则引擎、HTTP、仓储、搜索、测试、书源导入、书源内容 Provider
├── content/   导入、内容抽象、下载全书、备份、Wi-Fi 传书
├── tts/       系统 TTS 听读
├── plugin/    插件管理
├── data/      Room 实体 / DAO / 数据库、Prefs、SecureStore
└── ui/        shelf / sources / mine / common / plugin
app/src/main/res/   布局、drawable 图标、values 颜色 / 主题 / 文案
```
