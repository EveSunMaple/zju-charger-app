from __future__ import annotations

from fastapi.testclient import TestClient

from app.main import app, snapshot_etag


class FakeCollector:
    def __init__(self, snapshot: dict, ready: bool = True):
        self.current = snapshot
        self._ready = ready

    def readiness(self) -> tuple[bool, str | None]:
        return (self._ready, None if self._ready else "snapshot_stale")

    def snapshot_age_seconds(self) -> int:
        return 20 if self._ready else 1200

    def refresh_status(self) -> dict:
        return {"full": {"running": False}, "stations": {}}


def sample_snapshot() -> dict:
    return {
        "fetched_at": "2026-12-17 10:00:00",
        "stations": [{"name": "紫金港玉湖", "free": 2, "ports": [1, 2]}],
        "padding": "x" * 2000,
    }


def test_snapshot_etag_is_stable_and_changes_with_content():
    first = sample_snapshot()
    assert snapshot_etag(first) == snapshot_etag(sample_snapshot())
    changed = sample_snapshot()
    changed["stations"][0]["free"] = 1
    assert snapshot_etag(first) != snapshot_etag(changed)


def test_snapshot_supports_etag_304_and_gzip():
    app.state.collector = FakeCollector(sample_snapshot())
    client = TestClient(app)

    response = client.get("/v1/snapshot")
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-cache"
    etag = response.headers["etag"]
    assert etag == snapshot_etag(sample_snapshot())

    cached = client.get("/v1/snapshot", headers={"If-None-Match": etag})
    assert cached.status_code == 304
    assert cached.content == b""
    assert cached.headers["etag"] == etag

    compressed = client.get("/v1/snapshot", headers={"Accept-Encoding": "gzip"})
    assert compressed.status_code == 200
    assert compressed.headers.get("content-encoding") == "gzip"
    assert compressed.json() == sample_snapshot()


def test_liveness_and_readiness_are_distinct():
    app.state.collector = FakeCollector(sample_snapshot(), ready=False)
    client = TestClient(app)

    live = client.get("/healthz")
    assert live.status_code == 200
    assert live.json()["ok"] is True
    assert live.json()["ready"] is False

    ready = client.get("/readyz")
    assert ready.status_code == 503
    assert ready.json()["ok"] is False
    assert ready.json()["reason"] == "snapshot_stale"

    app.state.collector = FakeCollector(sample_snapshot(), ready=True)
    ready = client.get("/readyz")
    assert ready.status_code == 200
    assert ready.json()["ok"] is True
