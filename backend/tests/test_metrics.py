"""Observability experiment: request / pool metrics. No database needed.

The metrics are off by default and must never carry a requested path or a name. The tests build
a small app around the real ``CompatibilityMiddleware`` so the metrics switch can be turned on
without reloading ``app.main``.
"""

from dataclasses import replace

import pytest
from fastapi import FastAPI
from fastapi.testclient import TestClient
from sqlalchemy.exc import TimeoutError as PoolTimeout

from app import metrics
from app.config import get_settings, production_problems
from app.main import app as real_app
from app.middleware import CompatibilityMiddleware

STUDENT = "가상학생01"


class FakePool:
    def __init__(self, checked_out: int) -> None:
        self._checked_out = checked_out

    def checkedout(self) -> int:
        return self._checked_out


def build_app(enabled: bool, pool: FakePool | None = None) -> FastAPI:
    app = FastAPI()
    app.add_middleware(
        CompatibilityMiddleware, settings=replace(get_settings(), metrics_enabled=enabled)
    )

    @app.get("/api/lessons/{lesson_id}/attendance")
    def attendance(lesson_id: int) -> dict:
        return {"lessonId": lesson_id}

    @app.get("/api/students/{name}")
    def student(name: str) -> dict:
        return {"name": name}

    @app.get("/api/health")
    def health() -> dict:
        return {"status": "UP"}

    @app.get("/api/pool-timeout")
    def pool_timeout() -> dict:
        raise PoolTimeout("QueuePool limit of size 5 overflow 5 reached")

    if enabled:
        metrics.install(app, lambda: pool)
    return app


def sample(name: str, **labels: str) -> float:
    return metrics.REGISTRY.get_sample_value(name, labels) or 0.0


def test_metrics_endpoint_is_absent_by_default() -> None:
    client = TestClient(real_app, raise_server_exceptions=False)
    response = client.get("/metrics")
    assert response.status_code == 404
    assert response.json()["code"] == "NOT_FOUND"


def test_disabled_middleware_records_nothing() -> None:
    client = TestClient(build_app(enabled=False))
    before = sample(
        "academy_http_requests_total",
        method="GET",
        route="/api/lessons/{lesson_id}/attendance",
        status="200",
    )
    assert client.get("/api/lessons/7/attendance").status_code == 200
    assert client.get("/metrics").status_code == 404
    after = sample(
        "academy_http_requests_total",
        method="GET",
        route="/api/lessons/{lesson_id}/attendance",
        status="200",
    )
    assert after == before


def test_route_label_is_the_template_not_the_requested_path() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)))
    labels = {"method": "GET", "route": "/api/lessons/{lesson_id}/attendance", "status": "200"}
    before = sample("academy_http_requests_total", **labels)
    assert client.get("/api/lessons/123456/attendance").status_code == 200
    assert sample("academy_http_requests_total", **labels) == before + 1

    body = client.get("/metrics").text
    assert "{lesson_id}" in body
    assert "123456" not in body


def test_names_in_the_path_never_reach_the_metrics() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)))
    assert client.get(f"/api/students/{STUDENT}?school=가상고등학교").status_code == 200
    response = client.get("/metrics")
    assert STUDENT not in response.text
    assert "가상고등학교" not in response.text
    assert "/api/students/{name}" in response.text


def test_unknown_paths_share_one_route_label() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)))
    labels = {"method": "GET", "route": "unmatched", "status": "404"}
    before = sample("academy_http_requests_total", **labels)
    for number in range(100):
        client.get(f"/api/no-such-feature-{number}")
    assert sample("academy_http_requests_total", **labels) == before + 100
    routes = {
        line.split('route="')[1].split('"')[0]
        for line in client.get("/metrics").text.splitlines()
        if line.startswith("academy_http_requests_total{") and "no-such-feature" in line
    }
    assert routes == set()


def test_unusual_methods_are_grouped() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)), raise_server_exceptions=False)
    client.request("BREW", "/api/health-x")
    assert 'method="BREW"' not in client.get("/metrics").text


def test_health_and_metrics_requests_are_not_measured() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)))
    before = metrics.REGISTRY.get_sample_value(
        "academy_http_requests_total", {"method": "GET", "route": "/api/health", "status": "200"}
    )
    client.get("/api/health")
    client.get("/metrics")
    text = client.get("/metrics").text
    assert 'route="/api/health"' not in text
    assert 'route="/metrics"' not in text
    assert before is None


def test_scrape_is_prometheus_text_not_the_json_envelope() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)))
    response = client.get("/metrics")
    assert response.status_code == 200
    assert response.headers["content-type"].startswith("text/plain")


def test_pool_timeout_is_counted_apart_from_other_database_errors() -> None:
    client = TestClient(build_app(enabled=True, pool=FakePool(0)), raise_server_exceptions=False)
    timeouts = sample("academy_db_pool_timeouts_total")
    errors = sample("academy_http_errors_total", error_code="DATABASE_UNAVAILABLE")
    response = client.get("/api/pool-timeout")
    # Same answer as before the metrics existed.
    assert response.status_code == 503
    assert response.json()["code"] == "DATABASE_UNAVAILABLE"
    assert sample("academy_db_pool_timeouts_total") == timeouts + 1
    assert sample("academy_http_errors_total", error_code="DATABASE_UNAVAILABLE") == errors + 1


def test_pool_gauges_follow_the_pool_at_scrape_time() -> None:
    pool = FakePool(3)
    client = TestClient(build_app(enabled=True, pool=pool))
    assert "academy_db_pool_checked_out 3.0" in client.get("/metrics").text
    pool._checked_out = 9
    text = client.get("/metrics").text
    assert "academy_db_pool_checked_out 9.0" in text
    assert "academy_db_pool_capacity 10.0" in text


def test_pool_gauges_read_zero_before_an_engine_exists() -> None:
    client = TestClient(build_app(enabled=True, pool=None))
    text = client.get("/metrics").text
    assert "academy_db_pool_checked_out 0.0" in text


def test_metrics_cannot_be_enabled_in_production() -> None:
    settings = replace(get_settings(), metrics_enabled=True)
    assert any("ACADEMY_METRICS_ENABLED" in problem for problem in production_problems(settings))
    quiet = replace(get_settings(), metrics_enabled=False)
    assert not any("ACADEMY_METRICS_ENABLED" in problem for problem in production_problems(quiet))


def test_environment_switch(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("ACADEMY_METRICS_ENABLED", raising=False)
    assert get_settings().metrics_enabled is False
    monkeypatch.setenv("ACADEMY_METRICS_ENABLED", "1")
    assert get_settings().metrics_enabled is True
    monkeypatch.setenv("ACADEMY_METRICS_ENABLED", "true")
    assert get_settings().metrics_enabled is False
