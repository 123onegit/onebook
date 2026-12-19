package com.onebook.reader.data

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/**
 * 统一书籍模型（V2 设计 §1.2）：
 * 本地书与书源书在书架里是同一种对象，origin 区分来源。
 */
@Entity(tableName = "books")
data class BookEntity(
    @PrimaryKey val bookId: String,
    val origin: String,            // local://<fileHash> 或书源 id
    val originBookId: String,
    val type: String,              // local | source
    val format: String,            // txt | epub | source
    val title: String,
    val author: String,
    val intro: String,
    val coverColor: Int,           // 生成封面用色
    val wordCount: Long,
    val groupId: Long = 0,
    val isTop: Boolean = false,
    val addedAt: Long,
    val lastReadAt: Long = 0,
    val charset: String = "",
    val chapterRegex: String = "",
    // —— v2 新增 ——
    val kind: String = "",             // 分类/标签
    val lastChapter: String = "",      // 最新章节 / 最近阅读章节名
    val sourcePath: String = "",       // 本地书原始文件副本（重新切分目录用）
)

@Entity(
    tableName = "chapters",
    primaryKeys = ["bookId", "uid"],
    indices = [Index("bookId", "idx")]
)
data class ChapterEntity(
    val bookId: String,
    val uid: String,               // ch_<idx>
    val idx: Int,
    val title: String,
    val contentUri: String,        // 本地分片绝对路径；书源书为缓存文件路径（未缓存时为空）
    val byteOffset: Long = 0,
    val byteLen: Long = 0,
    val cached: Boolean = false,
    val updatedAt: Long = 0,
    val sourceUrl: String = "",    // 书源章节 URL（本地书为空）
)

/** 阅读进度：本地唯一进度，charOffset 锚定（改字号/重排后回到同一句话） */
@Entity(tableName = "reading_progress")
data class ProgressEntity(
    @PrimaryKey val bookId: String,
    val chapterUid: String,
    val charOffset: Int,
    val percent: Float,
    val updatedAt: Long,
)

/** 书源表（P1 启用，先建 schema） */
@Entity(tableName = "book_sources")
data class BookSourceEntity(
    @PrimaryKey val id: String,    // bookSourceUrl
    val url: String,
    val name: String,
    val groupName: String,
    val enabled: Boolean,
    val weight: Int = 0,
    val json: String,
    val successRate: Float = 0f,
    val p75Ms: Long = 0,
    val health: String = "unknown", // ok | slow | failed | unknown
    val lastCheckAt: Long = 0,
    val enabledExplore: Boolean = false,
    val lastUpdateTime: Long = 0,
)

/** 多书源统一书籍：同一本书在不同书源下的绑定（统一 bookId 下只显示 1 本） */
@Entity(
    tableName = "book_source_bindings",
    primaryKeys = ["bookId", "sourceId"]
)
data class BookSourceBindingEntity(
    val bookId: String,
    val sourceId: String,          // 书源 id（bookSourceUrl）
    val sourceName: String = "",
    val bookUrl: String,
    val lastChapter: String = "",
    val updatedAt: Long = 0,
    val active: Boolean = false,
)

/** 标注 / 笔记 / 书签（设计 §6.1 annotations） */
@Entity(
    tableName = "annotations",
    indices = [Index("bookId", "chapterUid")]
)
data class AnnotationEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val bookId: String,
    val chapterUid: String,
    val startOff: Int,
    val endOff: Int,
    val contentHash: String = "",
    val type: String,              // highlight | underline | note | bookmark
    val color: String = "amber",
    val content: String = "",      // 划线文本或想法正文
    val createdAt: Long,
)

/** 导入任务（设计 §2.3 导入中心任务列表） */
@Entity(tableName = "import_tasks")
data class ImportTaskEntity(
    @PrimaryKey(autoGenerate = true) val id: Long = 0,
    val uri: String,
    val name: String,
    val format: String = "",
    val state: String = "pending", // pending | importing | done | failed | conflict | skipped
    val progress: Int = 0,
    val error: String = "",
    val bookId: String = "",
    val createdAt: Long,
)
