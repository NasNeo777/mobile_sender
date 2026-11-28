import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../app_orientation.dart';
import '../camera/camera_service.dart';
import '../protocol/protocol.dart';

class ControlServer {
  ControlServer(this.cameraService, {required this.onOrientationRequest});

  final CameraService cameraService;

  /// Applies a direction change through the same path as the on-screen button.
  final Future<void> Function(AppOrientation orientation) onOrientationRequest;
  HttpServer? _server;
  final Set<WebSocket> _clients = {};

  int get clientCount => _clients.length;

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
          ..write(jsonEncode({'status': 'ok', 'protocolVersion': protocolVersion}));
        await request.response.close();
        continue;
      }
      if (request.uri.path != '/control' || !WebSocketTransformer.isUpgradeRequest(request)) {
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
      if (rawMessage is! String) throw const FormatException('只接受 JSON 文本消息。');
      final command = jsonDecode(rawMessage);
      if (command is! Map<String, dynamic>) throw const FormatException('消息必须是 JSON 对象。');
      requestId = command['requestId'] as String?;
      if (requestId == null || requestId.isEmpty) throw const FormatException('缺少 requestId。');
      if (command['protocolVersion'] != protocolVersion) throw const FormatException('协议版本不兼容。');

      final payload = command['payload'] is Map<String, dynamic>
          ? command['payload'] as Map<String, dynamic>
          : <String, dynamic>{};
      final result = await _execute(command['type'] as String? ?? '', payload);
      socket.add(jsonEncode({
        'type': 'command.result',
        'protocolVersion': protocolVersion,
        'requestId': requestId,
        'success': true,
        'payload': result,
      }));
    } on Object catch (error) {
      socket.add(jsonEncode({
        'type': 'command.result',
        'protocolVersion': protocolVersion,
        'requestId': requestId ?? '',
        'success': false,
        'error': {'code': _errorCode(error), 'message': error.toString()},
      }));
    }
  }

  Future<Map<String, Object?>> _execute(
    String type,
    Map<String, dynamic> payload,
  ) async {
    switch (type) {
      case CommandTypes.capabilities:
        return cameraService.capabilities();
      case CommandTypes.switchCamera:
        final lens = switch (payload['lens']) {
          'front' => 'front',
          'back' => 'back',
          _ => throw const FormatException('lens 必须是 front 或 back。'),
        };
        await cameraService.setLens(lens);
        return cameraService.capabilities();
      case CommandTypes.setResolution:
        final preset = ResolutionChoice.values
            .where((value) => value.name == payload['preset'])
            .firstOrNull;
        if (preset == null) throw const FormatException('未知分辨率档位。');
        await cameraService.setResolution(preset);
        return cameraService.capabilities();
      case CommandTypes.setOrientation:
        final orientation = switch (payload['orientation']) {
          'portrait' => AppOrientation.portrait,
          'landscape' => AppOrientation.landscape,
          _ => throw const FormatException('orientation 必须是 portrait 或 landscape。'),
        };
        await onOrientationRequest(orientation);
        return cameraService.capabilities();
      case CommandTypes.setFlash:
        await cameraService.setFlash(payload['mode'] as String? ?? 'off');
        return {'mode': payload['mode']};
      case CommandTypes.capture:
        final capture = await cameraService.capture();
        return {
          'fileName': capture.name,
          if (payload['returnImage'] == true) 'imageBase64': base64Encode(capture.bytes),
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

