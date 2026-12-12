#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/repair-user-session.sh"
TMP="$(mktemp -d "/tmp/cronos-session-repair-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail(){ printf 'Session repair test: FAIL: %s\n' "$*" >&2; exit 1; }
pass(){ printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged desktop user"
BIN="$TMP/bin"
HOME_DIR="$TMP/home"
STATE="$HOME_DIR/.local/state"
CONFIG="$HOME_DIR/.config"
LOG="$TMP/systemctl.log"
mkdir -p "$BIN" "$HOME_DIR/.config/hypr/dms" "$HOME_DIR/.local/libexec/cronos" "$HOME_DIR/.local/bin"
cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$MOCK_SYSTEMCTL_LOG"
[[ "$1" == --user ]] || exit 2
case "$2" in daemon-reload) exit 0 ;; enable) [[ "$3" == cronos-display-setup.service ]] ;; *) exit 2 ;; esac
MOCK
chmod +x "$BIN/systemctl"

cp "$ROOT/tests/fixtures/legacy-binds-user.lua" "$CONFIG/hypr/dms/binds-user.lua"
cp "$ROOT/tests/fixtures/legacy-layout-pseudotile.lua" "$CONFIG/hypr/dms/layout.lua"
cp "$CONFIG/hypr/dms/layout.lua" "$TMP/layout.original"
cat >> "$CONFIG/hypr/dms/binds-user.lua" <<'CUSTOM'

-- Personal shortcut added after installation; it must survive migration.
hl.bind("CTRL + ALT + Z", hl.dsp.exec_cmd("true"), {
    description = "personal custom shortcut preserved",
})
CUSTOM
cp "$CONFIG/hypr/dms/binds-user.lua" "$TMP/binds.original"
cat > "$HOME_DIR/.local/libexec/cronos/configure-thunar.sh" <<'OLD'
#!/usr/bin/env bash
# cronos Thunar preferences from an older Cronos release.
XFCONF_BIN=xfconf-query
"$XFCONF_BIN" --channel thunar --property /last-view --get
OLD
chmod 0755 "$HOME_DIR/.local/libexec/cronos/configure-thunar.sh"
cp "$HOME_DIR/.local/libexec/cronos/configure-thunar.sh" "$TMP/thunar.original"


cat > "$HOME_DIR/.local/bin/cronos-acceptance" <<'OLD_ACCEPTANCE'
#!/usr/bin/env bash
session_acceptance() {
  view="$(xfconf-query --channel thunar --property /last-view --get 2>/dev/null)" ||
    fail "Thunar Xfconf preferences are unavailable."
  automount="$(xfconf-query --channel thunar-volman --property /automount-drives/enabled --get 2>/dev/null)" ||
    fail "Thunar Xfconf preferences are unavailable."
}
OLD_ACCEPTANCE
chmod 0755 "$HOME_DIR/.local/bin/cronos-acceptance"
cp "$HOME_DIR/.local/bin/cronos-acceptance" "$TMP/acceptance.original"

cat > "$CONFIG/hypr/dms/input.lua" <<'INPUT'
-- The comment's text must not be treated as a Lua setting: follow_mouse = 0.
hl.config({
    input = {
        kb_layout = "us",
        kb_variant = "intl",
        follow_mouse = 0,
        sensitivity = 0.25,
    },
})
INPUT
cp "$CONFIG/hypr/dms/input.lua" "$TMP/input.original"

run_repair() {
  env \
    HOME="$HOME_DIR" \
    XDG_CONFIG_HOME="$CONFIG" \
    XDG_STATE_HOME="$STATE" \
    PATH="$BIN:/usr/bin:/bin" \
    MOCK_SYSTEMCTL_LOG="$LOG" \
    CRONOS_INSTALLER_APPROVED=1 \
    bash "$SCRIPT" --apply --yes
}

run_repair > "$TMP/first.log"
# An upstream-generated user file need not contain a Cronos header. Correct
# invalid keysyms there without deleting personal Super+Enter actions.
cat > "$TMP/dms-generated-binds.lua" <<'GENERIC'
-- DMS-generated user bindings; no project header is present here.
hl.bind("CTRL + ALT + ESC", hl.dsp.exec_cmd("true"), {
    description = "personal shortcut with invalid keysym spelling",
})
hl.bind("SUPER + D", hl.dsp.exec_cmd("dms ipc call spotlight toggle"), {
    description = "old launcher binding must be replaced",
})
hl.bind("SUPER + E", hl.dsp.exec_cmd("old-file-manager"), {
    description = "old file-manager binding must be replaced",
})
hl.bind("SUPER + R", hl.dsp.exec_cmd("old-run-dialog"), {
    description = "old run binding must be replaced",
})
hl.bind("SUPER + RETURN", hl.dsp.exec_cmd("kitty"), {
    description = "personal terminal shortcut must remain",
})
hl.bind("SUPER + T", hl.dsp.exec_cmd("my-personal-terminal"), {
    description = "personal Super+T terminal shortcut must remain",
})
GENERIC
python3 "$ROOT/scripts/migrate-user-bindings.py" "$TMP/dms-generated-binds.lua" > "$TMP/dms-generated-binds.fixed.lua"
python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/dms-generated-binds.fixed.lua" > "$TMP/dms-generated-binds.rule-migrated.lua"
cmp -s "$TMP/dms-generated-binds.fixed.lua" "$TMP/dms-generated-binds.rule-migrated.lua" ||
  fail "an unapproved Kitty rule migration changed a generic DMS-generated file"
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/dms-generated-binds.fixed.lua" > "$TMP/dms-generated-binds.kitty-approved.lua"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$TMP/dms-generated-binds.kitty-approved.lua" ||
  fail "the approved Cronos repair did not add the mandatory Kitty window-state rule"
grep -Fq 'old-file-manager' "$TMP/dms-generated-binds.kitty-approved.lua" ||
  fail "the approved Kitty rule migration removed unrelated personal bindings"
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/dms-generated-binds.kitty-approved.lua" > "$TMP/dms-generated-binds.kitty-idempotent.lua"
cmp -s "$TMP/dms-generated-binds.kitty-approved.lua" "$TMP/dms-generated-binds.kitty-idempotent.lua" ||
  fail "approved Kitty window-rule migration is not idempotent"
pass "generic DMS bindings stay untouched without approval and gain the Kitty guard during approved Cronos repair"
grep -Fq 'CTRL + ALT + Escape' "$TMP/dms-generated-binds.fixed.lua" ||
  fail "an invalid Escape keysym in a DMS-generated file without a Cronos header was not repaired"
grep -Fq 'SUPER + RETURN' "$TMP/dms-generated-binds.fixed.lua" ||
  fail "a personal Super+Return binding in a DMS-generated file was removed"
grep -Fq 'my-personal-terminal' "$TMP/dms-generated-binds.fixed.lua" ||
  fail "a personal Super+T binding in a DMS-generated file was changed"
! grep -Fq 'hl.unbind("SUPER + T")' "$TMP/dms-generated-binds.fixed.lua" ||
  fail "Cronos unexpectedly overrode a personal Super+T binding"
! grep -Fq ' + ESC' "$TMP/dms-generated-binds.fixed.lua" ||
  fail "an invalid ESC keysym remains in a DMS-generated file"
for entry in \
  'hl.unbind("SUPER + D")' \
  'hl.bind("SUPER + D", hl.dsp.exec_cmd("dms ipc call launcher toggleWith apps")' \
  'hl.unbind("SUPER + E")' \
  'hl.bind("SUPER + E", hl.dsp.exec_cmd("thunar")' \
  'hl.unbind("SUPER + R")' \
  'hl.bind("SUPER + R", hl.dsp.exec_cmd("firefox")'; do
  grep -Fq "$entry" "$TMP/dms-generated-binds.fixed.lua" ||
    fail "requested shortcut migration is missing: $entry"
done
grep -Fq 'old launcher binding must be replaced' "$TMP/dms-generated-binds.fixed.lua" ||
  fail "the original conflicting shortcut was not retained before the final override"
python3 "$ROOT/scripts/migrate-user-bindings.py" "$TMP/dms-generated-binds.fixed.lua" > "$TMP/dms-generated-binds.idempotent.lua"
cmp -s "$TMP/dms-generated-binds.fixed.lua" "$TMP/dms-generated-binds.idempotent.lua" ||
  fail "requested shortcut migration is not idempotent"
pass "requested Super+D/E/R shortcuts replace conflicts even in DMS-generated files without a Cronos header"
pass "invalid Escape keysyms are repaired even when DMS-generated files have no Cronos header"

cat > "$TMP/cronos-kitty-bind.lua" <<'LEGACY_KITTY'
-- Cronos DMS user shortcut from the prior release.
local mod = "SUPER"
hl.bind(mod .. " + RETURN", hl.dsp.exec_cmd("kitty --start-as=normal"), {
    description = "Open a normal Kitty window",
})
LEGACY_KITTY
python3 "$ROOT/scripts/migrate-user-bindings.py" "$TMP/cronos-kitty-bind.lua" > "$TMP/cronos-kitty-bind.bindings.lua"
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/cronos-kitty-bind.bindings.lua" > "$TMP/cronos-kitty-bind.fixed.lua"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "an older Cronos profile did not receive the persistent Kitty window-state rule"
grep -Fq 'tile = true' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the migrated Kitty rule does not keep the window in the tiling tree"
grep -Fq 'pseudo = false' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the migrated Kitty rule does not use ordinary tiling"
! grep -Fq 'pseudotile = true' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the migration emitted an unsupported global Dwindle pseudotile option"
grep -Fq 'hl.unbind("SUPER + Return")' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the prior Cronos shortcut did not replace DMS's default terminal binding"
grep -Fq 'kitty --single-instance=no --start-as=normal' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the exact prior Cronos Super+Return Kitty command was not upgraded"
grep -Fq 'hl.unbind("SUPER + T")' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the legacy Cronos fragment did not keep DMS's separate Super+T shortcut unbound"
! grep -Fq 'hl.bind("SUPER + T"' "$TMP/cronos-kitty-bind.fixed.lua" ||
  fail "the legacy Cronos migration unexpectedly bound Super+T"
python3 "$ROOT/scripts/migrate-user-bindings.py" "$TMP/cronos-kitty-bind.fixed.lua" > "$TMP/cronos-kitty-bind.second-bindings.lua"
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/cronos-kitty-bind.second-bindings.lua" > "$TMP/cronos-kitty-bind.idempotent.lua"
cmp -s "$TMP/cronos-kitty-bind.fixed.lua" "$TMP/cronos-kitty-bind.idempotent.lua" ||
  fail "the combined shortcut and Kitty rule migration is not idempotent"
cat > "$TMP/cronos-kitty-guard-pseudo.lua" <<'OLD_RULE'
-- Cronos old user config.
hl.bind("CTRL + ALT + Z", hl.dsp.exec_cmd("true"), {})
hl.window_rule({
    name = "cronos-kitty-window-state-guard",
    match = { class = "^(kitty)$" },
    fullscreen = false,
    fullscreen_state = "0 0",
    maximize = false,
    tile = true,
    pseudo = true,
    suppress_event = "fullscreen maximize fullscreenoutput",
})
OLD_RULE
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/cronos-kitty-guard-pseudo.lua" > "$TMP/cronos-kitty-guard-fixed.lua"
grep -Fq 'pseudo = false' "$TMP/cronos-kitty-guard-fixed.lua" ||
  fail "an existing pseudotiled Kitty rule was not migrated to ordinary tiling"
! grep -Fq 'pseudo = true' "$TMP/cronos-kitty-guard-fixed.lua" ||
  fail "the old Kitty pseudotiling effect remains after migration"
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/cronos-kitty-guard-fixed.lua" > "$TMP/cronos-kitty-guard-idempotent.lua"
cmp -s "$TMP/cronos-kitty-guard-fixed.lua" "$TMP/cronos-kitty-guard-idempotent.lua" ||
  fail "the legacy pseudotiling migration is not idempotent"
pass "legacy Kitty pseudotiling is migrated to ordinary tiling idempotently"

cat > "$TMP/cronos-dwindle-override.lua" <<'OLD_DWINDLE'
-- Cronos DMS user file with the obsolete managed global override.
-- CRONOS_DWINDLE_PSEUDOTILE_BEGIN
hl.config({
    dwindle = {
        pseudotile = false,
    },
})
-- CRONOS_DWINDLE_PSEUDOTILE_END
hl.bind("CTRL + ALT + Z", hl.dsp.exec_cmd("true"), {
    description = "personal shortcut preserved",
})
OLD_DWINDLE
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/cronos-dwindle-override.lua" > "$TMP/cronos-dwindle-override-fixed.lua"
! grep -Fq -- '-- CRONOS_DWINDLE_PSEUDOTILE_BEGIN' "$TMP/cronos-dwindle-override-fixed.lua" ||
  fail "the obsolete managed Dwindle override block was not removed"
! grep -Fq 'pseudotile = false' "$TMP/cronos-dwindle-override-fixed.lua" ||
  fail "the obsolete global Dwindle setting remains after migration"
grep -Fq 'personal shortcut preserved' "$TMP/cronos-dwindle-override-fixed.lua" ||
  fail "the obsolete-setting migration removed an unrelated personal shortcut"
CRONOS_INSTALLER_APPROVED=1 python3 "$ROOT/scripts/migrate-kitty-window-rule.py" "$TMP/cronos-dwindle-override-fixed.lua" > "$TMP/cronos-dwindle-override-idempotent.lua"
cmp -s "$TMP/cronos-dwindle-override-fixed.lua" "$TMP/cronos-dwindle-override-idempotent.lua" ||
  fail "the obsolete Dwindle block cleanup is not idempotent"
pass "the obsolete Cronos Dwindle block is removed while personal shortcuts are preserved"

grep -Fq 'hl.unbind("SUPER + Return")' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the migrated user config did not unbind DMS's default terminal shortcut"
grep -Fq 'kitty --single-instance=no --start-as=normal' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the migrated user config did not install an isolated normal Kitty terminal shortcut"
grep -Fq 'hl.unbind("SUPER + T")' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the migrated user config did not preserve Super+T as unbound"
! grep -Fq 'hl.bind("SUPER + T"' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the migrated user config unexpectedly bound Super+T"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the existing user profile did not receive the Kitty window-state rule"
grep -Fq 'pseudo = false' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the existing user profile did not receive ordinary Kitty tiling"
! grep -Fq -- '-- CRONOS_DWINDLE_PSEUDOTILE_BEGIN' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the existing user profile retained the obsolete Dwindle block"
! grep -Fq 'pseudotile = true' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the existing user profile retained the removed global Dwindle option"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the canonical Cronos Kitty non-fullscreen window rule is missing"
grep -Fq 'fullscreen = false' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the canonical Kitty window rule does not disable fullscreen"
grep -Fq 'suppress_event = "fullscreen maximize fullscreenoutput"' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the canonical Kitty window rule does not suppress fullscreen/maximize requests"
grep -Fq 'pseudo = false' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "clean-install defaults do not use ordinary Kitty tiling"
! grep -Fq 'pseudotile = true' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "clean-install defaults contain the removed global Dwindle option"
! grep -Fq 'pseudotile = true' "$ROOT/config/hypr/dms/layout.lua" ||
  fail "clean-install DMS layout contains the removed global Dwindle option"
grep -Fq 'hl.unbind("SUPER + Return")' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the clean-install defaults do not replace DMS's Super+Return terminal shortcut"
grep -Fq 'hl.bind("SUPER + Return", hl.dsp.exec_cmd("kitty --single-instance=no --start-as=normal")' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the clean-install Super+Return shortcut does not launch Kitty in a normal isolated OS window"
grep -Fq 'hl.unbind("SUPER + T")' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the clean-install defaults do not keep Super+T unbound"
for entry in \
  'hl.unbind("SUPER + D")' \
  'hl.bind("SUPER + D", hl.dsp.exec_cmd("dms ipc call launcher toggleWith apps")' \
  'hl.unbind("SUPER + E")' \
  'hl.bind("SUPER + E", hl.dsp.exec_cmd("thunar")' \
  'hl.unbind("SUPER + R")' \
  'hl.bind("SUPER + R", hl.dsp.exec_cmd("firefox")'; do
  grep -Fq "$entry" "$ROOT/config/hypr/dms/binds-user.lua" ||
    fail "clean-install shortcut is missing: $entry"
done
! grep -Fq 'hl.bind("SUPER + T"' "$ROOT/config/hypr/dms/binds-user.lua" ||
  fail "the clean-install defaults unexpectedly bind Super+T"
pass "clean-install defaults guard Kitty's window state and keep the user's Super+T unbound"
! grep -Fq 'mod .. " + RETURN"' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the duplicate Super+Enter Kitty binding remains"
! grep -Fq 'hyprctl dispatch killactive' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "the obsolete duplicate Super+Q close binding remains"
grep -Fq 'CTRL + ALT + Escape' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "ESC was not migrated to the supported Escape key"
grep -Fq 'personal custom shortcut preserved' "$CONFIG/hypr/dms/binds-user.lua" ||
  fail "a personal shortcut was lost"

cat > "$TMP/input-without-focus.lua" <<'NOFOCUS'
hl.config({
    input = {
        kb_layout = "us",
        touchpad = {
            natural_scroll = true,
        },
    },
})
NOFOCUS
python3 "$ROOT/scripts/migrate-focus-follows-mouse.py" "$TMP/input-without-focus.lua" > "$TMP/input-without-focus.fixed.lua"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$TMP/input-without-focus.fixed.lua" ||
  fail "focus migration did not add follow_mouse to a DMS input file without the property"
! grep -Fq '\\n' "$TMP/input-without-focus.fixed.lua" ||
  fail "focus migration emitted a literal backslash-n instead of a Lua line break"
grep -Eq '^[[:space:]]*touchpad[[:space:]]*=' "$TMP/input-without-focus.fixed.lua" ||
  fail "focus migration damaged the existing touchpad table"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$CONFIG/hypr/dms/input.lua" ||
  fail "focus-follows-mouse was not enabled in the DMS input include"
grep -Fq 'kb_variant = "intl"' "$CONFIG/hypr/dms/input.lua" ||
  fail "the user's keyboard layout was not preserved"
grep -Fq 'sensitivity = 0.25' "$CONFIG/hypr/dms/input.lua" ||
  fail "the user's mouse sensitivity was not preserved"
[[ -f "$STATE/cronos/focus-follows-mouse-default.done" ]] ||
  fail "the one-time focus default marker was not recorded"
grep -Fqx 'focus-follows-mouse-default-v2' "$STATE/cronos/focus-follows-mouse-default.done" ||
  fail "the session repair stage did not write the versioned focus marker"
cmp -s "$ROOT/scripts/configure-thunar.sh" "$HOME_DIR/.local/libexec/cronos/configure-thunar.sh" ||
  fail "the stale Thunar helper was not upgraded to the trusted current source"
cmp -s "$ROOT/scripts/accept-cronos.sh" "$HOME_DIR/.local/bin/cronos-acceptance" ||
  fail "the stale graphical acceptance helper was not upgraded to the trusted current source"
grep -Fq 'read_xfconf_property()' "$HOME_DIR/.local/bin/cronos-acceptance" ||
  fail "the installed graphical acceptance helper does not contain the current Xfconf retry"
if grep -Fq -- '/last-view --get' "$HOME_DIR/.local/bin/cronos-acceptance"; then
  fail "the installed graphical acceptance helper still uses unsupported Xfconf --get syntax"
fi
if grep -Eiq '^[[:space:]]*"?(\$XFCONF_BIN|xfconf-query)"?[[:space:]].*--get(-type)?([[:space:]]|$)' "$HOME_DIR/.local/libexec/cronos/configure-thunar.sh"; then
  fail "the current Thunar helper still invokes the obsolete option"
fi
[[ -x "$HOME_DIR/.local/bin/cronos-display-setup" ]] ||
  fail "the monitor setup helper was not deployed"
[[ -s "$CONFIG/systemd/user/cronos-display-setup.service" ]] ||
  fail "the display setup unit was not deployed"
grep -Fq 'daemon-reload' "$LOG" || fail "the user systemd manager was not reloaded"
grep -Fq 'enable cronos-display-setup.service' "$LOG" || fail "the one-time display service was not enabled"

backup_dir="$(find "$STATE/cronos/session-repair-backups" -mindepth 1 -maxdepth 1 -type d -name 'repair-*' -print -quit)"
[[ -n "$backup_dir" ]] || fail "no private repair backup was created"
cmp -s "$TMP/binds.original" "$backup_dir/binds-user.lua" ||
  fail "the pre-migration keybindings were not backed up byte-for-byte"
cmp -s "$TMP/layout.original" "$backup_dir/layout.lua" ||
  fail "the obsolete DMS layout was not backed up byte-for-byte"
cmp -s "$ROOT/config/hypr/dms/layout.lua" "$CONFIG/hypr/dms/layout.lua" ||
  fail "the exact obsolete Cronos DMS layout was not migrated to the current supported layout"
! grep -Fq 'pseudotile = true' "$CONFIG/hypr/dms/layout.lua" ||
  fail "the removed global Dwindle pseudotile setting remains in the deployed layout"
cmp -s "$TMP/thunar.original" "$backup_dir/configure-thunar.sh" ||
  fail "the previous Thunar helper was not backed up byte-for-byte"
cmp -s "$TMP/acceptance.original" "$backup_dir/cronos-acceptance" ||
  fail "the stale graphical acceptance helper was not backed up byte-for-byte"
cmp -s "$TMP/input.original" "$backup_dir/input.lua" ||
  fail "the original DMS input preferences were not backed up byte-for-byte"
pass "legacy DMS shortcuts are migrated with backups while personal additions are preserved"
pass "the stale Thunar Xfconf helper is replaced only after its backup"
pass "the stale graphical acceptance helper is replaced only after its backup"
# A different real historical release must also be recognized by its exact
# Git blob, not by loose filename/content heuristics.
fixture_blob="$(python3 - "$ROOT/tests/fixtures/legacy-acceptance-helper.sh" <<'PY'
import hashlib
import pathlib
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
print(hashlib.sha1(b"blob " + str(len(data)).encode("ascii") + b"\0" + data).hexdigest())
PY
)"
[[ "$fixture_blob" == e3c73db6c771f94bac965ca74cd65af0e1789268 ]] ||
  fail "historical acceptance fixture no longer matches its exact repository blob"
cp "$ROOT/tests/fixtures/legacy-acceptance-helper.sh" "$HOME_DIR/.local/bin/cronos-acceptance"
cp "$HOME_DIR/.local/bin/cronos-acceptance" "$TMP/acceptance.historical.original"
run_repair > "$TMP/historical.log"
cmp -s "$ROOT/scripts/accept-cronos.sh" "$HOME_DIR/.local/bin/cronos-acceptance" ||
  fail "an exact historical Cronos acceptance helper was not upgraded"
historical_backup_verified=0
while IFS= read -r candidate; do
  if cmp -s "$TMP/acceptance.historical.original" "$candidate"; then
    historical_backup_verified=1
    break
  fi
done < <(find "$STATE/cronos/session-repair-backups" -mindepth 2 -maxdepth 2 -type f -name cronos-acceptance)
[[ "$historical_backup_verified" == 1 ]] ||
  fail "the exact historical acceptance helper was not backed up before replacement"
pass "exact historical Cronos acceptance helpers are recognized, privately backed up and upgraded"

# This historical helper version was found on the owner's physical Arch runner.
# Its exact Git blob is checked against repository history before being allowed.
runner_helper_blob="$(python3 - "$ROOT/tests/fixtures/legacy-acceptance-helper-577f.sh" <<'PY'
import hashlib
import pathlib
import sys

data = pathlib.Path(sys.argv[1]).read_bytes()
print(hashlib.sha1(b"blob " + str(len(data)).encode("ascii") + b"\0" + data).hexdigest())
PY
)"
[[ "$runner_helper_blob" == 577f0714b105f7b1154ebfe5dbac0b6444d1ce89 ]] ||
  fail "the physical runner's historical acceptance helper fixture hash is incorrect"
cp "$ROOT/tests/fixtures/legacy-acceptance-helper-577f.sh" "$HOME_DIR/.local/bin/cronos-acceptance"
cp "$HOME_DIR/.local/bin/cronos-acceptance" "$TMP/acceptance.runner-original"
run_repair > "$TMP/runner-historical.log"
cmp -s "$ROOT/scripts/accept-cronos.sh" "$HOME_DIR/.local/bin/cronos-acceptance" ||
  fail "the physical runner's exact historical acceptance helper was not upgraded"
runner_backup_verified=0
while IFS= read -r candidate; do
  if cmp -s "$TMP/acceptance.runner-original" "$candidate"; then
    runner_backup_verified=1
    break
  fi
done < <(find "$STATE/cronos/session-repair-backups" -mindepth 2 -maxdepth 2 -type f -name cronos-acceptance)
[[ "$runner_backup_verified" == 1 ]] ||
  fail "the physical runner's historical acceptance helper was not backed up exactly"
pass "the exact acceptance-helper revision found on the physical Arch runner is migrated safely"
pass "the first-login display helper and systemd unit are installed"

# Simulate the owner changing the DMS toggle after the first-run default,
# then inject the exact malformed separator emitted by the earlier migration.
sed 's/follow_mouse = 1/follow_mouse = 0/' "$CONFIG/hypr/dms/input.lua" > "$TMP/input.user-choice.lua"
python3 - "$TMP/input.user-choice.lua" <<'PY'
from pathlib import Path
import sys
path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
text = text.replace("follow_mouse = 0,\n        sensitivity", "follow_mouse = 0,\\n        sensitivity", 1)
path.write_text(text, encoding="utf-8")
PY
cp "$TMP/input.user-choice.lua" "$TMP/input.malformed.original"
mv "$TMP/input.user-choice.lua" "$CONFIG/hypr/dms/input.lua"
backup_count="$(find "$STATE/cronos/session-repair-backups" -mindepth 1 -maxdepth 1 -type d -name 'repair-*' | wc -l)"
run_repair > "$TMP/repeat.log"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*0' "$CONFIG/hypr/dms/input.lua" ||
  fail "repeat repair overwrote a later DMS GUI choice"
! grep -Fq '\\n' "$CONFIG/hypr/dms/input.lua" ||
  fail "repeat repair did not fix the malformed legacy line break"
after_count="$(find "$STATE/cronos/session-repair-backups" -mindepth 1 -maxdepth 1 -type d -name 'repair-*' | wc -l)"
[[ "$after_count" == "$((backup_count + 1))" ]] ||
  fail "the malformed input file was not backed up exactly once before repair"
backup_verified=0
while IFS= read -r candidate; do
  if cmp -s "$TMP/input.malformed.original" "$candidate"; then
    backup_verified=1
    break
  fi
done < <(find "$STATE/cronos/session-repair-backups" -mindepth 2 -maxdepth 2 -type f -name input.lua)
[[ "$backup_verified" == 1 ]] ||
  fail "the malformed DMS input file was not preserved byte-for-byte in its backup"
before_idempotent_count="$after_count"
run_repair > "$TMP/idempotent.log"
final_count="$(find "$STATE/cronos/session-repair-backups" -mindepth 1 -maxdepth 1 -type d -name 'repair-*' | wc -l)"
[[ "$before_idempotent_count" == "$final_count" ]] ||
  fail "a valid repeat repair created an unnecessary backup"
grep -Fq "already current" "$TMP/repeat.log" || fail "repeat repair was not idempotent"
pass "repeat repair is idempotent"

# The exact historical acceptance helper observed on the owner machine.
# Its repository blob hash is allowlisted by the migration and it must be
# preserved byte-for-byte before being replaced with the current helper.
cp "$ROOT/tests/fixtures/legacy-acceptance-helper-0fb1.sh" "$HOME_DIR/.local/bin/cronos-acceptance"
cp "$HOME_DIR/.local/bin/cronos-acceptance" "$TMP/acceptance.0fb1.original"
run_repair > "$TMP/acceptance-0fb1.log"
cmp -s "$ROOT/scripts/accept-cronos.sh" "$HOME_DIR/.local/bin/cronos-acceptance" ||
  fail "the exact historical acceptance helper found on the owner machine was not upgraded"
owner_helper_backup_verified=0
while IFS= read -r candidate; do
  if cmp -s "$TMP/acceptance.0fb1.original" "$candidate"; then
    owner_helper_backup_verified=1
    break
  fi
done < <(find "$STATE/cronos/session-repair-backups" -mindepth 2 -maxdepth 2 -type f -name cronos-acceptance)
[[ "$owner_helper_backup_verified" == 1 ]] ||
  fail "the exact owner-machine acceptance helper was not backed up byte-for-byte"
pass "the exact acceptance helper observed on the owner machine is backed up and upgraded safely"

printf '\nUser session repair tests: PASS\n'
