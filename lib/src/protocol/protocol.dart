const String protocolVersion = '1.0';
const int discoveryPort = 45888;
const String discoveryMulticastAddress = '224.0.0.167';
const int controlPort = 45889;

abstract final class CommandTypes {
  static const String capabilities = 'device.getCapabilities';
  static const String switchCamera = 'camera.switch';
  static const String setMacro = 'camera.setMacro';
  static const String setResolution = 'camera.setResolution';
  static const String setOrientation = 'camera.setOrientation';
  static const String capture = 'camera.capture';
  static const String setFlash = 'camera.setFlash';
  static const String refocusAndLock = 'camera.refocusAndLock';
  static const String startStream = 'stream.start';
  static const String stopStream = 'stream.stop';
  static const String streamStats = 'stream.stats';
  static const String ping = 'ping';
}

/// The message type the phone uses to push an event to the receiver. It
/// travels over the same control socket as the command results.
abstract final class EventTypes {
  static const String notify = 'event.notify';
  static const String ack = 'event.ack';
}

/// The events the phone can push to the receiver.
abstract final class EventNames {
  /// The phone asks the computer to save the current frame.
  static const String saveFrame = 'frame.save';
}
