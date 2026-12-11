#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

TEST_MODE="${CRONOS_GRAPHICAL_BOOT_TEST_MODE:-0}"
MODE="apply"
[[ "$#" -eq 2 && "$1" == "--apply" && "$2" == "--yes" ]] ||
  fail "invoke with --apply --yes through the verified Cronos installer."
fail() { printf 'cronos graphical boot repair: ERROR: %s\\n' "$*" >&2; exit 1; }
say() { printf 'cronos graphical boot repair: %s\\n' "$*"; }

[[ "$TEST_MODE" == 0 || "$TEST_MODE" == 1 ]] || fail "invalid test mode."
[[ "$EUID" -eq 0 || "$TEST_MODE" == 1 ]] || fail "run through the approved Cronos installer as root."
[[ "$TEST_MODE" == 1 || "${CRONOS_INSTALLER_APPROVED:-0}" == 1 ]] ||
  fail "this repair is reserved for the CI-verified public Cronos installer."

SYSTEMCTL_BIN="${CRONOS_GRAPHICAL_BOOT_SYSTEMCTL:-/usr/bin/systemctl}"
LOGINCTL_BIN="${CRONOS_GRAPHICAL_BOOT_LOGINCTL:-/usr/bin/loginctl}"
THEME_DIR="${CRONOS_GRAPHICAL_BOOT_THEME:-/usr/share/sddm/themes/cronos}"
THEME_CONFIG="${CRONOS_GRAPHICAL_BOOT_CONFIG:-/etc/sddm.conf.d/50-cronos-theme.conf}"
SOURCE_METADATA="${CRONOS_GRAPHICAL_BOOT_METADATA:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../config/sddm/cronos" && pwd)/metadata.desktop}"
LOCK_FILE="${CRONOS_GRAPHICAL_BOOT_LOCK:-/run/lock/cronos-graphical-boot.lock}"

if [[ "$TEST_MODE" != 1 ]]; then
  [[ "$SYSTEMCTL_BIN" == /usr/bin/systemctl && "$LOGINCTL_BIN" == /usr/bin/loginctl &&
     "$THEME_DIR" == /usr/share/sddm/themes/cronos &&
     "$THEME_CONFIG" == /etc/sddm.conf.d/50-cronos-theme.conf &&
     "$LOCK_FILE" == /run/lock/cronos-graphical-boot.lock ]] ||
    fail "production system paths and commands are fixed."
fi

for command_name in "$SYSTEMCTL_BIN" "$LOGINCTL_BIN" install mktemp mv rm grep flock dirname; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done

[[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] || fail "the installed Cronos SDDM theme directory is missing or unsafe."
[[ -f "$THEME_DIR/.cronos-managed" && ! -L "$THEME_DIR/.cronos-managed" ]] ||
  fail "the SDDM theme is not marked as Cronos-managed; it was preserved."
grep -Fqx 'cronos-sddm-theme-v1' "$THEME_DIR/.cronos-managed" ||
  fail "the SDDM theme management marker is not recognized; it was preserved."
[[ -f "$THEME_CONFIG" && ! -L "$THEME_CONFIG" && -r "$THEME_CONFIG" ]] ||
  fail "the Cronos SDDM configuration is missing, unreadable or unsafe."
grep -Fqx '[Theme]' "$THEME_CONFIG" && grep -Fqx 'Current=cronos' "$THEME_CONFIG" ||
  fail "the selected SDDM theme is not Cronos; the existing configuration was preserved."
[[ -f "$SOURCE_METADATA" && ! -L "$SOURCE_METADATA" ]] || fail "the CI-verified Qt 6 theme metadata is missing."
grep -Fqx 'QtVersion=6' "$SOURCE_METADATA" || fail "the repository metadata does not explicitly select Qt 6."

[[ -f "$THEME_DIR/metadata.desktop" && ! -L "$THEME_DIR/metadata.desktop" ]] ||
  fail "the installed SDDM theme metadata is missing or unsafe."
tmp_metadata="$(mktemp "$THEME_DIR/.metadata.desktop.XXXXXXXX")" ||
  fail "could not stage the Qt 6 SDDM metadata update."
cleanup() {
  [[ -z "${tmp_metadata:-}" || ! -e "$tmp_metadata" ]] || rm -f -- "$tmp_metadata"
}
trap cleanup EXIT
install -m 0644 -- "$SOURCE_METADATA" "$tmp_metadata" || fail "could not stage the trusted Qt 6 SDDM metadata."
if [[ "$TEST_MODE" != 1 ]]; then chown root:root -- "$tmp_metadata" || fail "could not set trusted SDDM metadata ownership."; fi
mv -fT -- "$tmp_metadata" "$THEME_DIR/metadata.desktop" || fail "could not atomically update the managed SDDM metadata."
tmp_metadata=""
grep -Fqx 'QtVersion=6' "$THEME_DIR/metadata.desktop" || fail "the installed SDDM theme still does not select Qt 6."
say "Updated only the metadata of the verified Cronos-managed SDDM theme; user wallpaper and theme assets were untouched."

load="$("$SYSTEMCTL_BIN" show sddm.service --property=LoadState --value 2>/dev/null)" || fail "cannot inspect sddm.service."
[[ "$load" == loaded ]] || fail "sddm.service is not installed or loaded."
for unit in gdm.service lightdm.service ly.service greetd.service lxdm.service; do
  other_load="$("$SYSTEMCTL_BIN" show "$unit" --property=LoadState --value 2>/dev/null)" || fail "cannot inspect possible display manager $unit."
  [[ "$other_load" == loaded ]] || continue
  other_enabled="$("$SYSTEMCTL_BIN" show "$unit" --property=UnitFileState --value 2>/dev/null)" || fail "cannot inspect $unit enablement."
  other_active="$("$SYSTEMCTL_BIN" show "$unit" --property=ActiveState --value 2>/dev/null)" || fail "cannot inspect $unit activity."
  if [[ "$other_enabled" == enabled || "$other_active" == active ]]; then
    fail "$unit is active or enabled; the existing display manager was preserved."
  fi
done

enabled="$("$SYSTEMCTL_BIN" show sddm.service --property=UnitFileState --value 2>/dev/null)" || fail "cannot inspect SDDM enablement."
case "$enabled" in
  enabled) ;;
  disabled) "$SYSTEMCTL_BIN" enable sddm.service || fail "could not enable SDDM." ;;
  masked|masked-runtime) fail "sddm.service is masked; it was preserved." ;;
  *) fail "unsupported SDDM unit-file state '$enabled'; it was preserved." ;;
esac

default_target="$("$SYSTEMCTL_BIN" get-default 2>/dev/null)" || fail "cannot inspect the default systemd target."
case "$default_target" in
  graphical.target) ;;
  multi-user.target) "$SYSTEMCTL_BIN" set-default graphical.target || fail "could not select graphical.target." ;;
  *) fail "custom default target '$default_target' is not managed by Cronos; it was preserved." ;;
esac
[[ "$("$SYSTEMCTL_BIN" get-default)" == graphical.target ]] || fail "graphical.target did not become the default."
[[ "$("$SYSTEMCTL_BIN" show sddm.service --property=UnitFileState --value)" == enabled ]] || fail "SDDM is not persistently enabled."

graphical_session_status() {
  [[ "${SUDO_UID:-}" =~ ^[0-9]+$ ]] || return 2
  local sessions session_id session_uid session_type session_active
  sessions="$("$LOGINCTL_BIN" list-sessions --no-legend --no-pager 2>/dev/null)" || return 2
  while read -r session_id session_uid _; do
    [[ -n "$session_id" && "$session_uid" == "$SUDO_UID" ]] || continue
    session_type="$("$LOGINCTL_BIN" show-session "$session_id" --property=Type --value 2>/dev/null)" || return 2
    session_active="$("$LOGINCTL_BIN" show-session "$session_id" --property=Active --value 2>/dev/null)" || return 2
    if [[ "$session_active" == yes && ( "$session_type" == wayland || "$session_type" == x11 ) ]]; then return 0; fi
  done <<< "$sessions"
  return 1
}

active="$("$SYSTEMCTL_BIN" show sddm.service --property=ActiveState --value 2>/dev/null)" || fail "cannot inspect SDDM activity."
case "$active" in
  active) say "SDDM is already active; no restart was attempted." ;;
  inactive|failed)
    if graphical_session_status; then
      say "An active graphical session already exists; SDDM was not started or restarted."
    else
      session_status=$?
      [[ "$session_status" -eq 1 ]] || fail "logind could not safely verify the desktop session; SDDM was enabled for boot but not started."
      "$SYSTEMCTL_BIN" reset-failed sddm.service >/dev/null 2>&1 || true
      say "No active graphical session exists; starting the SDDM greeter now."
      if ! "$SYSTEMCTL_BIN" start sddm.service; then
        "$SYSTEMCTL_BIN" status sddm.service --no-pager --full || true
        if command -v journalctl >/dev/null 2>&1; then journalctl -b -u sddm.service --no-pager -n 80 || true; fi
        fail "SDDM failed to start. The service status and recent journal are shown above."
      fi
      active="$("$SYSTEMCTL_BIN" show sddm.service --property=ActiveState --value 2>/dev/null)" || fail "cannot verify SDDM after startup."
      [[ "$active" == active ]] || {
        "$SYSTEMCTL_BIN" status sddm.service --no-pager --full || true
        if command -v journalctl >/dev/null 2>&1; then journalctl -b -u sddm.service --no-pager -n 80 || true; fi
        fail "SDDM did not remain active after startup."
      }
    fi
    ;;
  *) fail "SDDM is in unsupported activity state '$active'; it was preserved." ;;
esac

say "SDDM is enabled and graphical.target is selected. No reboot or existing-session restart was performed."
