import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_orientation.dart';
import '../camera/camera_service.dart';
import '../platform/battery_status_service.dart';
import '../protocol/protocol.dart';

/// The receiver's answer to an event the phone pushed.
class EventAck {
  const EventAck({required this.name, required this.success, this.message});

  final String name;
  final bool success;
  final String? message;
}

class ControlServer {
  ControlServer(this.cameraService, {required this.onOrientationRequest});

  final CameraService cameraService;

  /// Applies a direction change through the same path as the on-screen button.
  final Future<void> Function(AppOrientation orientation) onOrientationRequest;
  HttpServer? _server;
  final Set<WebSocket> _clients = {};
  final Map<int, Completer<EventAck?>> _pendingAcks = {};
  int _nextRequestId = 1;

  int get clientCount => _clients.length;

  /// Asks the receiver to perform an action and waits for its answer, so the
  /// phone can report what really happened. The request carries an id and
  /// the receiver echoes it, so a late answer cannot be mistaken for a
  /// newer request.
  Future<EventAck?> notify(
    String name, {
    Map<String, Object?> payload = const {},
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (_clients.isEmpty) return null;
    final requestId = _nextRequestId++;
    final message = jsonEncode({
      'type': EventTypes.notify,
      'protocolVersion': protocolVersion,
      'event': name,
      'requestId': requestId,
      'payload': payload,
    });
    for (final socket in _clients.toList()) {
      try {
        socket.add(message);
      } on Object {
        // A broken connection is removed by its own handler.
      }
    }

    final completer = Completer<EventAck?>();
    _pendingAcks[requestId] = completer;
    try {
      return await completer.future.timeout(timeout, onTimeout: () => null);
    } finally {
      _pendingAcks.remove(requestId);
    }
  }

  Future<void> start() async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, controlPort);
    _server = server;
    unawaited(_acceptRequests(server));
  }

  Future<void> _acceptRequests(HttpServer server) async {
    await for (final request in server) {
      if (request.uri.path == '/health') {
        request.response
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({'status': 'ok', 'protocolVersion': protocolVersion}),
          );
        await request.response.close();
        continue;
      }
      if (request.uri.path != '/control' ||
          !WebSocketTransformer.isUpgradeRequest(request)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        continue;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      _clients.add(socket);
      socket.listen(
        (message) => _handleMessage(socket, message),
        onDone: () => _clients.remove(socket),
        onError: (_) => _clients.remove(socket),
        cancelOnError: true,
      );
    }
  }

  Future<void> _handleMessage(WebSocket socket, Object? rawMessage) async {
    String? requestId;
    try {
      if (rawMessage is! String) {
        throw const FormatException('只接受 JSON 文本消息。');
      }
      final command = jsonDecode(rawMessage);
      if (command is! Map<String, dynamic>) {
        throw const FormatException('消息必须是 JSON 对象。');
      }

      // The receiver answers an event the phone pushed. It is not a
      // command, so it is handled before the command path.
      if (command['type'] == EventTypes.ack) {
        _completeAck(command);
        return;
      }

      requestId = command['requestId'] as String?;
      if (requestId == null || requestId.isEmpty) {
        throw const FormatException('缺少 requestId。');
      }
      if (command['protocolVersion'] != protocolVersion) {
        throw const FormatException('协议版本不兼容。');
      }

      final payload = command['payload'] is Map<String, dynamic>
          ? command['payload'] as Map<String, dynamic>
          : <String, dynamic>{};
      final result = await _execute(command['type'] as String? ?? '', payload);
      socket.add(
        jsonEncode({
          'type': 'command.result',
          'protocolVersion': protocolVersion,
          'requestId': requestId,
          'success': true,
          'payload': result,
        }),
      );
    } on Object catch (error) {
      socket.add(
        jsonEncode({
          'type': 'command.result',
          'protocolVersion': protocolVersion,
          'requestId': requestId ?? '',
          'success': false,
          'error': {'code': _errorCode(error), 'message': error.toString()},
        }),
      );
    }
  }

  /// Matches an answer from the receiver to the request that caused it.
  void _completeAck(Map<String, dynamic> command) {
    final requestId = command['requestId'];
    if (requestId is! int) return;
    final completer = _pendingAcks.remove(requestId);
    if (completer == null || completer.isCompleted) return;
    completer.complete(
      EventAck(
        name: command['event'] as String? ?? '',
        success: command['success'] == true,
        message: command['message'] as String?,
      ),
    );
  }

  Future<Map<String, Object?>> _execute(
    String type,
    Map<String, dynamic> payload,
  ) async {
    switch (type) {
      case CommandTypes.capabilities:
        return cameraService.capabilities();
      case CommandTypes.streamStats:
        final stats = await cameraService.streamStats();
        final battery = await BatteryStatusService.read();
        return {...stats, if (battery != null) 'battery': battery.toJson()};
      case CommandTypes.switchCamera:
        final lens = switch (payload['lens']) {
          'front' => 'front',
          'back' => 'back',
          _ => throw const FormatException('lens 必须是 front 或 back。'),
        };
        await cameraService.setLens(lens);
        return cameraService.capabilities();
      case CommandTypes.setMacro:
        await cameraService.setMacroEnabled(payload['enabled'] == true);
        return cameraService.capabilities();
      case CommandTypes.setResolution:
        final preset = payload['preset'] as String? ?? '';
        if (resolveResolutionPreset(preset) == null) {
          throw const FormatException('未知分辨率档位。');
        }
        await cameraService.setResolution(preset);
        return cameraService.capabilities();
      case CommandTypes.setOrientation:
        final orientation = switch (payload['orientation']) {
          'portrait' => AppOrientation.portrait,
          'landscape' => AppOrientation.landscape,
          _ => throw const FormatException(
            'orientation 必须是 portrait 或 landscape。',
          ),
        };
        await onOrientationRequest(orientation);
        return cameraService.capabilities();
      case CommandTypes.setFlash:
        await cameraService.setFlash(payload['mode'] as String? ?? 'off');
        return {'mode': payload['mode']};
      case CommandTypes.refocusAndLock:
        return cameraService.refocusAndLock();
      case CommandTypes.capture:
        final capture = await cameraService.capture();
        return {
          'fileName': capture.name,
          if (payload['returnImage'] == true)
            'imageBase64': base64Encode(capture.bytes),
        };
      case CommandTypes.ping:
        return {'receivedAt': DateTime.now().toUtc().toIso8601String()};
      case CommandTypes.startStream:
        final offer = payload['sdp'] as String?;
        if (offer == null || offer.isEmpty) {
          throw const FormatException('缺少 WebRTC offer SDP。');
        }
        return cameraService.startStream(offer);
      case CommandTypes.stopStream:
        await cameraService.stopStream();
        return {'streaming': false};
      default:
        throw UnsupportedError('不支持的命令：$type');
    }
  }

  String _errorCode(Object error) => switch (error) {
    FormatException() => 'protocol.payload.invalid',
    UnsupportedError() => 'protocol.command.unsupported',
    StateError() => 'camera.state.invalid',
    _ => 'internal.error',
  };

  Future<void> stop() async {
    for (final client in _clients.toList()) {
      await client.close();
    }
    _clients.clear();
    await _server?.close(force: true);
    _server = null;
  }
}
