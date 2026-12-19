package com.onebook.reader

import android.content.Intent
import android.graphics.Typeface
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.Toast
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.OnBackPressedCallback
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.plugin.PluginManager
import com.onebook.reader.reader.ReaderFragment
import com.onebook.reader.ui.mine.MineFragment
import com.onebook.reader.ui.shelf.ShelfFragment
import com.onebook.reader.ui.sources.SourcesFragment

/**
 * 容器/路由层（设计 §1.1）：单 Activity + Fragment，无登录、无启动页，默认落书架。
 * 底部为自绘胶囊 TabBar（选中项墨蓝药丸），阅读器为全屏沉浸层（隐藏 TabBar）。
 * 路由语义对齐 reader://shelf | sources | mine | reading?bookId=。
 */
class MainActivity : AppCompatActivity() {

    private val app by lazy { application as App }
    private lateinit var tabBar: View
    private lateinit var navContainer: View
    private val tabs = listOf(
        Tab(R.id.tab_shelf, R.id.ic_tab_shelf, R.id.tv_tab_shelf, "书架"),
        Tab(R.id.tab_sources, R.id.ic_tab_sources, R.id.tv_tab_sources, "书源"),
        Tab(R.id.tab_mine, R.id.ic_tab_mine, R.id.tv_tab_mine, "我的"),
    )
    private var currentTab = 0
    /** Tab Fragment 常驻缓存：切换 Tab 只做 show/hide，不重建视图、不重复查库 */
    private val tabFragments = arrayOfNulls<Fragment>(3)
    private var readerOpen = false
    private var insetTop = 0
    private var insetBottom = 0

    private data class Tab(val rootId: Int, val iconId: Int, val labelId: Int, val label: String)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)
        tabBar = findViewById(R.id.tab_bar)
        navContainer = findViewById(R.id.nav_container)
        ViewCompat.setOnApplyWindowInsetsListener(findViewById(R.id.root)) { _, insets ->
            val bars = insets.getInsets(WindowInsetsCompat.Type.systemBars())
            insetTop = bars.top
            insetBottom = bars.bottom
            applyInsets()
            insets
        }

        tabs.forEachIndexed { index, tab ->
            findViewById<View>(tab.rootId).setOnClickListener { selectTab(index) }
        }

        supportFragmentManager.addOnBackStackChangedListener {
            val open = supportFragmentManager.backStackEntryCount > 0
            setReaderMode(open)
        }

        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (supportFragmentManager.backStackEntryCount > 0) {
                    supportFragmentManager.popBackStack()
                } else if (currentTab != 0) {
                    selectTab(0)
                } else {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                    isEnabled = true
                }
            }
        })

        if (savedInstanceState == null) {
            selectTab(0)
            captureIntent(intent)
        } else {
            currentTab = savedInstanceState.getInt("tab", 0)
            applyTabState()
        }

        // 首次使用：版权与合规提示（仅一次，US-01）
        val prefs = (application as App).prefs
        if (!prefs.complianceAgreed) showComplianceDialog()
    }

    override fun onResume() {
        super.onResume()
        applyPluginTabs()
    }

    /** 书源插件停用后隐藏底部「书源」Tab，并回到可用的 Tab */
    private fun applyPluginTabs() {
        val sourceOn = app.plugins.isEnabled(PluginManager.SOURCE)
        findViewById<View>(R.id.tab_sources)?.isVisible = sourceOn
        if (!sourceOn && currentTab == 1) selectTab(0)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putInt("tab", currentTab)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIntent(intent)
    }

    private fun captureIntent(intent: Intent?) {
        if (intent == null) return
        intent.getStringExtra(EXTRA_OPEN_BOOK)?.let { bookId ->
            intent.removeExtra(EXTRA_OPEN_BOOK)
            val chapterUid = intent.getStringExtra(EXTRA_OPEN_CHAPTER_UID)
            val charOffset = intent.getIntExtra(EXTRA_OPEN_CHAR_OFFSET, -1)
            intent.removeExtra(EXTRA_OPEN_CHAPTER_UID)
            intent.removeExtra(EXTRA_OPEN_CHAR_OFFSET)
            currentTab = 0
            applyTabState()
            openReader(bookId, chapterUid, if (charOffset >= 0) charOffset else null)
            return
        }
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                pendingUri = intent.data
                selectTab(0)
            }
            Intent.ACTION_SEND -> if (intent.type == "text/plain") {
                pendingSharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
            }
        }
    }

    private fun selectTab(index: Int) {
        if (index == 1 && !app.plugins.isEnabled(PluginManager.SOURCE)) {
            Toast.makeText(this, "「书源」插件未启用，可在 我的 → 插件 中开启", Toast.LENGTH_SHORT).show()
            return
        }
        val fm = supportFragmentManager
        val existing = tabFragments[index]
        if (index == currentTab && fm.backStackEntryCount == 0 &&
            existing != null && fm.findFragmentById(R.id.nav_container) === existing && !existing.isHidden
        ) return
        currentTab = index
        applyTabState()
        val tx = fm.beginTransaction().setReorderingAllowed(true)
        for (i in tabs.indices) {
            val tag = "tab:$i"
            var f = tabFragments[i] ?: fm.findFragmentByTag(tag)
            if (f == null) {
                f = when (i) {
                    1 -> SourcesFragment()
                    2 -> MineFragment()
                    else -> ShelfFragment()
                }
                tabFragments[i] = f
                tx.add(R.id.nav_container, f, tag)
            } else {
                tabFragments[i] = f
                if (!f.isAdded) tx.add(R.id.nav_container, f, tag)
            }
            if (i == index) tx.show(f) else tx.hide(f)
        }
        tx.commit()
    }

    private fun applyTabState() {
        tabs.forEachIndexed { i, tab ->
            val selected = i == currentTab
            val root = findViewById<LinearLayout>(tab.rootId)
            val icon = findViewById<ImageView>(tab.iconId)
            val label = findViewById<TextView>(tab.labelId)
            root.setBackgroundResource(if (selected) R.drawable.bg_tab_selected else android.R.color.transparent)
            val tint = ContextCompat.getColor(this, if (selected) R.color.text_on_brand else R.color.text_tertiary)
            icon.setColorFilter(tint)
            label.setTextColor(tint)
            label.typeface = if (selected) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            root.contentDescription = tab.label + if (selected) "（已选中）" else ""
        }
    }

    private fun setReaderMode(open: Boolean) {
        if (readerOpen == open) return
        readerOpen = open
        tabBar.isVisible = !open
        applyInsets()
    }

    /** Android 15 强制 edge-to-edge：自绘胶囊 TabBar 与页面内容避让系统栏 */
    private fun applyInsets() {
        val d = resources.displayMetrics.density
        navContainer.setPadding(0, if (readerOpen) 0 else insetTop, 0, 0)
        val lp = navContainer.layoutParams as android.view.ViewGroup.MarginLayoutParams
        lp.bottomMargin = if (readerOpen) 0 else ((95 * d).toInt() + insetBottom)
        navContainer.layoutParams = lp
        val wrap = findViewById<View>(R.id.tab_bar_wrap)
        wrap.setPadding((21 * d).toInt(), (12 * d).toInt(), (21 * d).toInt(), (21 * d).toInt() + insetBottom)
    }

    private fun showComplianceDialog() {
        MaterialAlertDialogBuilder(this)
            .setTitle(getString(R.string.compliance_title))
            .setMessage(getString(R.string.compliance_body))
            .setCancelable(false)
            .setPositiveButton(getString(R.string.compliance_agree)) { d, _ ->
                (application as App).prefs.complianceAgreed = true
                d.dismiss()
            }
            .setNegativeButton(getString(R.string.compliance_exit)) { _, _ -> finishAffinity() }
            .show()
    }

    /** 进入阅读器（全屏，隐藏 TabBar）；可指定章节与章内字符偏移直达书签/笔记位置 */
    fun openReader(bookId: String, chapterUid: String? = null, charOffset: Int? = null) {
        supportFragmentManager.beginTransaction()
            .replace(R.id.nav_container, ReaderFragment.newInstance(bookId, chapterUid, charOffset))
            .addToBackStack("reading")
            .commit()
    }

    /** 回到书架根页（导入完成 / 删除书后） */
    fun goShelf() {
        supportFragmentManager.popBackStack(null, androidx.fragment.app.FragmentManager.POP_BACK_STACK_INCLUSIVE)
        if (currentTab != 0) selectTab(0)
    }

    fun goSources() {
        if (!app.plugins.isEnabled(PluginManager.SOURCE)) {
            Toast.makeText(this, "「书源」插件未启用，可在 我的 → 插件 中开启", Toast.LENGTH_SHORT).show()
            return
        }
        supportFragmentManager.popBackStack(null, androidx.fragment.app.FragmentManager.POP_BACK_STACK_INCLUSIVE)
        selectTab(1)
    }

    fun goMine() {
        supportFragmentManager.popBackStack(null, androidx.fragment.app.FragmentManager.POP_BACK_STACK_INCLUSIVE)
        selectTab(2)
    }

    companion object {
        const val EXTRA_OPEN_BOOK = "openBookId"
        const val EXTRA_OPEN_CHAPTER_UID = "openChapterUid"
        const val EXTRA_OPEN_CHAR_OFFSET = "openCharOffset"
        /** 「用其他应用打开」/ 分享进入的待处理内容，由书架页消费 */
        @JvmStatic var pendingUri: Uri? = null
        @JvmStatic var pendingSharedText: String? = null
    }
}
