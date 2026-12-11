#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/diagnose-system.sh"
fail(){ printf 'Cronos diagnostic test: FAIL: %s\n' "$*" >&2; exit 1; }
pass(){ printf 'PASS: %s\n' "$*"; }
[[ -f "$SCRIPT" && ! -L "$SCRIPT" ]] || fail "read-only diagnostics script is missing or unsafe"
bash -n "$SCRIPT" || fail "diagnostics script has invalid Bash syntax"
grep -Fq 'journalctl -b -u sddm.service' "$SCRIPT" || fail "SDDM boot journal is not collected"
grep -Fq '_COMM=sddm-greeter-qt6' "$SCRIPT" || fail "Qt6 greeter runtime errors are not collected"
grep -Fq 'Vimix-cursors' "$SCRIPT" || fail "SDDM cursor assets are not checked"
grep -Fq 'Wallpapers Sun' "$SCRIPT" || fail "approved wallpaper library is not safely inventoried"
grep -Fq 'journalctl --user -b -p warning..alert' "$SCRIPT" || fail "user-session errors are not collected"
grep -Fq 'hyprctl configerrors' "$SCRIPT" || fail "live Hyprland configuration errors are not checked"
grep -Fq 'dms ipc call settings tabs' "$SCRIPT" || fail "DMS IPC health is not checked"
grep -Fq 'findmnt --verify --verbose --tab-file /etc/fstab' "$SCRIPT" || fail "fstab health is not checked"
grep -Fq 'qmllint' "$SCRIPT" || fail "the SDDM QML source is not checked when qmllint exists"
if grep -Fq 'mesa-utils' "$SCRIPT"; then fail "diagnostics request the nonexistent mesa-utils package"; fi
grep -Fq 'No repairs, package operations, service changes, or reboots were performed.' "$SCRIPT" || fail "read-only behavior is not documented"
if grep -Eiq '(^|[[:space:]])(pacman[[:space:]]+-S|systemctl[[:space:]]+(enable|disable|start|stop|restart|mask|unmask|set-default)|rm[[:space:]]+-rf|reboot|shutdown)([[:space:]]|$)' "$SCRIPT"; then
  fail "diagnostic script contains a known system-mutating command"
fi
pass "read-only diagnostic covers SDDM, boot/system/user logs, Hyprland, DMS, fstab, graphics and QML"
