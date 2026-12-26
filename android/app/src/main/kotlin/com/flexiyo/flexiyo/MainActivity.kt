package com.flexiyo.flexiyo

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import com.jeppeman.globallydynamic.globalsplitcompat.GlobalSplitCompat
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// MethodChannel for app version, ABI, URL opening and APK install.
class MainActivity : FlutterFragmentActivity() {
    private val channelName = "com.flexiyo.flexiyo/app_update"
    private val iconAliases = listOf(
        ".MainActivityDefault",
        ".MainActivityMono",
        ".MainActivityPulse",
        ".MainActivityPhantom",
        ".MainActivityPixel",
        ".MainActivityBloom",
        ".MainActivityCalc",
        ".MainActivityWeather",
        ".MainActivityJournal",
        ".MainActivityTerminal",
    )
    private var pendingAlias: String? = null
    private var aiPackBridge: AiPackBridge? = null

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase)
        try {
            GlobalSplitCompat.install(this)
        } catch (_: Throwable) {}
    }

    override fun onDestroy() {
        aiPackBridge?.detach()
        aiPackBridge = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getVersion" -> result.success(getVersion())

                    "getArchitecture" -> result.success(getArchitecture())

                    "canInstallPackages" -> result.success(canInstallPackages())

                    "openInstallSettings" -> {
                        openInstallSettings()
                        result.success(null)
                    }

                    "openUrl" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrEmpty()) {
                            result.error("NO_URL", "A url argument is required", null)
                        } else {
                            openUrl(url)
                            result.success(null)
                        }
                    }

                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("NO_PATH", "A path argument is required", null)
                        } else {
                            installApk(path)
                            result.success(null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.flexiyo.flexiyo/screen_security")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setSecure" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(null)
                    }

                    "setMaxBrightness" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        runOnUiThread {
                            val lp = window.attributes
                            lp.screenBrightness = if (enabled) {
                                1.0f
                            } else {
                                WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                            }
                            window.attributes = lp
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.flexiyo.flexiyo/p2p_transfer")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startService" -> {
                        val intent = Intent(this, P2pTransferService::class.java).apply {
                            action = P2pTransferService.ACTION_START
                            putExtra(P2pTransferService.EXTRA_TITLE, call.argument<String>("title"))
                            putExtra(P2pTransferService.EXTRA_MESSAGE, call.argument<String>("message"))
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(null)
                    }

                    "updateProgress" -> {
                        val intent = Intent(this, P2pTransferService::class.java).apply {
                            action = P2pTransferService.ACTION_UPDATE
                            putExtra(P2pTransferService.EXTRA_TITLE, call.argument<String>("title"))
                            putExtra(P2pTransferService.EXTRA_MESSAGE, call.argument<String>("message"))
                            putExtra(P2pTransferService.EXTRA_PROGRESS, call.argument<Int>("progress") ?: 0)
                        }
                        startService(intent)
                        result.success(null)
                    }

                    "stopService" -> {
                        val intent = Intent(this, P2pTransferService::class.java).apply {
                            action = P2pTransferService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        aiPackBridge?.detach()
        aiPackBridge = AiPackBridge(this, flutterEngine.dartExecutor.binaryMessenger)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.flexiyo.flexiyo/app_icon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setAlias" -> {
                        val alias = call.argument<String>("alias")
                        if (alias == null || !iconAliases.contains(alias)) {
                            result.error("INVALID_ALIAS", "Unknown launcher alias", null)
                        } else {
                            pendingAlias = alias
                            result.success(null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onStop() {
        super.onStop()
        val alias = pendingAlias ?: return
        pendingAlias = null
        setLauncherAlias(alias)
    }

    private fun setLauncherAlias(targetAlias: String) {
        val pm = packageManager
        val classPrefix = "com.flexiyo.flexiyo"
        val targetComponent = ComponentName(packageName, "$classPrefix$targetAlias")
        val targetState = pm.getComponentEnabledSetting(targetComponent)
        if (targetState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return
        for (alias in iconAliases) {
            val component = ComponentName(packageName, "$classPrefix$alias")
            val state = if (alias == targetAlias) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            pm.setComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP)
        }
    }

    private fun getVersion(): String {
        return try {
            packageManager.getPackageInfo(packageName, 0).versionName ?: "0.0.0"
        } catch (_: Exception) {
            "0.0.0"
        }
    }

    private fun getArchitecture(): String {
        val abis = Build.SUPPORTED_ABIS
        return if (!abis.isNullOrEmpty()) abis[0] else "arm64-v8a"
    }

    private fun canInstallPackages(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    private fun openInstallSettings() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName"),
            )
        } else {
            Intent(Settings.ACTION_SECURITY_SETTINGS)
        }
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun openUrl(url: String) {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }

    private fun installApk(path: String) {
        val file = File(path)
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)

        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
    }
}
