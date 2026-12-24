# 一种 Flutter 多平台的短视频流实现

基于 Flutter（Android / Windows）与 FastAPI + SQLite 的多平台短视频流与音频播放实现，包含播放控制器生命周期协调、互动状态单一数据源、弱网自适应降档与整段缓存。

## 平台状态

- **Android**（已验证 Android 17 真机）：竖屏视频流、1 槽位预加载、点赞/评论/详情状态同步、弱网 `720p -> 360p` 自动降档与恢复、整段磁盘缓存、短时退后台音频播放与系统媒体控制（锁屏连续 10 分钟、暂停 5 分钟后通知栏恢复的长时挂机未执行）。
- **Windows**（已验证 Windows 11）：`fvp` 视频后端、与手机共用同一套布局、鼠标滚轮单格切换、键盘快捷键（`↑` `↓` 切换、空格 播放/暂停、`←` `→` 快退/快进 5 秒）、失焦继续播放与最小化暂停。首期不含桌面音频。
- **界面**：顶部“视频 / 音频”，底部“首页 / 消息 / 我的”。播放、点赞、评论、详情、清晰度和语言设置可用；其余入口仅展示布局，点击提示“Demo 暂不支持”，消息与个人数据为示例。
- **iOS**：**未经编译与设备验收**（仅保留平台守卫与 `Info.plist` `UIBackgroundModes: audio` 配置）。

---

## 目录结构

```text
├── client/                  # Flutter 客户端（Android / Windows）
├── server/                  # FastAPI + SQLite 服务端
├── scripts/
│   ├── generate_samples.py  # FFmpeg 合成测试视频（720p/360p）与音频
│   ├── export_offline_demo.py # 导出离线演示包所需数据
│   └── run_android_perf.ps1 # Android profile 模式 50 次滑动性能测量脚本
└── docs/
    ├── architecture.md      # 架构与状态约束
    ├── decisions.md         # 设计取舍记录
    └── performance.md       # 正常频率与降频模拟实测数据
```

---

## 本地运行

依赖：Python **3.11+**（推荐 3.13）、FFmpeg（含 `libx264` 与 `aac`）、Flutter **3.50.4**（Windows 构建需开启开发者模式并安装 VS 2022 C++ 生成工具）。

### 1. 启动服务端

```bash
python -m venv server/.venv
# Windows PowerShell:
server\.venv\Scripts\Activate.ps1
pip install -r server/requirements.txt

# 生成本地测试媒体，写入 30 条视频 + 3 条音频，以及示例点赞和评论（可重复执行）
python scripts/generate_samples.py
cd server
python -m app.seed

# 读取 server/.env 中的 HOST 与 PORT 启动（默认 127.0.0.1:8090）
python -m app.main
```

### 2. 启动客户端

服务端返回相对媒体路径（`/media/...`），客户端通过 `--dart-define=API_BASE_URL=...` 指定服务地址：

```bash
cd client

# Windows 桌面
flutter run --profile -d windows --dart-define=API_BASE_URL=http://127.0.0.1:8090

# Android 真机（先执行 adb reverse tcp:8090 tcp:8090）
flutter run --profile -d <device> --dart-define=API_BASE_URL=http://127.0.0.1:8090

# Android 模拟器
flutter run --profile --dart-define=API_BASE_URL=http://10.0.2.2:8090
```

> Android `debug` 与 `profile` 仅对 `127.0.0.1` 和 `10.0.2.2` 放开明文 HTTP；`release` 只对手机本机 `127.0.0.1` 放开，其余地址要求 HTTPS。

#### 离线演示包

[Releases](../../releases) 中的安装包自带测试视频和示例数据，无需服务端。包内由 `lib/core/offline_server.dart` 在本机回环地址提供与 FastAPI 相同的接口，点赞和评论只保留到应用关闭。自行打包（先完成上面的测试媒体生成）：

```bash
server/.venv/Scripts/python scripts/export_offline_demo.py
cd client
flutter build apk --release --target-platform android-arm64 --dart-define=OFFLINE_DEMO=true
flutter build windows --release --dart-define=OFFLINE_DEMO=true
```

### 3. 测试

```bash
cd server && pytest -v
cd client && flutter analyze && flutter test
```

---

## 核心设计要点

- **非阻塞播放协调（`PlaybackCoordinator`）**：槽位分配与释放串行排队（活跃播放器数量按释放完成严格 `<= 2`），慢网 `initialize()` 移出队列外执行；滑离、进详情、切页、退后台时同步立即暂停旧视频（零串播），滑入仍在初始化中的预加载槽位时原地转正不重载。
- **滑动期间不碰播放器**：释放一个 Android 播放器会占用主线程约 30 ms。旧播放器先暂停并保留最后一帧，等画面停稳后再释放和预加载，避免翻页途中掉帧。
- **高频进度局部重绘**：10 Hz 播放进度通过独立 `ValueListenable<ProgressState>` 驱动 `CustomPainter` 进度条，播放期不触发信息流整页重建。
- **互动状态一致性（`MediaRepository`）**：按媒体 ID 共享数据；点赞采用幂等 `PUT` / `DELETE`，区分期望状态与已确认状态并按单视频串行提交；评论 `client_id` 绑定草稿内容签名，重发去重且修改文案不丢。
- **弱网与缓存**：封面优先；当前视频稳定播放后再启动后续磁盘预缓存，缓冲时取消后台预缓存让出带宽；断网报错后按有界退避自动重连并恢复原播放进度。

详细说明见 [docs/architecture.md](docs/architecture.md)、[docs/decisions.md](docs/decisions.md)、[docs/performance.md](docs/performance.md)。

## 说明与协议

- `X-Demo-User` 仅为客户端本地生成的匿名 UUID，不构成身份认证。
- 本仓库代码由 AI 辅助编写，方向把控、方案修订、代码审查与真机验收由仓库维护者完成。
- 开源协议：[MIT](LICENSE)。
