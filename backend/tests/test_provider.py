from __future__ import annotations

import json
import time
from dataclasses import replace

import httpx
import pytest

from app.config import settings
from app.provider import (
    UpstreamClient,
    UpstreamUnavailableError,
    build_snapshot,
    load_stations,
    parse_device,
    parse_tewlog,
    port_kind,
    unique_devices,
)


def test_port_kind_fault_head_logic():
    assert port_kind("0", 0, 9) == "free"
    assert port_kind("6", 7, 40) == "free"
    assert port_kind("1", 0, 9) == "busy"
    assert port_kind("3", 0, 9) == "float"
    assert port_kind("4", 0, 9) == "storage"
    assert port_kind("7", 0, 9) == "fault"
    assert port_kind("7", 3, 9) == "free"
    assert port_kind("8", 5, 13) == "free"


def test_parse_device_counts_and_port_numbers():
    obj = {
        "devaddress": "demo",
        "devtypeid": 9,
        "portstatur": "0163",
        "portSize": 4,
        "devdescript": "测试设备",
    }
    parsed = parse_device(obj)
    assert parsed["port_size"] == 4
    assert [port["no"] for port in parsed["ports"]] == [1, 2, 3, 4]
    assert [port["kind"] for port in parsed["ports"]] == [
        "free",
        "busy",
        "free",
        "float",
    ]
    assert parsed["free"] == 2
    assert parsed["busy"] == 1
    assert parsed["float"] == 1


def test_parse_tewlog_units_and_curve():
    obj = {
        "powerlog": "{1000:10,2000:20,3000:30}",
        "electricurrentlog": "{1000:10,2000:20,3000:15}",
        "elevlog": "{1000:22000,2000:22100,3000:22200}",
        "eleconsumlog": "{1000:100,2000:200,3000:300}",
    }
    parsed = parse_tewlog(obj)
    assert parsed is not None
    assert parsed["w"] == 30
    assert parsed["wmax"] == 30
    assert parsed["a"] == 1.5
    assert parsed["v"] == 222
    assert parsed["wh"] == 300
    assert parsed["mins"] == 0
    assert parsed["curve"] == [10, 20, 30]


def test_seed_snapshot_counts_match_registry():
    stations = load_stations(settings.stations_csv)
    seed = json.loads(settings.seed_snapshot.read_text(encoding="utf-8"))
    cache = {
        device["devaddress"]: device
        for station in seed["stations"]
        for device in station["devices"]
    }
    built = build_snapshot(stations, cache, area_id=settings.area_id)
    assert built["station_count"] == 35
    assert built["device_count"] == 135
    assert built["port_total"] == 1608
    assert built["port_free"] == 75
    assert built["port_busy"] == 1442
    assert built["port_float"] == 91
    assert built["port_fault"] == 0
    assert built["port_offline"] == 1
    assert built["power_ports"] == 194
    ids = [device for station in stations for device in station["device_ids"]]
    assert len(ids) == len(set(ids)) == 135
    assert len(unique_devices(stations)) == 135


def test_load_stations_dedupes_repeated_device_ids(tmp_path):
    path = tmp_path / "stations.csv"
    path.write_text(
        'name,provider,campus,lon,lat,device_ids\n'
        '测试站,neptune,2,120.09,30.30,"[""dev-2"",""dev-1"",""dev-2""]"\n',
        encoding="utf-8",
    )
    stations = load_stations(path)
    assert stations[0]["device_ids"] == ["dev-2", "dev-1"]


async def _replace_transport(client: UpstreamClient, handler) -> None:
    await client._client.aclose()
    client._client = httpx.AsyncClient(
        transport=httpx.MockTransport(handler),
        timeout=0.5,
    )


@pytest.mark.asyncio
async def test_transport_circuit_opens_and_short_circuits():
    cfg = replace(
        settings,
        device_interval=0,
        power_interval=0,
        max_retries=6,
        network_failure_threshold=2,
        circuit_cooldown=60,
    )
    client = UpstreamClient(cfg)
    calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        raise httpx.ConnectError("upstream down", request=request)

    await _replace_transport(client, handler)
    try:
        obj, error = await client.fetch_device("dev-1")
        assert obj is None
        assert error == "network_error"
        assert calls == 2
        assert client.circuit_open
        assert client._circuit_open_until > time.monotonic()

        obj, error = await client.fetch_device("dev-2")
        assert (obj, error) == (None, "network_error")
        assert calls == 2
    finally:
        await client.close()


@pytest.mark.asyncio
async def test_full_refresh_aborts_instead_of_publishing_partial_snapshot():
    cfg = replace(
        settings,
        device_interval=0,
        power_interval=0,
        max_retries=4,
        network_failure_threshold=1,
        circuit_cooldown=60,
    )
    client = UpstreamClient(cfg)
    calls = 0

    def handler(request: httpx.Request) -> httpx.Response:
        nonlocal calls
        calls += 1
        raise httpx.ConnectError("upstream down", request=request)

    await _replace_transport(client, handler)
    station = {"name": "测试站", "device_ids": ["dev-1", "dev-2"]}
    try:
        with pytest.raises(UpstreamUnavailableError):
            await client.refresh_all([station])
        assert calls == 1
    finally:
        await client.close()


@pytest.mark.asyncio
async def test_success_after_circuit_expiry_resets_failures():
    cfg = replace(
        settings,
        device_interval=0,
        power_interval=0,
        max_retries=4,
        network_failure_threshold=1,
        circuit_cooldown=60,
    )
    client = UpstreamClient(cfg)
    healthy = False

    def handler(request: httpx.Request) -> httpx.Response:
        if not healthy:
            raise httpx.ConnectError("upstream down", request=request)
        return httpx.Response(
            200,
            json={
                "success": True,
                "obj": {
                    "devaddress": "dev-1",
                    "portstatur": "0",
                    "portSize": 1,
                },
            },
        )

    await _replace_transport(client, handler)
    try:
        assert (await client.fetch_device("dev-1"))[1] == "network_error"
        assert client.circuit_open

        # Simulate the cooldown elapsing; the next successful response must heal it.
        client._circuit_open_until = 0
        healthy = True
        obj, error = await client.fetch_device("dev-1")
        assert error is None
        assert obj is not None
        assert not client.circuit_open
        assert client._network_failures == 0
    finally:
        await client.close()
