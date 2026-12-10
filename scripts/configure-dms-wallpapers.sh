#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

say() { printf 'cronos wallpaper setup: %s\n' "$*"; }
skip() { say "SKIP: $*"; exit 0; }
fail() { say "ERROR: $*" >&2; exit 1; }

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
for cmd in realpath mountpoint findmnt find sort python3 ln mv rm chmod mktemp; do
  command -v "$cmd" >/dev/null 2>&1 || fail "required command missing: $cmd"
done

MINIMUM_COUNT="${CRONOS_WALLPAPER_MINIMUM_COUNT:-1}"
[[ "$MINIMUM_COUNT" =~ ^[1-9][0-9]*$ ]] || fail "minimum wallpaper count must be a positive integer."

HOME_REAL="$(realpath -e -- "$HOME")"
EXPECTED_UUID="${CRONOS_WALLPAPER_UUID:-17245c0f-83b2-4f51-ae23-fedac9c1c7c0}"
if [[ -n "${CRONOS_WALLPAPER_LIBRARY_ROOT:-}" ]]; then
  LIBRARY_ROOT="$CRONOS_WALLPAPER_LIBRARY_ROOT"
else
  # The storage planner uses a stable UUID-based mountpoint, which may differ
  # from the historical /mnt/SSD SATA path on a fresh Arch installation.
  mount_json="$(findmnt --json --source "UUID=$EXPECTED_UUID" --output TARGET 2>/dev/null)" ||
    skip "the approved wallpaper SSD is not mounted."
  LIBRARY_ROOT="$(python3 - "$mount_json" <<'PY'
import json
import sys
try:
    data = json.loads(sys.argv[1])
    filesystems = data.get("filesystems", [])
    targets = [item.get("target") for item in filesystems if isinstance(item, dict)]
except (TypeError, json.JSONDecodeError):
    raise SystemExit(1)
if len(targets) != 1 or not isinstance(targets[0], str) or not targets[0].startswith("/"):
    raise SystemExit(1)
print(targets[0])
PY
)" || skip "the approved wallpaper SSD has no single unambiguous mountpoint."
fi
SOURCE="${CRONOS_WALLPAPER_SOURCE:-$LIBRARY_ROOT/Wallpapers Sun}"

# Never inspect a root-directory placeholder when the data disk is absent.
[[ -d "$LIBRARY_ROOT" ]] || skip "data volume directory is unavailable: $LIBRARY_ROOT"
mountpoint -q -- "$LIBRARY_ROOT" || skip "the data volume is not mounted at $LIBRARY_ROOT"

mounted_uuid="$(findmnt -rn -T "$LIBRARY_ROOT" -o UUID 2>/dev/null || true)"
[[ "$mounted_uuid" == "$EXPECTED_UUID" ]] ||
  skip "mounted volume UUID did not match the approved wallpaper disk."

[[ -d "$SOURCE" && ! -L "$SOURCE" ]] || skip "the approved wallpaper folder is missing or is a symlink: $SOURCE"
ROOT_REAL="$(realpath -e -- "$LIBRARY_ROOT")"
SOURCE_REAL="$(realpath -e -- "$SOURCE")"
case "$SOURCE_REAL/" in
  "$ROOT_REAL/"*) ;;
  *) fail "wallpaper source resolves outside the approved data volume." ;;
esac

STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused." ;;
esac
SESSION_DIR="$(realpath -m -- "$STATE_REAL/dms")"
case "$SESSION_DIR/" in
  "$HOME_REAL/"*) ;;
  *) fail "DMS session directory resolves outside HOME and was refused." ;;
esac
SESSION="$SESSION_DIR/session.json"

# Never replace an existing DMS session, even if it has empty or malformed content.
if [[ -e "$SESSION" || -L "$SESSION" ]]; then
  skip "an existing DMS session profile was found; the user's wallpaper settings are preserved."
fi

SHARE_ROOT="$(realpath -m -- "$HOME_REAL/.local/share")"
case "$SHARE_ROOT/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG data directory resolves outside HOME and was refused." ;;
esac
CATALOG_PARENT="$SHARE_ROOT/cronos"
CATALOG_PARENT_REAL="$(realpath -m -- "$CATALOG_PARENT")"
case "$CATALOG_PARENT_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "wallpaper catalogue parent resolves outside HOME and was refused." ;;
esac
CATALOG="$CATALOG_PARENT_REAL/wallpapers"
if [[ -e "$CATALOG" || -L "$CATALOG" ]]; then
  skip "the managed wallpaper catalogue path already exists; it was preserved."
fi

list_file="$(mktemp "${TMPDIR:-/tmp}/cronos-wallpapers.XXXXXXXX")"
temp_catalog=""
temp_session=""
catalog_created=0
session_created=0
cleanup() {
  local status=$?
  [[ -z "$list_file" || ! -e "$list_file" ]] || rm -f -- "$list_file"
  [[ -z "$temp_session" || ! -e "$temp_session" ]] || rm -f -- "$temp_session"
  if [[ -n "$temp_catalog" && -d "$temp_catalog" ]]; then
    rm -rf -- "$temp_catalog"
  fi
  if [[ "$catalog_created" -eq 1 && "$session_created" -eq 0 && -d "$CATALOG" ]]; then
    [[ -f "$CATALOG/.cronos-managed" ]] && rm -rf -- "$CATALOG"
  fi
  return "$status"
}
trap cleanup EXIT

predicate=(
  -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.bmp'
  -o -iname '*.gif' -o -iname '*.webp' -o -iname '*.jxl' -o -iname '*.avif'
  -o -iname '*.heif' -o -iname '*.exr' -o -iname '*.svg'
)
find "$SOURCE_REAL" -xdev -type f \( "${predicate[@]}" \) -print0 |
  LC_ALL=C sort -z > "$list_file"
mapfile -d '' -t source_files < "$list_file"
available="${#source_files[@]}"
if (( available < MINIMUM_COUNT )); then
  skip "found $available supported image files in '$SOURCE_REAL'; at least $MINIMUM_COUNT distinct image is required. No files or DMS settings were changed."
fi

# Use every supported local image. The catalogue is a set of symlinks, so
# existing wallpapers remain in their source directory and are never copied.
selected=("${source_files[@]}")
mkdir -p -- "$CATALOG_PARENT_REAL"
chmod 700 -- "$CATALOG_PARENT_REAL"
temp_catalog="$(mktemp -d "$CATALOG_PARENT_REAL/.wallpapers.XXXXXXXX")"
chmod 700 -- "$temp_catalog"

first_extension="${selected[0]##*.}"
first_extension="${first_extension,,}"
initial_wallpaper="$CATALOG/001.$first_extension"

for i in "${!selected[@]}"; do
  source_file="${selected[i]}"
  extension="${source_file##*.}"
  extension="${extension,,}"
  link_name="$(printf '%03d.%s' "$((i + 1))" "$extension")"
  ln -s -- "$source_file" "$temp_catalog/$link_name"
done
printf 'cronos-managed-wallpaper-catalog-v2\n' > "$temp_catalog/.cronos-managed"
chmod 600 -- "$temp_catalog/.cronos-managed"

mkdir -p -- "$SESSION_DIR"
chmod 700 -- "$SESSION_DIR"
temp_session="$(mktemp "$SESSION_DIR/.session.json.cronos.XXXXXXXX")"
python3 - "$temp_session" "$initial_wallpaper" "$CATALOG" <<'PY'
import json
import os
import sys

session_file, initial_wallpaper, wallpaper_folder = sys.argv[1:4]
profile = {
    "configVersion": 7,
    "wallpaperPath": initial_wallpaper,
    "wallpaperCyclingEnabled": True,
    "wallpaperCyclingRandom": False,
    "wallpaperCyclingRecursive": False,
    "wallpaperCyclingMode": "interval",
    "wallpaperCyclingInterval": 60,
    "wallpaperCyclingFolderPath": wallpaper_folder,
    "wallpaperCyclingVideoEnd": False,
}
with open(session_file, "w", encoding="utf-8") as handle:
    json.dump(profile, handle, indent=2)
    handle.write("\n")
os.chmod(session_file, 0o600)
PY

# Commit the owned symlink catalogue first, then atomically create session.json
# without replacing a file if another process created it during setup.
mv -T -- "$temp_catalog" "$CATALOG"
temp_catalog=""
catalog_created=1
if ! ln -- "$temp_session" "$SESSION"; then
  fail "DMS session state appeared during setup; it was not overwritten."
fi
rm -f -- "$temp_session"
temp_session=""
session_created=1

say "created $available symlinks for every supported image in the approved local library (originals untouched)."
say "DMS will use sequential wallpaper rotation every 60 seconds."
say "catalogue: $CATALOG"
say "session: $SESSION"
