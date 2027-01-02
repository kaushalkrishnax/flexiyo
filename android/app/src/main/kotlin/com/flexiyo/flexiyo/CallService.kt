package com.flexiyo.flexiyo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Shader
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.text.SpannableString
import android.text.Spanned
import android.text.style.ForegroundColorSpan
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.graphics.drawable.IconCompat
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

// Foreground service managing native call notifications, rounded avatars, ringtone playback, and media projection state.
class CallService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var ringtone: Ringtone? = null
    private val avatarExecutor = Executors.newSingleThreadExecutor()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        ensureChannels()
        when (intent?.action) {
            ACTION_INCOMING -> {
                val callId = intent.getStringExtra(EXTRA_CALL_ID).orEmpty()
                val chatId = intent.getStringExtra(EXTRA_CHAT_ID).orEmpty()
                val callType = intent.getStringExtra(EXTRA_CALL_TYPE) ?: "voice"
                val callerUsername = intent.getStringExtra(EXTRA_CALLER_USERNAME) ?: "Someone"
                val callerDisplayName = intent.getStringExtra(EXTRA_CALLER_DISPLAY_NAME) ?: callerUsername
                val callerAvatarUrl = intent.getStringExtra(EXTRA_CALLER_AVATAR_URL).orEmpty()
                acquireWakeLock()
                startRingtone()
                val notification = buildIncomingNotification(
                    callId = callId,
                    chatId = chatId,
                    callType = callType,
                    callerUsername = callerUsername,
                    callerDisplayName = callerDisplayName,
                    callerAvatarUrl = callerAvatarUrl,
                    avatarBitmap = null,
                )
                startCallForeground(notification, includeMediaProjection = false, includeVideo = callType == "video")
                if (callerAvatarUrl.isNotBlank()) {
                    loadRoundedAvatarAsync(callerAvatarUrl) { rounded ->
                        val updated = buildIncomingNotification(
                            callId = callId,
                            chatId = chatId,
                            callType = callType,
                            callerUsername = callerUsername,
                            callerDisplayName = callerDisplayName,
                            callerAvatarUrl = callerAvatarUrl,
                            avatarBitmap = rounded,
                        )
                        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        manager.notify(NOTIFICATION_ID, updated)
                    }
                }
            }

            ACTION_ONGOING -> {
                val callId = intent.getStringExtra(EXTRA_CALL_ID).orEmpty()
                val chatId = intent.getStringExtra(EXTRA_CHAT_ID).orEmpty()
                val callType = intent.getStringExtra(EXTRA_CALL_TYPE) ?: "voice"
                val peerName = intent.getStringExtra(EXTRA_CALLER_USERNAME) ?: "Call"
                val peerAvatarUrl = intent.getStringExtra(EXTRA_CALLER_AVATAR_URL).orEmpty()
                val screenSharing = intent.getBooleanExtra(EXTRA_SCREEN_SHARING, false)
                val isRinging = intent.getBooleanExtra(EXTRA_IS_RINGING, false)
                val isMuted = intent.getBooleanExtra(EXTRA_IS_MUTED, false)
                val isSpeaker = intent.getBooleanExtra(EXTRA_IS_SPEAKER, false)
                stopRingtone()
                acquireWakeLock()
                val notification = buildOngoingNotification(
                    callId = callId,
                    chatId = chatId,
                    callType = callType,
                    peerName = peerName,
                    screenSharing = screenSharing,
                    isRinging = isRinging,
                    isMuted = isMuted,
                    isSpeaker = isSpeaker,
                    avatarBitmap = null,
                )
                val projectionOk = startCallForeground(
                    notification,
                    includeMediaProjection = screenSharing,
                    includeVideo = callType == "video",
                )
                if (screenSharing) {
                    val cb = onMediaProjectionReady
                    onMediaProjectionReady = null
                    cb?.invoke(projectionOk)
                }
                if (peerAvatarUrl.isNotBlank()) {
                    loadRoundedAvatarAsync(peerAvatarUrl) { rounded ->
                        val updated = buildOngoingNotification(
                            callId = callId,
                            chatId = chatId,
                            callType = callType,
                            peerName = peerName,
                            screenSharing = screenSharing,
                            isRinging = isRinging,
                            isMuted = isMuted,
                            isSpeaker = isSpeaker,
                            avatarBitmap = rounded,
                        )
                        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        manager.notify(NOTIFICATION_ID, updated)
                    }
                }
            }

            ACTION_MISSED -> {
                val callId = intent.getStringExtra(EXTRA_CALL_ID).orEmpty()
                val chatId = intent.getStringExtra(EXTRA_CHAT_ID).orEmpty()
                val callType = intent.getStringExtra(EXTRA_CALL_TYPE) ?: "voice"
                val callerUsername = intent.getStringExtra(EXTRA_CALLER_USERNAME) ?: "Someone"
                val callerDisplayName = intent.getStringExtra(EXTRA_CALLER_DISPLAY_NAME) ?: callerUsername
                val callerAvatarUrl = intent.getStringExtra(EXTRA_CALLER_AVATAR_URL).orEmpty()
                stopRingtone()
                releaseWakeLock()
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(NOTIFICATION_ID)
                val missedNotifId = MISSED_NOTIFICATION_BASE + (callId.hashCode() and 0x0FFF)
                val missedNotif = buildMissedNotification(
                    callId = callId,
                    chatId = chatId,
                    callType = callType,
                    callerUsername = callerUsername,
                    callerDisplayName = callerDisplayName,
                    callerAvatarUrl = callerAvatarUrl,
                    avatarBitmap = null,
                )
                manager.notify(missedNotifId, missedNotif)
                if (callerAvatarUrl.isNotBlank()) {
                    loadRoundedAvatarAsync(callerAvatarUrl) { rounded ->
                        val updated = buildMissedNotification(
                            callId = callId,
                            chatId = chatId,
                            callType = callType,
                            callerUsername = callerUsername,
                            callerDisplayName = callerDisplayName,
                            callerAvatarUrl = callerAvatarUrl,
                            avatarBitmap = rounded,
                        )
                        manager.notify(missedNotifId, updated)
                    }
                }
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }

            ACTION_STOP_RINGTONE -> {
                stopRingtone()
            }

            ACTION_DISMISS, ACTION_END -> {
                stopRingtone()
                releaseWakeLock()
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.cancel(NOTIFICATION_ID)
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopRingtone()
        releaseWakeLock()
        avatarExecutor.shutdown()
        super.onDestroy()
    }

    private fun loadRoundedAvatarAsync(url: String, onLoaded: (Bitmap) -> Unit) {
        avatarExecutor.execute {
            try {
                val conn = URL(url).openConnection() as HttpURLConnection
                conn.connectTimeout = 4000
                conn.readTimeout = 4000
                conn.doInput = true
                conn.connect()
                val raw = conn.inputStream.use { BitmapFactory.decodeStream(it) } ?: return@execute
                val rounded = toCircularBitmap(raw)
                raw.recycle()
                onLoaded(rounded)
            } catch (_: Exception) {
            }
        }
    }

    private fun toCircularBitmap(source: Bitmap): Bitmap {
        val size = minOf(source.width, source.height).coerceAtMost(256)
        val scaled = Bitmap.createScaledBitmap(source, size, size, true)
        val output = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = BitmapShader(scaled, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        }
        val radius = size / 2f
        canvas.drawCircle(radius, radius, radius, paint)
        if (scaled !== source) scaled.recycle()
        return output
    }

    private fun startCallForeground(
        notification: Notification,
        includeMediaProjection: Boolean,
        includeVideo: Boolean,
    ): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            if (includeMediaProjection) {
                val candidates = mutableListOf<Int>()
                var full = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                if (includeVideo) {
                    full = full or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                }
                candidates.add(full)
                candidates.add(
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
                )
                candidates.add(
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
                )
                candidates.add(ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
                for (candidate in candidates) {
                    try {
                        startForeground(NOTIFICATION_ID, notification, candidate)
                        return true
                    } catch (_: SecurityException) {
                    }
                }
                try {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL,
                    )
                } catch (_: SecurityException) {
                }
                return false
            }

            var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (includeVideo) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
            }
            try {
                startForeground(NOTIFICATION_ID, notification, type)
            } catch (_: SecurityException) {
                val audioOnly = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL or
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                try {
                    startForeground(NOTIFICATION_ID, notification, audioOnly)
                } catch (_: SecurityException) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL,
                    )
                }
            }
            return false
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            var type = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL
            if (includeMediaProjection) {
                type = type or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
            }
            startForeground(NOTIFICATION_ID, notification, type)
            return includeMediaProjection
        } else {
            startForeground(NOTIFICATION_ID, notification)
            return includeMediaProjection
        }
    }

    private fun ensureChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_INCOMING_ID) == null) {
                val incoming = NotificationChannel(
                    CHANNEL_INCOMING_ID,
                    "Incoming Calls",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Incoming voice and video calls"
                    setSound(null, null)
                    enableVibration(true)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(incoming)
            }
            if (manager.getNotificationChannel(CHANNEL_ONGOING_ID) == null) {
                val ongoing = NotificationChannel(
                    CHANNEL_ONGOING_ID,
                    "Ongoing Calls",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Active voice and video call controls"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(ongoing)
            }
            if (manager.getNotificationChannel(CHANNEL_MISSED_ID) == null) {
                val missed = NotificationChannel(
                    CHANNEL_MISSED_ID,
                    "Missed Calls",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Missed voice and video calls"
                    setShowBadge(true)
                }
                manager.createNotificationChannel(missed)
            }
        }
    }

    private fun buildOpenIntent(
        callId: String,
        chatId: String,
        callType: String,
        callerUsername: String,
        callerDisplayName: String,
        callerAvatarUrl: String,
        action: String,
        requestCode: Int,
    ): PendingIntent {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_CALL_ACTION, action)
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(EXTRA_CHAT_ID, chatId)
            putExtra(EXTRA_CALL_TYPE, callType)
            putExtra(EXTRA_CALLER_USERNAME, callerUsername)
            putExtra(EXTRA_CALLER_DISPLAY_NAME, callerDisplayName)
            putExtra(EXTRA_CALLER_AVATAR_URL, callerAvatarUrl)
        }
        return PendingIntent.getActivity(
            this,
            requestCode,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun buildReceiverIntent(
        callId: String,
        chatId: String,
        callType: String,
        callerUsername: String,
        callerDisplayName: String,
        callerAvatarUrl: String,
        receiverAction: String,
        requestCode: Int,
    ): PendingIntent {
        val intent = Intent(this, CallActionReceiver::class.java).apply {
            action = receiverAction
            putExtra(EXTRA_CALL_ID, callId)
            putExtra(EXTRA_CHAT_ID, chatId)
            putExtra(EXTRA_CALL_TYPE, callType)
            putExtra(EXTRA_CALLER_USERNAME, callerUsername)
            putExtra(EXTRA_CALLER_DISPLAY_NAME, callerDisplayName)
            putExtra(EXTRA_CALLER_AVATAR_URL, callerAvatarUrl)
        }
        return PendingIntent.getBroadcast(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun buildIncomingNotification(
        callId: String,
        chatId: String,
        callType: String,
        callerUsername: String,
        callerDisplayName: String,
        callerAvatarUrl: String,
        avatarBitmap: Bitmap?,
    ): Notification {
        val openPending = buildOpenIntent(
            callId,
            chatId,
            callType,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            "open_incoming",
            5101,
        )
        val answerPending = buildOpenIntent(
            callId,
            chatId,
            callType,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            "answer",
            5102,
        )
        val declinePending = buildReceiverIntent(
            callId,
            chatId,
            callType,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            CallActionReceiver.ACTION_DECLINE,
            5103,
        )
        val stopSoundIntent = Intent(this, CallService::class.java).apply {
            action = ACTION_STOP_RINGTONE
        }
        val stopSoundPending = PendingIntent.getService(
            this,
            5109,
            stopSoundIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val personBuilder = Person.Builder()
            .setName(callerUsername)
            .setImportant(true)
        if (avatarBitmap != null) {
            personBuilder.setIcon(IconCompat.createWithBitmap(avatarBitmap))
        }
        val callerPerson = personBuilder.build()
        val label = if (callType == "video") "Incoming video call" else "Incoming call"
        val builder = NotificationCompat.Builder(this, CHANNEL_INCOMING_ID)
            .setSmallIcon(resolveNotificationIcon())
            .setContentTitle(label)
            .setContentText(callerUsername)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setDeleteIntent(stopSoundPending)
            .setContentIntent(openPending)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(
                    callerPerson,
                    declinePending,
                    answerPending,
                ).setIsVideo(callType == "video"),
            )
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val allowFullScreen = Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE ||
            notificationManager.canUseFullScreenIntent()
        if (allowFullScreen) {
            builder.setFullScreenIntent(openPending, true)
        }
        if (avatarBitmap != null) {
            builder.setLargeIcon(avatarBitmap)
        }
        return builder.build()
    }

    private fun buildOngoingNotification(
        callId: String,
        chatId: String,
        callType: String,
        peerName: String,
        screenSharing: Boolean,
        isRinging: Boolean,
        isMuted: Boolean,
        isSpeaker: Boolean,
        avatarBitmap: Bitmap?,
    ): Notification {
        val openPending = buildOpenIntent(
            callId,
            chatId,
            callType,
            peerName,
            peerName,
            "",
            "return_to_call",
            5104,
        )
        val hangUpPending = buildReceiverIntent(
            callId,
            chatId,
            callType,
            peerName,
            peerName,
            "",
            CallActionReceiver.ACTION_END,
            5105,
        )
        val mutePending = buildReceiverIntent(
            callId,
            chatId,
            callType,
            peerName,
            peerName,
            "",
            CallActionReceiver.ACTION_TOGGLE_MUTE,
            5108,
        )
        val speakerPending = buildReceiverIntent(
            callId,
            chatId,
            callType,
            peerName,
            peerName,
            "",
            CallActionReceiver.ACTION_TOGGLE_SPEAKER,
            5109,
        )
        val personBuilder = Person.Builder()
            .setName(peerName)
            .setImportant(true)
        if (avatarBitmap != null) {
            personBuilder.setIcon(IconCompat.createWithBitmap(avatarBitmap))
        }
        val person = personBuilder.build()
        val subtitle = when {
            isRinging -> "Ringing..."
            screenSharing -> "Sharing screen"
            callType == "video" -> "Video call in progress"
            else -> "Audio call in progress"
        }
        val muteLabel = if (isMuted) {
            SpannableString("Unmute").apply {
                setSpan(ForegroundColorSpan(0x99FFFFFF.toInt()), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        } else {
            SpannableString("Mute").apply {
                setSpan(ForegroundColorSpan(0xFFFFFFFF.toInt()), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        val muteIcon = if (isMuted) {
            R.drawable.ic_call_mic_off
        } else {
            R.drawable.ic_call_mic
        }
        val speakerLabel = if (isSpeaker) {
            SpannableString("Speaker").apply {
                setSpan(ForegroundColorSpan(0xFFFFFFFF.toInt()), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        } else {
            SpannableString("Speaker").apply {
                setSpan(ForegroundColorSpan(0x99FFFFFF.toInt()), 0, length, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            }
        }
        val speakerIcon = if (isSpeaker) {
            R.drawable.ic_call_speaker_on
        } else {
            R.drawable.ic_call_speaker_off
        }
        val builder = NotificationCompat.Builder(this, CHANNEL_ONGOING_ID)
            .setSmallIcon(resolveNotificationIcon())
            .setContentTitle(peerName)
            .setContentText(subtitle)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setUsesChronometer(!isRinging)
            .setContentIntent(openPending)
            .addAction(speakerIcon, speakerLabel, speakerPending)
            .addAction(muteIcon, muteLabel, mutePending)
            .setStyle(
                NotificationCompat.CallStyle.forOngoingCall(
                    person,
                    hangUpPending,
                ).setIsVideo(callType == "video"),
            )
        if (avatarBitmap != null) {
            builder.setLargeIcon(avatarBitmap)
        }
        return builder.build()
    }

    private fun buildMissedNotification(
        callId: String,
        chatId: String,
        callType: String,
        callerUsername: String,
        callerDisplayName: String,
        callerAvatarUrl: String,
        avatarBitmap: Bitmap?,
    ): Notification {
        val messagePending = buildOpenIntent(
            callId,
            chatId,
            callType,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            "open_chat",
            5106,
        )
        val callbackPending = buildOpenIntent(
            callId,
            chatId,
            callType,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            "callback",
            5107,
        )
        val title = if (callType == "video") "Missed video call" else "Missed audio call"
        val builder = NotificationCompat.Builder(this, CHANNEL_MISSED_ID)
            .setSmallIcon(resolveNotificationIcon())
            .setContentTitle(title)
            .setContentText(callerUsername)
            .setCategory(NotificationCompat.CATEGORY_MISSED_CALL)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(messagePending)
            .addAction(0, "Message", messagePending)
            .addAction(0, "Call back", callbackPending)
        if (avatarBitmap != null) {
            builder.setLargeIcon(avatarBitmap)
        }
        return builder.build()
    }

    private fun startRingtone() {
        if (ringtone?.isPlaying == true) return
        try {
            val resId = resources.getIdentifier("call_incoming", "raw", packageName)
            val uri = if (resId != 0) {
                Uri.parse("android.resource://$packageName/$resId")
            } else {
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            }
            val created = RingtoneManager.getRingtone(applicationContext, uri)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                created?.isLooping = true
            }
            created?.audioAttributes = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            created?.play()
            ringtone = created
        } catch (_: Exception) {
        }
    }

    private fun stopRingtone() {
        try {
            ringtone?.stop()
        } catch (_: Exception) {
        }
        ringtone = null
    }

    private fun resolveNotificationIcon(): Int {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val themeId = prefs.getString("flutter.flexiyo.app_theme_preset", "default")
        return when (themeId) {
            "mono" -> R.drawable.ic_notification_mono
            "pulse" -> R.drawable.ic_notification_pulse
            "phantom" -> R.drawable.ic_notification_phantom
            "pixel" -> R.drawable.ic_notification_pixel
            "petal" -> R.drawable.ic_notification_petal
            "slate" -> R.drawable.ic_notification_slate
            "sky" -> R.drawable.ic_notification_sky
            "paper" -> R.drawable.ic_notification_paper
            "cipher" -> R.drawable.ic_notification_cipher
            else -> R.drawable.ic_notification
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "flexiyo:call_wakelock",
        ).apply {
            setReferenceCounted(false)
            acquire(60 * 60 * 1000L)
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
        wakeLock = null
    }

    companion object {
        const val CHANNEL_INCOMING_ID = "flexiyo_incoming_calls_v2"
        const val CHANNEL_ONGOING_ID = "flexiyo_ongoing_calls"
        const val CHANNEL_MISSED_ID = "flexiyo_missed_calls"
        const val NOTIFICATION_ID = 43091
        const val MISSED_NOTIFICATION_BASE = 44000
        const val ACTION_INCOMING = "com.flexiyo.flexiyo.calls.INCOMING"
        const val ACTION_ONGOING = "com.flexiyo.flexiyo.calls.ONGOING"
        const val ACTION_MISSED = "com.flexiyo.flexiyo.calls.MISSED"
        const val ACTION_STOP_RINGTONE = "com.flexiyo.flexiyo.calls.STOP_RINGTONE"
        const val ACTION_DISMISS = "com.flexiyo.flexiyo.calls.DISMISS"
        const val ACTION_END = "com.flexiyo.flexiyo.calls.END"
        const val EXTRA_CALL_ACTION = "call_action"
        const val EXTRA_CALL_ID = "call_id"
        const val EXTRA_CHAT_ID = "chat_id"
        const val EXTRA_CALL_TYPE = "call_type"
        const val EXTRA_CALLER_USERNAME = "caller_username"
        const val EXTRA_CALLER_DISPLAY_NAME = "caller_display_name"
        const val EXTRA_CALLER_AVATAR_URL = "caller_avatar_url"
        const val EXTRA_SCREEN_SHARING = "screen_sharing"
        const val EXTRA_IS_RINGING = "is_ringing"
        const val EXTRA_IS_MUTED = "is_muted"
        const val EXTRA_IS_SPEAKER = "is_speaker"
        @Volatile
        var onMediaProjectionReady: ((Boolean) -> Unit)? = null
    }
}
