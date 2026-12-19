## 改了什么

<!-- 一句话说明这次改动；较大的改动请关联 Issue。 -->

## 为什么

<!-- 动机、使用场景或问题背景。 -->

## 怎么验证

<!-- 复现 / 验证步骤；界面改动请附截图（请勿包含真实书源或受版权保护的正文）。 -->

- [ ] `cd apps/desktop && npm test` 通过（如涉及桌面版或规则引擎）
- [ ] `cd apps/android && ./gradlew :app:assembleDebug` 通过（如涉及 Android）
- [ ] 已在模拟器 / 真机走主路径：书架 → 导入 / 搜索加书 → 阅读 → 设置 → 我的 → 备份（如涉及 Android 界面）
- [ ] 已检查 1440 与 390 宽度（如涉及官网）
- [ ] 已同步更新相关文档（`docs/architecture/`、`docs/guides/`）与截图（如适用）
- [ ] 未包含密钥、`local.properties`、`keystore.properties`、构建产物或真实书源 / 版权内容

## 备注

<!-- 兼容性、迁移方式、已知限制等。 -->
