"""Request and database-pool metrics for the local observability experiment.

Everything here is inert unless ``ACADEMY_METRICS_ENABLED=1``: the middleware records nothing and
``/metrics`` is not mounted. Labels are bounded and carry no personal data: the route is the path
*template* (``/api/lessons/{lesson_id}/attendance``), never the requested path, and the method is
limited to the standard verbs.
"""

from collections.abc import Callable, Iterable
from typing import Any

from prometheus_client import (
    CONTENT_TYPE_LATEST,
    CollectorRegistry,
    Counter,
    Histogram,
    generate_latest,
)
from prometheus_client.core import GaugeMetricFamily
from prometheus_client.registry import Collector
from starlette.requests import Request
from starlette.responses import Response

from app.db.session import POOL_MAX_OVERFLOW, POOL_SIZE

REGISTRY = CollectorRegistry(auto_describe=True)

# Requests answered here are not application traffic: the scrape itself and the health probe.
UNMEASURED_PATHS = frozenset({"/metrics", "/api/health"})
UNMATCHED_ROUTE = "unmatched"  # no route matched, or the middleware answered before routing
KNOWN_METHODS = frozenset({"GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"})

# Edges chosen around the two timeouts that decide how a request fails: connect_timeout=5 and
# pool_timeout=10 (app/db/session.py).
DURATION_BUCKETS = (0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0, 15.0)

REQUESTS = Counter(
    "academy_http_requests",
    "Completed HTTP requests.",
    ("method", "route", "status"),
    registry=REGISTRY,
)
DURATION = Histogram(
    "academy_http_request_duration_seconds",
    "Time from the request reaching the middleware until the response is complete.",
    ("method", "route"),
    buckets=DURATION_BUCKETS,
    registry=REGISTRY,
)
ERRORS = Counter(
    "academy_http_errors",
    "Errors the middleware classified itself (error_code of the request_complete log line). "
    "Errors raised by route handlers are counted by status in academy_http_requests only.",
    ("error_code",),
    registry=REGISTRY,
)
POOL_TIMEOUTS = Counter(
    "academy_db_pool_timeouts",
    "Requests that gave up waiting for a database connection (pool_timeout), as opposed to a "
    "database that could not be reached.",
    registry=REGISTRY,
)


def route_template(scope: dict[str, Any]) -> str:
    """The matched route's path template, or ``unmatched``. Never the requested path."""
    path = getattr(scope.get("route"), "path", None)
    return path if isinstance(path, str) and path else UNMATCHED_ROUTE


def record_request(
    scope: dict[str, Any], method: str, status: int, seconds: float, error_code: str
) -> None:
    if scope.get("path") in UNMEASURED_PATHS:
        return
    method = method if method in KNOWN_METHODS else "OTHER"
    route = route_template(scope)
    REQUESTS.labels(method, route, str(status)).inc()
    DURATION.labels(method, route).observe(seconds)
    if error_code != "-":
        ERRORS.labels(error_code).inc()


def record_pool_timeout() -> None:
    POOL_TIMEOUTS.inc()


class PoolCollector(Collector):
    """Connection-pool usage, read when Prometheus scrapes (nothing runs per request).

    ``get_pool`` returns the live pool, or None while no engine has been created yet; the gauges
    then read 0 so the series exist from the first scrape.
    """

    def __init__(self, get_pool: Callable[[], Any | None]) -> None:
        self._get_pool = get_pool

    def collect(self) -> Iterable[GaugeMetricFamily]:
        pool = self._get_pool()
        checked_out = GaugeMetricFamily(
            "academy_db_pool_checked_out", "Connections currently in use."
        )
        checked_out.add_metric([], pool.checkedout() if pool is not None else 0)
        capacity = GaugeMetricFamily(
            "academy_db_pool_capacity", "Most connections the pool will hand out (size + overflow)."
        )
        capacity.add_metric([], POOL_SIZE + POOL_MAX_OVERFLOW)
        yield checked_out
        yield capacity


def live_pool() -> Any | None:
    """The engine's pool if the engine already exists. Never creates an engine: a scrape must not
    open database connections or fail because no database is configured."""
    from app.db.session import get_engine

    return get_engine().pool if get_engine.cache_info().currsize else None


_pool_collector: PoolCollector | None = None


async def scrape(_request: Request) -> Response:
    return Response(generate_latest(REGISTRY), media_type=CONTENT_TYPE_LATEST)


def install(app: Any, get_pool: Callable[[], Any | None] = live_pool) -> None:
    """Add ``GET /metrics`` to ``app`` and expose the pool gauges. A plain Starlette route, so it
    is not in the OpenAPI description and (unlike a mounted app) needs no ``/metrics/`` redirect.
    Called only when ``ACADEMY_METRICS_ENABLED=1``."""
    global _pool_collector
    if _pool_collector is not None:
        REGISTRY.unregister(_pool_collector)
    _pool_collector = PoolCollector(get_pool)
    REGISTRY.register(_pool_collector)
    app.add_route("/metrics", scrape, methods=["GET"], include_in_schema=False)
