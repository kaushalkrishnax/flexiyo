package com.flexiyo.flexiyo

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

// Handles Decline, End, and Mute toggle actions from native call notifications.
class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val callId = intent.getStringExtra(CallService.EXTRA_CALL_ID).orEmpty()
        val chatId = intent.getStringExtra(CallService.EXTRA_CHAT_ID).orEmpty()
        val callType = intent.getStringExtra(CallService.EXTRA_CALL_TYPE) ?: "voice"
        val callerUsername = intent.getStringExtra(CallService.EXTRA_CALLER_USERNAME).orEmpty()
        val callerDisplayName = intent.getStringExtra(CallService.EXTRA_CALLER_DISPLAY_NAME).orEmpty()
        val callerAvatarUrl = intent.getStringExtra(CallService.EXTRA_CALLER_AVATAR_URL).orEmpty()

        val mappedAction = when (action) {
            ACTION_DECLINE -> "decline"
            ACTION_END -> "end"
            ACTION_TOGGLE_MUTE -> "toggle_mute"
            ACTION_TOGGLE_SPEAKER -> "toggle_speaker"
            else -> return
        }

        if (mappedAction != "toggle_mute" && mappedAction != "toggle_speaker") {
            val stopIntent = Intent(context, CallService::class.java).apply {
                this.action = CallService.ACTION_DISMISS
            }
            context.startService(stopIntent)
        }

        val payload = mapOf(
            "action" to mappedAction,
            "callId" to callId,
            "chatId" to chatId,
            "callType" to callType,
            "callerUsername" to callerUsername,
            "callerDisplayName" to callerDisplayName,
            "callerAvatarUrl" to callerAvatarUrl,
        )
        MainActivity.dispatchCallAction(payload)
    }

    companion object {
        const val ACTION_DECLINE = "com.flexiyo.flexiyo.calls.ACTION_DECLINE"
        const val ACTION_END = "com.flexiyo.flexiyo.calls.ACTION_END"
        const val ACTION_TOGGLE_MUTE = "com.flexiyo.flexiyo.calls.ACTION_TOGGLE_MUTE"
        const val ACTION_TOGGLE_SPEAKER = "com.flexiyo.flexiyo.calls.ACTION_TOGGLE_SPEAKER"
    }
}
