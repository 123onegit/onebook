package com.onebook.reader.ui.common

import android.content.Context
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AlertDialog
import androidx.core.content.ContextCompat
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import com.google.android.material.snackbar.Snackbar
import com.onebook.reader.R

/** 通用 UI 工具：统一 Snackbar / Chip / 表单字段 / 卡片背景，保证与设计系统一致 */
object Ui {
    fun dp(ctx: Context, v: Int): Int = (v * ctx.resources.displayMetrics.density + 0.5f).toInt()

    fun snack(
        anchor: View,
        text: CharSequence,
        actionLabel: String? = null,
        action: (() -> Unit)? = null,
        anchorAbove: View? = null,
    ) {
        val sb = Snackbar.make(anchor, text, Snackbar.LENGTH_LONG)
        if (anchorAbove != null && anchorAbove.isShown) sb.setAnchorView(anchorAbove)
        if (actionLabel != null) sb.setAction(actionLabel) { action?.invoke() }
        sb.setTextColor(0xFFFFFFFF.toInt())
        sb.setActionTextColor(0xFF9FD0FF.toInt())
        sb.setBackgroundTint(0xE61F1F1F.toInt())
        sb.show()
    }

    fun alert(ctx: Context): MaterialAlertDialogBuilder = MaterialAlertDialogBuilder(ctx)

    fun confirm(
        ctx: Context,
        title: String,
        message: String,
        positive: String,
        onPositive: () -> Unit,
        negative: String = "取消",
        danger: Boolean = false,
    ): AlertDialog {
        val dlg = MaterialAlertDialogBuilder(ctx)
            .setTitle(title)
            .setMessage(message)
            .setPositiveButton(positive) { _, _ -> onPositive() }
            .setNegativeButton(negative, null)
            .show()
        if (danger) dlg.getButton(AlertDialog.BUTTON_POSITIVE)?.setTextColor(0xFFC26A6A.toInt())
        return dlg
    }

    fun makeChip(
        ctx: Context,
        label: String,
        selected: Boolean,
        hPadDp: Int = 14,
        onClick: (() -> Unit)? = null,
    ): TextView {
        val tv = TextView(ctx).apply {
            text = label
            textSize = 12f
            gravity = Gravity.CENTER
            isSingleLine = true
            maxLines = 1
            includeFontPadding = false
            setTextColor(ContextCompat.getColorStateList(ctx, R.color.chip_text))
            setBackgroundResource(R.drawable.bg_chip)
            isSelected = selected
            minHeight = dp(ctx, 34)
            setPadding(dp(ctx, hPadDp), 0, dp(ctx, hPadDp), 0)
            isClickable = onClick != null
            if (onClick != null) setOnClickListener { onClick() }
        }
        if (onClick != null) pressFeedback(tv, cornerDp = 17, scale = 0.96f)
        return tv
    }

    /**
     * 统一按压反馈：圆角水波纹前景 + 轻微回弹缩放（0.97 → 1.0）。
     * 不返回 true，不影响原有 OnClickListener / RecyclerView 点击事件。
     */
    fun pressFeedback(view: View, cornerDp: Int = 10, scale: Float = 0.97f) {
        val ctx = view.context
        val mask = GradientDrawable().apply {
            setColor(0xFFFFFFFF.toInt())
            cornerRadius = dp(ctx, cornerDp).toFloat()
        }
        view.foreground = android.graphics.drawable.RippleDrawable(
            android.content.res.ColorStateList.valueOf(0x1F000000), null, mask
        )
        view.isClickable = true
        view.setOnTouchListener { v, ev ->
            when (ev.actionMasked) {
                android.view.MotionEvent.ACTION_DOWN -> {
                    v.animate().cancel()
                    v.animate().scaleX(scale).scaleY(scale).setDuration(90)
                        .setInterpolator(android.view.animation.DecelerateInterpolator()).start()
                }
                android.view.MotionEvent.ACTION_UP,
                android.view.MotionEvent.ACTION_CANCEL -> {
                    v.animate().cancel()
                    v.animate().scaleX(1f).scaleY(1f).setDuration(160)
                        .setInterpolator(android.view.animation.OvershootInterpolator(1.2f)).start()
                }
            }
            false
        }
    }

    /** 仅叠加圆角水波纹，不做缩放（用于整行/大卡片） */
    fun rippleForeground(view: View, cornerDp: Int = 10) {
        val ctx = view.context
        val mask = GradientDrawable().apply {
            setColor(0xFFFFFFFF.toInt())
            cornerRadius = dp(ctx, cornerDp).toFloat()
        }
        view.foreground = android.graphics.drawable.RippleDrawable(
            android.content.res.ColorStateList.valueOf(0x1F000000), null, mask
        )
    }

    fun text(ctx: Context, s: CharSequence, sizeSp: Float, color: Int = 0xFF191919.toInt(), bold: Boolean = false): TextView =
        TextView(ctx).apply {
            text = s
            textSize = sizeSp
            setTextColor(color)
            if (bold) setTypeface(typeface, Typeface.BOLD)
        }

    fun pill(ctx: Context, color: Int, radiusDp: Int = 12): GradientDrawable =
        GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(ctx, radiusDp).toFloat()
        }

    /** 模块一律不使用灰色描边：仅以底色层次区分卡片 */
    fun stroke(ctx: Context, fill: Int, strokeColor: Int, radiusDp: Int = 14, strokeDp: Int = 0): GradientDrawable =
        GradientDrawable().apply {
            setColor(fill)
            cornerRadius = dp(ctx, radiusDp).toFloat()
            if (strokeDp > 0) setStroke(dp(ctx, strokeDp), strokeColor)
        }

    /** 设计系统：分区标题 13sp / #8A857C，不使用描边与粗体 */
    fun sectionLabel(ctx: Context, s: String): TextView = TextView(ctx).apply {
        text = s
        textSize = 13f
        setTextColor(0xFF8A857C.toInt())
        setPadding(0, dp(ctx, 18), 0, dp(ctx, 8))
    }

    /** 表单字段：label + EditText（下沉底、圆角 10） */
    fun addField(
        container: LinearLayout,
        ctx: Context,
        label: String,
        value: String = "",
        hint: String = "",
        mono: Boolean = false,
        multiline: Boolean = false,
        inputType: Int = InputType.TYPE_CLASS_TEXT,
    ): EditText {
        container.addView(TextView(ctx).apply {
            text = label
            textSize = 12f
            setTextColor(0xFF78787A.toInt())
            setPadding(dp(ctx, 2), dp(ctx, 10), 0, dp(ctx, 6))
        })
        val et = EditText(ctx).apply {
            setText(value)
            this.hint = hint
            textSize = 14f
            setTextColor(0xFF191919.toInt())
            setHintTextColor(0xFF9A968E.toInt())
            setBackgroundResource(R.drawable.bg_input)
            setPadding(dp(ctx, 12), dp(ctx, 11), dp(ctx, 12), dp(ctx, 11))
            if (mono) typeface = Typeface.MONOSPACE
            if (multiline) {
                this.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
                minLines = 3
                gravity = Gravity.TOP or Gravity.START
            } else {
                this.inputType = inputType or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
                maxLines = 1
                setSingleLine(true)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }
        container.addView(et)
        return et
    }

    fun setMargins(view: View, l: Int = 0, t: Int = 0, r: Int = 0, b: Int = 0) {
        val lp = view.layoutParams ?: return
        if (lp is ViewGroup.MarginLayoutParams) {
            lp.setMargins(dp(view.context, l), dp(view.context, t), dp(view.context, r), dp(view.context, b))
            view.layoutParams = lp
        }
    }

    /** 速度倍率展示：0.25× / 1× / 1.5× / 3× */
    fun formatRate(v: Float): String {
        val s = "%.2f".format(v).trimEnd('0').trimEnd('.')
        return "$s×"
    }

    fun humanSize(bytes: Long): String = when {
        bytes >= 1L shl 30 -> "%.1f GB".format(bytes / 1e9)
        bytes >= 1L shl 20 -> "%.1f MB".format(bytes / 1e6)
        bytes >= 1L shl 10 -> "%.1f KB".format(bytes / 1e3)
        else -> "$bytes B"
    }

    fun color(hex: Long): Int = hex.toInt()

    fun spToPx(ctx: Context, sp: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_SP, sp, ctx.resources.displayMetrics
    )
}
