package uk.co.daybook.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import uk.co.daybook.app.core.AppLock
import uk.co.daybook.app.core.hideFromScreenshots

class AppLockTest {
    private var clock = 1_000L
    private val lock = AppLock(startLocked = false) { clock }

    private fun awayFor(ms: Long) {
        lock.away()
        clock += ms
        lock.back()
    }

    @Test
    fun `just under five minutes away stays open`() {
        awayFor(AppLock.LIMIT_MS - 1)
        assertFalse(lock.locked.value)
    }

    @Test
    fun `five minutes away locks`() {
        awayFor(5 * 60 * 1000)
        assertTrue(lock.locked.value)
    }

    @Test
    fun `short trips don't add up`() {
        repeat(10) { awayFor(60_000) }
        assertFalse(lock.locked.value)
    }

    @Test
    fun `leaving twice counts from the first time`() {
        lock.away()
        clock += 200_000
        lock.away()
        clock += 200_000
        lock.back()
        assertTrue(lock.locked.value)
    }

    @Test
    fun `a locked app stays locked until it's unlocked`() {
        awayFor(AppLock.LIMIT_MS)
        awayFor(1)
        assertTrue(lock.locked.value)
        lock.unlock()
        assertFalse(lock.locked.value)
    }

    @Test
    fun `a stored session starts locked`() = assertTrue(AppLock(startLocked = true) { 0 }.locked.value)

    @Test
    fun `private screens are always hidden from screenshots`() {
        for (debug in listOf(true, false)) assertTrue(hideFromScreenshots(signedInArea = true, isDemo = false, debugBuild = debug))
        assertTrue(hideFromScreenshots(signedInArea = true, isDemo = true, debugBuild = false))
        assertEquals(false, hideFromScreenshots(signedInArea = true, isDemo = true, debugBuild = true))
        assertEquals(false, hideFromScreenshots(signedInArea = false, isDemo = false, debugBuild = false))
    }
}
