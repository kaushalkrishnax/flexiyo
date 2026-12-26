package com.flexiyo.flexiyo

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import com.jeppeman.globallydynamic.globalsplitcompat.GlobalSplitCompat
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallManager
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallManagerFactory
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallRequest
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallSessionStatus
import com.jeppeman.globallydynamic.globalsplitinstall.GlobalSplitInstallUpdatedListener
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class AiPackBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    companion object {
        const val METHOD_CHANNEL = "dev.kkrx.flexiyo/ai_pack"
        const val EVENT_CHANNEL = "dev.kkrx.flexiyo/ai_pack/events"
        private const val MODULE_NAME = "ai_pack"
        private const val ENGINE_CLASS = "com.flexiyo.flexiyo.aipack.AiPackEngine"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private var eventSink: EventChannel.EventSink? = null
    private var engineInstance: Any? = null
    private var listenerRegistered = false

    private val manager: GlobalSplitInstallManager? by lazy {
        try {
            GlobalSplitInstallManagerFactory.create(activity.applicationContext)
        } catch (_: Throwable) {
            null
        }
    }

    private val installListener = GlobalSplitInstallUpdatedListener { state ->
        if (!state.moduleNames().contains(MODULE_NAME)) return@GlobalSplitInstallUpdatedListener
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
        emitEvent(
            mapOf(
                "status" to statusName,
                "progress" to progress,
                "errorCode" to state.errorCode(),
            ),
        )
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun detach() {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        unregisterListener()
        executor.shutdown()
    }

    private fun registerListener() {
        if (listenerRegistered) return
        try {
            manager?.registerListener(installListener)
            listenerRegistered = true
        } catch (_: Throwable) {}
    }

    private fun unregisterListener() {
        if (!listenerRegistered) return
        try {
            manager?.unregisterListener(installListener)
        } catch (_: Throwable) {}
        listenerRegistered = false
    }

    private fun emitEvent(payload: Map<String, Any>) {
        mainHandler.post { eventSink?.success(payload) }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        registerListener()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun isModuleInstalled(): Boolean {
        val installed = try {
            manager?.installedModules?.contains(MODULE_NAME) == true
        } catch (_: Throwable) {
            false
        }
        if (installed) return true
        return try {
            Class.forName(ENGINE_CLASS)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun getOrCreateEngine(): Any {
        engineInstance?.let { return it }
        try {
            GlobalSplitCompat.installActivity(activity)
        } catch (_: Throwable) {}
        val cls = Class.forName(ENGINE_CLASS)
        val instance = cls.getDeclaredConstructor().newInstance()
        engineInstance = instance
        return instance
    }

    private fun splitContext(): Context {
        return try {
            activity.createPackageContext(activity.packageName, 0)
        } catch (_: Throwable) {
            activity
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isInstalled" -> result.success(isModuleInstalled())

            "install" -> {
                if (isModuleInstalled()) {
                    emitEvent(mapOf("status" to "installed", "progress" to 1.0))
                    result.success(true)
                    return
                }
                val mgr = manager
                if (mgr == null) {
                    result.error("UNAVAILABLE", "Dynamic delivery manager unavailable", null)
                    return
                }
                registerListener()
                val req = GlobalSplitInstallRequest.newBuilder()
                    .addModule(MODULE_NAME)
                    .build()
                mgr.startInstall(req)
                    .addOnSuccessListener { result.success(true) }
                    .addOnFailureListener { e ->
                        result.error("INSTALL_FAILED", e.message ?: "Failed to start AI Pack install", null)
                    }
            }

            "uninstall" -> {
                val mgr = manager
                if (mgr == null) {
                    result.error("UNAVAILABLE", "Dynamic delivery manager unavailable", null)
                    return
                }
                disposeEngine()
                try {
                    val cacheDir = File(activity.noBackupFilesDir, "ai_pack")
                    if (cacheDir.exists()) cacheDir.deleteRecursively()
                } catch (_: Throwable) {}
                mgr.deferredUninstall(listOf(MODULE_NAME))
                    .addOnSuccessListener { result.success(true) }
                    .addOnFailureListener { e ->
                        result.error("UNINSTALL_FAILED", e.message ?: "Failed to uninstall AI Pack", null)
                    }
            }

            "encodeImage" -> {
                if (!isModuleInstalled()) {
                    result.error("NOT_INSTALLED", "AI Pack is not installed", null)
                    return
                }
                val rawBytes = call.argument<ByteArray>("bytes")
                if (rawBytes == null || rawBytes.isEmpty()) {
                    result.error("INVALID_ARGS", "bytes argument is required", null)
                    return
                }
                executor.execute {
                    try {
                        val engine = getOrCreateEngine()
                        val method = engine.javaClass.getMethod(
                            "encodeImage",
                            Context::class.java,
                            ByteArray::class.java,
                        )
                        val response = method.invoke(engine, splitContext(), rawBytes)
                        mainHandler.post { result.success(response) }
                    } catch (t: Throwable) {
                        val cause = t.cause ?: t
                        mainHandler.post {
                            result.error("ENCODE_FAILED", cause.message ?: "Encode failed", null)
                        }
                    }
                }
            }

            "decodePrompts" -> {
                if (!isModuleInstalled()) {
                    result.error("NOT_INSTALLED", "AI Pack is not installed", null)
                    return
                }
                val coords = call.argument<FloatArray>("coords")
                val labels = call.argument<FloatArray>("labels")
                val numPoints = call.argument<Int>("numPoints") ?: 0
                val prevLogits = call.argument<FloatArray>("previousLowResLogits")
                if (coords == null || labels == null || numPoints <= 0) {
                    result.error("INVALID_ARGS", "coords, labels, and numPoints are required", null)
                    return
                }
                executor.execute {
                    try {
                        val engine = getOrCreateEngine()
                        val method = engine.javaClass.getMethod(
                            "decodePrompts",
                            Context::class.java,
                            FloatArray::class.java,
                            FloatArray::class.java,
                            Int::class.javaPrimitiveType,
                            FloatArray::class.java,
                        )
                        val response = method.invoke(
                            engine,
                            splitContext(),
                            coords,
                            labels,
                            numPoints,
                            prevLogits,
                        )
                        mainHandler.post { result.success(response) }
                    } catch (t: Throwable) {
                        val cause = t.cause ?: t
                        mainHandler.post {
                            result.error("DECODE_FAILED", cause.message ?: "Decode failed", null)
                        }
                    }
                }
            }

            "dispose" -> {
                disposeEngine()
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    private fun disposeEngine() {
        val instance = engineInstance ?: return
        engineInstance = null
        try {
            instance.javaClass.getMethod("dispose").invoke(instance)
        } catch (_: Throwable) {}
    }
}
