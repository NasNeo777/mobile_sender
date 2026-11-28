package com.ant.mobilecamera.ant_mobile_camera_sender

import android.app.Activity
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the screen awake while the phone is streaming.
 *
 * The screen timeout would pause the camera capture and break the stream, so
 * the window is told to stay on while the stream runs. The flag is set on
 * the window of the activity, so it is dropped as soon as the activity goes
 * away.
 */
class AntKeepAwakePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private companion object {
        const val CHANNEL = "com.ant.mobilecamera/ant_keep_awake"
    }

    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        activity = binding.activity
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@AntKeepAwakePlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setKeepAwake" -> {
                val enabled = call.arguments as? Boolean ?: false
                setKeepAwake(enabled)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Turns the always-on screen on or off.
     *
     * The flag lives on the window, so it only lasts as long as the activity
     * that is on screen.
     */
    private fun setKeepAwake(enabled: Boolean) {
        val activity = this.activity ?: return
        activity.runOnUiThread {
            if (enabled) {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }
}
