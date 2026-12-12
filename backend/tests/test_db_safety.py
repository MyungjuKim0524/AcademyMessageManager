import socket

import pytest
from sqlalchemy.dialects.postgresql.psycopg import PGDialect_psycopg
from sqlalchemy.engine import make_url

from app.db.base import Base
from app.db.models import tables  # noqa: F401
from app.db.safety import ALLOWED_DATABASES, UnsafeDatabaseError, validate_test_database_url

URL = "postgresql+psycopg://academy_test:secret@127.0.0.1:55432/academy_learningops_test"
DEV_URL = "postgresql+psycopg://academy_dev:secret@127.0.0.1:55431/academy_learningops_dev"
MODE_URLS = {"test": URL, "development": DEV_URL}


@pytest.fixture
def no_network(monkeypatch: pytest.MonkeyPatch) -> None:
    """The guard is a pure check on the URL: any name lookup or socket use is a test failure."""

    def refuse(*args: object, **kwargs: object) -> None:
        raise AssertionError("the database guard must not touch the network")

    monkeypatch.setattr(socket, "getaddrinfo", refuse)
    monkeypatch.setattr(socket.socket, "connect", refuse)
    monkeypatch.setattr(socket, "create_connection", refuse)


def test_database_is_disabled_by_default(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("ACADEMY_DB_MODE", raising=False)
    monkeypatch.delenv("ACADEMY_DB_TEST_MODE", raising=False)
    with pytest.raises(UnsafeDatabaseError, match="DB_MODE"):
        validate_test_database_url(URL)


def test_test_database_requires_second_explicit_switch(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("ACADEMY_DB_MODE", "test")
    monkeypatch.delenv("ACADEMY_DB_TEST_MODE", raising=False)
    with pytest.raises(UnsafeDatabaseError, match="DB_TEST_MODE"):
        validate_test_database_url(URL)


def test_development_database_has_a_separate_fixed_identity(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("ACADEMY_DB_MODE", "development")
    url = validate_test_database_url(
        "postgresql+psycopg://academy_dev:secret@127.0.0.1:55431/academy_learningops_dev"
    )
    assert url.database == "academy_learningops_dev"


@pytest.mark.parametrize(
    "url",
    [
        "postgresql+psycopg://academy_test:secret@localhost:55432/academy_learningops_test",
        "postgresql+psycopg://postgres:secret@127.0.0.1:55432/academy_learningops_test",
        "postgresql+psycopg://academy_test:secret@127.0.0.1:55432/academy_learningops",
        "postgresql+psycopg://academy_test:secret@127.0.0.1:5432/academy_learningops_test",
    ],
)
def test_database_target_must_match_every_allowlisted_value(
    monkeypatch: pytest.MonkeyPatch, url: str
) -> None:
    monkeypatch.setenv("ACADEMY_DB_MODE", "test")
    monkeypatch.setenv("ACADEMY_DB_TEST_MODE", "1")
    with pytest.raises(UnsafeDatabaseError, match="허용 목록"):
        validate_test_database_url(url)


@pytest.mark.parametrize("mode", ["test", "development"])
@pytest.mark.parametrize(
    "query",
    [
        "dbname=academy_prod",
        "hostaddr=203.0.113.9",
        "service=academy_prod",
        "options=-c%20search_path%3Dpublic",
        "host=db.example.invalid",  # also replaces the checked host
        "sslmode=require",  # even a harmless-looking option: the allow-list is empty
        "dbname=academy_prod&hostaddr=203.0.113.9",
    ],
)
def test_local_database_urls_reject_every_query_option(
    monkeypatch: pytest.MonkeyPatch, no_network: None, mode: str, query: str
) -> None:
    monkeypatch.setenv("ACADEMY_DB_MODE", mode)
    monkeypatch.setenv("ACADEMY_DB_TEST_MODE", "1")
    with pytest.raises(UnsafeDatabaseError, match="쿼리 옵션") as error:
        validate_test_database_url(f"{MODE_URLS[mode]}?{query}")
    assert "secret" not in str(error.value)  # names only, never passwords or values
    assert "203.0.113.9" not in str(error.value)


@pytest.mark.parametrize(
    "driver", ["postgresql", "postgresql+psycopg2", "postgresql+asyncpg", "postgresql+pg8000"]
)
def test_local_database_urls_are_pinned_to_the_psycopg_driver(
    monkeypatch: pytest.MonkeyPatch, no_network: None, driver: str
) -> None:
    monkeypatch.setenv("ACADEMY_DB_MODE", "test")
    monkeypatch.setenv("ACADEMY_DB_TEST_MODE", "1")
    with pytest.raises(UnsafeDatabaseError, match=r"postgresql\+psycopg"):
        validate_test_database_url(URL.replace("postgresql+psycopg", driver, 1))


@pytest.mark.parametrize("mode", ["test", "development"])
def test_plain_local_database_urls_are_still_accepted(
    monkeypatch: pytest.MonkeyPatch, no_network: None, mode: str
) -> None:
    monkeypatch.setenv("ACADEMY_DB_MODE", mode)
    monkeypatch.setenv("ACADEMY_DB_TEST_MODE", "1")
    url = validate_test_database_url(MODE_URLS[mode])
    assert (url.database, url.username, url.host, url.port) == ALLOWED_DATABASES[mode]
    assert not url.query


@pytest.mark.parametrize("mode", ["test", "development"])
@pytest.mark.parametrize(
    "password",
    [
        "secret",
        "",  # no password at all
        # encoded ? & = @ : / stay inside the password and never become URL parts
        "p%3Fdbname%3Dacademy_prod%26hostaddr%3D203.0.113.9",
        "p%40127.0.0.1%3A5432%2Facademy_prod",
    ],
)
def test_accepted_urls_connect_only_to_the_allowlisted_target(
    monkeypatch: pytest.MonkeyPatch, no_network: None, mode: str, password: str
) -> None:
    """Invariant: whatever passes the guard is handed to psycopg as exactly the allow-listed
    host / dbname / user / port, plus at most the password. No socket is opened: only the
    dialect's connect-argument builder runs (no engine, no connect)."""
    monkeypatch.setenv("ACADEMY_DB_MODE", mode)
    monkeypatch.setenv("ACADEMY_DB_TEST_MODE", "1")
    database, user, host, port = ALLOWED_DATABASES[mode]
    userinfo = f"{user}:{password}" if password else user
    url = validate_test_database_url(f"postgresql+psycopg://{userinfo}@{host}:{port}/{database}")

    args, kwargs = PGDialect_psycopg().create_connect_args(url)

    assert args == []
    assert (kwargs["host"], kwargs["dbname"], kwargs["user"], kwargs["port"]) == (
        host,
        database,
        user,
        port,
    )
    assert set(kwargs) - {"host", "dbname", "user", "port"} <= {"password"}
    assert make_url(str(url)).query == {}


def test_metadata_preserves_legacy_tables_and_adds_auth_tables() -> None:
    assert {
        "student",
        "classroom",
        "enrollment",
        "lesson",
        "lesson_result",
        "makeup_request",
        "message_template",
        "message_draft",
        "delivery_job",
        "delivery_attempt",
    }.issubset(Base.metadata.tables)
    # The legacy import tables were dropped by migration 010.
    assert not {"import_job", "import_row", "import_error"} & set(Base.metadata.tables)
    assert set(Base.metadata.tables) - {
        "student", "classroom", "enrollment", "lesson", "lesson_result", "makeup_request",
        "message_template", "message_draft", "delivery_job", "delivery_attempt",
    } == {
        "staff_user",
        "classroom_staff_assignment",
        "auth_session",
        "audit_log",
        "assessment",  # Phase 7
        "assessment_result",  # Phase 7
        "enrollment_pause",  # Phase 7.1
        "notification_template",  # Phase 8
        "parent_notification",  # Phase 8
        "notification_send_attempt",  # Phase 8
    }
