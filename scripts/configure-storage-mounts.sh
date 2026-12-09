#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PLAN="${CRONOS_STORAGE_PLAN:-$ROOT/config/storage-mounts.local.tsv}"
FSTAB="${CRONOS_FSTAB_PATH:-/etc/fstab}"
BACKUP_ROOT="${CRONOS_STORAGE_BACKUP_ROOT:-/var/lib/cronos/backups}"
MODE="dry-run"
CONFIRM_YES=0

fail() { printf 'cronos storage setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos storage setup: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/configure-storage-mounts.sh [--dry-run | --apply [--yes]]

Default mode is read-only. --apply requires root and explicit confirmation.
Only the exact UUID/mountpoint allowlist in config/storage-mounts.local.tsv is used.
No partition, filesystem, label, data file, or mountpoint contents are changed.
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
[[ "$MODE" == apply || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."

for cmd in blkid findmnt mountpoint awk realpath find tail wc; do
  command -v "$cmd" >/dev/null 2>&1 || fail "required command missing: $cmd"
done
[[ -f "$PLAN" && ! -L "$PLAN" ]] || fail "approved storage allowlist is missing or is a symlink: $PLAN"
[[ -f "$FSTAB" && ! -L "$FSTAB" ]] || fail "fstab is missing or is a symlink: $FSTAB"

# Read exactly one allowlisted entry. No automatic discovery or device selection.
header=""
IFS= read -r header < "$PLAN" || fail "storage allowlist is empty"
[[ "$header" == $'# uuid\tmountpoint\tfstype\toptions' ]] ||
  fail "storage allowlist header is invalid."
uuid=""
mountpoint=""
fstype=""
options=""
extra=""
rows=0
while IFS=$'\t' read -r row_uuid row_mountpoint row_fstype row_options row_extra || [[ -n "${row_uuid:-}" ]]; do
  [[ -n "${row_uuid:-}" ]] || continue
  [[ "$row_uuid" == \#* ]] && continue
  rows=$((rows + 1))
  uuid="$row_uuid"
  mountpoint="$row_mountpoint"
  fstype="$row_fstype"
  options="$row_options"
  extra="$row_extra"
done < <(tail -n +2 "$PLAN")
[[ "$rows" -eq 1 ]] || fail "the allowlist must contain exactly one non-comment entry."
[[ "$uuid" =~ ^[0-9a-fA-F-]{36}$ ]] || fail "allowlisted filesystem UUID is invalid."
[[ "$mountpoint" == /mnt/* && "$mountpoint" != /mnt/ && "$mountpoint" != *$'\n'* ]] ||
  fail "mountpoint must be a dedicated path beneath /mnt."
[[ "$fstype" == ext4 ]] || fail "only the approved ext4 data filesystem is accepted."
[[ "$options" == defaults,nofail ]] || fail "mount options must be exactly defaults,nofail."
[[ -z "$extra" ]] || fail "storage allowlist has unexpected extra fields."

FSTAB_MOUNTPOINT="${mountpoint// /\\040}"
device="$(blkid -U "$uuid" 2>/dev/null || true)"
[[ -n "$device" ]] || fail "approved disk UUID is not present as a block device: $uuid"
actual_uuid="$(blkid -s UUID -o value "$device" 2>/dev/null || true)"
actual_type="$(blkid -s TYPE -o value "$device" 2>/dev/null || true)"
[[ "$actual_uuid" == "$uuid" ]] || fail "block-device UUID verification did not match the allowlist."
[[ "$actual_type" == "$fstype" ]] || fail "expected ext4 but detected '$actual_type'; no changes were made."

for system_target in / /boot; do
  system_uuid="$(findmnt --noheadings --raw --target "$system_target" --output UUID 2>/dev/null || true)"
  [[ "$system_uuid" != "$uuid" ]] || fail "refusing to mount the root or boot filesystem as a data volume."
done

mounted_targets="$(findmnt --noheadings --raw --source "$device" --output TARGET 2>/dev/null || true)"
if [[ -n "$mounted_targets" ]]; then
  while IFS= read -r target; do
    # findmnt escapes spaces as \x20 even with --raw; decode before comparing.
    normalized_target="$(printf '%b' "$target")"
    [[ -z "$normalized_target" || "$normalized_target" == "$mountpoint" ]] ||
      fail "approved data volume is already mounted elsewhere at '$normalized_target'; it will not be remounted."
  done <<< "$mounted_targets"
fi

currently_mounted=0
if mountpoint -q -- "$mountpoint"; then
  currently_mounted=1
  mounted_state="$(findmnt --noheadings --raw --mountpoint "$mountpoint" --output UUID,FSTYPE 2>/dev/null || true)"
  read -r mounted_uuid mounted_type <<< "$mounted_state"
  [[ "$mounted_uuid" == "$uuid" && "$mounted_type" == "$fstype" ]] ||
    fail "mountpoint '$mountpoint' is occupied by a different filesystem."
elif [[ -e "$mountpoint" || -L "$mountpoint" ]]; then
  [[ -d "$mountpoint" && ! -L "$mountpoint" ]] ||
    fail "mountpoint exists but is not a real directory."
  first_entry="$(find "$mountpoint" -mindepth 1 -maxdepth 1 -print -quit)"
  [[ -z "$first_entry" ]] ||
    fail "mountpoint directory is not empty; refusing to hide or alter its contents."
fi

# Detect duplicate UUID or mountpoint entries, and preserve existing user edits.
existing="$(awk -v id="UUID=$uuid" -v target="$mountpoint" '
  /^[[:space:]]*#/ || NF < 2 { next }
  {
    path = $2
    gsub(/\\040/, " ", path)
    if ($1 == id || path == target) print
  }
' "$FSTAB")"
fstab_action="add"
if [[ -n "$existing" ]]; then
  [[ "$(printf '%s\n' "$existing" | wc -l)" -eq 1 ]] ||
    fail "multiple fstab entries refer to this UUID or mountpoint."
  read -r existing_uuid existing_target existing_type existing_options existing_dump existing_pass <<< "$existing"
  [[ "$existing_uuid" == "UUID=$uuid" ]] ||
    fail "existing mountpoint uses source ${existing_uuid}; expected UUID=${uuid}; fstab entry preserved."
  [[ "$existing_target" == "$FSTAB_MOUNTPOINT" ]] ||
    fail "existing approved UUID uses mountpoint ${existing_target}; expected ${FSTAB_MOUNTPOINT}; fstab entry preserved."
  [[ "$existing_type" == "$fstype" ]] ||
    fail "existing approved UUID uses filesystem ${existing_type}; expected ${fstype}; fstab entry preserved."
  IFS=, read -r -a existing_option_list <<< "$existing_options"
  declare -A existing_option_set=()
  for existing_option in "${existing_option_list[@]}"; do
    existing_option_set["$existing_option"]=1
  done
  [[ -n "${existing_option_set[defaults]+x}" && -n "${existing_option_set[nofail]+x}" ]] ||
    fail "existing approved UUID must retain defaults,nofail; found options ${existing_options}; fstab entry preserved."
  for forbidden_option in ro noauto noexec; do
    [[ -z "${existing_option_set[$forbidden_option]+x}" ]] ||
      fail "existing approved UUID includes incompatible option ${forbidden_option}; fstab entry preserved."
  done
  fstab_action="already-configured"
fi

say "Verified device: $device ($fstype, UUID $uuid)"
say "Target: $mountpoint"
say "Options: $options"
say "fstab action: $fstab_action"
if [[ "$currently_mounted" -eq 1 ]]; then
  say "mount action: already mounted"
else
  say "mount action: mount after applying fstab"
fi
if [[ "$MODE" == dry-run ]]; then
  if [[ "$fstab_action" == add ]]; then
    say "DRY RUN: would add 'UUID=$uuid $FSTAB_MOUNTPOINT $fstype $options 0 2' to $FSTAB"
  fi
  say "DRY RUN: no directory, fstab, backup, filesystem, or mount state was changed."
  exit 0
fi

[[ "$EUID" -eq 0 ]] || fail "--apply must run as root."
[[ "$CONFIRM_YES" -eq 1 ]] || {
  [[ -t 0 ]] || fail "--apply requires an interactive confirmation or --yes."
  printf 'Add the non-destructive nofail data-disk mount entry? [yes/NO] '
  IFS= read -r answer
  [[ "$answer" == yes ]] || { say "cancelled; no changes were made."; exit 0; }
}
for cmd in cp chmod chown mkdir mktemp mv mount date flock; do
  command -v "$cmd" >/dev/null 2>&1 || fail "required apply command missing: $cmd"
done

mkdir -p -- "$(dirname -- "$BACKUP_ROOT")"
mkdir -p -- "$BACKUP_ROOT"
chmod 700 -- "$BACKUP_ROOT"
exec {lock_fd}>"${CRONOS_STORAGE_LOCK:-/run/lock/cronos-storage-mounts.lock}"
flock -n "$lock_fd" || fail "another cronos storage transaction is running."

backup=""
temp_fstab=""
if [[ "$fstab_action" == add ]]; then
  backup="$BACKUP_ROOT/fstab-before-storage-$(date -u +%Y%m%dT%H%M%SZ)-$$"
  cp -a -- "$FSTAB" "$backup"
  chmod 600 -- "$backup"
  temp_fstab="$(mktemp "$(dirname -- "$FSTAB")/.fstab.cronos.XXXXXXXX")"
  cp -a -- "$FSTAB" "$temp_fstab"
  printf '\nUUID=%s %s %s %s 0 2\n' "$uuid" "$FSTAB_MOUNTPOINT" "$fstype" "$options" >> "$temp_fstab"
  chmod --reference="$FSTAB" "$temp_fstab"
  chown --reference="$FSTAB" "$temp_fstab"
fi

if [[ ! -d "$mountpoint" ]]; then
  mkdir -p -- "$mountpoint"
fi
if [[ "$fstab_action" == add ]]; then
  mv -T -- "$temp_fstab" "$FSTAB"
  temp_fstab=""
  say "fstab updated; prior copy saved at $backup"
fi

if [[ "$currently_mounted" -eq 0 ]]; then
  if mount "$mountpoint"; then
    mounted_state="$(findmnt --noheadings --raw --mountpoint "$mountpoint" --output UUID,FSTYPE 2>/dev/null || true)"
    read -r mounted_uuid mounted_type <<< "$mounted_state"
    [[ "$mounted_uuid" == "$uuid" && "$mounted_type" == "$fstype" ]] ||
      fail "mount command returned success, but the mounted UUID/type did not verify."
    say "data volume mounted and verified."
  else
    say "WARNING: mount did not complete now; the fstab entry is retained with nofail for a later boot."
  fi
else
  say "approved data volume was already mounted and verified."
fi

[[ -z "$temp_fstab" || ! -e "$temp_fstab" ]] || rm -f -- "$temp_fstab"
say "storage setup finished without formatting or modifying existing data."
