# 数据模型

Android 使用 Room 数据库 `onebook.db`（version 3，7 张表）；Windows 版使用同构的本地 JSON 集合（`store` 目录）。两边都遵守同一套语义：书籍为中心、章节按需缓存、进度以 `charOffset` 锚定、书源书可绑定多个书源。

![数据模型](diagrams/data-model.svg)

实体定义：`apps/android/app/src/main/java/com/onebook/reader/data/Entities.kt`；数据库与迁移：`AppDatabase.kt`。

## 表结构

### `books` — 书籍（`BookEntity`）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `bookId` | TEXT, PK | 本地书为内容指纹派生，书源书为「归一化书名 + 作者」派生的统一 id |
| `origin` | TEXT | `local://<fileHash>` 或书源 id |
| `originBookId` | TEXT | 来源侧的书标识 |
| `type` | TEXT | `local` ｜ `source` |
| `format` | TEXT | `txt` ｜ `epub` ｜ `source` |
| `title` / `author` / `intro` | TEXT | 元数据 |
| `coverColor` | INTEGER | 程序化封面的配色种子 |
| `wordCount` | INTEGER | 字数（可空为 0） |
| `groupId` / `isTop` | INTEGER / BOOLEAN | 分组（预留）、置顶 |
| `addedAt` / `lastReadAt` | INTEGER | 加入时间、最近阅读时间 |
| `charset` / `chapterRegex` | TEXT | 本地书的编码与自定义章节正则（重新切分用） |
| `kind` / `lastChapter` | TEXT | 分类标签、最新章节 / 最近阅读章节名 |
| `sourcePath` | TEXT | 本地书原始文件副本路径（重新切分目录用） |

### `chapters` — 章节索引（`ChapterEntity`，主键 `bookId + uid`）

| 字段 | 说明 |
| --- | --- |
| `uid` | `ch_<idx>` |
| `idx` / `title` | 序号、章节标题 |
| `contentUri` | 本地分片绝对路径；书源书为缓存文件路径（未缓存为空） |
| `byteOffset` / `byteLen` | 本地书在分片文件中的字节偏移与长度，用于 O(1) 定位 |
| `cached` | 书源章节正文是否已缓存 |
| `updatedAt` / `sourceUrl` | 更新时间、书源章节 URL（本地书为空） |

### `progress` — 阅读进度（`ProgressEntity`，主键 `bookId`）

| 字段 | 说明 |
| --- | --- |
| `chapterUid` | 当前章节 |
| `charOffset` | 章节内字符偏移，进度的绝对锚点 |
| `percent` | 全书百分比（展示、换书源 / 无对应章节时的近似落点） |
| `updatedAt` | 更新时间；备份恢复时同一本书取较新者 |

### `book_sources` — 书源（`BookSourceEntity`，主键 `id` = `bookSourceUrl`）

| 字段 | 说明 |
| --- | --- |
| `url` / `name` / `groupName` | 地址、名称、分组 |
| `enabled` / `enabledExplore` / `weight` | 启用、书城展示、权重 |
| `json` | 规则原文 JSON |
| `health` | `ok` ｜ `slow` ｜ `failed` ｜ `unknown` |
| `successRate` / `p75Ms` / `lastCheckAt` | 成功率、P75 耗时、最近检测时间 |
| `lastUpdateTime` | 规则最近导入 / 更新时间 |

### `book_source_bindings` — 书籍与书源绑定（`BookSourceBindingEntity`，联合主键 `bookId + sourceId`）

| 字段 | 说明 |
| --- | --- |
| `sourceName` / `bookUrl` | 书源名称与该书在该源的地址 |
| `lastChapter` | 该源的最新章节 |
| `active` | 是否为当前使用的书源 |
| `updatedAt` | 更新时间 |

### `annotations` — 书签 / 划线 / 想法（`AnnotationEntity`，自增主键 `id`）

| 字段 | 说明 |
| --- | --- |
| `bookId` / `chapterUid` | 所属书籍与章节 |
| `startOff` / `endOff` | 章节内字符区间（书签只用 `startOff`） |
| `type` | `bookmark` ｜ `underline` ｜ `note` |
| `color` / `content` / `contentHash` | 颜色、划线文本或想法正文、内容哈希（去重） |
| `createdAt` | 创建时间 |

### `import_tasks` — 导入任务（`ImportTaskEntity`，自增主键 `id`）

| 字段 | 说明 |
| --- | --- |
| `uri` / `name` / `format` | 来源地址、文件名、格式 |
| `state` | `pending` ｜ `importing` ｜ `done` ｜ `failed` ｜ `conflict` ｜ `skipped` |
| `progress` / `error` | 进度百分比、失败原因 |
| `bookId` | 成功后生成的书籍（可空） |
| `createdAt` | 创建时间 |

## 关系

```
books 1 ──< chapters            (bookId)
books 1 ─── progress            (bookId)
books 1 ──< annotations         (bookId)
books 1 ──< book_source_bindings >── 1 book_sources   (sourceId → book_sources.id)
import_tasks 0..1 ─── books     (bookId，可空)
```

- 本地删除书籍时一并删除其章节索引、进度、标注、绑定与 `filesDir/books/<bookId>`、`filesDir/cache/<bookId>`。
- `book_source_bindings` 是数据库 v3 新增（`MIGRATION_2_3`），旧数据直接升级；其余版本变化会 `fallbackToDestructiveMigration`。

## 文件布局（Android）

```
filesDir/
├── books/<bookId>/                本地书
│   ├── <原始文件副本>              sourcePath，用于重新切分目录
│   └── parts/…                    章节分片（chapters.contentUri / byteOffset / byteLen）
├── cache/<bookId>/…               书源书章节正文缓存（chapters.cached = true）
└── cache/download_*.txt           下载全书时的临时合并文件（完成后导出并清理）
```

Windows 版在 `%APPDATA%\OneBookDesktop\store` 下以同构的 JSON 与文件组织，`ONEBOOK_DATA_DIR` 可覆盖根目录。

## 备份格式

`BackupManager` 导出单个 zip：

- `backup.json`：`schemaVersion = 2`，含书籍、章节索引、进度、标注、书源、书源绑定、设置。
- 已缓存正文与本地书原文件副本一并打包，恢复后书源书可离线阅读。
- 恢复规则：按 `schemaVersion` 迁移；同一本书进度取 `updatedAt` 较新者；标注按内容去重合并；书源按地址覆盖；绑定关系一并恢复。

## 数据生命周期

| 动作 | books | chapters | progress | annotations | bindings | 文件 |
| --- | --- | --- | --- | --- | --- | --- |
| 本地导入 | 新增 | 新建索引 | — | — | — | 原文件副本 + 分片 |
| 书源搜索加书 | 新增 / 复用 | 写入目录（未缓存） | — | — | 写入全部候选并标记 active | — |
| 阅读书源章节 | — | `cached=true` | 更新 | — | — | 写入 `cache/<bookId>/` |
| 下载全书 | — | 全部 `cached=true` | — | — | — | 导出 `Download/ONEBOOK/<书名> - <作者>.txt` |
| 切换书源 | — | 替换为目标书源目录 | 按标题 / 百分比映射 | — | 切换 active | 旧缓存保留或按需清理 |
| 写书签 / 划线 / 想法 | — | — | — | 新增 | — | — |
| 备份恢复 | 合并 | 合并 | 取较新 | 去重合并 | 恢复 | 恢复缓存与原文件 |
| 清除全部数据 | 清空 | 清空 | 清空 | 清空 | 清空 | 删除 `books/`、`cache/`（保留合规同意与设置） |
