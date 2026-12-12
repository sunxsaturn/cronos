#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
RULES="$ROOT/config/hypr/dms/windowrules.lua"
AUTOSTART="$ROOT/config/autostart"
fail() { printf 'Window behavior test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

[[ -f "$RULES" ]] || fail "DMS window rules are missing"
BINDS="$ROOT/config/hypr/dms/binds-user.lua"
[[ -f "$BINDS" ]] || fail "DMS user bindings are missing"
grep -Fq 'hl.unbind("SUPER + Return")' "$BINDS" || fail "Cronos must replace DMS's default terminal binding"
grep -Fq 'hl.dsp.exec_cmd("kitty --single-instance=no --start-as=normal")' "$BINDS" || fail "Super+Return must launch a fresh Kitty OS window in normal state"
grep -Fq 'Open a normal Kitty window' "$BINDS" || fail "the Kitty terminal binding description is missing"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$BINDS" || fail "the persistent Kitty window-state rule is missing from the Cronos-owned module"
grep -Fq 'class = "^(kitty)$"' "$BINDS" || fail "the Kitty window class rule is missing"
grep -Fq 'fullscreen = false' "$BINDS" || fail "Kitty must not start fullscreen"
grep -Fq 'fullscreen_state = "0 0"' "$BINDS" || fail "Kitty client and compositor fullscreen states must start clear"
grep -Fq 'maximize = false' "$BINDS" || fail "Kitty must not start maximized"
grep -Fq 'tile = true' "$BINDS" || fail "Kitty must start as a tiled window"
grep -Fq 'suppress_event = "fullscreen maximize fullscreenoutput"' "$BINDS" || fail "Kitty fullscreen/maximize requests must be suppressed"
pass "Cronos-owned DMS user module enforces tiled, non-fullscreen state for every Kitty OS window"
grep -Fq 'workspace = "1 silent"' "$RULES" || fail "workspace 1 must open silently"
grep -Fq 'workspace = "2 silent"' "$RULES" || fail "workspace 2 must open silently"
grep -Fq 'class = "^(firefox)$"' "$RULES" || fail "Firefox workspace rule is missing"
grep -Fq 'class = "^(Spotify|spotify)$"' "$RULES" || fail "Spotify workspace rule is missing"
grep -Fq 'class = "^(steam|steam_app_[0-9]+)$"' "$RULES" || fail "Steam workspace rule is missing"
grep -Fq 'class = "^(discord|Discord)$"' "$RULES" || fail "Discord workspace rule is missing"
pass "Firefox/Spotify and Steam/Discord workspace assignments stay silent"

grep -Fq 'name = "cronos-papers-document-tabs"' "$RULES" || fail "Papers tab grouping rule is missing"
grep -Fq 'class = "^(org\\.gnome\\.Papers)$"' "$RULES" || fail "Papers window class match is missing"
grep -Fq 'group = "set"' "$RULES" || fail "Papers windows are not grouped"
pass "Papers document windows use native Hyprland window grouping as the tabs fallback"

grep -A4 -Fq 'match = { modal = true }' "$RULES" || fail "the live DMS modal window rule is missing"
grep -A4 -F 'match = { modal = true }' "$RULES" | grep -Fq 'float = true' ||
  fail "modal dialogs should float as in the live DMS profile"
if grep -A4 -F 'match = { modal = true }' "$RULES" | grep -Fq 'center = true'; then
  fail "Cronos must not add modal centering that is absent from the live DMS profile"
fi
for app in firefox spotify steam discord easyeffects; do
  [[ -s "$AUTOSTART/cronos-$app.desktop" ]] || fail "the $app autostart entry is missing"
done
pass "the approved application autostart entries are present"

printf '\nWindow behavior tests: PASS\n'
