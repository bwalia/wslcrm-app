package uk.co.daybook.app.core

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow

/**
 * Locks the person's own account after five minutes away. [now] must keep counting while the phone
 * sleeps and must not follow the wall clock, which can be changed.
 */
class AppLock(startLocked: Boolean, private val now: () -> Long) {
    private val state = MutableStateFlow(startLocked)
    private var leftAt: Long? = null

    val locked: StateFlow<Boolean> = state

    fun away() {
        if (leftAt == null) leftAt = now()
    }

    fun back() {
        val left = leftAt ?: return
        leftAt = null
        if (now() - left >= LIMIT_MS) state.value = true
    }

    fun unlock() {
        state.value = false
    }

    companion object {
        const val LIMIT_MS = 5 * 60 * 1000L
    }
}

/**
 * Whether to block screenshots and hide the app in the recent-apps view. Always, except the first
 * screens, and demos in a debug build so their fictional data can be checked by eye.
 */
fun hideFromScreenshots(signedInArea: Boolean, isDemo: Boolean, debugBuild: Boolean): Boolean =
    signedInArea && !(isDemo && debugBuild)
