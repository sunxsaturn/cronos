#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="palette"
PALETTE_ARG=""
fail() { printf 'cronos Papirus overlay: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos Papirus overlay: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/generate-papirus-overlay.sh [--fallback | MATUGEN_PALETTE_JSON]

Generate a small, user-owned icon theme that inherits Papirus-Dark and overrides
only two generic folder icons. The accent is derived from Matugen, constrained
to red, purple, blue or green hues; yellow, orange and brown are excluded.
No upstream Papirus files or multi-colour application icons are modified.
USAGE
}
while (($#)); do
  case "$1" in
    --fallback) MODE="fallback"; shift ;;
    -h|--help) usage; exit 0 ;;
    *)
      [[ -z "$PALETTE_ARG" ]] || fail "only one palette file may be supplied."
      PALETTE_ARG="$1"
      shift
      ;;
  esac
done

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
for command_name in realpath flock install mkdir mktemp rm mv chmod cp python3 grep; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done

HOME_REAL="$(realpath -e -- "$HOME")"
DATA_BASE="${XDG_DATA_HOME:-$HOME_REAL/.local/share}"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
DATA_REAL="$(realpath -m -- "$DATA_BASE")"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$DATA_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_DATA_HOME resolves outside HOME and was refused." ;; esac
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME and was refused." ;; esac

ICON_ROOT="$DATA_REAL/icons"
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos")"
CURSOR_GENERATOR="$HOME_REAL/.local/libexec/cronos/generate-cronos-cursor.sh"
THEME_NAME="Cronos-Papirus-Dark"
THEME_DIR="$ICON_ROOT/$THEME_NAME"
MARKER="$THEME_DIR/.cronos-managed"
[[ ! -L "$ICON_ROOT" ]] || fail "the icon directory is a symlink; no files were changed."
[[ ! -L "$STATE_ROOT" ]] || fail "the Cronos state directory is a symlink; no files were changed."
mkdir -p -- "$ICON_ROOT" "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
exec {lock_fd}>"$STATE_ROOT/papirus-overlay.lock"
flock -n "$lock_fd" || fail "another Papirus overlay generation is running."

if [[ -e "$THEME_DIR" || -L "$THEME_DIR" ]]; then
  [[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] || fail "the existing Cronos icon theme path is not a real directory; it was preserved."
  [[ -f "$MARKER" && ! -L "$MARKER" ]] || fail "the existing icon theme is not marked as Cronos-managed; it was preserved."
  grep -Fqx 'cronos-papirus-overlay-v1' "$MARKER" || fail "the existing icon theme marker is not recognized; it was preserved."
  [[ -f "$CURSOR_GENERATOR" && ! -L "$CURSOR_GENERATOR" ]] || fail "the Cronos dynamic cursor generator is missing or unsafe."
  if [[ "$MODE" == "fallback" &&
        -f "$THEME_DIR/index.theme" && ! -L "$THEME_DIR/index.theme" &&
        -f "$THEME_DIR/places/scalable/folder.svg" && ! -L "$THEME_DIR/places/scalable/folder.svg" &&
        -f "$THEME_DIR/places/scalable/folder-open.svg" && ! -L "$THEME_DIR/places/scalable/folder-open.svg" ]]; then
    say "an existing generated overlay is already present; first-run fallback will not replace its current accent."
    if [[ -f "$STATE_ROOT/matugen-icon-palette.json" && ! -L "$STATE_ROOT/matugen-icon-palette.json" ]]; then
      bash "$CURSOR_GENERATOR" "$STATE_ROOT/matugen-icon-palette.json"
    else
      bash "$CURSOR_GENERATOR" --fallback
    fi
    exit 0
  fi
fi

if [[ "$MODE" == "fallback" ]]; then
  PALETTE_FILE=""
else
  if [[ -z "$PALETTE_ARG" ]]; then
    PALETTE_ARG="$STATE_ROOT/matugen-icon-palette.json"
  fi
  [[ -f "$PALETTE_ARG" && ! -L "$PALETTE_ARG" ]] || fail "the Matugen palette JSON is missing, unreadable, or a symlink."
  PALETTE_FILE="$(realpath -e -- "$PALETTE_ARG")"
  case "$PALETTE_FILE/" in "$STATE_ROOT/"*) ;; *) fail "the Matugen palette resolves outside Cronos state and was refused." ;; esac
fi

STAGE="$(mktemp -d "$ICON_ROOT/.cronos-papirus-stage.XXXXXXXX")" || fail "could not create a temporary icon theme."
BACKUP=""
cleanup() {
  local status=$?
  if (( status != 0 )) && [[ -n "$BACKUP" && -d "$BACKUP" && ! -e "$THEME_DIR" && ! -L "$THEME_DIR" ]]; then
    mv -T -- "$BACKUP" "$THEME_DIR" || printf 'cronos Papirus overlay: WARNING: could not restore prior theme directory.\n' >&2
    BACKUP=""
  fi
  [[ ! -d "$STAGE" ]] || rm -rf -- "$STAGE"
  if (( status == 0 )) && [[ -n "$BACKUP" && -d "$BACKUP" ]]; then
    rm -rf -- "$BACKUP"
  fi
  return "$status"
}
trap cleanup EXIT

if [[ -d "$THEME_DIR" ]]; then
  cp -a -- "$THEME_DIR/." "$STAGE/"
fi
[[ ! -L "$STAGE/places" && ! -L "$STAGE/places/scalable" ]] ||
  fail "the managed theme contains a symlink in the generated icon path; it was preserved."
mkdir -p -- "$STAGE/places/scalable"

python3 - "$PALETTE_FILE" "$MODE" "$STAGE" <<'PY'
import colorsys
import json
import os
import re
import sys

palette_path, mode, stage = sys.argv[1:4]

def stop(message):
    print(f"cronos Papirus overlay: ERROR: {message}", file=sys.stderr)
    raise SystemExit(1)

fallback = {
    "primary": "#6487F5",
    "surface": "#111827",
    "on_surface": "#E9EDF7",
}
if mode == "fallback":
    palette = fallback
else:
    try:
        with open(palette_path, "r", encoding="utf-8") as stream:
            palette = json.load(stream)
    except (OSError, json.JSONDecodeError) as exc:
        stop(f"cannot read the Matugen palette: {exc}")
    if not isinstance(palette, dict):
        stop("the Matugen palette must be a JSON object")

def rgb_from_hex(value):
    if not isinstance(value, str) or not re.fullmatch(r"#[0-9A-Fa-f]{6}", value):
        stop("the Matugen primary color is not a six-digit hex value")
    return tuple(int(value[index:index + 2], 16) / 255 for index in (1, 3, 5))

def to_hex(rgb):
    return "#" + "".join(f"{round(max(0, min(1, channel)) * 255):02X}" for channel in rgb)

def safe_accent(value):
    red, green, blue = rgb_from_hex(value)
    hue, saturation, brightness = colorsys.rgb_to_hsv(red, green, blue)
    degrees = hue * 360

    if saturation < 0.16 or brightness < 0.12:
        # A neutral or nearly-black source has no useful hue; use a safe blue.
        degrees, saturation, brightness = 220.0, 0.56, 0.84
    else:
        approved = ((0, 8), (100, 150), (200, 255), (270, 325), (352, 360))
        if not any(low <= degrees <= high for low, high in approved):
            edges = (8, 100, 150, 200, 255, 270, 325, 352)
            degrees = min(edges, key=lambda edge: min(abs(degrees - edge), 360 - abs(degrees - edge)))
        saturation = max(0.40, min(0.78, saturation))
        brightness = max(0.70, min(0.92, brightness))

    hue = (degrees % 360) / 360
    accent_rgb = colorsys.hsv_to_rgb(hue, saturation, brightness)
    lighter_rgb = colorsys.hsv_to_rgb(hue, max(0.28, saturation * 0.70), min(0.98, brightness + 0.12))
    accent = to_hex(accent_rgb)
    lighter = to_hex(lighter_rgb)

    # Use a neutral outline with strong contrast against the folder fill.
    luminance = 0.2126 * accent_rgb[0] + 0.7152 * accent_rgb[1] + 0.0722 * accent_rgb[2]
    outline = "#111827" if luminance > 0.56 else "#F6F8FF"
    return accent, lighter, outline

accent, highlight, outline = safe_accent(palette.get("primary", fallback["primary"]))

folder = f'''<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48">
  <path d="M4.5 13.5a4 4 0 0 1 4-4h9.2a4 4 0 0 1 2.8 1.2l3.1 3.1h15.9a4 4 0 0 1 4 4v18.7a4 4 0 0 1-4 4H8.5a4 4 0 0 1-4-4z" fill="{accent}" stroke="{outline}" stroke-opacity=".28" stroke-width="1.4"/>
  <path d="M5.5 17.2h36.8v3H5.5z" fill="{highlight}" opacity=".65"/>
  <path d="M8.5 12.1h9.2l2.8 2.7H8.5a1.3 1.3 0 0 1 0-2.7" fill="{highlight}" opacity=".78"/>
</svg>
'''

folder_open = f'''<svg xmlns="http://www.w3.org/2000/svg" width="48" height="48" viewBox="0 0 48 48">
  <path d="M4.8 13.2a3.7 3.7 0 0 1 3.7-3.7h8.8a4 4 0 0 1 2.8 1.2l3 3h14.8a3.7 3.7 0 0 1 3.7 3.7v2.2H4.8z" fill="{highlight}" stroke="{outline}" stroke-opacity=".25" stroke-width="1.2"/>
  <path d="M3.8 21.1a3.5 3.5 0 0 1 3.5-3h36.2a2.6 2.6 0 0 1 2.5 3.3l-4.7 15.1a3.5 3.5 0 0 1-3.3 2.4H8.3a3.6 3.6 0 0 1-3.5-3.1z" fill="{accent}" stroke="{outline}" stroke-opacity=".32" stroke-width="1.5"/>
  <path d="M8.5 23.1h31.8" fill="none" stroke="{highlight}" stroke-width="1.8" stroke-linecap="round" opacity=".72"/>
</svg>
'''

theme_index = """[Icon Theme]
Name=Cronos-Papirus-Dark
Comment=Minimal wallpaper-derived folder accent overlay; all other icons inherit from Papirus-Dark.
Inherits=Papirus-Dark,hicolor
Directories=places/scalable

[places/scalable]
Size=48
Type=Scalable
MinSize=16
MaxSize=256
Context=Places
"""

files = {
    os.path.join(stage, ".cronos-managed"): "cronos-papirus-overlay-v1\n",
    os.path.join(stage, "index.theme"): theme_index,
    os.path.join(stage, "places", "scalable", "folder.svg"): folder,
    os.path.join(stage, "places", "scalable", "folder-open.svg"): folder_open,
}
try:
    for path, content in files.items():
        if os.path.islink(path):
            stop("a generated icon destination is a symlink and was preserved")
        if os.path.exists(path):
            info = os.stat(path, follow_symlinks=False)
            if not os.path.isfile(path) or info.st_nlink > 1:
                stop("a generated icon destination is not a single-link regular file and was preserved")
    for path, content in files.items():
        with open(path, "w", encoding="utf-8") as stream:
            stream.write(content)
        os.chmod(path, 0o644)
    for path in (stage, os.path.join(stage, "places"), os.path.join(stage, "places", "scalable")):
        os.chmod(path, 0o755)
except OSError as exc:
    stop(f"cannot write the staged icon theme: {exc}")

print(f"Generated wallpaper accent {accent}; restricted hue palette and neutral outline verified.")
PY

# Swap the complete managed overlay only after all source files have rendered.
BACKUP=""
if [[ -e "$THEME_DIR" || -L "$THEME_DIR" ]]; then
  [[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] || fail "the overlay destination changed during generation."
  BACKUP="$ICON_ROOT/.cronos-papirus-backup.$$"
  [[ ! -e "$BACKUP" && ! -L "$BACKUP" ]] || fail "a temporary backup path already exists."
  mv -T -- "$THEME_DIR" "$BACKUP"
fi
mv -T -- "$STAGE" "$THEME_DIR" || fail "could not install the generated icon theme."
STAGE=""
[[ -z "$BACKUP" ]] || rm -rf -- "$BACKUP"
BACKUP=""

if [[ "$MODE" == "fallback" ]]; then
  if [[ -f "$STATE_ROOT/matugen-icon-palette.json" && ! -L "$STATE_ROOT/matugen-icon-palette.json" ]]; then
    bash "$CURSOR_GENERATOR" "$STATE_ROOT/matugen-icon-palette.json"
  else
    bash "$CURSOR_GENERATOR" --fallback
  fi
else
  bash "$CURSOR_GENERATOR" "$PALETTE_FILE"
fi
say "updated $THEME_NAME with only folder and folder-open overrides."
say "Papirus-Dark remains the inherited source; upstream icons and personal files were not modified."
