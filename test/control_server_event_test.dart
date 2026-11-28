import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ant_mobile_camera_sender/src/network/control_server.dart';
import 'package:ant_mobile_camera_sender/src/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ant_mobile_camera_sender/src/camera/camera_service.dart';

void main() {
  test('the receiver answer completes the phone request', () async {
    final server = ControlServer(
      CameraService(),
      onOrientationRequest: (_) async {},
    );
    await server.start();

    // A stand in for the receiver: it answers the pushed event with an ack.
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:$controlPort/control',
    );
    while (server.clientCount == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final received = Completer<Map<String, dynamic>>();
    socket.listen((message) {
      final data = jsonDecode(message as String) as Map<String, dynamic>;
      if (data['type'] == EventTypes.notify && !received.isCompleted) {
        received.complete(data);
        socket.add(
          jsonEncode({
            'type': EventTypes.ack,
            'protocolVersion': protocolVersion,
            'event': data['event'],
            'requestId': data['requestId'],
            'success': true,
            'message': 'saved.png',
          }),
        );
      }
    });

    final ack = await server.notify(EventNames.saveFrame);
    expect(ack, isNotNull);
    expect(ack!.success, isTrue);
    expect(ack.message, 'saved.png');
    expect(ack.name, EventNames.saveFrame);

    final request = await received.future;
    expect(request['event'], EventNames.saveFrame);
    expect(request['protocolVersion'], protocolVersion);

    await socket.close();
    await server.stop();
  });

  test('a failed answer is reported as a failure', () async {
    final server = ControlServer(
      CameraService(),
      onOrientationRequest: (_) async {},
    );
    await server.start();

    final socket = await WebSocket.connect(
      'ws://127.0.0.1:$controlPort/control',
    );
    while (server.clientCount == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    socket.listen((message) {
      final data = jsonDecode(message as String) as Map<String, dynamic>;
      if (data['type'] == EventTypes.notify) {
        socket.add(
          jsonEncode({
            'type': EventTypes.ack,
            'protocolVersion': protocolVersion,
            'event': data['event'],
            'requestId': data['requestId'],
            'success': false,
            'message': '还没有收到画面，无法保存。',
          }),
        );
      }
    });

    final ack = await server.notify(EventNames.saveFrame);
    expect(ack, isNotNull);
    expect(ack!.success, isFalse);
    expect(ack.message, '还没有收到画面，无法保存。');

    await socket.close();
    await server.stop();
  });
}
