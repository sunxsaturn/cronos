#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-focus-follows-mouse.py"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-focus-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Focus-follows-mouse test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged desktop user"
HOME_DIR="$TMP/home"
CONFIG="$HOME_DIR/.config"
STATE="$HOME_DIR/.local/state"
mkdir -p "$CONFIG/hypr/dms"
cat > "$CONFIG/hypr/hyprland.lua" <<'LUA'
-- DMS generated main config
hl.config({
    input = {
        follow_mouse = 0,
    },
})
require("dms.colors")
require("dms.cursor")
require("dms.binds")
LUA
cat > "$CONFIG/hypr/dms/input.lua" <<'LUA'
hl.config({
    input = {
        kb_layout = "us",
        kb_variant = "intl",
        follow_mouse = 0,
        sensitivity = 0.25,
    },
})
LUA
cp "$CONFIG/hypr/hyprland.lua" "$TMP/hyprland.original"
cp "$CONFIG/hypr/dms/input.lua" "$TMP/input.original"
run_configure() {
  HOME="$HOME_DIR" \
  XDG_CONFIG_HOME="$CONFIG" \
  XDG_STATE_HOME="$STATE" \
  CRONOS_INSTALLER_APPROVED=1 \
    python3 "$SCRIPT" --apply --yes
}
run_configure > "$TMP/first.log"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$CONFIG/hypr/dms/input.lua" ||
  fail "first-run setup did not enable focus-follows-mouse"
grep -Fqx 'require("dms.input")' "$CONFIG/hypr/hyprland.lua" ||
  fail "the DMS input module was not loaded"
grep -Fqx 'require("dms.windowrules")' "$CONFIG/hypr/hyprland.lua" ||
  fail "the DMS window-rules module was not loaded"
[[ "$(grep -Fxc 'require("dms.input")' "$CONFIG/hypr/hyprland.lua")" -eq 1 ]] ||
  fail "hyprland.lua does not contain exactly one active DMS input include"
[[ "$(grep -Fxc 'require("dms.windowrules")' "$CONFIG/hypr/hyprland.lua")" -eq 1 ]] ||
  fail "hyprland.lua does not contain exactly one active DMS window-rules include"
input_line="$(grep -nFx 'require("dms.input")' "$CONFIG/hypr/hyprland.lua" | cut -d: -f1)"
binds_line="$(grep -nFx 'require("dms.binds")' "$CONFIG/hypr/hyprland.lua" | cut -d: -f1)"
rules_line="$(grep -nFx 'require("dms.windowrules")' "$CONFIG/hypr/hyprland.lua" | cut -d: -f1)"
[[ "$input_line" -lt "$binds_line" && "$binds_line" -lt "$rules_line" ]] ||
  fail "DMS fragments were not inserted in the documented module order"
grep -Fq 'sensitivity = 0.25' "$CONFIG/hypr/dms/input.lua" ||
  fail "the user's other input settings were not preserved"
[[ -f "$STATE/cronos/focus-follows-mouse-default.done" ]] ||
  fail "the one-time default marker was not created"
backup_dir="$(find "$STATE/cronos/focus-follows-mouse-backups" -mindepth 1 -maxdepth 1 -type d -name 'focus-*' -print -quit)"
[[ -n "$backup_dir" ]] || fail "private backup directory was not created"
cmp -s "$TMP/hyprland.original" "$backup_dir/hyprland.lua" ||
  fail "the original main Hyprland config was not backed up byte-for-byte"
cmp -s "$TMP/input.original" "$backup_dir/input.lua" ||
  fail "the original DMS input config was not backed up byte-for-byte"
pass "first-run focus default is enabled and DMS input/window rules load in the documented order"
# Simulate a later choice in DMS Settings, then remove the include.
sed -i 's/follow_mouse = 1/follow_mouse = 0/' "$CONFIG/hypr/dms/input.lua"
sed -i '/require("dms.input")/d' "$CONFIG/hypr/hyprland.lua"
cp "$CONFIG/hypr/dms/input.lua" "$TMP/input.user-choice"
run_configure > "$TMP/second.log"
cmp -s "$TMP/input.user-choice" "$CONFIG/hypr/dms/input.lua" ||
  fail "a later user choice to disable focus-follow was overwritten"
grep -Fqx 'require("dms.input")' "$CONFIG/hypr/hyprland.lua" ||
  fail "a missing DMS input module include was not restored"
grep -Fqx 'require("dms.windowrules")' "$CONFIG/hypr/hyprland.lua" ||
  fail "the DMS window-rules module include disappeared"
[[ "$(grep -Fxc 'require("dms.input")' "$CONFIG/hypr/hyprland.lua")" -eq 1 ]] ||
  fail "repair introduced duplicate DMS input includes"
[[ "$(grep -Fxc 'require("dms.windowrules")' "$CONFIG/hypr/hyprland.lua")" -eq 1 ]] ||
  fail "repair introduced duplicate DMS window-rules includes"
cp "$CONFIG/hypr/hyprland.lua" "$TMP/hyprland.after-repair"
cp "$CONFIG/hypr/dms/input.lua" "$TMP/input.after-repair"
run_configure > "$TMP/repeat.log"
cmp -s "$TMP/hyprland.after-repair" "$CONFIG/hypr/hyprland.lua" ||
  fail "repeat setup was not idempotent"
cmp -s "$TMP/input.after-repair" "$CONFIG/hypr/dms/input.lua" ||
  fail "repeat setup changed a later DMS focus preference"
pass "repeat setup repairs the include while preserving the later DMS GUI choice"
