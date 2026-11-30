import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import '../app_orientation.dart';
import '../platform/camera_focus_lock_service.dart';
import '../platform/keep_awake_service.dart';
import 'camera_formats_service.dart';

/// A resolution the camera can be asked for. The size is the size the sensor
/// produces, which is always landscape; the app rotates the result to match
/// the screen direction.
class ResolutionPreset {
  const ResolutionPreset(this.name, this.width, this.height);

  final String name;
  final int width;
  final int height;
}

/// The fallback presets, used when the platform cannot report the sizes the
/// device cameras really support.
const fallbackResolutionPresets = <ResolutionPreset>[
  ResolutionPreset('480p', 854, 480),
  ResolutionPreset('720p', 1280, 720),
  ResolutionPreset('1080p', 1920, 1080),
  ResolutionPreset('1440p', 2560, 1440),
  ResolutionPreset('4K', 3840, 2160),
];

/// The older preset names still work so an existing remote keeps working.
const _legacyPresetAliases = <String, String>{
  'low': '720p',
  'recommended': '1080p',
  'max': '4K',
};

/// The presets the phone offers, built from the sizes the device cameras
/// really support. The list is filled when the app starts, so the receiver
/// sees the sizes of this phone instead of a fixed table.
final resolutionPresets = <ResolutionPreset>[];

/// The presets the phone offers right now.
///
/// Falls back to the fixed table when the platform did not answer, so the
/// app keeps working.
List<ResolutionPreset> get availableResolutionPresets =>
    resolutionPresets.isEmpty ? fallbackResolutionPresets : resolutionPresets;

/// Resolves a preset name, accepting the legacy names as well.
ResolutionPreset? resolveResolutionPreset(String name) {
  final resolved = _legacyPresetAliases[name] ?? name;
  for (final preset in availableResolutionPresets) {
    if (preset.name == resolved) return preset;
  }
  return null;
}

/// Asks the platform which sizes the cameras of this device support and turns
/// them into presets the app and the receiver can use.
Future<void> loadDeviceResolutionPresets() async {
  final formats = await CameraFormatsService.supportedResolutions();
  final presets = buildResolutionPresets(formats);
  resolutionPresets
    ..clear()
    ..addAll(presets);
}

/// Turns the sizes the camera reports into the presets the app offers.
///
/// A camera reports a long tail of odd sizes, most of them only small steps
/// apart and many of them not meant for video at all. Only the standard
/// video levels are kept, and for every level the size that fits the screen
/// best wins. The result is a short list that reads the way people expect,
/// with only sizes the camera can really deliver.
///
/// The list comes back from the smallest to the largest level, so the buttons
/// on the receiver read from small to large.
List<ResolutionPreset> buildResolutionPresets(List<CameraFormat> formats) {
  final presets = <ResolutionPreset>[];
  for (final level in _standardLevels) {
    // The sizes of this level the camera really has. The sensor frame is
    // always landscape, so the short edge decides the level.
    final candidates = formats.where((format) {
      final shortEdge = format.width < format.height
          ? format.width
          : format.height;
      return shortEdge >= level.minShortEdge && shortEdge <= level.maxShortEdge;
    }).toList();
    if (candidates.isEmpty) continue;

    // A wide size is preferred over a square one, because a square picture
    // does not fill a screen. The size that is closest to 16 by 9 wins, and
    // the largest one wins when two are equally close.
    final best = candidates.reduce((a, b) {
      final aScore = _aspectScore(a);
      final bScore = _aspectScore(b);
      if (aScore != bScore) return aScore > bScore ? a : b;
      final aShort = a.width < a.height ? a.width : a.height;
      final bShort = b.width < b.height ? b.width : b.height;
      if (aShort != bShort) return aShort > bShort ? a : b;
      return a.width > b.width ? a : b;
    });
    presets.add(ResolutionPreset(level.name, best.width, best.height));
  }

  return presets;
}

/// How close a size is to the 16 by 9 shape, as a number that grows when the
/// size gets closer to it.
double _aspectScore(CameraFormat format) {
  const target = 16 / 9;
  final ratio = format.width / format.height;
  if (ratio <= 0) return 0;
  return ratio < target ? ratio / target : target / ratio;
}

/// A video size level the app offers, with the range of short edges that
/// belongs to it.
class _ResolutionLevel {
  const _ResolutionLevel(this.name, this.minShortEdge, this.maxShortEdge);

  final String name;
  final int minShortEdge;
  final int maxShortEdge;
}

/// The standard video levels, from the smallest to the largest.
///
/// The ranges leave room between the levels, so a size lands in exactly one
/// of them. The width that goes with the level is the one the device really
/// has, so a level can be a little wider than 16 by 9.
const _standardLevels = <_ResolutionLevel>[
  _ResolutionLevel('480p', 400, 575),
  _ResolutionLevel('720p', 576, 863),
  _ResolutionLevel('1080p', 864, 1295),
  _ResolutionLevel('1440p', 1296, 1799),
  _ResolutionLevel('4K', 1800, 2600),
];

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
  String _senderPolicyStatus = 'not configured';
  String _resolution = '1080p';
  AppOrientation _orientation = AppOrientation.portrait;
  String _lens = 'back';
  String _opticsMode = 'normal';
  String? _macroDeviceId;
  String _flashMode = 'off';
  String? _error;
  bool _isStreaming = false;
  bool _rendererReady = false;
  int _captureWidth = 0;
  int _captureHeight = 0;

  /// Serializes the camera restarts. Opening the camera is not reentrant, and
  /// a direction change can arrive while a resolution change is still
  /// reopening the camera.
  Future<void> _cameraOperation = Future<void>.value();

  String get resolution => _resolution;
  AppOrientation get orientation => _orientation;
  String get lens => _lens;
  String get opticsMode => _opticsMode;
  String get flashMode => _flashMode;
  String? get error => _error;
  bool get isReady => _videoTrack != null;
  bool get isStreaming => _isStreaming;
  bool get hasFlash => _lens == 'back';

  /// The real capture size reported by the active camera track.
  int get captureWidth => _captureWidth;
  int get captureHeight => _captureHeight;

  /// The size asked for when the camera opens. Zero means "let the sensor
  /// choose", which keeps the real capture resolution instead of forcing a
  /// preset the device may not support.
  int get _preferredWidth =>
      resolveResolutionPreset(_resolution)?.width ?? 1920;

  int get _preferredHeight =>
      resolveResolutionPreset(_resolution)?.height ?? 1080;

  Future<void> initialize() async {
    if (!_rendererReady) {
      await renderer.initialize();
      _rendererReady = true;
    }
    await _openCamera();
  }

  /// Reads the capture sizes this device supports and picks the preset that
  /// matches the wanted resolution, so the app never asks for a size the
  /// camera does not have.
  Future<void> loadDeviceFormats() async {
    await loadDeviceResolutionPresets();
    final devices = await CameraFormatsService.cameraDevices();
    _macroDeviceId = null;
    for (final device in devices) {
      if (!device.supportsMacro) continue;
      _macroDeviceId = device.id;
      break;
    }
    final wanted = resolveResolutionPreset(_resolution);
    if (wanted != null) return;

    // The wanted preset is gone, for example because this phone does not
    // have it. The level that is closest to 1080p is used instead, so the
    // app does not jump to the largest size the camera offers.
    final presets = availableResolutionPresets;
    if (presets.isEmpty) return;
    _resolution = presets
        .reduce(
          (a, b) => (a.height - 1080).abs() <= (b.height - 1080).abs() ? a : b,
        )
        .name;
    notifyListeners();
  }

  /// Runs a camera restart after the previous one finished. The camera can
  /// only be opened by one operation at a time, so concurrent direction and
  /// resolution changes are chained instead of racing.
  Future<void> _queueCameraOperation(Future<void> Function() operation) {
    final previous = _cameraOperation;
    final next = previous.then((_) => operation());
    // The chain must not break when one operation fails, otherwise the
    // following operations would never run.
    _cameraOperation = next.catchError((_) {});
    return next;
  }

  Future<void> _openCamera() async {
    _error = null;
    notifyListeners();
    RTCRtpSender? retainedSender;
    final peer = _peerConnection;
    if (peer != null && _isStreaming) {
      try {
        for (final sender in await peer.getSenders()) {
          if (sender.track?.kind == 'video') {
            retainedSender = sender;
            await sender.replaceTrack(null);
            break;
          }
        }
      } on Object {
        retainedSender = null;
      }
    }
    // Keep ICE/DTLS and congestion-control history across camera restarts.
    // Unsupported replaceTrack platforms fall back to the previous reconnect.
    if (retainedSender == null) await stopStream();
    await _disposeLocalStream();

    // The camera sensor always produces a landscape frame and picks the best
    // size it supports. Asking for a fixed size the sensor does not have makes
    // the capture fall back to the lowest supported resolution, so the real
    // capture size is requested and reported back instead.
    //
    // The size is sent as a plain number on purpose. flutter_webrtc's Android
    // implementation only reads the "ideal" member of a constraint map when
    // the outer map itself carries an "ideal" member, so a map such as
    // {'width': {'ideal': 1920}} is silently dropped and the capture falls
    // back to its hard coded 1280x720 default. A plain number is parsed by
    // the branch that works, so the sensor is asked for the size we want.
    try {
      final stream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          if (_opticsMode == 'macro' && _macroDeviceId != null)
            'deviceId': _macroDeviceId
          else
            'facingMode': _lens == 'front' ? 'user' : 'environment',
          'width': _preferredWidth,
          'height': _preferredHeight,
          'frameRate': 30,
        },
      });
      final track = stream.getVideoTracks().first;
      _localStream = stream;
      _videoTrack = track;
      renderer.srcObject = stream;
      _updateCaptureSize(track);
      await _enforceFixedOptics(track);
      if (retainedSender != null) {
        try {
          await retainedSender.replaceTrack(track);
          await _preferImageQuality(retainedSender);
        } on Object {
          await stopStream();
        }
      }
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
      width = (settings['width'] as num?)?.toInt() ?? 0;
      height = (settings['height'] as num?)?.toInt() ?? 0;
    } on Object {
      // Some platforms do not expose settings until the first frame arrives.
    }
    if (width <= 0 || height <= 0) return;
    // The track reports the sensor size, which is always landscape. The frame
    // that is actually streamed is rotated to match the screen direction, so
    // the reported size follows the direction the user sees.
    if (_orientation == AppOrientation.portrait && width > height) {
      final swap = width;
      width = height;
      height = swap;
    } else if (_orientation == AppOrientation.landscape && height > width) {
      final swap = width;
      width = height;
      height = swap;
    }
    _captureWidth = width;
    _captureHeight = height;
  }

  Future<void> _enforceFixedOptics(MediaStreamTrack track) async {
    try {
      await Helper.setZoom(track, 1.0);
    } on Object {
      // A fixed-focus camera without zoom is already at the required 1x.
    }
    try {
      await _focusAndLock(track);
    } on Object {
      // A fixed-focus or fixed-exposure camera has nothing to lock.
    }
  }

  /// Runs a fresh center autofocus/autoeposure cycle, then locks both values.
  ///
  /// Windows calls this before calibration or measurement. Each camera open
  /// also runs it once so the first stream starts with stable optics.
  Future<Map<String, Object?>> refocusAndLock() async {
    Map<String, Object?>? result;
    await _queueCameraOperation(() async {
      result = await _focusAndLock(_requireTrack());
    });
    return result!;
  }

  Future<Map<String, Object?>> _focusAndLock(MediaStreamTrack track) async {
    if (Platform.isAndroid) {
      final trackId = track.id;
      if (trackId == null || trackId.isEmpty) {
        throw StateError('当前视频轨道没有可用的 ID。');
      }
      final result = await CameraFocusLockService.refocusAndLock(trackId);
      if (result['focusLocked'] != true) {
        throw StateError(
          result['timedOut'] == true ? '自动对焦超时，镜头没有进入锁定状态。' : '镜头没有确认对焦锁定。',
        );
      }
      return {
        ...result,
        'point': const {'x': 0.5, 'y': 0.5},
      };
    }

    var focusAuto = false;
    var exposureAuto = false;
    try {
      await Helper.setFocusMode(track, CameraFocusMode.auto);
      focusAuto = true;
      try {
        await Helper.setFocusPoint(track, const Point<double>(0.5, 0.5));
      } on Object {
        // Some devices can autofocus but do not expose a focus point.
      }
    } on Object {
      // Fixed-focus cameras expose no focus mode.
    }
    try {
      await Helper.setExposureMode(track, CameraExposureMode.auto);
      exposureAuto = true;
      try {
        await Helper.setExposurePoint(track, const Point<double>(0.5, 0.5));
      } on Object {
        // Some devices meter automatically without an exposure point.
      }
    } on Object {
      // Fixed-exposure cameras expose no exposure mode.
    }

    if (!focusAuto && !exposureAuto) {
      throw UnsupportedError('当前镜头不支持自动对焦或自动曝光。');
    }
    await Future<void>.delayed(const Duration(seconds: 2));

    var focusLocked = false;
    var exposureLocked = false;
    if (focusAuto) {
      try {
        await Helper.setFocusMode(track, CameraFocusMode.locked);
        focusLocked = true;
      } on Object {
        // Leave autofocus enabled when this camera cannot lock it.
      }
    }
    if (exposureAuto) {
      try {
        await Helper.setExposureMode(track, CameraExposureMode.locked);
        exposureLocked = true;
      } on Object {
        // Leave autoexposure enabled when this camera cannot lock it.
      }
    }
    return {
      'focusLocked': focusLocked,
      'exposureLocked': exposureLocked,
      'point': const {'x': 0.5, 'y': 0.5},
    };
  }

  Future<void> setLens(String lens) async {
    if (lens != 'front' && lens != 'back') {
      throw ArgumentError.value(lens, 'lens', '镜头必须是 front 或 back');
    }
    if (_lens == lens && _opticsMode == 'normal' && isReady) return;
    if (_opticsMode == 'macro') {
      await _queueCameraOperation(() async {
        _lens = lens;
        _opticsMode = 'normal';
        await _openCamera();
      });
      return;
    }
    final track = _requireTrack();
    await Helper.switchCamera(track);
    _lens = lens;
    if (!hasFlash) _flashMode = 'off';
    await _enforceFixedOptics(track);
    notifyListeners();
  }

  Future<void> setMacroEnabled(bool enabled) async {
    if (enabled && _macroDeviceId == null) {
      throw UnsupportedError('当前手机没有支持自动对焦的超广角微距镜头。');
    }
    await _queueCameraOperation(() async {
      final wanted = enabled ? 'macro' : 'normal';
      if (_opticsMode == wanted && isReady) return;
      _lens = 'back';
      _opticsMode = wanted;
      await _openCamera();
    });
  }

  Future<void> setResolution(String preset) async {
    if (resolveResolutionPreset(preset) == null) {
      throw ArgumentError.value(preset, 'preset', '未知分辨率档位');
    }
    await _queueCameraOperation(() async {
      if (_resolution == preset && isReady) return;
      _resolution = preset;
      await _openCamera();
    });
  }

  /// Records the capture direction. The sensor always delivers a landscape
  /// frame, so the direction only affects how the frame is presented.
  ///
  /// The camera is reopened so the capture size is read again. The sensor
  /// reports its native landscape size and the streamed frame is rotated to
  /// the screen direction, so the reported size has to be recomputed whenever
  /// the direction changes. Without reopening it the size would keep
  /// describing the previous direction.
  Future<void> setOrientation(AppOrientation orientation) async {
    await _queueCameraOperation(() async {
      if (_orientation == orientation) return;
      _orientation = orientation;
      notifyListeners();
      if (isReady) await _openCamera();
    });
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
    final pulseFlash =
        hasFlash && (_flashMode == 'always' || _flashMode == 'auto');
    if (pulseFlash) {
      await track.setTorch(true);
      await Future<void>.delayed(const Duration(milliseconds: 280));
    }
    try {
      final buffer = await track.captureFrame();
      final timestamp = DateTime.now().toUtc().toIso8601String().replaceAll(
        ':',
        '-',
      );
      return CaptureResult(
        bytes: buffer.asUint8List(),
        name: 'ANT_$timestamp.png',
      );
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
    _senderPolicyStatus = 'waiting for SDP negotiation';
    for (final track in stream.getTracks()) {
      await peer.addTrack(track, stream);
    }

    final gatheringComplete = Completer<void>();
    peer.onIceGatheringState = (state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !gatheringComplete.isCompleted) {
        gatheringComplete.complete();
      }
    };
    peer.onConnectionState = (state) {
      _isStreaming =
          state == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
          state == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
        _isStreaming = false;
      }
      // The screen stays awake while the stream runs and dims again once the
      // stream is gone.
      _setKeepAwake(_isStreaming);
      notifyListeners();
    };
    await peer.setRemoteDescription(RTCSessionDescription(offerSdp, 'offer'));
    final answer = await peer.createAnswer({'offerToReceiveAudio': false});
    await peer.setLocalDescription(answer);
    // Encodings may be empty before SDP negotiation. Configure the actual
    // negotiated sender and report whether the platform accepted the budget.
    for (final sender in await peer.getSenders()) {
      if (sender.track?.kind == 'video') await _preferImageQuality(sender);
    }
    await gatheringComplete.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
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
    // The stream is gone, so the screen may dim again.
    _setKeepAwake(false);
    notifyListeners();
  }

  Future<Map<String, Object?>> streamStats() async {
    final peer = _peerConnection;
    if (peer == null) return {'streaming': false, 'reports': <Object>[]};
    const types = {
      'outbound-rtp',
      'remote-inbound-rtp',
      'media-source',
      'candidate-pair',
    };
    const fields = {
      'kind',
      'mediaType',
      'framesPerSecond',
      'frames',
      'framesEncoded',
      'framesSent',
      'frameWidth',
      'frameHeight',
      'totalEncodeTime',
      'bytesSent',
      'packetsSent',
      'retransmittedPacketsSent',
      'packetsLost',
      'fractionLost',
      'jitter',
      'roundTripTime',
      'currentRoundTripTime',
      'availableOutgoingBitrate',
      'targetBitrate',
      'qualityLimitationReason',
      'encoderImplementation',
      'powerEfficientEncoder',
      'state',
      'nominated',
    };
    final reports = await peer.getStats();
    return {
      'streaming': _isStreaming,
      'sampledAt': DateTime.now().toUtc().toIso8601String(),
      'senderPolicy': _senderPolicyStatus,
      'reports': [
        for (final report in reports)
          if (types.contains(report.type))
            {
              'id': report.id,
              'type': report.type,
              'timestamp': report.timestamp,
              'values': {
                for (final entry in report.values.entries)
                  if (fields.contains(entry.key))
                    entry.key.toString(): entry.value,
              },
            },
      ],
    };
  }

  Future<void> _preferImageQuality(RTCRtpSender sender) async {
    // The bitrate follows the requested resolution so the picture is not the
    // first thing the encoder gives up when the resolution goes up.
    final pixels = _captureWidth > 0 && _captureHeight > 0
        ? _captureWidth * _captureHeight
        : _preferredWidth * _preferredHeight;
    // Bits per pixel per FRAME must include the target frame rate. The old
    // formula omitted it and capped even 4K at the 2 Mbps lower clamp.
    // This is an upper budget, not a forced network send rate: WebRTC still
    // adapts to measured bandwidth. Keep the requested sensor resolution.
    final bitrate = (pixels * 30 * 0.10)
        .clamp(1 * 1000 * 1000, 24 * 1000 * 1000)
        .toInt();
    try {
      final parameters = sender.parameters;
      if (parameters.encodings == null || parameters.encodings!.isEmpty) {
        _senderPolicyStatus = 'not applied: negotiated encodings unavailable';
        return;
      }
      parameters.degradationPreference =
          RTCDegradationPreference.MAINTAIN_RESOLUTION;
      for (final encoding in parameters.encodings ?? <RTCRtpEncoding>[]) {
        encoding
          ..maxBitrate = bitrate
          ..minBitrate = null
          ..maxFramerate = 30
          ..scaleResolutionDownBy = 1.0
          ..priority = RTCPriorityType.high
          ..networkPriority = RTCPriorityType.high;
      }
      final accepted = await sender.setParameters(parameters);
      _senderPolicyStatus =
          'maxBitrate=$bitrate, maxFramerate=30, maintainResolution, accepted=$accepted';
    } on Object catch (error) {
      _senderPolicyStatus = 'not applied: $error';
      // Vendor WebRTC stacks may reject bitrate overrides. The camera
      // constraints still preserve the requested resolution preference.
    }
  }

  Map<String, Object?> capabilities() => {
    'lenses': const ['back', 'front'],
    'resolutionPresets': availableResolutionPresets
        .map((preset) => preset.name)
        .toList(growable: false),
    'resolutionSizes': {
      for (final preset in availableResolutionPresets)
        preset.name: {'width': preset.width, 'height': preset.height},
    },
    'activeLens': _lens,
    'activeOpticsMode': _opticsMode,
    'supportsMacro': _macroDeviceId != null,
    'activeResolution': _resolution,
    'activeOrientation': _orientation.name,
    'captureWidth': _captureWidth,
    'captureHeight': _captureHeight,
    'fixedZoom': 1.0,
    'hasFlash': hasFlash,
    'flashMode': _flashMode,
    'streaming': _isStreaming,
    'videoCodecs': const ['VP8'],
    'supportsStreamStats': true,
  };

  MediaStreamTrack _requireTrack() {
    final track = _videoTrack;
    if (track == null) throw StateError('摄像头尚未就绪。');
    return track;
  }

  /// Releases the camera.
  ///
  /// The stream is disposed before the tracks are stopped, because that is
  /// the order the platforms need. While a stream is disposed, the platform
  /// stops the camera capturer and waits until it really stopped. Stopping
  /// the tracks first would take them out of the stream, so the capturer
  /// would keep running and the next capture would fight over the same
  /// camera. On iOS that made a direction or resolution change take effect
  /// only after the app was killed.
  Future<void> _disposeLocalStream() async {
    renderer.srcObject = null;
    final stream = _localStream;
    _localStream = null;
    _videoTrack = null;
    if (stream == null) return;

    final hadTrack = stream.getVideoTracks().isNotEmpty;
    await stream.dispose();

    // A track the stream did not release is stopped here, so the camera is
    // never left running.
    for (final track in stream.getTracks()) {
      try {
        await track.stop();
      } on Object {
        // A track the platform already released cannot be stopped again.
      }
    }

    // The capture session needs a moment to settle before the camera can be
    // opened again. Without the pause the new session sometimes starts with
    // the size of the old one.
    if (hadTrack) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  /// Tells the platform whether the screen should stay awake.
  ///
  /// The call is fired and forgotten, because the screen flag does not change
  /// the state of the stream and the camera must not wait for it.
  void _setKeepAwake(bool enabled) {
    unawaited(KeepAwakeService.setEnabled(enabled));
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
