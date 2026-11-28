package com.ant.mobilecamera.ant_mobile_camera_sender

import android.app.Activity
import android.view.WindowManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the screen awake while the phone is streaming.
 *
 * The screen timeout would pause the camera capture and break the stream, so
 * the window is told to stay on while the stream runs. The flag is set on
 * the window of the activity, so it is dropped as soon as the activity goes
 * away.
 *
 * The activity is reached through ActivityAware, because the engine binding
 * only carries the application context.
 */
class AntKeepAwakePlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {

    private companion object {
        const val CHANNEL = "com.ant.mobilecamera/ant_keep_awake"
    }

    private var channel: MethodChannel? = null
    private var activity: Activity? = null

    /// What the app asked for last. The flag lives on the window of the
    /// activity, so it is applied again when the activity is recreated.
    private var keepAwake = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler(this@AntKeepAwakePlugin)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        activity = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        applyFlag()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
        applyFlag()
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setKeepAwake" -> {
                keepAwake = call.arguments as? Boolean ?: false
                applyFlag()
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
    private fun applyFlag() {
        val activity = this.activity ?: return
        activity.runOnUiThread {
            if (keepAwake) {
                activity.window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            } else {
                activity.window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }
}
