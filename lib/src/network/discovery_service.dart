import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../protocol/protocol.dart';
import 'device_identity.dart';

class DiscoveryService {
  DiscoveryService(this.identity);

  final DeviceIdentity identity;
  RawDatagramSocket? _socket;
  StreamSubscription<RawSocketEvent>? _subscription;

  /// Returns the usable IPv4 addresses currently assigned to the phone.
  static Future<List<String>> localIpv4Addresses() async {
    final addresses = <String>{};
    for (final interface in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    )) {
      for (final address in interface.addresses) {
        if (!address.isLoopback && !address.address.startsWith('169.254.')) {
          addresses.add(address.address);
        }
      }
    }
    return addresses.toList()..sort();
  }

  Future<void> start() async {
    if (_socket != null) return;
    final socket = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      discoveryPort,
      reuseAddress: true,
      reusePort: !Platform.isWindows,
    );
    socket.broadcastEnabled = true;
    _socket = socket;
    _subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      Datagram? datagram;
      while ((datagram = socket.receive()) != null) {
        _handle(socket, datagram!);
      }
    });
  }

  void _handle(RawDatagramSocket socket, Datagram datagram) {
    try {
      final request = jsonDecode(utf8.decode(datagram.data));
      if (request is! Map<String, dynamic> ||
          request['type'] != 'ant.discovery.request' ||
          request['protocolVersion'] != protocolVersion) {
        return;
      }
      final response = {
        'type': 'ant.discovery.response',
        'protocolVersion': protocolVersion,
        'requestId': request['requestId'],
        'device': {
          'id': identity.id,
          'name': identity.name,
          'platform': identity.platform,
          'controlPort': controlPort,
          'capabilities': [
            'camera',
            'capture',
            'flash',
            'control',
            'webrtc-vp8',
          ],
        },
      };
      socket.send(
        utf8.encode(jsonEncode(response)),
        datagram.address,
        datagram.port,
      );
    } on Object {
      // Ignore malformed and unrelated UDP datagrams.
    }
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    _socket?.close();
    _socket = null;
  }
}
