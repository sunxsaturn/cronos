#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"

section() {
  printf '\n=== %s ===\n' "$1"
}

section "OPERATING SYSTEM"
if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  source /etc/os-release
  printf 'ID=%s\nNAME=%s\nVERSION_ID=%s\n' \
    "${ID:-unknown}" "${NAME:-unknown}" "${VERSION_ID:-unknown}"
else
  printf '/etc/os-release is unavailable.\n'
fi
printf 'Architecture: %s\nKernel: %s\n' "$(uname -m)" "$(uname -r)"

section "CURRENT USER"
id
printf 'Home: %s\n' "${HOME:-not-set}"
if [[ "${EUID}" -eq 0 ]]; then
  printf 'WARNING: this read-only preflight is running as root.\n'
fi

section "PACKAGE MANAGER AND REPOSITORIES"
if command -v pacman >/dev/null 2>&1; then
  pacman --version | sed -n '1,2p'
  if command -v pacman-conf >/dev/null 2>&1; then
    pacman-conf --repo-list || printf 'Could not read pacman repository configuration.\n'
  else
    printf 'pacman-conf is unavailable.\n'
  fi
else
  printf 'pacman is not installed.\n'
fi

section "DESKTOP PACKAGE PRESENCE"
for package in hyprland dux-shell sddm hyprpolkitagent kitty zsh \
  pipewire wireplumber networkmanager bluez; do
  if command -v pacman >/dev/null 2>&1 && pacman -Q "$package" >/dev/null 2>&1; then
    pacman -Q "$package"
  else
    printf 'not installed: %s\n' "$package"
  fi
done

section "HARDWARE"
if command -v lscpu >/dev/null 2>&1; then
  lscpu | grep -E '^(Architecture|CPU\(s\)|Model name|Vendor ID):' || true
fi
if command -v lspci >/dev/null 2>&1; then
  lspci -nnk | grep -E '(^[0-9a-f:.]+ (VGA compatible controller|3D controller|Display controller)|Kernel driver in use:)' || true
else
  printf 'lspci is unavailable; install pciutils only if a detailed PCI report is needed.\n'
fi

section "DISPLAY CONNECTORS"
connectors=(/sys/class/drm/card*-*)
found_connector=0
for connector in "${connectors[@]}"; do
  [[ -f "$connector/status" ]] || continue
  found_connector=1
  printf '%s: %s\n' "${connector##*/}" "$(<"$connector/status")"
done
if [[ "$found_connector" -eq 0 ]]; then
  printf 'No DRM connector status entries found (normal before a graphical session on some systems).\n'
fi
if command -v hyprctl >/dev/null 2>&1 && [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
  hyprctl monitors || true
fi

section "EXISTING USER CONFIGURATION (presence only)"
for path in \
  "${HOME:-}/.config/hypr/hyprland.lua" \
  "${HOME:-}/.config/hypr/hyprland.conf" \
  "${HOME:-}/.config/kitty/kitty.conf" \
  "${HOME:-}/.zshrc" \
  "${HOME:-}/.config/systemd/user" \
  "${HOME:-}/.config/Thunar"; do
  if [[ -e "$path" ]]; then
    printf 'exists: %s\n' "$path"
  else
    printf 'absent: %s\n' "$path"
  fi
done

section "STORAGE INVENTORY"
bash "$ROOT/scripts/storage-inventory.sh"

printf '\nPreflight completed. This script is read-only and has made no system changes.\n'
