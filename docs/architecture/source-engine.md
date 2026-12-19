# 书源引擎

书源是用户自行导入与维护的网页 / 文本解析规则（兼容开源阅读 Legado 格式）。引擎负责把一条规则变成一次 HTTP 请求、一次求值和一组结构化结果。**仓库不包含任何书源地址**。

![书源引擎](diagrams/source-engine.svg)

主要实现：`apps/android/app/src/main/java/com/onebook/reader/source/`；Windows 版对应 `apps/desktop/src/main/sources.js` 与 `rule-engine.js`。书源 JSON 字段与语法支持范围见 [../guides/book-sources.md](../guides/book-sources.md)。

## 1. 从 JSON 到书源记录

1. `BookSource.parseAll` 从文本中容错提取书源对象（数组、包装结构、嵌套数组、分享文本夹杂均可）。
2. 每个对象解析为 `BookSource`：`url`（`bookSourceUrl`）、`name`、`group`、`enabled`、`enabledExplore`、`header`、`searchUrl`、`exploreUrl`、`jsLib` 与五段规则 `ruleSearch / ruleExplore / ruleBookInfo / ruleToc / ruleContent`。
3. 写入 `book_sources` 表（主键为 `bookSourceUrl`）；`SourceImportManager` 负责统一导入时的文件嗅探与多形态解码（UTF-8 / UTF-16 / GB18030 / zip），只有 `bookSourceUrl` 是必填项。
4. 重复导入按地址更新规则，同时保留原健康度、成功率、耗时与启停状态。

## 2. 调度：SourceRepository

| 方法 | 作用 |
| --- | --- |
| `search(source, key, page)` | 填充 `searchUrl` 模板 → 请求 → `ruleSearch` 抽取列表 |
| `explore(source, categoryUrl, page)` | 请求发现页栏目地址（支持 `{{page}}`）→ `ruleExplore`（为空回退 `ruleSearch`） |
| `bookInfo(source, bookUrl, fallback)` | `ruleBookInfo` 补全元数据（含 `init` 初始化请求） |
| `toc(source, tocUrl)` | `ruleToc` 抽取目录，按 `nextTocUrl` 翻页（最多 30 页） |
| `content(source, url)` | `ruleContent` 抽取正文，按 `nextContentUrl` 翻页（最多 10 页）并清洗 |
| `addToShelf` / `switchSource` / `refreshToc` | 加入书架、切换书源（目录 + 进度映射）、刷新目录 |

### URL 模板

- `searchUrl`、`exploreUrl` 与规则中的地址支持 `{{key}}`、`{{page}}` 与内嵌 JS 表达式。
- 地址后可跟请求选项 JSON：`/api/search,{"method":"POST","body":"q={{key}}","headers":{"Referer":"..."},"charset":"gbk"}`。
- 相对地址以 `bookSourceUrl`（去掉 `#` 之后部分）或当前页地址为基准解析。

### 多书源统一

- 搜索按「归一化书名 + 作者」合并（`normalizeBookText` 逐字符 `isLetterOrDigit` 归一，兼容 Android 正则；作者缺失时按同名兜底），同一本书只展示一条并标注合并的书源数。
- 加入书架时为统一 `bookId` 保存全部候选书源绑定（`book_source_bindings`），并标记 `active`。
- 切换书源时抓取新目录，按章节标题匹配、找不到则按全书百分比映射，进度落到目标章节的对应 `charOffset`；切换前的位置可通过「原进度」返回。
- `ensureBindings` 兼容旧版本中同一本书重复添加多个书源书的情况，合并候选绑定。

## 3. 网络：SourceHttp

- OkHttp 执行 GET / POST，合并书源 `header` 与请求选项 `headers`，按 `charset` 解码（默认自动探测 UTF-8 / GBK）。
- 错误归类为中文原因：源站 5xx（含 520–525 提示源站不可用）、超时（带实际秒数）、TLS 失败、连接被重置、搜索 0 条、规则语法错误等。
- 请求选项含 `webView` 或规则调用浏览器能力时，直接返回「需要内置网页 / 浏览器验证不受支持」，不静默失败。
- 书源 JS 里的 `java.ajax` 不能阻塞：Android 侧在 QuickJS 中抛出携带请求参数的中断标记 → Kotlin 用 OkHttp 发起请求 → 把结果注入后重放脚本；Windows 侧用 `net-helper.js` 子进程完成同样的「中断 → 请求 → 重放」。

## 4. 规则求值：RuleEngine

`evaluate(rule, ctx)` 的求值顺序（与 Windows 版 `rule-engine.js` 一致）：

1. `{{...}}` 模板（JS 代码块内的 `{{}}` 保持原样）
2. 顶层 `||` 备选（前一个规则无结果时尝试下一个）
3. 顶层 `&&` 合并（拼接多个规则的结果）
4. 顶层 `##` 正则替换（`##正则##替换`，可只写正则表示删除）
5. `@js:` / `<js>...</js>`（JS 沙箱）
6. 基础 XPath
7. CSS 选择器
8. JSONPath（`$.a.b`、`[0]`、`[-1]`、`[*]`、`['key']`、`[start:end]`，支持 `$.books.name` 隐式展开）
9. 默认 JSoup 规则（`class.x@tag.a@text` 等写法）

上下文与兼容层：

- 变量：`result`、`src`、`baseUrl`、`book`、`chapter`、`source`、`cookie`、`cache`、`java`。
- 列表型规则未命中时向 JS 传入空数组，兼容 `result.toArray()`、`result.size` 等写法。
- `jsLib` 仅在（重新）创建引擎后的首次求值注入全局，使顶层 `function` 成为全局属性，规则内 `this.getHeaderMap()` / `this.Map()` 才能工作；重复求值用 `var` / `function` 避免重声明错误。
- JS 宿主的 DOM 桥：`org.jsoup.Jsoup.parse/select/text/attr/size/first`、`md5`、`setContent`、`getElement`、`getString`、`base64` / `hex`、`getWebViewUA`、`cookie`。
- QuickJS 引擎单线程复用；每次执行带超时保护，网络 / 站点类错误只保留原因本身，不附 JS 堆栈。
- 规则代码外层包 IIFE 并支持 eval completion value，兼容裸 `return` 或只写表达式的规则。

### 明确不支持

`java.webView`、`startBrowserAwait` / `startBrowser`（浏览器验证 / Cloudflare 盾）、`createSymmetricCrypto`、`getVerificationCode`、`Packages.*` 原生扩展。调用时抛出带中文说明的错误，测试与阅读界面直接展示原因。

## 5. 发现页（书城）

- `SourceExplore` 解析 `exploreUrl` 的三种写法：`标题::地址` 文本行、JSON 数组、整段 `@js:` / `<js>`；分组说明行自动跳过。
- `SourcesFragment` 默认展示「书城」：顶部「书城 | 书源管理」分段切换；书源筛选 chips；栏目 chips；「换一批」翻页追加；三列网格卡片带书源角标；点击进入详情。
- 「全部书源」时合并各书源栏目（去重保序，首项「推荐」为各源默认栏目）；选中某栏目后只请求确实包含该栏目的书源，其余静默跳过；无匹配时给出空态与「查看推荐」。
- 后台为每个书源并发拉取（单源超时约 18s），流式追加；不可用书源的原因可在状态行查看。

## 6. 三段测试与健康度

- `SourceTester` 依次执行：**搜索**（返回条数）、**目录**（章节数）、**正文**（抽取字数），每段给出成功 / 失败原因与耗时；编辑页测试后自动滚动到结果。
- 测试结果与搜索命中写回 `SourceHealth.record`，更新 `successRate`、`p75Ms`、`health`。
- 书源管理页对启用且未检测（`unknown` → 界面显示「待检测」）的书源自动后台探测，最多 2 并发、单次约 9s 超时；状态流转：待检测 → 检测中 → 健康 / 偏慢 / 失败；点击状态标签可直接进入三段测试。
- 书源状态为空时给出可操作的引导：有书源时提示「书源只是搜索规则，需搜索书名后加入书架」。

## 7. Windows 版对齐

| Android | Windows |
| --- | --- |
| `RuleEngine.kt`（QuickJS） | `rule-engine.js`（Node `vm` + cheerio） |
| Kotlin 侧 OkHttp 中断桥 | `net-helper.js` 子进程桥 |
| `SourceHttp.kt` | `httpclient.js` |
| `SourceRepository.kt` / `SearchManager.kt` | `sources.js` |
| `SourceTester.kt` / `SourceExplore.kt` | `sources.js` 内对应函数 |

两端共享同一份规则语义与错误文案约定；修改语法支持时，两侧都要改，并在 `apps/desktop/test/run-tests.js` 补断言。
