# ONEBOOK（一书）阅读器

**A modern, minimal ebook reader with a rich plugin system.** A clean, restrained interface: import TXT / EPUB, or find books with the book-source rules you configure yourself. No account, no store, no content bundled, no telemetry — all data stays on your device.

[中文 README](README.md) · Android 8.0+ (v0.3.4) · Windows 10 / 11 (v0.3.4) · macOS 14+ (v0.3.5) · HarmonyOS NEXT (v0.3.5, source) · Apache-2.0 License

Repository: [123onegit/onebook](https://github.com/123onegit/onebook) · Website: [onebookreader.click](https://onebookreader.click/)

## Features

- **Local import** — TXT and EPUB with encoding detection (UTF-8, GBK/GB18030, UTF-16), chapter splitting, folder scan, Wi-Fi transfer and "open with" from other apps.
- **Book sources** — compatible with the Legado (开源阅读) JSON rule format. Import your own sources, run three-stage tests (search / TOC / content), browse an aggregated store page from your own sources.
- **Custom reader** — Canvas-based layout, progress anchored by character offset, continuous vertical scroll plus three other page modes, four paper themes, adjustable font size (14–30), line / paragraph spacing and margins.
- **Read aloud & auto-read** — system offline TTS and paragraph highlight, speed 0.25–3×; auto-read advances paragraph by paragraph at 0.25–3×.
- **Download whole book** — cache every chapter and export a single TXT, readable offline afterwards.
- **Bookmarks, highlights, notes** — collected in one place and jumping back to the exact line; one-file zip backup / restore of the whole library.
- **Rich plugins** — five built-in plugins (read aloud, book sources, offline download, local import, backup) can be toggled individually; external JSON plugin packages add a group of book sources.
- **Nothing else** — no account, no ads, no store, no analytics, no crash reporting.

**Book source downloads** — recommended third-party site: [gooj.top](https://gooj.top/) (novel book sources with availability checks; maintained independently — verify legality yourself).

## Downloads

| Platform | File | Version | Size |
| --- | --- | --- | --- |
| Android 8.0+ | [`onebook-0.3.4.apk`](apps/web/download/onebook-0.3.4.apk) | v0.3.4 | 30.0 MB |
| Windows 10 / 11 (x64) installer | [`onebook-0.3.4-setup.exe`](apps/web/download/onebook-0.3.4-setup.exe) | v0.3.4 | 96.6 MB |
| Windows 10 / 11 (x64) portable | [`onebook-0.3.4-portable.exe`](apps/web/download/onebook-0.3.4-portable.exe) | v0.3.4 | 96.5 MB |
| macOS 14+ (arm64 + x86_64) | [`onebook-0.3.5-macos-universal.dmg`](https://github.com/123onegit/onebook/releases/download/macos-v0.3.5/onebook-0.3.5-macos-universal.dmg) · [`.zip`](https://github.com/123onegit/onebook/releases/download/macos-v0.3.5/onebook-0.3.5-macos-universal.zip) | v0.3.5 | 25.1 MB |
| HarmonyOS NEXT (API 12+) | Source in `apps/harmony`; build the HAP with DevEco Studio (see `apps/harmony/README.md`) | v0.3.5 | — |

The Windows build is an open-source build without commercial code signing; if SmartScreen warns about an unknown publisher, choose "More info → Run anyway". The download page is `apps/web/download.html`. The macOS build is likewise **unsigned and not notarized**: if macOS reports the app is damaged or from an unidentified developer, run `xattr -cr /Applications/ONEBOOK.app` in Terminal, or right-click → Open.

## Importing books & book sources

### Local books (TXT / EPUB)

**Android**

1. On the shelf, tap 「导入」 at the top right (or 「导入书籍 / 书源」 on an empty shelf) to open the Import Center.
2. Pick a method: 「选择文件」 to choose `.txt` / `.epub` files from the system file picker, 「扫描文件夹」 to scan a whole folder for txt / epub / book-source json, or 「Wi-Fi 传书」 to open the shown address in a browser on the same Wi-Fi network and upload files.
3. Encoding (UTF-8 / GBK / GB18030 / UTF-16) is detected and chapters are split automatically. Imported books appear on the shelf; failed tasks can be retried from 「最近导入任务」.
4. You can also open a file from a file manager or other apps with "Open with → ONEBOOK".

**Windows desktop**

1. Click 「导入」 at the top right of the shelf (or 「导入书籍 / 书源」 when empty) to open 「导入中心」, then use 「选择文件」 (multi-select TXT / EPUB) or 「扫描文件夹」 — or simply drag files into the window.
2. Books are added to the shelf automatically; duplicate titles prompt for skip / keep a copy.

### Book sources and finding books

Book sources are JSON rules compatible with Legado (开源阅读). The app bundles no sources; download source files (`.json` / `.txt` / `.zip`) from third-party sites such as [gooj.top](https://gooj.top/) and import them as follows.

**Android**

1. Open the 「书源」 tab at the bottom, tap 「导入书源」 at the top right (also available on the empty state) and choose a local source file. Books included in the file are added to the shelf automatically.
2. Source health is checked automatically (pending → checking → healthy / slow / failed). Tap a status badge to run the three-stage test (search → TOC → content) for a single source.
3. To find books: tap 「多源搜索」 at the top right and enter a title or author (enabled sources are queried in parallel, results merged by title + author), or browse the store page by source / category, or use 「用此书源搜索书籍」 from a source's menu.
4. While reading, use 「切换书源」 in reader settings to switch sources (progress is mapped by chapter title / percentage); 「下载全书」 caches every chapter and exports a TXT to `Download/ONEBOOK/`.

**Windows desktop**

1. In 「书源管理」 or 「书城」 on the left sidebar, click 「导入书源」 at the top right and choose a local `.json` / `.txt` / `.zip` file.
2. Search from the top right for multi-source search, or use 「用此书源搜索书籍」 in a source's menu; open a result to view its TOC and add it to the shelf.
3. 「切换书源」 and 「下载全书」 (exports to 「下载/ONEBOOK」 by default) work the same way.

> Book-source rules are imported and maintained by the user. Make sure sources are legal, and do not use the app to break DRM or bypass paywalls. See [docs/guides/book-sources.md](docs/guides/book-sources.md) (Chinese) for the JSON format and rule syntax.

## Architecture

![System overview](docs/architecture/diagrams/system-overview.svg)

Layers shared by both clients: **UI → capabilities (import / sources / TTS / plugins) → content abstraction `BookContentProvider` → local data (Room / local JSON store)**. See [docs/architecture/README.md](docs/architecture/README.md) for the diagrams and design decisions (Chinese).

## Repository layout

```
apps/
  android/      Android client (Kotlin, View system, single :app module)
  desktop/      Windows desktop app (Electron 32, plain HTML/CSS/JS)
  ios/          iOS native app (SwiftUI; ONEBOOK/ = shared core + UI, native/ = mili engine)
  macos/        macOS native app (SwiftUI desktop UI; XcodeGen reuses ios/ONEBOOK core, see docs/architecture/macos.md)
  harmony/      HarmonyOS NEXT app (ArkTS / ArkUI, P0 core loop)
  web/          Static official website + download/ (Android APK, Windows setup / portable)
docs/
  architecture/ Architecture documents + SVG diagrams
  guides/       Building, book-source format, plugins, screenshots index
  assets/       Brand assets (logo, favicon, social preview) and screenshots
  privacy.md · faq.md
.github/        Issue / PR templates and CI
```

## Quick start

```bash
# Android — JDK 17 + Android SDK Platform 35
cd apps/android && ./gradlew :app:assembleDebug        # Windows: gradlew.bat :app:assembleDebug

# Windows desktop — Node.js 20+
cd apps/desktop && npm install && npm start
npm test                                               # offline core test suite (31 checks)

# macOS native — macOS 14+ with Xcode + XcodeGen (see docs/guides/building.md; CI artifacts: Release macos-v0.3.5)
cd apps/macos && xcodegen generate

# HarmonyOS NEXT — open apps/harmony in DevEco Studio 5.0.5+ to build the HAP; SDK-free logic tests:
cd apps/harmony/tools/logic-test && npm install && node run.mjs

# Website — plain static files
cd apps/web && python -m http.server 8080
```

Release signing uses your own keystore; see [docs/guides/building.md](docs/guides/building.md). Architecture and internals start at [docs/architecture/README.md](docs/architecture/README.md).

## Book sources & compliance

This repository contains **no book source addresses, no book content and no book covers**. Book sources are generic parsing rules maintained by the user. Only import and read content you have the right to access; do not use the app to break DRM or bypass paywalls.

## Contributing

Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md).

## License

[Apache License 2.0](LICENSE) © 2026 ONEBOOK contributors
