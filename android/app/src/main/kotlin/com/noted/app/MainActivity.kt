package com.noted.app

import android.app.UiModeManager
import android.content.Context
import android.os.Build
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.noted.app/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "setNightMode" -> result.success(setNightMode(call.arguments as? String))
                    else -> result.notImplemented()
                }
            }
    }

    // Android 12+ persists the app's night mode, so the system splash and the
    // first window frame match the theme chosen in Noted on the next launch.
    private fun setNightMode(theme: String?): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        val mode = when (theme) {
            "dark" -> UiModeManager.MODE_NIGHT_YES
            "light" -> UiModeManager.MODE_NIGHT_NO
            else -> UiModeManager.MODE_NIGHT_AUTO
        }
        val manager = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
        manager.setApplicationNightMode(mode)
        return true
    }
}
