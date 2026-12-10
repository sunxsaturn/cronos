#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-dms-safety-defaults.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'DMS safety-defaults test: FAIL: %s\n' "$*" >&2; exit 1; }
assert_eq() { [[ "$1" == "$2" ]] || fail "$3"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged desktop user"

BIN="$TMP/bin"
HOME_DIR="$TMP/home"
DB="$TMP/settings"
mkdir -p "$BIN" "$HOME_DIR/.local/state/cronos" "$DB"

cat > "$BIN/dms" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == ipc && "${2:-}" == call && "${3:-}" == settings ]] || exit 2
case "${4:-}" in
  tabs)
    [[ "${MOCK_IPC_READY:-1}" == 1 ]] || { echo IPC_NOT_READY; exit 1; }
    printf 'wallpaper\npower_battery\n'
    ;;
  set)
    key="${5:?missing setting key}"
    value="${6:?missing setting value}"
    if [[ "${MOCK_FAIL_KEY:-}" == "$key" ]]; then
      printf 'SETTINGS_SET_FAILURE\n'
      exit 0
    fi
    printf '%s' "$value" > "$MOCK_DB/$key"
    printf 'SETTINGS_SET_SUCCESS\n'
    ;;
  get)
    key="${5:?missing setting key}"
    [[ -f "$MOCK_DB/$key" ]] || exit 1
    if [[ "$key" == "updaterCustomCommand" ]]; then
      printf '"%s"' "$(cat "$MOCK_DB/$key")"
    else
      cat "$MOCK_DB/$key"
    fi
    ;;
  *) exit 2 ;;
esac
MOCK
cat > "$BIN/powerprofilesctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$1" in
  list)
    printf '%s\n' "$MOCK_PROFILE_LIST"
    ;;
  get)
    cat "$MOCK_PROFILE_DB"
    ;;
  set)
    [[ "$2" == performance ]] || exit 2
    [[ "$MOCK_PROFILE_SET_FAIL" != 1 ]] || exit 1
    printf '%s\n' "$2" > "$MOCK_PROFILE_DB"
    ;;
  *) exit 2 ;;
esac
MOCK
chmod +x "$BIN/dms" "$BIN/powerprofilesctl"

export HOME="$HOME_DIR"
export XDG_STATE_HOME="$HOME_DIR/.local/state"
export MOCK_DB="$DB"
export MOCK_PROFILE_DB="$TMP/current-profile"
printf 'balanced\n' > "$MOCK_PROFILE_DB"
export MOCK_PROFILE_LIST="$BIN:/usr/bin:/bin"
export CRONOS_DMS_WAIT_SECONDS=2
PENDING="$XDG_STATE_HOME/cronos/dms-safety-defaults.pending"
APPLIED="$XDG_STATE_HOME/cronos/dms-safety-defaults.applied"
: > "$PENDING"

"$SCRIPT" > "$TMP/apply.log"
for key in acMonitorTimeout acLockTimeout acSuspendTimeout acPostLockMonitorTimeout \
           batteryMonitorTimeout batteryLockTimeout batterySuspendTimeout batteryPostLockMonitorTimeout; do
  assert_eq 0 "$(cat "$DB/$key")" "$key must be zero (never)"
done
for key in lockBeforeSuspend fadeToDpmsEnabled; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
for key in updaterCheckOnStart updaterUseCustomCommand updaterNotify; do
  assert_eq true "$(cat "$DB/$key")" "$key must be enabled"
done
for key in updaterAllowAUR updaterIncludeFlatpak; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
assert_eq "\"$HOME_DIR/.local/bin/cronos-update\"" "$(dms ipc call settings get updaterCustomCommand)" "DMS custom updater must point to the absolute Cronos approval helper path"
for key in updaterIntervalSeconds updaterNotifyMinSeconds; do
  assert_eq 86400 "$(cat "$DB/$key")" "$key must use a daily interval"
done
[[ -f "$APPLIED" && ! -e "$PENDING" ]] || fail "success marker was not committed"
grep -q 'Applied and verified' "$TMP/apply.log" || fail "success was not reported"
assert_eq performance "$(cat "$MOCK_PROFILE_DB")" "a supported performance profile must be selected and verified"
grep -q "Verified the native performance power profile" "$TMP/apply.log" || fail "the selected performance profile was not verified"
printf 'PASS: one-time DMS defaults disable idle lock, monitor-off and suspend\n'

before="$(find "$DB" -type f | wc -l)"
"$SCRIPT" > "$TMP/repeat.log"
after="$(find "$DB" -type f | wc -l)"
assert_eq "$before" "$after" "repeat execution must not reapply settings"
[[ ! -s "$TMP/repeat.log" ]] || fail "repeat execution should be a no-op"
printf 'PASS: applied defaults are not re-applied after user customization\n'

rm -f "$APPLIED"
: > "$PENDING"
export MOCK_FAIL_KEY=acLockTimeout
if "$SCRIPT" > "$TMP/failure.log" 2>&1; then
  fail "a rejected DMS preference unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "failure must preserve pending marker for retry"
grep -q 'did not apply' "$TMP/failure.log" || fail "rejected setting was not reported"
unset MOCK_FAIL_KEY
printf 'PASS: failed preference updates remain retryable\n'

unset MOCK_FAIL_KEY
rm -f "$APPLIED"
: > "$PENDING"
printf 'balanced\n' > "$MOCK_PROFILE_DB"
export MOCK_PROFILE_LIST=
if "$SCRIPT" > "$TMP/unavailable.log" 2>&1; then
  fail "unavailable DMS IPC unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "unavailable DMS must not consume the pending marker"
grep -q 'did not become ready' "$TMP/unavailable.log" || fail "IPC readiness failure was not reported"
printf 'PASS: missing DMS session is safe and leaves the defaults pending\n'

printf '\nDMS safety-defaults tests: PASS\n'
  power-saver:\n  balanced:\n  performance:'
export MOCK_PROFILE_SET_FAIL=0
export PATH="$BIN:/usr/bin:/bin"
export CRONOS_DMS_WAIT_SECONDS=2
PENDING="$XDG_STATE_HOME/cronos/dms-safety-defaults.pending"
APPLIED="$XDG_STATE_HOME/cronos/dms-safety-defaults.applied"
: > "$PENDING"

"$SCRIPT" > "$TMP/apply.log"
for key in acMonitorTimeout acLockTimeout acSuspendTimeout acPostLockMonitorTimeout \
           batteryMonitorTimeout batteryLockTimeout batterySuspendTimeout batteryPostLockMonitorTimeout; do
  assert_eq 0 "$(cat "$DB/$key")" "$key must be zero (never)"
done
for key in lockBeforeSuspend fadeToDpmsEnabled; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
for key in updaterCheckOnStart updaterUseCustomCommand updaterNotify; do
  assert_eq true "$(cat "$DB/$key")" "$key must be enabled"
done
for key in updaterAllowAUR updaterIncludeFlatpak; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
assert_eq "\"$HOME_DIR/.local/bin/cronos-update\"" "$(dms ipc call settings get updaterCustomCommand)" "DMS custom updater must point to the absolute Cronos approval helper path"
for key in updaterIntervalSeconds updaterNotifyMinSeconds; do
  assert_eq 86400 "$(cat "$DB/$key")" "$key must use a daily interval"
done
[[ -f "$APPLIED" && ! -e "$PENDING" ]] || fail "success marker was not committed"
grep -q 'Applied and verified' "$TMP/apply.log" || fail "success was not reported"
printf 'PASS: one-time DMS defaults disable idle lock, monitor-off and suspend\n'

before="$(find "$DB" -type f | wc -l)"
"$SCRIPT" > "$TMP/repeat.log"
after="$(find "$DB" -type f | wc -l)"
assert_eq "$before" "$after" "repeat execution must not reapply settings"
[[ ! -s "$TMP/repeat.log" ]] || fail "repeat execution should be a no-op"
printf 'PASS: applied defaults are not re-applied after user customization\n'

rm -f "$APPLIED"
: > "$PENDING"
export MOCK_FAIL_KEY=acLockTimeout
if "$SCRIPT" > "$TMP/failure.log" 2>&1; then
  fail "a rejected DMS preference unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "failure must preserve pending marker for retry"
grep -q 'did not apply' "$TMP/failure.log" || fail "rejected setting was not reported"
unset MOCK_FAIL_KEY
printf 'PASS: failed preference updates remain retryable\n'

export MOCK_IPC_READY=0
if "$SCRIPT" > "$TMP/unavailable.log" 2>&1; then
  fail "unavailable DMS IPC unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "unavailable DMS must not consume the pending marker"
grep -q 'did not become ready' "$TMP/unavailable.log" || fail "IPC readiness failure was not reported"
printf 'PASS: missing DMS session is safe and leaves the defaults pending\n'

printf '\nDMS safety-defaults tests: PASS\n'
  power-saver:\n  balanced:'
"$SCRIPT" > "$TMP/unsupported-profile.log"
assert_eq balanced "$(cat "$MOCK_PROFILE_DB")" "an unsupported performance profile must not alter the current profile"
grep -q "does not expose a performance profile" "$TMP/unsupported-profile.log" ||
  fail "an unavailable performance profile was not reported"
printf 'PASS: unsupported hardware keeps its existing power profile\n'

rm -f "$APPLIED"
: > "$PENDING"
printf 'balanced\n' > "$MOCK_PROFILE_DB"
export MOCK_PROFILE_LIST=
if "$SCRIPT" > "$TMP/unavailable.log" 2>&1; then
  fail "unavailable DMS IPC unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "unavailable DMS must not consume the pending marker"
grep -q 'did not become ready' "$TMP/unavailable.log" || fail "IPC readiness failure was not reported"
printf 'PASS: missing DMS session is safe and leaves the defaults pending\n'

printf '\nDMS safety-defaults tests: PASS\n'
  power-saver:\n  balanced:\n  performance:'
export MOCK_PROFILE_SET_FAIL=0
export PATH="$BIN:/usr/bin:/bin"
export CRONOS_DMS_WAIT_SECONDS=2
PENDING="$XDG_STATE_HOME/cronos/dms-safety-defaults.pending"
APPLIED="$XDG_STATE_HOME/cronos/dms-safety-defaults.applied"
: > "$PENDING"

"$SCRIPT" > "$TMP/apply.log"
for key in acMonitorTimeout acLockTimeout acSuspendTimeout acPostLockMonitorTimeout \
           batteryMonitorTimeout batteryLockTimeout batterySuspendTimeout batteryPostLockMonitorTimeout; do
  assert_eq 0 "$(cat "$DB/$key")" "$key must be zero (never)"
done
for key in lockBeforeSuspend fadeToDpmsEnabled; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
for key in updaterCheckOnStart updaterUseCustomCommand updaterNotify; do
  assert_eq true "$(cat "$DB/$key")" "$key must be enabled"
done
for key in updaterAllowAUR updaterIncludeFlatpak; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
assert_eq "\"$HOME_DIR/.local/bin/cronos-update\"" "$(dms ipc call settings get updaterCustomCommand)" "DMS custom updater must point to the absolute Cronos approval helper path"
for key in updaterIntervalSeconds updaterNotifyMinSeconds; do
  assert_eq 86400 "$(cat "$DB/$key")" "$key must use a daily interval"
done
[[ -f "$APPLIED" && ! -e "$PENDING" ]] || fail "success marker was not committed"
grep -q 'Applied and verified' "$TMP/apply.log" || fail "success was not reported"
printf 'PASS: one-time DMS defaults disable idle lock, monitor-off and suspend\n'

before="$(find "$DB" -type f | wc -l)"
"$SCRIPT" > "$TMP/repeat.log"
after="$(find "$DB" -type f | wc -l)"
assert_eq "$before" "$after" "repeat execution must not reapply settings"
[[ ! -s "$TMP/repeat.log" ]] || fail "repeat execution should be a no-op"
printf 'PASS: applied defaults are not re-applied after user customization\n'

rm -f "$APPLIED"
: > "$PENDING"
export MOCK_FAIL_KEY=acLockTimeout
if "$SCRIPT" > "$TMP/failure.log" 2>&1; then
  fail "a rejected DMS preference unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "failure must preserve pending marker for retry"
grep -q 'did not apply' "$TMP/failure.log" || fail "rejected setting was not reported"
unset MOCK_FAIL_KEY
printf 'PASS: failed preference updates remain retryable\n'

export MOCK_IPC_READY=0
if "$SCRIPT" > "$TMP/unavailable.log" 2>&1; then
  fail "unavailable DMS IPC unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "unavailable DMS must not consume the pending marker"
grep -q 'did not become ready' "$TMP/unavailable.log" || fail "IPC readiness failure was not reported"
printf 'PASS: missing DMS session is safe and leaves the defaults pending\n'

printf '\nDMS safety-defaults tests: PASS\n'
  balanced:\n  performance:'
export MOCK_PROFILE_SET_FAIL=1
if "$SCRIPT" > "$TMP/profile-failure.log" 2>&1; then
  fail "a rejected performance profile change unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "a failed performance profile change must remain retryable"
grep -q "did not accept it" "$TMP/profile-failure.log" || fail "performance profile failure was not reported"
export MOCK_PROFILE_SET_FAIL=0
unset MOCK_PROFILE_LIST
printf 'PASS: an advertised but rejected performance profile remains retryable\n'

export MOCK_IPC_READY=0
if "$SCRIPT" > "$TMP/unavailable.log" 2>&1; then
  fail "unavailable DMS IPC unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "unavailable DMS must not consume the pending marker"
grep -q 'did not become ready' "$TMP/unavailable.log" || fail "IPC readiness failure was not reported"
printf 'PASS: missing DMS session is safe and leaves the defaults pending\n'

printf '\nDMS safety-defaults tests: PASS\n'
  power-saver:\n  balanced:\n  performance:'
export MOCK_PROFILE_SET_FAIL=0
export PATH="$BIN:/usr/bin:/bin"
export CRONOS_DMS_WAIT_SECONDS=2
PENDING="$XDG_STATE_HOME/cronos/dms-safety-defaults.pending"
APPLIED="$XDG_STATE_HOME/cronos/dms-safety-defaults.applied"
: > "$PENDING"

"$SCRIPT" > "$TMP/apply.log"
for key in acMonitorTimeout acLockTimeout acSuspendTimeout acPostLockMonitorTimeout \
           batteryMonitorTimeout batteryLockTimeout batterySuspendTimeout batteryPostLockMonitorTimeout; do
  assert_eq 0 "$(cat "$DB/$key")" "$key must be zero (never)"
done
for key in lockBeforeSuspend fadeToDpmsEnabled; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
for key in updaterCheckOnStart updaterUseCustomCommand updaterNotify; do
  assert_eq true "$(cat "$DB/$key")" "$key must be enabled"
done
for key in updaterAllowAUR updaterIncludeFlatpak; do
  assert_eq false "$(cat "$DB/$key")" "$key must be disabled"
done
assert_eq "\"$HOME_DIR/.local/bin/cronos-update\"" "$(dms ipc call settings get updaterCustomCommand)" "DMS custom updater must point to the absolute Cronos approval helper path"
for key in updaterIntervalSeconds updaterNotifyMinSeconds; do
  assert_eq 86400 "$(cat "$DB/$key")" "$key must use a daily interval"
done
[[ -f "$APPLIED" && ! -e "$PENDING" ]] || fail "success marker was not committed"
grep -q 'Applied and verified' "$TMP/apply.log" || fail "success was not reported"
printf 'PASS: one-time DMS defaults disable idle lock, monitor-off and suspend\n'

before="$(find "$DB" -type f | wc -l)"
"$SCRIPT" > "$TMP/repeat.log"
after="$(find "$DB" -type f | wc -l)"
assert_eq "$before" "$after" "repeat execution must not reapply settings"
[[ ! -s "$TMP/repeat.log" ]] || fail "repeat execution should be a no-op"
printf 'PASS: applied defaults are not re-applied after user customization\n'

rm -f "$APPLIED"
: > "$PENDING"
export MOCK_FAIL_KEY=acLockTimeout
if "$SCRIPT" > "$TMP/failure.log" 2>&1; then
  fail "a rejected DMS preference unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "failure must preserve pending marker for retry"
grep -q 'did not apply' "$TMP/failure.log" || fail "rejected setting was not reported"
unset MOCK_FAIL_KEY
printf 'PASS: failed preference updates remain retryable\n'

export MOCK_IPC_READY=0
if "$SCRIPT" > "$TMP/unavailable.log" 2>&1; then
  fail "unavailable DMS IPC unexpectedly succeeded"
fi
[[ -f "$PENDING" && ! -e "$APPLIED" ]] || fail "unavailable DMS must not consume the pending marker"
grep -q 'did not become ready' "$TMP/unavailable.log" || fail "IPC readiness failure was not reported"
printf 'PASS: missing DMS session is safe and leaves the defaults pending\n'

printf '\nDMS safety-defaults tests: PASS\n'
