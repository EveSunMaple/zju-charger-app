# 浙大充电桩

浙江大学充电桩找桩与插口状态 App。Flutter 客户端 + FastAPI 数据网关，覆盖“拿到真实位置 → 找到最近有空位的站点 → 看插口/功率 → 打开高德导航”的主链路。

## 当前可用功能

- **真实定位**：启动时请求系统位置权限，持续更新 GPS；手机返回的 WGS-84 会先转成高德 GCJ-02 再算距离/方向。没有授权或定位失败时，会明确显示“未获得定位权限”，并以所选校区中心估算，不伪装成真实定位。
- **最近有空位**：定位成功后从当前坐标计算，自动锁定最近且有空闲插口的站点；不选没有空位的站。设有 25m 进入 / 40m 退出的 2D 俯视回差。
- **手机朝向**：接入指南针后，精密导航箭头按手机朝向旋转；没有指南针读数时退回“以正北为基准”。
- **全部站点搜索**：搜索站点/校区、只筛选有空位的站、按距离或空闲数排序，点选切换目标。
- **站点数据**：站点 / 设备 / 插口三级状态、实时功率、将满提示、离线设备数、单站 `observed_at` 和快照年龄；数据过期会明确提示。
- **刷新**：首页「刷新数据」在在线模式下触发当前站刷新（通常 10–20 秒）；下拉刷新重新获取完整快照；每 30 秒带 ETag 条件轮询（304 不重下快照）。
- **本地收藏 / 收藏夹**：不需要账号，收藏和提醒只保存当前设备。
- **空位提醒**：匿名设备订阅、占用→空闲事件检测、JPush 发送器已实现；默认 `PUSH_ENABLED=false`。真实 JPush AppKey / APNs / 厂商通道仍需账号和真机验收，见 [docs/PUSH.md](docs/PUSH.md)。
- **离线兜底**：未配置后端或请求失败时回退到内置快照，页面顶部显示「快照」和真实年龄，不会假装实时。
- **定位与数据面板**：显示权限状态、定位精度、校区回退、API 地址、快照时间与规模，可重新定位和刷新数据。
- **高德导航**：外部跳转 `uri.amap.com` 骑行路线；有实时定位才传 `from`，否则让高德使用自己的当前位置，避免从校区中心“假起点”导航。

## 不能吹的部分

- 3D/2D 桩体是按设备/插口数量生成的**示意模型**，不代表现场几何布局；插口状态来自上游。
- 上游接口不是公开稳定 API；全量扫描约 3–4 分钟，单站刷新约 10–20 秒，不是秒级实时。上游异常时后端保留上次完整快照，不会发布半截数据。
- 极光推送没有在真实设备上完成端到端验收；没有配置时提醒按钮不可用是预期行为。
- 没有账号、登录、跨设备同步；不做历史曲线、管理后台、内嵌地图、HarmonyOS。
- Android 当前 `release` 包使用 debug keystore，适合自用/内测；上架前要换正式签名。
- 本轮验证覆盖 Flutter 测试、静态检查、Android debug APK 构建与模拟器实跑、iOS 模拟器无签名构建及后端真实上游抓取；iOS 真机权限/推送未验收。

## 快速开始（本地）

环境要求：Flutter 3.50.0（Dart 3.14+）、Python 3.13+、Android SDK / Xcode。

### 1. 启动后端

```bash
cd backend
python3 -m venv .venv
.venv/bin/pip install -r requirements-dev.txt
cp .env.example .env
.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 8000
```

首次全量扫描需要 3–4 分钟；`/healthz` 立即 200，`/readyz` 等有新鲜快照后才 200。上游可达是刷新的前提（部署前验证命令见部署指南）。

### 2. 运行 App 接实时后端

```bash
cd app
flutter pub get

# Android 模拟器
flutter run -d emulator-5554 \
  --dart-define=API_BASE_URL=http://10.0.2.2:8000

# iOS 模拟器
flutter run -d "iPhone 18 Pro" \
  --dart-define=API_BASE_URL=http://127.0.0.1:8000
```

不传 `API_BASE_URL` 时 App 使用 `assets/data/snapshot.json`，可离线启动，但不会自动变成实时数据；「定位与数据」里会显示“服务地址：未配置 API_BASE_URL”。

### 3. 跑测试

```bash
cd app
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test

cd ../backend
.venv/bin/pytest -q
```

最近一轮：**Flutter 14 个测试、后端 20 个测试通过**。测试覆盖真实定位状态流/回差、最近有空位但不选满站、权限拒绝回退、WGS-84→GCJ-02、ETag 304/gzip、站点搜索、设置面板、通知点击、权限本地持久化，以及后端上游熔断、就绪探针、快照保留和推送规则。

## 部署到已有其他服务的阿里云 ECS

**请直接看 [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)。** 要点：

- Compose 项目名固定 `zju-charger`，只在宿主机发布 `127.0.0.1:18080`（可在 `infra/.env` 改），不抢 `8000`、不暴露公网。
- 不覆盖现有 Caddy/Nginx 配置：先检查 80/443 和 18080 归属，只追加一个反向代理站点，`validate` / `nginx -t` 通过后再 reload。
- 不让你重置 UFW 或 `ufw deny 8000`；公网只开 80/443，云安全组无需开 18080。
- 包含 Caddy、Nginx、无现成代理三种接入方式，以及 DNS、证书、备份、更新、回滚、就绪验收、故障排查。
- 部署后要用 `--dart-define=API_BASE_URL=https://你的域名` 重新构建 APK，或设置 GitHub Actions 的 `API_BASE_URL` 变量。

## 后端接口

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/healthz` | 进程存活；返回 `ready` 与原因（永远 200） |
| GET | `/readyz` | 新鲜快照是否可用；未就绪返回 503 |
| GET | `/v1/meta` | 站点/设备/插口汇总、刷新状态、推送统计 |
| GET | `/v1/snapshot` | 完整插口级快照；支持 `ETag` / `If-None-Match` 与 gzip |
| POST | `/v1/stations/{name}/refresh` | 单站刷新，202 表示后台开始；30 秒冷却 |
| PUT | `/v1/devices/{device_id}` | 匿名设备订阅（推送用） |
| DELETE | `/v1/devices/{device_id}` | 删除匿名设备和订阅 |
| GET | `/docs` | Swagger 文档 |

字段和刷新规则见 [docs/BACKEND.md](docs/BACKEND.md)。后端和 App 的坐标假设：站点经纬度/高德链接使用 **GCJ-02**，手机 GPS 的 **WGS-84** 在客户端入口转换；GCJ-02 转换率为标准公开算法，中国大陆外不转换。

## 每次提交自动打包

CI 运行 Flutter format / analyze / test、后端 pytest、Android debug + release APK。Actions run 的 **Artifacts** 中下载：

```text
zju-charger-android-<commit-sha>/
├── app-debug.apk
├── app-release.apk
└── SHA256SUMS
```

在仓库 **Settings → Secrets and variables → Actions → Variables** 设置 `API_BASE_URL=https://你的域名`，CI 会把它打进 APK；不设置时 APK 使用离线快照。详见 [docs/CI.md](docs/CI.md) 与 [docs/ANDROID.md](docs/ANDROID.md)。

## 目录

```text
zju-charger/
├── app/                         Flutter 客户端
│   ├── lib/core/                坐标转换、定位服务、地理、导航、格式化
│   ├── lib/data/                快照仓库（ETag、失败回退）
│   ├── lib/features/home/       首页、定位提示、HERO、点云、雷达、精密面板
│   ├── lib/features/settings/   定位与数据面板
│   ├── lib/features/stations/   全部站点搜索
│   ├── lib/models/              快照/站点/设备/插口/功率模型
│   └── lib/state/               Riverpod 应用状态、收藏、提醒
├── backend/app/                 FastAPI、抓取、快照、匿名订阅/推送
├── backend/data/                站点清单、种子快照（运行后生成 snapshot.json/push.db）
├── infra/                       Compose（18080 回环）、Caddy 片段、systemd 备选
├── docs/                        部署、后端、推送、CI、Android 等文档
└── .github/workflows/           CI（测试 + Android 打包）
```

## 文档

- [部署到已有服务的 ECS](docs/DEPLOYMENT.md)
- [后端与实时数据](docs/BACKEND.md)
- [功能与交互说明](docs/DEMO.md)
- [Android 构建与验证](docs/ANDROID.md)
- [空位提醒与推送](docs/PUSH.md)
- [CI 流水线](docs/CI.md)
- [技术决策](docs/DECISIONS.md)
- [后续清单](docs/BACKLOG.md)
- [协作指南](CONTRIBUTING.md)

## 数据说明

- 内置快照：`app/assets/data/snapshot.json`，构建时从真实上游抓取（最近一次 `fetched_at` 为 2026-12-17 14:32:25，35 站 / 135 设备 / 1608 插口 / 75 空闲；其中 1 台设备离线）。
- 种子快照：`backend/data/seed_snapshot.json`，同一次抓取，仅作首次全量扫描完成前的引导；`/readyz` 在它过期时不会返回 200。
- 最新快照 / 推送库（运行后生成、已被 gitignore）：`backend/data/snapshot.json`、`backend/data/push.db`。
- 实时数据模式顶栏显示「数据」；离线模式显示「快照」。数据超过 5 分钟会在顶部和卡片中提示过期。
