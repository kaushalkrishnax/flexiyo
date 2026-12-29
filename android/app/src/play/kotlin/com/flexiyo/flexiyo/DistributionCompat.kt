package com.flexiyo.flexiyo

import android.app.Activity
import android.content.Context
import com.google.android.play.core.splitcompat.SplitCompat

// Wraps Play Core SplitCompat installation for the play distribution flavor.
object DistributionCompat {
    fun installApp(context: Context) {
        try {
            SplitCompat.install(context)
        } catch (_: Throwable) {
        }
    }

    fun installActivity(activity: Activity) {
        try {
            SplitCompat.installActivity(activity)
        } catch (_: Throwable) {
        }
    }
}
