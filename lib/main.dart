import 'dart:async';

import 'package:camera/camera.dart';
import 'package:material_ui/material_ui.dart';

import 'src/camera/camera_service.dart';
import 'src/network/control_server.dart';
import 'src/network/device_identity.dart';
import 'src/network/discovery_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AntCameraApp());
}

class AntCameraApp extends StatelessWidget {
  const AntCameraApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Ant Mobile Camera',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff0f766e)),
          useMaterial3: true,
        ),
        home: const CameraHomePage(),
      );
}

class CameraHomePage extends StatefulWidget {
  const CameraHomePage({super.key});

  @override
  State<CameraHomePage> createState() => _CameraHomePageState();
}

class _CameraHomePageState extends State<CameraHomePage> with WidgetsBindingObserver {
  final CameraService _camera = CameraService();
  DiscoveryService? _discovery;
  ControlServer? _control;
  String _status = '正在启动…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _camera.addListener(_refresh);
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      final identity = await DeviceIdentity.load();
      final discovery = DiscoveryService(identity);
      final control = ControlServer(_camera);
      await _camera.initialize();
      await discovery.start();
      await control.start();
      _discovery = discovery;
      _control = control;
      _setStatus('等待 Windows 连接 · ${identity.name}');
    } on Object catch (error) {
      _setStatus('启动失败：$error');
    }
  }

  void _setStatus(String value) {
    if (!mounted) return;
    setState(() => _status = value);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_camera.isReady) {
      unawaited(_camera.initialize());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _camera.removeListener(_refresh);
    unawaited(_discovery?.stop());
    unawaited(_control?.stop());
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(child: _buildPreview()),
              Container(
                width: double.infinity,
                color: const Color(0xff101828),
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_status, style: const TextStyle(color: Colors.white)),
                    const SizedBox(height: 6),
                    Text(
                      '${_camera.lens.name} · ${_camera.resolution.name} · 固定 1.0x',
                      style: const TextStyle(color: Color(0xff98a2b3)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );

  Widget _buildPreview() {
    final controller = _camera.controller;
    if (controller == null || !controller.value.isInitialized) {
      return Center(
        child: Text(
          _camera.error ?? '正在初始化摄像头…',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70),
        ),
      );
    }
    return Center(
      child: AspectRatio(
        aspectRatio: controller.value.aspectRatio,
        child: CameraPreview(controller),
      ),
    );
  }
}

