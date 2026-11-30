import Flutter
import UIKit
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // The capture sizes this device supports are read through a channel of
    // this app, because flutter_webrtc does not expose them.
    AntCameraFormats.register(
      messenger: engineBridge.applicationRegistrar.messenger()
    )

    // The screen is kept awake while the phone is streaming.
    AntKeepAwake.register(
      messenger: engineBridge.applicationRegistrar.messenger()
    )

    // Battery state is shown by the connected Windows receiver.
    AntBatteryStatus.register(
      messenger: engineBridge.applicationRegistrar.messenger()
    )
  }
}

/// Exposes the current battery level and charging state to Dart.
enum AntBatteryStatus {

  private static let channelName = "com.ant.mobilecamera/ant_battery_status"

  static func register(messenger: FlutterBinaryMessenger) {
    UIDevice.current.isBatteryMonitoringEnabled = true
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "getStatus" else {
        result(FlutterMethodNotImplemented)
        return
      }

      let device = UIDevice.current
      let level = device.batteryLevel < 0
        ? -1
        : Int((device.batteryLevel * 100).rounded())
      let state: String
      switch device.batteryState {
      case .charging: state = "charging"
      case .full: state = "full"
      case .unplugged: state = "discharging"
      default: state = "unknown"
      }
      result(["level": level, "state": state])
    }
  }
}

/// Keeps the screen awake while the phone is streaming.
///
/// The screen timeout would pause the camera capture and break the stream, so
/// the idle timer is disabled while the stream runs.
enum AntKeepAwake {

  private static let channelName = "com.ant.mobilecamera/ant_keep_awake"

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setKeepAwake":
        let enabled = (call.arguments as? Bool) ?? false
        // The idle timer has to be touched on the main thread.
        if Thread.isMainThread {
          UIApplication.shared.isIdleTimerDisabled = enabled
        } else {
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
          }
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

/// Exposes the resolutions the camera of this device actually supports.
///
/// flutter_webrtc does not expose the capture formats, so the app asks the
/// platform directly. The list is built from the formats the back and the
/// front camera report, which is the only way to know which sizes can really
/// be captured on this phone.
enum AntCameraFormats {

  private static let channelName = "com.ant.mobilecamera/ant_camera_formats"

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "supportedResolutions":
        result(supportedResolutions())
      case "cameraDevices":
        result(cameraDevices())
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// Camera IDs are the same AVCaptureDevice unique IDs consumed by
  /// flutter_webrtc's getUserMedia deviceId constraint. A macro option is
  /// offered only for an autofocus-capable ultra-wide camera.
  private static func cameraDevices() -> [[String: Any]] {
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [
        .builtInWideAngleCamera,
        .builtInTelephotoCamera,
        .builtInUltraWideCamera,
        .builtInDualCamera,
        .builtInDualWideCamera,
        .builtInTripleCamera,
      ],
      mediaType: .video,
      position: .unspecified
    )
    return discovery.devices.map { device in
      let type: String
      switch device.deviceType {
      case .builtInUltraWideCamera: type = "ultraWide"
      case .builtInTelephotoCamera: type = "telephoto"
      case .builtInDualCamera: type = "dual"
      case .builtInDualWideCamera: type = "dualWide"
      case .builtInTripleCamera: type = "triple"
      default: type = "wide"
      }
      return [
        "id": device.uniqueID,
        "label": device.localizedName,
        "position": device.position == .front ? "front" : "back",
        "type": type,
        "supportsMacro": device.position == .back &&
          device.deviceType == .builtInUltraWideCamera &&
          device.isFocusModeSupported(.autoFocus),
      ]
    }
  }

  /// The sizes the device cameras support, largest first.
  ///
  /// The sensor frame is always landscape, so a size is only reported once
  /// and the app turns it into the screen direction it needs.
  private static func supportedResolutions() -> [[String: Any]] {
    var seen = Set<Int>()
    var entries: [(width: Int, height: Int)] = []

    for position in [AVCaptureDevice.Position.back, AVCaptureDevice.Position.front] {
      guard let device = camera(position: position) else { continue }

      for format in device.formats {
        let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let width = Int(dimensions.width)
        let height = Int(dimensions.height)
        if width <= 0 || height <= 0 { continue }

        // The sensor only produces landscape frames. A format that is already
        // portrait is the same size turned around and must not be reported
        // twice.
        let landscapeWidth = max(width, height)
        let landscapeHeight = min(width, height)
        let key = landscapeWidth * 10000 + landscapeHeight
        guard !seen.contains(key) else { continue }
        seen.insert(key)

        entries.append((width: landscapeWidth, height: landscapeHeight))
      }
    }

    entries.sort {
      if $0.width != $1.width { return $0.width > $1.width }
      return $0.height > $1.height
    }

    return entries.map { ["width": $0.width, "height": $0.height] }
  }

  private static func camera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: [
        .builtInWideAngleCamera,
        .builtInTelephotoCamera,
        .builtInUltraWideCamera,
        .builtInDualCamera,
        .builtInDualWideCamera,
        .builtInTripleCamera,
      ],
      mediaType: .video,
      position: position
    )
    return discovery.devices.first
  }
}
