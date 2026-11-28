const String protocolVersion = '1.0';
const int discoveryPort = 45888;
const int controlPort = 45889;

abstract final class CommandTypes {
  static const String capabilities = 'device.getCapabilities';
  static const String switchCamera = 'camera.switch';
  static const String setResolution = 'camera.setResolution';
  static const String setOrientation = 'camera.setOrientation';
  static const String capture = 'camera.capture';
  static const String setFlash = 'camera.setFlash';
  static const String startStream = 'stream.start';
  static const String stopStream = 'stream.stop';
  static const String ping = 'ping';
}

