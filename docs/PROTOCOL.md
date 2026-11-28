# 手机端协议摘要

- 协议版本：`1.0`
- UDP 发现端口：`45888`
- WebSocket 控制地址：`ws://设备地址:45889/control`
- 发现请求类型：`ant.discovery.request`
- 发现响应类型：`ant.discovery.response`
- 控制命令：`device.getCapabilities`、`camera.switch`、`camera.setResolution`、`camera.setOrientation`、`camera.capture`、`camera.setFlash`、`stream.start`、`stream.stop`、`ping`
- 手机主动事件：`event.notify`，目前只有 `frame.save`，用来让电脑保存当前画面
- 事件回执：`event.ack`，`requestId` 为整数，手机用它配对请求与回执

手机不实现 `camera.setZoom`。每次初始化摄像头后都重新把倍率固定到 `1.0x`。

`device.getCapabilities` 的 `supportsStreamStats: true` 表示支持 `stream.stats`。
该命令返回发送、采集、远端接收反馈和候选连接的 WebRTC 统计，以及
`senderPolicy`（码率预算与平台是否接受）。统计不包含 IP 地址或 ICE 凭据。

