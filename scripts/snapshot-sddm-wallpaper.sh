#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
fail() { printf 'cronos SDDM wallpaper snapshot: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos SDDM wallpaper snapshot: %s\n' "$*"; }
while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    -h|--help)
      cat <<'USAGE'
Usage: scripts/snapshot-sddm-wallpaper.sh [--dry-run | --apply] [HOME]

The default is a read-only preview of the current DMS wallpaper. --apply
requires root via sudo and an exact interactive confirmation. It copies the
selected local image to /var/lib/cronos/sddm/background for SDDM only.

Allowed sources are the invoking user's home directory or the approved,
mounted ext4 data SSD. Original wallpaper files are never modified.
USAGE
      exit 0
      ;;
    *) fail "unknown argument: $1" ;;
  esac
done

FINDMNT_BIN="${CRONOS_SDDM_FINDMNT:-findmnt}"
MOUNTPOINT_BIN="${CRONOS_SDDM_MOUNTPOINT:-mountpoint}"
GETENT_BIN="${CRONOS_SDDM_GETENT:-getent}"
PYTHON_BIN="${CRONOS_SDDM_PYTHON:-python3}"
STAT_BIN="${CRONOS_SDDM_STAT:-stat}"
TARGET_DIR="${CRONOS_SDDM_WALLPAPER_TARGET_DIR:-/var/lib/cronos/sddm}"
DATA_MOUNT="${CRONOS_SDDM_DATA_MOUNT:-/mnt/SSD SATA}"
DATA_UUID="${CRONOS_SDDM_DATA_UUID:-17245c0f-83b2-4f51-ae23-fedac9c1c7c0}"
MAX_BYTES="${CRONOS_SDDM_WALLPAPER_MAX_BYTES:-104857600}"

for command_name in realpath "$FINDMNT_BIN" "$MOUNTPOINT_BIN" "$GETENT_BIN" "$PYTHON_BIN" "$STAT_BIN" install mktemp mv rm; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done
[[ "$MAX_BYTES" =~ ^[0-9]+$ ]] || fail "the maximum image size is invalid."
(( MAX_BYTES > 0 )) || fail "the maximum image size must be positive."

if [[ -n "${1:-}" ]]; then
  REQUESTED_HOME="$1"
else
  REQUESTED_HOME=""
fi

CALLING_UID="${SUDO_UID:-$EUID}"
[[ "$CALLING_UID" =~ ^[0-9]+$ ]] || fail "the calling user's UID is unavailable."
[[ "$CALLING_UID" -ne 0 ]] || fail "run this command from the desktop user's account."
PASSWD_ENTRY="$("$GETENT_BIN" passwd "$CALLING_UID")" || fail "could not identify the calling desktop user."
IFS=: read -r USER_NAME _ _ _ _ PASSWD_HOME _ <<< "$PASSWD_ENTRY"
[[ -n "$PASSWD_HOME" && "$PASSWD_HOME" == /* && "$PASSWD_HOME" != "/" ]] ||
  fail "the calling user's home directory is invalid."
[[ -z "$REQUESTED_HOME" || "$REQUESTED_HOME" == "$PASSWD_HOME" ]] ||
  fail "the supplied home path does not match the invoking user."

[[ -d "$PASSWD_HOME" && ! -L "$PASSWD_HOME" ]] || fail "the invoking user's home directory is missing or a symlink."
HOME_REAL="$(realpath -e -- "$PASSWD_HOME")"
[[ "$("$STAT_BIN" -c %u -- "$HOME_REAL")" == "$CALLING_UID" ]] ||
  fail "the invoking user's home directory is not owned by that user."

SESSION="$HOME_REAL/.local/state/dms/session.json"
[[ -f "$SESSION" && ! -L "$SESSION" && -r "$SESSION" ]] ||
  fail "the current user's DMS session file is missing, unreadable, or a symlink."
[[ "$("$STAT_BIN" -c %u -- "$SESSION")" == "$CALLING_UID" ]] ||
  fail "the DMS session file is not owned by the invoking user."

SOURCE="$("$PYTHON_BIN" - "$SESSION" <<'PY'
import json
import sys

try:
    with open(sys.argv[1], "r", encoding="utf-8") as stream:
        session = json.load(stream)
except (OSError, json.JSONDecodeError) as exc:
    print(f"cronos SDDM wallpaper snapshot: cannot read the DMS session: {exc}", file=sys.stderr)
    raise SystemExit(1)

source = session.get("wallpaperPath") if isinstance(session, dict) else None
if not isinstance(source, str) or not source or not source.startswith("/"):
    print("cronos SDDM wallpaper snapshot: DMS has no absolute local wallpaperPath.", file=sys.stderr)
    raise SystemExit(1)
print(source)
PY
)" || fail "could not determine the current DMS wallpaper."
[[ -f "$SOURCE" ]] || fail "the current DMS wallpaper is not a regular image file."
SOURCE_REAL="$(realpath -e -- "$SOURCE")"
[[ -f "$SOURCE_REAL" ]] || fail "the resolved DMS wallpaper is not a regular file."

case "$SOURCE_REAL/" in
  "$HOME_REAL/"*)
    SOURCE_LOCATION="user home"
    ;;
  "$DATA_MOUNT/"*)
    [[ ! -L "$DATA_MOUNT" && -d "$DATA_MOUNT" ]] || fail "the approved data mountpoint is unavailable."
    "$MOUNTPOINT_BIN" -q -- "$DATA_MOUNT" || fail "the approved data SSD is not mounted."
    source_uuid="$("$FINDMNT_BIN" -rn -T "$SOURCE_REAL" -o UUID 2>/dev/null)" ||
      fail "cannot verify the wallpaper's source filesystem."
    mount_uuid="$("$FINDMNT_BIN" -rn -T "$DATA_MOUNT" -o UUID 2>/dev/null)" ||
      fail "cannot verify the approved data SSD."
    [[ "$source_uuid" == "$DATA_UUID" && "$mount_uuid" == "$DATA_UUID" ]] ||
      fail "the wallpaper source is not on the approved data SSD UUID."
    SOURCE_LOCATION="approved data SSD"
    ;;
  *)
    fail "wallpaper source resolves outside the user's home and the approved mounted data SSD."
    ;;
esac

source_owner="$("$STAT_BIN" -c %u -- "$SOURCE_REAL")"
[[ "$source_owner" == "$CALLING_UID" ]] ||
  fail "the wallpaper file is not owned by the invoking user."
source_size="$("$STAT_BIN" -c %s -- "$SOURCE_REAL")"
[[ "$source_size" =~ ^[0-9]+$ ]] || fail "cannot determine the wallpaper file size."
(( source_size > 0 && source_size <= MAX_BYTES )) ||
  fail "the wallpaper must be non-empty and no larger than $MAX_BYTES bytes."

extension="${SOURCE_REAL##*.}"
extension="${extension,,}"
case "$extension" in
  jpg|jpeg|png|webp|bmp) ;;
  *) fail "unsupported SDDM wallpaper format '.$extension'; use JPG, PNG, WebP, or BMP." ;;
esac
"$PYTHON_BIN" - "$SOURCE_REAL" "$extension" <<'PY'
import sys

path, extension = sys.argv[1:3]
try:
    with open(path, "rb") as image:
        header = image.read(16)
except OSError as exc:
    print(f"cronos SDDM wallpaper snapshot: cannot read image header: {exc}", file=sys.stderr)
    raise SystemExit(1)

valid = {
    "jpg": header.startswith(bytes.fromhex("ffd8ff")),
    "jpeg": header.startswith(bytes.fromhex("ffd8ff")),
    "png": header.startswith(bytes.fromhex("89504e470d0a1a0a")),
    "webp": len(header) >= 12 and header[:4] == b"RIFF" and header[8:12] == b"WEBP",
    "bmp": header.startswith(b"BM"),
}
if not valid.get(extension, False):
    print(f"cronos SDDM wallpaper snapshot: the file contents do not match its .{extension} extension.", file=sys.stderr)
    raise SystemExit(1)
PY

TARGET="$TARGET_DIR/background"
printf 'Current DMS wallpaper: %s\n' "$SOURCE_REAL"
printf 'Source: %s\n' "$SOURCE_LOCATION"
printf 'Size: %s bytes\n' "$source_size"
printf 'SDDM snapshot: %s\n' "$TARGET"

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; the wallpaper source and system files were not changed."
  exit 0
fi
[[ "$EUID" -eq 0 && -n "${SUDO_UID:-}" ]] ||
  fail "--apply must be run through sudo from the invoking desktop account."
[[ -r /dev/tty && -t 0 && -t 1 ]] ||
  fail "--apply requires an interactive terminal and explicit approval."
printf '\nCopy the current wallpaper into the private SDDM snapshot? The original image will remain unchanged. [yes/NO] '
IFS= read -r answer </dev/tty || fail "could not read explicit approval."
[[ "$answer" == "yes" ]] || { say "cancelled; no files were changed."; exit 0; }

[[ "$TARGET_DIR" == "/var/lib/cronos/sddm" ]] ||
  fail "the snapshot destination must remain the private Cronos SDDM directory."
[[ ! -L /var/lib/cronos && ! -L "$TARGET_DIR" ]] ||
  fail "the Cronos snapshot directory is a symlink; no files were changed."
for managed_dir in /var/lib/cronos "$TARGET_DIR"; do
  if [[ -e "$managed_dir" ]]; then
    [[ -d "$managed_dir" ]] || fail "$managed_dir is not a directory."
    [[ "$("$STAT_BIN" -c %u -- "$managed_dir")" == 0 ]] ||
      fail "$managed_dir is not root-owned; it was preserved."
    mode="$("$STAT_BIN" -c %a -- "$managed_dir")"
    [[ "$mode" =~ ^[0-7]{3,4}$ ]] || fail "cannot verify permissions on $managed_dir."
    (( (8#$mode & 0022) == 0 )) || fail "$managed_dir is group/world writable; it was preserved."
  fi
done
if [[ -e "$TARGET" || -L "$TARGET" ]]; then
  [[ -f "$TARGET" && ! -L "$TARGET" ]] ||
    fail "the existing SDDM snapshot is not a regular file; it was preserved."
  [[ "$("$STAT_BIN" -c %u -- "$TARGET")" == 0 ]] ||
    fail "the existing SDDM snapshot is not root-owned; it was preserved."
fi

install -d -o root -g root -m 0755 -- "$TARGET_DIR"
temporary="$(mktemp "$TARGET_DIR/.background.XXXXXXXX")" ||
  fail "could not create a private temporary snapshot."
cleanup() {
  [[ ! -e "$temporary" ]] || rm -f -- "$temporary"
}
trap cleanup EXIT
install -o root -g root -m 0644 -- "$SOURCE_REAL" "$temporary"
mv -fT -- "$temporary" "$TARGET"
say "updated the SDDM wallpaper snapshot. The original wallpaper was not changed."
