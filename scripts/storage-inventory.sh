#!/usr/bin/env bash
set -Eeuo pipefail
command -v lsblk >/dev/null 2>&1 || {
  printf 'Storage inventory requires lsblk (util-linux).\n' >&2
  exit 127
}
printf '%s\n' '=== BLOCK DEVICES AND FILESYSTEM IDENTIFIERS (read-only) ==='
lsblk --json --output NAME,PATH,TYPE,SIZE,FSTYPE,LABEL,UUID,PARTUUID,RO,MOUNTPOINTS,MODEL
printf '\n%s\n' '=== CURRENT REAL MOUNTS ==='
if command -v findmnt >/dev/null 2>&1; then
  findmnt --real --list --output SOURCE,TARGET,FSTYPE,OPTIONS || true
else
  printf 'findmnt is unavailable; mount table not expanded.\n'
fi
printf '\n%s\n' '=== ACTIVE SWAP ==='
if command -v swapon >/dev/null 2>&1; then
  swapon --show --output NAME,TYPE,SIZE,USED,PRIO || true
else
  printf 'swapon is unavailable; swap table not expanded.\n'
fi
printf '\nNo filesystem, partition, label, mount point, or file was changed.\n'
printf 'This inventory does not select or mount any device. A separate reviewed mount plan is required.\n'
