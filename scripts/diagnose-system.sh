#!/usr/bin/env bash
# Read-only Cronos first-boot diagnostics. It writes only a private report in HOME.
set -uo pipefail
umask 077

fail() { printf 'cronos diagnostics: ERROR: %s\n' "$*" >&2; exit 1; }
[[ "${EUID:-$(id -u)}" -ne 0 ]] || fail "run as the desktop user, not from a root shell."
[[ -n "${HOME:-}" && -d "$HOME" && ! -L "$HOME" ]] || fail "the desktop user's HOME is missing or unsafe."
command -v realpath >/dev/null 2>&1 || fail "realpath is required."
command -v mktemp >/dev/null 2>&1 || fail "mktemp is required."
command -v tee >/dev/null 2>&1 || fail "tee is required."

HOME_REAL="$(realpath -e -- "$HOME")" || fail "could not resolve HOME."
[[ "$(stat -c %u -- "$HOME_REAL" 2>/dev/null)" == "$(id -u)" ]] || fail "HOME is not owned by the current user."
REPORT="$(mktemp "$HOME_REAL/cronos-diagnostic.XXXXXXXX.txt")" || fail "could not create a private diagnostic report."
chmod 0600 -- "$REPORT" || fail "could not secure the diagnostic report."
exec > >(tee "$REPORT") 2>&1

section() { printf '\n========== %s ==========\n' "$*"; }
run() {
  local label="$1" status
  shift
  printf '\n--- %s ---\n' "$label"
  "$@" 2>&1
  status=$?
  if (( status != 0 )); then printf '[command exited with status %s]\n' "$status"; fi
  return 0
}
run_privileged() {
  local label="$1" status
  shift
  printf '\n--- %s ---\n' "$label"
  if ! command -v sudo >/dev/null 2>&1; then
    printf '[sudo is unavailable; privileged log not collected]\n'
    return 0
  fi
  sudo "$@" 2>&1
  status=$?
  if (( status != 0 )); then printf '[privileged command exited with status %s]\n' "$status"; fi
  return 0
}

section "Cronos read-only system diagnostics"
printf 'Date: '; date --iso-8601=seconds 2>/dev/null || date
printf 'Report: %s\n' "$REPORT"
printf 'User: %s (UID %s)\n' "$(id -un)" "$(id -u)"
printf 'Home: %s\n' "$HOME_REAL"
printf 'This report is local to your account. It does not upload anything or change system settings.\n'

if command -v sudo >/dev/null 2>&1; then
  printf '\nAdministrator authentication may be requested once to read protected system logs.\n'
  sudo -v 2>&1 || printf '[sudo authentication was not granted; protected logs may be unavailable]\n'
fi

section "OS, kernel and storage"
run "Kernel" uname -a
run "OS release" cat /etc/os-release
run "Root filesystem" findmnt -n -o TARGET,SOURCE,FSTYPE,OPTIONS /
run "Default boot target" systemctl get-default
run "Filesystem table verification" sudo /usr/bin/findmnt --verify --verbose --tab-file /etc/fstab

section "Boot and display-manager state"
run "Failed system units" systemctl --failed --no-pager --full
run "SDDM unit status" systemctl status sddm.service --no-pager --full
run "Logind sessions" loginctl list-sessions --no-legend --no-pager
run_privileged "SDDM journal for this boot" journalctl -b -u sddm.service --no-pager -n 120 -o short-precise
run_privileged "System errors for this boot" journalctl -b -p err..alert --no-pager -n 100 -o short-precise

section "Cronos greeter files and wallpaper"
run_privileged "SDDM theme selection" /usr/bin/sed -n '1,100p' /etc/sddm.conf
run_privileged "Cronos SDDM drop-in" /usr/bin/sed -n '1,100p' /etc/sddm.conf.d/50-cronos-theme.conf
run_privileged "Installed theme metadata" /usr/bin/sed -n '1,80p' /usr/share/sddm/themes/cronos/metadata.desktop
run_privileged "Installed theme settings" /usr/bin/sed -n '1,80p' /usr/share/sddm/themes/cronos/theme.conf
run_privileged "Theme asset permissions" /usr/bin/stat -c '%A %U:%G %n' /usr/share/sddm/themes /usr/share/sddm/themes/cronos /usr/share/sddm/themes/cronos/Main.qml /usr/share/sddm/themes/cronos/background.svg
run_privileged "SDDM wallpaper snapshot" /usr/bin/stat -c '%A %U:%G %s bytes %n' /var/lib/cronos/sddm /var/lib/cronos/sddm/background
run_privileged "SDDM wallpaper file type" /usr/bin/file /var/lib/cronos/sddm/background
run_privileged "Greeter fallback and palette references" /usr/bin/grep -nE 'defaultBackground|config\.background|cronos-sddm-palette|Image.Error|color:' /usr/share/sddm/themes/cronos/Main.qml /usr/share/sddm/themes/cronos/theme.conf
if command -v qmllint >/dev/null 2>&1; then
  run_privileged "Qt QML static validation" qmllint -I /usr/lib/qt6/qml /usr/share/sddm/themes/cronos/Main.qml
else
  printf '\n--- Qt QML static validation ---\nqmllint is not installed; runtime greeter journal remains authoritative.\n'
fi

section "Desktop session and DMS"
run "Failed user units" systemctl --user --failed --no-pager --full
run "User-session warnings and errors" journalctl --user -b -p warning..alert --no-pager -n 120 -o short-precise
run "DMS/Hyprland unit journal" journalctl --user -b -u dms.service -u cronos-dms-safety-defaults.service -u cronos-thunar-setup.service -u cronos-acceptance-session.service --no-pager -n 100 -o short-precise
printf '\n--- Live Hyprland/DMS IPC ---\n'
if [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" && -n "${WAYLAND_DISPLAY:-}" ]]; then
  run "Hyprland configuration errors" hyprctl configerrors
  run "Active monitors" hyprctl -j monitors
  run "DMS IPC health" dms ipc call settings tabs
  run "Cronos graphical acceptance status" systemctl --user show cronos-acceptance-session.service --property=Result --property=ExecMainStatus --no-pager
else
  printf 'Not attached to a live Hyprland session. Open this command from the desktop terminal to collect compositor IPC checks.\n'
fi

section "Graphics, packages and kernel messages"
run "Detected graphics controllers" lspci -nnk
run_privileged "AMD/DRM kernel messages" journalctl -b -k --no-pager -n 250 -o short-precise
run "Installed desktop packages" pacman -Q sddm hyprland dux-shell qt6-declarative qt6-svg qt6-wayland xorg-xwayland mesa mesa-utils vulkan-radeon
run "Available Wayland sessions" /usr/bin/ls -la /usr/share/wayland-sessions
run "Recent core dumps" coredumpctl list --no-pager

section "End of report"
printf 'Diagnostic report saved at: %s\n' "$REPORT"
printf 'No repairs, package operations, service changes, or reboots were performed.\n'
