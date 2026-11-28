import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Keeps the screen awake while the phone is streaming.
///
/// The screen timeout would pause the camera capture and break the stream,
/// so the platform is told to keep the screen on while the stream runs. The
/// platform answers through a channel the app owns, because flutter_webrtc
/// does not expose the idle timer.
class KeepAwakeService {
  static const MethodChannel _channel = MethodChannel(
    'com.ant.mobilecamera/ant_keep_awake',
  );

  /// Whether the screen is currently held awake.
  static bool _enabled = false;

  /// Whether the platform was told to keep the screen awake.
  static bool get isEnabled => _enabled;

  /// Turns the always-on screen on or off.
  ///
  /// The call is a no-op when the platform does not answer, for example in a
  /// test or on a platform without a native side. The remembered state is
  /// still updated, so the platform is asked again when it comes back.
  static Future<void> setEnabled(bool enabled) async {
    if (kIsWeb) return;
    _enabled = enabled;
    try {
      await _channel.invokeMethod<void>('setKeepAwake', enabled);
    } on PlatformException {
      // The platform refused the request. The screen may dim during a
      // stream, but the stream itself keeps running.
    } on MissingPluginException {
      // The native side is not there, for example in a test.
    }
  }
}
