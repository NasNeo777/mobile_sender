# Ant Mobile Camera Sender

Android/iOS 摄像头推流端，使用 Flutter 开发。本仓库只包含手机端代码，与 Windows 拉流端保持独立 Git 历史。

## 当前实现

- 初始化前后摄像头并显示预览。
- 提供低、推荐、最高三个分辨率档位。
- 初始化后强制把镜头倍率设置为 `1.0x`，不暴露变焦命令。
- UDP `45888` 局域网发现。
- WebSocket `45889/control` 控制通道。
- 支持能力查询、切镜头、切分辨率、拍照和闪光灯命令。
- 通过 WebRTC/VP8 向 Windows 低延迟推流。
- 可在应用内锁定横屏或竖屏，不跟随系统的自动旋转设置，并记住上次选择。
- 深色全屏相机界面、固定 1.0× 状态与自定义应用图标。

## Android 构建

项目父目录包含中文路径，Flutter 的 Windows AOT snapshotter 会错误编码 Release 路径。不要搬仓库，使用内置脚本临时映射纯英文盘符：

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\build_android.ps1 -Configuration Release
```

输出为 `build\app\outputs\flutter-apk\app-release.apk`。Debug 也可把参数改为 `Debug`。

## 生成平台工程

项目已由 FVM 固定 Flutter stable。日常开发使用：

```powershell
fvm flutter pub get
fvm flutter run
```

