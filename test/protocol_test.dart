import 'package:ant_mobile_camera_sender/src/protocol/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('wire protocol constants stay stable', () {
    expect(protocolVersion, '1.0');
    expect(discoveryPort, 45888);
    expect(discoveryMulticastAddress, '224.0.0.167');
    expect(controlPort, 45889);
  });
}
