#!/usr/bin/env bash
set -Eeuo pipefail

fail() {
  printf 'cronos DMS session setup: %s\n' "$*" >&2
  exit 1
}

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
command -v Hyprland >/dev/null 2>&1 || fail "Hyprland is not installed."
command -v dms >/dev/null 2>&1 || fail "Dux Shell (DMS) is not installed."
command -v systemctl >/dev/null 2>&1 || fail "systemctl is not available."
command -v realpath >/dev/null 2>&1 || fail "realpath is required."
command -v install >/dev/null 2>&1 || fail "install (coreutils) is required."
command -v cmp >/dev/null 2>&1 || fail "cmp (diffutils) is required."
command -v python >/dev/null 2>&1 || fail "python is required for safe DMS settings initialization."

version_line="$(Hyprland --version 2>&1)" || fail "could not read the Hyprland version."
version="$(grep -oE '[0-9]+\.[0-9]+\.[0-9]+' <<< "$version_line" | head -n 1)"
[[ -n "$version" ]] || fail "could not parse Hyprland version from: $version_line"

major="${version%%.*}"
rest="${version#*.}"
minor="${rest%%.*}"
if (( major == 0 && minor < 57 )); then
  fail "Hyprland 0.57.0 or newer is required for the native session target; found $version."
fi

printf 'Configuring DMS for Hyprland %s...\n' "$version"
printf 'DMS setup creates missing starter files and preserves non-empty user files.\n'

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

[[ -f "$ROOT/scripts/configure-focus-follows-mouse.py" && ! -L "$ROOT/scripts/configure-focus-follows-mouse.py" ]] ||
  fail "the trusted DMS focus setup helper is missing or unsafe."
[[ -f "$ROOT/scripts/configure-dwindle-pseudotile.py" && ! -L "$ROOT/scripts/configure-dwindle-pseudotile.py" ]] ||
  fail "the trusted Dwindle pseudotile setup helper is missing or unsafe."
HOME_REAL="$(realpath -e -- "$HOME")"
CONFIG_BASE="${XDG_CONFIG_HOME:-$HOME_REAL/.config}"
CONFIG_REAL="$(realpath -m -- "$CONFIG_BASE")"
case "$CONFIG_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_CONFIG_HOME resolves outside HOME and was refused: $CONFIG_REAL" ;;
esac
LOCAL_BIN="$HOME_REAL/.local/bin"
USER_UNITS="$CONFIG_REAL/systemd/user"
assert_home_destination() {
  local destination="$1" parent_real
  parent_real="$(realpath -m -- "$(dirname -- "$destination")")"
  case "$parent_real/" in
    "$HOME_REAL/"*) ;;
    *) fail "destination resolves outside HOME and was refused: $destination" ;;
  esac
}
install_managed_file() {
  local source="$1" destination="$2" mode="$3"
  [[ -f "$source" ]] || fail "required Cronos source is missing: $source"
  assert_home_destination "$destination"
  if [[ -e "$destination" || -L "$destination" ]]; then
    if [[ -f "$destination" && ! -L "$destination" ]] && cmp -s -- "$source" "$destination"; then
      return 0
    fi
    fail "refusing to overwrite an existing Cronos helper or service: $destination"
  fi
  install -D -m "$mode" -- "$source" "$destination"
}
# Validate both paths before writing either file, preventing partial installation.
assert_home_destination "$LOCAL_BIN/cronos-dms-safety-defaults"
assert_home_destination "$LOCAL_BIN/cronos-update"
assert_home_destination "$LOCAL_BIN/cronos-timeshift-setup"
assert_home_destination "$LOCAL_BIN/cronos-sddm-wallpaper"
assert_home_destination "$LOCAL_BIN/cronos-display-setup"
assert_home_destination "$HOME_REAL/.local/libexec/cronos/configure-thunar.sh"
assert_home_destination "$HOME_REAL/.local/libexec/cronos/configure-timeshift.sh"
assert_home_destination "$HOME_REAL/.local/libexec/cronos/snapshot-sddm-wallpaper.sh"
assert_home_destination "$HOME_REAL/.local/share/applications/cronos-timeshift-setup.desktop"
assert_home_destination "$HOME_REAL/.local/share/applications/cronos-sddm-wallpaper.desktop"
assert_home_destination "$CONFIG_REAL/matugen/templates/cronos-icon-palette.json"
assert_home_destination "$HOME_REAL/.local/libexec/cronos/generate-papirus-overlay.sh"
assert_home_destination "$USER_UNITS/cronos-dms-safety-defaults.service"
assert_home_destination "$USER_UNITS/cronos-thunar-setup.service"
assert_home_destination "$USER_UNITS/cronos-acceptance-session.service"
assert_home_destination "$USER_UNITS/cronos-display-setup.service"
install_managed_file "$ROOT/scripts/configure-dms-safety-defaults.sh" "$LOCAL_BIN/cronos-dms-safety-defaults" 0755
install_managed_file "$ROOT/scripts/configure-display.sh" "$LOCAL_BIN/cronos-display-setup" 0755
install_managed_file "$ROOT/scripts/configure-thunar.sh" "$HOME_REAL/.local/libexec/cronos/configure-thunar.sh" 0755
install_managed_file "$ROOT/scripts/cronos-update.sh" "$LOCAL_BIN/cronos-update" 0755
install_managed_file "$ROOT/scripts/configure-timeshift.sh" "$HOME_REAL/.local/libexec/cronos/configure-timeshift.sh" 0644
install_managed_file "$ROOT/scripts/cronos-timeshift-setup.sh" "$LOCAL_BIN/cronos-timeshift-setup" 0755
install_managed_file "$ROOT/config/applications/cronos-timeshift-setup.desktop" "$HOME_REAL/.local/share/applications/cronos-timeshift-setup.desktop" 0644
install_managed_file "$ROOT/scripts/snapshot-sddm-wallpaper.sh" "$HOME_REAL/.local/libexec/cronos/snapshot-sddm-wallpaper.sh" 0644
install_managed_file "$ROOT/scripts/cronos-sddm-wallpaper.sh" "$LOCAL_BIN/cronos-sddm-wallpaper" 0755
install_managed_file "$ROOT/config/applications/cronos-sddm-wallpaper.desktop" "$HOME_REAL/.local/share/applications/cronos-sddm-wallpaper.desktop" 0644
install_managed_file "$ROOT/config/matugen/templates/cronos-icon-palette.json" "$CONFIG_REAL/matugen/templates/cronos-icon-palette.json" 0644
install_managed_file "$ROOT/config/systemd/user/cronos-dms-safety-defaults.service" "$USER_UNITS/cronos-dms-safety-defaults.service" 0644
install_managed_file "$ROOT/config/systemd/user/cronos-thunar-setup.service" "$USER_UNITS/cronos-thunar-setup.service" 0644
install_managed_file "$ROOT/config/systemd/user/cronos-acceptance-session.service" "$USER_UNITS/cronos-acceptance-session.service" 0644
install_managed_file "$ROOT/config/systemd/user/cronos-display-setup.service" "$USER_UNITS/cronos-display-setup.service" 0644

# Queue the explicitly approved no-idle/update policy even if a DMS profile
# already exists; only the selected safety/update keys will be changed.
[[ ! -L "$CONFIG_REAL/dms" ]] || fail "DMS configuration directory is a symlink; it was preserved."

STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused: $STATE_REAL" ;;
esac
STATE_ROOT="$(realpath -m -- "$STATE_REAL/cronos")"
case "$STATE_ROOT/" in
  "$HOME_REAL/"*) ;;
  *) fail "Cronos state directory resolves outside HOME and was refused: $STATE_ROOT" ;;
esac
[[ ! -L "$STATE_ROOT" ]] || fail "Cronos state directory is a symlink; it was preserved."
mkdir -p -- "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
if [[ ! -e "$STATE_ROOT/dms-safety-defaults.pending" && ! -e "$STATE_ROOT/dms-safety-defaults.applied" ]]; then
  install -m 600 /dev/null "$STATE_ROOT/dms-safety-defaults.pending"
  printf "Queued approved DMS power/screen safety defaults.\n"
fi

# Seed DMS settings only when no profile exists. Existing user settings are never overwritten.
[[ -f "$ROOT/scripts/seed-dms-settings.py" && ! -L "$ROOT/scripts/seed-dms-settings.py" ]] ||
  fail "the safe DMS settings initializer is missing or unsafe."
python "$ROOT/scripts/seed-dms-settings.py"

# Use DMS's documented headless mode with the approved desktop choices.
# This avoids the interactive privilege/compositor/terminal/systemd wizard.
# --skip-existing prevents overwriting DMS files already deployed or customized.
# Systemd remains enabled by default; the explicit unit integration below is
# intentionally retained as an idempotent verification/reconciliation step.
printf 'Using approved DMS setup: Hyprland, Kitty and systemd (non-interactive).\\n'
dms setup headless --compositor hyprland --terminal kitty --skip-existing

# DMS creates this file before the migration. Preserve every existing layout
# preference and enable only the global Dwindle pseudotile option.
python3 "$ROOT/scripts/configure-dwindle-pseudotile.py" "$CONFIG_REAL/hypr/dms/layout.lua"

# DMS's --no-systemd mode rewrites its startup hook to launch "dms run"
# directly and omits the systemd/DBus environment setup. Cronos uses the
# native Hyprland 0.57+ systemd session target, so retain DMS's systemd mode.
# Repair only the known DMS-managed legacy startup hook; all other user
# settings in hyprland.lua remain byte-for-byte unchanged.
HYPRLAND_CONFIG="$CONFIG_REAL/hypr/hyprland.lua"
[[ -f "$HYPRLAND_CONFIG" && ! -L "$HYPRLAND_CONFIG" ]] ||
  fail "DMS did not create a regular Hyprland Lua config at $HYPRLAND_CONFIG."
[[ "$(stat -c '%u' -- "$HYPRLAND_CONFIG")" == "$(id -u)" ]] ||
  fail "the Hyprland Lua config is not owned by the desktop user; it was preserved."
[[ "$(stat -c '%h' -- "$HYPRLAND_CONFIG")" == 1 ]] ||
  fail "the Hyprland Lua config has multiple hard links; it was preserved."
python - "$HYPRLAND_CONFIG" <<'PY'
import os
import re
import shutil
import stat
import sys
import tempfile
from datetime import datetime

path = os.path.abspath(sys.argv[1])
with open(path, "r", encoding="utf-8") as stream:
    original = stream.read()

begin = "-- DMS_STARTUP_BEGIN"
end = "-- DMS_STARTUP_END"
if original.count(begin) != 1 or original.count(end) != 1:
    raise SystemExit("Expected exactly one DMS startup marker pair; Hyprland config was preserved.")
start = original.index(begin)
finish = original.index(end)
if finish <= start:
    raise SystemExit("DMS startup markers are out of order; Hyprland config was preserved.")
block = original[start:finish]

dbus_hook = 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")'
standalone_hook = 'hl.exec_cmd("dms run")'
manual_target_hook = 'hl.exec_cmd("systemctl --user start hyprland-session.target")'

# DMS's pre-systemd startup hook can be migrated safely by replacing only
# its known standalone launch call. Retain any DMS-provided hl.env defaults.
if standalone_hook in block:
    if block.count(standalone_hook) != 1 or dbus_hook in block or manual_target_hook in block:
        raise SystemExit("DMS startup block contains mixed or repeated launch modes; config was preserved.")
    block = block.replace(standalone_hook, dbus_hook, 1)

# The DMS 2.1 systemd template still carries the legacy explicit target-start
# command. Arch's Hyprland 0.57+ package already starts this target natively.
# Keep the required D-Bus environment import, but remove the duplicate target
# start so the systemd service is activated only by Hyprland itself.
if manual_target_hook in block:
    if block.count(manual_target_hook) != 1 or dbus_hook not in block:
        raise SystemExit("DMS startup block has an unrecognized manual session-target hook; config was preserved.")
    target_block = re.compile(
        r'\s*if not os\.getenv\("HYPRLAND_NO_SD_TARGET"\) then\s*'
        r'hl\.exec_cmd\("systemctl --user start hyprland-session\.target"\)\s*'
        r'end\s*'
    )
    block, removed = target_block.subn("\\n", block)
    if removed == 0:
        # Also support the equivalent older unconditional DMS target call.
        block, removed = re.subn(
            r'\s*hl\.exec_cmd\("systemctl --user start hyprland-session\.target"\)\s*',
            "\\n",
            block,
        )
    if removed != 1:
        raise SystemExit("Could not safely remove the duplicate session-target start; config was preserved.")

if dbus_hook not in block:
    raise SystemExit("DMS startup block has no supported systemd environment-import hook; config was preserved.")
if standalone_hook in block or manual_target_hook in block:
    raise SystemExit("A duplicate DMS/session-target launch hook remains; config was preserved.")

updated = original[:start] + block + original[finish:]
if updated == original:
    print("DMS Hyprland startup already uses one native systemd session.")
    raise SystemExit(0)

info = os.stat(path, follow_symlinks=False)
if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_nlink != 1:
    raise SystemExit("Hyprland config changed during validation; it was preserved.")

stamp = datetime.now().strftime("%Y%m%d-%H%M%S-%f")
backup = f"{path}.cronos-backup-{stamp}"
shutil.copy2(path, backup, follow_symlinks=False)

fd, temporary = tempfile.mkstemp(prefix=f".{os.path.basename(path)}.", dir=os.path.dirname(path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        stream.write(updated)
        stream.flush()
        os.fsync(stream.fileno())
        os.fchmod(stream.fileno(), stat.S_IMODE(info.st_mode))
    os.replace(temporary, path)
except Exception:
    try:
        os.unlink(temporary)
    except FileNotFoundError:
        pass
    raise

print(f"Migrated DMS startup to one native Hyprland session; original config backed up to {backup}")
PY
grep -Fq 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")' "$HYPRLAND_CONFIG" ||
  fail "the Hyprland startup config does not import its Wayland environment into systemd."
if grep -Fq 'hl.exec_cmd("systemctl --user start hyprland-session.target")' "$HYPRLAND_CONFIG"; then
  fail "Hyprland 0.57+ starts its own session target; the duplicate manual target hook must be removed."
fi
if grep -Fq 'hl.exec_cmd("dms run")' "$HYPRLAND_CONFIG"; then
  fail "DMS is still configured to launch standalone alongside its systemd service."
fi

printf 'Configuring and verifying focus-follows-mouse in the active DMS Lua configuration...\n'
python3 "$ROOT/scripts/configure-focus-follows-mouse.py" --apply --yes

# Thunar/Xfconf needs the graphical user bus. A session one-shot applies
# these settings after Hyprland and DMS have started, not from this TTY setup.

# Configure DMS/Matugen wallpaper-driven folder icons without changing upstream Papirus assets.
bash "$ROOT/scripts/configure-matugen-icon-theme.sh"

# Create the first-run DMS wallpaper profile from every supported image in the approved local library.
bash "$ROOT/scripts/configure-dms-wallpapers.sh"

# The default DMS headless setup keeps systemd integration enabled. This
# writes the DMS_STARTUP hook that imports the Wayland environment and starts
# Hyprland's native session target. Adding the Wants link is safe from a TTY:
# it only configures the static relationship and does not start the compositor.
# Never enable dms.service globally; it belongs only to Hyprland's session.
systemctl --user daemon-reload
systemctl --user add-wants hyprland-session.target dms.service
systemctl --user enable cronos-dms-safety-defaults.service cronos-display-setup.service cronos-thunar-setup.service cronos-acceptance-session.service
systemctl --user daemon-reload

printf '\nDMS session integration configured.\n'
printf 'Thunar defaults and automatic acceptance are queued for the first Hyprland login.\n'
printf 'Acceptance reports: %s\n' "$HOME_REAL/.local/state/cronos/acceptance"
printf 'DMS session status: dms systemd status\n'
