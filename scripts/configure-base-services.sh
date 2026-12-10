#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_BASE_SERVICES_TEST_MODE:-0}"
fail() { printf 'cronos base services: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos base services: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/configure-base-services.sh [--dry-run | --apply [--yes]]

Prepare NetworkManager and Bluetooth for Cronos. The default is a read-only
preview. Applying requires root and exact confirmation "yes".

The helper never replaces network configuration or disables another manager.
It refuses active/enabled systemd-networkd, ConnMan or dhcpcd. iwd is permitted
as a NetworkManager Wi-Fi backend. Existing service state is preserved, and
changes made by a failed transaction are rolled back.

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

SYSTEMCTL_BIN="${CRONOS_BASE_SERVICES_SYSTEMCTL:-/usr/bin/systemctl}"
LOCK_FILE="${CRONOS_BASE_SERVICES_LOCK:-/run/lock/cronos-base-services.lock}"
if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$SYSTEMCTL_BIN" == "/usr/bin/systemctl" &&
     "$LOCK_FILE" == "/run/lock/cronos-base-services.lock" ]] ||
    fail "production service-manager and lock paths are fixed."
fi

for command_name in "$SYSTEMCTL_BIN" flock mkdir dirname; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing."
done
[[ -n "$LOCK_FILE" && "$LOCK_FILE" == /* ]] || fail "the service lock path must be absolute."

declare -a target_units=(NetworkManager.service bluetooth.service)
declare -a conflict_units=(systemd-networkd.service connman.service dhcpcd.service)
declare -A unit_load=()
declare -A unit_enabled=()
declare -A unit_active=()
declare -A prior_enabled=()
declare -A prior_active=()
declare -a changed_units=()

read_state() {
  local unit="$1"
  local load enabled active
  load="$("$SYSTEMCTL_BIN" show "$unit" --property=LoadState --value 2>/dev/null)" ||
    fail "cannot inspect $unit."
  [[ "$load" == "loaded" ]] || fail "$unit is not installed/loaded (state: ${load:-unknown})."
  enabled="$("$SYSTEMCTL_BIN" show "$unit" --property=UnitFileState --value 2>/dev/null)" ||
    fail "cannot inspect enablement of $unit."
  active="$("$SYSTEMCTL_BIN" show "$unit" --property=ActiveState --value 2>/dev/null)" ||
    fail "cannot inspect activity of $unit."
  case "$enabled" in
    enabled|disabled) ;;
    masked|masked-runtime) fail "$unit is masked; it was preserved." ;;
    *) fail "$unit has an unsupported enablement state '$enabled'; it was preserved." ;;
  esac
  case "$active" in
    active|inactive) ;;
    failed|activating|deactivating|reloading) fail "$unit is in state '$active'; it was preserved." ;;
    *) fail "$unit has an unsupported activity state '$active'; it was preserved." ;;
  esac
  unit_load["$unit"]="$load"
  unit_enabled["$unit"]="$enabled"
  unit_active["$unit"]="$active"
}

check_conflicts() {
  local unit load enabled active
  for unit in "${conflict_units[@]}"; do
    load="$("$SYSTEMCTL_BIN" show "$unit" --property=LoadState --value 2>/dev/null)" ||
      fail "cannot inspect possible conflicting service $unit."
    case "$load" in
      not-found) continue ;;
      loaded|masked) ;;
      *) fail "cannot safely inspect possible conflicting service $unit (load state: $load)." ;;
    esac
    enabled="$("$SYSTEMCTL_BIN" show "$unit" --property=UnitFileState --value 2>/dev/null)" ||
      fail "cannot inspect possible conflicting service $unit."
    active="$("$SYSTEMCTL_BIN" show "$unit" --property=ActiveState --value 2>/dev/null)" ||
      fail "cannot inspect possible conflicting service $unit."
    # Runtime-enabled, linked, static and indirect units can still be
    # started at boot through transient links or another unit dependency.
    # Cronos only proceeds when a conflicting manager is explicitly disabled
    # or masked and currently inactive.
    if [[ "$active" != "inactive" || ( "$enabled" != "disabled" && "$enabled" != "masked" && "$enabled" != "masked-runtime" ) ]]; then
      fail "$unit is active or enabled (enablement state '$enabled', activity '$active'); no network service was changed. Resolve the existing network manager first."
    fi
  done
}

preflight() {
  check_conflicts
  for unit in "${target_units[@]}"; do
    read_state "$unit"
  done
}

preflight

say "planned base services:"
for unit in "${target_units[@]}"; do
  printf '  %-24s enabled=%-8s active=%s\n' "$unit" "${unit_enabled[$unit]}" "${unit_active[$unit]}"
done
printf '  Conflicting managers: none active or enabled\n'
printf '  iwd: permitted as a NetworkManager backend\n'
printf '  Existing network profiles/configuration: untouched\n'

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no systemd units, network profiles, firewall rules or files were changed."
  exit 0
fi

[[ "$EUID" -eq 0 ]] || fail "--apply requires root; no services were changed."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] ||
    fail "--apply requires an interactive terminal; no services were changed."
  printf '\nEnable and start NetworkManager and Bluetooth? Existing service and network configuration will not be replaced. [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no services were changed."; exit 0; }
fi

[[ ! -L "$LOCK_FILE" ]] || fail "the service lock path is a symlink; it was preserved."
LOCK_PARENT="$(dirname -- "$LOCK_FILE")"
[[ -d "$LOCK_PARENT" && ! -L "$LOCK_PARENT" ]] ||
  fail "the system lock directory is missing or a symlink."
if [[ -e "$LOCK_FILE" ]]; then
  [[ -f "$LOCK_FILE" ]] || fail "the existing service lock path is not a regular file."
fi
exec {lock_fd}>"$LOCK_FILE"
flock -n "$lock_fd" || fail "another Cronos service transaction is running."

# Refresh all preflight state after approval and lock acquisition.
preflight
for unit in "${target_units[@]}"; do
  prior_enabled["$unit"]="${unit_enabled[$unit]}"
  prior_active["$unit"]="${unit_active[$unit]}"
done

rollback() {
  local index unit current_active current_enabled
  local failed=0
  for ((index=${#changed_units[@]}-1; index>=0; index--)); do
    unit="${changed_units[index]}"
    current_active="$("$SYSTEMCTL_BIN" show "$unit" --property=ActiveState --value 2>/dev/null || true)"
    current_enabled="$("$SYSTEMCTL_BIN" show "$unit" --property=UnitFileState --value 2>/dev/null || true)"
    if [[ "${prior_active[$unit]}" == "inactive" && "$current_active" == "active" ]]; then
      "$SYSTEMCTL_BIN" stop "$unit" >/dev/null 2>&1 || failed=1
    fi
    if [[ "${prior_enabled[$unit]}" == "disabled" && "$current_enabled" == "enabled" ]]; then
      "$SYSTEMCTL_BIN" disable "$unit" >/dev/null 2>&1 || failed=1
    fi
  done
  return "$failed"
}

for unit in "${target_units[@]}"; do
  needs_enable=0
  needs_start=0
  [[ "${prior_enabled[$unit]}" == "enabled" ]] || needs_enable=1
  [[ "${prior_active[$unit]}" == "active" ]] || needs_start=1
  (( needs_enable == 0 && needs_start == 0 )) && continue
  changed_units+=("$unit")

  if (( needs_enable == 1 && needs_start == 1 )); then
    action=(enable --now "$unit")
  elif (( needs_enable == 1 )); then
    action=(enable "$unit")
  else
    action=(start "$unit")
  fi
  if ! "$SYSTEMCTL_BIN" "${action[@]}"; then
    if rollback; then
      fail "could not configure $unit; all changes made by this transaction were rolled back."
    else
      fail "could not configure $unit and rollback was incomplete. Inspect NetworkManager and Bluetooth service state."
    fi
  fi

  current_enabled="$("$SYSTEMCTL_BIN" show "$unit" --property=UnitFileState --value)" ||
    { rollback || true; fail "could not verify enablement of $unit."; }
  current_active="$("$SYSTEMCTL_BIN" show "$unit" --property=ActiveState --value)" ||
    { rollback || true; fail "could not verify activity of $unit."; }
  if [[ "$current_enabled" != "enabled" || "$current_active" != "active" ]]; then
    if rollback; then
      fail "$unit did not reach the enabled+active state; changes were rolled back."
    else
      fail "$unit failed verification and rollback was incomplete."
    fi
  fi
done

say "NetworkManager and Bluetooth are enabled and active."
say "Existing network profiles, Wi-Fi credentials and service configuration were not replaced."
say "SDDM is deliberately left for the final login-stage transaction; no display manager was started."
