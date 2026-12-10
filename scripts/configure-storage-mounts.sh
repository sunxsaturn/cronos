#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PYTHON_BIN="/usr/bin/python"

[[ -x "$PYTHON_BIN" ]] || {
  printf 'cronos storage: ERROR: the official Arch Python runtime is required: %s\n' "$PYTHON_BIN" >&2
  exit 127
}

exec "$PYTHON_BIN" "$ROOT/scripts/configure-storage-mounts.py" "$@"
