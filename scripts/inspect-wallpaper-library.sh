#!/usr/bin/env bash
set -Eeuo pipefail

fail() { printf 'Wallpaper inventory: %s\n' "$*" >&2; exit 1; }
for cmd in mountpoint find sort uniq wc awk head findmnt python3; do
  command -v "$cmd" >/dev/null 2>&1 || fail "required command missing: $cmd"
done
EXPECTED_UUID="${CRONOS_WALLPAPER_UUID:-17245c0f-83b2-4f51-ae23-fedac9c1c7c0}"
if [[ -n "${CRONOS_WALLPAPER_LIBRARY_ROOT:-}" ]]; then
  ROOT="$CRONOS_WALLPAPER_LIBRARY_ROOT"
else
  mount_json="$(findmnt --json --source "UUID=$EXPECTED_UUID" --output TARGET 2>/dev/null || true)"
  ROOT="$(python3 - "$mount_json" <<'PY'
import json
import sys
try:
    data = json.loads(sys.argv[1])
    filesystems = data.get("filesystems", [])
    targets = [item.get("target") for item in filesystems if isinstance(item, dict)]
except (TypeError, json.JSONDecodeError):
    targets = []
if len(targets) == 1 and isinstance(targets[0], str) and targets[0].startswith("/"):
    print(targets[0])
PY
)"
fi

if [[ -z "$ROOT" || ! -d "$ROOT" ]] || ! mountpoint -q -- "$ROOT"; then
  printf 'Wallpaper library root: %s\n' "${ROOT:-not-mounted}"
  printf 'LIBRARY_MOUNTED=no\n'
  printf 'No files were inspected because the approved data volume is not mounted.\n'
  exit 0
fi
printf 'Wallpaper library root: %s\n' "$ROOT"
printf 'LIBRARY_MOUNTED=yes\n'
mounted_uuid="$(findmnt -rn -T "$ROOT" -o UUID 2>/dev/null || true)"
if [[ "$mounted_uuid" != "$EXPECTED_UUID" ]]; then
  printf 'LIBRARY_UUID_MATCH=no\n'
  printf 'No files were inspected because the mounted filesystem UUID did not match the approved data volume.\n'
  exit 0
fi
printf 'LIBRARY_UUID_MATCH=yes\n'

predicate=(
  -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.bmp'
  -o -iname '*.gif' -o -iname '*.webp' -o -iname '*.jxl' -o -iname '*.avif'
  -o -iname '*.heif' -o -iname '*.exr' -o -iname '*.svg'
)
if command -v findmnt >/dev/null 2>&1; then
  printf 'VOLUME_MOUNT='
  findmnt -rn -T "$ROOT" -o SOURCE,TARGET,FSTYPE | head -n 1 || true
fi
if command -v lsblk >/dev/null 2>&1; then
  lsblk -rno NAME,UUID,FSTYPE,LABEL,MOUNTPOINTS |
    awk '$2 == "17245c0f-83b2-4f51-ae23-fedac9c1c7c0" { print "EXPECTED_DATA_DISK=" $0 }'
fi

count_images() {
  local directory="$1"
  find "$directory" -xdev -type f \( "${predicate[@]}" \) -printf '.' | wc -c
}

printf 'WALLPAPER_CANDIDATES_BEGIN\n'
candidate_count=0
for candidate in "$ROOT"/*[Ww]allpaper* "$ROOT"/*[Bb]ackground*; do
  [[ -d "$candidate" ]] || continue
  count="$(count_images "$candidate")"
  printf '%s\t%s\n' "$count" "$candidate"
  candidate_count=$((candidate_count + 1))
done
for candidate in "$HOME/Pictures/Wallpapers" "$HOME/Pictures/Backgrounds" \
                 "$HOME/Wallpapers" "$HOME/.local/share/backgrounds"; do
  [[ -d "$candidate" ]] || continue
  count="$(count_images "$candidate")"
  printf '%s\t%s\n' "$count" "$candidate"
  candidate_count=$((candidate_count + 1))
done
printf 'WALLPAPER_CANDIDATES_END\n'
printf 'WALLPAPER_CANDIDATE_COUNT=%s\n' "$candidate_count"

SESSION="${XDG_STATE_HOME:-$HOME/.local/state}/dms/session.json"
if [[ -f "$SESSION" ]]; then
  command -v python3 >/dev/null 2>&1 || fail "python3 is required to read DMS session state"
  python3 - "$SESSION" <<'PY'
import json, pathlib, sys
path = pathlib.Path(sys.argv[1])
try:
    data = json.loads(path.read_text())
except Exception as exc:
    print(f"DMS_SESSION_JSON=unreadable:{type(exc).__name__}")
    raise SystemExit(0)
print(f"DMS_SESSION_PRESENT=yes")
print(f"DMS_WALLPAPER_PATH={data.get('wallpaperPath', '')}")
print(f"DMS_CYCLE_ENABLED={data.get('wallpaperCyclingEnabled', False)}")
print(f"DMS_CYCLE_INTERVAL={data.get('wallpaperCyclingInterval', 300)}")
print(f"DMS_CYCLE_FOLDER={data.get('wallpaperCyclingFolderPath', '')}")
print(f"DMS_CYCLE_RANDOM={data.get('wallpaperCyclingRandom', False)}")
PY
else
  printf 'DMS_SESSION_PRESENT=no\n'
fi
printf 'Inventory is read-only; no files, mounts, or session settings were changed.\n'
