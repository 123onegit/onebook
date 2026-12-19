package com.onebook.reader.data

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.room.migration.Migration
import androidx.sqlite.db.SupportSQLiteDatabase

@Database(
    entities = [
        BookEntity::class,
        ChapterEntity::class,
        ProgressEntity::class,
        BookSourceEntity::class,
        BookSourceBindingEntity::class,
        AnnotationEntity::class,
        ImportTaskEntity::class,
    ],
    version = 3,
    exportSchema = false,
)
abstract class AppDatabase : RoomDatabase() {
    abstract fun bookDao(): BookDao
    abstract fun chapterDao(): ChapterDao
    abstract fun progressDao(): ProgressDao
    abstract fun bookSourceDao(): BookSourceDao
    abstract fun bookSourceBindingDao(): BookSourceBindingDao
    abstract fun annotationDao(): AnnotationDao
    abstract fun importTaskDao(): ImportTaskDao

    companion object {
        @Volatile private var instance: AppDatabase? = null

        /** v2 → v3：新增多书源统一书籍绑定表，保留已有书籍/进度/书源数据 */
        private val MIGRATION_2_3 = object : Migration(2, 3) {
            override fun migrate(db: SupportSQLiteDatabase) {
                db.execSQL(
                    "CREATE TABLE IF NOT EXISTS `book_source_bindings` (" +
                        "`bookId` TEXT NOT NULL, `sourceId` TEXT NOT NULL, " +
                        "`sourceName` TEXT NOT NULL, `bookUrl` TEXT NOT NULL, " +
                        "`lastChapter` TEXT NOT NULL, `updatedAt` INTEGER NOT NULL, " +
                        "`active` INTEGER NOT NULL, PRIMARY KEY(`bookId`, `sourceId`))"
                )
            }
        }

        fun get(context: Context): AppDatabase = instance ?: synchronized(this) {
            instance ?: Room.databaseBuilder(
                context.applicationContext, AppDatabase::class.java, "onebook.db"
            ).addMigrations(MIGRATION_2_3).fallbackToDestructiveMigration().build().also { instance = it }
        }
    }
}
