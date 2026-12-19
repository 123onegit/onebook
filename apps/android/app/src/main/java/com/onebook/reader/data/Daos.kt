package com.onebook.reader.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow

@Dao
interface BookDao {
    @Query("SELECT * FROM books ORDER BY isTop DESC, lastReadAt DESC, addedAt DESC")
    fun observeAll(): Flow<List<BookEntity>>

    @Query("SELECT * FROM books ORDER BY isTop DESC, lastReadAt DESC, addedAt DESC")
    suspend fun getAllOnce(): List<BookEntity>

    @Query("SELECT * FROM books WHERE bookId = :bookId")
    suspend fun getById(bookId: String): BookEntity?

    @Query("SELECT * FROM books WHERE bookId = :bookId")
    fun observeById(bookId: String): Flow<BookEntity?>

    @Query("SELECT EXISTS(SELECT 1 FROM books WHERE origin = :origin)")
    suspend fun existsByOrigin(origin: String): Boolean

    @Query("SELECT * FROM books WHERE origin = :origin LIMIT 1")
    suspend fun getByOrigin(origin: String): BookEntity?

    @Query("SELECT * FROM books WHERE origin = :origin AND originBookId = :originBookId LIMIT 1")
    suspend fun getByOriginBook(origin: String, originBookId: String): BookEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(book: BookEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(books: List<BookEntity>)

    @Query("UPDATE books SET isTop = :top WHERE bookId = :bookId")
    suspend fun setTop(bookId: String, top: Boolean)

    @Query("UPDATE books SET lastReadAt = :time WHERE bookId = :bookId")
    suspend fun touchLastRead(bookId: String, time: Long)

    @Query("UPDATE books SET lastChapter = :name WHERE bookId = :bookId")
    suspend fun updateLastChapter(bookId: String, name: String)

    @Query("UPDATE books SET title = :title, author = :author, intro = :intro, chapterRegex = :regex WHERE bookId = :bookId")
    suspend fun updateMeta(bookId: String, title: String, author: String, intro: String, regex: String)

    @Query("UPDATE books SET origin = :origin, originBookId = :bookUrl, title = :title, author = :author, intro = :intro, kind = :kind, wordCount = :wordCount, lastChapter = :lastChapter WHERE bookId = :bookId")
    suspend fun updateSourceInfo(
        bookId: String, origin: String, bookUrl: String, title: String,
        author: String, intro: String, kind: String, wordCount: Long, lastChapter: String
    )

    @Query("DELETE FROM books WHERE bookId = :bookId")
    suspend fun delete(bookId: String)

    @Query("DELETE FROM books")
    suspend fun deleteAll()
}

@Dao
interface ChapterDao {
    @Query("SELECT * FROM chapters WHERE bookId = :bookId ORDER BY idx ASC")
    suspend fun getToc(bookId: String): List<ChapterEntity>

    @Query("SELECT * FROM chapters WHERE bookId = :bookId ORDER BY idx ASC")
    suspend fun getAllOnce(bookId: String): List<ChapterEntity>

    @Query("SELECT COUNT(*) FROM chapters WHERE bookId = :bookId")
    suspend fun count(bookId: String): Int

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(chapters: List<ChapterEntity>)

    @Query("DELETE FROM chapters WHERE bookId = :bookId")
    suspend fun deleteByBook(bookId: String)

    @Query("SELECT * FROM chapters WHERE bookId = :bookId AND uid = :uid")
    suspend fun get(bookId: String, uid: String): ChapterEntity?

    @Query("UPDATE chapters SET contentUri = :path, cached = 1, updatedAt = :time WHERE bookId = :bookId AND uid = :uid")
    suspend fun markCached(bookId: String, uid: String, path: String, time: Long)

    @Query("SELECT * FROM chapters")
    suspend fun getAllRows(): List<ChapterEntity>

    @Query("DELETE FROM chapters")
    suspend fun deleteAllRows()
}

@Dao
interface ProgressDao {
    @Query("SELECT * FROM reading_progress WHERE bookId = :bookId")
    suspend fun get(bookId: String): ProgressEntity?

    @Query("SELECT * FROM reading_progress")
    suspend fun getAllOnce(): List<ProgressEntity>

    @Upsert
    suspend fun upsert(progress: ProgressEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(list: List<ProgressEntity>)

    @Query("DELETE FROM reading_progress WHERE bookId = :bookId")
    suspend fun delete(bookId: String)

    @Query("DELETE FROM reading_progress")
    suspend fun deleteAll()
}

@Dao
interface BookSourceDao {
    @Query("SELECT * FROM book_sources ORDER BY weight DESC, name ASC")
    fun observeAll(): Flow<List<BookSourceEntity>>

    @Query("SELECT * FROM book_sources ORDER BY weight DESC, name ASC")
    suspend fun getAllOnce(): List<BookSourceEntity>

    @Query("SELECT * FROM book_sources WHERE enabled = 1 ORDER BY weight DESC")
    suspend fun getEnabled(): List<BookSourceEntity>

    @Query("SELECT * FROM book_sources WHERE id = :id")
    suspend fun getById(id: String): BookSourceEntity?

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(sources: List<BookSourceEntity>)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(source: BookSourceEntity)

    @Query("UPDATE book_sources SET enabled = :enabled WHERE id = :id")
    suspend fun setEnabled(id: String, enabled: Boolean)

    @Query("UPDATE book_sources SET successRate = :rate, p75Ms = :p75, health = :health, lastCheckAt = :time WHERE id = :id")
    suspend fun updateHealth(id: String, rate: Float, p75: Long, health: String, time: Long)

    @Query("DELETE FROM book_sources WHERE id = :id")
    suspend fun delete(id: String)

    @Query("DELETE FROM book_sources")
    suspend fun deleteAll()
}

@Dao
interface BookSourceBindingDao {
    @Query("SELECT * FROM book_source_bindings WHERE bookId = :bookId ORDER BY active DESC, sourceName ASC")
    suspend fun getByBook(bookId: String): List<BookSourceBindingEntity>

    @Query("SELECT * FROM book_source_bindings WHERE bookId = :bookId ORDER BY active DESC, sourceName ASC")
    fun observeByBook(bookId: String): Flow<List<BookSourceBindingEntity>>

    @Query("SELECT * FROM book_source_bindings")
    suspend fun getAllOnce(): List<BookSourceBindingEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(binding: BookSourceBindingEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(bindings: List<BookSourceBindingEntity>)

    @Query("UPDATE book_source_bindings SET active = CASE WHEN sourceId = :sourceId THEN 1 ELSE 0 END WHERE bookId = :bookId")
    suspend fun setActive(bookId: String, sourceId: String)

    @Query("DELETE FROM book_source_bindings WHERE bookId = :bookId")
    suspend fun deleteByBook(bookId: String)

    @Query("DELETE FROM book_source_bindings")
    suspend fun deleteAll()
}

@Dao
interface AnnotationDao {
    @Query("SELECT * FROM annotations WHERE bookId = :bookId AND chapterUid = :uid ORDER BY startOff ASC")
    suspend fun getByChapter(bookId: String, uid: String): List<AnnotationEntity>

    @Query("SELECT * FROM annotations WHERE bookId = :bookId ORDER BY createdAt DESC")
    suspend fun getByBook(bookId: String): List<AnnotationEntity>

    @Query("SELECT * FROM annotations ORDER BY createdAt DESC")
    suspend fun getAllOnce(): List<AnnotationEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(a: AnnotationEntity): Long

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(list: List<AnnotationEntity>)

    @Query("DELETE FROM annotations WHERE id = :id")
    suspend fun delete(id: Long)

    @Query("DELETE FROM annotations WHERE bookId = :bookId")
    suspend fun deleteByBook(bookId: String)

    @Query("DELETE FROM annotations")
    suspend fun deleteAll()
}

@Dao
interface ImportTaskDao {
    @Query("SELECT * FROM import_tasks ORDER BY createdAt DESC LIMIT 30")
    fun observeRecent(): Flow<List<ImportTaskEntity>>

    @Query("SELECT * FROM import_tasks ORDER BY createdAt DESC LIMIT 20")
    suspend fun getRecent(): List<ImportTaskEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insert(task: ImportTaskEntity): Long

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertAll(tasks: List<ImportTaskEntity>)

    @Query("UPDATE import_tasks SET state = :state, progress = :progress, error = :error, bookId = :bookId WHERE id = :id")
    suspend fun update(id: Long, state: String, progress: Int, error: String, bookId: String)

    @Query("DELETE FROM import_tasks WHERE id = :id")
    suspend fun delete(id: Long)

    @Query("DELETE FROM import_tasks")
    suspend fun deleteAll()
}
