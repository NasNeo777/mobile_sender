import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A size the camera of this device can really deliver.
///
/// The sensor frame is always landscape. The app turns this into the screen
/// direction the user sees.
class CameraFormat {
  const CameraFormat(this.width, this.height);

  final int width;
  final int height;

  Map<String, Object?> toMap() => {'width': width, 'height': height};

  @override
  bool operator ==(Object other) =>
      other is CameraFormat && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);
}

class CameraDeviceDescriptor {
  const CameraDeviceDescriptor({
    required this.id,
    required this.label,
    required this.position,
    required this.type,
    required this.supportsMacro,
  });

  final String id;
  final String label;
  final String position;
  final String type;
  final bool supportsMacro;
}

/// Reads the capture sizes the device cameras support.
///
/// flutter_webrtc does not expose the capture formats, so the sizes come
/// from a channel the app owns. The list is a best effort: when the platform
/// cannot be asked, the caller falls back to the fixed presets.
class CameraFormatsService {
  static const MethodChannel _channel = MethodChannel(
    'com.ant.mobilecamera/ant_camera_formats',
  );

  /// The sizes the device cameras support, largest first.
  ///
  /// Returns an empty list when the platform does not answer, for example on
  /// a platform that has no native side yet.
  static Future<List<CameraFormat>> supportedResolutions() async {
    if (kIsWeb) return const [];
    try {
      final response = await _channel.invokeMethod<List<Object?>>(
        'supportedResolutions',
      );
      if (response == null) return const [];

      final formats = <CameraFormat>[];
      for (final item in response) {
        if (item is! Map) continue;
        final width = (item['width'] as num?)?.toInt() ?? 0;
        final height = (item['height'] as num?)?.toInt() ?? 0;
        if (width <= 0 || height <= 0) continue;
        formats.add(CameraFormat(width, height));
      }
      return formats;
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      // The native side is not there, for example in a test.
      return const [];
    }
  }

  static Future<List<CameraDeviceDescriptor>> cameraDevices() async {
    if (kIsWeb) return const [];
    try {
      final response = await _channel.invokeMethod<List<Object?>>(
        'cameraDevices',
      );
      if (response == null) return const [];
      return [
        for (final item in response)
          if (item is Map && (item['id'] as String? ?? '').isNotEmpty)
            CameraDeviceDescriptor(
              id: item['id'] as String,
              label: item['label'] as String? ?? '',
              position: item['position'] as String? ?? 'back',
              type: item['type'] as String? ?? 'wide',
              supportsMacro: item['supportsMacro'] == true,
            ),
      ];
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }
}
