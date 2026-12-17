# 后端部署指南（阿里云 ECS，兼容已有服务）

这份指南按“**ECS 上已经有别的服务**”来写。目标不是接管整台机器，而是只增加一个隔离的 Docker Compose 项目，再把它接到你现有的 HTTPS 反向代理上。

> 不要执行网上常见的“清空 UFW 再放行”“覆盖 `/etc/caddy/Caddyfile`”“停掉占用 80 的进程”这类操作。下面每一步都先检查、再追加、验证通过后才 reload。

需要 Docker Engine 和 Docker Compose v2（命令是 `docker compose`，不是旧的 `docker-compose`）。如果 `docker compose version` 不存在，先按 Docker 官方文档只安装 Compose 插件，不要重装/重启机器上已有的 Docker 服务。

## 0. 最终结构

```text
手机 App（HTTPS）
   │
   ▼
现有 Nginx / Caddy（继续管理 80 / 443 和其它站点）
   │  新增一个站点，反向代理到本机回环
   ▼
127.0.0.1:18080  ← 默认值，可改；只绑定 127.0.0.1，不暴露公网
   │ Docker 端口映射
   ▼
zju-charger-api 容器（内部仍监听 8000）
   ├─ 定时抓取／单站刷新
   ├─ backend/data/snapshot.json
   ├─ backend/data/push.db
   └─ 对外 HTTPS 请求上游数据源
```

关键隔离点：

- Compose 项目名固定为 `zju-charger`，不会和别的 Compose 项目抢容器名、网络名。
- 宿主端口默认是 **`127.0.0.1:18080`**，不占常见的 `8000`，也不监听 `0.0.0.0`。
- 只新增反向代理站点；不替换其他站点的配置。
- Docker 日志限制为 `10 MB × 3`，避免长期运行写满系统盘。
- 完整性和存活探针分离：`/healthz` 仅表示进程活着，`/readyz` 才表示“有足够新的数据”。

## 1. 上线前只读检查（不要改任何东西）

登录 ECS 后先看清楚现状并记下来。下文默认以下命令都在同一个 shell 中执行：

```bash
export ZJU_DIR="$HOME/zju-charger-app"
```

检查 80、443、8000、18080 现在归谁监听：

```bash
sudo ss -lntp | grep -E ':(80|443|8000|18080)\b' || true
docker ps --format 'table {{.Names}}\t{{.Ports}}\t{{.Status}}' 2>/dev/null || true
docker compose version
systemctl is-active nginx caddy 2>/dev/null || true
ls -ld /etc/nginx/conf.d /etc/nginx/sites-enabled /etc/caddy 2>/dev/null || true
sudo nginx -T 2>/dev/null | grep -n "server_name" | head -30 || true
```

判断结果：

- `18080` **空闲** → 可以沿用它；如果被占用，选一个没人用的高端口，例如 `18081`，并在 `infra/.env` 和反向代理上游两处同时改。**不要停掉占用它的服务。**
- `80` / `443` 已被现有 Nginx 或 Caddy 占用 → 走[第 4A 或 4B 节](#4-接入现有-https-反向代理)新增一个站点。不要另外启动监听 80/443 的 web 服务。
- `80` / `443` 没有进程监听 → 走[第 4C 节](#4c-80--443-完全空闲时)再安装 Caddy。
- 如果使用宝塔、1Panel、aaPanel 等面板 → 直接在面板里新建反向代理站点，上游填 `http://127.0.0.1:18080`，申请 HTTPS 证书；不要手改面板生成的配置。
- 如果现有 Nginx/Caddy 本身跑在 Docker 里（`docker ps` 能看到），文件通常在它的挂载卷或面板里；改那个项目的配置，不要在宿主机再装一份抢 80/443。

检查服务器能不能访问上游（上游不可达时后端会保留旧快照，但永远无法刷新）：

```bash
curl -sS -m 15 -X POST 'http://www.szlzxn.cn/wxn/getDeviceInfo' \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data 'areaId=6&devaddress=40759094' | head -c 160
```

有 JSON 返回再继续。再准备一个子域名，例如 `charger.example.com`，添加一条 **A 记录**指向 ECS 公网 IP：

```bash
dig +short charger.example.com
# 应该返回 ECS 的公网 IP
```

如果 ECS 在中国内地，公网 80/443 使用域名前请确认已完成 ICP 备案；本文不替代备案、合规判断。

## 2. 拉代码与配置环境变量

```bash
mkdir -p "$(dirname "$ZJU_DIR")"
git clone https://github.com/EveSunMaple/zju-charger-app.git "$ZJU_DIR"
cd "$ZJU_DIR"

cp backend/.env.example backend/.env
cp infra/.env.example infra/.env
chmod 600 backend/.env infra/.env
```

编辑 `infra/.env`，确认回环端口：

```dotenv
ZJU_CHARGER_API_PORT=18080
```

编辑 `backend/.env`，至少要核对：

```dotenv
APP_HOST=0.0.0.0
APP_PORT=8000
REFRESH_INTERVAL_SECONDS=60
READY_MAX_AGE_SECONDS=600

# 没有极光账号时保持 false；空位事件只写日志，不会真实推送。
PUSH_ENABLED=false
JPUSH_APP_KEY=
JPUSH_MASTER_SECRET=
```

说明：

- 容器内部的 `8000` 只用于 Compose 网络；宿主上只发布 `127.0.0.1:18080`。
- 不要改 `APP_PORT` 来避开冲突——冲突由 `infra/.env` 的宿主端口解决。
- `.env` 保存推送密钥，不要提交到 Git（仓库已忽略）。
- 首次启动时 `backend/data/snapshot.json` 不存在，会先加载 `seed_snapshot.json`；种子数据只用于引导，`/readyz` 会在首轮全量扫描完成后才变 200。

## 3. 只启动这个 Compose 项目

```bash
cd "$ZJU_DIR/infra"
docker compose config --quiet
docker compose up -d --build
docker compose ps
docker compose logs -f api
```

全量扫描通常需要 **3–4 分钟**（135 台设备按 1.2 秒串行，加功率抓取）。首次启动先看日志，按 `Ctrl-C` 退出日志跟随不会停止容器。

另开一个终端检查（默认端口 18080；改了端口就替换）：

```bash
curl -sS -i http://127.0.0.1:18080/healthz
curl -sS -i http://127.0.0.1:18080/readyz
curl -sS http://127.0.0.1:18080/v1/meta | python3 -m json.tool | head -60
curl -sS -o /dev/null -w 'snapshot http=%{http_code} bytes=%{size_download}\n' \
  http://127.0.0.1:18080/v1/snapshot
```

预期：

- `/healthz` 立即返回 HTTP 200，`"ok": true`；首次扫描完成前 `"ready": false`、`"reason": "snapshot_stale"` 是正常的。
- 等 3–4 分钟后 `/readyz` 返回 HTTP 200、`"ok": true`；`/v1/meta` 里的 `age_seconds` 在几分钟内，`station_count` 约 35、`port_total` 约 1600（离线设备与上游实时状态会略有波动）。
- 如果 5 分钟还没好，先看 `docker compose logs --tail=100 api`，不要盲目重启其它服务。

> 后端会保留最近一次可用快照：网络中断时不会用空白/半截数据覆盖。连续传输失败会触发熔断，避免 135 台设备逐台超时把一次抓取拖成数小时。

## 4. 接入现有 HTTPS 反向代理

先把 `infra/Caddyfile.example` 复制成自己的片段，替换里面的域名和（如果改过）端口。**只添加这个站点的配置，不要覆盖整个主配置。**

### 4A. 现有 Caddy

先确认主配置在哪儿、有没有 `import` 子目录：

```bash
systemctl cat caddy | sed -n '1,80p'
sudo caddy environ | grep -E '^CADDY_' || true   # 只用于确认，不是必需
sudo ls -la /etc/caddy
sudo grep -nE 'import|/etc/caddy' /etc/caddy/Caddyfile || true
```

如果主 `Caddyfile` 已经有 `import /etc/caddy/conf.d/*.caddy`（或相同作用的语句）：

```bash
sudo mkdir -p /etc/caddy/conf.d
sudo cp "$ZJU_DIR/infra/Caddyfile.example" /etc/caddy/conf.d/zju-charger.caddy
sudo nano /etc/caddy/conf.d/zju-charger.caddy   # 只改域名/端口
```

如果主配置没有 import，也不要整文件覆盖。先备份，然后在文件末尾**追加一行** import：

```bash
sudo cp -a /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.bak.$(date +%F-%H%M%S)"
sudo mkdir -p /etc/caddy/conf.d
printf '\n# zju-charger\nimport /etc/caddy/conf.d/*.caddy\n' | sudo tee -a /etc/caddy/Caddyfile
sudo cp "$ZJU_DIR/infra/Caddyfile.example" /etc/caddy/conf.d/zju-charger.caddy
sudo nano /etc/caddy/conf.d/zju-charger.caddy
```

校验通过后再 reload：

```bash
sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
# 校验失败：不要 reload。恢复刚才的备份并检查新增片段。
sudo systemctl reload caddy
sudo systemctl status caddy --no-pager
```

Caddy 会自动为这个新域名申请证书；前提是 DNS 已指向本机，云安全组和系统防火墙允许公网访问 80/443。

### 4B. 现有 Nginx

先备份并确认哪些目录会被主配置 include：

```bash
sudo cp -a /etc/nginx "/etc/nginx.bak.$(date +%F-%H%M%S)"
sudo nginx -T 2>/dev/null | grep -E '^# configuration file|include ' | head -60
```

通常 Debian/Ubuntu 是 `/etc/nginx/sites-available` + `/etc/nginx/sites-enabled`，RHEL 系是 `/etc/nginx/conf.d`。**用 `nginx -T` 里真正被 include 的目录。**

若还没有证书，先在 Nginx 正常工作的前提下只申请证书（不会自动改站点）：

```bash
# 若没有 certbot：sudo apt-get update && sudo apt-get install -y certbot python3-certbot-nginx
sudo certbot certonly --nginx -d charger.example.com
```

然后新增一个独立文件，例如 `/etc/nginx/conf.d/zju-charger.conf`（Debian 也可以放 `/etc/nginx/sites-available/zju-charger.conf` 再软链到 `sites-enabled`）。内容按实际证书路径和端口修改：

```nginx
server {
    listen 80;
    server_name charger.example.com;

    location / {
        return 301 https://$host$request_uri;
    }
}

server {
    listen 443 ssl;
    server_name charger.example.com;

    ssl_certificate     /etc/letsencrypt/live/charger.example.com/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/charger.example.com/privkey.pem;

    # 手机只读取快照和提交很小的订阅 JSON；保持较小的请求体上限。
    client_max_body_size 64k;

    gzip on;
    gzip_types application/json;

    location / {
        proxy_pass http://127.0.0.1:18080;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_connect_timeout 5s;
        proxy_read_timeout 30s;
    }
}
```

校验并平滑加载：

```bash
sudo nginx -t
# 只有 nginx -t 通过才 reload
sudo systemctl reload nginx
```

如果 `nginx -t` 报错，删除新增的那个文件即可回到原状（不要删除原有站点配置），再排查证书路径或目录。若使用宝塔/1Panel：用面板新建站点、设反向代理到 `http://127.0.0.1:18080`、开启 SSL，效果相同且更不容易改错面板配置。

可选限流：写入接口（单站刷新、匿名设备订阅）没有账号鉴权，公网部署建议在反向代理或云 WAF 层按 IP 限流。不要因为限流把 `/v1/snapshot` 也挡掉——App 每 30 秒会带 ETag 轻量轮询一次。

### 4C. 80 / 443 完全空闲时

只有在上一节确认 `ss -lntp` 里没有任何服务监听 80/443 时才这么做。按 [Caddy 官方安装说明](https://caddyserver.com/docs/install)装好 Caddy 后：

```bash
# 先查看有没有别的 Caddyfile；有的话用 4A 的追加方式，不要覆盖。
if [ -f /etc/caddy/Caddyfile ]; then
  sudo cp -a /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.bak.$(date +%F-%H%M%S)"
fi
sudo cp "$ZJU_DIR/infra/Caddyfile.example" /etc/caddy/Caddyfile
sudo nano /etc/caddy/Caddyfile            # 替换占位域名
sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
sudo systemctl reload caddy 2>/dev/null || sudo systemctl restart caddy
sudo systemctl status caddy --no-pager
```

## 5. 防火墙与阿里云安全组

原则：**公网只开 80/443，绝不为这个 API 开 18080 或 8000。**

1. 在阿里云控制台 → ECS → 安全组，确认入方向有 TCP 80、443（以及你正常登录用的 SSH）。不要加入 18080/8000。
2. 在服务器上看系统防火墙，不要 `reset`，也不要无脑 `enable`：

```bash
sudo ufw status verbose 2>/dev/null || sudo firewall-cmd --list-all 2>/dev/null || true
```

- `ufw` 是 inactive：不用为了本项目启用它；阿里云安全组已经控制公网入口，而且本项目只绑回环。
- `ufw` 是 active 且已有 80/443：不用动。
- `ufw` 是 active 且确实没放行 80/443：只追加这两条，然后再验证本机 SSH 还在：
  ```bash
  sudo ufw allow 80/tcp
  sudo ufw allow 443/tcp
  sudo ufw status verbose
  ```
- 不要执行 `ufw deny 8000` / `ufw deny 18080` 来“加强安全”：API 本身只监听回环，无需添加拒绝规则。也不要在没确认 SSH 放行时 `ufw enable`。

上线后从**你的电脑**（不是 ECS 上）验证回环端口不可达：

```bash
curl -m 3 http://<ECS公网IP>:18080/healthz
# 应该连接失败/超时，而不是返回 JSON
```

## 6. HTTPS 验收

```bash
curl -fsS https://charger.example.com/healthz
curl -fsS https://charger.example.com/readyz
curl -fsS https://charger.example.com/v1/meta | python3 -m json.tool | head -40

# 快照和条件请求（第二次应为 304；HEAD 不支持，必须用 GET 取响应头）
ETAG=$(curl -fsS -D - -o /dev/null https://charger.example.com/v1/snapshot \
  | awk 'tolower($1)=="etag:"{gsub("\r","",$2); print $2}')
curl -sS -o /dev/null -w 'first=%{http_code} bytes=%{size_download}\n' https://charger.example.com/v1/snapshot
curl -sS -o /dev/null -w 'revalidate=%{http_code}\n' -H "If-None-Match: $ETAG" https://charger.example.com/v1/snapshot
```

验收标准：

- `/healthz` 是 200，`ok` 为 true；首次扫描完成后 `ready` 为 true。
- `/readyz` 是 200，`reason` 为空。
- `/v1/meta` 中 `fetched_at` 是北京时间的最新时间，`age_seconds` 小于约 5 分钟；`station_count` 约 35。
- 第二次带 `If-None-Match` 的 `/v1/snapshot` 返回 **304**（未修改，不需要重下整份快照）；首次响应带 `ETag`，内容编码支持 gzip。
- 单站刷新：在 App 首页点「刷新数据」；接口是 `POST /v1/stations/{站点名 URL 编码}/refresh`（202 表示已把任务交给后台，通常 10–20 秒完成）。
- 原有机器的其它服务、容器、站点仍正常；没有新监听 `0.0.0.0:18080` 或 `0.0.0.0:8000`。

确认 Compose 只发布回环：

```bash
cd "$ZJU_DIR/infra"
docker compose ps
docker port zju-charger-api-1 8000
# 预期输出：127.0.0.1:18080
```

如果 Compose 自动生成的项目容器名略有不同，以 `docker compose ps` 显示的为准。

## 7. 构建真正指向后端的 App

后端部署好、HTTPS 验收通过后，APK 里必须写入这个 HTTPS 地址，否则 App 会使用随包离线快照：

```bash
cd "$ZJU_DIR/app"
flutter pub get
flutter build apk --release \
  --dart-define=API_BASE_URL=https://charger.example.com
```

产物：`app/build/app/outputs/flutter-apk/app-release.apk`。

也可以走 GitHub Actions：在仓库 **Settings → Secrets and variables → Actions → Variables** 设置 `API_BASE_URL=https://charger.example.com`，push 后到对应 Actions run 的 **Artifacts** 下载 `zju-charger-android-<sha>/app-release.apk`。

- 在 App 右上角/齿轮「定位与数据」里能看到“服务地址”。如果显示“未配置 API_BASE_URL”，说明构建时没传这个参数，重新构建即可，不用改服务器。
- 正式包使用 debug 签名，适合自己安装验收；要公开分发/上架商店前需要配置正式 Android keystore。这不影响它连后端使用。
- 首次打开会请求系统定位权限。允许后会显示“已定位 ±Xm”，并按当前位置自动选最近、有空位的站点；拒绝时页面会明确写“未获得定位权限”，距离按校区中心估算，不会把估算位置当作 GPS 发给高德。可以在「定位与数据」里切换估算校区或重新授权。

## 8. 可选：JPush 空位提醒

没有极光账号时保持 `PUSH_ENABLED=false`。后端只在日志里记录“原本要推送”的事件（`docker compose logs api | grep 'push dry-run'`），App 里的提醒开关会显示为不可用。核心的找桩、定位、距离、导航、刷新和收藏不需要它。

有极光账号后再设置 `backend/.env` 的 `JPUSH_ENABLED=true`、`JPUSH_APP_KEY`、`JPUSH_MASTER_SECRET`，并在构建 App 时传 `--dart-define=JPUSH_APP_KEY=...`。Android/iOS 的厂商通道、APNs、通知权限需要在真机单独验收。完整步骤见 [PUSH.md](PUSH.md)。

不要把 Master Secret 写进 App，它只应留在 ECS 的 `backend/.env` 里。

## 9. 日常运维：备份、更新、回滚

### 查看状态和日志

```bash
cd "$ZJU_DIR/infra"
docker compose ps
docker compose logs --tail=100 api
curl -fsS http://127.0.0.1:18080/readyz
```

Compose 配置了日志轮转，容器标准输出最多保留约 30 MB。查看磁盘占用：

```bash
df -h
docker system df
```

### 备份（不依赖是否停服）

`snapshot.json` 是原子替换写入，直接复制即可。SQLite 的 `push.db` 使用 WAL，最好用 SQLite 的在线备份命令，避免只拷到一半事务：

```bash
BACKUP_DIR="$HOME/zju-charger-backups"
mkdir -p "$BACKUP_DIR"
STAMP=$(date +%F-%H%M%S)
cp "$ZJU_DIR/backend/data/snapshot.json" "$BACKUP_DIR/snapshot-$STAMP.json"
python3 - "$ZJU_DIR/backend/data/push.db" "$BACKUP_DIR/push-$STAMP.db" <<'PY'
import sqlite3, sys
src = sqlite3.connect(sys.argv[1])
dst = sqlite3.connect(sys.argv[2])
with dst:
    src.backup(dst)
dst.close(); src.close()
PY
chmod 600 "$BACKUP_DIR"/* 2>/dev/null || true
ls -lh "$BACKUP_DIR"
```

有定时备份习惯可把上面放进 root 的 cron；备份目录也建议定期同步到 ECS 之外。

### 更新

更新前先备份，再按这个顺序：

```bash
cd "$ZJU_DIR"
git pull --ff-only
cd infra
docker compose config --quiet
docker compose up -d --build
docker compose ps
docker compose logs --tail=100 api
```

不要在服务器工作目录里直接修改受 Git 管理的文件；自己的域名、端口、密钥放在 `backend/.env` / `infra/.env`，不会被 `git pull` 覆盖。若 `git pull` 提示本地冲突，先停下来备份和比较差异，不要强拉。

### 回滚

```bash
cd "$ZJU_DIR"
git log --oneline -8                 # 找到上一个正常提交
git checkout <上一个提交的短 SHA>
cd infra
docker compose up -d --build
```

数据卷留下不动；回滚后再按验收步骤检查 `/readyz` >= 200 和 App 数据是否更新。确认恢复后 `git checkout main` 回到主线。

### 完全停止这个项目（不影响别的项目）

```bash
cd "$ZJU_DIR/infra"
docker compose down
```

只删本项目容器/网络，不删除 `backend/data`。不要执行 `docker system prune -a` 或 `docker compose down -v` 来清理别的服务可能依赖的资源。

## 10. 不用 Docker 的 systemd 方案（可选）

如果机器不方便安装 Docker，可参考 `infra/zju-charger.service.example`，把安装目录、用户和端口改成自己的。默认示例端口是 `127.0.0.1:18080`，先确认空闲；首次启动仍在后台扫描 3–4 分钟。

```bash
cd "$ZJU_DIR/backend"
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
cp .env.example .env
chmod 600 .env
# 先在当前终端试运行，确认 /healthz、/readyz 正常后再交给 systemd
.venv/bin/uvicorn app.main:app --host 127.0.0.1 --port 18080
```

创建专用系统用户并安装 unit（示例需要把 `User=zju`、路径按实际修改）：

```bash
sudo useradd --system --home-dir "$ZJU_DIR" --shell /usr/sbin/nologin zju 2>/dev/null || true
sudo chown -R zju:zju "$ZJU_DIR/backend/data"
sudo cp "$ZJU_DIR/infra/zju-charger.service.example" /etc/systemd/system/zju-charger.service
sudo systemctl daemon-reload
sudo systemctl enable --now zju-charger
sudo systemctl status zju-charger --no-pager
sudo journalctl -u zju-charger -f
```

反向代理目标仍是 `127.0.0.1:18080`，第 4 节和防火墙规则通用。

## 11. 常见问题

### `/readyz` 是 503，原因 `snapshot_stale` 或 `snapshot_missing`

- 刚启动的前 3–4 分钟：正常，等首轮扫描结束。
- 一直在转：看 `docker compose logs --tail=200 api`。常见是服务器访问不到上游（先在 ECS 上重跑第 1 节的 `curl`）、上游限流，或 DNS/出网受限。
- 日志出现 `upstream circuit opened`：后端在连续网络错误后暂停访问上游，保留旧快照，等冷却后下一轮全量刷新会自动再试；**不会把旧数据时间改成现在**。
- 不要在故障时清空 `backend/data/snapshot.json`：清理只会让服务暂时没有可展示的数据。

### 启动时报端口冲突 `address already in use`

不要 kill 别的服务。先在 `ss -lntp` 找到实际占用，再把 `infra/.env` 的 `ZJU_CHARGER_API_PORT` 改成另一个空闲端口，同时把反向代理 upstream 从 `127.0.0.1:18080` 改成同一个新端口，然后 `docker compose up -d` 和 reload 代理。

### 反向代理校验失败

Caddy 或 Nginx 校验失败时，**不要 reload**。保留备份，只回退刚才新增的那个文件或追加的 import 行；原有站点不受影响。确认证书路径、域名、上游端口后重新 `nginx -t` / `caddy validate`。

### 手机打开 App 仍显示「快照」而不是「数据」

按顺序检查：域名 HTTPS 正常 → APK 是否用 `--dart-define=API_BASE_URL=https://...` 重新构建 → App 的「定位与数据」里服务地址是否显示这个域名 → `curl https://域名/v1/snapshot` 能否 200。只在浏览器里能访问不等于 APK 里传过参数。

### 定位显示未授权或停留在校区中心

- 确认给「浙大充电桩」开了系统定位权限（不是仅本次照片定位）；Android 还要确认系统定位总开关已开、Google 定位服务可用。
- 点「开启定位」重新请求；已永久拒绝时点「去设置」。从系统设置返回后 App 会在不重复弹窗的情况下重新检查权限。
- 没有定位时页面明确使用所选校区中心估算距离，导航交给高德时会省略 `from` 让高德使用它自己的当前位置，不会把估算坐标当作 GPS。
- 定位成功后的经纬度会从 GPS 的 WGS-84 转换为高德 GCJ-02，再算距离和发去高德 URI；中国大陆外不转换。

### 推送没有通知

先确认 `PUSH_ENABLED=true`、AppKey/MasterSecret 已填、APK 构建时传了 AppKey、手机通知权限已给、后台日志有 `jpush sent`；没有极光账号时这是预期行为。更完整排查见 [PUSH.md](PUSH.md)。

### 上游接口变了

上游不是公开稳定 API。若响应字段变化，日志会出现解析错误或站点数量骤减；此时先在测试环境验证 `curl` 返回和 `backend/tests/test_provider.py`，修解析器后再更新生产。单实例部署用 SQLite 足够；不要为这个项目改已有 PostgreSQL/Redis 服务。

## 12. 相关文件

- [infra/docker-compose.yml](../infra/docker-compose.yml)：`zju-charger` 项目、回环端口、健康检查、日志轮转
- [infra/.env.example](../infra/.env.example)：宿主端口模板
- [infra/Caddyfile.example](../infra/Caddyfile.example)：独立站点片段
- [infra/zju-charger.service.example](../infra/zju-charger.service.example)：systemd 备选
- [backend/.env.example](../backend/.env.example)：后端配置
- [docs/BACKEND.md](BACKEND.md)：接口、字段和刷新规则
- [docs/PUSH.md](PUSH.md)：极光推送配置
