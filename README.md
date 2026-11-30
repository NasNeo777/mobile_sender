<div align="center">

<img src="assets/brand/app-icon-master.png" width="112" alt="Ant Camera 图标" />

# Ant Camera · 手机采集端

**让闲置手机成为一台稳定、清晰、可远程控制的局域网摄像机。**

Android / iOS · Flutter · WebRTC · VP8

![Version](https://img.shields.io/badge/version-2.0.0-2bb7a9?style=flat-square)
![Flutter](https://img.shields.io/badge/Flutter-stable-55c5f1?style=flat-square&logo=flutter&logoColor=white)
![Platform](https://img.shields.io/badge/platform-Android%20%7C%20iOS-181b20?style=flat-square)
![Protocol](https://img.shields.io/badge/protocol-1.0-2bb7a9?style=flat-square)

</div>

---

> 配套项目：[Ant Camera · Windows 接收端](https://github.com/NasNeo777/windows_receiver) — 自动发现手机、接收实时画面、远程控制并接入 HALCON。

Ant Camera 手机采集端负责调用手机摄像头，将实时画面通过局域网低延迟传送到 Windows。连接后，镜头、方向、分辨率、补光和拍照都可以由电脑统一控制，手机只需专注做好一件事：稳定地采集画面。

它适合机器视觉取景、桌面俯拍、实验记录、零件检查、移动监控，以及任何需要把手机摄像头快速接入电脑的场景。

## 为什么是 Ant Camera

| 特色 | 说明 |
|---|---|
| **开机即取景** | 深色全屏相机界面，状态清晰，不用在手机上反复配置 |
| **局域网自动发现** | 与电脑处于同一网络即可被发现，无需输入复杂地址 |
| **低延迟实时视频** | 使用 WebRTC / VP8 传输，适合持续观察与交互操作 |
| **真实分辨率反馈** | 自动读取设备支持的采集尺寸，并向电脑报告实际生效尺寸 |
| **固定 1.0× 光学倍率** | 避免误触变焦导致视野和标定关系变化，画面更可控 |
| **横竖屏可锁定** | 不依赖系统自动旋转，可在手机或 Windows 端切换并记忆选择 |
| **远程拍照与保存** | 支持电脑遥控拍照，也可让电脑直接保存当前视频帧 |
| **持续工作友好** | 推流时保持屏幕唤醒，并向电脑上报电量和链路统计 |

## 一部手机，一条完整链路

```text
手机摄像头
   │
   ├── UDP 发现          让 Windows 自动找到设备
   ├── WebSocket 控制    镜头 / 方向 / 分辨率 / 补光 / 拍照
   └── WebRTC + VP8      低延迟实时画面
                            │
                         Windows 接收端
                            │
                 实时预览 / 保存 / HALCON
```

## 界面与交互

手机端采用沉浸式深色设计，让预览画面成为绝对主角。状态面板会显示：

- Windows 连接与视频发送状态；
- 当前前置 / 后置镜头；
- 实际采集分辨率与固定 `1.0×` 倍率；
- 当前横屏 / 竖屏模式；
- 电脑保存画面的结果反馈。

应用启动后会自动初始化摄像头、监听局域网发现并等待 Windows 连接。日常使用无需手动填写 IP。

## 快速开始

### 运行开发版本

项目使用 FVM 固定 Flutter stable：

```powershell
fvm flutter pub get
fvm flutter run
```

首次运行时，请允许相机、麦克风和局域网相关权限。手机与电脑需要连接到同一局域网；若路由器启用了 AP 隔离，设备可能无法互相发现。

### 构建 Android APK

仓库父目录包含中文路径，Flutter 的 Windows AOT snapshotter 在 Release 构建时可能错误编码路径。项目提供了脚本自动映射临时英文盘符，无需移动仓库：

```powershell
powershell -ExecutionPolicy Bypass -File .\tool\build_android.ps1 -Configuration Release
```

构建产物：

```text
build/app/outputs/flutter-apk/app-release.apk
```

构建 Debug 包时将 `Release` 改为 `Debug` 即可。

### iOS

iOS 真机构建需要 macOS、Xcode 和有效的 Apple 开发者签名。平台权限与配置说明见 [docs/PLATFORM_SETUP.md](docs/PLATFORM_SETUP.md)。

## 电脑可以控制什么

| 操作 | 行为 |
|---|---|
| 切换镜头 | 在前置与后置摄像头之间切换 |
| 切换方向 | 锁定竖屏或横屏采集 |
| 调整分辨率 | 从设备实际支持的尺寸中选择合适档位 |
| 重新对焦并锁定 | 在画面中心完成对焦与测光后保持稳定 |
| 控制补光 | 支持关闭、拍照闪光或常亮灯，具体取决于硬件能力 |
| 遥控拍照 | 捕获图像并将结果返回 Windows |
| 保存当前画面 | 通知 Windows 保存当前接收帧为 PNG |

> 手机端刻意不提供变焦入口，也不接受远程变焦命令。Windows 中的放大仅影响本地预览，不会改变手机镜头、原始分辨率或拍照结果。

## 项目结构

```text
lib/
├── main.dart                    # 应用界面与状态编排
└── src/
    ├── camera/                  # 摄像头、格式探测、拍照与 WebRTC
    ├── network/                 # 设备发现、控制服务、设备身份
    ├── platform/                # 保持唤醒与电量状态
    └── protocol/                # 跨端消息定义

android/                         # Android 平台配置
ios/                             # iOS 平台配置
test/                            # 协议、分辨率与控制事件测试
tool/build_android.ps1           # 中文路径安全构建脚本
```

## 验证

```powershell
fvm flutter analyze
fvm flutter test
```

通信消息使用 UTF-8 JSON，协议版本为 `1.0`。详细命令、事件和错误约定见 [docs/PROTOCOL.md](docs/PROTOCOL.md)。

---

<div align="center">

**Ant Camera** — 让手机镜头自然地成为电脑视觉系统的一部分。

</div>
