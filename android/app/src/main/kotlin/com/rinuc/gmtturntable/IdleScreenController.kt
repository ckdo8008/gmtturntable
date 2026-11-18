package com.rinuc.gmtturntable

/** All methods run on the UI thread. Background work/telemetry is not user activity. */
internal class IdleScreenController(
    private val screen: Screen,
    private val scheduler: Scheduler,
) {
    data class Brightness(val effective: Float, val windowOverride: Float)

    interface Screen {
        fun keepScreenOn(enabled: Boolean)
        fun brightness(): Brightness?
        fun setBrightness(value: Float)
    }

    interface Scheduler {
        fun schedule(delayMs: Long, action: Runnable)
        fun cancel(action: Runnable)
    }

    companion object {
        const val IDLE_DELAY_MS = 5 * 60 * 1000L
        const val DIM_BRIGHTNESS = 0.3f
    }

    private var foreground = false
    private var savedBrightness: Brightness? = null
    private val idleAction = Runnable {
        if (foreground && savedBrightness == null) {
            val brightness = screen.brightness()
            if (brightness != null && brightness.effective.isFinite() &&
                brightness.effective >= DIM_BRIGHTNESS
            ) {
                savedBrightness = brightness
                screen.setBrightness(DIM_BRIGHTNESS)
            }
        }
    }

    fun setForeground(active: Boolean) {
        if (foreground == active) return
        foreground = active
        scheduler.cancel(idleAction)
        screen.keepScreenOn(active)
        if (active) {
            scheduler.schedule(IDLE_DELAY_MS, idleAction)
        } else {
            restoreBrightness()
        }
    }

    fun onInteraction() {
        if (!foreground) return
        restoreBrightness()
        scheduler.cancel(idleAction)
        scheduler.schedule(IDLE_DELAY_MS, idleAction)
    }

    private fun restoreBrightness() {
        val brightness = savedBrightness ?: return
        // -1 restores the system/automatic brightness policy, rather than pinning it.
        screen.setBrightness(brightness.windowOverride)
        savedBrightness = null
    }
}
