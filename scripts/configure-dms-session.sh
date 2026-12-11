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
assert_home_destination "$LOCAL_BIN/cronos-acceptance"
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
install_managed_file "$ROOT/scripts/accept-cronos.sh" "$LOCAL_BIN/cronos-acceptance" 0755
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
dms setup headless --compositor hyprland --terminal kitty --skip-existing --no-systemd

# Thunar/Xfconf needs the graphical user bus. A session one-shot applies
# these settings after Hyprland and DMS have started, not from this TTY setup.

# Configure DMS/Matugen wallpaper-driven folder icons without changing upstream Papirus assets.
bash "$ROOT/scripts/configure-matugen-icon-theme.sh"

# Create the first-run DMS wallpaper profile from every supported image in the approved local library.
bash "$ROOT/scripts/configure-dms-wallpapers.sh"

# This is idempotent. On Hyprland 0.57+, DMS adds a Wants link from
# hyprland-session.target to dms.service; do not enable dms.service globally.

# DMS setup is intentionally run with --no-systemd because the public
# installer runs from a TTY, before Hyprland exists. Hyprland 0.57+ ships its
# native session target, so create DMS's documented Wants link explicitly;
# this is a static unit relationship and does not require a live compositor.
# Then enable Cronos first-login helpers on the same compositor target.
systemctl --user daemon-reload
systemctl --user add-wants hyprland-session.target dms.service
systemctl --user enable cronos-dms-safety-defaults.service cronos-display-setup.service cronos-thunar-setup.service cronos-acceptance-session.service
systemctl --user daemon-reload

printf '\nDMS session integration configured.\n'
printf 'Thunar defaults and automatic acceptance are queued for the first Hyprland login.\n'
printf 'Acceptance reports: %s\n' "$HOME_REAL/.local/state/cronos/acceptance"
printf 'DMS session status: dms systemd status\n'
