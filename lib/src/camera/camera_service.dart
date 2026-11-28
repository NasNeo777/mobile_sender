import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

enum ResolutionChoice { low, recommended, max }

class CaptureResult {
  const CaptureResult({required this.bytes, required this.name});

  final Uint8List bytes;
  final String name;
}

class CameraService extends ChangeNotifier {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  CameraLensDirection _lens = CameraLensDirection.back;
  ResolutionChoice _resolution = ResolutionChoice.recommended;
  String? _error;

  CameraController? get controller => _controller;
  CameraLensDirection get lens => _lens;
  ResolutionChoice get resolution => _resolution;
  String? get error => _error;
  bool get isReady => _controller?.value.isInitialized ?? false;
  bool get hasFlash => isReady && _lens == CameraLensDirection.back;

  Future<void> initialize() async {
    _cameras = await availableCameras();
    if (_cameras.isEmpty) {
      throw StateError('此设备没有可用摄像头。');
    }
    await _openCamera();
  }

  Future<void> setLens(CameraLensDirection lens) async {
    if (_lens == lens && isReady) return;
    _lens = lens;
    await _openCamera();
  }

  Future<void> setResolution(ResolutionChoice choice) async {
    if (_resolution == choice && isReady) return;
    _resolution = choice;
    await _openCamera();
  }

  Future<void> _openCamera() async {
    _error = null;
    notifyListeners();

    final selected = _cameras.where((camera) => camera.lensDirection == _lens);
    final description = selected.isNotEmpty ? selected.first : _cameras.first;
    _lens = description.lensDirection;

    final oldController = _controller;
    _controller = null;
    await oldController?.dispose();

    final next = CameraController(
      description,
      _presetFor(_resolution),
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    _controller = next;

    try {
      await next.initialize();
      await _enforceFixedOptics(next);
    } on Object catch (error) {
      _error = error.toString();
      await next.dispose();
      if (identical(_controller, next)) _controller = null;
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  Future<void> _enforceFixedOptics(CameraController camera) async {
    final minZoom = await camera.getMinZoomLevel();
    final maxZoom = await camera.getMaxZoomLevel();
    final fixedZoom = 1.0.clamp(minZoom, maxZoom).toDouble();
    await camera.setZoomLevel(fixedZoom);

    try {
      await camera.setFocusMode(FocusMode.locked);
    } on CameraException {
      await camera.setFocusMode(FocusMode.auto);
    }
  }

  Future<void> setFlash(String mode) async {
    final camera = _requireController();
    if (!hasFlash && mode != 'off') {
      throw StateError('当前摄像头不支持闪光灯。');
    }
    final flashMode = switch (mode) {
      'off' => FlashMode.off,
      'auto' => FlashMode.auto,
      'always' => FlashMode.always,
      'torch' => FlashMode.torch,
      _ => throw ArgumentError.value(mode, 'mode', '未知闪光灯模式'),
    };
    await camera.setFlashMode(flashMode);
  }

  Future<CaptureResult> capture() async {
    final camera = _requireController();
    if (camera.value.isTakingPicture) {
      throw StateError('摄像头正在拍照。');
    }
    final file = await camera.takePicture();
    final bytes = await file.readAsBytes();
    final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    return CaptureResult(bytes: bytes, name: 'ANT_$timestamp.jpg');
  }

  Map<String, Object?> capabilities() => {
        'lenses': _cameras
            .map((camera) => camera.lensDirection.name)
            .toSet()
            .toList(growable: false),
        'resolutionPresets': ResolutionChoice.values
            .map((choice) => choice.name)
            .toList(growable: false),
        'activeLens': _lens.name,
        'activeResolution': _resolution.name,
        'fixedZoom': 1.0,
        'hasFlash': hasFlash,
      };

  CameraController _requireController() {
    final camera = _controller;
    if (camera == null || !camera.value.isInitialized) {
      throw StateError('摄像头尚未就绪。');
    }
    return camera;
  }

  ResolutionPreset _presetFor(ResolutionChoice choice) => switch (choice) {
        ResolutionChoice.low => ResolutionPreset.low,
        ResolutionChoice.recommended => ResolutionPreset.high,
        ResolutionChoice.max => ResolutionPreset.max,
      };

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }
}

