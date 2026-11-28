import 'package:ant_mobile_camera_sender/src/camera/camera_formats_service.dart';
import 'package:ant_mobile_camera_sender/src/camera/camera_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('分辨率档位', () {
    test('设备只报奇数尺寸时也给出标准档位名', () {
      // 这是一台真实设备的返回：短边有 144、288、432、576、720、1080、1440
      // 等不规则值，旧的名字算法会把它们算成 14p、29p、43p 这样的名字。
      final formats = [
        const CameraFormat(176, 144),
        const CameraFormat(320, 288),
        const CameraFormat(480, 432),
        const CameraFormat(640, 576),
        const CameraFormat(1280, 720),
        const CameraFormat(1920, 1080),
        const CameraFormat(2560, 1440),
      ];

      final presets = buildResolutionPresets(formats);

      final names = presets.map((preset) => preset.name).toList();
      expect(names, isNot(contains('14p')));
      expect(names, isNot(contains('29p')));
      expect(names, isNot(contains('43p')));
      expect(names, contains('720p'));
      expect(names, contains('1080p'));
      expect(names, contains('1440p'));
    });

    test('每个档位只出现一次', () {
      final formats = [
        const CameraFormat(640, 480),
        const CameraFormat(1280, 720),
        const CameraFormat(1920, 1080),
        const CameraFormat(1920, 1200),
      ];

      final names =
          buildResolutionPresets(formats).map((preset) => preset.name).toList();

      expect(names.toSet().length, names.length);
    });

    test('档位按从小到大排列', () {
      final formats = [
        const CameraFormat(3840, 2160),
        const CameraFormat(1280, 720),
        const CameraFormat(1920, 1080),
      ];

      final presets = buildResolutionPresets(formats);

      for (var i = 1; i < presets.length; i++) {
        expect(
          presets[i].height,
          greaterThanOrEqualTo(presets[i - 1].height),
          reason: '档位必须从小到大排列',
        );
      }
    });

    test('同一档位里选最接近 16 比 9 的尺寸', () {
      // 1080p 这一档里有一个方形尺寸和一个 16 比 9 的尺寸，方形那个不能赢。
      final formats = [
        const CameraFormat(1440, 1080),
        const CameraFormat(1920, 1080),
      ];

      final presets = buildResolutionPresets(formats);
      final preset = presets.firstWhere((item) => item.name == '1080p');

      expect(preset.width, 1920);
      expect(preset.height, 1080);
    });

    test('设备不支持某档位时不显示该档位', () {
      final formats = [
        const CameraFormat(640, 480),
        const CameraFormat(1280, 720),
      ];

      final names =
          buildResolutionPresets(formats).map((preset) => preset.name).toList();

      expect(names, contains('480p'));
      expect(names, contains('720p'));
      expect(names, isNot(contains('1080p')));
      expect(names, isNot(contains('4K')));
    });

    test('设备没有报任何尺寸时得到空列表', () {
      expect(buildResolutionPresets(const []), isEmpty);
    });

    test('4K 档位用 4K 这个名字', () {
      final formats = [
        const CameraFormat(3840, 2160),
      ];

      final presets = buildResolutionPresets(formats);

      expect(presets.single.name, '4K');
      expect(presets.single.width, 3840);
      expect(presets.single.height, 2160);
    });
  });
}
