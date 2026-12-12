#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
DEPLOYER="$ROOT/scripts/deploy-user-config.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-deploy-test.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'TEST FAILURE: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/home/.config/kitty" "$TEMP_ROOT/home/.config/hypr/dms"
printf 'existing user Kitty configuration\n' > "$TEMP_ROOT/home/.config/kitty/kitty.conf"
: > "$TEMP_ROOT/home/.zshrc"
cp "$TEMP_ROOT/home/.config/kitty/kitty.conf" "$TEMP_ROOT/kitty.original"
cat > "$TEMP_ROOT/home/.config/hypr/dms/windowrules.lua" <<'LUA'
-- DMS Settings -> Applications -> Window rules can edit these graphically.

hl.window_rule({
    name = "cronos-firefox-workspace",
    match = { class = "^(firefox)$" },
    workspace = "1 silent",
})
hl.window_rule({
    name = "cronos-spotify-workspace",
    match = { class = "^(Spotify|spotify)$" },
    workspace = "1 silent",
})
hl.window_rule({
    name = "cronos-steam-workspace",
    match = { class = "^(steam|steam_app_[0-9]+)$" },
    workspace = "2 silent",
})
hl.window_rule({
    name = "cronos-discord-workspace",
    match = { class = "^(discord|Discord)$" },
    workspace = "2 silent",
})
-- Papers opens separate document windows; Hyprland groups them as tabs.
-- This keeps document switching in the desktop without replacing Papers.
hl.window_rule({
    name = "cronos-papers-document-tabs",
    match = { class = "^(org\\.gnome\\.Papers)$" },
    group = "set",
})
hl.window_rule({
    name = "cronos-modal-dialogs",
    match = { modal = true },
    float = true,
    center = true,
})
hl.window_rule({
    name = "cronos-dms-shell",
    match = { class = "^(dev\\.duxlabs\\.shell)$" },
    float = true,
    center = true,
})
LUA
fixture_rules_sha="$( { printf 'blob %s\0' "$(stat -c %s "$TEMP_ROOT/home/.config/hypr/dms/windowrules.lua")"; cat "$TEMP_ROOT/home/.config/hypr/dms/windowrules.lua"; } | sha1sum | awk '{print $1}')"
[[ "$fixture_rules_sha" == 146fe1eea20ac0ea5bc7ea9b5b72527d20e6abdb ]] || fail "legacy window-rules fixture does not match the exact previously shipped Cronos file"
cp "$ROOT/tests/fixtures/legacy-binds-user.lua" "$TEMP_ROOT/home/.config/hypr/dms/binds-user.lua"
legacy_blob="$( { printf 'blob %s\0' "$(stat -c %s "$ROOT/tests/fixtures/legacy-binds-user.lua")"; cat "$ROOT/tests/fixtures/legacy-binds-user.lua"; } | sha1sum | awk '{print $1}')"
[[ "$legacy_blob" == e5dfc4dccc296ec29fea7b3ef5e8473c119bd101 ]] ||
  fail "legacy bindings fixture does not match the exact previously shipped Cronos file"

run_deployer() {
  HOME="$TEMP_ROOT/home" \
  XDG_STATE_HOME="$TEMP_ROOT/home/.state" \
    CRONOS_INSTALLER_APPROVED=1 \
    bash "$DEPLOYER" "$@"
}

if env -u CRONOS_INSTALLER_APPROVED HOME="$TEMP_ROOT/home" XDG_STATE_HOME="$TEMP_ROOT/home/.state" \
  bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/unapproved-yes.log" 2>&1; then
  fail "unapproved unattended user-config deployment unexpectedly succeeded"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TEMP_ROOT/unapproved-yes.log" ||
  fail "unattended user-config approval refusal was not reported"

run_deployer --dry-run > "$TEMP_ROOT/dry-run.log"
[[ ! -e "$TEMP_ROOT/home/.config/hypr/dms/layout.lua" ]] ||
  fail "dry-run created a configuration file"
grep -q 'skip-nonempty.*config/kitty/kitty.conf' "$TEMP_ROOT/dry-run.log" ||
  fail "dry-run did not identify a protected non-empty user file"
grep -q 'upgrade-managed.*config/hypr/dms/binds-user.lua' "$TEMP_ROOT/dry-run.log" ||
  fail "dry-run did not identify the exact old Cronos bindings as safely upgradeable"
grep -q 'upgrade-managed.*config/hypr/dms/windowrules.lua' "$TEMP_ROOT/dry-run.log" ||
  fail "dry-run did not identify the exact old Cronos window rules as safely upgradeable"
pass "dry-run previews without creating files"

run_deployer --apply --yes > "$TEMP_ROOT/apply.log"
[[ -s "$TEMP_ROOT/home/.config/hypr/dms/layout.lua" ]] ||
  fail "DMS layout fragment was not installed"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$TEMP_ROOT/home/.config/hypr/dms/binds-user.lua" ||
  fail "the durable Kitty creation-time tiled-window rule was not deployed in the Cronos-owned module"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-screenshot" ]] ||
  fail "screenshot helper was not installed as executable"
[[ -s "$TEMP_ROOT/home/.config/swayimg/init.lua" ]] ||
  fail "Swayimg configuration was not installed"
[[ -s "$TEMP_ROOT/home/.config/environment.d/90-cronos-theme.conf" ]] ||
  fail "DMS and Qt theme environment defaults were not installed"
[[ -s "$TEMP_ROOT/home/.config/gtk-3.0/settings.ini" ]] ||
  fail "GTK theme settings were not installed"
[[ -s "$TEMP_ROOT/home/.config/fastfetch/config.jsonc" ]] ||
  fail "the minimal wallpaper-synced Fastfetch profile was not installed"
cmp -s "$TEMP_ROOT/kitty.original" "$TEMP_ROOT/home/.config/kitty/kitty.conf" ||
  fail "non-empty Kitty configuration was overwritten"
[[ -s "$TEMP_ROOT/home/.zshrc" ]] ||
  fail "empty Zsh configuration placeholder was not populated"
cmp -s "$ROOT/config/hypr/dms/binds-user.lua" "$TEMP_ROOT/home/.config/hypr/dms/binds-user.lua" ||
  fail "the exact old Cronos bindings were not upgraded"
legacy_backup="$(find "$TEMP_ROOT/home/.state/cronos" -type f -path '*/config-backups-*/.config/hypr/dms/binds-user.lua' -print -quit)"
[[ -n "$legacy_backup" ]] || fail "the legacy Cronos binding backup is missing"
cmp -s "$ROOT/tests/fixtures/legacy-binds-user.lua" "$legacy_backup" ||
  fail "the old Cronos bindings backup is not byte-for-byte exact"
legacy_rules_backup="$(find "$TEMP_ROOT/home/.state/cronos" -type f -path '*/config-backups-*/.config/hypr/dms/windowrules.lua' -print -quit)"
[[ -n "$legacy_rules_backup" ]] || fail "the legacy Cronos window-rules backup is missing"
[[ -x "$TEMP_ROOT/home/.local/libexec/cronos/configure-thunar.sh" ]] ||
  fail "the current Thunar GUI-session helper was not deployed"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-acceptance" ]] ||
  fail "the current graphical acceptance helper was not deployed"
pass "apply safely upgrades exact prior Cronos defaults with private backups and preserves unrelated files"

KITTY_UPGRADE_HOME="$TEMP_ROOT/kitty-upgrade-home"
mkdir -p "$KITTY_UPGRADE_HOME/.config/hypr/dms"
sed \
  -e 's/-- Kitty starts as a normal tiled window, including subsequent OS windows./-- Kitty starts as a normal tiled window. Fullscreen remains available manually./' \
  -e '/-- Keep both the compositor and client fullscreen states clear, and ignore/d' \
  -e '/-- app-originated fullscreen\/maximize requests. Manual compositor shortcuts/d' \
  -e '/-- remain available./d' \
  -e '/fullscreen_state = "0 0",/d' \
  -e '/maximize = false,/d' \
  -e '/suppress_event = "fullscreen maximize fullscreenoutput"/d' \
  "$ROOT/config/hypr/dms/windowrules.lua" > "$KITTY_UPGRADE_HOME/.config/hypr/dms/windowrules.lua"
kitty_legacy_blob="$( { printf 'blob %s\0' "$(stat -c %s "$KITTY_UPGRADE_HOME/.config/hypr/dms/windowrules.lua")"; cat "$KITTY_UPGRADE_HOME/.config/hypr/dms/windowrules.lua"; } | sha1sum | awk '{print $1}')"
[[ "$kitty_legacy_blob" == 5298fbfe1f3f79da792b129db3dad8c3c7ce9c11 ]] || fail "the previous Kitty window-rule fixture does not match its exact shipped Cronos hash"
cp "$KITTY_UPGRADE_HOME/.config/hypr/dms/windowrules.lua" "$TEMP_ROOT/kitty-windowrules.original"
HOME="$KITTY_UPGRADE_HOME" XDG_STATE_HOME="$KITTY_UPGRADE_HOME/.state" CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --dry-run > "$TEMP_ROOT/kitty-upgrade-dry-run.log"
grep -q 'upgrade-managed.*config/hypr/dms/windowrules.lua' "$TEMP_ROOT/kitty-upgrade-dry-run.log" || fail "the previous Kitty window rule was not recognized as safely upgradeable"
HOME="$KITTY_UPGRADE_HOME" XDG_STATE_HOME="$KITTY_UPGRADE_HOME/.state" CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/kitty-upgrade-apply.log"
grep -Fq 'maximize = false' "$KITTY_UPGRADE_HOME/.config/hypr/dms/windowrules.lua" || fail "the previous Kitty rule was not upgraded to clear maximized state"
kitty_windowrules_backup="$(find "$KITTY_UPGRADE_HOME/.state/cronos" -type f -path '*/config-backups-*/.config/hypr/dms/windowrules.lua' -print -quit)"
[[ -n "$kitty_windowrules_backup" ]] || fail "the previous Kitty window rules were not backed up"
cmp -s "$TEMP_ROOT/kitty-windowrules.original" "$kitty_windowrules_backup" || fail "the Kitty window-rule backup was not byte-for-byte exact"
pass "the immediately previous Kitty tiled-window rule is upgraded with a private exact backup"


# Upgrade the exact currently deployed pre-fix bindings and window rules.
CURRENT_HOME="$TEMP_ROOT/current-managed-home"
mkdir -p "$CURRENT_HOME/.config/hypr/dms"
cp "$ROOT/tests/fixtures/legacy-binds-user-before-kitty-fix.lua" "$CURRENT_HOME/.config/hypr/dms/binds-user.lua"
cp "$ROOT/tests/fixtures/legacy-windowrules-before-kitty-fix.lua" "$CURRENT_HOME/.config/hypr/dms/windowrules.lua"
current_bind_blob="$( { printf 'blob %s\0' "$(stat -c %s "$CURRENT_HOME/.config/hypr/dms/binds-user.lua")"; cat "$CURRENT_HOME/.config/hypr/dms/binds-user.lua"; } | sha1sum | awk '{print $1}')"
[[ "$current_bind_blob" == f47d3d206d42ecb614284ea7930d5a7bc9168878 ]] || fail "the prior deployed binding fixture does not match its exact Git blob"
current_rules_blob="$( { printf 'blob %s\0' "$(stat -c %s "$CURRENT_HOME/.config/hypr/dms/windowrules.lua")"; cat "$CURRENT_HOME/.config/hypr/dms/windowrules.lua"; } | sha1sum | awk '{print $1}')"
[[ "$current_rules_blob" == d14302a86fb910d4534e018cd2c16c60553f40c3 ]] || fail "the prior deployed window-rule fixture does not match its exact Git blob"
HOME="$CURRENT_HOME" XDG_STATE_HOME="$CURRENT_HOME/.state" CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --dry-run > "$TEMP_ROOT/current-managed-dry-run.log"
grep -q 'upgrade-managed.*config/hypr/dms/binds-user.lua' "$TEMP_ROOT/current-managed-dry-run.log" || fail "the exact pre-fix bindings were not recognized as safely upgradeable"
grep -q 'upgrade-managed.*config/hypr/dms/windowrules.lua' "$TEMP_ROOT/current-managed-dry-run.log" || fail "the exact pre-fix Kitty rule was not recognized as safely upgradeable"
HOME="$CURRENT_HOME" XDG_STATE_HOME="$CURRENT_HOME/.state" CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/current-managed-apply.log"
cmp -s "$ROOT/config/hypr/dms/binds-user.lua" "$CURRENT_HOME/.config/hypr/dms/binds-user.lua" || fail "the current managed Kitty binding was not deployed"
cmp -s "$ROOT/config/hypr/dms/windowrules.lua" "$CURRENT_HOME/.config/hypr/dms/windowrules.lua" || fail "the current managed Kitty rule was not deployed"
current_bind_backup="$(find "$CURRENT_HOME/.state/cronos" -type f -path '*/config-backups-*/.config/hypr/dms/binds-user.lua' -print -quit)"
current_rules_backup="$(find "$CURRENT_HOME/.state/cronos" -type f -path '*/config-backups-*/.config/hypr/dms/windowrules.lua' -print -quit)"
[[ -n "$current_bind_backup" && -n "$current_rules_backup" ]] || fail "the current managed binding/rule migration did not create both backups"
cmp -s "$ROOT/tests/fixtures/legacy-binds-user-before-kitty-fix.lua" "$current_bind_backup" || fail "the pre-fix binding backup is not byte-for-byte exact"
cmp -s "$ROOT/tests/fixtures/legacy-windowrules-before-kitty-fix.lua" "$current_rules_backup" || fail "the pre-fix window-rules backup is not byte-for-byte exact"
pass "the exact owner-machine pre-fix Kitty bindings and rules migrate with private rollback backups"

# The previous live owner-machine file had the explicit normal-launch flag but
# lacked a persistent window rule. Recognize that exact revision and back it up.
STATE_HOME="$TEMP_ROOT/kitty-state-guard-home"
mkdir -p "$STATE_HOME/.config/hypr/dms"
cp "$ROOT/tests/fixtures/legacy-binds-user-before-window-rule-fix.lua" "$STATE_HOME/.config/hypr/dms/binds-user.lua"
state_guard_blob="$( { printf 'blob %s\\0' "$(stat -c %s "$STATE_HOME/.config/hypr/dms/binds-user.lua")"; cat "$STATE_HOME/.config/hypr/dms/binds-user.lua"; } | sha1sum | awk '{print $1}')"
[[ "$state_guard_blob" == b6e48884105586eeccb15cb89c6423764a608592 ]] || fail "the current owner-machine binding fixture does not match its exact Git blob"
HOME="$STATE_HOME" XDG_STATE_HOME="$STATE_HOME/.state" CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --dry-run > "$TEMP_ROOT/state-guard-dry-run.log"
grep -q 'upgrade-managed.*config/hypr/dms/binds-user.lua' "$TEMP_ROOT/state-guard-dry-run.log" || fail "the exact owner-machine binding revision was not selected for safe upgrade"
HOME="$STATE_HOME" XDG_STATE_HOME="$STATE_HOME/.state" CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/state-guard-apply.log"
cmp -s "$ROOT/config/hypr/dms/binds-user.lua" "$STATE_HOME/.config/hypr/dms/binds-user.lua" || fail "the owner-machine binding file did not receive the persistent Kitty rule"
state_guard_backup="$(find "$STATE_HOME/.state/cronos" -type f -path '*/config-backups-*/.config/hypr/dms/binds-user.lua' -print -quit)"
[[ -n "$state_guard_backup" ]] || fail "the prior owner-machine binding file was not backed up"
cmp -s "$ROOT/tests/fixtures/legacy-binds-user-before-window-rule-fix.lua" "$state_guard_backup" || fail "the owner-machine binding backup was not byte-for-byte exact"
pass "the deployed owner-machine binding revision migrates backup-first to the persistent Kitty window-state rule"

for app in firefox spotify steam discord easyeffects thunar-volman; do
  [[ -s "$TEMP_ROOT/home/.config/autostart/cronos-$app.desktop" ]] ||
    fail "autostart entry was not installed for $app"
done
grep -q 'Wants=xdg-desktop-autostart.target' \
  "$TEMP_ROOT/home/.config/systemd/user/hyprland-session.target.d/30-cronos-autostart.conf" ||
  fail "Hyprland session target does not pull in XDG autostart"
grep -q -- '--service-mode --hide-window' "$TEMP_ROOT/home/.config/autostart/cronos-easyeffects.desktop" ||
  fail "Easy Effects must start in background service mode without opening its window"
grep -q 'Exec=/usr/bin/thunar --daemon' "$TEMP_ROOT/home/.config/autostart/cronos-thunar-volman.desktop" ||
  fail "Thunar daemon autostart must activate removable-volume handling"
grep -q 'pgrep -x easyeffects' "$TEMP_ROOT/home/.config/autostart/cronos-easyeffects.desktop" ||
  fail "Easy Effects autostart must avoid a duplicate process"
pass "DMS-native app entries, including background Easy Effects, are installed with the XDG session hook"


backup_file="$(find "$TEMP_ROOT/home/.state/cronos" -type f -path '*/config-backups-*/*.zshrc' -print -quit)"
[[ -n "$backup_file" && ! -s "$backup_file" ]] ||
  fail "empty pre-existing .zshrc was not backed up"
pass "empty configuration placeholders are backed up before replacement"

printf '\n-- later custom bind edit --\n' >> "$TEMP_ROOT/home/.config/hypr/dms/binds-user.lua"
printf '\n-- later custom window rule edit --\n' >> "$TEMP_ROOT/home/.config/hypr/dms/windowrules.lua"
windowrules_before="$(sha256sum "$TEMP_ROOT/home/.config/hypr/dms/windowrules.lua" | cut -d ' ' -f 1)"
bind_before="$(sha256sum "$TEMP_ROOT/home/.config/hypr/dms/binds-user.lua" | cut -d ' ' -f 1)"
before="$(sha256sum "$TEMP_ROOT/home/.zshrc" | cut -d ' ' -f 1)"
run_deployer --apply --yes > "$TEMP_ROOT/repeat.log"
bind_after="$(sha256sum "$TEMP_ROOT/home/.config/hypr/dms/binds-user.lua" | cut -d ' ' -f 1)"
[[ "$bind_before" == "$bind_after" ]] || fail "a later personal shortcut edit was overwritten"
windowrules_after="$(sha256sum "$TEMP_ROOT/home/.config/hypr/dms/windowrules.lua" | cut -d ' ' -f 1)"
[[ "$windowrules_before" == "$windowrules_after" ]] || fail "a later personal window-rule edit was overwritten"
grep -q 'skip-nonempty.*config/hypr/dms/binds-user.lua' "$TEMP_ROOT/repeat.log" ||
  fail "a later personal shortcut edit was not preserved"
after="$(sha256sum "$TEMP_ROOT/home/.zshrc" | cut -d ' ' -f 1)"
[[ "$before" == "$after" ]] || fail "repeat deployment changed a non-empty managed file"
grep -q 'skip-current.*\.zshrc' "$TEMP_ROOT/repeat.log" ||
  fail "repeat deployment did not preserve the non-empty .zshrc"
grep -q 'skip-current.*config/fastfetch/config.jsonc' "$TEMP_ROOT/repeat.log" ||
  fail "repeat deployment did not preserve the installed Fastfetch profile"
pass "repeat deployment is idempotent and preserves later user edits"

mkdir -p "$TEMP_ROOT/outside"
mkdir -p "$TEMP_ROOT/unsafe-home/.config"
ln -s "$TEMP_ROOT/outside" "$TEMP_ROOT/unsafe-home/.config/hypr"
if HOME="$TEMP_ROOT/unsafe-home" XDG_STATE_HOME="$TEMP_ROOT/unsafe-home/.state" \
  bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/unsafe.log" 2>&1; then
  fail "symlink path escaping HOME was incorrectly accepted"
fi
[[ ! -e "$TEMP_ROOT/outside/dms" ]] ||
  fail "deployment wrote outside HOME through a symlink"
pass "symlinked destination paths escaping HOME are rejected"

if HOME="$TEMP_ROOT/home" XDG_STATE_HOME="$TEMP_ROOT/external-state" \
  bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/state-escape.log" 2>&1; then
  fail "external state directory was incorrectly accepted"
fi
pass "backup/state directories outside HOME are rejected"


mkdir -p "$TEMP_ROOT/state-outside" "$TEMP_ROOT/symlink-home/.local/state"
ln -s "$TEMP_ROOT/state-outside" "$TEMP_ROOT/symlink-home/.local/state/cronos"
if HOME="$TEMP_ROOT/symlink-home" XDG_STATE_HOME="$TEMP_ROOT/symlink-home/.local/state" \
  bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/state-symlink.log" 2>&1; then
  fail "symlinked cronos state directory outside HOME was incorrectly accepted"
fi
[[ ! -e "$TEMP_ROOT/state-outside/config-deploy.lock" ]] ||
  fail "deployment wrote its lockfile outside HOME"
pass "symlinked cronos state directories outside HOME are rejected"

# Empty hard-linked placeholders must not be replaced: doing so could
# alter a second path outside HOME.
HARDLINK_HOME="$TEMP_ROOT/hardlink-home"
OUTSIDE_LINK="$TEMP_ROOT/outside-hardlink"
mkdir -p "$HARDLINK_HOME"
: > "$OUTSIDE_LINK"
ln "$OUTSIDE_LINK" "$HARDLINK_HOME/.zshrc"
HOME="$HARDLINK_HOME" XDG_STATE_HOME="$HARDLINK_HOME/.local/state" \
  CRONOS_INSTALLER_APPROVED=1 bash "$DEPLOYER" --apply --yes > "$TEMP_ROOT/hardlink.log"
[[ -f "$HARDLINK_HOME/.zshrc" && ! -s "$HARDLINK_HOME/.zshrc" ]] ||
  fail "hard-linked empty user config was modified"
[[ -f "$OUTSIDE_LINK" && ! -s "$OUTSIDE_LINK" && "$(stat -c %h "$OUTSIDE_LINK")" == 2 ]] ||
  fail "deployment modified or detached the external hard-link target"
grep -Eq '^skip-hardlink[[:space:]]+[.]zshrc$' "$TEMP_ROOT/hardlink.log" ||
  fail "hard-linked configuration was not explicitly skipped"
pass "empty hard-linked configuration files are preserved without touching their external links"

printf '\nUser configuration deployment tests passed.\n'
