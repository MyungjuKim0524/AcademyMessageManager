"""Temporary probe: proves CI reports a failing test as a failure. Never merged."""


def test_ci_reports_failure() -> None:
    assert 1 + 1 == 3, "intentional failure for the CI failure-path check"
