# ZJU Charger Backend

FastAPI data gateway for the ZJU charger app.

Responsibilities:

- periodic full upstream scan
- on-demand station refresh
- latest port-level snapshot
- anonymous device subscriptions and free-port push notifications

## Local

```bash
cd backend
python3 -m venv .venv
.venv/bin/pip install -r requirements-dev.txt
cp .env.example .env
.venv/bin/uvicorn app.main:app --host 0.0.0.0 --port 8000
```

```bash
curl http://127.0.0.1:8000/healthz
curl -i http://127.0.0.1:8000/readyz   # 首次全量扫描完成前是 503
curl http://127.0.0.1:8000/v1/meta
curl -i http://127.0.0.1:8000/v1/snapshot  # ETag；带 If-None-Match 可 304
.venv/bin/pytest -q
```

共 20 项后端测试。`/readyz` 依赖新鲜快照（`READY_MAX_AGE_SECONDS`，默认 600 秒），上游连续传输失败会触发熔断并保留上一份完整快照。部署到已有其他服务的 ECS 时，Compose 只发布 `127.0.0.1:18080`，由现有反向代理新增站点接入 HTTPS，步骤见 `docs/DEPLOYMENT.md`。

API details: [`../docs/BACKEND.md`](../docs/BACKEND.md)

Deployment: [`../docs/DEPLOYMENT.md`](../docs/DEPLOYMENT.md)

Push: [`../docs/PUSH.md`](../docs/PUSH.md)
