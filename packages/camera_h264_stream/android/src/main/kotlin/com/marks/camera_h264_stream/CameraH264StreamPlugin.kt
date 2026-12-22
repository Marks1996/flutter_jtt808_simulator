package com.marks.camera_h264_stream

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.view.Surface
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Android Camera2 Surface -> MediaCodec AVC hardware H.264 Annex-B encoder plugin.
 * Emits raw Annex-B NAL units with SPS/PPS prepended before every IDR keyframe.
 */
class CameraH264StreamPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    ActivityAware,
    PluginRegistry.RequestPermissionsResultListener {

    companion object {
        private const val METHOD_CHANNEL = "com.marks.camera_h264_stream/methods"
        private const val EVENT_CHANNEL = "com.marks.camera_h264_stream/frames"
        private const val REQUEST_CAMERA_PERMISSION = 19101
    }

    private data class PendingRequest(
        val deviceId: String?,
        val payload: Map<String, String>?,
        val result: MethodChannel.Result,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private var applicationContext: Context? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var activity: Activity? = null
    private var eventSink: EventChannel.EventSink? = null

    private var bgThread: HandlerThread? = null
    private var bgHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var codec: MediaCodec? = null
    private var inputSurface: Surface? = null
    @Volatile private var spsPpsConfig: ByteArray? = null
    @Volatile private var activeDeviceId: String? = null
    @Volatile private var running = false

    private var useFront = false
    private var width = 640
    private var height = 360
    private var fps = 15
    private var bitrate = 500_000
    private var pendingRequest: PendingRequest? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        val methods = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL)
        val events = EventChannel(binding.binaryMessenger, EVENT_CHANNEL)
        methods.setMethodCallHandler(this)
        events.setStreamHandler(this)
        methodChannel = methods
        eventChannel = events
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        cancelPendingPermission("DETACHED", "Plugin detached from engine")
        stopInternal()
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        methodChannel = null
        eventChannel = null
        eventSink = null
        applicationContext = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        activity = binding.activity
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        stopInternal()
        detachActivity()
    }

    private fun detachActivity() {
        cancelPendingPermission("NO_ACTIVITY", "Activity detached")
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
        activity = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "listCameras" -> {
                result.success(discoverCameras().map { it.second })
            }
            "start" -> {
                width = (call.argument<Int>("width") ?: 640).coerceIn(160, 1920)
                height = (call.argument<Int>("height") ?: 360).coerceIn(120, 1080)
                fps = (call.argument<Int>("fps") ?: 15).coerceIn(5, 30)
                bitrate = (call.argument<Int>("bitrate") ?: 500_000).coerceIn(100_000, 4_000_000)
                call.argument<Boolean>("front")?.let { useFront = it }
                val deviceId = call.argument<String>("deviceId")
                ensurePermissionAndStart(deviceId = deviceId, switchPayload = null, result = result)
            }
            "stop" -> {
                cancelPendingPermission("CANCELLED", "Camera start cancelled by stop")
                stopInternal()
                result.success(null)
            }
            "switchCamera" -> {
                val cameras = discoverCameras()
                if (cameras.isEmpty()) {
                    result.error("CAMERA_UNAVAILABLE", "No camera available", null)
                    return
                }
                val currentIdx = cameras.indexOfFirst { it.first == activeDeviceId }
                val next = if (currentIdx >= 0) {
                    cameras[(currentIdx + 1) % cameras.size]
                } else {
                    cameras.first()
                }
                useFront = next.second["position"] == "front"
                if (running) {
                    ensurePermissionAndStart(
                        deviceId = next.first,
                        switchPayload = next.second,
                        result = result,
                    )
                } else {
                    activeDeviceId = next.first
                    result.success(next.second)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun discoverCameras(): List<Pair<String, Map<String, String>>> {
        val ctx = applicationContext ?: return emptyList()
        val manager = ctx.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        return try {
            manager.cameraIdList.map { id ->
                val facing = manager.getCameraCharacteristics(id)
                    .get(CameraCharacteristics.LENS_FACING)
                val (position, label) = when (facing) {
                    CameraCharacteristics.LENS_FACING_FRONT -> "front" to "Front Camera $id"
                    CameraCharacteristics.LENS_FACING_BACK -> "back" to "Back Camera $id"
                    CameraCharacteristics.LENS_FACING_EXTERNAL -> "external" to "External Camera $id"
                    else -> "unspecified" to "Camera $id"
                }
                id to mapOf(
                    "id" to id,
                    "name" to label,
                    "position" to position,
                )
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CAMERA_PERMISSION) return false
        val pending = pendingRequest ?: return true
        pendingRequest = null
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            startInternal(pending.deviceId, pending.payload, pending.result)
        } else {
            pending.result.error("PERMISSION_DENIED", "Camera permission denied", null)
        }
        return true
    }

    private fun cancelPendingPermission(code: String, message: String) {
        val stale = pendingRequest
        pendingRequest = null
        stale?.result?.error(code, message, null)
    }

    private fun ensurePermissionAndStart(
        deviceId: String?,
        switchPayload: Map<String, String>?,
        result: MethodChannel.Result,
    ) {
        val currentActivity = activity
        if (currentActivity == null) {
            result.error("NO_ACTIVITY", "No active Activity to open camera", null)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            currentActivity.checkSelfPermission(Manifest.permission.CAMERA) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            cancelPendingPermission("SUPERSEDED", "Replaced by a newer camera request")
            pendingRequest = PendingRequest(deviceId, switchPayload, result)
            currentActivity.requestPermissions(
                arrayOf(Manifest.permission.CAMERA),
                REQUEST_CAMERA_PERMISSION,
            )
            return
        }
        startInternal(deviceId, switchPayload, result)
    }

    @SuppressLint("MissingPermission")
    private fun startInternal(
        requestedDeviceId: String?,
        switchPayload: Map<String, String>?,
        result: MethodChannel.Result,
    ) {
        stopInternal()
        val replied = AtomicBoolean(false)
        fun replySuccess() {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post { result.success(switchPayload) }
            }
        }
        fun replyError(code: String, message: String?) {
            if (replied.compareAndSet(false, true)) {
                mainHandler.post { result.error(code, message, null) }
            }
        }

        val ctx = applicationContext
        if (ctx == null) {
            replyError("NO_CONTEXT", "Plugin not attached")
            return
        }

        try {
            val manager = ctx.getSystemService(Context.CAMERA_SERVICE) as CameraManager
            val cameras = discoverCameras()
            val targetFacing = if (useFront) "front" else "back"
            val cameraId = requestedDeviceId?.takeIf { id -> cameras.any { it.first == id } }
                ?: cameras.firstOrNull { it.second["position"] == targetFacing }?.first
                ?: cameras.firstOrNull()?.first
                ?: throw IllegalStateException("No camera available on device")

            val thread = HandlerThread("CameraH264StreamEncoder").apply { start() }
            bgThread = thread
            val handler = Handler(thread.looper)
            bgHandler = handler

            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            }
            val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            encoder.setCallback(
                object : MediaCodec.Callback() {
                    override fun onInputBufferAvailable(mc: MediaCodec, index: Int) {}

                    override fun onOutputBufferAvailable(
                        mc: MediaCodec,
                        index: Int,
                        info: MediaCodec.BufferInfo,
                    ) {
                        if (!running) return
                        try {
                            val buffer = mc.getOutputBuffer(index) ?: return
                            if (info.size > 0) {
                                buffer.position(info.offset)
                                buffer.limit(info.offset + info.size)
                                val chunk = ByteArray(info.size)
                                buffer.get(chunk)
                                val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                                val isKey = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                                if (isConfig) {
                                    spsPpsConfig = chunk
                                } else {
                                    val config = spsPpsConfig
                                    val outBytes = if (isKey && config != null) {
                                        ByteArrayOutputStream(config.size + chunk.size).apply {
                                            write(config)
                                            write(chunk)
                                        }.toByteArray()
                                    } else {
                                        chunk
                                    }
                                    val emittedId = activeDeviceId ?: cameraId
                                    mainHandler.post {
                                        eventSink?.success(
                                            mapOf(
                                                "bytes" to outBytes,
                                                "isKeyFrame" to isKey,
                                                "deviceId" to emittedId,
                                            ),
                                        )
                                    }
                                }
                            }
                        } finally {
                            try {
                                mc.releaseOutputBuffer(index, false)
                            } catch (_: Exception) {
                            }
                        }
                    }

                    override fun onError(mc: MediaCodec, e: MediaCodec.CodecException) {
                        stopInternal()
                    }

                    override fun onOutputFormatChanged(mc: MediaCodec, format: MediaFormat) {}
                },
                handler,
            )
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            val surface = encoder.createInputSurface()
            encoder.start()
            codec = encoder
            inputSurface = surface
            activeDeviceId = cameraId
            running = true

            manager.openCamera(
                cameraId,
                object : CameraDevice.StateCallback() {
                    override fun onOpened(camera: CameraDevice) {
                        if (!running) {
                            camera.close()
                            replyError("CANCELLED", "Camera stopped before opening")
                            return
                        }
                        cameraDevice = camera
                        val reqBuilder = camera.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                            addTarget(surface)
                        }
                        @Suppress("DEPRECATION")
                        camera.createCaptureSession(
                            listOf(surface),
                            object : CameraCaptureSession.StateCallback() {
                                override fun onConfigured(session: CameraCaptureSession) {
                                    if (!running) {
                                        session.close()
                                        replyError("CANCELLED", "Camera stopped before configuring")
                                        return
                                    }
                                    captureSession = session
                                    try {
                                        session.setRepeatingRequest(reqBuilder.build(), null, handler)
                                        replySuccess()
                                    } catch (e: Exception) {
                                        stopInternal()
                                        replyError("CAMERA_SESSION", e.message)
                                    }
                                }

                                override fun onConfigureFailed(session: CameraCaptureSession) {
                                    stopInternal()
                                    replyError("CAMERA_CONFIG", "Failed to configure camera session")
                                }
                            },
                            handler,
                        )
                    }

                    override fun onDisconnected(camera: CameraDevice) {
                        stopInternal()
                        replyError("CAMERA_DISCONNECTED", "Camera disconnected")
                    }

                    override fun onError(camera: CameraDevice, error: Int) {
                        stopInternal()
                        replyError("CAMERA_OPEN", "Camera error code: $error")
                    }
                },
                handler,
            )
        } catch (e: Exception) {
            stopInternal()
            replyError("ENCODER_INIT", e.message)
        }
    }

    private fun stopInternal() {
        running = false
        try {
            captureSession?.close()
        } catch (_: Exception) {
        }
        captureSession = null
        try {
            cameraDevice?.close()
        } catch (_: Exception) {
        }
        cameraDevice = null
        try {
            codec?.stop()
            codec?.release()
        } catch (_: Exception) {
        }
        codec = null
        try {
            inputSurface?.release()
        } catch (_: Exception) {
        }
        inputSurface = null
        spsPpsConfig = null
        bgThread?.quitSafely()
        bgThread = null
        bgHandler = null
    }
}
