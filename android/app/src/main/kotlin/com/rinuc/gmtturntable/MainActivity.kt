package com.rinuc.gmtturntable

import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.MotionEvent
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.rinuc.gmtturntable/ble_permissions",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "androidSdkInt" -> result.success(Build.VERSION.SDK_INT)
                "openLocationSettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                        result.success(true)
                    } catch (error: android.content.ActivityNotFoundException) {
                        result.error("SETTINGS_UNAVAILABLE", "위치 설정을 열 수 없습니다.", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private val idleHandler = Handler(Looper.getMainLooper())
    private var resumed = false
    private val idleScreen by lazy {
        IdleScreenController(
            object : IdleScreenController.Screen {
                override fun keepScreenOn(enabled: Boolean) {
                    if (enabled) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                }

                override fun brightness(): IdleScreenController.Brightness? {
                    val override = window.attributes.screenBrightness
                    val effective = if (override >= 0f) {
                        override
                    } else {
                        // Read only: dimming never modifies the device-wide brightness setting.
                        val system = try {
                            Settings.System.getInt(
                                contentResolver, Settings.System.SCREEN_BRIGHTNESS, -1,
                            )
                        } catch (_: SecurityException) {
                            -1
                        }
                        if (system < 0) return null
                        system.coerceIn(0, 255) / 255f
                    }
                    return IdleScreenController.Brightness(effective, override)
                }

                override fun setBrightness(value: Float) {
                    window.attributes = window.attributes.apply { screenBrightness = value }
                }
            },
            object : IdleScreenController.Scheduler {
                override fun schedule(delayMs: Long, action: Runnable) {
                    idleHandler.postDelayed(action, delayMs)
                }

                override fun cancel(action: Runnable) {
                    idleHandler.removeCallbacks(action)
                }
            },
        )
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        idleScreen.setForeground(hasWindowFocus())
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        idleScreen.setForeground(resumed && hasFocus)
    }

    override fun onPause() {
        resumed = false
        idleScreen.setForeground(false)
        super.onPause()
    }

    override fun onDestroy() {
        idleScreen.setForeground(false)
        super.onDestroy()
    }

    override fun onUserInteraction() {
        super.onUserInteraction()
        idleScreen.onInteraction()
    }

    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        // Include move/up events, so a long gesture also counts as activity.
        idleScreen.onInteraction()
        return super.dispatchTouchEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        idleScreen.onInteraction()
        return super.dispatchGenericMotionEvent(event)
    }
}
