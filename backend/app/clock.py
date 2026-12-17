"""The academy's business day.

A lesson day, a roster period or an analytics window is a calendar day in Korea. The database
already dates things that way (Migration 007 uses ``AT TIME ZONE 'Asia/Seoul'``), and the browser
sends the user's local day. ``date.today()`` would use the server's clock instead, which is a day
behind in Korea between 00:00 and 09:00 when the server runs in UTC (Render, CI).

Korea has no daylight saving time, so a fixed UTC+9 offset is exact and needs no timezone database
(``zoneinfo`` needs the ``tzdata`` package on Windows).
"""

from datetime import UTC, date, datetime, timedelta, timezone

BUSINESS_TZ = timezone(timedelta(hours=9), "KST")


def business_today(now: datetime | None = None) -> date:
    """Today's date in Korea. ``now`` is for tests; it must be timezone-aware."""
    moment = datetime.now(UTC) if now is None else now
    if moment.tzinfo is None:
        raise ValueError("business_today needs a timezone-aware datetime")
    return moment.astimezone(BUSINESS_TZ).date()
