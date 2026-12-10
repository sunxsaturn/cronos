#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE[0]")/.." && pwd)"
SCRIPT="$ROOT/scripts/cronos-update.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-update-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Cronos update test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."
command -v script >/dev/null 2>&1 || fail "util-linux script is required for terminal approval tests."

BIN="$TMP/bin"
HOME_DIR="$TMP/home"
STATE="$HOME_DIR/.local/state"
DB="$TMP/timeshift.json"
CALLS="$TMP/calls.log"
mkdir -p "$BIN" "$HOME_DIR" "$STATE"

cat > "$DB" <<'JSON'
{
  "backup_device_uuid": "cronos-root-uuid",
  "do_first_run": "false",
  "btrfs_mode": "false",
  "include_btrfs_home_for_backup": "false",
  "exclude": [
    "/home/*/**", "/root/**", "/mnt/**", "/media/**",
    "/run/***", "/dev/***", "/proc/***", "/sys/***", "/tmp/***"
  ]
}
JSON

cat > "$BIN/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'pacman %s\n' "$*" >> "$MOCK_CALLS"
case "$*" in
  "--database --check") printf 'database check passed\n' ;;
  "--sync --refresh --sysupgrade --needed") printf 'full system upgrade passed\n' ;;
  *) printf 'unexpected pacman call: %s\n' "$*" >&2; exit 91 ;;
esac
MOCK
cat > "$BIN/pacman-conf" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == "--repo-list" ]] || exit 92
printf 'core\nextra\nmultilib\n'
MOCK
cat > "$BIN/checkupdates" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'checkupdates %s\n' "$*" >> "$MOCK_CALLS"
printf '%s\n' "${MOCK_UPDATES:-}"
exit "${MOCK_CHECKUPDATES_STATUS:-2}"
MOCK
cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  "-n -o FSTYPE -T /") printf '%s\n' "${MOCK_ROOT_FSTYPE:-ext4}" ;;
  "-n -o UUID -T /") printf '%s\n' "${MOCK_ROOT_UUID:-cronos-root-uuid}" ;;
  *) exit 93 ;;
esac
MOCK
cat > "$BIN/df" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == "-Pk /" ]] || exit 94
printf 'Filesystem 1024-blocks Used Available Capacity Mounted on\n'
printf '/dev/root 20000000 1000000 %s 5%% /\n' "${MOCK_ROOT_FREE_KIB:-19000000}"
MOCK
cat > "$BIN/timeshift" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'timeshift %s\n' "$*" >> "$MOCK_CALLS"
if [[ "${MOCK_TIMESHIFT_FAIL:-0}" == 1 ]]; then
  printf 'Snapshot failed\n'
  exit 1
fi
printf 'RSYNC Snapshot saved successfully: cronos-test-snapshot\n'
MOCK
cat > "$BIN/sudo" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'sudo %s\n' "$*" >> "$MOCK_CALLS"
if [[ "${1:-}" == "-v" ]]; then exit 0; fi
command="$1"; shift
case "${command##*/}" in
  timeshift) exec "$MOCK_TIMESHIFT_BIN" "$@" ;;
  pacman) exec "$MOCK_PACMAN_BIN" "$@" ;;
  *) printf 'unexpected sudo command: %s\n' "$command" >&2; exit 95 ;;
esac
MOCK
chmod +x "$BIN"/*

export HOME="$HOME_DIR"
export XDG_STATE_HOME="$STATE"
export PATH="$BIN:/usr/bin:/bin"
export MOCK_CALLS="$CALLS"
export MOCK_PACMAN_BIN="$BIN/pacman"
export MOCK_TIMESHIFT_BIN="$BIN/timeshift"
export CRONOS_UPDATE_PACMAN="$BIN/pacman"
export CRONOS_UPDATE_PACMAN_CONF="$BIN/pacman-conf"
export CRONOS_UPDATE_CHECKUPDATES="$BIN/checkupdates"
export CRONOS_UPDATE_TIMESHIFT="$BIN/timeshift"
export CRONOS_UPDATE_SUDO="$BIN/sudo"
export CRONOS_UPDATE_FINDMNT="$BIN/findmnt"
export CRONOS_UPDATE_DF="$BIN/df"
export CRONOS_UPDATE_TIMESHIFT_CONFIG="$DB"
export CRONOS_UPDATE_DB_LOCK="$TMP/pacman.db.lck"
export CRONOS_UPDATE_MIN_FREE_KIB=1000
export MOCK_ROOT_UUID=cronos-root-uuid
export MOCK_ROOT_FSTYPE=ext4
export MOCK_ROOT_FREE_KIB=19000000

run_tty() {
  local input="$1" output="$2"
  if ! printf '%s' "$input" | timeout --foreground 20s script -q -e -c "$SCRIPT" /dev/null > "$output" 2>&1; then
    cat "$output" >&2
    return 1
  fi
}

: > "$CALLS"
export MOCK_CHECKUPDATES_STATUS=2
unset MOCK_UPDATES || true
run_tty "" "$TMP/no-updates.log" || fail "no-update check returned an error"
grep -q 'No package updates are available' "$TMP/no-updates.log" || fail "no-update result was not reported"
if grep -Eq '^sudo |^timeshift |pacman --sync' "$CALLS"; then fail "no-update check invoked a privileged operation"; fi
pass "no updates exits without sudo, snapshot or package changes"

: > "$CALLS"
export MOCK_CHECKUPDATES_STATUS=0
export MOCK_UPDATES='demo-package 1.0 -> 2.0'
run_tty $'n\n' "$TMP/decline.log" || fail "declining an update returned an error"
grep -q 'Update cancelled' "$TMP/decline.log" || fail "decline was not acknowledged"
if grep -Eq '^sudo |^timeshift |pacman --sync' "$CALLS"; then fail "declining approval still triggered a privileged operation"; fi
pass "explicit decline performs no snapshot or package transaction"

: > "$CALLS"
cp "$DB" "$TMP/unsafe.json"
python3 - "$TMP/unsafe.json" <<'PY'
import json, sys
path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    data = json.load(f)
data["exclude"] = [rule for rule in data["exclude"] if rule != "/mnt/**"]
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f)
PY
if CRONOS_UPDATE_TIMESHIFT_CONFIG="$TMP/unsafe.json" run_tty "" "$TMP/unsafe.log"; then fail "missing /mnt exclusion was accepted"; fi
grep -q 'explicitly exclude' "$TMP/unsafe.log" || fail "unsafe Timeshift configuration was not explained"
if grep -Eq '^sudo |^timeshift |checkupdates |pacman --sync' "$CALLS"; then fail "unsafe Timeshift configuration triggered a snapshot or package action"; fi
pass "unsafe snapshot configuration blocks update discovery, snapshots and upgrades"

: > "$CALLS"
cp "$DB" "$TMP/wrong-target.json"
python3 - "$TMP/wrong-target.json" <<'PY'
import json, sys
path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    data = json.load(f)
data["backup_device_uuid"] = "data-ssd-uuid"
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f)
PY
if CRONOS_UPDATE_TIMESHIFT_CONFIG="$TMP/wrong-target.json" run_tty "" "$TMP/wrong-target.log"; then
  fail "Timeshift snapshot destination outside root was accepted"
fi
if grep -Eq '^sudo |^timeshift |checkupdates |pacman --sync' "$CALLS"; then
  fail "wrong Timeshift destination allowed update discovery, snapshot or package upgrade"
fi
pass "Timeshift snapshot destination must match the root filesystem UUID"

: > "$CALLS"
cp "$DB" "$TMP/home-include.json"
python3 - "$TMP/home-include.json" <<'PY'
import json, sys
path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    data = json.load(f)
data["exclude"].append("+ /home/sun/.config/***")
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f)
PY
if CRONOS_UPDATE_TIMESHIFT_CONFIG="$TMP/home-include.json" run_tty "" "$TMP/home-include.log"; then
  fail "Timeshift positive include of personal data was accepted"
fi
if grep -Eq '^sudo |^timeshift |checkupdates |pacman --sync' "$CALLS"; then
  fail "positive personal-data include allowed update discovery, snapshot or package upgrade"
fi
pass "Timeshift positive include rules cannot capture personal files"


: > "$CALLS"
export MOCK_TIMESHIFT_FAIL=1
if run_tty $'y\n' "$TMP/snapshot-failure.log"; then fail "snapshot failure unexpectedly returned success"; fi
grep -q 'snapshot' "$TMP/snapshot-failure.log" || fail "snapshot failure was not reported"
if grep -q 'pacman --sync' "$CALLS"; then fail "package upgrade ran after a failed snapshot"; fi
unset MOCK_TIMESHIFT_FAIL
pass "failed snapshot aborts before pacman -Syu"

: > "$CALLS"
run_tty $'y\n' "$TMP/success.log" || fail "approved update transaction failed"
grep -q 'Snapshot saved successfully' "$TMP/success.log" || fail "successful snapshot was not confirmed"
grep -q 'pacman --sync --refresh --sysupgrade --needed' "$CALLS" || fail "full official Arch upgrade command was not invoked"
snapshot_line="$(grep -n '^timeshift ' "$CALLS" | cut -d: -f1)"
upgrade_line="$(grep -n '^pacman --sync --refresh --sysupgrade --needed$' "$CALLS" | cut -d: -f1)"
[[ -n "$snapshot_line" && -n "$upgrade_line" && "$snapshot_line" -lt "$upgrade_line" ]] || fail "pacman upgrade did not occur after the Timeshift snapshot"
if grep -Eq 'pacman .* -S |pacman .* -Sy($| )|pacman .* -Su($| )|--noconfirm|--reboot' "$CALLS"; then
  fail "a partial, noninteractive or automatic-reboot command was found"
fi
pass "approved updates create a root-disk Timeshift snapshot before full pacman -Syu"
pass "no partial upgrade, --noconfirm, AUR, Flatpak or automatic reboot is used"

: > "$CALLS"
: > "$CRONOS_UPDATE_DB_LOCK"
[[ -e "$CRONOS_UPDATE_DB_LOCK" ]] || fail "test database lock fixture was not created"
if run_tty "" "$TMP/locked.log"; then fail "pacman DB lock was ignored"; fi
[[ ! -s "$CALLS" ]] || fail "database lock still allowed package checks/actions"
rm -f "$CRONOS_UPDATE_DB_LOCK"
export MOCK_ROOT_FSTYPE=btrfs
: > "$CALLS"
if run_tty "" "$TMP/wrong-root.log"; then fail "non-ext4 root was accepted"; fi
if grep -Eq '^sudo |^timeshift |checkupdates |pacman --sync' "$CALLS"; then fail "wrong root filesystem allowed update discovery, a snapshot or a package upgrade"; fi
pass "package locks and unsupported root filesystems fail closed before update discovery"

printf '\nCronos update tests: PASS\n'
