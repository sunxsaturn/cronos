#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="${CRONOS_WALLPAPER_LIBRARY_ROOT:-/mnt/SSD SATA}"
fail() { printf 'Wallpaper inventory: %s\n' "$*" >&2; exit 1; }
for cmd in mountpoint find sort uniq wc awk head; do
  command -v "$cmd" >/dev/null 2>&1 || fail "required command missing: $cmd"
done

printf 'Wallpaper library root: %s\n' "$ROOT"
if [[ ! -d "$ROOT" ]] || ! mountpoint -q -- "$ROOT"; then
  printf 'LIBRARY_MOUNTED=no\n'
  printf 'No files were inspected because the expected data volume is not mounted at this path.\n'
  exit 0
fi
printf 'LIBRARY_MOUNTED=yes\n'

predicate=(
  -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.bmp'
  -o -iname '*.gif' -o -iname '*.webp' -o -iname '*.jxl' -o -iname '*.avif'
  -o -iname '*.heif' -o -iname '*.exr' -o -iname '*.svg'
)
total="$(find "$ROOT" -xdev -type f \( "${predicate[@]}" \) -print | wc -l)"
printf 'IMAGE_FILES=%s\n' "$total"
printf 'IMAGE_DIRECTORIES_BEGIN\n'
find "$ROOT" -xdev -type f \( "${predicate[@]}" \) -printf '%h\n' |
  sort | uniq -c | sort -nr | head -n 30 |
  awk '{ count=$1; $1=""; sub(/^ /,""); printf "%s\t%s\n", count, $0 }'
printf 'IMAGE_DIRECTORIES_END\n'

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
