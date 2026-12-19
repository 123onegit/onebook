package com.onebook.reader

import android.app.Application
import com.onebook.reader.content.BackupManager
import com.onebook.reader.content.BookDownloader
import com.onebook.reader.content.ImportManager
import com.onebook.reader.content.LocalContentProvider
import com.onebook.reader.content.WifiTransferServer
import com.onebook.reader.data.AppDatabase
import com.onebook.reader.data.Prefs
import com.onebook.reader.plugin.PluginManager
import com.onebook.reader.tts.TtsManager
import com.onebook.reader.source.SearchManager
import com.onebook.reader.source.SourceContentProvider
import com.onebook.reader.source.SourceImportManager
import com.onebook.reader.source.SourceRepository

/**
 * 应用入口：onCreate 只初始化启动必需组件（数据库 / 偏好 / 书源仓储 / 插件开关），
 * 其余管理器按需懒加载，减少冷启动耗时。
 */
class App : Application() {
    lateinit var db: AppDatabase
        private set
    lateinit var prefs: Prefs
        private set
    lateinit var sourceRepo: SourceRepository
        private set
    lateinit var plugins: PluginManager
        private set

    val importManager: ImportManager by lazy { ImportManager(this, db) }
    val backupManager: BackupManager by lazy { BackupManager(this, db, prefs) }
    val ttsManager: TtsManager by lazy { TtsManager(this, prefs) }
    val sourceImporter: SourceImportManager by lazy { SourceImportManager(this, db, sourceRepo) }
    val searchManager: SearchManager by lazy { SearchManager(db, sourceRepo) }
    val sourceProvider: SourceContentProvider by lazy { SourceContentProvider(this, db, sourceRepo) }
    val bookDownloader: BookDownloader by lazy { BookDownloader(this, db, sourceProvider) }
    val localProvider: LocalContentProvider by lazy { LocalContentProvider(db) }
    val wifiServer: WifiTransferServer by lazy { WifiTransferServer(this, importManager, db) }

    override fun onCreate() {
        super.onCreate()
        db = AppDatabase.get(this)
        prefs = Prefs(this)
        sourceRepo = SourceRepository(db)
        plugins = PluginManager(this, db)
    }
}
