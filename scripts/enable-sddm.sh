#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_SDDM_ENABLE_TEST_MODE:-0}"
fail() { printf 'cronos SDDM enable: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos SDDM enable: %s\n' "$*"; }

# Return 0 when the invoking desktop user has an active graphical session,
# 1 when none exists, and 2 when logind cannot be inspected safely.
active_graphical_session_status() {
  [[ "${SUDO_UID:-}" =~ ^[0-9]+$ ]] || return 2
  local sessions session_id session_uid session_type session_active
  sessions="$("$LOGINCTL_BIN" list-sessions --no-legend --no-pager 2>/dev/null)" || return 2
  while read -r session_id session_uid _; do
    [[ -n "$session_id" && "$session_uid" == "$SUDO_UID" ]] || continue
    session_type="$("$LOGINCTL_BIN" show-session "$session_id" --property=Type --value 2>/dev/null)" || return 2
    session_active="$("$LOGINCTL_BIN" show-session "$session_id" --property=Active --value 2>/dev/null)" || return 2
    if [[ "$session_active" == "yes" && ( "$session_type" == "wayland" || "$session_type" == "x11" ) ]]; then
      return 0
    fi
  done <<< "$sessions"
  return 1
}

usage() {
  cat <<'USAGE'
Usage: scripts/enable-sddm.sh [--dry-run | --apply [--yes]]

Preview is the default. --apply enables SDDM and selects graphical.target.
When no active graphical session exists for the invoking desktop user, it also
starts the SDDM greeter immediately. An existing graphical session is preserved.

The Cronos SDDM theme must already be installed and selected. Existing display
managers and custom default targets are preserved and cause a safe refusal.

--apply --yes is reserved for a main installer transaction that already
obtained the user's explicit approval.
USAGE
}
while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1 (try --help)" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] ||
  fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] ||
  fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

SYSTEMCTL_BIN="${CRONOS_SDDM_ENABLE_SYSTEMCTL:-/usr/bin/systemctl}"
LOGINCTL_BIN="${CRONOS_SDDM_ENABLE_LOGINCTL:-/usr/bin/loginctl}"
SDDM_CONFIG="${CRONOS_SDDM_ENABLE_CONFIG:-/etc/sddm.conf.d/50-cronos-theme.conf}"
SDDM_THEME="${CRONOS_SDDM_ENABLE_THEME:-/usr/share/sddm/themes/cronos}"
DISPLAY_ALIAS="${CRONOS_SDDM_ENABLE_DISPLAY_ALIAS:-/etc/systemd/system/display-manager.service}"
LOCK_FILE="${CRONOS_SDDM_ENABLE_LOCK:-/run/lock/cronos-sddm-enable.lock}"
DEFAULT_TARGET_PATH="${CRONOS_SDDM_ENABLE_DEFAULT_TARGET:-/etc/systemd/system/default.target}"

if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$SYSTEMCTL_BIN" == "/usr/bin/systemctl" &&
     "$LOGINCTL_BIN" == "/usr/bin/loginctl" &&
     "$SDDM_CONFIG" == "/etc/sddm.conf.d/50-cronos-theme.conf" &&
     "$SDDM_THEME" == "/usr/share/sddm/themes/cronos" &&
     "$DISPLAY_ALIAS" == "/etc/systemd/system/display-manager.service" &&
     "$LOCK_FILE" == "/run/lock/cronos-sddm-enable.lock" &&
     "$DEFAULT_TARGET_PATH" == "/etc/systemd/system/default.target" ]] ||
    fail "production SDDM/systemd paths and tools are fixed."
fi

for path in "$SDDM_CONFIG" "$SDDM_THEME" "$DISPLAY_ALIAS" "$LOCK_FILE" "$DEFAULT_TARGET_PATH"; do
  [[ "$path" == /* ]] || fail "system paths must be absolute."
done
for command_name in "$SYSTEMCTL_BIN" "$LOGINCTL_BIN" realpath grep flock dirname; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing."
done

[[ -f "$SDDM_CONFIG" && ! -L "$SDDM_CONFIG" && -r "$SDDM_CONFIG" ]] ||
  fail "the Cronos SDDM configuration is missing, unreadable or a symlink."
grep -Fqx '[Theme]' "$SDDM_CONFIG" ||
  fail "the Cronos SDDM configuration does not contain the expected Theme section."
grep -Fqx 'Current=cronos' "$SDDM_CONFIG" ||
  fail "the Cronos SDDM configuration does not select the Cronos theme."
[[ -f "$SDDM_THEME/Main.qml" && ! -L "$SDDM_THEME/Main.qml" ]] ||
  fail "the installed Cronos SDDM theme is missing or unsafe."
[[ -f "$SDDM_THEME/metadata.desktop" && ! -L "$SDDM_THEME/metadata.desktop" ]] ||
  fail "the SDDM theme metadata is missing or unsafe."
[[ -x /usr/bin/sddm-greeter-qt6 || "$TEST_MODE" == "1" ]] ||
  fail "the Qt6 SDDM greeter binary is not installed."

load="$("$SYSTEMCTL_BIN" show sddm.service --property=LoadState --value 2>/dev/null)" ||
  fail "cannot inspect sddm.service."
[[ "$load" == "loaded" ]] || fail "sddm.service is not installed or loaded."
enabled="$("$SYSTEMCTL_BIN" show sddm.service --property=UnitFileState --value 2>/dev/null)" ||
  fail "cannot inspect SDDM enablement."
active="$("$SYSTEMCTL_BIN" show sddm.service --property=ActiveState --value 2>/dev/null)" ||
  fail "cannot inspect SDDM activity."
case "$enabled" in enabled|disabled) ;; masked|masked-runtime) fail "sddm.service is masked; it was preserved." ;; *) fail "unsupported SDDM unit-file state '$enabled'." ;; esac
case "$active" in active|inactive) ;; failed|activating|deactivating|reloading) fail "sddm.service is in state '$active'; it was preserved." ;; *) fail "unsupported SDDM activity state '$active'." ;; esac

declare -a other_display_managers=(gdm.service lightdm.service ly.service greetd.service lxdm.service)
for unit in "${other_display_managers[@]}"; do
  other_load="$("$SYSTEMCTL_BIN" show "$unit" --property=LoadState --value 2>/dev/null)" ||
    fail "cannot inspect possible display manager $unit."
  [[ "$other_load" == "loaded" ]] || continue
  other_enabled="$("$SYSTEMCTL_BIN" show "$unit" --property=UnitFileState --value 2>/dev/null)" ||
    fail "cannot inspect possible display manager $unit."
  other_active="$("$SYSTEMCTL_BIN" show "$unit" --property=ActiveState --value 2>/dev/null)" ||
    fail "cannot inspect possible display manager $unit."
  if [[ "$other_enabled" == "enabled" || "$other_active" == "active" ]]; then
    fail "$unit is active or enabled; the existing display manager was preserved."
  fi
done

if [[ -e "$DISPLAY_ALIAS" || -L "$DISPLAY_ALIAS" ]]; then
  [[ -L "$DISPLAY_ALIAS" ]] || fail "display-manager.service is a regular file, not an SDDM alias; it was preserved."
  alias_real="$(realpath -e -- "$DISPLAY_ALIAS" 2>/dev/null)" ||
    fail "the existing display-manager.service symlink is broken; it was preserved."
  [[ "${alias_real##*/}" == "sddm.service" ]] ||
    fail "display-manager.service points to another display manager; it was preserved."
fi

default_target="$("$SYSTEMCTL_BIN" get-default 2>/dev/null)" ||
  fail "cannot determine the current default systemd target."
case "$default_target" in
  multi-user.target|graphical.target) ;;
  *) fail "custom/default target '$default_target' is not managed by Cronos; it was preserved." ;;
esac
if [[ -L "$DEFAULT_TARGET_PATH" ]]; then
  target_real="$(realpath -e -- "$DEFAULT_TARGET_PATH" 2>/dev/null)" ||
    fail "the default.target symlink is broken; it was preserved."
  [[ "${target_real##*/}" == "$default_target" ]] ||
    fail "the default.target symlink does not match systemd's reported default; it was preserved."
elif [[ -e "$DEFAULT_TARGET_PATH" ]]; then
  fail "default.target is not a symlink; it was preserved."
fi

say "planned final login configuration:"
printf '  SDDM: enabled=%s active=%s\n' "$enabled" "$active"
printf '  Theme: Cronos Qt6 greeter already installed and selected\n'
printf '  Current default target: %s\n' "$default_target"
printf '  Target after setup: graphical.target\n'
printf '  Existing display managers: none active or enabled\n'
printf '  Existing display-manager alias: %s\n' "$([[ -L "$DISPLAY_ALIAS" ]] && printf 'SDDM' || printf 'absent')"
printf '  Current session: no restart or display-manager switch\n'

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no service, default target, display alias or system file was changed."
  exit 0
fi

[[ "$EUID" -eq 0 ]] || fail "--apply requires root; no display-manager configuration was changed."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] ||
    fail "--apply requires an interactive terminal; no display-manager configuration was changed."
  printf '\nEnable Cronos SDDM for the next boot and select graphical.target? The current session will not be interrupted. [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no display-manager configuration was changed."; exit 0; }
fi

LOCK_PARENT="$(dirname -- "$LOCK_FILE")"
[[ -d "$LOCK_PARENT" && ! -L "$LOCK_PARENT" ]] || fail "the system lock directory is missing or a symlink."
[[ ! -L "$LOCK_FILE" ]] || fail "the SDDM enable lock path is a symlink."
exec {lock_fd}>"$LOCK_FILE"
flock -n "$lock_fd" || fail "another SDDM setup transaction is running."

# Refresh relevant state after approval/lock acquisition.
default_target_now="$("$SYSTEMCTL_BIN" get-default)" ||
  fail "cannot recheck the default target."
[[ "$default_target_now" == "$default_target" ]] ||
  fail "the default target changed during setup; no changes were made."
enabled_now="$("$SYSTEMCTL_BIN" show sddm.service --property=UnitFileState --value)" ||
  fail "cannot recheck SDDM enablement."
active_now="$("$SYSTEMCTL_BIN" show sddm.service --property=ActiveState --value)" ||
  fail "cannot recheck SDDM activity."
[[ "$enabled_now" == "$enabled" && "$active_now" == "$active" ]] ||
  fail "SDDM state changed during setup; no changes were made."

changed_enable=0
changed_target=0
rollback() {
  local failed=0
  if [[ "$changed_target" -eq 1 ]]; then
    "$SYSTEMCTL_BIN" set-default "$default_target" >/dev/null 2>&1 || failed=1
  fi
  if [[ "$changed_enable" -eq 1 ]]; then
    "$SYSTEMCTL_BIN" disable sddm.service >/dev/null 2>&1 || failed=1
  fi
  return "$failed"
}

if [[ "$enabled" == "disabled" ]]; then
  "$SYSTEMCTL_BIN" enable sddm.service ||
    fail "could not enable SDDM; no display-manager target was changed."
  changed_enable=1
fi

if [[ "$default_target" == "multi-user.target" ]]; then
  if ! "$SYSTEMCTL_BIN" set-default graphical.target; then
    if rollback; then
      fail "could not select graphical.target; SDDM changes were rolled back."
    else
      fail "could not select graphical.target and rollback was incomplete."
    fi
  fi
  changed_target=1
fi

# Verify SDDM and graphical.target before deciding whether a greeter can be
# started without replacing an existing graphical session.
verified_default="$("$SYSTEMCTL_BIN" get-default)" ||
  { rollback || true; fail "could not verify the default systemd target."; }
verified_enabled="$("$SYSTEMCTL_BIN" show sddm.service --property=UnitFileState --value)" ||
  { rollback || true; fail "could not verify SDDM enablement."; }
if [[ "$verified_default" != "graphical.target" || "$verified_enabled" != "enabled" ]]; then
  if rollback; then
    fail "SDDM/default-target verification failed; changes were rolled back."
  else
    fail "SDDM/default-target verification failed and rollback was incomplete."
  fi
fi

if [[ "$active" == "inactive" ]]; then
  if active_graphical_session_status; then
    say "An active graphical session already exists; it was preserved without starting or restarting SDDM."
  else
    session_status=$?
    if [[ "$session_status" -eq 1 ]]; then
      say "No active graphical session exists for the invoking desktop user; starting the SDDM greeter."
      "$SYSTEMCTL_BIN" start sddm.service ||
        fail "SDDM is enabled and graphical.target is selected, but the greeter failed to start. Inspect: journalctl -b -u sddm.service"
      active_after="$("$SYSTEMCTL_BIN" show sddm.service --property=ActiveState --value 2>/dev/null)" ||
        fail "SDDM start was requested, but its activity could not be verified."
      [[ "$active_after" == "active" ]] ||
        fail "SDDM start was requested, but the service is not active. Inspect: journalctl -b -u sddm.service"
      say "SDDM greeter is active; the next login can start Hyprland normally."
    else
      say "logind could not safely verify the current graphical session; SDDM remains enabled for the next boot and was not started."
    fi
  fi
else
  say "SDDM is already active; no display-manager restart was needed."
fi

say "The default target is graphical.target."
