# Ant Mobile Camera Sender

Android/iOS 摄像头推流端，使用 Flutter 开发。本仓库只包含手机端代码，与 Windows 拉流端保持独立 Git 历史。

## 当前实现

- 初始化前后摄像头并显示预览。
- 提供低、推荐、最高三个分辨率档位。
- 初始化后强制把镜头倍率设置为 `1.0x`，不暴露变焦命令。
- UDP `45888` 局域网发现。
- WebSocket `45889/control` 控制通道。
- 支持能力查询、切镜头、切分辨率、拍照和闪光灯命令。

WebRTC/H.264 推流将在控制和相机状态机稳定后接入。

## 生成平台工程

安装 Flutter stable 后，在本目录执行一次：

```powershell
flutter create --platforms=android,ios --org com.ant.mobilecamera --project-name ant_mobile_camera_sender .
flutter pub get
flutter run
```

`flutter create` 会补齐尚未提交的 Android/iOS 宿主工程。生成后需按 `docs/PLATFORM_SETUP.md` 添加权限说明。

