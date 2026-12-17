# 浙大充电桩 App

Flutter 客户端：真实 GPS（WGS-84→GCJ-02）、最近有空位自动选站、站点搜索、3D/2D 回差、精密导航、收藏与推送订阅。

## 本地运行

```bash
flutter pub get
flutter devices
flutter run -d emulator-5554 \
  --dart-define=API_BASE_URL=http://10.0.2.2:8000
```

不传 `API_BASE_URL` 也能启动，但数据来自 `assets/data/snapshot.json`（顶栏是「快照」且很快显示过期），不能拿到实时插口状态。

iOS 模拟器把地址换成 `http://127.0.0.1:8000`；Android release 必须用 HTTPS。

调试通知订阅而没有极光凭据时，可加 `--dart-define=DEBUG_PUSH_TOKEN=demo-push-token-1234`（后端 `PUSH_ENABLED=false` 只会写日志）。

## 权限

- Android `AndroidManifest.xml`：`ACCESS_COARSE_LOCATION`、`ACCESS_FINE_LOCATION`（用于定位），`POST_NOTIFICATIONS`（推送可选）。
- iOS `Info.plist`：`NSLocationWhenInUseUsageDescription`。
- 定位权限被拒时，顶部明确说明正在用哪个校区中心估算距离；可在「定位与数据」切换校区或重试；从系统设置回来会重新检查但不进行不必要的二次弹窗。
- 指南针读数可用时按手机朝向旋转箭头；没有读数时显示“以正北为基准”。iOS 指南针也走位置权限，在定位授权成功后才会订阅。

## 常用命令

```bash
cd app
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter build apk --release \
  --dart-define=API_BASE_URL=https://charger.example.com
```

产物在 `build/app/outputs/flutter-apk/app-release.apk`。release 目前仍用 debug keystore，仅适合自用/内测；正式上架前配置自己的签名。详见 [`../docs/ANDROID.md`](../docs/ANDROID.md) 和 [`../docs/DEPLOYMENT.md`](../docs/DEPLOYMENT.md)。

## 目录

```text
lib/
├── core/         坐标转换、定位/指南针服务、地理、格式化、高德 URI
├── data/         SnapshotRepository（ETag 条件请求、错误回退）
├── features/
│   ├── home/     首页、定位提示、HERO、点云/2D、雷达、精密面板
│   ├── settings/ 定位与数据面板
│   ├── stations/ 全部站点搜索
│   └── favorites/ 收藏夹
├── models/       站点/设备/插口/功率模型（北京时间→UTC 解析）
└── state/        Riverpod 应用状态、定位状态机、收藏、提醒
```

## 测试

`flutter test` 共 14 项，覆盖坐标转换、定位状态流、回差、权限回退、最近有空位、ETag、搜索、设置面板、通知点击与 Widget 无 overflow。详细说明见 [`../docs/DEMO.md`](../docs/DEMO.md)。
