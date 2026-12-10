#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
fail() { printf 'cronos update: %s\n' "$*" >&2; exit 1; }
note() { printf '\n== %s ==\n' "$*"; }

[[ "$EUID" -ne 0 ]] || fail "run from your desktop account, not as root."
[[ -t 0 && -t 1 && -r /dev/tty ]] || fail "an interactive terminal is required; no update was attempted."
[[ -n "$HOME" && -d "$HOME" ]] || fail "HOME must exist."

PACMAN="$(command -v "${CRONOS_UPDATE_PACMAN:-pacman}")" || fail "pacman is unavailable."
PACMAN_CONF="$(command -v "${CRONOS_UPDATE_PACMAN_CONF:-pacman-conf}")" || fail "pacman-conf is unavailable."
CHECKUPDATES="$(command -v "${CRONOS_UPDATE_CHECKUPDATES:-checkupdates}")" || fail "checkupdates is unavailable; install pacman-contrib."
TIMESHIFT="$(command -v "${CRONOS_UPDATE_TIMESHIFT:-timeshift}")" || fail "Timeshift is unavailable."
SUDO="$(command -v "${CRONOS_UPDATE_SUDO:-sudo}")" || fail "sudo is unavailable."
FINDMNT="$(command -v "${CRONOS_UPDATE_FINDMNT:-findmnt}")" || fail "findmnt is unavailable."
DF="$(command -v "${CRONOS_UPDATE_DF:-df}")" || fail "df is unavailable."
PYTHON="$(command -v "${CRONOS_UPDATE_PYTHON:-python3}")" || fail "python3 is unavailable."
for utility in flock mkdir chmod realpath grep awk tr tee; do
  command -v "$utility" >/dev/null 2>&1 || fail "required command '$utility' is missing."
done

[[ -r /etc/os-release ]] || fail "cannot verify the operating system."
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-}" == arch ]] || fail "full pacman upgrades are supported only on Arch Linux."

HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME and was refused." ;; esac
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos")"
case "$STATE_ROOT/" in "$HOME_REAL/"*) ;; *) fail "Cronos update state resolves outside HOME and was refused." ;; esac
mkdir -p -- "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
exec {lock_fd}>"$STATE_ROOT/update.lock"
flock -n "$lock_fd" || fail "another Cronos update transaction is already running."
LOG_FILE="$STATE_ROOT/update.log"
: >> "$LOG_FILE"
chmod 600 -- "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1

DB_LOCK="${CRONOS_UPDATE_DB_LOCK:-/var/lib/pacman/db.lck}"
[[ ! -e "$DB_LOCK" && ! -L "$DB_LOCK" ]] || fail "the pacman database is locked by another package operation."

note "Checking official repositories and package database"
repo_list="$("$PACMAN_CONF" --repo-list 2>&1)" || fail "cannot read enabled pacman repositories: $repo_list"
[[ "$repo_list" == $'core\nextra\nmultilib' ]] ||
  fail "only official core, extra and multilib repositories may be enabled; found: $(tr '\n' ',' <<< "$repo_list")."
"$PACMAN" --database --check || fail "the installed package database has dependency errors; resolve them before updating."

root_fstype="$("$FINDMNT" -n -o FSTYPE -T / 2>/dev/null)" || fail "cannot determine the root filesystem type."
root_uuid="$("$FINDMNT" -n -o UUID -T / 2>/dev/null)" || fail "cannot determine the root filesystem UUID."
[[ "$root_fstype" == ext4 ]] || fail "system snapshots require the approved ext4 root filesystem; found '$root_fstype'."
[[ "$root_uuid" =~ ^[[:alnum:]-]+$ ]] || fail "the root filesystem UUID is unavailable or invalid."

TIMESHIFT_CONFIG="${CRONOS_UPDATE_TIMESHIFT_CONFIG:-/etc/timeshift/timeshift.json}"
[[ -f "$TIMESHIFT_CONFIG" && ! -L "$TIMESHIFT_CONFIG" && -r "$TIMESHIFT_CONFIG" ]] ||
  fail "Timeshift is not initialized with a regular, readable configuration at $TIMESHIFT_CONFIG."

if ! "$PYTHON" - "$TIMESHIFT_CONFIG" "$root_uuid" <<'PY'
import json
import sys

path, root_uuid = sys.argv[1:3]

def stop(message):
    print(f"cronos update: unsafe Timeshift configuration: {message}", file=sys.stderr)
    raise SystemExit(1)

try:
    with open(path, "r", encoding="utf-8") as handle:
        config = json.load(handle)
except (OSError, json.JSONDecodeError) as exc:
    stop(f"cannot parse {path}: {exc}")

def enabled(key):
    return str(config.get(key, False)).strip().lower() in {"true", "1", "yes"}

if "do_first_run" not in config or "btrfs_mode" not in config:
    stop("Timeshift mode and first-run state must be explicitly configured.")
if enabled("do_first_run"):
    stop("Timeshift first-run setup is incomplete.")
if enabled("btrfs_mode"):
    stop("Btrfs mode is not valid for the ext4 root filesystem.")
if enabled("include_btrfs_home_for_backup") or enabled("include_btrfs_home"):
    stop("Timeshift is configured to include home data.")
if config.get("backup_device_uuid") != root_uuid:
    stop("the snapshot destination must be the root filesystem UUID; the data SSD must never be used.")

rules = config.get("exclude")
if not isinstance(rules, list) or not all(isinstance(rule, str) for rule in rules):
    stop("the exclusion list is missing or malformed.")
normalized = {rule.strip() for rule in rules}
required = {
    "all user homes": {"/home/***", "/home/**", "/home/*/**", "/home/*/***"},
    "root home": {"/root/***", "/root/**"},
    "mounted data volumes": {"/mnt/***", "/mnt/**"},
    "removable media": {"/media/***", "/media/**"},
}
missing = [name for name, alternatives in required.items() if not (alternatives & normalized)]
if missing:
    stop("Timeshift must explicitly exclude " + ", ".join(missing))
for rule in rules:
    entry = rule.strip()
    if entry.startswith("+"):
        included = entry[1:].strip()
        if any(included == base or included.startswith(base + "/") for base in ("/home", "/root", "/mnt", "/media")):
            stop("a positive include rule would capture personal data or an external volume: " + entry)

print("Timeshift safety verified: ext4 root UUID, RSYNC mode, no home/root data, and no /mnt or /media volumes.")
PY
then
  fail "Timeshift must be safely configured before an update; no snapshot or package operation was attempted."
fi

note "Checking free space and update readiness"
MIN_FREE_KIB="${CRONOS_UPDATE_MIN_FREE_KIB:-5242880}"
[[ "$MIN_FREE_KIB" =~ ^[0-9]+$ ]] || fail "the minimum free-space threshold is invalid."
available="$("$DF" -Pk / 2>/dev/null | awk 'NR == 2 { print $4 }')"
[[ "$available" =~ ^[0-9]+$ ]] || fail "cannot determine free space on the root filesystem."
(( available >= MIN_FREE_KIB )) || fail "only $available KiB is free on root; at least $MIN_FREE_KIB KiB is required."

updates=""
set +e
updates="$("$CHECKUPDATES" --nocolor 2>&1)"
check_status=$?
set -e
case "$check_status" in
  0) [[ -n "$updates" ]] || { printf 'No package updates are available.\n'; exit 0; } ;;
  2) printf 'No package updates are available.\n'; exit 0 ;;
  *) fail "checkupdates could not safely verify repository state (exit $check_status): $updates" ;;
esac

printf '%s\n' "$updates"
printf '\nThis is a FULL Arch Linux system upgrade. Partial upgrades are never performed.\n'
printf 'A Timeshift system snapshot will be written to the ext4 root disk only.\n'
printf 'Personal home directories and /mnt and /media volumes are explicitly excluded.\n'
printf 'System snapshots do not back up personal files.\n\n'

read -r -p "Create the system snapshot and apply the full upgrade now? [y/N] " answer </dev/tty ||
  fail "could not read explicit update approval."
case "${answer,,}" in y|yes) ;; *) printf 'Update cancelled. No snapshot or package upgrade was started.\n'; exit 0 ;; esac

note "Authenticating for the approved system transaction"
"$SUDO" -v || fail "privilege authentication was cancelled; no snapshot or upgrade was started."
[[ ! -e "$DB_LOCK" && ! -L "$DB_LOCK" ]] || fail "the pacman database became locked before the transaction."

note "Creating the required pre-update system snapshot"
snapshot_log="$("$SUDO" "$TIMESHIFT" --create --rsync --snapshot-device "$root_uuid" \
  --tags O --comments "Before Cronos system update" --scripted 2>&1)" ||
  { printf '%s\n' "$snapshot_log" >&2; fail "Timeshift could not create the pre-update system snapshot; the upgrade was not started."; }
printf '%s\n' "$snapshot_log"
grep -Eiq 'snapshot.*saved successfully|saved successfully' <<< "$snapshot_log" ||
  fail "Timeshift did not confirm that the snapshot was saved; the upgrade was not started."
[[ ! -e "$DB_LOCK" && ! -L "$DB_LOCK" ]] || fail "the pacman database became locked while the snapshot was being created."
available_after_snapshot="$("$DF" -Pk / 2>/dev/null | awk 'NR == 2 { print $4 }')"
[[ "$available_after_snapshot" =~ ^[0-9]+$ ]] || fail "cannot recheck free space after the snapshot."
(( available_after_snapshot >= MIN_FREE_KIB )) || fail "the pre-update snapshot left less than the required free space; no package upgrade was started."

note "Applying the full official Arch upgrade"
printf 'Running pacman -Syu --needed. Review pacman prompts and transaction details carefully.\n'
"$SUDO" "$PACMAN" --sync --refresh --sysupgrade --needed ||
  fail "the full system upgrade failed. Resolve pacman errors before any further package operation; no reboot was attempted."

printf '\nCronos system update completed successfully. No reboot was initiated.\n'
printf 'Use the DMS notification/settings screen to review any recommended restart.\n'
