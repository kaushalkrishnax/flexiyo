package com.flexiyo.flexiyo

import android.app.Activity
import android.content.Context
import com.jeppeman.globallydynamic.globalsplitcompat.GlobalSplitCompat

// Wraps GloballyDynamic split compat for the sideload distribution flavor.
object DistributionCompat {
    fun installApp(context: Context) {
        try {
            GlobalSplitCompat.install(context)
        } catch (_: Throwable) {
        }
    }

    fun installActivity(activity: Activity) {
        try {
            GlobalSplitCompat.installActivity(activity)
        } catch (_: Throwable) {
        }
    }
}
