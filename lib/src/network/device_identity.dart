import 'dart:io';
import 'dart:math';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DeviceIdentity {
  const DeviceIdentity({
    required this.id,
    required this.name,
    required this.platform,
  });

  final String id;
  final String name;
  final String platform;

  static Future<DeviceIdentity> load() async {
    final preferences = SharedPreferencesAsync();
    var id = await preferences.getString('device_id');
    if (id == null) {
      final random = Random.secure();
      id = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      await preferences.setString('device_id', id);
    }

    final plugin = DeviceInfoPlugin();
    if (Platform.isAndroid) {
      final info = await plugin.androidInfo;
      return DeviceIdentity(
        id: id,
        name: '${info.brand} ${info.model}',
        platform: 'android',
      );
    }
    final info = await plugin.iosInfo;
    return DeviceIdentity(
      id: id,
      name: info.name.isEmpty ? info.modelName : info.name,
      platform: 'ios',
    );
  }
}
