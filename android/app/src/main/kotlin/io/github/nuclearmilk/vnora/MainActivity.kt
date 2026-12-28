package io.github.nuclearmilk.vnora

import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val STARTUP_THEME_CHANNEL = "vnora/startup_theme"
        private const val APP_UPDATER_CHANNEL = "vnora/app_updater"
        private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
        private const val THEME_MODE_PREF_KEY = "flutter.theme_mode"
        private const val APK_MIME_TYPE = "application/vnd.android.package-archive"
    }

    private val hashExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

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

    override fun onDestroy() {
        hashExecutor.shutdownNow()
        super.onDestroy()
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

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            APP_UPDATER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSupportedAbis" -> {
                    result.success(Build.SUPPORTED_ABIS.toList())
                }
                "canRequestPackageInstalls" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }
                "openInstallPermissionSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error(
                            "SETTINGS_ERROR",
                            e.message ?: "无法打开安装权限设置",
                            null
                        )
                    }
                }
                "sha256File" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARG", "文件路径为空", null)
                    } else {
                        computeSha256Async(path, result)
                    }
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_ARG", "APK 路径为空", null)
                    } else {
                        installApk(path, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun computeSha256Async(path: String, result: MethodChannel.Result) {
        hashExecutor.execute {
            try {
                val file = File(path)
                if (!file.isFile) {
                    mainHandler.post {
                        result.error("FILE_NOT_FOUND", "安装包文件不存在", null)
                    }
                    return@execute
                }
                val digest = MessageDigest.getInstance("SHA-256")
                val buffer = ByteArray(64 * 1024)
                FileInputStream(file).use { input ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        digest.update(buffer, 0, read)
                    }
                }
                val hex = digest.digest().joinToString("") { "%02x".format(it) }
                mainHandler.post {
                    result.success(hex)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("HASH_ERROR", e.message ?: "校验文件失败", null)
                }
            }
        }
    }

    private fun installApk(path: String, result: MethodChannel.Result) {
        try {
            val file = File(path)
            if (!file.isFile) {
                result.error("FILE_NOT_FOUND", "安装包文件不存在", null)
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()
            ) {
                result.error("PERMISSION_REQUIRED", "尚未授权安装未知应用", null)
                return
            }
            val apkUri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(apkUri, APK_MIME_TYPE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("INSTALL_ERROR", e.message ?: "拉起系统安装器失败", null)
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
