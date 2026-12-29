package com.flexiyo.flexiyo

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

// Bridges dynamic AI pack installation and inference to Flutter via flavor specific manager.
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

    private val distributionManager = DistributionAiPackManager(
        context = activity.applicationContext,
        moduleName = MODULE_NAME,
    ) { statusName, progress, errorCode ->
        emitEvent(
            mapOf(
                "status" to statusName,
                "progress" to progress,
                "errorCode" to errorCode,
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
        distributionManager.unregisterListener()
        executor.shutdown()
    }

    private fun emitEvent(payload: Map<String, Any>) {
        mainHandler.post { eventSink?.success(payload) }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        distributionManager.registerListener()
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun resolveEngineClass(): Class<*>? {
        val loaders = listOfNotNull(
            AiPackBridge::class.java.classLoader,
            activity.classLoader,
            splitContext().classLoader,
        )
        for (loader in loaders) {
            try {
                return Class.forName(ENGINE_CLASS, true, loader)
            } catch (_: Throwable) {
            }
        }
        return try {
            Class.forName(ENGINE_CLASS)
        } catch (_: Throwable) {
            null
        }
    }

    private fun isModuleInstalled(): Boolean {
        if (resolveEngineClass() != null) return true
        val installed = distributionManager.isInstalled()
        if (installed) {
            try {
                DistributionCompat.installApp(activity.applicationContext)
                DistributionCompat.installActivity(activity)
            } catch (_: Throwable) {
            }
            if (resolveEngineClass() != null) return true
        }
        return installed
    }

    private fun getOrCreateEngine(): Any {
        engineInstance?.let { return it }
        DistributionCompat.installApp(activity.applicationContext)
        DistributionCompat.installActivity(activity)
        val cls = resolveEngineClass()
            ?: throw ClassNotFoundException("AI Pack engine unavailable. Reinstall AI Pack from Settings.")
        val instance = cls.getDeclaredConstructor().newInstance()
        engineInstance = instance
        return instance
    }

    private fun splitContext(): Context {
        return try {
            val ctx = activity.createPackageContext(activity.packageName, 0)
            DistributionCompat.installApp(ctx)
            ctx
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
                if (!distributionManager.isAvailable()) {
                    result.error("UNAVAILABLE", "Dynamic delivery manager unavailable", null)
                    return
                }
                distributionManager.startInstall(
                    onSuccess = { result.success(true) },
                    onFailure = { message -> result.error("INSTALL_FAILED", message, null) },
                )
            }

            "uninstall" -> {
                if (!distributionManager.isAvailable()) {
                    result.error("UNAVAILABLE", "Dynamic delivery manager unavailable", null)
                    return
                }
                disposeEngine()
                try {
                    val cacheDir = File(activity.noBackupFilesDir, "ai_pack")
                    if (cacheDir.exists()) cacheDir.deleteRecursively()
                } catch (_: Throwable) {
                }
                distributionManager.deferredUninstall(
                    onSuccess = { result.success(true) },
                    onFailure = { message -> result.error("UNINSTALL_FAILED", message, null) },
                )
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
        } catch (_: Throwable) {
        }
    }
}
