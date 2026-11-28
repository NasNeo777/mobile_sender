import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

enum ResolutionChoice { low, recommended, max }

enum CaptureOrientation { portrait, landscape }

class CaptureResult {
  const CaptureResult({required this.bytes, required this.name});

  final Uint8List bytes;
  final String name;
}

class CameraService extends ChangeNotifier {
  final RTCVideoRenderer renderer = RTCVideoRenderer();

  MediaStream? _localStream;
  MediaStreamTrack? _videoTrack;
  RTCPeerConnection? _peerConnection;
  ResolutionChoice _resolution = ResolutionChoice.recommended;
  CaptureOrientation _orientation = CaptureOrientation.portrait;
  String _lens = 'back';
  String _flashMode = 'off';
  String? _error;
  bool _isStreaming = false;
  bool _rendererReady = false;
  int _captureWidth = 0;
  int _captureHeight = 0;

  ResolutionChoice get resolution => _resolution;
  CaptureOrientation get orientation => _orientation;
  String get lens => _lens;
  String get flashMode => _flashMode;
  String? get error => _error;
  bool get isReady => _videoTrack != null;
  bool get isStreaming => _isStreaming;
  bool get hasFlash => _lens == 'back';

  /// The real capture size reported by the active camera track.
  int get captureWidth => _captureWidth;
  int get captureHeight => _captureHeight;

  Future<void> initialize() async {
    if (!_rendererReady) {
      await renderer.initialize();
      _rendererReady = true;
    }
    await _openCamera();
  }

  Future<void> _openCamera() async {
    _error = null;
    notifyListeners();
    await stopStream();
    await _disposeLocalStream();

    final size = switch (_resolution) {
      ResolutionChoice.low => (width: 1280, height: 720),
      ResolutionChoice.recommended => (width: 1920, height: 1080),
      ResolutionChoice.max => (width: 3840, height: 2160),
    };
    // Landscape asks for a wide frame, portrait for a tall one. The actual
    // capture size is read back from the track settings.
    final wantLandscape = _orientation == CaptureOrientation.landscape;
    final targetWidth = wantLandscape ? size.width : size.height;
    final targetHeight = wantLandscape ? size.height : size.width;
    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': _lens == 'front' ? 'user' : 'environment',
          'width': {'ideal': targetWidth},
          'height': {'ideal': targetHeight},
          'frameRate': {'ideal': 30, 'max': 30},
        },
      });
      final track = stream.getVideoTracks().first;
      _localStream = stream;
      _videoTrack = track;
      renderer.srcObject = stream;
      _updateCaptureSize(track);
      await _enforceFixedOptics(track);
    } on Object catch (error) {
      _error = error.toString();
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  void _updateCaptureSize(MediaStreamTrack track) {
    var width = 0;
    var height = 0;
    try {
      final settings = track.getSettings();
      width = (settings.width ?? 0).toInt();
      height = (settings.height ?? 0).toInt();
    } on Object {
      // Some platforms do not expose settings until the first frame arrives.
    }
    if (width > 0 && height > 0) {
      _captureWidth = width;
      _captureHeight = height;
    }
  }

  Future<void> _enforceFixedOptics(MediaStreamTrack track) async {
    try {
      await Helper.setZoom(track, 1.0);
    } on Object {
      // A fixed-focus camera without zoom is already at the required 1x.
    }
    try {
      await Helper.setFocusMode(track, CameraFocusMode.locked);
    } on Object {
      try {
        await Helper.setFocusMode(track, CameraFocusMode.auto);
      } on Object {
        // Some fixed-focus lenses expose no focus mode.
      }
    }
  }

  Future<void> setLens(String lens) async {
    if (lens != 'front' && lens != 'back') {
      throw ArgumentError.value(lens, 'lens', '镜头必须是 front 或 back');
    }
    if (_lens == lens && isReady) return;
    final track = _requireTrack();
    await Helper.switchCamera(track);
    _lens = lens;
    if (!hasFlash) _flashMode = 'off';
    await _enforceFixedOptics(track);
    notifyListeners();
  }

  Future<void> setResolution(ResolutionChoice choice) async {
    if (_resolution == choice && isReady) return;
    _resolution = choice;
    await _openCamera();
  }

  /// Switches the capture direction. The camera is reopened so the track
  /// really produces a wide or tall frame.
  Future<void> setOrientation(CaptureOrientation orientation) async {
    if (_orientation == orientation && isReady) return;
    _orientation = orientation;
    await _openCamera();
  }

  Future<void> setFlash(String mode) async {
    if (!const {'off', 'auto', 'always', 'torch'}.contains(mode)) {
      throw ArgumentError.value(mode, 'mode', '未知闪光灯模式');
    }
    final track = _requireTrack();
    if (!hasFlash && mode != 'off') {
      throw StateError('当前摄像头不支持闪光灯。');
    }
    await track.setTorch(mode == 'torch');
    _flashMode = mode;
    notifyListeners();
  }

  Future<CaptureResult> capture() async {
    final track = _requireTrack();
    final pulseFlash = hasFlash && (_flashMode == 'always' || _flashMode == 'auto');
    if (pulseFlash) {
      await track.setTorch(true);
      await Future<void>.delayed(const Duration(milliseconds: 280));
    }
    try {
      final buffer = await track.captureFrame();
      final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
      return CaptureResult(bytes: buffer.asUint8List(), name: 'ANT_$timestamp.png');
    } finally {
      if (pulseFlash && _flashMode != 'torch') await track.setTorch(false);
    }
  }

  Future<Map<String, Object?>> startStream(String offerSdp) async {
    final stream = _localStream;
    if (stream == null) throw StateError('摄像头尚未就绪。');
    await stopStream();

    final peer = await createPeerConnection({
      'iceServers': <Map<String, Object?>>[],
      'sdpSemantics': 'unified-plan',
    });
    _peerConnection = peer;
    for (final track in stream.getTracks()) {
      final sender = await peer.addTrack(track, stream);
      if (track.kind == 'video') await _preferImageQuality(sender);
    }

    final gatheringComplete = Completer<void>();
    peer.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gatheringComplete.isCompleted) {
        gatheringComplete.complete();
      }
    };
    peer.onConnectionState = (state) {
      _isStreaming = state == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _isStreaming = false;
      }
      notifyListeners();
    };

    await peer.setRemoteDescription(RTCSessionDescription(offerSdp, 'offer'));
    final answer = await peer.createAnswer({'offerToReceiveAudio': false});
    await peer.setLocalDescription(answer);
    await gatheringComplete.future.timeout(const Duration(seconds: 5), onTimeout: () {});
    final local = await peer.getLocalDescription();
    return {'type': local?.type ?? 'answer', 'sdp': local?.sdp ?? answer.sdp};
  }

  Future<void> stopStream() async {
    final peer = _peerConnection;
    _peerConnection = null;
    _isStreaming = false;
    if (peer != null) {
      await peer.close();
      await peer.dispose();
    }
    notifyListeners();
  }

  Future<void> _preferImageQuality(RTCRtpSender sender) async {
    final bitrate = switch (_resolution) {
      ResolutionChoice.low => 4 * 1000 * 1000,
      ResolutionChoice.recommended => 8 * 1000 * 1000,
      ResolutionChoice.max => 20 * 1000 * 1000,
    };
    try {
      final parameters = sender.parameters;
      parameters.degradationPreference = RTCDegradationPreference.MAINTAIN_RESOLUTION;
      for (final encoding in parameters.encodings ?? <RTCRtpEncoding>[]) {
        encoding
          ..maxBitrate = bitrate
          ..minBitrate = bitrate ~/ 4
          ..maxFramerate = 30
          ..scaleResolutionDownBy = 1.0
          ..priority = RTCPriorityType.high
          ..networkPriority = RTCPriorityType.high;
      }
      await sender.setParameters(parameters);
    } on Object {
      // Vendor WebRTC stacks may reject bitrate overrides. The camera
      // constraints still preserve the requested resolution preference.
    }
  }

  Map<String, Object?> capabilities() => {
        'lenses': const ['back', 'front'],
        'resolutionPresets': ResolutionChoice.values.map((choice) => choice.name).toList(growable: false),
        'activeLens': _lens,
        'activeResolution': _resolution.name,
        'activeOrientation': _orientation.name,
        'captureWidth': _captureWidth,
        'captureHeight': _captureHeight,
        'fixedZoom': 1.0,
        'hasFlash': hasFlash,
        'flashMode': _flashMode,
        'streaming': _isStreaming,
        'videoCodecs': const ['VP8'],
      };

  MediaStreamTrack _requireTrack() {
    final track = _videoTrack;
    if (track == null) throw StateError('摄像头尚未就绪。');
    return track;
  }

  Future<void> _disposeLocalStream() async {
    renderer.srcObject = null;
    final stream = _localStream;
    _localStream = null;
    _videoTrack = null;
    if (stream != null) {
      for (final track in stream.getTracks()) {
        await track.stop();
      }
      await stream.dispose();
    }
  }

  Future<void> close() async {
    await stopStream();
    await _disposeLocalStream();
    if (_rendererReady) {
      await renderer.dispose();
      _rendererReady = false;
    }
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }
}
