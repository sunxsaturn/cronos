#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

fail() {
  printf 'cronos DMS safety defaults: %s\n' "$*" >&2
  exit 1
}

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
for command_name in dms powerprofilesctl realpath mkdir chmod flock sleep mv rm; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing."
done

HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused: $STATE_REAL" ;;
esac
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos")"
case "$STATE_ROOT/" in
  "$HOME_REAL/"*) ;;
  *) fail "Cronos state directory resolves outside HOME and was refused: $STATE_ROOT" ;;
esac

PENDING="$STATE_ROOT/dms-safety-defaults.pending"
APPLIED="$STATE_ROOT/dms-safety-defaults.applied"
[[ -f "$PENDING" && ! -L "$PENDING" ]] || exit 0
if [[ -e "$APPLIED" || -L "$APPLIED" ]]; then
  rm -f -- "$PENDING"
  exit 0
fi

mkdir -p -- "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
exec {lock_fd}>"$STATE_ROOT/dms-safety-defaults.lock"
flock -n "$lock_fd" || fail "another DMS safety-defaults transaction is running."

WAIT_SECONDS="${CRONOS_DMS_WAIT_SECONDS:-30}"
[[ "$WAIT_SECONDS" =~ ^[1-9][0-9]?$ ]] ||
  fail "CRONOS_DMS_WAIT_SECONDS must be an integer from 1 to 99."

ready=0
for ((attempt=1; attempt<=WAIT_SECONDS; attempt++)); do
  if dms ipc call settings tabs >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
[[ "$ready" -eq 1 ]] ||
  fail "DMS IPC did not become ready; the pending defaults will be retried next login."

# Zero means never in DMS 2.1. Keep loginctl/manual-lock integration intact.
declare -a keys=(
  acMonitorTimeout
  acLockTimeout
  acSuspendTimeout
  acPostLockMonitorTimeout
  batteryMonitorTimeout
  batteryLockTimeout
  batterySuspendTimeout
  batteryPostLockMonitorTimeout
  lockBeforeSuspend
  fadeToDpmsEnabled
  updaterCheckOnStart
  updaterUseCustomCommand
  updaterCustomCommand
  updaterAllowAUR
  updaterIncludeFlatpak
  updaterNotify
  updaterIntervalSeconds
  updaterNotifyMinSeconds
)
UPDATE_COMMAND="$HOME_REAL/.local/bin/cronos-update"
declare -a values=(0 0 0 0 0 0 0 0 false false true true "$UPDATE_COMMAND" false false true 86400 86400)

for i in "${!keys[@]}"; do
  key="${keys[i]}"
  value="${values[i]}"
  result="$(dms ipc call settings set "$key" "$value" 2>&1)" ||
    fail "DMS rejected the '$key' update: $result"
  [[ "$result" == "SETTINGS_SET_SUCCESS" ]] ||
    fail "DMS did not apply '$key' (response: $result); pending defaults retained."
  actual="$(dms ipc call settings get "$key" 2>&1)" ||
    fail "could not verify '$key': $actual"
  case "$value" in
    true|false|[0-9]*) expected="$value" ;;
    *) printf -v expected '"%s"' "$value" ;;
  esac
  [[ "$actual" == "$expected" ]] ||
    fail "DMS returned '$actual' for '$key', expected '$expected'; pending defaults retained."
done

# Prefer the native performance profile only when the platform exposes it.
# power-profiles-daemon mediates AMD P-State/EPP where the kernel supports it;
# Cronos never writes CPU sysfs controls or changes thermal protections.
profiles="$(powerprofilesctl list 2>&1)" ||
  fail "could not inspect platform power profiles: $profiles"
if grep -Eiq '^[[:space:]]*[*]?[[:space:]]*performance([[:space:]]*:|[[:space:]]*$)' <<< "$profiles"; then
  current_profile="$(powerprofilesctl get 2>&1)" ||
    fail "could not read the current power profile: $current_profile"
  if [[ "$current_profile" != "performance" ]]; then
    powerprofilesctl set performance ||
      fail "the platform advertises a performance profile but did not accept it."
  fi
  actual_profile="$(powerprofilesctl get 2>&1)" ||
    fail "could not verify the selected performance profile: $actual_profile"
  [[ "$actual_profile" == "performance" ]] ||
    fail "power profile verification returned '$actual_profile', expected 'performance'."
  printf 'Verified the native performance power profile.\n'
else
  printf 'The platform does not expose a performance profile; its existing power policy was left unchanged.\n'
fi

mv -- "$PENDING" "$APPLIED"
printf 'Applied and verified first-run DMS power safety and approval-based software-update defaults.\n'
printf 'Updates are discovered daily in DMS; AUR and Flatpak are disabled. The custom updater requires approval and a successful system-only snapshot before a full Arch upgrade.\n'
