# Android 构建与验证

## 环境（本轮）

| 项 | 值 |
| --- | --- |
| 机器 | Apple Silicon / macOS 27 |
| Flutter | 3.50.0 stable / Dart 3.14.0 |
| JDK | OpenJDK 17.0.20.1 |
| Android SDK | `/opt/homebrew/share/android-commandlinetools` |
| compileSdk / targetSdk | 36 / 36 |
| minSdk | 24（Flutter 默认） |
| AGP / Gradle / Kotlin | 9.3.2 / 9.5.0 / 2.4.20 |
| NDK | 28.2.13676358 |
| AVD | `zju_android`，Pixel 7，Android 16 / API 36，arm64-v8a |

说明：Flutter 3.50 的模板要求 AGP ≥ 9.1.1、推荐 Gradle 9.5.0；本轮已把项目从 AGP 9.1.0 / Gradle 9.3.1 / Kotlin 2.4.0 同步升级到上表版本，否则 `flutter build apk` 会在 Flutter Gradle 插件版本校验阶段直接失败。AGP 选用 9.3.2（而不是 9.3.1）是因为 9.3.1 的 release lint 在 JDK 17 下会因 `List.removeLast` 崩溃，9.3.2 已修复该问题。

## 一次性配置

```bash
brew install --cask android-commandlinetools
brew install openjdk@17

export JAVA_HOME=/opt/homebrew/opt/openjdk@17
export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
export ANDROID_SDK_ROOT=$ANDROID_HOME
export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/emulator:$ANDROID_HOME/platform-tools:$PATH"

yes | sdkmanager --install \
  "platform-tools" \
  "emulator" \
  "platforms;android-36" \
  "build-tools;36.0.0" \
  "ndk;28.2.13676358" \
  "system-images;android-36;google_apis;arm64-v8a"

echo no | avdmanager create avd \
  -n zju_android \
  -k "system-images;android-36;google_apis;arm64-v8a" \
  -d pixel_7 --force
```

## 启动模拟器

带窗口，适合手动点：

```bash
emulator -avd zju_android \
  -no-audio -no-boot-anim \
  -gpu host -no-snapshot \
  -memory 3072 -cores 4
```

无窗口，适合脚本/截图（本轮使用）：

```bash
emulator -avd zju_android \
  -no-window -no-audio -no-boot-anim \
  -gpu swiftshader_indirect -no-snapshot \
  -memory 3072 -cores 4
```

等待启动：

```bash
adb wait-for-device
adb shell getprop sys.boot_completed   # 1 即已启动
```

## 构建与运行

```bash
cd app
export JAVA_HOME=/opt/homebrew/opt/openjdk@17
export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
export ANDROID_SDK_ROOT=$ANDROID_HOME

flutter pub get

# 本地联调：宿主 uvicorn 在 18080 时，模拟器用 10.0.2.2 映射
flutter build apk --debug \
  --dart-define=API_BASE_URL=http://10.0.2.2:18080

# 真机/正式使用必须 HTTPS
flutter build apk --release \
  --dart-define=API_BASE_URL=https://charger.example.com
```

产物：

```text
app/build/app/outputs/flutter-apk/app-debug.apk
app/build/app/outputs/flutter-apk/app-release.apk
```

当前 release 仍用 debug keystore，可安装自用/内测，但正式公开分发前要配置自己的签名。`API_BASE_URL` 是**构建时**写入的；不传时 App 会显示“未配置 API_BASE_URL”的离线快照，不会自动连接服务器。

如果宿主后端用本地 `uvicorn --port 8000`，把 `10.0.2.2:18080` 换成 `10.0.2.2:8000`。地址和端口见 [DEPLOYMENT.md](DEPLOYMENT.md)。

## 模拟器里验证真实定位链路

Android 清单文件已加入 `ACCESS_COARSE_LOCATION` / `ACCESS_FINE_LOCATION`。模拟器系统位置注入的是 **WGS-84**，App 会转成 GCJ-02 再和站点比较。

```bash
# 1) 设置模拟器 WGS-84 位置（geo fix 的参数顺序是 经度 纬度）
adb emu geo fix 120.0836 30.2962

# 2) 授予定位权限（如果要手动验证权限弹窗，跳过这两条，启动后点“使用应用时允许”）
adb shell pm grant com.zjucharger.zju_charger android.permission.ACCESS_FINE_LOCATION
adb shell pm grant com.zjucharger.zju_charger android.permission.ACCESS_COARSE_LOCATION

# 3) 启动 / 重启 App
adb shell am force-stop com.zjucharger.zju_charger
adb shell am start -n com.zjucharger.zju_charger/.MainActivity

# 4) 截图与界面文本
adb exec-out screencap -p > /tmp/zju-charger-live.png
adb shell uiautomator dump /sdcard/window.xml >/dev/null
adb shell cat /sdcard/window.xml | head -c 1000
```

预期：

- 顶栏出现绿色点与 `已定位 ±Xm`（精度取决于模拟/真机）；
- 站点自动选为当前位置**最近且有空闲插口的站**（不是固定玉泉/固定一个站）；
- HERO 显示实际距离/方向，`<25m` 切 2D 俯视，`>40m` 回 3D；
- 离线/无权限时，顶部是“未获得定位权限”，不会显示已定位，并明确标出以校区中心估算。

撤销权限后重启可验证拒绝路径（Android 会重新弹权限框，选择不允许；或先 `pm revoke` 再在系统里拒绝）：

```bash
adb shell pm revoke com.zjucharger.zju_charger android.permission.ACCESS_FINE_LOCATION
adb shell pm revoke com.zjucharger.zju_charger android.permission.ACCESS_COARSE_LOCATION
adb shell am force-stop com.zjucharger.zju_charger
adb shell am start -n com.zjucharger.zju_charger/.MainActivity
```

## 自动化检查

```bash
cd app
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

- Flutter 14 个测试通过；检查 `flutter analyze` 无问题。
- Android 清单已包含 `ACCESS_COARSE_LOCATION` / `ACCESS_FINE_LOCATION`；iOS 的 `Info.plist` 已包含 `NSLocationWhenInUseUsageDescription`。
- `app/ios/Podfile` 和 xcconfig 的 Pods include 由 Flutter 3.50 在 `pub get` 时为 CocoaPods-only 插件（`flutter_compass` 等）生成，和 Swift Package Manager 的 FlutterGeneratedPluginSwiftPackage 共存。

## 本轮验证结果

- `flutter build apk --debug --dart-define=API_BASE_URL=http://10.0.2.2:18080` 成功；首次把 Gradle 升到 9.5.0 / AGP 9.3.x 后构建约 11 分钟（含下载），之后增量构建约 11 秒。
- `flutter build apk --release --dart-define=API_BASE_URL=https://charger.example.com` 在 AGP 9.3.2 上成功，产物约 52 MB（54.6 MB 十进制）；这个 URL 只是构建占位值，正式使用要换成自己的 HTTPS 域名。
- 最终 APK 安装到 API 36 模拟器；`adb emu geo fix 120.0836 30.2962` + 授予定位权限后显示 `已定位 ±5m`，自动锁定最近的 `紫金港医学院C区`（约 840m、3 空闲），不是固定目标站。
- 定位与数据面板显示真实来源、服务地址、快照时间和规模；全部站点搜索面板可按距离展示 35 个站点并筛选。
- 首页「刷新数据」实测触发单站刷新：服务端 `202` → App 带 ETag 轮询（多次 `304`）→ 新站数据 `200`，空闲数 2→3，3D 点云出现将满标记；HERO 改为按本桩 `observed_at` 显示 `实时数据 · 本桩…`。
- 375px 宽 Widget 测试无 overflow；14 个 Flutter 测试、`flutter analyze` 和格式检查通过。
- iOS 模拟器 debug 无签名构建也已成功（`flutter build ios --simulator --debug --no-codesign`）。

## 尚未验证

- Android 真机 GPS 精度、厂商指南针校准和后台行为；本轮是模拟器注入位置 + 自动化测试。
- iOS 真机权限弹窗、指南针和 APNs。
- 正式 keystore 签名、混淆、上架材料。
- 真实 JPush 推送端到端（详见 [PUSH.md](PUSH.md)）。
