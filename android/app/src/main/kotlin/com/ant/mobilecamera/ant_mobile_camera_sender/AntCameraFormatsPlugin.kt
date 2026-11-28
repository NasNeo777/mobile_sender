package com.ant.mobilecamera.ant_mobile_camera_sender

import android.content.Context
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.max
import kotlin.math.min

/**
 * Exposes the resolutions the camera of this device actually supports.
 *
 * flutter_webrtc does not expose the capture formats, so the app asks the
 * platform directly. The sizes come from the camera characteristics, which is
 * the only way to know which sizes can really be captured on this phone.
 */
class AntCameraFormatsPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private companion object {
        const val CHANNEL = "com.ant.mobilecamera/ant_camera_formats"
    }

    private var channel: MethodChannel? = null
    private lateinit var context: Context

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@AntCameraFormatsPlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "supportedResolutions" -> result.success(supportedResolutions())
            else -> result.notImplemented()
        }
    }

    /**
     * The sizes the device cameras support, largest first.
     *
     * The sensor frame is always landscape, so a size is only reported once
     * and the app turns it into the screen direction it needs.
     */
    private fun supportedResolutions(): List<Map<String, Any>> {
        val manager = context.getSystemService(CameraManager::class.java) ?: return emptyList()
        val seen = HashSet<Int>()
        val entries = ArrayList<Pair<Int, Int>>()

        try {
            for (id in manager.cameraIdList) {
                val characteristics = manager.getCameraCharacteristics(id)
                if (characteristics.get(CameraCharacteristics.LENS_FACING) !=
                    CameraCharacteristics.LENS_FACING_BACK
                ) {
                    continue
                }

                val sizes = characteristics
                    .get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP)
                    ?.getOutputSizes(ImageFormat.YUV_420_888)
                    ?: continue

                for (size in sizes) {
                    val width = max(size.width, size.height)
                    val height = min(size.width, size.height)
                    if (width <= 0 || height <= 0) continue

                    val key = width * 10000 + height
                    if (!seen.add(key)) continue
                    entries.add(width to height)
                }
            }
        } catch (_: Exception) {
            // A camera that cannot be queried is skipped. The list is a best
            // effort, the app still works with the fixed presets.
        }

        entries.sortWith(
            compareByDescending<Pair<Int, Int>> { it.first }.thenByDescending { it.second }
        )

        return entries.map { mapOf("width" to it.first, "height" to it.second) }
    }
}
