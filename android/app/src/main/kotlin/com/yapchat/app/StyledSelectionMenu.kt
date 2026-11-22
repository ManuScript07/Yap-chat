package com.yapchat.app

import android.graphics.Rect
import android.graphics.Typeface
import android.text.SpannableString
import android.text.Spanned
import android.text.style.StrikethroughSpan
import android.text.style.StyleSpan
import android.text.style.TypefaceSpan
import android.text.style.UnderlineSpan
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.view.View
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Presents the editor's formatted labels in Android's floating selection menu. */
internal class StyledSelectionMenu(
    messenger: BinaryMessenger,
    private val findAnchor: () -> View?,
) {
    private val channel = MethodChannel(messenger, "com.yapchat.app/selection_menu")
    private var actionMode: ActionMode? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "showMenu" -> result.success(
                    show(call.argument<List<Int>>("rect"), call.argument<List<Map<String, String>>>("items")),
                )
                "dismissMenu" -> {
                    actionMode?.finish()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun dispose() {
        actionMode?.finish()
        channel.setMethodCallHandler(null)
    }

    private fun show(coordinates: List<Int>?, items: List<Map<String, String>>?): Boolean {
        val anchor = findAnchor() ?: return false
        if (!anchor.isAttachedToWindow || coordinates?.size != 4 || items.isNullOrEmpty()) return false
        val rect = Rect(coordinates[0], coordinates[1], coordinates[2], coordinates[3])
        if (rect.isEmpty) return false

        actionMode?.finish()
        actionMode = anchor.startActionMode(object : ActionMode.Callback2() {
            override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
                items.forEachIndexed { index, item ->
                    menu.add(Menu.NONE, index, index, styledLabel(item.getValue("label"), item["style"]))
                }
                return true
            }

            override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
                outRect.set(rect)
            }

            override fun onPrepareActionMode(mode: ActionMode, menu: Menu) = false

            override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
                channel.invokeMethod("onAction", item.itemId)
                mode.finish()
                return true
            }

            override fun onDestroyActionMode(mode: ActionMode) {
                if (actionMode === mode) {
                    actionMode = null
                    channel.invokeMethod("onDismiss", null)
                }
            }
        }, ActionMode.TYPE_FLOATING)
        return actionMode != null
    }

    private fun styledLabel(label: String, style: String?): CharSequence {
        val span = when (style) {
            "bold" -> StyleSpan(Typeface.BOLD)
            "italic" -> StyleSpan(Typeface.ITALIC)
            "underline" -> UnderlineSpan()
            "strikethrough" -> StrikethroughSpan()
            "monospace" -> TypefaceSpan("monospace")
            else -> return label
        }
        return SpannableString(label).apply {
            setSpan(span, 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
    }
}
