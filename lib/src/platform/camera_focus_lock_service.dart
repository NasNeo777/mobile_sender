import 'dart:io';

import 'package:flutter/services.dart';

abstract final class CameraFocusLockService {
  static const _channel = MethodChannel('ant.camera.focus_lock');

  static Future<Map<String, Object?>> refocusAndLock(String trackId) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('原生 Camera2 锁定仅用于 Android。');
    }
    final result = await _channel.invokeMapMethod<String, Object?>(
      'refocusAndLock',
      {'trackId': trackId},
    );
    if (result == null) throw StateError('Android 没有返回对焦锁定结果。');
    return result;
  }
}
