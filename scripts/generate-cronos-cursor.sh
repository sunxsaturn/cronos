#!/usr/bin/env bash
# CRONOS-MANAGED-HELPER: dynamic-cursor-v1
set -Eeuo pipefail
umask 077

MODE="palette"
PALETTE_ARG=""
fail() { printf 'cronos dynamic cursor: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos dynamic cursor: %s\n' "$*"; }

while (($#)); do
  case "$1" in
    --fallback) MODE="fallback"; shift ;;
    -h|--help) printf 'Usage: generate-cronos-cursor.sh [--fallback | MATUGEN_PALETTE_JSON]\n'; exit 0 ;;
    *)
      [[ -z "$PALETTE_ARG" ]] || fail "only one palette file may be supplied."
      PALETTE_ARG="$1"
      shift
      ;;
  esac
done

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
for cmd in realpath python3 flock mktemp mv rm chmod cp hyprcursor-util rsvg-convert xcursorgen; do
  command -v "$cmd" >/dev/null 2>&1 || fail "required command '$cmd' is missing."
done

HOME_REAL="$(realpath -e -- "$HOME")"
DATA_REAL="$(realpath -m -- "${XDG_DATA_HOME:-$HOME_REAL/.local/share}")"
STATE_REAL="$(realpath -m -- "${XDG_STATE_HOME:-$HOME_REAL/.local/state}")"
case "$DATA_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_DATA_HOME resolves outside HOME." ;; esac
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME." ;; esac

ICON_ROOT="$DATA_REAL/icons"
STATE_ROOT="$STATE_REAL/cronos"
THEME_DIR="$ICON_ROOT/Cronos-Dynamic-Cursor"
[[ ! -L "$DATA_REAL" && ! -L "$ICON_ROOT" && ! -L "$STATE_ROOT" ]] ||
  fail "a generated theme path is a symlink; no files were changed."
mkdir -p -- "$ICON_ROOT" "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
exec {lock_fd}>"$STATE_ROOT/dynamic-cursor.lock"
flock -n "$lock_fd" || fail "another cursor generation is running."

if [[ "$MODE" == "fallback" ]]; then
  PALETTE_FILE=""
else
  [[ -n "$PALETTE_ARG" ]] || PALETTE_ARG="$STATE_ROOT/matugen-icon-palette.json"
  [[ -f "$PALETTE_ARG" && ! -L "$PALETTE_ARG" ]] ||
    fail "the Matugen palette JSON is missing or unsafe."
  PALETTE_FILE="$(realpath -e -- "$PALETTE_ARG")"
  case "$PALETTE_FILE/" in "$STATE_ROOT/"*) ;; *) fail "the palette resolves outside Cronos state." ;; esac
fi

STAGE="$(mktemp -d "$ICON_ROOT/.cronos-cursor-stage.XXXXXXXX")" ||
  fail "could not create the cursor staging directory."
WORK="$(mktemp -d "$STATE_ROOT/.cronos-cursor-build.XXXXXXXX")" ||
  { rm -rf -- "$STAGE"; fail "could not create the private cursor build directory."; }
BACKUP=""
theme_installed=0
cleanup() {
  local status=$?
  if (( status != 0 && theme_installed == 1 )) && [[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] &&
     [[ -f "$THEME_DIR/.cronos-managed" ]] &&
     grep -Fqx 'cronos-dynamic-cursor-v1' "$THEME_DIR/.cronos-managed"; then
    rm -rf -- "$THEME_DIR" || printf 'cronos dynamic cursor: WARNING: could not remove a failed new theme.\n' >&2
    theme_installed=0
  fi
  if (( status != 0 )) && [[ -n "$BACKUP" && -d "$BACKUP" && ! -e "$THEME_DIR" && ! -L "$THEME_DIR" ]]; then
    mv -T -- "$BACKUP" "$THEME_DIR" || printf 'cronos dynamic cursor: WARNING: could not restore the previous theme.\n' >&2
    BACKUP=""
  fi
  [[ ! -d "$STAGE" ]] || rm -rf -- "$STAGE"
  [[ ! -d "$WORK" ]] || rm -rf -- "$WORK"
  if (( status == 0 )) && [[ -n "$BACKUP" && -d "$BACKUP" ]]; then rm -rf -- "$BACKUP"; fi
  return "$status"
}
trap cleanup EXIT

# Refuse symlinks/special files inside an existing managed theme. Keep unrelated
# user-added regular files when rebuilding a theme created by Cronos.
if [[ -e "$THEME_DIR" || -L "$THEME_DIR" ]]; then
  [[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] || fail "the existing cursor theme is not a real directory; it was preserved."
  [[ -f "$THEME_DIR/.cronos-managed" && ! -L "$THEME_DIR/.cronos-managed" ]] ||
    fail "the existing cursor theme is not Cronos-managed; it was preserved."
  grep -Fqx 'cronos-dynamic-cursor-v1' "$THEME_DIR/.cronos-managed" ||
    fail "the existing cursor theme marker is not recognized; it was preserved."
  python3 - "$THEME_DIR" <<'PY'
import os, stat, sys
root = sys.argv[1]
for base, dirs, files in os.walk(root, followlinks=False):
    for name in dirs + files:
        path = os.path.join(base, name)
        mode = os.lstat(path).st_mode
        if stat.S_ISLNK(mode) or not (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
            raise SystemExit("existing managed cursor theme contains a symlink or special file; it was preserved")
        if stat.S_ISREG(mode) and os.stat(path, follow_symlinks=False).st_nlink > 1:
            raise SystemExit("existing managed cursor theme contains a hard-linked file; it was preserved")
PY
  cp -a -- "$THEME_DIR/." "$STAGE/"
fi

python3 - "$PALETTE_FILE" "$MODE" "$WORK" "$STAGE" <<'PY'
import json, os, pathlib, re, shutil, subprocess, sys

palette_path, mode, work_arg, stage_arg = sys.argv[1:5]
work, stage = pathlib.Path(work_arg), pathlib.Path(stage_arg)
fallback = {"primary":"#6487F5","surface":"#111827","on_surface":"#E9EDF7","outline":"#64748B"}

def stop(message):
    print("cronos dynamic cursor: ERROR: " + message, file=sys.stderr)
    raise SystemExit(1)

palette = fallback
if mode != "fallback":
    try:
        with open(palette_path, encoding="utf-8") as stream:
            palette = json.load(stream)
    except (OSError, json.JSONDecodeError) as exc:
        stop("cannot read the Matugen palette: " + str(exc))
    if not isinstance(palette, dict):
        stop("the Matugen palette is not a JSON object.")

def get_color(key):
    value = palette.get(key, fallback[key])
    if not isinstance(value, str) or not re.fullmatch(r"#[0-9a-fA-F]{6}", value):
        stop("the Matugen " + key + " color is not a six-digit hex value.")
    return value.upper()

accent, surface, text_color, outline = (get_color(k) for k in ("primary","surface","on_surface","outline"))

shapes = [
 ("arrow", ["left_ptr","default","arrow","top_left_arrow"], .125,.0625,
  f'<path d="M8 5 L8 53 L21 41 L30 59 L39 55 L30 37 L49 37 Z" fill="{accent}" stroke="{surface}" stroke-width="4" stroke-linejoin="round"/><path d="M13 13v30l8-8" fill="none" stroke="{text_color}" stroke-opacity=".72" stroke-width="2.2"/>'),
 ("hand", ["pointer","hand","hand1","pointing_hand","openhand","closedhand"], .48,.18,
  f'<path d="M21 33V17a4 4 0 0 1 8 0v12-7a3.5 3.5 0 0 1 7 0v7-5a3.5 3.5 0 0 1 7 0v7-3a3.5 3.5 0 0 1 7 0v13c0 9-6 16-15 16h-3c-6 0-10-3-13-8l-6-10a4 4 0 0 1 7-4z" fill="{accent}" stroke="{surface}" stroke-width="3.5" stroke-linejoin="round"/>'),
 ("text", ["xterm","text","ibeam","vertical_text"], .5,.5,
  f'<path d="M18 10h28 M32 10v44 M18 54h28" fill="none" stroke="{surface}" stroke-width="8" stroke-linecap="round"/><path d="M18 10h28 M32 10v44 M18 54h28" fill="none" stroke="{accent}" stroke-width="4" stroke-linecap="round"/>'),
 ("wait", ["watch","wait"], .5,.5,
  f'<circle cx="32" cy="32" r="21" fill="none" stroke="{surface}" stroke-width="9"/><path d="M32 11a21 21 0 0 1 20 14" fill="none" stroke="{accent}" stroke-width="7" stroke-linecap="round"/>'),
 ("progress", ["left_ptr_watch","progress","half-busy"], .125,.0625,
  f'<circle cx="43" cy="43" r="16" fill="{surface}" stroke="{accent}" stroke-width="4"/><path d="M43 31v12l8 5" fill="none" stroke="{text_color}" stroke-width="3" stroke-linecap="round"/><path d="M7 5v43l12-12 7 15 7-4-7-15 13-1z" fill="{accent}" stroke="{surface}" stroke-width="3"/>'),
 ("crosshair", ["cross","crosshair","tcross","cross_reverse"], .5,.5,
  f'<circle cx="32" cy="32" r="13" fill="none" stroke="{surface}" stroke-width="8"/><circle cx="32" cy="32" r="13" fill="none" stroke="{accent}" stroke-width="4"/><path d="M32 4v16 M32 44v16 M4 32h16 M44 32h16" stroke="{accent}" stroke-width="4" stroke-linecap="round"/>'),
 ("move", ["fleur","move","all_scroll"], .5,.5,
  f'<path d="M32 5l-9 10h6v12H17v-6L7 32l10 11v-7h12v12h-6l9 10 10-10h-6V36h12v6l10-10-10-11v6H36V15h6z" fill="{accent}" stroke="{surface}" stroke-width="3"/>'),
 ("not-allowed", ["forbidden","not-allowed","no-drop","dnd-none"], .5,.5,
  f'<circle cx="32" cy="32" r="22" fill="{surface}" stroke="{accent}" stroke-width="5"/><path d="M17 17l30 30" stroke="{text_color}" stroke-width="7" stroke-linecap="round"/>'),
 ("ew-resize", ["sb_h_double_arrow","ew-resize","col-resize","h_double_arrow"], .5,.5,
  f'<path d="M5 32l14-13v9h26v-9l14 13-14 13v-9H19v9z" fill="{accent}" stroke="{surface}" stroke-width="3"/>'),
 ("ns-resize", ["sb_v_double_arrow","ns-resize","row-resize","v_double_arrow"], .5,.5,
  f'<path d="M32 5l13 14h-9v26h9L32 59 19 45h9V19h-9z" fill="{accent}" stroke="{surface}" stroke-width="3"/>'),
]

def svg(paths):
    return '<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">' + paths + '</svg>\n'

working = work / "working"
hypr = working / "hyprcursors"
hypr.mkdir(parents=True)
(working / "manifest.hl").write_text(
    "name = Cronos-Dynamic-Cursor\n"
    "description = Matugen wallpaper-derived Cronos cursor theme\n"
    "version = 0.1\n"
    "cursors_directory = hyprcursors\n", encoding="utf-8")
for name, aliases, hx, hy, paths in shapes:
    folder = hypr / name
    folder.mkdir()
    (folder / "image.svg").write_text(svg(paths), encoding="utf-8")
    (folder / "meta.hl").write_text(
        "resize_algorithm = bilinear\n"
        f"hotspot_x = {hx}\n"
        f"hotspot_y = {hy}\n"
        "define_override = " + ";".join(aliases) + "\n"
        "define_size = 24,image.svg\n", encoding="utf-8")

compiled_parent = work / "compiled"
compiled_parent.mkdir()
try:
    subprocess.run(["hyprcursor-util","--create",str(working),"--output",str(compiled_parent)],
                   check=True, text=True, capture_output=True)
except subprocess.CalledProcessError as exc:
    stop("hyprcursor-util could not compile the native cursor theme: " + (exc.stderr or exc.stdout or str(exc)))
compiled = [p for p in compiled_parent.iterdir() if p.is_dir() and p.name.startswith("theme_")]
if len(compiled) != 1 or not (compiled[0] / "hyprcursors").is_dir():
    stop("hyprcursor-util did not produce exactly one complete compiled theme.")
compiled = compiled[0]
shutil.copytree(compiled / "hyprcursors", stage / "hyprcursors", dirs_exist_ok=True)
shutil.copyfile(compiled / "manifest.hl", stage / "manifest.hl")

xcursor_work = work / "xcursor"
xcursor_work.mkdir()
cursor_dir = stage / "cursors"
cursor_dir.mkdir(exist_ok=True)
for name, aliases, hx, hy, paths in shapes:
    svg_path = xcursor_work / (name + ".svg")
    svg_path.write_text(svg(paths), encoding="utf-8")
    lines = []
    for size in (32,48,64):
        png = xcursor_work / f"{name}-{size}.png"
        try:
            subprocess.run(["rsvg-convert","--width",str(size),"--height",str(size),
                            "--output",str(png),str(svg_path)], check=True, text=True, capture_output=True)
        except subprocess.CalledProcessError as exc:
            stop("rsvg-convert could not render a cursor image: " + (exc.stderr or exc.stdout or str(exc)))
        lines.append(f"{size} {round(size*hx)} {round(size*hy)} {png.name}")
    conf = xcursor_work / (name + ".conf")
    conf.write_text("\n".join(lines) + "\n", encoding="utf-8")
    binary = xcursor_work / (name + ".cursor")
    try:
        subprocess.run(["xcursorgen","-p",str(xcursor_work),str(conf),str(binary)],
                       check=True, text=True, capture_output=True)
    except subprocess.CalledProcessError as exc:
        stop("xcursorgen could not compile an XCursor image: " + (exc.stderr or exc.stdout or str(exc)))
    for alias in aliases:
        shutil.copyfile(binary, cursor_dir / alias)

(stage / "index.theme").write_text(
    "[Icon Theme]\nName=Cronos-Dynamic-Cursor\n"
    "Comment=Matugen wallpaper-derived cursor theme\n"
    "Inherits=Vimix-cursors\nExample=left_ptr\n", encoding="utf-8")
(stage / ".cronos-managed").write_text("cronos-dynamic-cursor-v1\n", encoding="utf-8")

for base, dirs, files in os.walk(stage):
    os.chmod(base, 0o755)
    for name in files:
        os.chmod(os.path.join(base, name), 0o644)

# Publish only the non-sensitive palette consumed by the separate SDDM greeter.
def luminance(value):
    rgb = [int(value[i:i+2],16)/255 for i in (1,3,5)]
    linear = [x/12.92 if x <= .04045 else ((x+.055)/1.055)**2.4 for x in rgb]
    return .2126*linear[0] + .7152*linear[1] + .0722*linear[2]
def contrast(a,b):
    high,low=sorted((luminance(a),luminance(b)),reverse=True)
    return (high+.05)/(low+.05)
payload = {
 "accent": accent,
 "accentText": "#101521" if contrast(accent,"#101521") >= contrast(accent,"#FFFFFF") else "#FFFFFF",
 "surface": surface,
 "text": text_color,
 "outline": outline
}
(work / "sddm-palette.json").write_text(json.dumps(payload,separators=(",",":")) + "\n", encoding="utf-8")
print(f"Generated {len(shapes)} Matugen cursor shapes in Hyprcursor and XCursor formats using {accent}.")
PY

SDDM_PALETTE="/var/tmp/cronos-sddm-palette.json"
if [[ "${CRONOS_CURSOR_TEST_MODE:-0}" == "1" ]]; then
  SDDM_PALETTE="${CRONOS_CURSOR_TEST_PALETTE_PATH:-}"
  [[ "$SDDM_PALETTE" == /tmp/* ]] || fail "test palette destination must remain beneath /tmp."
elif [[ "${CRONOS_CURSOR_TEST_MODE:-0}" != "0" ]]; then
  fail "invalid cursor test-mode flag."
fi

python3 - "$SDDM_PALETTE" <<'PY'
import os, pathlib, stat, sys
path = pathlib.Path(sys.argv[1])
parent = path.parent
if parent.is_symlink() or not parent.is_dir():
    raise SystemExit("cronos dynamic cursor: SDDM palette directory is missing or unsafe.")
if str(path) == "/var/tmp/cronos-sddm-palette.json":
    info = os.stat(parent, follow_symlinks=False)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid != 0 or not (info.st_mode & stat.S_ISVTX):
        raise SystemExit("cronos dynamic cursor: /var/tmp is not a root-owned sticky directory.")
else:
    resolved = parent.resolve(strict=True)
    if os.path.commonpath((str(resolved), "/tmp")) != "/tmp" or os.stat(resolved).st_uid != os.getuid():
        raise SystemExit("cronos dynamic cursor: test palette directory is outside its safe temporary location.")
if os.path.lexists(path):
    info = os.lstat(path)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
        raise SystemExit("cronos dynamic cursor: existing SDDM palette is not a regular file owned by this user.")
PY

# The target is in the same filesystem as the staged directory; rename is atomic.
if [[ -e "$THEME_DIR" || -L "$THEME_DIR" ]]; then
  [[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] || fail "the cursor destination changed during generation."
  BACKUP="$ICON_ROOT/.cronos-cursor-backup.$$"
  [[ ! -e "$BACKUP" && ! -L "$BACKUP" ]] || fail "cursor backup path already exists."
  mv -T -- "$THEME_DIR" "$BACKUP"
fi
mv -T -- "$STAGE" "$THEME_DIR" || fail "could not install the generated cursor theme."
STAGE=""
theme_installed=1
python3 - "$WORK/sddm-palette.json" "$SDDM_PALETTE" <<'PY'
import os, pathlib, shutil, stat, sys, tempfile
source, destination = map(pathlib.Path, sys.argv[1:3])
parent = destination.parent
if parent.is_symlink() or not parent.is_dir():
    raise SystemExit("cronos dynamic cursor: SDDM palette directory changed during publication.")
if os.path.lexists(destination):
    info = os.lstat(destination)
    if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
        raise SystemExit("cronos dynamic cursor: existing SDDM palette became unsafe.")
fd, temporary = tempfile.mkstemp(prefix=".cronos-sddm-palette.", dir=parent)
try:
    with os.fdopen(fd, "wb") as out, source.open("rb") as inp:
        shutil.copyfileobj(inp, out)
        out.flush()
        os.fsync(out.fileno())
    os.chmod(temporary, 0o644)
    os.replace(temporary, destination)
except Exception:
    try: os.unlink(temporary)
    except FileNotFoundError: pass
    raise
PY

# Hyprland caches the active Hyprcursor theme. Reload it after replacing the
# generated files so wallpaper changes become visible in the current session.
# Initial setup and non-Hyprland invocations simply leave the files ready for
# the next session.
if [[ -n "${WAYLAND_DISPLAY:-}" && -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]] &&
   command -v hyprctl >/dev/null 2>&1; then
  if hyprctl setcursor Cronos-Dynamic-Cursor 24 >/dev/null 2>&1; then
    say "Reloaded the active Hyprland cursor manager."
  else
    say "WARNING: the active Hyprland cursor manager could not be reloaded; the new theme will apply on the next session." >&2
  fi
fi

say "Cronos-Dynamic-Cursor is ready for Hyprcursor and XCursor clients."
say "SDDM's non-sensitive accent palette was refreshed."
