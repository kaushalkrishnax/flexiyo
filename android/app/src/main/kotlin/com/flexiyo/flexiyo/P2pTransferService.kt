package com.flexiyo.flexiyo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

// Foreground service keeping direct WebRTC file transfers alive when the screen turns off.
class P2pTransferService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                releaseWakeLock()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }

            ACTION_UPDATE -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "Direct file transfer"
                val message = intent.getStringExtra(EXTRA_MESSAGE) ?: "Transferring directly"
                val progress = intent.getIntExtra(EXTRA_PROGRESS, 0).coerceIn(0, 100)
                val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                manager.notify(
                    NOTIFICATION_ID,
                    buildNotification(title, message, progress, indeterminate = false),
                )
            }

            else -> {
                val title = intent?.getStringExtra(EXTRA_TITLE) ?: "Direct file transfer"
                val message = intent?.getStringExtra(EXTRA_MESSAGE) ?: "Connecting to peer"
                ensureChannel()
                acquireWakeLock()
                val notification = buildNotification(title, message, 0, indeterminate = true)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        releaseWakeLock()
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Direct P2P Transfers",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "Ongoing direct device to device file transfers"
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun buildNotification(
        title: String,
        message: String,
        progress: Int,
        indeterminate: Boolean,
    ): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = if (launchIntent != null) {
            PendingIntent.getActivity(
                this,
                0,
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        } else {
            null
        }
        val cancelIntent = Intent(this, P2pTransferService::class.java).apply {
            action = ACTION_STOP
        }
        val cancelPending = PendingIntent.getService(
            this,
            1,
            cancelIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(resolveNotificationIcon())
            .setContentTitle(title)
            .setContentText(message)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setProgress(100, progress, indeterminate)
            .setContentIntent(pendingIntent)
            .setPriority(NotificationCompat.PRIORITY_LOW)
        if (!indeterminate && progress < 100) {
            builder.addAction(0, "Cancel", cancelPending)
        }
        return builder.build()
    }

    private fun resolveNotificationIcon(): Int {
        val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val themeId = prefs.getString("flutter.flexiyo.app_theme_preset", "default")
        return when (themeId) {
            "mono" -> R.drawable.ic_notification_mono
            "pulse" -> R.drawable.ic_notification_pulse
            "phantom" -> R.drawable.ic_notification_phantom
            "pixel" -> R.drawable.ic_notification_pixel
            "bloom" -> R.drawable.ic_notification_bloom
            "calc" -> R.drawable.ic_notification_calc
            "weather" -> R.drawable.ic_notification_weather
            "journal" -> R.drawable.ic_notification_journal
            "terminal" -> R.drawable.ic_notification_terminal
            else -> R.drawable.ic_notification
        }
    }

    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "flexiyo:p2p_transfer_wakelock",
        ).apply {
            setReferenceCounted(false)
            acquire(30 * 60 * 1000L)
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
        const val CHANNEL_ID = "flexiyo_p2p_transfer"
        const val NOTIFICATION_ID = 42071
        const val ACTION_START = "com.flexiyo.flexiyo.p2p.START"
        const val ACTION_UPDATE = "com.flexiyo.flexiyo.p2p.UPDATE"
        const val ACTION_STOP = "com.flexiyo.flexiyo.p2p.STOP"
        const val EXTRA_TITLE = "title"
        const val EXTRA_MESSAGE = "message"
        const val EXTRA_PROGRESS = "progress"
    }
}
