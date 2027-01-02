package com.flexiyo.flexiyo

import android.app.Activity
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallManager
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallManagerFactory
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallRequest
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallSessionStatus
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallUpdatedListener

// Installs and manages the dynamic AI pack via self hosted GloballyDynamic for sideload builds only.
class DistributionAiPackManager(
    private val activity: Activity,
    private val moduleName: String,
    private val onState: (status: String, progress: Double, errorCode: Int) -> Unit,
) {
    private val manager: GlobalSplitInstallManager? by lazy {
        try {
            GlobalSplitInstallManagerFactory.create(activity.applicationContext)
        } catch (_: Throwable) {
            null
        }
    }

    private var registered = false

    private val listener = GlobalSplitInstallUpdatedListener { state ->
        if (!state.moduleNames().contains(moduleName)) return@GlobalSplitInstallUpdatedListener
        val statusName = when (state.status()) {
            GlobalSplitInstallSessionStatus.PENDING -> "pending"
            GlobalSplitInstallSessionStatus.DOWNLOADING -> "downloading"
            GlobalSplitInstallSessionStatus.DOWNLOADED -> "downloaded"
            GlobalSplitInstallSessionStatus.INSTALLING -> "installing"
            GlobalSplitInstallSessionStatus.INSTALLED -> "installed"
            GlobalSplitInstallSessionStatus.FAILED -> "failed"
            GlobalSplitInstallSessionStatus.CANCELED -> "canceled"
            GlobalSplitInstallSessionStatus.REQUIRES_USER_CONFIRMATION -> "permission_required"
            else -> "unknown"
        }
        val total = state.totalBytesToDownload()
        val progress = if (total > 0L) {
            (state.bytesDownloaded().toDouble() / total.toDouble()).coerceIn(0.0, 1.0)
        } else {
            0.0
        }
        onState(statusName, progress, state.errorCode())
    }

    fun isAvailable(): Boolean = manager != null

    fun isInstalled(): Boolean {
        return try {
            manager?.installedModules?.contains(moduleName) == true
        } catch (_: Throwable) {
            false
        }
    }

    fun registerListener() {
        if (registered) return
        try {
            manager?.registerListener(listener)
            registered = true
        } catch (_: Throwable) {
        }
    }

    fun unregisterListener() {
        if (!registered) return
        try {
            manager?.unregisterListener(listener)
        } catch (_: Throwable) {
        }
        registered = false
    }

    fun startInstall(onSuccess: () -> Unit, onFailure: (String) -> Unit) {
        val mgr = manager
        if (mgr == null) {
            onFailure("Dynamic delivery manager unavailable")
            return
        }
        registerListener()
        val request = GlobalSplitInstallRequest.newBuilder()
            .addModule(moduleName)
            .build()
        mgr.startInstall(request)
            .addOnSuccessListener { onSuccess() }
            .addOnFailureListener { e -> onFailure(e.message ?: "Failed to start AI Pack install") }
    }

    fun deferredUninstall(onSuccess: () -> Unit, onFailure: (String) -> Unit) {
        val mgr = manager
        if (mgr == null) {
            onFailure("Dynamic delivery manager unavailable")
            return
        }
        mgr.deferredUninstall(listOf(moduleName))
            .addOnSuccessListener { onSuccess() }
            .addOnFailureListener { e -> onFailure(e.message ?: "Failed to uninstall AI Pack") }
    }
}
