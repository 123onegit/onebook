# 书源格式与规则引擎

ONEBOOK 书源兼容 **开源阅读（Legado）** 的书源 JSON 格式，由使用者自行导入与维护。**本仓库不提供、不分发任何书源地址**，文档中的示例均为虚构域名与占位内容。

> 书源下载推荐：[gooj.top](https://gooj.top/)（第三方小说书源下载与可用性检测站点，与本项目无隶属关系，请自行甄别并合法使用）。

## 1. 书源文件形态

添加书源有三种方式（Android 与 Windows 版一致）：

- **填地址添加（推荐）**：书源页右上角「＋」→ 填书源地址（必填，地址需返回书源 JSON）+ 名称、备注（选填），规则自动从该地址获取；名称 / 备注会覆盖书源自带的 `bookSourceName` / `bookSourceComment`；
- **导入本地文件 / 剪贴板 JSON**：接受以下任一形态：

- 单个书源对象，或书源对象数组；
- 包装结构（如 `{ "sources": [ ... ] }`）；
- 从分享文本中夹杂的 JSON（解析器会按括号配对提取对象）；
- 含 UTF-8 BOM、UTF-16 或 GB18030 编码的文本文件，以及包含 JSON 的 zip。

- **书源编辑页**：需要逐条改规则时使用（书源菜单「编辑」/「编辑书源」）。

导入时仅 `bookSourceUrl` 为必填项；缺少规则字段只作为提示，不阻断导入。重复导入时按 `bookSourceUrl` 更新规则并保留原健康度。

书源管理支持「一键清理失效书源」：删除全部健康度为「失败」的书源（已加入书架的书籍保留）。书城会缓存各「书源 + 栏目」上次加载结果，先显示缓存再后台更新；筛选条不横向滚动，超出收进「更多」左侧弹层选择。

## 2. 字段说明

实现见 `apps/android/app/src/main/java/com/onebook/reader/source/BookSource.kt`，引擎结构见 [../architecture/source-engine.md](../architecture/source-engine.md)。

### 顶层

| 字段 | 说明 |
| --- | --- |
| `bookSourceUrl` | 书源唯一标识，也是相对地址的基准（`#` 之后的部分不参与请求） |
| `bookSourceName` | 书源名称 |
| `bookSourceGroup` | 分组，可为字符串或数组 |
| `bookSourceComment` | 备注 |
| `enabled` | 是否启用 |
| `enabledExplore` | 是否在书城中展示发现页 |
| `weight` / `respondTime` / `concurrentRate` | 权重、超时（毫秒，默认 15000）、并发提示 |
| `header` | 请求头（JSON 字符串） |
| `searchUrl` | 搜索地址模板，支持 `{{key}}`、`{{page}}`，可为 JS 规则 |
| `exploreUrl` | 发现页栏目定义，见下文 |
| `jsLib` | 全局 JS 库，在每条 JS 规则前注入 |
| `ruleSearch` / `ruleExplore` | 搜索与发现页的列表规则 |
| `ruleBookInfo` | 详情页补全规则 |
| `ruleToc` | 目录规则 |
| `ruleContent` | 正文规则 |

### 列表规则 `ruleSearch` / `ruleExplore`

`bookList`（列表容器）以及相对于每个条目的 `name`、`author`、`kind`、`wordCount`、`lastChapter`、`intro`、`coverUrl`、`bookUrl`。

### 详情规则 `ruleBookInfo`

`init`、`name`、`author`、`kind`、`wordCount`、`lastChapter`、`intro`、`coverUrl`、`tocUrl`。

### 目录规则 `ruleToc`

| 字段 | 说明 |
| --- | --- |
| `chapterList` | 章节列表容器 |
| `chapterName` / `chapterUrl` | 章节标题与地址 |
| `nextTocUrl` | 目录下一页地址（支持翻页） |

### 正文规则 `ruleContent`

| 字段 | 说明 |
| --- | --- |
| `content` | 正文选择器或规则（HTML 会被转为纯文本并清洗） |
| `title` | 正文页标题（可选） |
| `nextContentUrl` | 正文分页的下一页（支持拼接） |
| `sourceRegex` / `replaceRegex` | 内容提取 / 替换规则 |
| `webJs` | 保留字段（当前版本不执行网页环境脚本，见「不支持的能力」） |

## 3. 规则语法支持范围

实现见 `RuleEngine.kt`（Android）与 `rule-engine.js`（Windows），两者行为对齐。

| 语法 | 说明 |
| --- | --- |
| 默认 JSoup 规则 | `class.名称@tag.a@text` 等经典写法，`children`、索引、`!` 排除 |
| CSS 选择器 | `@css:...` 或直接写 CSS |
| XPath | 基础子集（`//`、`/`、`@attr`、`text()`） |
| JSONPath | `$.a.b`、`[0]`、`[-1]`、`[*]`、`['key']`、`[start:end]`，支持 `$.books.name` 这类隐式展开 |
| `@js:` / `<js>...</js>` | JavaScript 规则，可使用 `result`、`src`、`baseUrl` 等上下文 |
| `{{...}}` | 地址 / 文本模板，内嵌 JS 表达式 |
| `##正则##替换` | 正则替换（支持只写 `##正则` 表示删除匹配） |
| `\|\|` | 备选：前一个规则无结果时尝试后一个 |
| `&&` | 合并：把多个规则的结果拼接 |
| 请求选项 | 地址后可跟 `,{"method":"POST","body":"...","headers":{...},"charset":"gbk"}` |

### JS 沙箱

- Android 使用 QuickJS（`app.cash.quickjs`）；Windows 使用 Node `vm`。
- 提供 `java.ajax` / `java.ajaxAll`（同步请求）、`java.get` / `java.put`、`java.base64Encode/Decode`、`java.hexEncodeToString/hexDecodeToString`、`java.md5Encode/md5Encode16`、`java.getWebViewUA`、`java.setContent/getElement/getString`、`cookie`、`cache`、`source`、`book`、`chapter`、`Map`、`result` 等兼容能力；不支持的接口（`webView`、`startBrowserAwait`、`createSymmetricCrypto`、`getVerificationCode` 等）会抛出带中文原因的错误。
- Android 侧把 `org.jsoup.Jsoup.parse/select/text/attr/size/first`、`md5`、`setContent/getElement`、`this.getHeaderMap()` / `this.Map()` 桥接到宿主实现；Windows 侧用 cheerio 实现。
- 规则脚本有超时保护；`jsLib` 顶层 `function` 会注入全局，供规则内 `this.xxx()` 调用。
- 列表型规则未命中时向 JS 传入空数组，兼容 `result.toArray()`、`result.size` 等写法。

## 4. 发现页（书城）

`exploreUrl` 支持三种写法，解析后生成「栏目名 → 地址」列表：

1. **文本行**：`玄幻::/list/xuanhuan/1.html`，每行一个栏目；说明行会被跳过。
2. **JSON 数组**：`[{"title":"玄幻","url":"/list/xuanhuan/{{page}}.html"}]`。
3. **整段 JS**：`@js:` 或 `<js>` 生成上述任一种结构。

地址模板支持 `{{page}}` 翻页。`ruleExplore` 为空时回退使用 `ruleSearch`。

- 书城默认聚合所有启用且带 `exploreUrl` 的书源：并发拉取、流式追加、支持「换一批」翻页。
- 选中单个书源时展示其栏目；选中「全部书源」时合并各书源的栏目（去重保序，「推荐」为各源默认栏目），只请求确实包含该栏目的书源。
- 某个书源失败不影响其他书源；不可用原因可点状态行查看。

## 5. 多书源统一

- 搜索结果按「归一化书名 + 作者」合并（作者缺失时按同名兜底），同一本书只显示一条并标注合并的书源数。
- 加入书架时复用已有书籍，并保存全部候选书源绑定（`book_source_bindings`）。
- 可在详情页、书架长按菜单或阅读器设置中切换书源：拉取新目录后按章节标题 / 百分比映射阅读进度；切换前的进度可通过「原进度」按钮返回。
- 搜索支持按单个书源筛选；书源管理页可对单个书源执行搜索、三段测试、启用 / 停用、编辑与删除。

## 6. 健康度与测试

- 三段测试：**搜索**（命中条数）、**目录**（章节数）、**正文**（抽取字符数），每段单独给出成功 / 失败原因与耗时。
- 启用且尚未检测的书源会后台自动探测（最多 2 并发），状态流转为：待检测 → 检测中 → 健康 / 偏慢 / 失败；结果写回成功率与耗时。
- 常见失败原因会翻译为中文提示：源站 5xx、超时、TLS 失败、连接被重置、搜索 0 条、规则语法错误等。

## 7. 不支持的能力

以下 Legado 高级能力当前未实现，书源测试与阅读时会给出明确提示：

- `webView` / 内置浏览器抓取（包括 `webView:true` 请求选项和 `webJs`）；
- 需要登录态（Cookie / Token 获取）、签名接口；
- `Packages.*` 一类的 Android 原生扩展脚本；
- 站点侧 Cloudflare 质询等需要浏览器人机校验的场景。

遇到上述情况时，应用会报告「需要内置网页」「HTTP 403」「源站不可用」等具体原因，而不是静默失败。

## 8. 合规提示

- 请只使用你自行编写或来源合法的书源规则，并遵守目标网站的服务条款与所在地法律法规。
- 应用仅按规则向你填写的域名发起请求；不会把规则、 Cookie 或阅读记录发送到任何第三方。
- 不得将书源用于破解 DRM、绕过付费墙或批量抓取受版权保护的内容。
