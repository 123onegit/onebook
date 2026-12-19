# 贡献指南

感谢愿意改进 ONEBOOK。下面是最小必要的约定，读完再动手会省很多来回。

## 开始之前

- 先搜索 Issue / PR，避免重复。
- 较大的改动（新功能、重构、数据模型或书源规则语义变更）请先开 Issue 说明动机与方案，再写代码；架构相关改动请同步更新 `docs/architecture/` 下对应的文档与架构图。
- 不要在 Issue、PR、截图或测试数据中附带真实书源地址、受版权保护的正文或任何个人数据；需要示例时用虚构域名与占位内容。

## 开发环境

见 [docs/guides/building.md](docs/guides/building.md)。

快速命令：

```bash
# Android
cd apps/android && ./gradlew :app:assembleDebug

# Windows 桌面版
cd apps/desktop && npm install && npm test && npm start

# 官网
cd apps/web && python -m http.server 8080
```

## 代码约定

**通用**

- 文案、注释使用简体中文；标识符使用英文。
- 不提交 `node_modules/`、`release/`、`build/`、`.gradle/`、`local.properties`、`keystore.properties`、`*.jks` 或任何密钥。
- 不新增统计埋点、崩溃上报、账号体系或云端依赖；不内置书源与书籍内容。
- 不改动无关文件，不混入格式化噪声。

**Android（Kotlin）**

- 单 `:app` 模块，View 体系（不引入 Compose / RN / WebView），单 Activity + Fragment。
- 分层按现有包：`content` / `data` / `plugin` / `reader` / `source` / `tts` / `ui`，依赖方向见 [docs/architecture/android.md](docs/architecture/android.md)。
- 阅读器内核只依赖 `BookContentProvider`，内容来源的差异放在 Provider 内。
- 数据库结构变化必须写 `Migration` 并在 `AppDatabase` 升版本号，不能依赖破坏性迁移；同步更新 [docs/architecture/data-model.md](docs/architecture/data-model.md)。
- 界面层不加灰色描边分隔线，用底色与白卡区分层级；颜色使用 `colors.xml` 中的 token，字号遵循现有体系。
- 耗时操作放 `Dispatchers.IO`；`App` 中新增管理器使用 `by lazy`。
- 不引入新依赖，除非确有必要并说明理由（注意包体大小）。

**Windows 桌面版（JavaScript）**

- 主进程与渲染层分离：文件、网络、数据只在主进程，渲染层通过 `window.api.call(method, ...args)` 调用；不突破 `preload.js` 暴露的最小 API 面。
- 规则引擎改动尽量与 Android `RuleEngine.kt` 行为保持一致，并在 `apps/desktop/test/run-tests.js` 增加对应断言。
- 原生 DOM，无前端框架与构建步骤；不引入运行时依赖之外的包。

**官网**

- 纯静态 HTML / CSS / JS，相对路径，无构建。
- 保持现有配色与简洁文案：只留事实与动作，不写解释性套话。
- 桌面（1440）与移动（390）宽度都要检查，不得出现横向滚动。

## 提交与 PR

- 一个 PR 只做一件事；说明改了什么、为什么、如何验证。
- 提交信息简洁，可使用 `feat:` / `fix:` / `docs:` / `refactor:` / `chore:` 前缀。
- 涉及界面改动的，请附上截图；涉及数据或规则的，请说明兼容性与迁移方式。
- 提交前自检：

```bash
cd apps/desktop && npm test            # 核心逻辑离线自测
cd apps/android && ./gradlew :app:assembleDebug
```

- 界面相关改动请在真机或模拟器走一遍主路径：书架 → 导入 / 搜索加书 → 阅读 → 设置 → 我的 → 备份。
- 改了界面或官网后，按 [docs/guides/screenshots.md](docs/guides/screenshots.md) 更新 `docs/assets/screenshots/` 下的截图。

## 许可

提交贡献即表示你同意以 [Apache License 2.0](LICENSE) 授权你的贡献，并确认内容为你本人原创或有权提交。
