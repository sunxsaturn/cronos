#!/usr/bin/env bash
set -Eeuo pipefail

fail() { printf 'cronos SDDM wallpaper: %s\n' "$*" >&2; exit 1; }
[[ "$EUID" -ne 0 ]] || fail "start this launcher from the desktop user's account, not a root shell."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
command -v realpath >/dev/null 2>&1 || fail "realpath is required."
command -v sudo >/dev/null 2>&1 || fail "sudo is required."

HOME_REAL="$(realpath -e -- "$HOME")"
HELPER="$HOME_REAL/.local/libexec/cronos/snapshot-sddm-wallpaper.sh"
[[ -f "$HELPER" && ! -L "$HELPER" ]] || fail "the Cronos SDDM wallpaper helper is missing or is a symlink."
HELPER_REAL="$(realpath -e -- "$HELPER")"
case "$HELPER_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "the SDDM wallpaper helper resolves outside HOME and was refused." ;;
esac

printf 'The current DMS wallpaper will be copied to the private SDDM snapshot.\n'
printf 'The source wallpaper will not be moved or modified.\n'
exec sudo -- bash "$HELPER_REAL" --apply "$HOME_REAL"
