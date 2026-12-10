#!/usr/bin/env bash
set -Eeuo pipefail

fail() { printf 'cronos Timeshift setup launcher: %s\n' "$*" >&2; exit 1; }
[[ "$EUID" -ne 0 ]] || fail "start this command from the desktop account, not from a root shell."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
command -v realpath >/dev/null 2>&1 || fail "realpath is required."
command -v sudo >/dev/null 2>&1 || fail "sudo is required."

HOME_REAL="$(realpath -e -- "$HOME")"
SCRIPT="$HOME_REAL/.local/libexec/cronos/configure-timeshift.sh"
[[ -f "$SCRIPT" && ! -L "$SCRIPT" ]] || fail "the Cronos Timeshift helper is missing or is a symlink."
SCRIPT_REAL="$(realpath -e -- "$SCRIPT")"
case "$SCRIPT_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "the Timeshift helper resolves outside HOME and was refused." ;;
esac

printf 'Cronos will configure system-only Timeshift snapshots on the root disk.\n'
printf 'The configuration helper will not create a snapshot or enable a schedule.\n'
exec sudo -- bash "$SCRIPT_REAL" --apply
