#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/create-install-snapshot.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-install-snapshot-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Install snapshot test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
mkdir -p "$TMP/bin" "$TMP/etc" "$TMP/state"
cat > "$TMP/etc/timeshift.json" <<'JSON'
{
  "backup_device_uuid": "cronos-test-root-uuid",
  "btrfs_mode": "false",
  "include_btrfs_home": "false",
  "include_btrfs_home_for_backup": "false",
  "include_btrfs_home_for_restore": "false",
  "schedule_monthly": "false",
  "schedule_weekly": "false",
  "schedule_daily": "false",
  "schedule_hourly": "false",
  "schedule_boot": "false",
  "exclude": ["/home/***", "/root/***", "/mnt/***", "/media/***", "/run/***", "/dev/***", "/proc/***", "/sys/***", "/tmp/***"]
}
JSON
cat > "$TMP/bin/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  "-n -o FSTYPE -T /") printf 'ext4\n' ;;
  "-n -o UUID -T /") printf 'cronos-test-root-uuid\n' ;;
  *) exit 90 ;;
esac
MOCK
cat > "$TMP/bin/timeshift" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$1" in
  --list|--list-snapshots)
    [[ "$*" == *"--snapshot-device cronos-test-root-uuid"* ]] || exit 94
    if [[ "${MOCK_SNAPSHOT_LIST_FAIL:-0}" == 1 ]]; then
      printf 'mock snapshot listing error\n'
      exit 95
    fi
    if [[ ! -s "${MOCK_SNAPSHOT_STATE:?}" ]]; then
      printf 'No snapshots found\n'
      exit 1
    fi
    cat "$MOCK_SNAPSHOT_STATE"
    ;;
  --create)
    [[ "$*" == *"--rsync"* && "$*" == *"--snapshot-device cronos-test-root-uuid"* &&
       "$*" == *"--tags O"* && "$*" == *"--scripted"* && "$*" == *"--yes"* ]] || exit 91
    [[ "${MOCK_SNAPSHOT_FAIL:-0}" != 1 ]] || exit 92
    printf 'new-snapshot\n' >> "$MOCK_SNAPSHOT_STATE"
    ;;
  *) exit 93 ;;
esac
MOCK
chmod +x "$TMP/bin/findmnt" "$TMP/bin/timeshift"
: > "$TMP/state/list"
run() {
  env PATH="$TMP/bin:$PATH" \
    CRONOS_INSTALL_SNAPSHOT_TEST_MODE=1 \
    CRONOS_INSTALL_SNAPSHOT_TIMESHIFT="$TMP/bin/timeshift" \
    CRONOS_INSTALL_SNAPSHOT_FINDMNT="$TMP/bin/findmnt" \
    CRONOS_INSTALL_SNAPSHOT_PYTHON="$(command -v python3)" \
    CRONOS_INSTALL_SNAPSHOT_CONFIG="$TMP/etc/timeshift.json" \
    CRONOS_INSTALL_SNAPSHOT_LOCK="$TMP/state/snapshot.lock" \
    MOCK_SNAPSHOT_STATE="$TMP/state/list" \
    CRONOS_INSTALLER_APPROVED=1 \
    "$SCRIPT" "$@"
}
before="$(sha256sum "$TMP/state/list" | awk '{print $1}')"
preview="$(run --dry-run)" || fail "safe snapshot preview failed"
grep -Fq 'scheduled snapshots disabled' <<< "$preview" || fail "preview omitted the scheduling safety policy"
[[ "$before" == "$(sha256sum "$TMP/state/list" | awk '{print $1}')" ]] || fail "dry-run created a snapshot"
pass "dry-run validates root-only scope and does not create a snapshot"
run --apply --yes > "$TMP/apply.log" || fail "approved snapshot creation failed"
grep -Fq 'snapshot created and verified successfully' "$TMP/apply.log" || fail "snapshot verification success was not reported"
grep -Fq 'new-snapshot' "$TMP/state/list" || fail "mock Timeshift did not record the new snapshot"
pass "approved apply creates and verifies a new root-only RSYNC snapshot"

# The first-run empty list is a successful baseline even though Timeshift
# deliberately exits 1 for "No snapshots found".
run --apply --yes > "$TMP/existing.log" || fail "snapshot creation with an existing snapshot failed"
[[ "$(grep -c '^new-snapshotcp "$TMP/etc/timeshift.json" "$TMP/etc/unsafe.json"
python3 - "$TMP/etc/unsafe.json" <<'PY'
import json, sys
p=sys.argv[1]
with open(p, encoding="utf-8") as f: d=json.load(f)
d["exclude"]=[]
with open(p, "w", encoding="utf-8") as f: json.dump(d,f)
PY
if CRONOS_INSTALL_SNAPSHOT_TEST_MODE=1 CRONOS_INSTALL_SNAPSHOT_TIMESHIFT="$TMP/bin/timeshift" \
  CRONOS_INSTALL_SNAPSHOT_FINDMNT="$TMP/bin/findmnt" CRONOS_INSTALL_SNAPSHOT_PYTHON="$(command -v python3)" \
  CRONOS_INSTALL_SNAPSHOT_CONFIG="$TMP/etc/unsafe.json" CRONOS_INSTALL_SNAPSHOT_LOCK="$TMP/state/unsafe.lock" \
  PATH="$TMP/bin:$PATH" "$SCRIPT" --dry-run > "$TMP/unsafe.log" 2>&1; then
  fail "unsafe Timeshift exclusions were accepted"
fi
grep -Fq 'all user homes, /root, /mnt and /media must be excluded' "$TMP/unsafe.log" ||
  fail "unsafe snapshot scope was not identified"
pass "unsafe snapshot scope is rejected before Timeshift is invoked"
if MOCK_SNAPSHOT_FAIL=1 run --apply --yes > "$TMP/fail.log" 2>&1; then
  fail "failed Timeshift snapshot was reported as successful"
fi
grep -Fq 'could not create the pre-desktop system snapshot' "$TMP/fail.log" ||
  fail "snapshot creation failure was not reported"
pass "failed snapshot creation blocks the transaction"
printf '\nInstallation snapshot tests: PASS\n'
 "$TMP/state/list")" -eq 2 ]] ||
  fail "an existing snapshot baseline was not retained when creating another"
pass "existing RSYNC snapshots are listed and retained during the checkpoint"
if MOCK_SNAPSHOT_LIST_FAIL=1 run --apply --yes > "$TMP/list-fail.log" 2>&1; then
  fail "a genuine Timeshift listing failure was accepted as an empty snapshot list"
fi
grep -Fq "mock snapshot listing error" "$TMP/list-fail.log" ||
  fail "the Timeshift listing diagnostic was not preserved"
grep -Fq "could not list existing RSYNC snapshots (exit 95)" "$TMP/list-fail.log" ||
  fail "a genuine Timeshift listing failure was not reported clearly"
pass "genuine Timeshift listing failures remain fatal and retain their diagnostic"
cp "$TMP/etc/timeshift.json" "$TMP/etc/unsafe.json"
python3 - "$TMP/etc/unsafe.json" <<'PY'
import json, sys
p=sys.argv[1]
with open(p, encoding="utf-8") as f: d=json.load(f)
d["exclude"]=[]
with open(p, "w", encoding="utf-8") as f: json.dump(d,f)
PY
if CRONOS_INSTALL_SNAPSHOT_TEST_MODE=1 CRONOS_INSTALL_SNAPSHOT_TIMESHIFT="$TMP/bin/timeshift" \
  CRONOS_INSTALL_SNAPSHOT_FINDMNT="$TMP/bin/findmnt" CRONOS_INSTALL_SNAPSHOT_PYTHON="$(command -v python3)" \
  CRONOS_INSTALL_SNAPSHOT_CONFIG="$TMP/etc/unsafe.json" CRONOS_INSTALL_SNAPSHOT_LOCK="$TMP/state/unsafe.lock" \
  PATH="$TMP/bin:$PATH" "$SCRIPT" --dry-run > "$TMP/unsafe.log" 2>&1; then
  fail "unsafe Timeshift exclusions were accepted"
fi
grep -Fq 'all user homes, /root, /mnt and /media must be excluded' "$TMP/unsafe.log" ||
  fail "unsafe snapshot scope was not identified"
pass "unsafe snapshot scope is rejected before Timeshift is invoked"
if MOCK_SNAPSHOT_FAIL=1 run --apply --yes > "$TMP/fail.log" 2>&1; then
  fail "failed Timeshift snapshot was reported as successful"
fi
grep -Fq 'could not create the pre-desktop system snapshot' "$TMP/fail.log" ||
  fail "snapshot creation failure was not reported"
pass "failed snapshot creation blocks the transaction"
printf '\nInstallation snapshot tests: PASS\n'
