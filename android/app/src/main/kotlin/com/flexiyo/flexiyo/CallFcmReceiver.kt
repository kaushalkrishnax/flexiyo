package com.flexiyo.flexiyo

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build

// Intercepts high priority FCM call data pushes directly in native Android so CallService starts even when killed.
class CallFcmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val extras = intent.extras ?: return
        val type = extras.getString("type") ?: return
        val callId = extras.getString("callId").orEmpty()
        val chatId = extras.getString("chatId").orEmpty()
        val callType = extras.getString("callType") ?: "voice"
        val callerUsername = extras.getString("callerUsername") ?: "Someone"
        val callerDisplayName = extras.getString("callerDisplayName") ?: callerUsername
        val callerAvatarUrl = extras.getString("callerAvatarUrl").orEmpty()

        when (type) {
            "call_invite" -> {
                if (callId.isEmpty() || chatId.isEmpty()) return
                val serviceIntent = Intent(context, CallService::class.java).apply {
                    action = CallService.ACTION_INCOMING
                    putExtra(CallService.EXTRA_CALL_ID, callId)
                    putExtra(CallService.EXTRA_CHAT_ID, chatId)
                    putExtra(CallService.EXTRA_CALL_TYPE, callType)
                    putExtra(CallService.EXTRA_CALLER_USERNAME, callerUsername)
                    putExtra(CallService.EXTRA_CALLER_DISPLAY_NAME, callerDisplayName)
                    putExtra(CallService.EXTRA_CALLER_AVATAR_URL, callerAvatarUrl)
                }
                startCallService(context, serviceIntent)
            }

            "call_cancel" -> {
                if (callId.isEmpty() || chatId.isEmpty()) return
                val serviceIntent = Intent(context, CallService::class.java).apply {
                    action = CallService.ACTION_MISSED
                    putExtra(CallService.EXTRA_CALL_ID, callId)
                    putExtra(CallService.EXTRA_CHAT_ID, chatId)
                    putExtra(CallService.EXTRA_CALL_TYPE, callType)
                    putExtra(CallService.EXTRA_CALLER_USERNAME, callerUsername)
                    putExtra(CallService.EXTRA_CALLER_DISPLAY_NAME, callerDisplayName)
                    putExtra(CallService.EXTRA_CALLER_AVATAR_URL, callerAvatarUrl)
                }
                startCallService(context, serviceIntent)
            }

            "call_decline", "call_end", "call_answer" -> {
                val serviceIntent = Intent(context, CallService::class.java).apply {
                    action = CallService.ACTION_DISMISS
                }
                try {
                    context.startService(serviceIntent)
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun startCallService(context: Context, intent: Intent) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        } catch (_: Exception) {
        }
    }
}
