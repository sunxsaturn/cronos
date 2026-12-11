#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_INSTALL_SNAPSHOT_TEST_MODE:-0}"
fail() { printf 'cronos installation snapshot: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos installation snapshot: %s\n' "$*"; }
while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) printf 'Usage: create-install-snapshot.sh [--dry-run | --apply [--yes]]\n'; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "invalid test mode."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the approved Cronos installation transaction."
fi
TIMESHIFT_BIN="${CRONOS_INSTALL_SNAPSHOT_TIMESHIFT:-/usr/bin/timeshift}"
FINDMNT_BIN="${CRONOS_INSTALL_SNAPSHOT_FINDMNT:-/usr/bin/findmnt}"
PYTHON_BIN="${CRONOS_INSTALL_SNAPSHOT_PYTHON:-/usr/bin/python}"
CONFIG_FILE="${CRONOS_INSTALL_SNAPSHOT_CONFIG:-/etc/timeshift/timeshift.json}"
LOCK_FILE="${CRONOS_INSTALL_SNAPSHOT_LOCK:-/run/lock/cronos-install-snapshot.lock}"
if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$TIMESHIFT_BIN" == /usr/bin/timeshift && "$FINDMNT_BIN" == /usr/bin/findmnt &&
     "$PYTHON_BIN" == /usr/bin/python && "$CONFIG_FILE" == /etc/timeshift/timeshift.json &&
     "$LOCK_FILE" == /run/lock/cronos-install-snapshot.lock ]] ||
    fail "production Timeshift paths and executables are fixed."
fi
for command_name in "$TIMESHIFT_BIN" "$FINDMNT_BIN" "$PYTHON_BIN" flock mkdir dirname stat; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command is missing: $command_name"
done
if [[ "$MODE" == "apply" && "$EUID" -ne 0 && "$TEST_MODE" != "1" ]]; then
  fail "--apply requires root."
fi
[[ -f "$CONFIG_FILE" && ! -L "$CONFIG_FILE" && -r "$CONFIG_FILE" ]] ||
  fail "the Timeshift configuration is missing, unreadable, or a symlink; no snapshot was started."
if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$(stat -c %u -- "$CONFIG_FILE")" == 0 ]] || fail "the Timeshift configuration is not root-owned."
  mode="$(stat -c %a -- "$CONFIG_FILE")"
  [[ "$mode" =~ ^[0-7]{3,4}$ ]] && (( (8#$mode & 0022) == 0 )) ||
    fail "the Timeshift configuration is writable by group/others."
fi
root_fstype="$("$FINDMNT_BIN" -n -o FSTYPE -T / 2>/dev/null)" ||
  fail "cannot identify the root filesystem."
root_uuid="$("$FINDMNT_BIN" -n -o UUID -T / 2>/dev/null)" ||
  fail "cannot identify the root filesystem UUID."
[[ "$root_fstype" == ext4 && "$root_uuid" =~ ^[[:alnum:]-]+$ ]] ||
  fail "the installation snapshot is restricted to the validated ext4 root."
"$PYTHON_BIN" - "$CONFIG_FILE" "$root_uuid" <<'PY'
import json, sys
path, root_uuid = sys.argv[1:3]
def stop(message):
    print(f"cronos installation snapshot: ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)
try:
    with open(path, encoding="utf-8") as stream:
        config = json.load(stream)
except (OSError, json.JSONDecodeError) as exc:
    stop(f"cannot parse Timeshift configuration: {exc}")
if not isinstance(config, dict):
    stop("Timeshift configuration root must be an object")
if config.get("backup_device_uuid") != root_uuid:
    stop("snapshot destination must be the ext4 root filesystem UUID")
def enabled(key):
    return str(config.get(key, "false")).strip().lower() in {"true", "1", "yes"}
for key in ("btrfs_mode", "include_btrfs_home", "include_btrfs_home_for_backup", "include_btrfs_home_for_restore"):
    if enabled(key):
        stop(f"{key} must be disabled")
for key in ("schedule_monthly", "schedule_weekly", "schedule_daily", "schedule_hourly", "schedule_boot"):
    if enabled(key):
        stop("scheduled snapshots must remain disabled")
rules = config.get("exclude")
if not isinstance(rules, list) or not all(isinstance(x, str) for x in rules):
    stop("exclusion rules are missing or malformed")
rules = {x.strip() for x in rules}
required = (("/home/***", "/home/**"), ("/root/***", "/root/**"),
            ("/mnt/***", "/mnt/**"), ("/media/***", "/media/**"))
if any(not any(candidate in rules for candidate in alternatives) for alternatives in required):
    stop("all user homes, /root, /mnt and /media must be excluded")
for rule in rules:
    if rule.startswith("+"):
        included = rule[1:].strip()
        if any(included == base or included.startswith(base + "/") for base in ("/home", "/root", "/mnt", "/media")):
            stop("positive include rules may not capture personal data or mounted volumes")
PY
say "verified snapshot scope: ext4 root UUID $root_uuid; /home, /root, /mnt and /media excluded; scheduled snapshots disabled."
say "this checkpoint is taken before service, storage, firewall, SDDM and desktop-configuration changes."
say "it does not back up personal files or protect against failure of the physical root disk."
if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no Timeshift snapshot was created."
  exit 0
fi
[[ "$EUID" -eq 0 || "$TEST_MODE" == "1" ]] || fail "--apply requires root."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] || fail "--apply requires a terminal and exact confirmation."
  printf 'Create a root-system restore point before Cronos configures the desktop? [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read approval."
  [[ "$answer" == yes ]] || { say "cancelled; no snapshot was created."; exit 0; }
fi
lock_parent="$(dirname -- "$LOCK_FILE")"
[[ -d "$lock_parent" && ! -L "$lock_parent" ]] || fail "the snapshot lock directory is missing or unsafe."
[[ ! -L "$LOCK_FILE" ]] || fail "the snapshot lock path is a symlink."
exec {lock_fd}>"$LOCK_FILE"
flock -n "$lock_fd" || fail "another Cronos snapshot transaction is running."
list_snapshots() {
  LC_ALL=C "$TIMESHIFT_BIN" --list --rsync --snapshot-device "$root_uuid" --scripted 2>&1
}

# Timeshift exits with status 1 and prints "No snapshots found" for a valid,
# brand-new destination. Treat only that precise state as an empty baseline.
if before="$(list_snapshots)"; then
  before_status=0
else
  before_status=$?
fi
if (( before_status != 0 )); then
  if (( before_status == 1 )) && grep -Fq "No snapshots found" <<< "$before"; then
    before="CRONOS_EMPTY_SNAPSHOT_LIST"
    say "Timeshift reports no existing snapshots; the first verified snapshot will initialize the destination."
  else
    printf '%s\n' "$before" >&2
    fail "Timeshift could not list existing RSYNC snapshots (exit $before_status)."
  fi
fi

"$TIMESHIFT_BIN" --create --rsync --snapshot-device "$root_uuid" \
  --comments "Before Cronos desktop configuration" --tags O --scripted --yes ||
  fail "Timeshift could not create the pre-desktop system snapshot; no service or desktop stage should proceed."

if after="$(list_snapshots)"; then
  after_status=0
else
  after_status=$?
fi
if (( after_status != 0 )); then
  printf '%s\n' "$after" >&2
  fail "Timeshift could not verify its snapshot list after creation (exit $after_status)."
fi
[[ "$after" != "$before" ]] ||
  fail "Timeshift returned success but no new snapshot appeared in its snapshot list."
say "pre-desktop Timeshift snapshot created and verified successfully."
