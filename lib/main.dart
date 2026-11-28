import 'dart:async';

import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'src/app_orientation.dart';
import 'src/camera/camera_service.dart';
import 'src/network/control_server.dart';
import 'src/network/device_identity.dart';
import 'src/network/discovery_service.dart';
import 'src/protocol/protocol.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    appVersion = (await PackageInfo.fromPlatform()).version;
  } on Object {
    // Keep the UI usable if platform package metadata is unavailable.
  }
  final orientation = await loadAppOrientation();
  await applyAppOrientation(orientation);
  runApp(AntCameraApp(initialOrientation: orientation));
}

String appVersion = '1.0.0';

const _orientationPreferenceKey = 'app_orientation';

Future<AppOrientation> loadAppOrientation() async {
  try {
    final preferences = await SharedPreferences.getInstance();
    final value = preferences.getString(_orientationPreferenceKey);
    return AppOrientation.values.firstWhere(
      (orientation) => orientation.name == value,
      orElse: () => AppOrientation.portrait,
    );
  } on Object {
    return AppOrientation.portrait;
  }
}

Future<void> persistAppOrientation(AppOrientation orientation) async {
  try {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_orientationPreferenceKey, orientation.name);
  } on Object {
    // The screen lock still works for this session if persistence is unavailable.
  }
}

class AntCameraApp extends StatefulWidget {
  const AntCameraApp({required this.initialOrientation, super.key});

  final AppOrientation initialOrientation;

  @override
  State<AntCameraApp> createState() => _AntCameraAppState();
}

class _AntCameraAppState extends State<AntCameraApp> {
  late AppOrientation _orientation = widget.initialOrientation;

  /// The single place the direction changes. The orientation button and the
  /// remote control command both call this, so they never diverge.
  Future<void> setOrientation(AppOrientation orientation) async {
    if (orientation == _orientation) return;
    await applyAppOrientation(orientation);
    if (mounted) setState(() => _orientation = orientation);
    await persistAppOrientation(orientation);
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Ant Mobile Camera',
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.dark,
    darkTheme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: const ColorScheme.dark(
        primary: Color(0xff2aae9b),
        surface: Color(0xff111418),
        onSurface: Color(0xfff4f5f3),
        error: Color(0xffff6b62),
      ),
      scaffoldBackgroundColor: const Color(0xff080a0c),
      useMaterial3: true,
    ),
    home: CameraHomePage(
      orientation: _orientation,
      onOrientationChanged: setOrientation,
      onOrientationRequest: setOrientation,
    ),
  );
}

class CameraHomePage extends StatefulWidget {
  const CameraHomePage({
    required this.orientation,
    required this.onOrientationChanged,
    required this.onOrientationRequest,
    super.key,
  });

  final AppOrientation orientation;
  final ValueChanged<AppOrientation> onOrientationChanged;

  /// Used by the remote control command so it drives the same path as the
  /// on-screen orientation button.
  final Future<void> Function(AppOrientation orientation) onOrientationRequest;

  @override
  State<CameraHomePage> createState() => _CameraHomePageState();
}

class _CameraHomePageState extends State<CameraHomePage>
    with WidgetsBindingObserver {
  final CameraService _camera = CameraService();
  DiscoveryService? _discovery;
  ControlServer? _control;
  String _status = '正在准备摄像头';
  String _localIp = '正在获取 IP…';
  Timer? _ipRefreshTimer;

  /// The message shown right under the save button after it was used.
  String? _saveNotice;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _camera.addListener(_refresh);
    // IP discovery is independent from camera and server startup. Starting it
    // here prevents an unrelated camera/bind failure from leaving the label at
    // “正在获取 IP…”, and also catches Wi-Fi that becomes ready moments later.
    unawaited(_refreshLocalIp());
    _ipRefreshTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_refreshLocalIp()),
    );
    unawaited(_start());
  }

  @override
  void didUpdateWidget(CameraHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orientation == widget.orientation) return;
    // Keep the camera direction in sync so the streamed frame matches the UI.
    unawaited(_syncCameraOrientation());
  }

  Future<void> _syncCameraOrientation() async {
    try {
      await _camera.setOrientation(widget.orientation);
    } on Object {
      // The camera may be unavailable; the UI orientation still applies.
    }
  }

  /// Drives the same path as the on-screen orientation button.
  Future<void> _requestOrientation(AppOrientation orientation) async {
    await widget.onOrientationRequest(orientation);
    await WidgetsBinding.instance.endOfFrame;
    // Use the requested value. widget.orientation can still refer to the old
    // widget while the parent's setState is waiting for a frame.
    await _camera.setOrientation(orientation);
  }

  /// Asks the computer to save the frame it is currently showing. The
  /// receiver owns the decoded frame, so the phone cannot write the file
  /// itself. The receiver answers with the outcome, so the phone reports
  /// what really happened.
  Future<void> _saveFrameOnComputer() async {
    final control = _control;
    if (control == null) {
      _setSaveNotice('电脑端还没有连接');
      return;
    }
    setState(() {
      _saving = true;
      _saveNotice = null;
    });
    try {
      final ack = await control.notify(EventNames.saveFrame);
      if (ack == null) {
        _setSaveNotice('电脑没有回应，请确认电脑端已连接');
      } else if (ack.success) {
        _setSaveNotice('电脑已保存画面');
      } else {
        _setSaveNotice(ack.message ?? '电脑保存失败');
      }
    } on Object catch (error) {
      _setSaveNotice('保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _setSaveNotice(String message) {
    if (!mounted) return;
    setState(() => _saveNotice = message);
  }

  Future<void> _start() async {
    try {
      final identity = await DeviceIdentity.load();
      final discovery = DiscoveryService(identity);
      final control = ControlServer(
        _camera,
        onOrientationRequest: _requestOrientation,
      );
      // Make the phone discoverable before camera initialization. Some camera
      // drivers take several seconds (or can stall while reopening), but that
      // must not prevent Windows from seeing the device or opening control.
      await discovery.start();
      _discovery = discovery;
      await control.start();
      _control = control;
      _setStatus('正在准备摄像头 · 可被 Windows 发现');

      // The sizes this device really supports are read before the camera
      // opens, so the first capture already uses a size the camera has.
      await _camera.loadDeviceFormats();
      await _camera.setOrientation(widget.orientation);
      await _camera.initialize();
      _setStatus('等待 Windows 连接');
    } on Object catch (error) {
      _setStatus(
        _discovery == null || _control == null
            ? '局域网服务不可用 · $error'
            : '摄像头不可用 · 仍可被发现 · $error',
      );
    }
  }

  void _setStatus(String value) {
    if (mounted) setState(() => _status = value);
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {
      if (_camera.isStreaming) _status = '正在传送画面';
    });
  }

  Future<void> _refreshLocalIp() async {
    try {
      final addresses = await DiscoveryService.localIpv4Addresses();
      if (mounted) {
        final value = addresses.isEmpty
            ? '未取得局域网 IP · 请检查 Wi-Fi'
            : addresses.join('  ·  ');
        if (value != _localIp) setState(() => _localIp = value);
      }
    } on Object catch (error) {
      if (mounted) {
        final value = 'IP 获取失败 · ${error.runtimeType}';
        if (value != _localIp) setState(() => _localIp = value);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshLocalIp());
      if (!_camera.isReady) unawaited(_camera.initialize());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ipRefreshTimer?.cancel();
    _camera.removeListener(_refresh);
    unawaited(_discovery?.stop());
    unawaited(_control?.stop());
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Landscape leaves little vertical room, so the save button and the
    // status panel sit next to each other instead of stacked.
    final compact = widget.orientation == AppOrientation.landscape;
    final saveButton = _SaveOnComputerButton(
      saving: _saving,
      notice: _saveNotice,
      onPressed: _saveFrameOnComputer,
    );
    final statusPanel = _StatusPanel(
      status: _status,
      streaming: _camera.isStreaming,
      lens: _camera.lens,
      resolution: _camera.resolution,
      captureWidth: _camera.captureWidth,
      captureHeight: _camera.captureHeight,
      localIp: _localIp,
    );

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          _buildPreview(),
          const _PreviewShade(),
          SafeArea(
            minimum: const EdgeInsets.fromLTRB(18, 12, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TopBar(
                  streaming: _camera.isStreaming,
                  orientation: widget.orientation,
                  onOrientationChanged: widget.onOrientationChanged,
                ),
                const Spacer(),
                if (compact)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: saveButton),
                      const SizedBox(width: 14),
                      Expanded(flex: 3, child: statusPanel),
                    ],
                  )
                else ...[
                  saveButton,
                  const SizedBox(height: 14),
                  statusPanel,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreview() {
    if (!_camera.isReady) {
      return ColoredBox(
        color: const Color(0xff080a0c),
        child: Center(
          child: Semantics(
            label: _camera.error ?? '正在初始化摄像头',
            child: const SizedBox.square(
              dimension: 28,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }
    return RTCVideoView(
      _camera.renderer,
      mirror: _camera.lens == 'front',
      // Windows shows the complete decoded frame with Uniform/Contain. Use
      // the same policy here so neither preview crops the camera field of
      // view and both sides show the same scene boundaries.
      objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
    );
  }
}

class _PreviewShade extends StatelessWidget {
  const _PreviewShade();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xff080a0c).withValues(alpha: 0.62),
            Colors.transparent,
            const Color(0xff080a0c).withValues(alpha: 0.82),
          ],
          stops: const [0, 0.38, 1],
        ),
      ),
    ),
  );
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.streaming,
    required this.orientation,
    required this.onOrientationChanged,
  });

  final bool streaming;
  final AppOrientation orientation;
  final ValueChanged<AppOrientation> onOrientationChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 30,
        height: 30,
        decoration: const BoxDecoration(
          color: Color(0xfff4f5f3),
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.center_focus_strong_rounded,
          size: 18,
          color: Color(0xff111418),
        ),
      ),
      const SizedBox(width: 10),
      const Text(
        'Ant Camera',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      const SizedBox(width: 8),
      Text(
        'v$appVersion',
        style: const TextStyle(fontSize: 12, color: Color(0xffb4b9bd)),
      ),
      const Spacer(),
      _OrientationButton(
        orientation: orientation,
        onChanged: onOrientationChanged,
      ),
      const SizedBox(width: 8),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xff111418).withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              streaming ? Icons.circle : Icons.circle_outlined,
              size: 10,
              color: streaming
                  ? const Color(0xff49c8b5)
                  : const Color(0xffa4a9ad),
            ),
            const SizedBox(width: 7),
            Text(
              streaming ? '直播中' : '待机',
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
    ],
  );
}

class _OrientationButton extends StatelessWidget {
  const _OrientationButton({
    required this.orientation,
    required this.onChanged,
  });

  final AppOrientation orientation;
  final ValueChanged<AppOrientation> onChanged;

  @override
  Widget build(BuildContext context) {
    final isPortrait = orientation == AppOrientation.portrait;
    final next = isPortrait
        ? AppOrientation.landscape
        : AppOrientation.portrait;
    final label = isPortrait ? '竖屏' : '横屏';

    return Tooltip(
      message: isPortrait ? '切换为横屏' : '切换为竖屏',
      child: Semantics(
        button: true,
        label: '$label模式，点击切换',
        child: Material(
          color: const Color(0xff111418).withValues(alpha: 0.82),
          borderRadius: BorderRadius.circular(99),
          child: InkWell(
            onTap: () => onChanged(next),
            borderRadius: BorderRadius.circular(99),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    isPortrait
                        ? Icons.stay_current_portrait_rounded
                        : Icons.stay_current_landscape_rounded,
                    size: 16,
                    color: const Color(0xff49c8b5),
                  ),
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A large, obvious control that asks the computer to save the frame it is
/// showing. The target is well above the 44 pt minimum so it can be pressed
/// without looking, and it carries an icon as well as a label so the purpose
/// survives a screen reader.
class _SaveOnComputerButton extends StatelessWidget {
  const _SaveOnComputerButton({
    required this.saving,
    required this.notice,
    required this.onPressed,
  });

  final bool saving;
  final String? notice;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          label: '让电脑保存当前画面',
          child: Material(
            color: const Color(0xff2aae9b),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              onTap: saving ? null : onPressed,
              borderRadius: BorderRadius.circular(16),
              child: SizedBox(
                height: 64,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (saving)
                      const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          valueColor: AlwaysStoppedAnimation(Color(0xff071b18)),
                        ),
                      )
                    else
                      const Icon(
                        Icons.desktop_windows_rounded,
                        size: 26,
                        color: Color(0xff071b18),
                      ),
                    const SizedBox(width: 12),
                    Text(
                      saving ? '正在保存…' : '让电脑保存画面',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: Color(0xff071b18),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (notice != null) ...[
          const SizedBox(height: 8),
          Text(
            notice!,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: const Color(0xffb4b9bd),
              fontSize: 13,
            ),
          ),
        ],
      ],
    );
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.status,
    required this.streaming,
    required this.lens,
    required this.resolution,
    required this.captureWidth,
    required this.captureHeight,
    required this.localIp,
  });

  final String status;
  final bool streaming;
  final String lens;
  final String resolution;
  final int captureWidth;
  final int captureHeight;
  final String localIp;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 16, 18, 17),
    decoration: BoxDecoration(
      color: const Color(0xff111418).withValues(alpha: 0.94),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: const Color(0xff34393e)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          status,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          '${lens == 'front' ? '前置镜头' : '后置镜头'}  ·  $captureLabel  ·  固定 1.0×',
          style: const TextStyle(fontSize: 14, color: Color(0xffb4b9bd)),
        ),
        const SizedBox(height: 5),
        Text(
          '本机 IP  $localIp  ·  控制端口 $controlPort',
          style: const TextStyle(fontSize: 13, color: Color(0xffb4b9bd)),
        ),
        const SizedBox(height: 5),
        Text(
          captureWidth > 0 && captureHeight > 0
              ? '实际采集 $captureWidth×$captureHeight'
              : '实际采集尺寸未知',
          style: const TextStyle(fontSize: 13, color: Color(0xff868d92)),
        ),
        if (!streaming) ...[
          const SizedBox(height: 5),
          const Text(
            '保持此页面开启，Windows 会自动发现本机。',
            style: TextStyle(fontSize: 13, color: Color(0xff868d92)),
          ),
        ],
      ],
    ),
  );

  /// The label follows the real capture size instead of the requested preset.
  ///
  /// The level comes from the size the sensor really delivered, so the panel
  /// never claims a level the picture does not have.
  String get captureLabel {
    if (captureWidth <= 0 || captureHeight <= 0) return '分辨率未知';
    final shorter = captureWidth < captureHeight ? captureWidth : captureHeight;
    if (shorter >= 2000) return '4K';
    if (shorter >= 1440) return '1440p';
    if (shorter >= 1080) return '1080p';
    if (shorter >= 720) return '720p';
    if (shorter >= 480) return '480p';
    return '$captureWidth×$captureHeight';
  }
}
