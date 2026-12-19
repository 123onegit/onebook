package com.onebook.reader.ui.common

import android.content.DialogInterface
import android.os.Handler
import android.os.Looper
import android.view.LayoutInflater
import android.view.View
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.onebook.reader.App
import com.onebook.reader.R
import com.onebook.reader.content.BookDownloader
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * 书源书籍「下载全书」进度弹窗：
 * 逐章抓取（复用已缓存章节）→ 合并 TXT 保存到本地文件夹 Download/ONEBOOK/。
 */
object BookDownloadDialog {

    fun show(fragment: Fragment, bookId: String) {
        if (!fragment.isAdded) return
        val ctx = fragment.requireContext()
        val app = fragment.requireActivity().application as App
        val view = LayoutInflater.from(ctx).inflate(R.layout.dialog_book_download, null)
        val tvTitle = view.findViewById<TextView>(R.id.tv_download_title)
        val tvStatus = view.findViewById<TextView>(R.id.tv_download_status)
        val tvDetail = view.findViewById<TextView>(R.id.tv_download_detail)
        val tvPath = view.findViewById<TextView>(R.id.tv_download_path)
        val progress = view.findViewById<ProgressBar>(R.id.pb_download)

        val dialog = MaterialAlertDialogBuilder(ctx)
            .setView(view)
            .setCancelable(false)
            .create()
        var job: Job? = null
        var failed = false
        val main = Handler(Looper.getMainLooper())

        fun finishButtons(positive: String?, negative: String?) {
            val pos = dialog.getButton(DialogInterface.BUTTON_POSITIVE)
            val neg = dialog.getButton(DialogInterface.BUTTON_NEGATIVE)
            pos?.text = positive.orEmpty()
            pos?.isVisible = positive != null
            neg?.text = negative.orEmpty()
            neg?.isVisible = negative != null
        }

        fun start() {
            failed = false
            finishButtons(positive = null, negative = "取消下载")
            tvPath.isVisible = false
            progress.isIndeterminate = true
            tvStatus.text = "准备下载…"
            tvDetail.text = ""
            job?.cancel()
            job = fragment.viewLifecycleOwner.lifecycleScope.launch {
                val r = runCatching {
                    app.bookDownloader.download(bookId) { p ->
                        main.post {
                            if (!dialog.isShowing) return@post
                            progress.isIndeterminate = false
                            progress.max = p.total.coerceAtLeast(1)
                            progress.progress = p.done
                            tvStatus.text = if (p.done >= p.total) "正在整理已缓存章节…" else "正在下载 ${p.done}/${p.total}"
                            tvDetail.text = buildString {
                                append("已缓存 ${p.cached} 章")
                                if (p.failed > 0) append(" · 失败 ${p.failed} 章")
                            }
                        }
                    }
                }
                r.onSuccess { res ->
                    if (!dialog.isShowing) return@launch
                    progress.isIndeterminate = false
                    progress.max = res.total.coerceAtLeast(1)
                    progress.progress = res.total
                    tvTitle.text = "《${app.db.bookDao().getById(bookId)?.title ?: "书籍"}》下载完成"
                    tvStatus.text = if (res.failedCount > 0) "已下载 ${res.ok}/${res.total} 章（${res.failedCount} 章失败）" else "已下载全部 ${res.total} 章"
                    tvDetail.text = buildString {
                        append(Ui.humanSize(res.bytes))
                        if (res.fromCache > 0) append(" · 复用已缓存 ${res.fromCache} 章")
                        append(" · 断网也能继续阅读")
                    }
                    tvPath.isVisible = true
                    tvPath.text = "已保存到本地文件夹\n${res.displayPath}"
                    finishButtons(positive = "完成", negative = null)
                }.onFailure { e ->
                    if (e is CancellationException) {
                        if (dialog.isShowing) dialog.dismiss()
                        return@launch
                    }
                    if (!dialog.isShowing) return@launch
                    failed = true
                    progress.isIndeterminate = false
                    progress.progress = 0
                    tvTitle.text = "下载失败"
                    tvStatus.text = "未能下载完成"
                    tvDetail.text = e.message ?: "网络错误"
                    tvPath.isVisible = false
                    finishButtons(positive = "重试", negative = "关闭")
                }
            }
        }

        dialog.setButton(DialogInterface.BUTTON_NEGATIVE, "取消下载") { _, _ ->
            job?.cancel()
            dialog.dismiss()
        }
        dialog.setButton(DialogInterface.BUTTON_POSITIVE, "完成") { _, _ ->
            if (failed) start() else dialog.dismiss()
        }
        dialog.show()
        finishButtons(positive = null, negative = "取消下载")
        start()
    }
}
