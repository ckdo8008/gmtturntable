package com.rinuc.gmtturntable

import org.junit.Assert.*
import org.junit.Test

class IdleScreenControllerTest {
    private class FakeScreen : IdleScreenController.Screen {
        var awake = false
        var effective = 0.8f
        var windowOverride = -1f
        val writes = mutableListOf<Float>()

        override fun keepScreenOn(enabled: Boolean) { awake = enabled }
        override fun brightness() = IdleScreenController.Brightness(effective, windowOverride)
        override fun setBrightness(value: Float) {
            writes.add(value)
            windowOverride = value
        }
    }

    private class FakeScheduler : IdleScreenController.Scheduler {
        var now = 0L
        private val tasks = mutableMapOf<Runnable, Long>()
        override fun schedule(delayMs: Long, action: Runnable) { tasks[action] = now + delayMs }
        override fun cancel(action: Runnable) { tasks.remove(action) }
        fun advance(ms: Long) {
            now += ms
            val ready = tasks.filterValues { it <= now }.keys.toList()
            ready.forEach { tasks.remove(it); it.run() }
        }
    }

    private val screen = FakeScreen()
    private val clock = FakeScheduler()
    private val controller = IdleScreenController(screen, clock)
    private val fiveMinutes = IdleScreenController.IDLE_DELAY_MS

    @Test fun dimsOnlyAfterFiveMinutes() {
        controller.setForeground(true)
        assertTrue(screen.awake)
        clock.advance(fiveMinutes - 1)
        assertTrue(screen.writes.isEmpty())
        clock.advance(1)
        assertEquals(listOf(0.3f), screen.writes)
        assertTrue(screen.awake)
    }

    @Test fun inputRestartsTheIdleCountdown() {
        controller.setForeground(true)
        clock.advance(fiveMinutes - 1)
        controller.onInteraction()
        clock.advance(fiveMinutes - 1)
        assertTrue(screen.writes.isEmpty())
        clock.advance(1)
        assertEquals(listOf(0.3f), screen.writes)
    }

    @Test fun inputRestoresSystemBrightnessAndStartsAnotherCycle() {
        controller.setForeground(true)
        clock.advance(fiveMinutes)
        controller.onInteraction()
        assertEquals(listOf(0.3f, -1f), screen.writes)
        clock.advance(fiveMinutes)
        assertEquals(listOf(0.3f, -1f, 0.3f), screen.writes)
    }

    @Test fun restoresAnExplicitOriginalBrightness() {
        screen.windowOverride = 0.65f
        screen.effective = 0.65f
        controller.setForeground(true)
        clock.advance(fiveMinutes)
        controller.onInteraction()
        assertEquals(listOf(0.3f, 0.65f), screen.writes)
    }

    @Test fun backgroundRestoresBrightnessAndCancelsTheTimer() {
        controller.setForeground(true)
        clock.advance(fiveMinutes)
        controller.setForeground(false)
        assertFalse(screen.awake)
        assertEquals(listOf(0.3f, -1f), screen.writes)
        controller.onInteraction()
        clock.advance(fiveMinutes * 2)
        assertEquals(listOf(0.3f, -1f), screen.writes)
        controller.setForeground(true)
        clock.advance(fiveMinutes - 1)
        assertEquals(listOf(0.3f, -1f), screen.writes)
        clock.advance(1)
        assertEquals(listOf(0.3f, -1f, 0.3f), screen.writes)
    }

    @Test fun backgroundBeforeTimeoutDoesNotDimOrChangeBrightness() {
        controller.setForeground(true)
        clock.advance(fiveMinutes - 1)
        controller.setForeground(false)
        clock.advance(fiveMinutes)
        assertTrue(screen.writes.isEmpty())
    }

    @Test fun brightnessBelowThirtyPercentIsNeverIncreased() {
        screen.effective = 0.2f
        controller.setForeground(true)
        clock.advance(fiveMinutes)
        controller.onInteraction()
        controller.setForeground(false)
        assertTrue(screen.writes.isEmpty())
    }

    @Test fun exactlyThirtyPercentRestoresItsOriginalPolicy() {
        screen.effective = 0.3f
        controller.setForeground(true)
        clock.advance(fiveMinutes)
        controller.setForeground(false)
        assertEquals(listOf(0.3f, -1f), screen.writes)
    }

    @Test fun repeatedForegroundNotificationsDoNotResetTimerOrLoseBackup() {
        controller.setForeground(true)
        clock.advance(fiveMinutes - 1)
        controller.setForeground(true)
        clock.advance(1)
        clock.advance(fiveMinutes * 2)
        controller.setForeground(true)
        controller.setForeground(false)
        controller.setForeground(false)
        assertEquals(listOf(0.3f, -1f), screen.writes)
    }
}
