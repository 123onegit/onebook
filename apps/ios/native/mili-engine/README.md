# mili-engine — ONEBOOK 端侧离线朗读引擎

封装 [mili-tts](https://github.com/kevinzhow/mili-tts)（Apache-2.0，纯 Rust + GGUF，纯 CPU 中文语音合成）与
作者配套的 C FFI 封装（`chibi_tts_ffi`，来自 `kevinzhow/chibi_tts_flutter`，均已 vendored 到 `vendor/`），
给 Windows / Android / iOS 三端提供统一的离线朗读能力：苏晴 / 林溪（女声）、陆川（男声）三个 24 kHz 音色 +
`mili-yomi-zh` 多音字 / 停顿模型，正文不出端、断网可用。

## 目录

| 路径 | 说明 |
| --- | --- |
| `src/lib.rs` | `Pool`：按音色懒加载 GGUF 引擎（LRU，默认常驻 3 个，Android JNI 初始化时设为 2）；Android JNI 导出（`com.yueduqi.reader.tts.MiliNative`） |
| `src/capi.rs` | 跨平台 C ABI：`mili_pool_new / mili_pool_speak / mili_free_buffer / mili_pool_free`（iOS 经 `MiliBridge.h` 调用） |
| `src/bin/mili-speak.rs` | Windows 常驻子进程：stdin JSON 请求 → stdout JSON 头 + 原始 WAV（`--dir`、`--preload`；一次性模式 `--text/--out`） |
| `ios-ffi/` | iOS 专用的 `staticlib` 门面 crate（Cargo 不支持在 iOS 目标直接产出 cdylib，故单独拆出） |
| `vendor/chibi` | `chibi_tts_ffi` + `chibi-core / chibi-yomi / chibi-tts`（Apache-2.0 / MIT，mili-tts 作者 fork，已改为本地路径依赖） |
| `vendor/zh_frontend` | mili-tts 的纯 Rust 中文前端（nginx 无关；jieba 分词 + 注音 + 变调） |
| `vendor/mili-tts` | 仅保留上游 LICENSE / NOTICE / README 署名 |

## 模型权重（Hugging Face `kevinzhow/mili-tts`，Q8_0，共约 19 MB）

- `mili-tts-zh-suqing-q8_0.gguf`（5,054,688 字节，女声）
- `mili-tts-zh-linxi-q8_0.gguf`（5,054,688 字节，女声）
- `mili-tts-zh-luchuan-q8_0.gguf`（5,054,688 字节，男声）
- `mili-yomi-zh-q8_0.gguf`（3,003,648 字节，多音字 / 停顿）

国内下载可用镜像：`https://hf-mirror.com/kevinzhow/mili-tts/resolve/main/<目录>/<文件名>`。

## 构建

```powershell
# Windows 子进程（输出 target\release\mili-speak.exe）
cargo build --release --manifest-path mili-engine\Cargo.toml

# Android arm64（需要 NDK r27c；先 rustup target add aarch64-linux-android）
$env:CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER='<NDK>\toolchains\llvm\prebuilt\windows-x86_64\bin\aarch64-linux-android26-clang.cmd'
cargo build --release --lib --target aarch64-linux-android --manifest-path mili-engine\Cargo.toml
# 产物 target\aarch64-linux-android\release\libmili_engine.so → app-android/app/src/main/jniLibs/arm64-v8a/
```

iOS 静态库由 `.github/workflows/ios.yml` 在 macOS runner 上编译：
`cd apps/ios/native/mili-engine/ios-ffi && cargo +stable build --release --lib --target aarch64-apple-ios`，
产物 `libmili_engine.a` 拷到 `apps/ios/native/` 供 Xcode 链接（`project.yml` 已配置 `-lmili_engine` 与桥接头 `ONEBOOK/MiliBridge.h`）。

## 本地自测

```powershell
# 一次性合成
mili-speak.exe --dir <权重目录> --voice luchuan --text "三十年河东，三十年河西，莫欺少年穷！" --out test.wav
```

Windows 侧接入：`app-windows/src/main/mili.js` 管理子进程，渲染层模板 `mili://<voice>?text={{text}}` 经 `tts.audio` 通道合成。
Android 侧接入：`OnlineTtsPlayer.synthesize` 识别 `mili://` → `MiliEngine.speak`（JNI）；首次使用把 `assets/mili/*.gguf` 释放到 `filesDir/mili`。
iOS 侧接入：`TTSPlayer.fetchChunk` 的 `mili` 分支 → `MiliEngine.synthesize`；首次使用把随包权重释放到 `Application Support/ONEBOOK/mili`。

## 许可

引擎与权重均为 Apache-2.0（可商用）。详见 `vendor/chibi/LICENSE`、`vendor/zh_frontend/LICENSE`、`vendor/mili-tts/NOTICE`。
