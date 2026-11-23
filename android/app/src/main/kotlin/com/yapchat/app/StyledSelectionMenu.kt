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
import android.view.ViewGroup
import android.widget.FrameLayout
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
                    show(
                        call.argument<Int>("requestId"),
                        call.argument<List<Int>>("rect"),
                        call.argument<List<Map<String, String>>>("items"),
                    ),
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

    private fun show(
        requestId: Int?,
        coordinates: List<Int>?,
        items: List<Map<String, String>>?,
    ): Boolean {
        val flutterView = findAnchor() ?: return false
        val decor = flutterView.rootView as? ViewGroup ?: return false
        if (requestId == null || !flutterView.isAttachedToWindow ||
            coordinates?.size != 4 || items.isNullOrEmpty()) return false
        val rect = Rect(coordinates[0], coordinates[1], coordinates[2], coordinates[3])
        if (rect.isEmpty) return false

        actionMode?.finish()
        // Use a passive anchor like the regular selection bridge so ActionMode
        // does not take ownership of the Flutter view hosting the text input.
        val location = IntArray(2)
        flutterView.getLocationInWindow(location)
        val anchor = FrameLayout(flutterView.context)
        decor.addView(anchor, FrameLayout.LayoutParams(rect.width(), rect.height()).apply {
            leftMargin = location[0] + rect.left
            topMargin = location[1] + rect.top
        })
        var actionSelected = false
        fun complete(index: Int?) {
            channel.invokeMethod("onMenuClosed", mapOf("requestId" to requestId, "index" to index))
        }
        val callback = object : ActionMode.Callback {
            override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
                items.forEachIndexed { index, item ->
                    menu.add(Menu.NONE, index, index, styledLabel(item.getValue("label"), item["style"]))
                }
                return true
            }

            override fun onPrepareActionMode(mode: ActionMode, menu: Menu) = true

            override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
                if (actionMode !== mode || actionSelected) return false
                actionSelected = true
                complete(item.itemId)
                mode.finish()
                return true
            }

            override fun onDestroyActionMode(mode: ActionMode) {
                decor.removeView(anchor)
                if (actionMode === mode) {
                    actionMode = null
                    if (!actionSelected) complete(null)
                }
            }
        }
        try {
            actionMode = anchor.startActionMode(callback, ActionMode.TYPE_FLOATING)
        } finally {
            if (actionMode == null) decor.removeView(anchor)
        }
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
