import 'package:flutter/services.dart';

/// The screen direction the app uses. The camera direction follows it so the
/// streamed frame matches what the user sees on the phone.
enum AppOrientation { portrait, landscape }

/// Applies the screen direction to the platform.
Future<void> applyAppOrientation(AppOrientation orientation) =>
    SystemChrome.setPreferredOrientations(switch (orientation) {
      AppOrientation.portrait => const [DeviceOrientation.portraitUp],
      AppOrientation.landscape => const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ],
    });
