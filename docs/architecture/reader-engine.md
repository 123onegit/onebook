# 阅读引擎

阅读链路的目标：本地书与书源书走同一条排版与交互链路；任何配置变化、跳转、切换书源之后，读者都回到原来那句话。

![阅读链路](diagrams/reader-pipeline.svg)

主要实现：`apps/android/app/src/main/java/com/onebook/reader/reader/`（`ReaderFragment`、`ReaderView`、`ReaderConfig`、`PageSplitter`），Windows 版对应 `apps/desktop/src/renderer/js/reader.js`。

## 1. 内容抽象

`BookContentProvider`（`content/BookContentProvider.kt`）是阅读器唯一依赖的内容接口：

```kotlin
interface BookContentProvider {
    suspend fun getToc(bookId: String, forceRefresh: Boolean = false): List<ChapterEntity>
    suspend fun getChapter(bookId: String, uid: String): ChapterState
    suspend fun prefetch(bookId: String, aroundUid: String, direction: Direction, depth: Int) {}
    suspend fun invalidate(bookId: String) {}
}

sealed interface ChapterState {
    data class Ready(val text: String) : ChapterState
    data object Loading : ChapterState
    data class Failed(val reason: String, val retryable: Boolean) : ChapterState
}
```

| 实现 | 目录 | 章节正文 |
| --- | --- | --- |
| `LocalContentProvider` | 查 `chapters` 表 | 按 `byteOffset / byteLen` 读分片文件（O(1) 定位） |
| `SourceContentProvider` | 书源目录 + TTL 缓存 | 已缓存且文件存在 → 直接读；否则调用 `SourceRepository.content()` 抓取、清洗、落盘后返回 |

## 2. 章节加载与跳转

- 进入阅读器：`ReaderFragment.loadInitial()` 读取 `ProgressEntity` 或调用方传入的 `(chapterUid, charOffset)`；无目录的书源书先 `refreshToc`。
- 跳转统一走 `loadChapter(idx, anchorOffset)`：目录、进度条、书内搜索、书签、笔记页「点击直达原文」都落到同一个入口。
- **原进度**：目录跳章、进度条拖动、搜索命中、书签跳转之前调用 `recordOriginBeforeJump()` 保存 `Origin(chapterIdx, charOffset)`；跳转后右下角出现「原进度」圆钮，点击经 `returnToOrigin()` 按字符位置精确返回，提示「已返回原进度」。翻页或再次跳转后自动隐藏。
- 章节边界：滚动模式拖到章首 / 章尾并越过阈值直接请求上一章 / 下一章；自动阅读与听读跨章自动接力。

## 3. 排版配置

`ReaderConfig(fontSizeSp, lineSpacing, paraSpacing, marginDp, theme, pageFlip)`：

- 字号 14–30（默认 22）；行距默认 1.8；段距默认 0.6；页边距默认 24dp。
- `configHash(viewWidth, viewHeight, density)` 把全部排版参数、主题、翻页方式与视图尺寸混成一个哈希；哈希变化才重新分页。
- 重新分页后通过 `charOffset` 找到原句所在的新页 / 新滚动位置，因此改字号、转屏、换主题都不会丢位置。
- 设置面板里字号、行距等滑杆在拖动中只预览数值，松手才落库并触发重排。

## 4. 渲染与手势（ReaderView）

`ReaderView` 完全自绘（Canvas），两种形态：

- **SCROLL（默认）**：整章连续排版成行级长文 `flowLines`，像素偏移滚动；`OverScroller` 驱动惯性，越界有 0.38 阻尼（最多约 76dp），越过阈值提交跨章；点按向下滚动一屏；进度按 `scrollFraction()` 连续计算。
- **分页模式**（`COVER` 覆盖 / `SLIDE` 左右滑动 / `NONE` 无动画）：`PageSplitter` 分页，支持点击翻页、拖拽跟手、快速甩动判定（>350dp/s）、章节边界拖动换章。

其他交互：

- 选区：长按取词，手柄拖拽，选区变化回调驱动气泡定位（复制、划线、写想法、朗读）。
- 标注绘制：`underline` 画下划线，`note` 画高亮底色，`bookmark` 不绘制；`showAnnotations` 关闭后不画标注，不影响选句与朗读高亮。
- 主题：`ReaderTheme`（`WHITE` / `GREEN` / `YELLOW` / `BLACK`）同时决定正文、次要文字与工具栏配色；夜间模式一键在黑色与上一个日间主题间切换。
- 亮度：通过窗口亮度覆盖实现，不改系统全局亮度，离开阅读器恢复跟随系统。

## 5. 界面层次

| 层 | 内容 |
| --- | --- |
| 内容层 | 正文与标注；工具栏浮出时下移并弱化 |
| 工具栏层 | 顶栏：返回 / 书名 / 书内搜索 / 下载全书；底栏：目录 / 书签 / 自动阅读 / 亮度 / 更多；右下角悬浮朗读钮（与「原进度」按钮自动叠放） |
| 弹层 | 目录、书签、阅读设置面板、自动阅读面板、听读面板、选句气泡 |

## 6. 自动阅读与听读

**自动阅读**（`ReaderFragment` 的 `autoReadTick`）

- 按段推进：`ReaderView.advanceAutoReadParagraph()` 滚动到下一段并整段高亮，底部悬浮进度胶囊显示已读百分比与章节，点击可停止。
- 速度 0.25–3×（`Prefs.autoReadRate`，间隔 = 6000ms / 倍率），手动翻页会重置计时；读到末章自动停止并提示；跨章自动续读。

**听读**（`TtsManager` + `ScriptDirector`）

- 按段切分正文生成 `Utterance` 列表，交给系统 `TextToSpeech`；朗读中整段高亮（`paragraphRangeAt`），自动翻屏；可选择从当前句开始读。
- 控制：播放 / 暂停 / 上一段 / 下一段 / 停止 / 语速 0.25–3×（`setRate` 播放中立即重读当前句）/ 自动翻页开关。
- 朗读脚本 `ScriptDirector` 计算每段的语速与音高微调（情绪强度默认 0.35），A 档系统离线 TTS 不使用网络，正文不出端。
- Android 11+ 需在 Manifest 声明 `TTS_SERVICE` 的 `<queries>` 才能发现系统引擎；初始化失败后 `start()` / `resume()` 会以 `forceRetry=true` 重建引擎。

## 7. 标注与记录

`AnnotationEntity` 的 `type` 取值：

| type | 含义 | 记录内容 |
| --- | --- | --- |
| `bookmark` | 书签 | 章节 + 起始偏移（同章同偏移 ±2 去重） |
| `underline` | 划线 | `startOff..endOff` + 文本 `content` |
| `note` | 想法 | 选区 + 想法正文（为空时回退为原文） |

- 书签弹层（`sheet_bookmarks.xml` + `BookmarkAdapter`）：空态提示、右上「添加当前页」、列表显示章节名 + 进度 + 时间、点击跳转、行内删除。
- 「笔记与书签」页（`NotesActivity`）：按全部 / 书签 / 划线 / 想法筛选，点击经 `MainActivity` 的 `EXTRA_OPEN_BOOK / EXTRA_OPEN_CHAPTER_UID / EXTRA_OPEN_CHAR_OFFSET` 直达阅读器原位置，长按删除。

## 8. 进度回写

- 翻页、滚动、退出阅读器、切后台时写入 `ProgressEntity(bookId, chapterUid, charOffset, percent, updatedAt)`。
- 进度语义：`charOffset` 是绝对锚点；`percent` 用于目录 / 书架百分比展示，以及切换书源、恢复无对应章节时的近似落点。
- 切换书源：`SourceRepository.switchSource` 拉取新目录后按章节标题 / 百分比映射，再回到 `ReaderFragment` 定位。
