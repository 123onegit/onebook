# 插件

Android 客户端把五项能力做成可独立启停的插件，另支持导入 JSON 格式的扩展插件包。

## 内置插件

| id | 名称 | 作用 | 关闭后的表现 |
| --- | --- | --- | --- |
| `tts` | 有声朗读引擎 | 系统离线 TTS 听书：听这一章、选句朗读、朗读引擎设置 | 阅读器隐藏悬浮朗读钮与相关入口，我的页朗读设置置灰并提示 |
| `source` | 书源 | 书源导入与管理、书城发现、多源搜索加书、正文按需抓取 | 隐藏书城 Tab（底部只留书架 / 我的），搜索、书源导入与书源书阅读被拦截 |
| `download` | 离线下载 | 把书源书籍逐章下载为 TXT 到 `Download/ONEBOOK/` | 阅读器「下载全书」置灰并提示插件未启用 |
| `local_import` | 本地导入 | 导入 TXT / EPUB、导入中心与 Wi-Fi 传书 | 本地导入入口被拦截并提示 |
| `backup` | 数据备份 | 单文件 zip 备份导出与恢复（书架、进度、标注、书源） | 我的页备份 / 恢复置灰并提示 |

- 默认全部启用。状态保存在 `SharedPreferences("onebook_plugins")`，键为 `<id>_enabled`。
- 入口：**我的 → 功能插件 → 插件管理**（`PluginCenterActivity`）。页面顶部显示「已启用 x/y」，可逐个开关。

## 扩展插件（书源插件包）

扩展插件是一个 JSON 文件，导入后把一组书源加入书源库，并作为一个可整体启停 / 卸载的单元出现在插件中心。

```json
{
  "type": "book_source",
  "id": "my-pack",
  "name": "示例书源包",
  "version": "1.0.0",
  "description": "两个虚构示例书源",
  "sources": [
    {
      "bookSourceUrl": "https://source-a.example",
      "bookSourceName": "示例源 A",
      "searchUrl": "/search?q={{key}}&page={{page}}",
      "ruleSearch": { "bookList": ".item", "name": ".title@text", "author": ".author@text", "bookUrl": "a@href" },
      "ruleToc": { "chapterList": ".chapter a", "chapterName": "text", "chapterUrl": "href" },
      "ruleContent": { "content": "#content@html" }
    }
  ]
}
```

字段说明：

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `type` | 否 | 留空或 `book_source` / `source`；其他值会被拒绝并提示 |
| `id` | 否 | 插件 id；缺省由第一个书源的 `bookSourceUrl` 生成 `ext_<hash>`，与内置 id 冲突时加 `ext_` 前缀 |
| `name` | 否 | 显示名，别名 `pluginName`，缺省「书源插件」 |
| `version` | 否 | 缺省 `1.0.0` |
| `description` | 否 | 缺省「外部书源插件包 · 含 N 个书源」 |
| `sources` | 是 | 书源数组（别名 `bookSources`），每一项需包含 `bookSourceUrl` |

行为约定：

- 导入时逐个解析书源；已存在的书源按 `bookSourceUrl` 更新规则，但保留原有健康度、成功率、耗时与启停状态。
- 新装或更新的扩展插件默认启用，并同步启用其包含的书源。
- 关闭扩展插件会同步停用其全部书源；重新启用会一并恢复；在插件中心「卸载插件」会删除其包含的书源（需确认）。
- 同一 `id` 再次导入视为更新插件包，而不是新增。

Windows 桌面版的插件管理（`apps/desktop/src/main/plugins.js`）使用同一套内置插件 id 与扩展插件约定。

> 本仓库不附带任何真实书源插件包。示例中的域名与规则均为占位内容，请仅导入你自行准备且来源合法的书源。
