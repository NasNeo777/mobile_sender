package com.ant.mobilecamera.ant_mobile_camera_sender

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // The camera formats are read through a channel of this app, because
        // flutter_webrtc does not expose them.
        flutterEngine.plugins.add(AntCameraFormatsPlugin())
        // The screen is kept awake while the phone is streaming.
        flutterEngine.plugins.add(AntKeepAwakePlugin())
        // Battery state is shown by the connected Windows receiver.
        flutterEngine.plugins.add(AntBatteryStatusPlugin())
        // flutter_webrtc does not issue a real Camera2 AF trigger/AE lock.
        flutterEngine.plugins.add(AntCameraFocusLockPlugin())
    }
}
