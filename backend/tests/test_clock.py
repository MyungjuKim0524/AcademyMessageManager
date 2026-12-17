"""The academy's business day (Korea, UTC+9) and a guard against the server's local date."""

import ast
from datetime import UTC, date, datetime, timedelta, timezone
from pathlib import Path

import pytest

from app.clock import BUSINESS_TZ, business_today

APP_DIR = Path(__file__).resolve().parents[1] / "app"


def test_the_business_day_changes_at_15_utc() -> None:
    assert business_today(datetime(2026, 12, 17, 14, 59, 59, tzinfo=UTC)) == date(2026, 12, 17)
    assert business_today(datetime(2026, 12, 17, 15, 0, 0, tzinfo=UTC)) == date(2026, 12, 18)
    assert business_today(datetime(2026, 12, 17, 23, 59, 59, tzinfo=UTC)) == date(2026, 12, 18)
    assert business_today(datetime(2026, 12, 18, 0, 0, 0, tzinfo=UTC)) == date(2026, 12, 18)


def test_any_timezone_gives_the_same_korean_day() -> None:
    instant = datetime(2026, 12, 17, 16, 30, tzinfo=UTC)  # 01:30 on 12-18 in Korea
    for offset in (-8, 0, 9, 14):
        local = instant.astimezone(timezone(timedelta(hours=offset)))
        assert business_today(local) == date(2026, 12, 18)


def test_a_naive_datetime_is_refused() -> None:
    with pytest.raises(ValueError):
        business_today(datetime(2026, 12, 17, 12, 0))


def test_the_default_is_now_in_korea() -> None:
    before = datetime.now(BUSINESS_TZ).date()
    value = business_today()
    after = datetime.now(BUSINESS_TZ).date()
    assert before <= value <= after


def test_app_code_does_not_use_the_servers_local_date() -> None:
    """``date.today()`` is a day behind in Korea from 00:00 to 09:00 on a UTC server."""
    offenders = []
    for path in sorted(APP_DIR.rglob("*.py")):
        for node in ast.walk(ast.parse(path.read_text(encoding="utf-8"))):
            if (
                isinstance(node, ast.Call)
                and isinstance(node.func, ast.Attribute)
                and node.func.attr in {"today", "utcnow"}
                and isinstance(node.func.value, ast.Name)
                and node.func.value.id in {"date", "datetime"}
            ):
                offenders.append(f"{path.relative_to(APP_DIR)}:{node.lineno}")
    assert offenders == [], f"use app.clock.business_today() instead: {offenders}"
