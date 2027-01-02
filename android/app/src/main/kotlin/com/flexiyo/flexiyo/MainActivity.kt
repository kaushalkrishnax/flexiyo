package com.flexiyo.flexiyo

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.app.DownloadManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.os.Environment
import android.util.Rational
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.graphics.Bitmap
import java.io.ByteArrayOutputStream
import android.Manifest
import androidx.core.content.ContextCompat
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
        ".MainActivityPetal",
        ".MainActivitySlate",
        ".MainActivitySky",
        ".MainActivityPaper",
        ".MainActivityCipher",
    )
    private var pendingAlias: String? = null
    private var aiPackBridge: AiPackBridge? = null
    private var callsChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private var pendingSharePayload: Map<String, Any?>? = null

    private fun extractShareIntent(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return null
        }
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
        val uris = mutableListOf<String>()
        if (action == Intent.ACTION_SEND) {
            @Suppress("DEPRECATION")
            val single = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            if (single != null) uris.add(single.toString())
        } else {
            @Suppress("DEPRECATION")
            val multi = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            multi?.forEach { uris.add(it.toString()) }
        }
        if (text.isNullOrEmpty() && uris.isEmpty()) return null
        return mapOf("text" to text, "uris" to uris)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        extractCallIntent(intent)?.let { payload ->
            dispatchCallAction(payload)
        }
        extractShareIntent(intent)?.let { payload ->
            val ch = shareChannel
            if (ch != null) {
                ch.invokeMethod("onShareIntent", payload)
            } else {
                pendingSharePayload = payload
            }
        }
    }

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase)
        DistributionCompat.installApp(this)
    }

    override fun onDestroy() {
        if (activeCallChannel === callsChannel) {
            activeCallChannel = null
        }
        callsChannel = null
        aiPackBridge?.detach()
        aiPackBridge = null
        shareChannel = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingSharePayload = extractShareIntent(intent)
        val shareBridge = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flexiyo.flexiyo/share_intent",
        )
        shareBridge.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialShare" -> {
                    result.success(pendingSharePayload)
                    pendingSharePayload = null
                }
                else -> result.notImplemented()
            }
        }
        val flickMediaChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flexiyo.flexiyo/flick_media",
        )
        flickMediaChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "extractVideoThumbnail" -> {
                    val videoPath = call.argument<String>("videoPath")
                    if (videoPath.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    Thread {
                        val bytes = extractSquareVideoThumbnail(videoPath)
                        runOnUiThread { result.success(bytes) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
        shareChannel = shareBridge

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isPlayDistribution" -> result.success(BuildConfig.IS_PLAY_DISTRIBUTION)

                    "getVersion" -> result.success(getVersion())

                    "getArchitecture" -> result.success(getArchitecture())

                    "canInstallPackages" -> {
                        if (BuildConfig.IS_PLAY_DISTRIBUTION) {
                            result.success(false)
                        } else {
                            result.success(canInstallPackages())
                        }
                    }

                    "openInstallSettings" -> {
                        if (!BuildConfig.IS_PLAY_DISTRIBUTION) {
                            openInstallSettings()
                        }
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
                        if (BuildConfig.IS_PLAY_DISTRIBUTION) {
                            result.error("UNSUPPORTED_ON_PLAY", "In app APK installation is disabled on Play builds", null)
                        } else {
                            val path = call.argument<String>("path")
                            if (path.isNullOrEmpty()) {
                                result.error("NO_PATH", "A path argument is required", null)
                            } else {
                                installApk(path)
                                result.success(null)
                            }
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

                    "saveToDownloads" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val fileName = call.argument<String>("fileName") ?: "transfer.bin"
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        if (sourcePath.isNullOrEmpty()) {
                            result.error("NO_PATH", "A sourcePath argument is required", null)
                        } else {
                            val savedPath = saveFileToFlexiyoTransfers(sourcePath, fileName, mimeType)
                            if (savedPath != null) {
                                result.success(savedPath)
                            } else {
                                result.error("SAVE_FAILED", "Could not save file to Downloads/Flexiyo/Transfers", null)
                            }
                        }
                    }

                    "openFolder" -> {
                        val folderPath = call.argument<String>("folderPath")
                        val opened = openTransfersFolder(folderPath)
                        result.success(opened)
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

        val callBridge = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flexiyo.flexiyo/calls",
        )
        callsChannel = callBridge
        activeCallChannel = callBridge
        callBridge.setMethodCallHandler { call, result ->
            when (call.method) {
                "showIncomingCall" -> {
                    val intent = Intent(this, CallService::class.java).apply {
                        action = CallService.ACTION_INCOMING
                        putExtra(CallService.EXTRA_CALL_ID, call.argument<String>("callId"))
                        putExtra(CallService.EXTRA_CHAT_ID, call.argument<String>("chatId"))
                        putExtra(CallService.EXTRA_CALL_TYPE, call.argument<String>("callType") ?: "voice")
                        putExtra(CallService.EXTRA_CALLER_USERNAME, call.argument<String>("callerUsername"))
                        putExtra(CallService.EXTRA_CALLER_DISPLAY_NAME, call.argument<String>("callerDisplayName"))
                        putExtra(CallService.EXTRA_CALLER_AVATAR_URL, call.argument<String>("callerAvatarUrl"))
                    }
                    startCallService(intent)
                    result.success(null)
                }

                "showOngoingCall" -> {
                    val intent = Intent(this, CallService::class.java).apply {
                        action = CallService.ACTION_ONGOING
                        putExtra(CallService.EXTRA_CALL_ID, call.argument<String>("callId"))
                        putExtra(CallService.EXTRA_CHAT_ID, call.argument<String>("chatId"))
                        putExtra(CallService.EXTRA_CALL_TYPE, call.argument<String>("callType") ?: "voice")
                        putExtra(CallService.EXTRA_CALLER_USERNAME, call.argument<String>("peerName"))
                        putExtra(CallService.EXTRA_CALLER_AVATAR_URL, call.argument<String>("peerAvatarUrl"))
                        putExtra(CallService.EXTRA_SCREEN_SHARING, call.argument<Boolean>("screenSharing") ?: false)
                        putExtra(CallService.EXTRA_IS_RINGING, call.argument<Boolean>("isRinging") ?: false)
                        putExtra(CallService.EXTRA_IS_MUTED, call.argument<Boolean>("isMuted") ?: false)
                        putExtra(CallService.EXTRA_IS_SPEAKER, call.argument<Boolean>("isSpeakerOn") ?: false)
                    }
                    startCallService(intent)
                    result.success(null)
                }

                "promoteMediaProjection" -> {
                    var replied = false
                    val replyOnce = { ok: Boolean ->
                        runOnUiThread {
                            if (!replied) {
                                replied = true
                                result.success(ok)
                            }
                        }
                    }
                    CallService.onMediaProjectionReady = replyOnce
                    val intent = Intent(this, CallService::class.java).apply {
                        action = CallService.ACTION_ONGOING
                        putExtra(CallService.EXTRA_CALL_ID, call.argument<String>("callId"))
                        putExtra(CallService.EXTRA_CHAT_ID, call.argument<String>("chatId"))
                        putExtra(CallService.EXTRA_CALL_TYPE, call.argument<String>("callType") ?: "voice")
                        putExtra(CallService.EXTRA_CALLER_USERNAME, call.argument<String>("peerName"))
                        putExtra(CallService.EXTRA_CALLER_AVATAR_URL, call.argument<String>("peerAvatarUrl"))
                        putExtra(CallService.EXTRA_SCREEN_SHARING, true)
                        putExtra(CallService.EXTRA_IS_RINGING, call.argument<Boolean>("isRinging") ?: false)
                        putExtra(CallService.EXTRA_IS_MUTED, call.argument<Boolean>("isMuted") ?: false)
                        putExtra(CallService.EXTRA_IS_SPEAKER, call.argument<Boolean>("isSpeakerOn") ?: false)
                    }
                    try {
                        startCallService(intent)
                    } catch (_: Exception) {
                        CallService.onMediaProjectionReady = null
                        replyOnce(false)
                    }
                    window.decorView.postDelayed({
                        if (CallService.onMediaProjectionReady === replyOnce) {
                            CallService.onMediaProjectionReady = null
                        }
                        replyOnce(false)
                    }, 2500L)
                }

                "enterPipMode" -> {
                    val entered = tryEnterPipMode(
                        callId = call.argument<String>("callId").orEmpty(),
                        chatId = call.argument<String>("chatId").orEmpty(),
                        callType = call.argument<String>("callType") ?: "voice",
                        peerName = call.argument<String>("peerName").orEmpty(),
                        peerAvatarUrl = call.argument<String>("peerAvatarUrl").orEmpty(),
                        isMuted = call.argument<Boolean>("isMuted") ?: false,
                        isSpeakerOn = call.argument<Boolean>("isSpeakerOn") ?: false,
                    )
                    result.success(entered)
                }

                "updatePipParams" -> {
                    updatePipParams(
                        callId = call.argument<String>("callId").orEmpty(),
                        chatId = call.argument<String>("chatId").orEmpty(),
                        callType = call.argument<String>("callType") ?: "voice",
                        peerName = call.argument<String>("peerName").orEmpty(),
                        peerAvatarUrl = call.argument<String>("peerAvatarUrl").orEmpty(),
                        isMuted = call.argument<Boolean>("isMuted") ?: false,
                        isSpeakerOn = call.argument<Boolean>("isSpeakerOn") ?: false,
                    )
                    result.success(null)
                }

                "stopRingtone" -> {
                    val intent = Intent(this, CallService::class.java).apply {
                        action = CallService.ACTION_STOP_RINGTONE
                    }
                    startService(intent)
                    result.success(null)
                }

                "showMissedCall" -> {
                    val intent = Intent(this, CallService::class.java).apply {
                        action = CallService.ACTION_MISSED
                        putExtra(CallService.EXTRA_CALL_ID, call.argument<String>("callId"))
                        putExtra(CallService.EXTRA_CHAT_ID, call.argument<String>("chatId"))
                        putExtra(CallService.EXTRA_CALL_TYPE, call.argument<String>("callType") ?: "voice")
                        putExtra(CallService.EXTRA_CALLER_USERNAME, call.argument<String>("callerUsername"))
                        putExtra(CallService.EXTRA_CALLER_DISPLAY_NAME, call.argument<String>("callerDisplayName"))
                        putExtra(CallService.EXTRA_CALLER_AVATAR_URL, call.argument<String>("callerAvatarUrl"))
                    }
                    startCallService(intent)
                    result.success(null)
                }

                "dismissCallNotification" -> {
                    val intent = Intent(this, CallService::class.java).apply {
                        action = CallService.ACTION_DISMISS
                    }
                    startService(intent)
                    result.success(null)
                }

                "getPendingCallAction" -> {
                    val fromPending = pendingCallAction
                    pendingCallAction = null
                    val payload = fromPending ?: extractCallIntent(intent)
                    if (payload != null) {
                        intent?.removeExtra(CallService.EXTRA_CALL_ACTION)
                    }
                    result.success(payload)
                }

                "hasBluetoothAudio" -> {
                    result.success(hasConnectedBluetoothAudio())
                }

                "getBluetoothDeviceName" -> {
                    result.success(getConnectedBluetoothDeviceName())
                }

                "setAudioRoute" -> {
                    val route = call.argument<String>("route") ?: "earpiece"
                    result.success(applyAudioRoute(route))
                }

                "resetAudioMode" -> {
                    resetAudioMode()
                    result.success(null)
                }

                "canUseFullScreenIntent" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                        nm.canUseFullScreenIntent()
                    } else {
                        true
                    }
                    result.success(allowed)
                }

                "openFullScreenIntentSettings" -> {
                    try {
                        val settingsIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                            Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT).apply {
                                data = Uri.parse("package:$packageName")
                            }
                        } else {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            }
                        }
                        startActivity(settingsIntent)
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }
        extractCallIntent(intent)?.let { payload ->
            pendingCallAction = payload
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        callsChannel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
    }

    private fun buildPipParams(
        callId: String,
        chatId: String,
        callType: String,
        peerName: String,
        peerAvatarUrl: String,
        isMuted: Boolean,
        isSpeakerOn: Boolean,
    ): PictureInPictureParams {
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(9, 16))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val actions = listOf(
                buildPipAction(
                    requestCode = 9101,
                    action = CallActionReceiver.ACTION_TOGGLE_MUTE,
                    iconRes = if (isMuted) android.R.drawable.ic_lock_silent_mode else android.R.drawable.ic_btn_speak_now,
                    title = if (isMuted) "Unmute" else "Mute",
                    callId = callId,
                    chatId = chatId,
                    callType = callType,
                    peerName = peerName,
                    peerAvatarUrl = peerAvatarUrl,
                ),
                buildPipAction(
                    requestCode = 9102,
                    action = CallActionReceiver.ACTION_TOGGLE_SPEAKER,
                    iconRes = if (isSpeakerOn) android.R.drawable.ic_lock_silent_mode_off else android.R.drawable.stat_sys_speakerphone,
                    title = if (isSpeakerOn) "Speaker off" else "Speaker on",
                    callId = callId,
                    chatId = chatId,
                    callType = callType,
                    peerName = peerName,
                    peerAvatarUrl = peerAvatarUrl,
                ),
                buildPipAction(
                    requestCode = 9103,
                    action = CallActionReceiver.ACTION_END,
                    iconRes = android.R.drawable.ic_menu_close_clear_cancel,
                    title = "Hang up",
                    callId = callId,
                    chatId = chatId,
                    callType = callType,
                    peerName = peerName,
                    peerAvatarUrl = peerAvatarUrl,
                ),
            )
            builder.setActions(actions)
        }
        return builder.build()
    }

    private fun buildPipAction(
        requestCode: Int,
        action: String,
        iconRes: Int,
        title: String,
        callId: String,
        chatId: String,
        callType: String,
        peerName: String,
        peerAvatarUrl: String,
    ): RemoteAction {
        val intent = Intent(this, CallActionReceiver::class.java).apply {
            this.action = action
            putExtra(CallService.EXTRA_CALL_ID, callId)
            putExtra(CallService.EXTRA_CHAT_ID, chatId)
            putExtra(CallService.EXTRA_CALL_TYPE, callType)
            putExtra(CallService.EXTRA_CALLER_USERNAME, peerName)
            putExtra(CallService.EXTRA_CALLER_AVATAR_URL, peerAvatarUrl)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pendingIntent = PendingIntent.getBroadcast(this, requestCode, intent, flags)
        return RemoteAction(Icon.createWithResource(this, iconRes), title, title, pendingIntent)
    }

    private fun tryEnterPipMode(
        callId: String,
        chatId: String,
        callType: String,
        peerName: String,
        peerAvatarUrl: String,
        isMuted: Boolean,
        isSpeakerOn: Boolean,
    ): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                enterPictureInPictureMode(
                    buildPipParams(
                        callId = callId,
                        chatId = chatId,
                        callType = callType,
                        peerName = peerName,
                        peerAvatarUrl = peerAvatarUrl,
                        isMuted = isMuted,
                        isSpeakerOn = isSpeakerOn,
                    ),
                )
            } else {
                false
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun updatePipParams(
        callId: String,
        chatId: String,
        callType: String,
        peerName: String,
        peerAvatarUrl: String,
        isMuted: Boolean,
        isSpeakerOn: Boolean,
    ) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                setPictureInPictureParams(
                    buildPipParams(
                        callId = callId,
                        chatId = chatId,
                        callType = callType,
                        peerName = peerName,
                        peerAvatarUrl = peerAvatarUrl,
                        isMuted = isMuted,
                        isSpeakerOn = isSpeakerOn,
                    ),
                )
            }
        } catch (_: Exception) {
        }
    }

    private fun extractSquareVideoThumbnail(videoPath: String): ByteArray? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(videoPath)
            val frame = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?: return null
            val side = minOf(frame.width, frame.height)
            val x = (frame.width - side) / 2
            val y = (frame.height - side) / 2
            val square = Bitmap.createBitmap(frame, x, y, side, side)
            val scaled = if (side > 720) {
                Bitmap.createScaledBitmap(square, 720, 720, true)
            } else {
                square
            }
            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, 85, out)
            if (scaled !== square) scaled.recycle()
            if (square !== frame) square.recycle()
            frame.recycle()
            out.toByteArray()
        } catch (_: Throwable) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun startCallService(intent: Intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun extractCallIntent(source: Intent?): Map<String, String>? {
        val action = source?.getStringExtra(CallService.EXTRA_CALL_ACTION) ?: return null
        return mapOf(
            "action" to action,
            "callId" to source.getStringExtra(CallService.EXTRA_CALL_ID).orEmpty(),
            "chatId" to source.getStringExtra(CallService.EXTRA_CHAT_ID).orEmpty(),
            "callType" to (source.getStringExtra(CallService.EXTRA_CALL_TYPE) ?: "voice"),
            "callerUsername" to source.getStringExtra(CallService.EXTRA_CALLER_USERNAME).orEmpty(),
            "callerDisplayName" to source.getStringExtra(CallService.EXTRA_CALLER_DISPLAY_NAME).orEmpty(),
            "callerAvatarUrl" to source.getStringExtra(CallService.EXTRA_CALLER_AVATAR_URL).orEmpty(),
        )
    }

    private fun hasConnectedBluetoothAudio(): Boolean {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val devices = audioManager.availableCommunicationDevices
            val hasBtDevice = devices.any {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER
            }
            if (hasBtDevice) return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        return try {
            val btManager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter: BluetoothAdapter? = btManager?.adapter
            adapter != null &&
                adapter.isEnabled &&
                adapter.getProfileConnectionState(BluetoothProfile.HEADSET) == BluetoothProfile.STATE_CONNECTED
        } catch (_: SecurityException) {
            false
        }
    }

    private fun getConnectedBluetoothDeviceName(): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val btDevice = audioManager.availableCommunicationDevices.firstOrNull {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_BLE_SPEAKER
            }
            val label = btDevice?.productName?.toString()?.trim()
            if (!label.isNullOrEmpty()) return label
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return null
        }
        return try {
            val btManager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            val adapter = btManager?.adapter
            adapter?.bondedDevices?.firstOrNull()?.name
        } catch (_: SecurityException) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun applyAudioRoute(route: String): Boolean {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val devices = audioManager.availableCommunicationDevices
                val target = when (route) {
                    "bluetooth" -> devices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                            it.type == AudioDeviceInfo.TYPE_BLE_HEADSET ||
                            it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP
                    }
                    "speaker" -> devices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    }
                    else -> devices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE
                    }
                }
                if (target != null) {
                    audioManager.setCommunicationDevice(target)
                    audioManager.isSpeakerphoneOn = route == "speaker"
                    true
                } else {
                    audioManager.isSpeakerphoneOn = route == "speaker"
                    false
                }
            } else {
                when (route) {
                    "bluetooth" -> {
                        audioManager.isSpeakerphoneOn = false
                        audioManager.startBluetoothSco()
                        audioManager.isBluetoothScoOn = true
                    }
                    "speaker" -> {
                        audioManager.stopBluetoothSco()
                        audioManager.isBluetoothScoOn = false
                        audioManager.isSpeakerphoneOn = true
                    }
                    else -> {
                        audioManager.stopBluetoothSco()
                        audioManager.isBluetoothScoOn = false
                        audioManager.isSpeakerphoneOn = false
                    }
                }
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    private fun resetAudioMode() {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                audioManager.clearCommunicationDevice()
            } else {
                audioManager.stopBluetoothSco()
                audioManager.isBluetoothScoOn = false
            }
            audioManager.isSpeakerphoneOn = false
            audioManager.mode = AudioManager.MODE_NORMAL
        } catch (_: Exception) {
        }
    }

    companion object {
        @Volatile
        private var activeCallChannel: MethodChannel? = null

        @Volatile
        private var pendingCallAction: Map<String, String>? = null

        fun dispatchCallAction(payload: Map<String, String>) {
            val channel = activeCallChannel
            if (channel != null) {
                channel.invokeMethod("onCallAction", payload)
            } else {
                pendingCallAction = payload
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

    private fun saveFileToFlexiyoTransfers(
        sourcePath: String,
        rawFileName: String,
        mimeType: String,
    ): String? {
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists()) return null
        val safeName = rawFileName.replace(Regex("[/\\\\]"), "_").ifBlank { "transfer.bin" }
        val relativeDir = "${Environment.DIRECTORY_DOWNLOADS}/Flexiyo/Transfers"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, safeName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType.ifBlank { "application/octet-stream" })
                put(MediaStore.Downloads.RELATIVE_PATH, relativeDir)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            if (uri != null) {
                return try {
                    resolver.openOutputStream(uri)?.use { outStream ->
                        sourceFile.inputStream().use { inStream ->
                            inStream.copyTo(outStream)
                        }
                    }
                    values.clear()
                    values.put(MediaStore.Downloads.IS_PENDING, 0)
                    resolver.update(uri, values, null, null)
                    sourceFile.delete()
                    "/storage/emulated/0/$relativeDir/$safeName"
                } catch (_: Exception) {
                    try {
                        resolver.delete(uri, null, null)
                    } catch (_: Exception) {
                    }
                    null
                }
            }
        }

        return try {
            val dir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "Flexiyo/Transfers",
            )
            if (!dir.exists()) dir.mkdirs()
            var target = File(dir, safeName)
            var counter = 1
            val dot = safeName.lastIndexOf('.')
            val base = if (dot > 0) safeName.substring(0, dot) else safeName
            val ext = if (dot > 0) safeName.substring(dot) else ""
            while (target.exists()) {
                target = File(dir, "${base}_$counter$ext")
                counter++
            }
            sourceFile.copyTo(target, overwrite = true)
            sourceFile.delete()
            target.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun openTransfersFolder(folderPath: String?): Boolean {
        val docId = when {
            folderPath != null && folderPath.contains("/Android/media/") ->
                "primary:Android/media/$packageName/Transfers"
            folderPath != null && folderPath.contains("/Flexiyo/Transfers") ->
                "primary:Download/Flexiyo/Transfers"
            else -> "primary:Download/Flexiyo/Transfers"
        }
        val docUri = DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents",
            docId,
        )
        val folderIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(docUri, DocumentsContract.Document.MIME_TYPE_DIR)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        if (tryStartActivity(folderIntent)) return true

        val downloadsIntent = Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return tryStartActivity(downloadsIntent)
    }

    private fun tryStartActivity(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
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
