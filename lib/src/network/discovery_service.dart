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
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final interface in interfaces) {
      for (final address in interface.addresses) {
        final value = address.address.split('%').first;
        if (address.isLoopback ||
            value == InternetAddress.anyIPv4.address ||
            value.startsWith('169.254.')) {
          continue;
        }
        addresses.add(value);
      }
    }
    return addresses.toList()..sort((left, right) {
      final leftPrivate = _isPrivateIpv4(left);
      final rightPrivate = _isPrivateIpv4(right);
      if (leftPrivate != rightPrivate) return leftPrivate ? -1 : 1;
      return left.compareTo(right);
    });
  }

  /// Keeps Wi-Fi/hotspot addresses ahead of public or carrier addresses in
  /// the UI. All usable addresses are still returned as a fallback.
  static bool _isPrivateIpv4(String value) {
    final octets = value.split('.').map(int.tryParse).toList();
    if (octets.length != 4 || octets.any((part) => part == null)) return false;
    final first = octets[0]!;
    final second = octets[1]!;
    return first == 10 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168);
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
    final multicastGroup = InternetAddress(discoveryMulticastAddress);
    for (final interface in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    )) {
      try {
        socket.joinMulticast(multicastGroup, interface);
      } on Object {
        // A VPN or virtual adapter may reject multicast. Other interfaces and
        // unicast discovery remain available.
      }
    }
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
