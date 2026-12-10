#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_TIMESHIFT_TEST_MODE:-0}"
fail() { printf 'cronos Timeshift setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos Timeshift setup: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/configure-timeshift.sh [--dry-run | --apply [--yes]]

The default is a read-only preview. --apply creates a new Timeshift RSYNC
configuration only when no configuration exists, requires root and an exact
interactive confirmation, and never overwrites an existing file.

Snapshots are stored on the ext4 root filesystem only. Home directories,
/root, /mnt and /media are excluded. Scheduled snapshots remain disabled;
Cronos creates a system snapshot only as part of an explicitly approved update.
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
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."

[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

FINDMNT_BIN="${CRONOS_TIMESHIFT_FINDMNT:-findmnt}"
PYTHON_BIN="${CRONOS_TIMESHIFT_PYTHON:-/usr/bin/python}"
CONFIG_FILE="${CRONOS_TIMESHIFT_CONFIG:-/etc/timeshift/timeshift.json}"
DEFAULT_FILE="${CRONOS_TIMESHIFT_DEFAULT_CONFIG:-/etc/timeshift/default.json}"
ROOT_PATH="${CRONOS_TIMESHIFT_ROOT_PATH:-/}"

if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$FINDMNT_BIN" == "/usr/bin/findmnt" &&
     "$PYTHON_BIN" == "/usr/bin/python" &&
     "$CONFIG_FILE" == "/etc/timeshift/timeshift.json" &&
     "$DEFAULT_FILE" == "/etc/timeshift/default.json" &&
     "$ROOT_PATH" == "/" ]] ||
    fail "production Timeshift paths and helper binaries are fixed."
fi

for command_name in "$FINDMNT_BIN" "$PYTHON_BIN" realpath mktemp chmod ln rm dirname install mkdir; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command is missing: $command_name"
done
[[ "$CONFIG_FILE" == /* && "$DEFAULT_FILE" == /* && "$ROOT_PATH" == /* ]] ||
  fail "configuration and root paths must be absolute."

[[ -r "$ROOT_PATH" ]] || fail "the root mount path cannot be read."
root_fstype="$("$FINDMNT_BIN" -n -o FSTYPE -T "$ROOT_PATH" 2>/dev/null)" ||
  fail "cannot determine the root filesystem type."
root_uuid="$("$FINDMNT_BIN" -n -o UUID -T "$ROOT_PATH" 2>/dev/null)" ||
  fail "cannot determine the root filesystem UUID."
[[ "$root_fstype" == "ext4" ]] || fail "Timeshift configuration is limited to the approved ext4 root; found '$root_fstype'."
[[ "$root_uuid" =~ ^[[:alnum:]-]+$ ]] || fail "the root filesystem UUID is missing or invalid."

# Existing Timeshift configuration is user-owned. Accept it only if it already
# meets every Cronos safety requirement; never rewrite or silently repair it.
if [[ -e "$CONFIG_FILE" || -L "$CONFIG_FILE" ]]; then
  [[ -f "$CONFIG_FILE" && ! -L "$CONFIG_FILE" && -r "$CONFIG_FILE" ]] ||
    fail "an existing Timeshift path is not a readable regular file; it was preserved."
  if ! "$PYTHON_BIN" - "$CONFIG_FILE" "$root_uuid" <<'PY'
import json
import sys

path, root_uuid = sys.argv[1:3]
def stop(message):
    print(f"cronos Timeshift setup: existing configuration is not safe: {message}", file=sys.stderr)
    raise SystemExit(1)
def enabled(value):
    return str(value).strip().lower() in {"true", "1", "yes"}
try:
    with open(path, "r", encoding="utf-8") as stream:
        config = json.load(stream)
except (OSError, json.JSONDecodeError) as exc:
    stop(f"cannot parse {path}: {exc}")
if not isinstance(config, dict):
    stop("the JSON root must be an object")
if config.get("backup_device_uuid") != root_uuid:
    stop("the snapshot destination is not the ext4 root filesystem")
for key in ("do_first_run",):
    if enabled(config.get(key, True)):
        stop("first-run setup is incomplete")
for key in ("btrfs_mode", "include_btrfs_home", "include_btrfs_home_for_backup", "include_btrfs_home_for_restore"):
    if enabled(config.get(key, False)):
        stop(f"{key} must be disabled for ext4 system-only snapshots")
for key in ("schedule_monthly", "schedule_weekly", "schedule_daily", "schedule_hourly", "schedule_boot"):
    if enabled(config.get(key, False)):
        stop("scheduled snapshots must remain disabled")
rules = config.get("exclude")
if not isinstance(rules, list) or not all(isinstance(rule, str) for rule in rules):
    stop("the exclusion list is missing or malformed")
normalized = {rule.strip() for rule in rules}
required = {
    "all user home directories": {"/home/***", "/home/**", "/home/*/**", "/home/*/***"},
    "root home": {"/root/***", "/root/**"},
    "mounted data volumes": {"/mnt/***", "/mnt/**"},
    "removable media": {"/media/***", "/media/**"},
}
missing = [name for name, alternatives in required.items() if not (alternatives & normalized)]
if missing:
    stop("must explicitly exclude " + ", ".join(missing))
for rule in rules:
    entry = rule.strip()
    if entry.startswith("+"):
        included = entry[1:].strip()
        if any(included == base or included.startswith(base + "/") for base in ("/home", "/root", "/mnt", "/media")):
            stop("a positive include rule would capture personal data or an external volume: " + entry)
print("Existing Timeshift configuration is safe: ext4 root destination, no scheduled snapshots, and personal/external data excluded.")
PY
  then
    fail "the existing Timeshift configuration was not changed; review it manually before using Cronos updates."
  fi
  say "the existing configuration already meets Cronos policy; no changes were made."
  exit 0
fi

[[ -f "$DEFAULT_FILE" && ! -L "$DEFAULT_FILE" && -r "$DEFAULT_FILE" ]] ||
  fail "the official Timeshift template is missing or unsafe: $DEFAULT_FILE"

# Generate a candidate away from /etc so --dry-run is strictly read-only.
temp_config="$(mktemp "${TMPDIR:-/tmp}/cronos-timeshift.XXXXXXXX")" ||
  fail "could not create a temporary configuration preview."
local_temp=""
cleanup() {
  [[ -z "$temp_config" || ! -e "$temp_config" ]] || rm -f -- "$temp_config"
  [[ -z "$local_temp" || ! -e "$local_temp" ]] || rm -f -- "$local_temp"
}
trap cleanup EXIT

"$PYTHON_BIN" - "$DEFAULT_FILE" "$temp_config" "$root_uuid" <<'PY'
import json
import os
import sys

source, destination, root_uuid = sys.argv[1:4]
def stop(message):
    print(f"cronos Timeshift setup: ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)
try:
    with open(source, "r", encoding="utf-8") as stream:
        config = json.load(stream)
except (OSError, json.JSONDecodeError) as exc:
    stop(f"cannot read the official Timeshift template: {exc}")
if not isinstance(config, dict):
    stop("the official Timeshift template must contain a JSON object")

# Use the root partition for system snapshots and never include personal files.
config["backup_device_uuid"] = root_uuid
config["parent_device_uuid"] = ""
config["do_first_run"] = "false"
config["btrfs_mode"] = "false"
config["include_btrfs_home"] = "false"
config["include_btrfs_home_for_backup"] = "false"
config["include_btrfs_home_for_restore"] = "false"
config["stop_cron_emails"] = "true"
for key in ("schedule_monthly", "schedule_weekly", "schedule_daily", "schedule_hourly", "schedule_boot"):
    config[key] = "false"
config["exclude"] = [
    "/home/***",
    "/root/***",
    "/mnt/***",
    "/media/***",
    "/run/***",
    "/dev/***",
    "/proc/***",
    "/sys/***",
    "/tmp/***",
]
config["exclude-apps"] = []
try:
    with open(destination, "w", encoding="utf-8") as stream:
        json.dump(config, stream, indent=2)
        stream.write("\n")
    os.chmod(destination, 0o600)
except OSError as exc:
    stop(f"cannot write the temporary configuration preview: {exc}")
PY

say "planned Timeshift configuration:"
printf '  Mode: RSYNC on ext4 root only\n'
printf '  Destination UUID: %s\n' "$root_uuid"
printf '  Scheduled snapshots: disabled\n'
printf '  Excluded: /home, /root, /mnt, /media, /run, /dev, /proc, /sys, /tmp\n'
printf '  Existing config: %s\n' "$CONFIG_FILE"

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no Timeshift file or system setting was changed."
  exit 0
fi

[[ "$EUID" -eq 0 ]] || fail "--apply requires root; no system file was changed."
[[ "$TEST_MODE" != "1" || "$MODE" != "apply" || "$EUID" -eq 0 ]] ||
  fail "isolated Timeshift apply tests require a root user namespace."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] || fail "--apply requires an interactive terminal; no system file was changed."
  printf '\nCreate this Timeshift configuration? Only a new file will be created; an existing file is never replaced. [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no system file was changed."; exit 0; }
fi

config_dir="$(dirname -- "$CONFIG_FILE")"
[[ ! -L "$config_dir" ]] || fail "the Timeshift configuration directory is a symlink; no file was changed."
if [[ -e "$config_dir" ]]; then
  [[ -d "$config_dir" ]] || fail "the Timeshift configuration parent is not a directory."
else
  mkdir -p -- "$config_dir"
fi
[[ ! -e "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] ||
  fail "a Timeshift configuration appeared during setup; it was preserved."
local_temp="$(mktemp "$config_dir/.timeshift.json.cronos.XXXXXXXX")" ||
  fail "could not create an atomic configuration file in $config_dir."
install -m 600 -- "$temp_config" "$local_temp"
ln -- "$local_temp" "$CONFIG_FILE" ||
  fail "could not create the Timeshift configuration without replacing another file."
rm -f -- "$local_temp"
local_temp=""

say "created the new system-only Timeshift configuration: $CONFIG_FILE"
say "no snapshot was created and no scheduler or package service was enabled."
say "Cronos will create a snapshot only after a separate, explicit update approval."
