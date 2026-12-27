package io.github.nuclearmilk.vnora

import android.app.UiModeManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val STARTUP_THEME_CHANNEL = "vnora/startup_theme"
        private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
        private const val THEME_MODE_PREF_KEY = "flutter.theme_mode"
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val savedMode = readSavedThemeMode()
        val isDark = resolveIsDark(savedMode)

        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isStatusBarContrastEnforced = false
            window.isNavigationBarContrastEnforced = false
        }
        applyStartupWindowAppearance(isDark)

        super.onCreate(savedInstanceState)

        // FlutterActivity.onCreate() switches LaunchTheme -> NormalTheme, so
        // re-apply the app's exact day/night window background immediately and
        // persist Android 12+ per-app night mode for future cold starts.
        applyStartupWindowAppearance(isDark)
        syncApplicationNightMode(savedMode)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            STARTUP_THEME_CHANNEL
        ).setMethodCallHandler { call, result ->
            if (call.method == "setThemeMode") {
                val mode = call.argument<String>("mode") ?: "light"
                syncApplicationNightMode(mode)
                applyStartupWindowAppearance(resolveIsDark(mode))
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    private fun readSavedThemeMode(): String {
        return try {
            val prefs = getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
            prefs.getString(THEME_MODE_PREF_KEY, "light") ?: "light"
        } catch (_: Exception) {
            "light"
        }
    }

    private fun resolveIsDark(mode: String): Boolean {
        return when (mode) {
            "dark" -> true
            "light" -> false
            else -> {
                val nightMask =
                    resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
                nightMask == Configuration.UI_MODE_NIGHT_YES
            }
        }
    }

    private fun applyStartupWindowAppearance(isDark: Boolean) {
        window.setBackgroundDrawable(
            ColorDrawable(if (isDark) Color.BLACK else Color.WHITE)
        )
        val controller = WindowInsetsControllerCompat(window, window.decorView)
        controller.isAppearanceLightStatusBars = !isDark
        controller.isAppearanceLightNavigationBars = !isDark
    }

    private fun syncApplicationNightMode(mode: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        try {
            val uiModeManager = getSystemService(UiModeManager::class.java) ?: return
            val targetNightMode = when (mode) {
                "dark" -> UiModeManager.MODE_NIGHT_YES
                "light" -> UiModeManager.MODE_NIGHT_NO
                else -> UiModeManager.MODE_NIGHT_AUTO
            }
            uiModeManager.setApplicationNightMode(targetNightMode)
        } catch (_: Exception) {
            // Ignore on OEM ROMs where per-app night mode persistence is restricted.
        }
    }
}
