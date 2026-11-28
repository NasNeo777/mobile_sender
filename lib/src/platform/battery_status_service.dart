import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A snapshot of the phone battery reported by Android or iOS.
class BatteryStatus {
  const BatteryStatus({required this.level, required this.state});

  /// Remaining charge in the inclusive range 0–100.
  final int level;

  /// One of charging, full, discharging, notCharging, or unknown.
  final String state;

  Map<String, Object?> toJson() => {'level': level, 'state': state};
}

/// Reads battery information through the small platform channel owned by
/// this app. Keeping this local avoids adding a second plugin dependency for
/// two values the operating systems already expose directly.
class BatteryStatusService {
  static const MethodChannel _channel = MethodChannel(
    'com.ant.mobilecamera/ant_battery_status',
  );

  /// Returns the current battery snapshot, or null when the platform cannot
  /// provide it. A missing native implementation must never break streaming.
  static Future<BatteryStatus?> read() async {
    if (kIsWeb) return null;
    try {
      final value = await _channel.invokeMapMethod<String, Object?>(
        'getStatus',
      );
      final rawLevel = value?['level'];
      if (rawLevel is! num || rawLevel < 0) return null;
      final state = value?['state'];
      return BatteryStatus(
        level: rawLevel.toInt().clamp(0, 100),
        state: state is String ? state : 'unknown',
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
