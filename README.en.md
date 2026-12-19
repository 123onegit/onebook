# ONEBOOK（一书）阅读器

**A local-first Android reader.** Import TXT / EPUB, or find books with the book-source rules you configure yourself. No account, no store, no content bundled, no telemetry — all data stays on your device.

[中文 README](README.md) · Android 8.0+ · v0.2.0 · Apache-2.0 License

Repository: [123onegit/onebook](https://github.com/123onegit/onebook)

<p align="center">
  <img src="docs/assets/screenshots/website/desktop/index-hero.png" alt="ONEBOOK website home page" width="860">
</p>

## Features

- **Local import** — TXT and EPUB with encoding detection (UTF-8, GBK/GB18030, UTF-16), chapter splitting, folder scan, Wi-Fi transfer and "open with" from other apps.
- **Book sources** — compatible with the Legado (开源阅读) JSON rule format. Import your own sources, run three-stage tests (search / TOC / content), browse an aggregated store page from your own sources.
- **Custom reader** — Canvas-based layout, progress anchored by character offset, continuous vertical scroll plus three other page modes, four paper themes, adjustable font size (14–30), line / paragraph spacing and margins.
- **Read aloud & auto-read** — system offline TTS and paragraph highlight, speed 0.25–3×; auto-read advances paragraph by paragraph at 0.25–3×.
- **Download whole book** — cache every chapter and export a single TXT, readable offline afterwards.
- **Bookmarks, highlights, notes** — collected in one place and jumping back to the exact line; one-file zip backup / restore of the whole library.
- **Plugin center** — five built-in plugins can be toggled individually; external JSON plugin packages add a group of book sources.
- **Nothing else** — no account, no ads, no store, no analytics, no crash reporting.

**Book source downloads** — recommended third-party site: [gooj.top](https://gooj.top/) (novel book sources with availability checks; maintained independently — verify legality yourself).

## Downloads

| Platform | File | Version | Size |
| --- | --- | --- | --- |
| Android 8.0+ | [`onebook-0.2.0.apk`](apps/web/download/onebook-0.2.0.apk) | v0.2.0 | 9.2 MB |
| Windows 10 / 11 (x64) installer | [`onebook-0.1.0-setup.exe`](apps/web/download/onebook-0.1.0-setup.exe) | v0.1.0 | 77.1 MB |
| Windows 10 / 11 (x64) portable | [`onebook-0.1.0-portable.exe`](apps/web/download/onebook-0.1.0-portable.exe) | v0.1.0 | 77.0 MB |

The Windows build is an open-source build without commercial code signing; if SmartScreen warns about an unknown publisher, choose "More info → Run anyway". The download page is `apps/web/download.html`.

## Architecture

![System overview](docs/architecture/diagrams/system-overview.svg)

Layers shared by both clients: **UI → capabilities (import / sources / TTS / plugins) → content abstraction `BookContentProvider` → local data (Room / local JSON store)**. See [docs/architecture/README.md](docs/architecture/README.md) for the diagrams and design decisions (Chinese).

## Repository layout

```
apps/
  android/      Android client (Kotlin, View system, single :app module)
  desktop/      Windows desktop app (Electron 32, plain HTML/CSS/JS)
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
