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
grep -Fq 'mouse_refocus = true' "$CONFIG/hypr/dms/input.lua" || fail "first-run setup did not enable mouse refocus"
grep -Fq 'kb_layout = "us"' "$CONFIG/hypr/dms/input.lua" || fail "US keyboard layout was not applied"
grep -Fq 'kb_variant = "intl"' "$CONFIG/hypr/dms/input.lua" || fail "US-International dead-key variant was not applied"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$CONFIG/hypr/hyprland.lua" || fail "main Hyprland mouse focus remains disabled"
grep -Fq 'mouse_refocus = true' "$CONFIG/hypr/hyprland.lua" || fail "main Hyprland mouse refocus is disabled"
grep -Fq 'kb_layout = "us"' "$CONFIG/hypr/hyprland.lua" || fail "main Hyprland US layout was not applied"
grep -Fq 'kb_variant = "intl"' "$CONFIG/hypr/hyprland.lua" || fail "main Hyprland intl variant was not applied"
grep -Fqx 'focus-follows-mouse-default-v3' "$STATE/cronos/focus-follows-mouse-default.done" || fail "the v3 migration marker was not recorded"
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


# Upgrade a previously installed v1 focus marker. It predates the keyboard
# defaults and must receive the explicit US-International configuration once.
UPGRADE_HOME="$TMP/upgrade-home"
UPGRADE_CONFIG="$UPGRADE_HOME/.config"
UPGRADE_STATE="$UPGRADE_HOME/.local/state"
mkdir -p "$UPGRADE_CONFIG/hypr/dms" "$UPGRADE_STATE/cronos"
cat > "$UPGRADE_CONFIG/hypr/hyprland.lua" <<'LUA'
hl.config({ input = { follow_mouse = 0 } })
require("dms.binds")
LUA
cat > "$UPGRADE_CONFIG/hypr/dms/input.lua" <<'LUA'
hl.config({
    input = {
        follow_mouse = 0,
        mouse_refocus = false,
        kb_layout = "br",
        kb_variant = "",
        sensitivity = 0.25,
    },
})
LUA
printf '%s\n' 'focus-follows-mouse-default-v1' > "$UPGRADE_STATE/cronos/focus-follows-mouse-default.done"
HOME="$UPGRADE_HOME" XDG_CONFIG_HOME="$UPGRADE_CONFIG" XDG_STATE_HOME="$UPGRADE_STATE" \
  CRONOS_INSTALLER_APPROVED=1 python3 "$SCRIPT" --apply --yes > "$TMP/upgrade.log"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$UPGRADE_CONFIG/hypr/dms/input.lua" || fail "v1 migration did not enable mouse focus"
grep -Fq 'mouse_refocus = true' "$UPGRADE_CONFIG/hypr/dms/input.lua" || fail "v1 migration did not enable mouse refocus"
grep -Fq 'kb_layout = "us"' "$UPGRADE_CONFIG/hypr/dms/input.lua" || fail "v1 migration did not select US layout"
grep -Fq 'kb_variant = "intl"' "$UPGRADE_CONFIG/hypr/dms/input.lua" || fail "v1 migration did not select US-International dead keys"
grep -Fqx 'focus-follows-mouse-default-v3' "$UPGRADE_STATE/cronos/focus-follows-mouse-default.done" || fail "v1 marker was not upgraded to v3"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$UPGRADE_CONFIG/hypr/hyprland.lua" || fail "v1 main-config focus migration failed"
grep -Fq 'kb_layout = "us"' "$UPGRADE_CONFIG/hypr/hyprland.lua" || fail "v1 main-config layout migration failed"
grep -Fq 'kb_variant = "intl"' "$UPGRADE_CONFIG/hypr/hyprland.lua" || fail "v1 main-config variant migration failed"
pass "old v1 installations migrate to US-International input defaults once"


# Migrate the zero-byte marker emitted by older repair-user-session versions.
# The preceding stage had already applied defaults, so preserve later GUI choices.
LEGACY_HOME="$TMP/legacy-empty-home"
LEGACY_CONFIG="$LEGACY_HOME/.config"
LEGACY_STATE="$LEGACY_HOME/.local/state"
mkdir -p "$LEGACY_CONFIG/hypr/dms" "$LEGACY_STATE/cronos"
cat > "$LEGACY_CONFIG/hypr/hyprland.lua" <<'LUA'
hl.config({ input = { follow_mouse = 0 } })
require("dms.binds")
LUA
cat > "$LEGACY_CONFIG/hypr/dms/input.lua" <<'LUA'
hl.config({
    input = {
        follow_mouse = 0,
        mouse_refocus = false,
        kb_layout = "br",
        kb_variant = "",
        sensitivity = 0.25,
    },
})
LUA
: > "$LEGACY_STATE/cronos/focus-follows-mouse-default.done"
cp "$LEGACY_CONFIG/hypr/dms/input.lua" "$TMP/legacy-empty-input.original"
HOME="$LEGACY_HOME" XDG_CONFIG_HOME="$LEGACY_CONFIG" XDG_STATE_HOME="$LEGACY_STATE" \
  CRONOS_INSTALLER_APPROVED=1 python3 "$SCRIPT" --apply --yes > "$TMP/legacy-empty.log"
cmp -s "$TMP/legacy-empty-input.original" "$LEGACY_CONFIG/hypr/dms/input.lua" ||
  fail "upgrading the legacy empty marker overwrote existing DMS GUI input choices"
grep -Fqx 'focus-follows-mouse-default-v3' "$LEGACY_STATE/cronos/focus-follows-mouse-default.done" ||
  fail "the legacy empty marker was not upgraded to v3"
grep -Fqx 'require("dms.input")' "$LEGACY_CONFIG/hypr/hyprland.lua" ||
  fail "the legacy empty marker migration did not restore the DMS input include"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$LEGACY_CONFIG/hypr/hyprland.lua" || fail "legacy main-config focus migration failed"
grep -Fq 'kb_layout = "us"' "$LEGACY_CONFIG/hypr/hyprland.lua" || fail "legacy main-config layout migration failed"
grep -Fq 'kb_variant = "intl"' "$LEGACY_CONFIG/hypr/hyprland.lua" || fail "legacy main-config variant migration failed"
pass "legacy zero-byte markers migrate safely without overwriting DMS GUI choices"


# DMS can leave follow_mouse absent while the main config explicitly sets it
# to 0. With a v2 marker, fill only absent defaults; preserve explicit GUI choices.
MISSING_HOME="$TMP/missing-focus-home"
MISSING_CONFIG="$MISSING_HOME/.config"
MISSING_STATE="$MISSING_HOME/.local/state"
mkdir -p "$MISSING_CONFIG/hypr/dms" "$MISSING_STATE/cronos"
cat > "$MISSING_CONFIG/hypr/hyprland.lua" <<'LUA'
hl.config({
    input = {
        follow_mouse = 0,
    },
})
require("dms.input")
require("dms.binds")
LUA
cat > "$MISSING_CONFIG/hypr/dms/input.lua" <<'LUA'
hl.config({
    input = {
        kb_layout = "br",
        kb_variant = "",
        sensitivity = 0.25,
    },
})
LUA
printf '%s\n' 'focus-follows-mouse-default-v2' > "$MISSING_STATE/cronos/focus-follows-mouse-default.done"
HOME="$MISSING_HOME" XDG_CONFIG_HOME="$MISSING_CONFIG" XDG_STATE_HOME="$MISSING_STATE" \
  CRONOS_INSTALLER_APPROVED=1 python3 "$SCRIPT" --apply --yes > "$TMP/missing-focus.log"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$MISSING_CONFIG/hypr/dms/input.lua" ||
  fail "the v2 migration did not restore a missing follow_mouse override"
grep -Fq 'mouse_refocus = true' "$MISSING_CONFIG/hypr/dms/input.lua" ||
  fail "the v2 migration did not restore a missing mouse_refocus default"
grep -Fq 'kb_layout = "br"' "$MISSING_CONFIG/hypr/dms/input.lua" ||
  fail "filling missing focus defaults overwrote the explicit keyboard layout"
grep -Fq 'kb_variant = ""' "$MISSING_CONFIG/hypr/dms/input.lua" ||
  fail "filling missing focus defaults overwrote the explicit keyboard variant"
grep -Fq 'sensitivity = 0.25' "$MISSING_CONFIG/hypr/dms/input.lua" ||
  fail "filling missing focus defaults overwrote the mouse sensitivity"
grep -Fqx 'focus-follows-mouse-default-v3' "$MISSING_STATE/cronos/focus-follows-mouse-default.done" || fail "v2 marker was not upgraded to v3"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$MISSING_CONFIG/hypr/hyprland.lua" || fail "v2 main-config focus migration failed"
grep -Fq 'kb_layout = "us"' "$MISSING_CONFIG/hypr/hyprland.lua" || fail "v2 main-config layout migration failed"
grep -Fq 'kb_variant = "intl"' "$MISSING_CONFIG/hypr/hyprland.lua" || fail "v2 main-config variant migration failed"
pass "v2 migration repairs main input defaults and preserves explicit DMS-fragment choices"

# A non-empty DMS input.lua containing comments only is not a user override.
# Restore the active managed input table while preserving the original comments.
COMMENT_HOME="$TMP/comment-only-home"
COMMENT_CONFIG="$COMMENT_HOME/.config"
COMMENT_STATE="$COMMENT_HOME/.local/state"
mkdir -p "$COMMENT_CONFIG/hypr/dms" "$COMMENT_STATE/cronos"
cat > "$COMMENT_CONFIG/hypr/hyprland.lua" <<'LUA'
hl.config({ input = { follow_mouse = 0, kb_layout = "", kb_variant = "" } })
require("dms.input")
require("dms.binds")
require("dms.windowrules")
LUA
cat > "$COMMENT_CONFIG/hypr/dms/input.lua" <<'LUA'
-- Existing DMS input module notes.
-- Keep user comments when restoring the missing active input table.
-- The empty module previously left the conflicting main defaults in effect.
LUA
printf '%s\\n' 'focus-follows-mouse-default-v3' > "$COMMENT_STATE/cronos/focus-follows-mouse-default.done"
cp "$COMMENT_CONFIG/hypr/dms/input.lua" "$TMP/comment-only.original"
run_comment_configure() {
  HOME="$COMMENT_HOME" \\
  XDG_CONFIG_HOME="$COMMENT_CONFIG" \\
  XDG_STATE_HOME="$COMMENT_STATE" \\
  CRONOS_INSTALLER_APPROVED=1 \\
    python3 "$SCRIPT" --apply --yes
}
run_comment_configure > "$TMP/comment-only.log"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$COMMENT_CONFIG/hypr/dms/input.lua" ||
  fail "comments-only DMS input.lua did not regain active focus-follows-mouse defaults"
grep -Fq 'kb_layout = "us"' "$COMMENT_CONFIG/hypr/dms/input.lua" ||
  fail "comments-only DMS input.lua did not regain the US keyboard layout"
grep -Fq 'kb_variant = "intl"' "$COMMENT_CONFIG/hypr/dms/input.lua" ||
  fail "comments-only DMS input.lua did not regain US-International dead keys"
grep -Fq 'Existing DMS input module notes.' "$COMMENT_CONFIG/hypr/dms/input.lua" ||
  fail "recovery discarded existing DMS input comments"
grep -Fqx 'require("dms.input")' "$COMMENT_CONFIG/hypr/hyprland.lua" ||
  fail "recovered DMS input module is not loaded by Hyprland"
[[ "$(cat "$COMMENT_STATE/cronos/focus-follows-mouse-default.done")" == 'focus-follows-mouse-default-v3' ]] ||
  fail "comments-only recovery changed the existing preference migration marker"
COMMENT_BACKUP_DIR="$(find "$COMMENT_STATE/cronos/focus-follows-mouse-backups" -mindepth 1 -maxdepth 1 -type d -name 'focus-*' -print -quit)"
[[ -n "$COMMENT_BACKUP_DIR" ]] || fail "comments-only input recovery did not create a rollback backup"
cmp -s "$TMP/comment-only.original" "$COMMENT_BACKUP_DIR/input.lua" ||
  fail "comments-only input recovery did not preserve the exact original file"
cp "$COMMENT_CONFIG/hypr/dms/input.lua" "$TMP/comment-only.after"
run_comment_configure > "$TMP/comment-only-repeat.log"
cmp -s "$TMP/comment-only.after" "$COMMENT_CONFIG/hypr/dms/input.lua" ||
  fail "comments-only input recovery was not idempotent"
pass "comments-only DMS input modules recover managed defaults, preserve comments and remain idempotent"
