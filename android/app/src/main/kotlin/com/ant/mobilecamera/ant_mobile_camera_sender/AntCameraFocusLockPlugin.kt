package com.ant.mobilecamera.ant_mobile_camera_sender

import android.graphics.Rect
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CaptureResult
import android.hardware.camera2.CaptureRequest
import android.hardware.camera2.TotalCaptureResult
import android.hardware.camera2.params.MeteringRectangle
import android.os.Handler
import android.os.Looper
import android.view.Surface
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.GetUserMediaImpl
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.reflect.Field
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Supplies the Camera2 focus/exposure lock that flutter_webrtc 1.7.0 does not
 * implement correctly on Android. The upstream "locked" mode changes AF mode
 * without sending AF_TRIGGER_START, while its exposure-mode method is empty.
 */
class AntCameraFocusLockPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "ant.camera.focus_lock")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "refocusAndLock") {
            result.notImplemented()
            return
        }
        val trackId = call.argument<String>("trackId")
        if (trackId.isNullOrBlank()) {
            result.error("focus.invalid_track", "缺少视频轨道 ID。", null)
            return
        }
        try {
            refocusAndLock(trackId, result)
        } catch (error: Throwable) {
            result.error("focus.lock_failed", error.message ?: error.javaClass.simpleName, null)
        }
    }

    private fun refocusAndLock(trackId: String, result: MethodChannel.Result) {
        val webRtcPlugin = FlutterWebRTCPlugin.sharedSingleton
            ?: error("flutter_webrtc 尚未初始化。")
        val methodHandler = readField(webRtcPlugin, "methodCallHandler")
        val userMedia = readField(methodHandler, "getUserMediaImpl") as GetUserMediaImpl
        val info = userMedia.getCapturerInfo(trackId)
            ?: error("找不到当前摄像头轨道。")
        // flutter_webrtc's WebRTC classes are internal to its Android module,
        // so access the capturer reflectively instead of adding a second,
        // potentially conflicting org.webrtc dependency to the app.
        val capturer = readField(info, "capturer")
        if (!hasClassName(capturer, "org.webrtc.Camera2Capturer")) {
            error("当前设备未使用 Camera2，无法可靠锁定对焦。")
        }

        val sessionObject = readField(capturer, "currentSession")
        val captureSession = readField(sessionObject, "captureSession") as CameraCaptureSession
        val cameraDevice = readField(sessionObject, "cameraDevice") as CameraDevice
        val surface = readField(sessionObject, "surface") as Surface
        val cameraHandler = readField(sessionObject, "cameraThreadHandler") as Handler
        val cameraManager = readField(capturer, "cameraManager") as android.hardware.camera2.CameraManager
        val characteristics = cameraManager.getCameraCharacteristics(cameraDevice.id)

        val afModes = characteristics.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
            ?: intArrayOf()
        if (!afModes.contains(CaptureRequest.CONTROL_AF_MODE_AUTO)) {
            error("当前镜头不支持单次自动对焦锁定。")
        }
        val aeLockSupported =
            characteristics.get(CameraCharacteristics.CONTROL_AE_LOCK_AVAILABLE) == true
        val torchOn = runCatching {
            val cameraUtils = readField(methodHandler, "cameraUtils")
            readField(cameraUtils, "isTorchOn") as Boolean
        }.getOrDefault(false)

        cameraHandler.post {
            try {
                runFocusSequence(
                    cameraDevice,
                    captureSession,
                    surface,
                    cameraHandler,
                    characteristics,
                    aeLockSupported,
                    torchOn,
                    result,
                )
            } catch (error: Throwable) {
                postError(result, error)
            }
        }
    }

    private fun runFocusSequence(
        cameraDevice: CameraDevice,
        captureSession: CameraCaptureSession,
        surface: Surface,
        cameraHandler: Handler,
        characteristics: CameraCharacteristics,
        aeLockSupported: Boolean,
        torchOn: Boolean,
        result: MethodChannel.Result,
    ) {
        val completed = AtomicBoolean(false)
        var latestAfState: Int? = null
        val regions = centerMeteringRegion(characteristics)

        fun builder(): CaptureRequest.Builder =
            cameraDevice.createCaptureRequest(CameraDevice.TEMPLATE_RECORD).apply {
                addTarget(surface)
                set(CaptureRequest.CONTROL_MODE, CaptureRequest.CONTROL_MODE_AUTO)
                set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_AUTO)
                set(CaptureRequest.CONTROL_AE_MODE, CaptureRequest.CONTROL_AE_MODE_ON)
                set(CaptureRequest.CONTROL_AE_LOCK, false)
                set(
                    CaptureRequest.FLASH_MODE,
                    if (torchOn) CaptureRequest.FLASH_MODE_TORCH else CaptureRequest.FLASH_MODE_OFF,
                )
                if (regions != null) {
                    if ((characteristics.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AF) ?: 0) > 0)
                        set(CaptureRequest.CONTROL_AF_REGIONS, arrayOf(regions))
                    if ((characteristics.get(CameraCharacteristics.CONTROL_MAX_REGIONS_AE) ?: 0) > 0)
                        set(CaptureRequest.CONTROL_AE_REGIONS, arrayOf(regions))
                }
            }

        fun finish(timedOut: Boolean) {
            if (!completed.compareAndSet(false, true)) return
            try {
                val lockedRequest = builder().apply {
                    set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
                    if (aeLockSupported) set(CaptureRequest.CONTROL_AE_LOCK, true)
                }
                captureSession.setRepeatingRequest(lockedRequest.build(), null, cameraHandler)
                val afLocked = latestAfState == CaptureRequest.CONTROL_AF_STATE_FOCUSED_LOCKED ||
                    latestAfState == CaptureRequest.CONTROL_AF_STATE_NOT_FOCUSED_LOCKED
                postSuccess(
                    result,
                    mapOf(
                        "focusLocked" to afLocked,
                        "exposureLocked" to aeLockSupported,
                        "timedOut" to timedOut,
                        "afState" to latestAfState,
                    ),
                )
            } catch (error: Throwable) {
                postError(result, error)
            }
        }

        val callback = object : CameraCaptureSession.CaptureCallback() {
            override fun onCaptureCompleted(
                session: CameraCaptureSession,
                request: CaptureRequest,
                captureResult: TotalCaptureResult,
            ) {
                latestAfState = captureResult.get(CaptureResult.CONTROL_AF_STATE)
                if (latestAfState == CaptureRequest.CONTROL_AF_STATE_FOCUSED_LOCKED ||
                    latestAfState == CaptureRequest.CONTROL_AF_STATE_NOT_FOCUSED_LOCKED
                ) {
                    finish(false)
                }
            }
        }

        // Keep AF in single-shot mode, then issue one explicit trigger. The
        // repeating callback observes convergence and replaces itself with a
        // trigger-idle request that holds the lens at the attained position.
        val idleRequest = builder().apply {
            set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_IDLE)
        }
        captureSession.setRepeatingRequest(idleRequest.build(), callback, cameraHandler)
        val triggerRequest = builder().apply {
            set(CaptureRequest.CONTROL_AF_TRIGGER, CaptureRequest.CONTROL_AF_TRIGGER_START)
        }
        captureSession.capture(triggerRequest.build(), callback, cameraHandler)
        cameraHandler.postDelayed({ finish(true) }, 3500)
    }

    private fun centerMeteringRegion(characteristics: CameraCharacteristics): MeteringRectangle? {
        val active = characteristics.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
            ?: return null
        val width = (active.width() / 5).coerceAtLeast(1)
        val height = (active.height() / 5).coerceAtLeast(1)
        val left = active.centerX() - width / 2
        val top = active.centerY() - height / 2
        return MeteringRectangle(Rect(left, top, left + width, top + height), MeteringRectangle.METERING_WEIGHT_MAX)
    }

    private fun readField(instance: Any, name: String): Any {
        var type: Class<*>? = instance.javaClass
        while (type != null) {
            try {
                val field: Field = type.getDeclaredField(name)
                field.isAccessible = true
                return field.get(instance) ?: error("字段 $name 为空。")
            } catch (_: NoSuchFieldException) {
                type = type.superclass
            }
        }
        error("找不到字段 $name。")
    }

    private fun hasClassName(instance: Any, expectedName: String): Boolean {
        var type: Class<*>? = instance.javaClass
        while (type != null) {
            if (type.name == expectedName) return true
            type = type.superclass
        }
        return false
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, error: Throwable) {
        mainHandler.post {
            result.error("focus.lock_failed", error.message ?: error.javaClass.simpleName, null)
        }
    }
}
