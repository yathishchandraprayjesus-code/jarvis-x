package com.jarvisx.jarvis_x_android

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Path
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.accessibility.AccessibilityWindowInfo
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Hardened AccessibilityService performing real inspection, clicking, typing,
 * scrolling, and navigation with settle-retry loops and post-action verification.
 *
 * Security guarantees:
 * - Blocks sensitive screens (passwords, OTP, banking/wallet/UPI, auth, permissions).
 * - Immediately clears cached Screen Vision frame whenever a sensitive window appears.
 * - Checks node visibility (isVisibleToUser), hintText (API 26+), and interactive windows.
 * - Uses screenSignature diffing so every action reports verified ui_changed truthfully.
 */
class JarvisAccessibilityService : AccessibilityService() {

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        JarvisEventBus.emit("accessibility_state", mapOf("bound" to true))
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        JarvisEventBus.emit("accessibility_state", mapOf("bound" to false))
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        instance = null
        JarvisEventBus.emit("accessibility_state", mapOf("bound" to false))
        super.onDestroy()
    }

    override fun onInterrupt() = Unit

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null) return
        val pkg = event.packageName?.toString().orEmpty()
        val prevPkg = activePackage
        if (pkg.isNotEmpty()) {
            activePackage = pkg
            if (isSensitivePackage(pkg)) {
                JarvisScreenCaptureService.clearCachedFrame()
            }
            if (pkg != prevPkg) {
                JarvisEventBus.emit(
                    "foreground_app_changed",
                    mapOf(
                        "active_package" to pkg,
                        "sensitive" to isSensitivePackage(pkg),
                    ),
                )
            }
        }
        when (event.eventType) {
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED,
            AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED,
            AccessibilityEvent.TYPE_VIEW_CLICKED,
            AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED,
            AccessibilityEvent.TYPE_VIEW_SCROLLED -> {
                lastTransitionMs = System.currentTimeMillis()
            }
        }
    }

    private fun bestInteractiveRoot(): AccessibilityNodeInfo? {
        // Prefer active foreground app/dialog window, falling back to rootInActiveWindow.
        val interactive = runCatching { windows }.getOrNull().orEmpty()
            .filter { it.type == AccessibilityWindowInfo.TYPE_APPLICATION }
            .sortedByDescending { if (it.isActive) 2 else if (it.isFocused) 1 else 0 }
        for (w in interactive) {
            val r = runCatching { w.root }.getOrNull()
            if (r != null) return r
        }
        return rootInActiveWindow
    }

    private fun inspectInternal(maxNodes: Int = 140): Map<String, Any?> {
        val root = bestInteractiveRoot()
            ?: return mapOf("ok" to false, "reason" to "No active Accessibility window available.")
        val pkg = root.packageName?.toString().orEmpty()
        if (isSensitiveContext(pkg, root)) {
            JarvisScreenCaptureService.clearCachedFrame()
            return mapOf(
                "ok" to false,
                "blocked_sensitive" to true,
                "active_package" to pkg,
                "reason" to "Blocked: current window is a password, OTP, wallet, auth, or permission screen.",
            )
        }
        val elements = mutableListOf<Map<String, Any?>>()
        val sigBuilder = StringBuilder(pkg)
        val bounds = Rect()
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty() && elements.size < maxNodes) {
            val node = stack.removeFirst()
            val visible = runCatching { node.isVisibleToUser }.getOrDefault(true)
            val text = node.text?.toString()?.trim().orEmpty()
            val desc = node.contentDescription?.toString()?.trim().orEmpty()
            val hint = nodeHint(node)
            val viewId = node.viewIdResourceName?.trim().orEmpty()
            val interactive = node.isClickable || node.isLongClickable || node.isEditable || node.isScrollable
            if (visible && (text.isNotEmpty() || desc.isNotEmpty() || hint.isNotEmpty() || interactive)) {
                node.getBoundsInScreen(bounds)
                if (bounds.width() > 0 && bounds.height() > 0) {
                    val label = text.ifEmpty { desc.ifEmpty { hint } }
                    if (label.isNotEmpty() && sigBuilder.length < 1800) {
                        sigBuilder.append('|').append(label.take(40))
                    }
                    elements.add(
                        mapOf(
                            "text" to text.take(120),
                            "content_desc" to desc.take(120),
                            "hint_text" to hint.take(80),
                            "view_id" to viewId.take(120),
                            "class_name" to node.className?.toString().orEmpty().substringAfterLast('.'),
                            "clickable" to node.isClickable,
                            "editable" to node.isEditable,
                            "scrollable" to node.isScrollable,
                            "enabled" to node.isEnabled,
                            "checked" to if (Build.VERSION.SDK_INT >= 36) {
                                node.checked == AccessibilityNodeInfo.CHECKED_STATE_TRUE
                            } else {
                                @Suppress("DEPRECATION")
                                node.isChecked
                            },
                            "focused" to node.isFocused,
                            "center_x" to bounds.centerX(),
                            "center_y" to bounds.centerY(),
                        )
                    )
                }
            }
            for (i in node.childCount - 1 downTo 0) {
                node.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        val signature = Integer.toHexString(sigBuilder.toString().hashCode())
        val diagnostics = detectDialogsAndErrorsInternal(pkg, root)
        return mapOf(
            "ok" to true,
            "active_package" to pkg,
            "screen_signature" to signature,
            "elements" to elements,
            "element_count" to elements.size,
            "is_dialog" to diagnostics["is_dialog"],
            "dialogs" to diagnostics["dialogs"],
            "errors" to diagnostics["errors"],
            "timestamp_ms" to System.currentTimeMillis(),
        )
    }

    private fun clickInternal(target: String, longClick: Boolean = false): Map<String, Any?> {
        if (automationPaused) {
            return mapOf("ok" to false, "reason" to "Visual automation is paused by user.")
        }
        val query = target.trim()
        if (query.isEmpty()) {
            return mapOf("ok" to false, "reason" to "Target label or view ID is required.")
        }

        // Retry briefly to handle app-launch and animation transitions.
        var root: AccessibilityNodeInfo? = null
        var node: AccessibilityNodeInfo? = null
        for (attempt in 0..2) {
            root = bestInteractiveRoot()
            if (root == null) {
                Thread.sleep(220)
                continue
            }
            val pkg = root.packageName?.toString().orEmpty()
            if (isSensitiveContext(pkg, root)) {
                JarvisScreenCaptureService.clearCachedFrame()
                return mapOf(
                    "ok" to false,
                    "blocked_sensitive" to true,
                    "reason" to "Blocked: sensitive credential, wallet, or permission window.",
                )
            }
            node = findBestNode(root, query, preferEditable = false)
            if (node != null) break
            if (attempt < 2) Thread.sleep(260)
        }

        val activeRoot = root
            ?: return mapOf("ok" to false, "reason" to "No active Accessibility window available.")
        val targetNode = node
            ?: return mapOf("ok" to false, "reason" to "Element '$query' is not visible on the current screen.")

        if (targetNode.isPassword) {
            return mapOf("ok" to false, "blocked_sensitive" to true, "reason" to "Refused to interact with password field.")
        }

        val pkg = activeRoot.packageName?.toString().orEmpty()
        val beforeSig = computeSignature(pkg, activeRoot)
        val matchedLabel = targetNode.text?.toString()?.ifBlank { null }
            ?: targetNode.contentDescription?.toString()?.ifBlank { null }
            ?: nodeHint(targetNode).ifBlank { null }
            ?: targetNode.viewIdResourceName
            ?: query

        val clickableNode = climbToClickable(targetNode, longClick)
        var actionAccepted = false
        var usedGestureFallback = false
        if (clickableNode != null && clickableNode.isEnabled) {
            actionAccepted = clickableNode.performAction(
                if (longClick) AccessibilityNodeInfo.ACTION_LONG_CLICK else AccessibilityNodeInfo.ACTION_CLICK
            )
        }
        if (!actionAccepted) {
            val rect = Rect()
            targetNode.getBoundsInScreen(rect)
            if (rect.width() > 0 && rect.height() > 0) {
                usedGestureFallback = dispatchTap(rect.centerX().toFloat(), rect.centerY().toFloat())
                actionAccepted = usedGestureFallback
            }
        }
        Thread.sleep(420)
        val afterRoot = bestInteractiveRoot()
        val afterSig = if (afterRoot != null) computeSignature(afterRoot.packageName?.toString().orEmpty(), afterRoot) else ""
        val uiChanged = afterSig.isNotEmpty() && afterSig != beforeSig
        return mapOf(
            "ok" to actionAccepted,
            "action" to if (longClick) "long_click" else "click",
            "matched_label" to matchedLabel,
            "gesture_fallback" to usedGestureFallback,
            "ui_changed" to uiChanged,
            "verified" to (actionAccepted && uiChanged),
            "post_signature" to afterSig,
            "reason" to when {
                !actionAccepted -> "Target '$matchedLabel' rejected the tap."
                uiChanged -> "Tapped '$matchedLabel' and verified screen updated."
                else -> "Tapped '$matchedLabel', but screen content did not visibly change."
            },
        )
    }

    private fun setTextInternal(target: String, text: String): Map<String, Any?> {
        if (automationPaused) {
            return mapOf("ok" to false, "reason" to "Visual automation is paused by user.")
        }
        var root: AccessibilityNodeInfo? = null
        var node: AccessibilityNodeInfo? = null
        for (attempt in 0..2) {
            root = bestInteractiveRoot()
            if (root == null) {
                Thread.sleep(220)
                continue
            }
            val pkg = root.packageName?.toString().orEmpty()
            if (isSensitiveContext(pkg, root)) {
                JarvisScreenCaptureService.clearCachedFrame()
                return mapOf(
                    "ok" to false,
                    "blocked_sensitive" to true,
                    "reason" to "Blocked: sensitive credential, wallet, or permission window.",
                )
            }
            node = findBestNode(root, target.trim(), preferEditable = true)
            if (node != null) break
            if (attempt < 2) Thread.sleep(260)
        }

        if (root == null) {
            return mapOf("ok" to false, "reason" to "No active Accessibility window available.")
        }
        val inputNode = node
            ?: return mapOf("ok" to false, "reason" to "No matching editable field found for '$target'.")
        if (inputNode.isPassword) {
            return mapOf("ok" to false, "blocked_sensitive" to true, "reason" to "Refused to type into password field.")
        }

        inputNode.performAction(AccessibilityNodeInfo.ACTION_CLICK)
        inputNode.performAction(AccessibilityNodeInfo.ACTION_FOCUS)
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text)
        }
        var applied = inputNode.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
        var usedPasteFallback = false
        if (!applied) {
            val cm = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager
            if (cm != null) {
                val previous = cm.primaryClip
                cm.setPrimaryClip(ClipData.newPlainText("jarvis_input", text))
                usedPasteFallback = inputNode.performAction(AccessibilityNodeInfo.ACTION_PASTE)
                applied = usedPasteFallback
                if (previous != null) {
                    Thread.sleep(160)
                    runCatching { cm.setPrimaryClip(previous) }
                }
            }
        }
        Thread.sleep(280)
        inputNode.refresh()
        val observed = inputNode.text?.toString().orEmpty()
        val snippet = text.trim().take(20)
        val verified = snippet.isNotEmpty() && observed.contains(snippet, ignoreCase = false)
        return mapOf(
            "ok" to applied,
            "typed" to text,
            "observed_text" to observed.take(200),
            "used_paste_fallback" to usedPasteFallback,
            "verified" to verified,
            "reason" to when {
                !applied -> "Text entry was rejected by the target field."
                verified -> "Text entered and verified on screen."
                else -> "Text action sent, but could not verify resulting field text."
            },
        )
    }

    private fun scrollInternal(direction: String): Map<String, Any?> {
        if (automationPaused) {
            return mapOf("ok" to false, "reason" to "Visual automation is paused by user.")
        }
        val root = bestInteractiveRoot()
            ?: return mapOf("ok" to false, "reason" to "No active Accessibility window available.")
        val pkg = root.packageName?.toString().orEmpty()
        if (isSensitiveContext(pkg, root)) {
            JarvisScreenCaptureService.clearCachedFrame()
            return mapOf("ok" to false, "blocked_sensitive" to true, "reason" to "Blocked on sensitive screen.")
        }
        val beforeSig = computeSignature(pkg, root)
        val forward = !direction.equals("backward", ignoreCase = true) &&
            !direction.equals("up", ignoreCase = true)
        val scrollable = findScrollable(root)
        var performed = scrollable?.performAction(
            if (forward) AccessibilityNodeInfo.ACTION_SCROLL_FORWARD else AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
        ) ?: false
        var usedSwipe = false
        if (!performed) {
            val dm = resources.displayMetrics
            val x = dm.widthPixels * 0.5f
            val yStart = if (forward) dm.heightPixels * 0.72f else dm.heightPixels * 0.30f
            val yEnd = if (forward) dm.heightPixels * 0.28f else dm.heightPixels * 0.72f
            usedSwipe = dispatchSwipe(x, yStart, x, yEnd)
            performed = usedSwipe
        }
        Thread.sleep(400)
        val afterRoot = bestInteractiveRoot()
        val afterSig = if (afterRoot != null) computeSignature(afterRoot.packageName?.toString().orEmpty(), afterRoot) else ""
        val uiChanged = afterSig.isNotEmpty() && afterSig != beforeSig
        return mapOf(
            "ok" to performed,
            "direction" to if (forward) "forward" else "backward",
            "gesture_fallback" to usedSwipe,
            "ui_changed" to uiChanged,
            "verified" to (performed && uiChanged),
        )
    }

    private fun tapCoordinatesInternal(x: Float, y: Float): Map<String, Any?> {
        if (automationPaused) {
            return mapOf("ok" to false, "reason" to "Visual automation is paused by user.")
        }
        val root = bestInteractiveRoot()
        if (root != null && isSensitiveContext(root.packageName?.toString().orEmpty(), root)) {
            JarvisScreenCaptureService.clearCachedFrame()
            return mapOf("ok" to false, "blocked_sensitive" to true, "reason" to "Blocked on sensitive screen.")
        }
        val dm = resources.displayMetrics
        val px = if (x in 0f..1f) x * dm.widthPixels else x
        val py = if (y in 0f..1f) y * dm.heightPixels else y
        if (px < 0 || py < 0 || px > dm.widthPixels || py > dm.heightPixels) {
            return mapOf("ok" to false, "reason" to "Coordinates out of screen bounds.")
        }
        val beforeSig = if (root != null) computeSignature(root.packageName?.toString().orEmpty(), root) else ""
        val ok = dispatchTap(px, py)
        Thread.sleep(360)
        val afterRoot = bestInteractiveRoot()
        val afterSig = if (afterRoot != null) computeSignature(afterRoot.packageName?.toString().orEmpty(), afterRoot) else ""
        return mapOf(
            "ok" to ok,
            "ui_changed" to (afterSig.isNotEmpty() && afterSig != beforeSig),
            "verified" to (ok && afterSig.isNotEmpty() && afterSig != beforeSig),
        )
    }

    private fun dispatchTap(x: Float, y: Float): Boolean {
        val path = Path().apply { moveTo(x, y) }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 75))
            .build()
        return dispatchBlocking(gesture)
    }

    private fun dispatchSwipe(x1: Float, y1: Float, x2: Float, y2: Float): Boolean {
        val path = Path().apply {
            moveTo(x1, y1)
            lineTo(x2, y2)
        }
        val gesture = GestureDescription.Builder()
            .addStroke(GestureDescription.StrokeDescription(path, 0, 320))
            .build()
        return dispatchBlocking(gesture)
    }

    private fun dispatchBlocking(gesture: GestureDescription): Boolean {
        val latch = CountDownLatch(1)
        var completed = false
        val ok = dispatchGesture(
            gesture,
            object : GestureResultCallback() {
                override fun onCompleted(gestureDescription: GestureDescription?) {
                    completed = true
                    latch.countDown()
                }

                override fun onCancelled(gestureDescription: GestureDescription?) {
                    latch.countDown()
                }
            },
            null,
        )
        if (!ok) return false
        latch.await(1200, TimeUnit.MILLISECONDS)
        return completed
    }

    private fun findBestNode(
        root: AccessibilityNodeInfo,
        query: String,
        preferEditable: Boolean,
    ): AccessibilityNodeInfo? {
        val lower = query.lowercase()
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var partialHit: AccessibilityNodeInfo? = null
        var firstEditable: AccessibilityNodeInfo? = null
        while (stack.isNotEmpty()) {
            val n = stack.removeFirst()
            val visible = runCatching { n.isVisibleToUser }.getOrDefault(true)
            if (visible) {
                if (preferEditable &&
                    n.isEditable &&
                    firstEditable == null &&
                    !n.isPassword &&
                    !isBrowserAddressBar(n)
                ) {
                    firstEditable = n
                }
                val text = n.text?.toString()?.trim().orEmpty()
                val desc = n.contentDescription?.toString()?.trim().orEmpty()
                val hint = nodeHint(n)
                val id = n.viewIdResourceName?.trim().orEmpty()
                if (query.isNotEmpty()) {
                    val exact = text.equals(query, ignoreCase = true) ||
                        desc.equals(query, ignoreCase = true) ||
                        hint.equals(query, ignoreCase = true) ||
                        id.endsWith(query, ignoreCase = true)
                    val kindOk = if (preferEditable) (n.isEditable && !isBrowserAddressBar(n)) else !n.isEditable
                    if (exact && kindOk) return n
                    val contains = text.lowercase().contains(lower) ||
                        desc.lowercase().contains(lower) ||
                        hint.lowercase().contains(lower) ||
                        id.lowercase().contains(lower)
                    if (contains && partialHit == null && kindOk) {
                        partialHit = n
                    }
                }
            }
            for (i in n.childCount - 1 downTo 0) {
                n.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        return partialHit ?: if (preferEditable) firstEditable else null
    }

    private fun isBrowserAddressBar(node: AccessibilityNodeInfo): Boolean {
        val id = node.viewIdResourceName?.lowercase().orEmpty()
        val hint = nodeHint(node).lowercase()
        return id.contains("url_bar") ||
            id.contains("location_bar") ||
            id.contains("omnibox") ||
            id.contains("address_bar") ||
            id.contains("mozac_browser_toolbar") ||
            hint.contains("search or type web address") ||
            hint.contains("search or type url")
    }

    private fun nodeHint(node: AccessibilityNodeInfo): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            node.hintText?.toString()?.trim().orEmpty()
        } else {
            ""
        }

    private fun climbToClickable(node: AccessibilityNodeInfo, longClick: Boolean): AccessibilityNodeInfo? {
        var cur: AccessibilityNodeInfo? = node
        var depth = 0
        while (cur != null && depth < 6) {
            if (if (longClick) cur.isLongClickable else cur.isClickable) return cur
            cur = cur.parent
            depth++
        }
        return node
    }

    private fun findScrollable(root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty()) {
            val n = stack.removeFirst()
            val visible = runCatching { n.isVisibleToUser }.getOrDefault(true)
            if (visible && n.isScrollable && n.isEnabled) return n
            for (i in n.childCount - 1 downTo 0) {
                n.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        return null
    }

    private fun computeSignature(pkg: String, root: AccessibilityNodeInfo): String {
        val sb = StringBuilder(pkg)
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var seen = 0
        while (stack.isNotEmpty() && seen < 70) {
            val n = stack.removeFirst()
            val label = n.text?.toString()?.ifBlank { null }
                ?: n.contentDescription?.toString()?.ifBlank { null }
                ?: nodeHint(n).ifBlank { null }
            if (!label.isNullOrBlank()) {
                sb.append('|').append(label.take(32))
                seen++
            }
            for (i in n.childCount - 1 downTo 0) {
                n.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        return Integer.toHexString(sb.toString().hashCode())
    }

    private fun isSensitiveContext(pkg: String, root: AccessibilityNodeInfo): Boolean {
        if (isSensitivePackage(pkg)) return true
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var scanned = 0
        while (stack.isNotEmpty() && scanned < 90) {
            val n = stack.removeFirst()
            if (n.isPassword) return true
            val label = ((n.text?.toString().orEmpty()) + " " + (n.contentDescription?.toString().orEmpty())).lowercase()
            if (label.contains("one-time password") || label.contains("enter otp") ||
                label.contains("enter pin") || label.contains("upi pin") || label.contains("cvv")
            ) {
                return true
            }
            scanned++
            for (i in n.childCount - 1 downTo 0) {
                n.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        return false
    }

    private fun detectDialogsAndErrorsInternal(pkg: String, root: AccessibilityNodeInfo): Map<String, Any?> {
        val dialogs = mutableListOf<String>()
        val errors = mutableListOf<String>()
        var isDialog = false
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        var scanned = 0
        while (stack.isNotEmpty() && scanned < 120) {
            val n = stack.removeFirst()
            val cls = n.className?.toString().orEmpty().lowercase()
            if (cls.contains("dialog") || cls.contains("alertdialog") || cls.contains("popup")) {
                isDialog = true
            }
            val text = n.text?.toString()?.trim().orEmpty()
            val desc = n.contentDescription?.toString()?.trim().orEmpty()
            val combined = if (text.isNotEmpty()) text else desc
            if (combined.isNotEmpty()) {
                val low = combined.lowercase()
                if (DIALOG_MARKERS.any { low.contains(it) } && dialogs.size < 6) {
                    dialogs.add(combined.take(120))
                    if (low.contains("allow") || low.contains("cancel") || low.contains("dismiss") || low.contains("ok")) {
                        isDialog = true
                    }
                }
                if (ERROR_MARKERS.any { low.contains(it) } && errors.size < 6) {
                    errors.add(combined.take(140))
                }
            }
            scanned++
            for (i in n.childCount - 1 downTo 0) {
                n.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        return mapOf(
            "ok" to true,
            "active_package" to pkg,
            "is_dialog" to isDialog,
            "dialogs" to dialogs,
            "errors" to errors,
        )
    }

    private fun performImeEnterInternal(): Map<String, Any?> {
        if (automationPaused) {
            return mapOf("ok" to false, "reason" to "Visual automation is paused by user.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return mapOf("ok" to false, "reason" to "IME Enter action requires Android 11+.")
        }
        val root = bestInteractiveRoot()
            ?: return mapOf("ok" to false, "reason" to "No active Accessibility window available.")
        val pkg = root.packageName?.toString().orEmpty()
        if (isSensitiveContext(pkg, root)) {
            JarvisScreenCaptureService.clearCachedFrame()
            return mapOf("ok" to false, "blocked_sensitive" to true, "reason" to "Blocked on sensitive screen.")
        }
        val editable = findFocusedEditable(root) ?: findBestNode(root, "", preferEditable = true)
            ?: return mapOf("ok" to false, "reason" to "No editable prompt field found for IME Enter.")
        if (editable.isPassword) {
            return mapOf("ok" to false, "blocked_sensitive" to true, "reason" to "Refused on password field.")
        }
        val beforeSig = computeSignature(pkg, root)
        val ok = editable.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
        Thread.sleep(420)
        val afterRoot = bestInteractiveRoot()
        val afterSig = if (afterRoot != null) computeSignature(afterRoot.packageName?.toString().orEmpty(), afterRoot) else ""
        val uiChanged = afterSig.isNotEmpty() && afterSig != beforeSig
        return mapOf(
            "ok" to ok,
            "ui_changed" to uiChanged,
            "verified" to (ok && uiChanged),
            "reason" to if (ok && uiChanged) "Submitted via keyboard Enter and verified screen updated." else "IME Enter sent (change unverified).",
        )
    }

    private fun findFocusedEditable(root: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        val stack = ArrayDeque<AccessibilityNodeInfo>()
        stack.add(root)
        while (stack.isNotEmpty()) {
            val n = stack.removeFirst()
            if (n.isEditable && (n.isFocused || n.isAccessibilityFocused)) return n
            for (i in n.childCount - 1 downTo 0) {
                n.getChild(i)?.let { stack.addFirst(it) }
            }
        }
        return null
    }

    companion object {
        @Volatile
        private var instance: JarvisAccessibilityService? = null

        @Volatile
        var activePackage: String = ""
            private set

        @Volatile
        var lastTransitionMs: Long = 0L
            private set

        @Volatile
        var automationPaused: Boolean = false

        private val DIALOG_MARKERS = listOf(
            "allow ", "don't allow", "not now", "try again", "dismiss", "cancel", "grant permission", "update required",
        )

        private val ERROR_MARKERS = listOf(
            "something went wrong", "failed to", "unable to", "not responding", "error occurred",
            "no internet", "network error", "connection lost", "timed out", "rate limit", "try again later",
        )

        private val SENSITIVE_PACKAGE_TOKENS = listOf(
            "permissioncontroller",
            "packageinstaller",
            "wallet",
            "banking",
            ".bank",
            "phonepe",
            "googlepay",
            "paisa",
            "paytm",
            "bhim",
            "keyguard",
            "biometric",
            "gms.auth",
            "authenticator",
        )

        private fun isSensitivePackage(pkg: String): Boolean {
            val p = pkg.lowercase()
            return SENSITIVE_PACKAGE_TOKENS.any { p.contains(it) }
        }

        fun isBound(): Boolean = instance != null

        fun isSensitiveWindowActive(): Boolean {
            val svc = instance ?: return false
            val root = svc.bestInteractiveRoot() ?: return false
            return svc.isSensitiveContext(root.packageName?.toString().orEmpty(), root)
        }

        fun inspectScreen(): Map<String, Any?> =
            instance?.inspectInternal()
                ?: mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")

        fun detectDialogsAndErrors(): Map<String, Any?> {
            val svc = instance
                ?: return mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")
            val root = svc.bestInteractiveRoot()
                ?: return mapOf("ok" to false, "reason" to "No active Accessibility window available.")
            return svc.detectDialogsAndErrorsInternal(root.packageName?.toString().orEmpty(), root)
        }

        fun performImeEnter(): Map<String, Any?> =
            instance?.performImeEnterInternal()
                ?: mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")

        fun clickText(target: String, longClick: Boolean = false): Map<String, Any?> =
            instance?.clickInternal(target, longClick)
                ?: mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")

        fun typeText(target: String, text: String): Map<String, Any?> =
            instance?.setTextInternal(target, text)
                ?: mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")

        fun scroll(direction: String): Map<String, Any?> =
            instance?.scrollInternal(direction)
                ?: mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")

        fun tapXy(x: Float, y: Float): Map<String, Any?> =
            instance?.tapCoordinatesInternal(x, y)
                ?: mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")

        fun navigateGlobal(action: String): Map<String, Any?> {
            val svc = instance
                ?: return mapOf("ok" to false, "reason" to "Device Control (Accessibility) is not active.")
            if (automationPaused) {
                return mapOf("ok" to false, "reason" to "Visual automation is paused by user.")
            }
            val code = when (action.lowercase()) {
                "back" -> GLOBAL_ACTION_BACK
                "home" -> GLOBAL_ACTION_HOME
                "recents" -> GLOBAL_ACTION_RECENTS
                else -> return mapOf("ok" to false, "reason" to "Unsupported navigation action: $action")
            }
            val ok = svc.performGlobalAction(code)
            return mapOf("ok" to ok, "action" to action)
        }
    }
}
