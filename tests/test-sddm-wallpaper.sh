#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/snapshot-sddm-wallpaper.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-sddm-wallpaper-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'SDDM wallpaper test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
HOME_DIR="$TMP/home"
STATE="$HOME_DIR/.local/state/dms"
DATA="$TMP/SSD SATA"
TARGET="$TMP/system/sddm"
UID_NOW="$(id -u)"
GID_NOW="$(id -g)"
mkdir -p "$BIN" "$STATE" "$DATA" "$TARGET"

cat > "$BIN/getent" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$#" -eq 2 && "$1" == passwd && "$2" == "$MOCK_UID" ]] || exit 2
printf 'mockuser:x:%s:%s:Mock User:%s:/bin/bash\n' "$MOCK_UID" "$MOCK_GID" "$MOCK_HOME"
MOCK

cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == "-rn -T "*"-o UUID" ]] || exit 2
[[ "$MOCK_MOUNTED" == 1 ]] || exit 1
source_path="${3:-}"
if [[ "$source_path" == "$MOCK_APPROVED_DATA/"* ]]; then
  printf '%s\n' "$MOCK_UUID"
else
  printf 'wrong-device-uuid\n'
fi
MOCK

chmod +x "$BIN/getent" "$BIN/findmnt"

export MOCK_UID="$UID_NOW"
export MOCK_GID="$GID_NOW"
export MOCK_HOME="$HOME_DIR"
export MOCK_DATA="$DATA"
export MOCK_UUID="17245c0f-83b2-4f51-ae23-fedac9c1c7c0"
export MOCK_MOUNTED=1
export PATH="$BIN:$PATH"

make_png() {
  printf '\211PNG\r\n\032\n' > "$1"
  printf 'test-image-payload' >> "$1"
}
make_png "$HOME_DIR/current.png"
python3 - "$STATE/session.json" "$HOME_DIR/current.png" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"wallpaperPath": sys.argv[2]}, stream)
PY

run_snapshot() {
  CRONOS_SDDM_GETENT="$BIN/getent" \
  CRONOS_SDDM_FINDMNT="$BIN/findmnt" \
  CRONOS_SDDM_WALLPAPER_TARGET_DIR="$TARGET" \
  bash "$SCRIPT" "$@"
}

preview="$(run_snapshot --dry-run)" || fail "current home wallpaper was rejected"
grep -Fq "current.png" <<< "$preview" || fail "preview omitted the current wallpaper"
grep -Fq 'Source: user home' <<< "$preview" || fail "home source was not identified"
grep -Fq "SDDM snapshot: $TARGET/background" <<< "$preview" || fail "preview omitted target"
[[ ! -e "$TARGET/background" ]] || fail "dry-run copied a wallpaper"
pass "read-only preview resolves the current DMS wallpaper from the user's home"

# A valid image extension is not enough: content must match the declared format.
printf 'not a png file' > "$HOME_DIR/current.png"
if run_snapshot --dry-run > "$TMP/bad-image.log" 2>&1; then
  fail "invalid PNG image contents were accepted"
fi
grep -Fq 'contents do not match' "$TMP/bad-image.log" || fail "invalid image rejection was not reported"
pass "image header validation refuses files with a mismatched extension"

printf 'not an image' > "$HOME_DIR/unsupported.tiff"
python3 - "$STATE/session.json" "$HOME_DIR/unsupported.tiff" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"wallpaperPath": sys.argv[2]}, stream)
PY
if run_snapshot --dry-run > "$TMP/unsupported.log" 2>&1; then
  fail "an unsupported wallpaper format was accepted"
fi
grep -Fq 'unsupported SDDM wallpaper format' "$TMP/unsupported.log" || fail "unsupported format refusal was not reported"
pass "unsupported source image formats are rejected"

# A wallpaper on the approved data volume is accepted only with its mount UUID,
# even when the storage planner mounts it at a UUID-derived path rather than
# the historical /mnt/SSD SATA path.
DYNAMIC_DATA="$TMP/cronos/SSD-SATA-17245c0f83b24f51ae23fedac9c1c7c0"
export MOCK_APPROVED_DATA="$DYNAMIC_DATA"
mkdir -p "$DYNAMIC_DATA/Wallpapers Sun"
make_png "$DYNAMIC_DATA/Wallpapers Sun/data.png"
python3 - "$STATE/session.json" "$DYNAMIC_DATA/Wallpapers Sun/data.png" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"wallpaperPath": sys.argv[2]}, stream)
PY
ssd_preview="$(run_snapshot --dry-run)" || fail "approved data SSD wallpaper was rejected"
grep -Fq 'Source: approved data SSD' <<< "$ssd_preview" || fail "data SSD was not identified"
pass "wallpapers on the approved UUID-derived data mountpoint are accepted read-only"

export MOCK_UUID="wrong-device-uuid"
if run_snapshot --dry-run > "$TMP/wrong-volume.log" 2>&1; then
  fail "a different volume UUID was accepted as the approved data SSD"
fi
grep -Fq 'not on the approved data SSD UUID' "$TMP/wrong-volume.log" || fail "wrong UUID refusal was not reported"
pass "a data-drive wallpaper must match the approved SSD UUID"

export MOCK_UUID="17245c0f-83b2-4f51-ae23-fedac9c1c7c0"
export MOCK_MOUNTED=0
if run_snapshot --dry-run > "$TMP/unmounted.log" 2>&1; then
  fail "an unmounted data volume was accepted"
fi
grep -Fq 'not mounted' "$TMP/unmounted.log" || fail "unmounted source refusal was not reported"
pass "unmounted storage is never inspected or used"
export MOCK_MOUNTED=1

# An arbitrary external path is not permitted.
OUTSIDE="$TMP/other-drive"
mkdir -p "$OUTSIDE"
make_png "$OUTSIDE/outside.png"
python3 - "$STATE/session.json" "$OUTSIDE/outside.png" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"wallpaperPath": sys.argv[2]}, stream)
PY
if run_snapshot --dry-run > "$TMP/outside.log" 2>&1; then
  fail "a wallpaper outside approved storage was accepted"
fi
grep -Fq 'not on the approved data SSD UUID' "$TMP/outside.log" || fail "external path refusal was not reported"
pass "wallpapers outside HOME and the approved SSD are rejected"

# A desktop-user invocation cannot write the system snapshot.
make_png "$HOME_DIR/current.png"
python3 - "$STATE/session.json" "$HOME_DIR/current.png" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"wallpaperPath": sys.argv[2]}, stream)
PY
if run_snapshot --apply > "$TMP/nonroot-apply.log" 2>&1; then
  fail "unprivileged apply unexpectedly succeeded"
fi
grep -Fq -- '--apply must be run through sudo' "$TMP/nonroot-apply.log" || fail "root/sudo apply guard was not enforced"
[[ ! -e "$TARGET/background" ]] || fail "unprivileged apply changed the system snapshot"
pass "system wallpaper snapshot creation requires sudo and an explicit approval"

printf '\nSDDM wallpaper snapshot tests: PASS\n'
