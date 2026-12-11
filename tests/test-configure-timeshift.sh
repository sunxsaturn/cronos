#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE[0]")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-timeshift.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-timeshift-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Timeshift setup test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
ETC="$TMP/etc/timeshift"
CONFIG="$ETC/timeshift.json"
DEFAULT="$ETC/default.json"
mkdir -p "$BIN" "$ETC"

cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  "-n -o FSTYPE -T /") printf '%s\n' "${MOCK_ROOT_FSTYPE:-ext4}" ;;
  "-n -o UUID -T /") printf '%s\n' "${MOCK_ROOT_UUID:-cronos-root-uuid}" ;;
  *) printf 'unexpected findmnt call: %s\n' "$*" >&2; exit 91 ;;
esac
MOCK
chmod +x "$BIN/findmnt"

cat > "$DEFAULT" <<'JSON'
{
  "backup_device_uuid": "",
  "parent_device_uuid": "",
  "do_first_run": "true",
  "btrfs_mode": "false",
  "include_btrfs_home": "false",
  "include_btrfs_home_for_backup": "false",
  "include_btrfs_home_for_restore": "false",
  "stop_cron_emails": "true",
  "schedule_monthly": "false",
  "schedule_weekly": "false",
  "schedule_daily": "false",
  "schedule_hourly": "false",
  "schedule_boot": "false",
  "count_monthly": "2",
  "count_weekly": "3",
  "count_daily": "5",
  "count_hourly": "6",
  "count_boot": "5",
  "snapshot_size": "0",
  "snapshot_count": "0",
  "date_format": "%Y-%m-%d %H:%M:%S",
  "exclude": [],
  "exclude-apps": []
}
JSON

run_setup() {
  CRONOS_TIMESHIFT_TEST_MODE=1 \
  CRONOS_TIMESHIFT_FINDMNT="$BIN/findmnt" \
  CRONOS_TIMESHIFT_CONFIG="$CONFIG" \
  CRONOS_TIMESHIFT_DEFAULT_CONFIG="$DEFAULT" \
  CRONOS_TIMESHIFT_ROOT_PATH=/ \
  bash "$SCRIPT" "$@"
}

preview="$(run_setup --dry-run)" || fail "safe dry-run preview failed"
grep -Fq 'Destination UUID: cronos-root-uuid' <<< "$preview" || fail "preview omitted the root UUID"
grep -Fq 'Scheduled snapshots: disabled' <<< "$preview" || fail "preview did not disable scheduled snapshots"
grep -Fq 'Excluded: /home, /root, /mnt, /media' <<< "$preview" || fail "preview omitted personal/external data exclusions"
[[ ! -e "$CONFIG" ]] || fail "dry-run created the system configuration"
pass "dry-run plans root-only RSYNC configuration without creating files"

if env -u CRONOS_TIMESHIFT_TEST_MODE bash "$SCRIPT" --apply --yes > "$TMP/unapproved-yes.log" 2>&1; then
  fail "--yes bypassed the explicit installer approval gate"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TMP/unapproved-yes.log" ||
  fail "unattended Timeshift approval refusal was not reported"
if CRONOS_TIMESHIFT_TEST_MODE=0 CRONOS_TIMESHIFT_CONFIG="$TMP/override.json" bash "$SCRIPT" --dry-run > "$TMP/production-path.log" 2>&1; then
  fail "production Timeshift path override was accepted"
fi
grep -Fq "production Timeshift paths and helper binaries are fixed" "$TMP/production-path.log" ||
  fail "production Timeshift path refusal was not reported"

# The ordinary production defaults must satisfy the fixed-path policy even
# when the caller has test or path overrides in its environment.
if env -u CRONOS_TIMESHIFT_TEST_MODE \
  -u CRONOS_TIMESHIFT_FINDMNT \
  -u CRONOS_TIMESHIFT_PYTHON \
  -u CRONOS_TIMESHIFT_CONFIG \
  -u CRONOS_TIMESHIFT_DEFAULT_CONFIG \
  -u CRONOS_TIMESHIFT_ROOT_PATH \
  CRONOS_TIMESHIFT_TEST_MODE=0 bash "$SCRIPT" --dry-run > "$TMP/production-defaults.log" 2>&1; then
  :
fi
if grep -Fq "production Timeshift paths and helper binaries are fixed" "$TMP/production-defaults.log"; then
  fail "the default production helper paths do not satisfy the fixed-path policy"
fi
pass "default production helper paths satisfy the fixed-path policy"

if MOCK_ROOT_FSTYPE=btrfs run_setup --dry-run >"$TMP/btrfs.log" 2>&1; then
  fail "Btrfs root was accepted"
fi
grep -Fq 'limited to the approved ext4 root' "$TMP/btrfs.log" || fail "Btrfs rejection was not clear"
[[ ! -e "$CONFIG" ]] || fail "unsupported filesystem created a configuration"
pass "non-ext4 root filesystems are rejected without changes"

# An existing config is never overwritten, even when its destination is unsafe.
python3 - "$CONFIG" <<'PY'
import json, sys
config = {
    "backup_device_uuid": "data-ssd-uuid",
    "do_first_run": "false",
    "btrfs_mode": "false",
    "include_btrfs_home_for_backup": "false",
    "include_btrfs_home_for_restore": "false",
    "exclude": ["/home/***", "/root/***", "/mnt/***", "/media/***"],
    "schedule_monthly": "false", "schedule_weekly": "false", "schedule_daily": "false",
    "schedule_hourly": "false", "schedule_boot": "false"
}
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump(config, stream)
PY
before="$(sha256sum "$CONFIG" | awk '{print $1}')"
if run_setup --dry-run >"$TMP/unsafe.log" 2>&1; then
  fail "an existing config targeting the data SSD was accepted"
fi
grep -Fq 'snapshot destination is not the ext4 root filesystem' "$TMP/unsafe.log" || fail "unsafe destination rejection was not clear"
after="$(sha256sum "$CONFIG" | awk '{print $1}')"
[[ "$before" == "$after" ]] || fail "the unsafe existing config was changed"
pass "unsafe existing configuration is refused and preserved byte-for-byte"

# Schedules and positive include rules must not turn system snapshots into
# background or personal-data backups.
python3 - "$CONFIG" <<'PY'
import json, sys
config = {
    "backup_device_uuid": "cronos-root-uuid",
    "do_first_run": "false",
    "btrfs_mode": "false",
    "include_btrfs_home_for_backup": "false",
    "include_btrfs_home_for_restore": "false",
    "schedule_daily": "true",
    "exclude": ["/home/***", "/root/***", "/mnt/***", "/media/***", "+ /home/example/.config/***"],
}
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump(config, stream)
PY
before="$(sha256sum "$CONFIG" | awk '{print $1}')"
if run_setup --dry-run >"$TMP/scheduled-include.log" 2>&1; then
  fail "scheduled snapshots and a positive home include were accepted"
fi
grep -Fq 'scheduled snapshots must remain disabled' "$TMP/scheduled-include.log" || fail "scheduled snapshot rejection was not clear"
after="$(sha256sum "$CONFIG" | awk '{print $1}')"
[[ "$before" == "$after" ]] || fail "scheduled unsafe config was changed"
pass "scheduled snapshots and positive personal-data includes are refused"

# Replace the fixture with a fully safe config and verify idempotent no-op.
python3 - "$CONFIG" <<'PY'
import json, sys
config = {
    "backup_device_uuid": "cronos-root-uuid",
    "do_first_run": "false",
    "btrfs_mode": "false",
    "include_btrfs_home": "false",
    "include_btrfs_home_for_backup": "false",
    "include_btrfs_home_for_restore": "false",
    "exclude": ["/home/***", "/root/***", "/mnt/***", "/media/***"],
    "schedule_monthly": "false", "schedule_weekly": "false", "schedule_daily": "false",
    "schedule_hourly": "false", "schedule_boot": "false"
}
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump(config, stream)
PY
before="$(sha256sum "$CONFIG" | awk '{print $1}')"
safe="$(run_setup --dry-run)" || fail "an already-safe Timeshift config was rejected"
grep -Fq 'already meets Cronos policy' <<< "$safe" || fail "safe config no-op was not reported"
after="$(sha256sum "$CONFIG" | awk '{print $1}')"
[[ "$before" == "$after" ]] || fail "the safe existing config was rewritten"
pass "safe existing configuration is accepted idempotently without rewriting"

# The apply path must never proceed from an unprivileged session.
rm -f -- "$CONFIG"
if run_setup --apply >"$TMP/apply.log" 2>&1; then
  fail "unprivileged --apply unexpectedly succeeded"
fi
grep -Fq -- '--apply requires root' "$TMP/apply.log" || fail "root requirement was not enforced"
[[ ! -e "$CONFIG" ]] || fail "unprivileged apply created a config"
pass "system configuration apply requires root and makes no unprivileged changes"

# Symlinks are not followed or replaced.
ln -s "$DEFAULT" "$CONFIG"
if run_setup --dry-run >"$TMP/symlink.log" 2>&1; then
  fail "Timeshift config symlink was accepted"
fi
grep -Fq 'not a readable regular file' "$TMP/symlink.log" || fail "symlink rejection was not clear"
[[ -L "$CONFIG" ]] || fail "the pre-existing symlink was changed"
pass "pre-existing configuration symlinks are refused and preserved"

# Exercise a confirmed first-time apply entirely inside a user namespace,
# with all /etc paths redirected into this test's private temporary directory.
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  APPLY_DIR="$ETC/namespace-apply"
  APPLY_CONFIG="$APPLY_DIR/timeshift.json"
  mkdir -p "$APPLY_DIR"
  unshare --user --map-root-user -- env \
    CRONOS_TIMESHIFT_TEST_MODE=1 \
    CRONOS_TIMESHIFT_FINDMNT="$BIN/findmnt" \
    CRONOS_TIMESHIFT_CONFIG="$APPLY_CONFIG" \
    CRONOS_TIMESHIFT_DEFAULT_CONFIG="$DEFAULT" \
    CRONOS_TIMESHIFT_ROOT_PATH=/ \
    bash "$SCRIPT" --apply --yes > "$TMP/namespace-apply.log" ||
      fail "confirmed isolated Timeshift initialization failed"
  [[ -f "$APPLY_CONFIG" && ! -L "$APPLY_CONFIG" ]] ||
    fail "confirmed Timeshift initialization did not create the new configuration"
  [[ "$(stat -c %a "$APPLY_CONFIG")" == 600 ]] ||
    fail "created Timeshift configuration permissions are not 0600"
  python3 - "$APPLY_CONFIG" <<'PY'
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as stream:
    config = json.load(stream)
assert config["backup_device_uuid"] == "cronos-root-uuid"
assert config["btrfs_mode"] == "false"
assert config["do_first_run"] == "false"
for key in ("schedule_monthly", "schedule_weekly", "schedule_daily", "schedule_hourly", "schedule_boot"):
    assert config[key] == "false", key
for pattern in ("/home/***", "/root/***", "/mnt/***", "/media/***"):
    assert pattern in config["exclude"], pattern
PY
  grep -Fq 'created the new system-only Timeshift configuration' "$TMP/namespace-apply.log" ||
    fail "successful Timeshift initialization was not reported"
  pass "confirmed Timeshift apply creates a root-only, unscheduled configuration in an isolated namespace"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; the privileged Timeshift apply remains a fresh-install acceptance gate.\n'
fi

printf '\nTimeshift configuration tests passed.\n'
