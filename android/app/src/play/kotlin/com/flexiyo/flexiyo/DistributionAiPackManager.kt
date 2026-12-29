package com.flexiyo.flexiyo

import android.content.Context
import com.google.android.play.core.splitinstall.SplitInstallManager
import com.google.android.play.core.splitinstall.SplitInstallManagerFactory
import com.google.android.play.core.splitinstall.SplitInstallRequest
import com.google.android.play.core.splitinstall.SplitInstallStateUpdatedListener
import com.google.android.play.core.splitinstall.model.SplitInstallSessionStatus

// Installs and manages the dynamic AI pack strictly through Google Play Feature Delivery.
class DistributionAiPackManager(
    context: Context,
    private val moduleName: String,
    private val onState: (status: String, progress: Double, errorCode: Int) -> Unit,
) {
    private val manager: SplitInstallManager? by lazy {
        try {
            SplitInstallManagerFactory.create(context.applicationContext)
        } catch (_: Throwable) {
            null
        }
    }

    private var registered = false

    private val listener = SplitInstallStateUpdatedListener { state ->
        if (!state.moduleNames().contains(moduleName)) return@SplitInstallStateUpdatedListener
        val statusName = when (state.status()) {
            SplitInstallSessionStatus.PENDING -> "pending"
            SplitInstallSessionStatus.DOWNLOADING -> "downloading"
            SplitInstallSessionStatus.DOWNLOADED -> "downloaded"
            SplitInstallSessionStatus.INSTALLING -> "installing"
            SplitInstallSessionStatus.INSTALLED -> "installed"
            SplitInstallSessionStatus.FAILED -> "failed"
            SplitInstallSessionStatus.CANCELED -> "canceled"
            SplitInstallSessionStatus.REQUIRES_USER_CONFIRMATION -> "permission_required"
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
            onFailure("Google Play Feature Delivery unavailable")
            return
        }
        registerListener()
        val request = SplitInstallRequest.newBuilder()
            .addModule(moduleName)
            .build()
        mgr.startInstall(request)
            .addOnSuccessListener { onSuccess() }
            .addOnFailureListener { e -> onFailure(e.message ?: "Failed to start AI Pack install") }
    }

    fun deferredUninstall(onSuccess: () -> Unit, onFailure: (String) -> Unit) {
        val mgr = manager
        if (mgr == null) {
            onFailure("Google Play Feature Delivery unavailable")
            return
        }
        mgr.deferredUninstall(listOf(moduleName))
            .addOnSuccessListener { onSuccess() }
            .addOnFailureListener { e -> onFailure(e.message ?: "Failed to uninstall AI Pack") }
    }
}
