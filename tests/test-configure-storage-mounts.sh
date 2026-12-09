#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-storage-mounts.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
BIN="$TMP/bin"
PLAN="$TMP/storage.tsv"
FSTAB="$TMP/fstab"
MOUNTPOINT="/mnt/cronos test-data"
mkdir -p "$BIN"

fail() { printf 'Storage mount test: FAIL: %s\n' "$*" >&2; exit 1; }

{
  printf '# uuid\tmountpoint\tfstype\toptions\n'
  printf '%s\t%s\t%s\t%s\n' '17245c0f-83b2-4f51-ae23-fedac9c1c7c0' "$MOUNTPOINT" 'ext4' 'defaults,nofail'
} > "$PLAN"
cat > "$FSTAB" <<'FSTAB'
# <file system> <dir> <type> <options> <dump> <pass>
UUID=root-volume / ext4 defaults 0 1
UUID=boot-volume /boot vfat defaults 0 2
FSTAB
cp "$FSTAB" "$TMP/fstab.original"

cat > "$BIN/blkid" <<'BLKID'
#!/usr/bin/env bash
set -Eeuo pipefail
case "${1:-}" in
  -U)
    [[ "${MOCK_DEVICE_PRESENT:-1}" == 1 ]] || exit 2
    printf '/dev/mock-sata\n'
    ;;
  -s)
    case "${2:-}" in
      UUID) printf '%s\n' "${MOCK_UUID:-17245c0f-83b2-4f51-ae23-fedac9c1c7c0}" ;;
      TYPE) printf '%s\n' "${MOCK_TYPE:-ext4}" ;;
      *) exit 2 ;;
    esac
    ;;
  *) exit 2 ;;
esac
BLKID

cat > "$BIN/findmnt" <<'FINDMNT'
#!/usr/bin/env bash
set -Eeuo pipefail
args="$*"
case "$args" in
  *"--target / --output UUID"*) printf '%s\n' "${MOCK_ROOT_UUID:-root-volume}" ;;
  *"--target /boot --output UUID"*) printf '%s\n' "${MOCK_BOOT_UUID:-boot-volume}" ;;
  *"--source /dev/mock-sata --output TARGET"*) printf '%s\n' "${MOCK_OTHER_TARGETS:-}" ;;
  *"--mountpoint "*"--output UUID,FSTYPE"*) printf '%s\n' "${MOCK_MOUNTED_STATE:-}" ;;
  *) exit 0 ;;
esac
FINDMNT

cat > "$BIN/mountpoint" <<'MOUNTPOINT'
#!/usr/bin/env bash
[[ "${MOCK_MOUNTED:-0}" == 1 ]]
MOUNTPOINT

chmod +x "$BIN/blkid" "$BIN/findmnt" "$BIN/mountpoint"
export PATH="$BIN:$PATH"
export CRONOS_STORAGE_PLAN="$PLAN"
export CRONOS_FSTAB_PATH="$FSTAB"
export CRONOS_STORAGE_BACKUP_ROOT="$TMP/backups"

"$SCRIPT" --dry-run > "$TMP/dry-run.log"
grep -q 'fstab action: add' "$TMP/dry-run.log" ||
  fail "missing fstab entry was not planned"
grep -Fq 'UUID=17245c0f-83b2-4f51-ae23-fedac9c1c7c0 /mnt/cronos\040test-data ext4 defaults,nofail 0 2' "$TMP/dry-run.log" ||
  fail "planned fstab line is wrong"
cmp -s "$FSTAB" "$TMP/fstab.original" ||
  fail "dry-run modified fstab"
[[ ! -e "$MOUNTPOINT" ]] || fail "dry-run created mountpoint"
[[ ! -e "$TMP/backups" ]] || fail "dry-run created backup files"
printf 'PASS: dry-run plans the approved UUID mount and writes nothing\n'

printf '\nUUID=17245c0f-83b2-4f51-ae23-fedac9c1c7c0 /mnt/cronos\\040test-data ext4 defaults,nofail,noatime,x-systemd.device-timeout=10s 0 2\n' >> "$FSTAB"
cp "$FSTAB" "$TMP/fstab.configured"
"$SCRIPT" --dry-run > "$TMP/configured.log"
grep -q 'fstab action: already-configured' "$TMP/configured.log" ||
  fail "existing valid fstab entry was not recognized"
cmp -s "$FSTAB" "$TMP/fstab.configured" ||
  fail "existing fstab entry was changed"
printf 'PASS: existing approved fstab entry with additional safe options is preserved\n'

# An existing entry that omits nofail must be rejected and preserved.
printf 'UUID=17245c0f-83b2-4f51-ae23-fedac9c1c7c0 /mnt/cronos\\040test-data ext4 defaults,noatime 0 2\n' > "$FSTAB"
cp "$FSTAB" "$TMP/fstab.missing-nofail"
if "$SCRIPT" --dry-run > "$TMP/missing-nofail.log" 2>&1; then
  fail "existing fstab entry without nofail was accepted"
fi
cmp -s "$FSTAB" "$TMP/fstab.missing-nofail" || fail "entry missing nofail was modified"
printf 'PASS: existing entries missing nofail are rejected and preserved\n'

# Restore a compatible entry before the mount-target normalization check.
printf 'UUID=17245c0f-83b2-4f51-ae23-fedac9c1c7c0 /mnt/cronos\\040test-data ext4 defaults,nofail,noatime 0 2\n' > "$FSTAB"

# findmnt escapes spaces in mount targets; normalize before comparison.
MOCK_OTHER_TARGETS="/mnt/cronos\x20test-data" "$SCRIPT" --dry-run > "$TMP/escaped-target.log"
grep -q 'fstab action: already-configured' "$TMP/escaped-target.log" ||
  fail "an existing mountpoint with escaped spaces was not recognized"
printf 'PASS: escaped findmnt mount targets are normalized safely\n'

# A mountpoint conflict must fail without changing the fstab.
cat > "$FSTAB" <<'FSTAB'
UUID=other-volume /mnt/cronos\040test-data ext4 defaults,nofail 0 2
FSTAB
cp "$FSTAB" "$TMP/fstab.conflict"
if "$SCRIPT" --dry-run > "$TMP/conflict.log" 2>&1; then
  fail "conflicting fstab entry was accepted"
fi
cmp -s "$FSTAB" "$TMP/fstab.conflict" || fail "conflicting fstab entry was modified"
printf 'PASS: conflicting mountpoint entries are refused\n'

# A disk that is absent or has the wrong filesystem type is never added.
cp "$TMP/fstab.original" "$FSTAB"
if MOCK_DEVICE_PRESENT=0 "$SCRIPT" --dry-run > "$TMP/absent.log" 2>&1; then
  fail "absent UUID was accepted"
fi
if MOCK_TYPE=btrfs "$SCRIPT" --dry-run > "$TMP/type.log" 2>&1; then
  fail "non-ext4 filesystem was accepted"
fi
cmp -s "$FSTAB" "$TMP/fstab.original" || fail "invalid disk changed fstab"
printf 'PASS: missing UUIDs and unexpected filesystem types are rejected\n'

# Never mount the root filesystem as a data disk.
if MOCK_ROOT_UUID=17245c0f-83b2-4f51-ae23-fedac9c1c7c0 "$SCRIPT" --dry-run > "$TMP/root.log" 2>&1; then
  fail "root filesystem UUID was accepted as a data volume"
fi
printf 'PASS: root/boot UUIDs are excluded\n'

if "$SCRIPT" --apply --yes > "$TMP/apply.log" 2>&1; then
  fail "unprivileged --apply was accepted"
fi
cmp -s "$FSTAB" "$TMP/fstab.original" || fail "unprivileged apply modified fstab"
printf 'PASS: apply requires root and leaves the host unchanged in tests\n'
printf '\nStorage mount tests: PASS\n'
