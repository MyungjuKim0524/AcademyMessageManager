#!/bin/sh
# Regenerates backend/requirements/ci-constraints.txt. Linux / Python 3.12 only: marker-dependent
# packages (e.g. colorama on Windows) differ per platform, so never generate this on Windows.
# Run from the repository root (extra pip-compile arguments, e.g. --upgrade, are passed through):
#   docker run --rm -v "$PWD/backend:/work" -w /work python:3.12-slim-bookworm \
#     sh requirements/compile-ci-constraints.sh
set -eu

PIP_TOOLS_VERSION=7.7.0
OUT=requirements/ci-constraints.txt

pip install --quiet --disable-pip-version-check "pip-tools==${PIP_TOOLS_VERSION}"
pip-compile --quiet --extra=dev --strip-extras --output-file="$OUT" "$@" pyproject.toml

TMP="$(mktemp)"
{
  cat <<'HEADER'
# CI-ONLY constraints (audit CI-05). Used by .github/workflows/ci.yml as
#   pip install -c requirements/ci-constraints.txt -e ".[dev]"
# Not used by Render deployment or the local install flow (those keep using pyproject.toml).
# Generated, do not edit by hand. Regenerate on Linux / Python 3.12 from the repository root:
#   docker run --rm -v "$PWD/backend:/work" -w /work python:3.12-slim-bookworm \
#     sh requirements/compile-ci-constraints.sh            # add --upgrade to refresh versions
HEADER
  cat "$OUT"
} >"$TMP"
cp "$TMP" "$OUT"
rm -f "$TMP"
