#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT_DIR/scripts/inspect-wallpaper-library.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

BIN="$TMP/bin"
LIB="$TMP/data SSD"
HOME_DIR="$TMP/home"
mkdir -p "$BIN" "$LIB/Wallpapers/Blue" "$LIB/Wallpapers/Red" "$HOME_DIR"

fail() {
  printf 'Wallpaper inventory test: FAIL: %s\n' "$*" >&2
  exit 1
}

cat > "$BIN/mountpoint" <<'MOCK'
#!/usr/bin/env bash
[[ "${MOCK_MOUNTED:-0}" == 1 ]]
MOCK
chmod +x "$BIN/mountpoint"

cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "$*" == "--json --source UUID=$EXPECTED_UUID --output TARGET" ]]; then
  [[ "${MOCK_UUID:-17245c0f-83b2-4f51-ae23-fedac9c1c7c0}" == "$EXPECTED_UUID" ]] || exit 1
  printf '{"filesystems":[{"target":"%s"}]}\n' "$MOCK_AUTO_TARGET"
  exit 0
fi
[[ "$*" == "-rn -T $CRONOS_WALLPAPER_LIBRARY_ROOT -o UUID" || "$*" == "-rn -T $MOCK_AUTO_TARGET -o UUID" ]] || exit 92
printf '%s\n' "${MOCK_UUID:-17245c0f-83b2-4f51-ae23-fedac9c1c7c0}"
MOCK
chmod +x "$BIN/findmnt"

: > "$LIB/Wallpapers/Blue/blue-01.jpg"
: > "$LIB/Wallpapers/Blue/blue-02.png"
: > "$LIB/Wallpapers/Red/red-01.webp"

export HOME="$HOME_DIR"
export CRONOS_WALLPAPER_LIBRARY_ROOT="$LIB"
export MOCK_AUTO_TARGET="$LIB"
export EXPECTED_UUID="17245c0f-83b2-4f51-ae23-fedac9c1c7c0"
export PATH="$BIN:$PATH"

MOCK_MOUNTED=0 "$SCRIPT" > "$TMP/unmounted.log"
grep -qx 'LIBRARY_MOUNTED=no' "$TMP/unmounted.log" ||
  fail "unmounted volume was not rejected"
grep -q 'No files were inspected' "$TMP/unmounted.log" ||
  fail "unmounted path was searched"
printf 'PASS: inventory does not inspect an unmounted data volume\n'

MOCK_MOUNTED=1 "$SCRIPT" > "$TMP/mounted.log"
grep -qx 'LIBRARY_UUID_MATCH=yes' "$TMP/mounted.log" ||
  fail "approved data-volume UUID was not verified"
grep -qx 'LIBRARY_MOUNTED=yes' "$TMP/mounted.log" ||
  fail "mounted volume was not recognized"
grep -q '^3[[:space:]].*/data SSD/Wallpapers
  fail "wallpaper candidate total is inaccurate"
grep -qx 'WALLPAPER_CANDIDATE_COUNT=1' "$TMP/mounted.log" ||
  fail "candidate folder count is inaccurate"
! grep -q 'blue-01.jpg' "$TMP/mounted.log" ||
  fail "inventory must not print individual image filenames"
printf 'PASS: image totals and candidate directories are reported without listing files\n'

MOCK_MOUNTED=1 MOCK_UUID=wrong-filesystem "$SCRIPT" > "$TMP/wrong-uuid.log"
grep -qx 'LIBRARY_UUID_MATCH=no' "$TMP/wrong-uuid.log" ||
  fail "a mismatched data-volume UUID was accepted"
grep -q 'No files were inspected' "$TMP/wrong-uuid.log" ||
  fail "a mismatched mounted filesystem was searched"
! grep -q 'WALLPAPER_CANDIDATES_BEGIN' "$TMP/wrong-uuid.log" ||
  fail "wallpaper files were inspected on an unapproved filesystem"
printf 'PASS: inventory refuses a mounted volume with the wrong UUID\n'

[[ ! -e "$HOME_DIR/.local/state/dms/session.json" ]] ||
  fail "inventory created DMS state"
[[ -f "$LIB/Wallpapers/Blue/blue-01.jpg" ]] ||
  fail "inventory altered source image"
printf 'PASS: inventory is read-only\n'

AUTO_LOG="$TMP/auto-mounted.log"
env -u CRONOS_WALLPAPER_LIBRARY_ROOT "$SCRIPT" > "$AUTO_LOG"
grep -qx 'LIBRARY_MOUNTED=yes' "$AUTO_LOG" ||
  fail "UUID-based mount discovery did not find the mounted library"
grep -qx 'LIBRARY_UUID_MATCH=yes' "$AUTO_LOG" ||
  fail "UUID-discovered mountpoint was not verified"
grep -q '^3[[:space:]].*/data SSD/Wallpapers
  fail "UUID-discovered path containing a space was not handled"
printf 'PASS: fresh-install UUID-based mountpoint discovery handles paths with spaces\n'
printf '\nWallpaper inventory tests: PASS\n'
 "$TMP/mounted.log" ||
  fail "wallpaper candidate total is inaccurate"
grep -qx 'WALLPAPER_CANDIDATE_COUNT=1' "$TMP/mounted.log" ||
  fail "candidate folder count is inaccurate"
! grep -q 'blue-01.jpg' "$TMP/mounted.log" ||
  fail "inventory must not print individual image filenames"
printf 'PASS: image totals and candidate directories are reported without listing files\n'

MOCK_MOUNTED=1 MOCK_UUID=wrong-filesystem "$SCRIPT" > "$TMP/wrong-uuid.log"
grep -qx 'LIBRARY_UUID_MATCH=no' "$TMP/wrong-uuid.log" ||
  fail "a mismatched data-volume UUID was accepted"
grep -q 'No files were inspected' "$TMP/wrong-uuid.log" ||
  fail "a mismatched mounted filesystem was searched"
! grep -q 'WALLPAPER_CANDIDATES_BEGIN' "$TMP/wrong-uuid.log" ||
  fail "wallpaper files were inspected on an unapproved filesystem"
printf 'PASS: inventory refuses a mounted volume with the wrong UUID\n'

[[ ! -e "$HOME_DIR/.local/state/dms/session.json" ]] ||
  fail "inventory created DMS state"
[[ -f "$LIB/Wallpapers/Blue/blue-01.jpg" ]] ||
  fail "inventory altered source image"
printf 'PASS: inventory is read-only\n'

AUTO_LOG="$TMP/auto-mounted.log"
env -u CRONOS_WALLPAPER_LIBRARY_ROOT "$SCRIPT" > "$AUTO_LOG"
grep -qx 'LIBRARY_MOUNTED=yes' "$AUTO_LOG" ||
  fail "UUID-based mount discovery did not find the mounted library"
grep -qx 'LIBRARY_UUID_MATCH=yes' "$AUTO_LOG" ||
  fail "UUID-discovered mountpoint was not verified"
grep -q '^3[[:space:]].*/data SSD/Wallpapers
 "$AUTO_LOG" ||
  fail "UUID-discovered path containing a space was not handled"
printf 'PASS: fresh-install UUID-based mountpoint discovery handles paths with spaces\n'
printf '\nWallpaper inventory tests: PASS\n'
 "$AUTO_LOG" ||
  fail "UUID-discovered path containing a space was not handled"
printf 'PASS: fresh-install UUID-based mountpoint discovery handles paths with spaces\n'
printf '\nWallpaper inventory tests: PASS\n'
 "$TMP/mounted.log" ||
  fail "wallpaper candidate total is inaccurate"
grep -qx 'WALLPAPER_CANDIDATE_COUNT=1' "$TMP/mounted.log" ||
  fail "candidate folder count is inaccurate"
! grep -q 'blue-01.jpg' "$TMP/mounted.log" ||
  fail "inventory must not print individual image filenames"
printf 'PASS: image totals and candidate directories are reported without listing files\n'

MOCK_MOUNTED=1 MOCK_UUID=wrong-filesystem "$SCRIPT" > "$TMP/wrong-uuid.log"
grep -qx 'LIBRARY_UUID_MATCH=no' "$TMP/wrong-uuid.log" ||
  fail "a mismatched data-volume UUID was accepted"
grep -q 'No files were inspected' "$TMP/wrong-uuid.log" ||
  fail "a mismatched mounted filesystem was searched"
! grep -q 'WALLPAPER_CANDIDATES_BEGIN' "$TMP/wrong-uuid.log" ||
  fail "wallpaper files were inspected on an unapproved filesystem"
printf 'PASS: inventory refuses a mounted volume with the wrong UUID\n'

[[ ! -e "$HOME_DIR/.local/state/dms/session.json" ]] ||
  fail "inventory created DMS state"
[[ -f "$LIB/Wallpapers/Blue/blue-01.jpg" ]] ||
  fail "inventory altered source image"
printf 'PASS: inventory is read-only\n'

AUTO_LOG="$TMP/auto-mounted.log"
env -u CRONOS_WALLPAPER_LIBRARY_ROOT "$SCRIPT" > "$AUTO_LOG"
grep -qx 'LIBRARY_MOUNTED=yes' "$AUTO_LOG" ||
  fail "UUID-based mount discovery did not find the mounted library"
grep -qx 'LIBRARY_UUID_MATCH=yes' "$AUTO_LOG" ||
  fail "UUID-discovered mountpoint was not verified"
grep -q '^3[[:space:]].*/data SSD/Wallpapers
 "$AUTO_LOG" ||
  fail "UUID-discovered path containing a space was not handled"
printf 'PASS: fresh-install UUID-based mountpoint discovery handles paths with spaces\n'
printf '\nWallpaper inventory tests: PASS\n'
