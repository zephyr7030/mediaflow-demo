# Flutter 客户端 (`client/`)

多平台短视频流与音频客户端实现（已验证 Android / Windows；iOS 仅保留兼容配置，未经设备验收）。

完整启动、服务端配合与设计说明见仓库根目录 [README.md](../README.md)。

```bash
flutter pub get
flutter analyze
flutter test
flutter run --profile -d windows --dart-define=API_BASE_URL=http://127.0.0.1:8090
```
