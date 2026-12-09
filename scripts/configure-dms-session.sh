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

# Seeded cronos fragments must already exist before this command is run.
# DMS generates hyprland.lua and wires dms.service to the compositor session.
dms setup

# This is idempotent. On Hyprland 0.57+, DMS adds a Wants link from
# hyprland-session.target to dms.service; do not enable dms.service globally.
dms systemd enable --compositor hyprland

# Reload user units so the deployed XDG-autostart target drop-in is recognized.
systemctl --user daemon-reload

printf '\nDMS session integration configured.\n'
printf 'Check with: dms systemd status\n'
printf 'After login, validate with: dms doctor\n'
