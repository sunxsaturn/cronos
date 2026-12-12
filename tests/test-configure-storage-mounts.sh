#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-storage-mounts.sh"
PYTHON_SCRIPT="$ROOT/scripts/configure-storage-mounts.py"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Storage mount test: FAIL: %s\n' "$*" >&2; exit 1; }
assert_contains() { grep -Fq -- "$2" "$1" || fail "$3"; }

[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user; tests must not need root"
command -v python >/dev/null 2>&1 || fail "the official Python runtime is required"

BIN="$TMP/bin"
MOUNT_ROOT="$TMP/mnt"
FSTAB="$TMP/fstab"
BACKUPS="$TMP/backups"
LOCK="$TMP/run/lock/cronos-storage-mounts.lock"
LSBLK_JSON="$TMP/lsblk.json"
MOUNT_MAP="$TMP/mount-map.tsv"
MOUNTS="$TMP/mounts.tsv"
MOUNT_LOG="$TMP/mount.log"
SYSTEMCTL_LOG="$TMP/systemctl.log"
DATA_UUID="17245c0f-83b2-4f51-ae23-fedac9c1c7c0"
NTFS_UUID="11111111-2222-3333-4444-555555555555"
EXFAT_UUID="22222222-3333-4444-5555-666666666666"
EXFAT_MOUNT="$MOUNT_ROOT/cronos/Portable-${EXFAT_UUID//-/}"
PROJECTS_UUID="aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
EXISTING_UUID="99999999-8888-7777-6666-555555555555"
GAMES_MOUNT="$MOUNT_ROOT/cronos/Games-Disk-${NTFS_UUID//-/}"
PROJECTS_MOUNT="$MOUNT_ROOT/cronos/Projects-${PROJECTS_UUID//-/}"
COLLISION_UUID="bbbbbbbb-cccc-dddd-eeee-ffffffffffff"
COLLISION_MOUNT="$MOUNT_ROOT/cronos/Collision-${COLLISION_UUID//-/}"
LVM_UUID="dddddddd-eeee-ffff-0000-111111111111"
WHOLE_DISK_UUID="eeeeeeee-ffff-0000-1111-222222222222"
LVM_MOUNT="$MOUNT_ROOT/cronos/VM-Storage-${LVM_UUID//-/}"
WHOLE_DISK_MOUNT="$MOUNT_ROOT/cronos/Archive-Disk-${WHOLE_DISK_UUID//-/}"

mkdir -p "$BIN" "$MOUNT_ROOT/SSD SATA" "$COLLISION_MOUNT" "$TMP/run/lock"
: > "$MOUNTS"
: > "$MOUNT_LOG"
: > "$SYSTEMCTL_LOG"

cat > "$LSBLK_JSON" <<JSON
{
  "blockdevices": [
    {"path":"/dev/nvme0n1","type":"disk","children":[
      {"path":"/dev/nvme0n1p1","type":"part","fstype":"ext4","uuid":"root-uuid-1111","ro":false,"rm":false,"tran":"nvme","mountpoints":["/"]},
      {"path":"/dev/nvme0n1p2","type":"part","fstype":"vfat","uuid":"boot-uuid-1111","ro":false,"rm":false,"tran":"nvme","parttype":"c12a7328-f81f-11d2-ba4b-00a0c93ec93b","mountpoints":["/boot"]}
    ]},
    {"path":"/dev/sda","type":"disk","children":[
      {"path":"/dev/sda1","type":"part","fstype":"ext4","uuid":"$DATA_UUID","label":"SSD SATA","ro":false,"rm":false,"tran":"sata","mountpoints":["$MOUNT_ROOT/SSD SATA"]}
    ]},
    {"path":"/dev/sdb","type":"disk","children":[
      {"path":"/dev/sdb1","type":"part","fstype":"ntfs","uuid":"$NTFS_UUID","label":"Games Disk","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sdk","type":"disk","children":[
      {"path":"/dev/sdk1","type":"part","fstype":"exfat","uuid":"$EXFAT_UUID","label":"Portable","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sdc","type":"disk","rm":true,"tran":"usb","children":[
      {"path":"/dev/sdc1","type":"part","fstype":"exfat","uuid":"usb-uuid-1111","label":"USB Disk","ro":false,"rm":false,"tran":"","mountpoints":[]}
    ]},
    {"path":"/dev/sdd","type":"disk","children":[
      {"path":"/dev/sdd1","type":"part","fstype":"crypto_LUKS","uuid":"luks-uuid-1111","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sde","type":"disk","ro":true,"children":[
      {"path":"/dev/sde1","type":"part","fstype":"ext4","uuid":"readonly-uuid-1111","label":"Read Only","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sdf","type":"disk","children":[
      {"path":"/dev/sdf1","type":"part","fstype":"ext4","uuid":"home-uuid-1111","label":"Home","ro":false,"rm":false,"tran":"sata","mountpoints":["/home"]}
    ]},
    {"path":"/dev/sdg","type":"disk","children":[
      {"path":"/dev/sdg1","type":"part","fstype":"ext4","uuid":"$EXISTING_UUID","label":"Existing","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sdh","type":"disk","children":[
      {"path":"/dev/sdh1","type":"part","fstype":"ext4","uuid":"$PROJECTS_UUID","label":"Projects","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sdi","type":"disk","children":[
      {"path":"/dev/sdi1","type":"part","fstype":"ext4","uuid":"$COLLISION_UUID","label":"Collision","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
    ]},
    {"path":"/dev/sdj","type":"disk","children":[
      {"path":"/dev/sdj1","type":"part","fstype":"ext4","uuid":"cccccccc-dddd-eeee-ffff-000000000000","label":"Collision Holder","ro":false,"rm":false,"tran":"sata","mountpoints":["$COLLISION_MOUNT"]}
    ]},
    {"path":"/dev/mapper/vgdata-lvstorage","type":"lvm","fstype":"ext4","uuid":"$LVM_UUID","label":"VM Storage","ro":false,"rm":false,"mountpoints":[]},
    {"path":"/dev/sdq","type":"disk","fstype":"btrfs","uuid":"$WHOLE_DISK_UUID","label":"Archive Disk","ro":false,"rm":false,"tran":"sata","mountpoints":[]}
  ]
}
JSON

cat > "$FSTAB" <<FSTAB
# <file system> <dir> <type> <options> <dump> <pass>
UUID=root-uuid-1111 / ext4 defaults 0 1
UUID=boot-uuid-1111 /boot vfat defaults 0 2
UUID=$DATA_UUID $MOUNT_ROOT/SSD\040SATA ext4 defaults,nofail,x-systemd.device-timeout=10s,noatime 0 2
UUID=$EXISTING_UUID $MOUNT_ROOT/Existing ext4 defaults,noauto,x-systemd.automount 0 2
FSTAB
cp "$FSTAB" "$TMP/fstab.original"

cat > "$MOUNT_MAP" <<MAP
$NTFS_UUID	$GAMES_MOUNT
$PROJECTS_UUID	$PROJECTS_MOUNT
$LVM_UUID	$LVM_MOUNT
$WHOLE_DISK_UUID	$WHOLE_DISK_MOUNT
$EXFAT_UUID	$EXFAT_MOUNT
MAP

[[ "$(awk -F '\t' 'NF == 2 { count++ } END { print count+0 }' "$MOUNT_MAP")" -eq 5 ]] || fail "mock mount map must contain five tab-separated entries"

cat > "$BIN/lsblk" <<'MOCK'
#!/usr/bin/env bash
cat "$MOCK_LSBLK_JSON"
MOCK

cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
target=""
while (($#)); do
  case "$1" in
    --target) target="$2"; shift 2 ;;
    *) shift ;;
  esac
done
awk -F '\t' -v target="$target" '$1 == target { print $2; found=1 } END { if (!found) exit 1 }' "$MOCK_MOUNTS"
MOCK

cat > "$BIN/mount" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$MOCK_MOUNT_FAIL" != 1 ]] || exit 32
target=""
while (($#)); do
  case "$1" in
    --target) target="$2"; shift 2 ;;
    *) shift ;;
  esac
done
uuid="$(awk -F '\t' -v target="$target" '$2 == target { print $1; found=1 } END { if (!found) exit 1 }' "$MOCK_MOUNT_MAP")"
printf '%s\t%s\n' "$target" "$uuid" >> "$MOCK_MOUNTS"
printf '%s\n' "$target" >> "$MOCK_MOUNT_LOG"
MOCK

cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$MOCK_SYSTEMCTL_LOG"
[[ "${MOCK_SYSTEMCTL_FAIL:-0}" != 1 ]]
MOCK

chmod +x "$BIN/lsblk" "$BIN/findmnt" "$BIN/mount" "$BIN/systemctl"

export CRONOS_STORAGE_TEST_MODE=1
export CRONOS_STORAGE_FSTAB_PATH="$FSTAB"
export CRONOS_STORAGE_MOUNT_ROOT="$MOUNT_ROOT"
export CRONOS_STORAGE_BACKUP_ROOT="$BACKUPS"
export CRONOS_STORAGE_LOCK_PATH="$LOCK"
export CRONOS_STORAGE_LSBLK="$BIN/lsblk"
export CRONOS_STORAGE_FINDMNT="$BIN/findmnt"
export CRONOS_STORAGE_MOUNT="$BIN/mount"
export CRONOS_STORAGE_SYSTEMCTL="$BIN/systemctl"
export CRONOS_STORAGE_TEST_UID="$(id -u)"
export CRONOS_STORAGE_TEST_GID="$(id -g)"
export MOCK_LSBLK_JSON="$LSBLK_JSON"
export MOCK_MOUNTS="$MOUNTS"
export MOCK_MOUNT_MAP="$MOUNT_MAP"
export MOCK_MOUNT_LOG="$MOUNT_LOG"
export MOCK_SYSTEMCTL_LOG="$SYSTEMCTL_LOG"
export MOCK_MOUNT_FAIL=0
export MOCK_SYSTEMCTL_FAIL=0

if env -u CRONOS_STORAGE_TEST_MODE -u CRONOS_INSTALLER_APPROVED "$SCRIPT" --apply --yes > "$TMP/unapproved-yes.log" 2>&1; then
  fail "production --yes was accepted outside an approved installer transaction"
fi
assert_contains "$TMP/unapproved-yes.log" "--yes is reserved for the top-level installer" "production apply approval gate was not enforced"
printf 'PASS: unattended storage apply is restricted to an approved top-level installer\n'

"$SCRIPT" --dry-run > "$TMP/dry-run.log"
assert_contains "$TMP/dry-run.log" "UUID=$NTFS_UUID" "dry-run omitted an unmounted NTFS volume"
assert_contains "$TMP/dry-run.log" "UUID=$EXFAT_UUID" "dry-run omitted an unmounted fixed exFAT volume"
assert_contains "$TMP/dry-run.log" "UUID=$PROJECTS_UUID" "dry-run omitted an unmounted ext4 volume"
assert_contains "$TMP/dry-run.log" "UUID=$LVM_UUID" "dry-run omitted an LVM logical volume"
assert_contains "$TMP/dry-run.log" "UUID=$WHOLE_DISK_UUID" "dry-run omitted a filesystem on a whole disk"
assert_contains "$TMP/dry-run.log" "already configured at $MOUNT_ROOT/SSD SATA with boot-safe options" "existing data SSD fstab entry was not preserved"
assert_contains "$TMP/dry-run.log" "UPDATE /dev/sdg1: existing data-drive entry at $MOUNT_ROOT/Existing will mount automatically at boot" "an existing data-drive entry with noauto/automount was not normalized"
assert_contains "$TMP/dry-run.log" "defaults,nofail,x-systemd.device-timeout=10s" "dry-run did not plan boot-safe options for the existing data-drive entry"
assert_contains "$TMP/dry-run.log" "removable device is handled by UDisks2/Thunar" "removable USB device was not excluded from boot mounts"
assert_contains "$TMP/dry-run.log" "SKIP /dev/sde1: block device is read-only" "a partition did not inherit its physical disk's read-only state"
if grep -Fq "UUID=readonly-uuid-1111" "$TMP/dry-run.log"; then
  fail "read-only child partition appeared in the writable boot-mount plan"
fi
assert_contains "$TMP/dry-run.log" "unsupported/non-data filesystem crypto_luks" "encrypted volume was not reported for manual handling"
assert_contains "$TMP/dry-run.log" "already mounted at /home" "existing system mount was not preserved"
assert_contains "$TMP/dry-run.log" "target $COLLISION_MOUNT is already mounted" "an occupied mountpoint was not detected"
cmp -s "$FSTAB" "$TMP/fstab.original" || fail "dry-run modified fstab"
[[ ! -e "$GAMES_MOUNT" && ! -e "$PROJECTS_MOUNT" && ! -e "$LVM_MOUNT" && ! -e "$WHOLE_DISK_MOUNT" && ! -e "$EXFAT_MOUNT" ]] || fail "dry-run created new mountpoint directories"
[[ ! -e "$BACKUPS" ]] || fail "dry-run created backups"
[[ ! -s "$MOUNT_LOG" ]] || fail "dry-run attempted to mount a filesystem"
printf 'PASS: dry-run discovers fixed local data volumes without changing the host\n'

# A non-empty directory must never be hidden beneath a newly-mounted volume.
mkdir -p "$GAMES_MOUNT"
printf 'preserve this file\n' > "$GAMES_MOUNT/keep.txt"
if "$SCRIPT" --apply --yes > "$TMP/nonempty.log" 2>&1; then
  fail "non-empty mountpoint was accepted"
fi
cmp -s "$FSTAB" "$TMP/fstab.original" || fail "non-empty mountpoint changed fstab"
[[ -f "$GAMES_MOUNT/keep.txt" ]] || fail "non-empty mountpoint contents were changed"
rm -rf "$GAMES_MOUNT"
printf 'PASS: existing files beneath planned mountpoints are preserved\n'

# A failed systemd reload must restore fstab and remove newly-created empty directories.
export MOCK_SYSTEMCTL_FAIL=1
if "$SCRIPT" --apply --yes > "$TMP/reload-failure.log" 2>&1; then
  fail "systemd reload failure unexpectedly succeeded"
fi
cmp -s "$FSTAB" "$TMP/fstab.original" || fail "systemd reload failure did not restore fstab"
[[ ! -e "$GAMES_MOUNT" && ! -e "$PROJECTS_MOUNT" && ! -e "$LVM_MOUNT" && ! -e "$WHOLE_DISK_MOUNT" && ! -e "$EXFAT_MOUNT" ]] || fail "systemd reload failure left empty mountpoint directories"
export MOCK_SYSTEMCTL_FAIL=0
rm -rf "$BACKUPS"
printf 'PASS: failed systemd reload restores fstab and cleans up new directories\n'

(umask 077; "$SCRIPT" --apply --yes > "$TMP/apply.log")
assert_contains "$TMP/apply.log" "MOUNTED $GAMES_MOUNT" "NTFS volume was not mounted and verified"
assert_contains "$TMP/apply.log" "MOUNTED $PROJECTS_MOUNT" "ext4 volume was not mounted and verified"
assert_contains "$TMP/apply.log" "MOUNTED $LVM_MOUNT" "LVM logical volume was not mounted and verified"
assert_contains "$TMP/apply.log" "MOUNTED $WHOLE_DISK_MOUNT" "whole-disk filesystem was not mounted and verified"
assert_contains "$TMP/apply.log" "MOUNTED $EXFAT_MOUNT" "fixed exFAT filesystem was not mounted and verified"
assert_contains "$FSTAB" "UUID=$NTFS_UUID $GAMES_MOUNT ntfs3 defaults,rw,nofail,x-systemd.device-timeout=10s,uid=$(id -u),gid=$(id -g),umask=022 0 0" "NTFS fstab line or user ownership options were wrong"
assert_contains "$FSTAB" "UUID=$EXFAT_UUID $EXFAT_MOUNT exfat defaults,rw,nofail,x-systemd.device-timeout=10s,uid=$(id -u),gid=$(id -g),umask=022 0 0" "exFAT must not invoke an uninstalled boot-time fsck helper"
assert_contains "$FSTAB" "UUID=$EXISTING_UUID $MOUNT_ROOT/Existing ext4 defaults,nofail,x-systemd.device-timeout=10s 0 2" "existing noauto/automount data entry was not converted to a boot mount"
assert_contains "$FSTAB" "UUID=$PROJECTS_UUID $PROJECTS_MOUNT ext4 defaults,rw,nofail,x-systemd.device-timeout=10s 0 2" "ext4 fstab line was wrong"
[[ -d "$GAMES_MOUNT" && -d "$PROJECTS_MOUNT" ]] || fail "mountpoint directories were not created"
[[ "$(stat -c '%a' "$MOUNT_ROOT/cronos")" == 755 ]] || fail "Cronos mount namespace must remain traversable despite a restrictive installer umask"
[[ -s "$SYSTEMCTL_LOG" ]] || fail "systemd manager was not reloaded after fstab changes"
[[ "$(find "$BACKUPS" -maxdepth 1 -type f -name 'fstab-before-storage-*' | wc -l)" -eq 1 ]] || fail "the original fstab was not backed up"
[[ "$(wc -l < "$MOUNT_LOG")" -eq 5 ]] || fail "the expected filesystems were not mounted exactly once"
printf 'PASS: apply writes UUID-based entries, private backup, and verified mounts\n'

before="$(find "$BACKUPS" -maxdepth 1 -type f -name 'fstab-before-storage-*' | wc -l)"
chmod 700 "$MOUNT_ROOT/cronos"
"$SCRIPT" --apply --yes > "$TMP/repeat.log"
assert_contains "$TMP/repeat.log" "no eligible fixed local data filesystem needs a new fstab entry" "repeat apply was not idempotent"
assert_contains "$TMP/repeat.log" "restored Cronos mount namespace access" "repeat apply did not repair restrictive permissions on the existing mount namespace"
[[ "$(stat -c '%a' "$MOUNT_ROOT/cronos")" == 755 ]] || fail "repeat apply did not repair the existing Cronos mount namespace permissions"
after="$(find "$BACKUPS" -maxdepth 1 -type f -name 'fstab-before-storage-*' | wc -l)"
[[ "$before" -eq "$after" ]] || fail "repeat apply made a redundant backup"
[[ "$(wc -l < "$MOUNT_LOG")" -eq 5 ]] || fail "repeat apply remounted existing entries"
printf 'PASS: repeat apply is idempotent and preserves existing mount entries\n'

# Mount failure must not remove a safe nofail fstab entry.
cp "$TMP/fstab.original" "$FSTAB"
: > "$MOUNTS"
: > "$MOUNT_LOG"
export MOCK_MOUNT_FAIL=1
"$SCRIPT" --apply --yes > "$TMP/mount-failure.log"
assert_contains "$TMP/mount-failure.log" "recorded with nofail but could not be mounted now" "mount failure was not reported"
assert_contains "$FSTAB" "UUID=$NTFS_UUID" "a failed immediate mount incorrectly removed its boot entry"
printf 'PASS: unavailable filesystems retain nofail boot entries without blocking the transaction\n'

# A malicious mounted path outside the mount root must not become a new target.
sed 's#'"$MOUNT_ROOT"'/SSD SATA#/mnt/../../etc#' "$LSBLK_JSON" > "$TMP/unsafe.json"
cp "$LSBLK_JSON" "$TMP/safe.json"
cp "$TMP/unsafe.json" "$LSBLK_JSON"
cp "$TMP/fstab.original" "$FSTAB"
"$SCRIPT" --dry-run > "$TMP/unsafe.log"
assert_contains "$TMP/unsafe.log" "already mounted at /mnt/../../etc" "an out-of-root existing mountpoint was not left alone"
cmp -s "$FSTAB" "$TMP/fstab.original" || fail "unsafe inventory changed fstab"
cp "$TMP/safe.json" "$LSBLK_JSON"

printf '\nStorage mount tests: PASS\n'
