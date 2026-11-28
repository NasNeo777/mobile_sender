# 手机平台配置

## Android

生成平台工程后，在 `android/app/src/main/AndroidManifest.xml` 的 `<manifest>` 中添加：

```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-permission android:name="android.permission.INTERNET" />
<uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
<uses-permission android:name="android.permission.ACCESS_WIFI_STATE" />
<uses-permission android:name="android.permission.CHANGE_WIFI_MULTICAST_STATE" />
```

首个兼容版本以 Android SDK 24 及以上为目标。正式发布时使用 HTTPS/WSS；局域网调试阶段若使用明文 WebSocket，需要按 Android 网络安全配置显式允许。

## iOS

在 `ios/Runner/Info.plist` 添加：

```xml
<key>NSCameraUsageDescription</key>
<string>用于把本机摄像头画面传送到已连接的 Windows 设备。</string>
<key>NSLocalNetworkUsageDescription</key>
<string>用于在局域网中发现并连接 Ant Mobile Camera Windows 接收端。</string>
<key>NSBonjourServices</key>
<array>
  <string>_antcamera._tcp</string>
</array>
```

当前代码只采集无声视频，因此不申请麦克风权限。若后续增加音频，必须同步添加 `NSMicrophoneUsageDescription`。

## iOS 构建

iOS 真机包必须在 macOS/Xcode 中完成签名。Windows 端可以开发 Flutter/Dart 共享代码，但不能生成正式 iOS 安装包。

