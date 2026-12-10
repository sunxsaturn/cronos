#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-dms-wallpapers.sh"
TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT
BIN="$TMP/bin"
HOME_DIR="$TMP/home"
LIB="$TMP/library"
SOURCE="$LIB/Wallpapers Sun"
mkdir -p "$BIN" "$HOME_DIR" "$SOURCE"

fail() { printf 'Wallpaper setup test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

cat > "$BIN/mountpoint" <<'MOCK'
#!/usr/bin/env bash
[[ "${MOCK_MOUNTED:-0}" == 1 ]]
MOCK
cat > "$BIN/findmnt" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "$*" == "--json --source UUID=$EXPECTED_UUID --output TARGET" ]]; then
  [[ "${MOCK_UUID:-}" == "$EXPECTED_UUID" ]] || exit 1
  printf '{"filesystems":[{"target":"%s"}]}\n' "$MOCK_AUTO_TARGET"
  exit 0
fi
expected_mount="${CRONOS_WALLPAPER_LIBRARY_ROOT:-$MOCK_AUTO_TARGET}"
[[ "$*" == "-rn -T $expected_mount -o UUID" ]] || exit 92
[[ "${MOCK_UUID:-}" == "${EXPECTED_UUID:-}" ]] || exit 1
printf '%s\n' "$MOCK_UUID"
MOCK
chmod +x "$BIN/mountpoint" "$BIN/findmnt"

export HOME="$HOME_DIR"
export XDG_STATE_HOME="$HOME_DIR/.local/state"
export CRONOS_WALLPAPER_LIBRARY_ROOT="$LIB"
export CRONOS_WALLPAPER_SOURCE="$SOURCE"
export CRONOS_WALLPAPER_UUID="test-wallpaper-uuid"
export MOCK_AUTO_TARGET="$LIB"
export CRONOS_WALLPAPER_MINIMUM_COUNT=1
export EXPECTED_UUID="$CRONOS_WALLPAPER_UUID"
export PATH="$BIN:$PATH"
export MOCK_MOUNTED=1
export MOCK_UUID="$CRONOS_WALLPAPER_UUID"

# An empty local library must safely skip without creating DMS state.
printf 'outside\n' > "$TMP/outside.jpg"
ln -s "$TMP/outside.jpg" "$SOURCE/external.jpg"
"$SCRIPT" > "$TMP/empty.log"
grep -q 'found 0 supported image files' "$TMP/empty.log" ||
  fail "empty library was not reported accurately"
[[ ! -e "$HOME_DIR/.local/share/cronos/wallpapers" ]] ||
  fail "empty library created a catalogue"
[[ ! -e "$XDG_STATE_HOME/dms/session.json" ]] ||
  fail "empty library created DMS session state"
pass "an empty library is skipped without changing DMS settings"

# The complete 48-image local library is included; symlinks escaping the source are ignored.
for i in $(seq -w 1 48); do
  extension="jpg"
  [[ "$i" != "001" ]] || extension="JPG"
  : > "$SOURCE/image-$i.$extension"
done
"$SCRIPT" > "$TMP/configure.log"
CATALOG="$HOME_DIR/.local/share/cronos/wallpapers"
SESSION="$XDG_STATE_HOME/dms/session.json"
[[ -d "$CATALOG" && -f "$CATALOG/.cronos-managed" ]] ||
  fail "managed wallpaper catalogue was not created"
[[ "$(find "$CATALOG" -maxdepth 1 -type l | wc -l)" -eq 48 ]] ||
  fail "catalogue must contain every one of the 48 local source images"
[[ "$(find "$CATALOG" -maxdepth 1 -type f | wc -l)" -eq 1 ]] ||
  fail "catalogue must contain only its manifest, not copied image files"
[[ -f "$SESSION" ]] || fail "DMS session was not created"

python3 - "$SESSION" "$CATALOG" <<'PY'
import json, pathlib, sys
profile = json.loads(pathlib.Path(sys.argv[1]).read_text())
catalog = pathlib.Path(sys.argv[2])
assert profile["configVersion"] == 7
assert profile["wallpaperCyclingEnabled"] is True
assert profile["wallpaperCyclingRandom"] is False
assert profile["wallpaperCyclingMode"] == "interval"
assert profile["wallpaperCyclingInterval"] == 60
assert profile["wallpaperCyclingFolderPath"] == str(catalog)
assert pathlib.Path(profile["wallpaperPath"]).is_symlink()
assert pathlib.Path(profile["wallpaperPath"]).name == "001.jpg"
assert pathlib.Path(profile["wallpaperPath"]).parent == catalog
PY
grep -q 'sequential wallpaper rotation every 60 seconds' "$TMP/configure.log" ||
  fail "60-second sequential rotation was not reported"
grep -q 'created 48 symlinks' "$TMP/configure.log" ||
  fail "the complete local source collection was not linked"
pass "all 48 source images and DMS 60-second sequential rotation are configured"
pass "catalogue links to source files; original images remain in place"

# A second setup run must not change or replace the user's DMS state.
cp "$SESSION" "$TMP/session.before"
"$SCRIPT" > "$TMP/repeat.log"
cmp -s "$TMP/session.before" "$SESSION" || fail "repeat setup changed DMS session state"
grep -q 'existing DMS session profile' "$TMP/repeat.log" ||
  fail "repeat setup did not preserve the existing profile"
pass "repeat setup preserves an existing DMS session"

# An incorrect volume UUID must not create any home data.
BAD_HOME="$TMP/bad-home"
mkdir -p "$BAD_HOME"
HOME="$BAD_HOME" XDG_STATE_HOME="$BAD_HOME/.local/state" \
  MOCK_UUID="wrong-uuid" "$SCRIPT" > "$TMP/wrong-volume.log"
[[ ! -e "$BAD_HOME/.local/share/cronos/wallpapers" ]] ||
  fail "wrong disk UUID created a catalogue"
pass "unexpected data volumes are refused"

# On a fresh Arch install, discover the approved UUID mount even when its
# stable /mnt/cronos/<label>-<uuid> path is not the old SSD mountpoint.
AUTO_HOME="$TMP/auto-home"
mkdir -p "$AUTO_HOME"
env -u CRONOS_WALLPAPER_LIBRARY_ROOT -u CRONOS_WALLPAPER_SOURCE \
  HOME="$AUTO_HOME" XDG_STATE_HOME="$AUTO_HOME/.local/state" \
  "$SCRIPT" > "$TMP/auto-mount.log"
grep -q 'created 48 symlinks' "$TMP/auto-mount.log" ||
  fail "UUID-based wallpaper mountpoint discovery did not find the library"
[[ -f "$AUTO_HOME/.local/state/dms/session.json" ]] ||
  fail "UUID-discovered local library did not configure DMS session state"
pass "fresh-install UUID-based mountpoint discovery locates the approved wallpaper library"
printf '\nWallpaper setup tests: PASS\n'
