#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_SDDM_ACCESS_TEST_MODE:-0}"
fail() { printf 'cronos SDDM access repair: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos SDDM access repair: %s\n' "$*"; }

while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) printf 'Usage: repair-sddm-access.sh [--dry-run | --apply [--yes]]\n'; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == 0 || "$TEST_MODE" == 1 ]] || fail "invalid test mode."
if [[ "$MODE" == apply && "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != 1 && "${CRONOS_INSTALLER_APPROVED:-0}" != 1 ]]; then
  fail "--yes is reserved for the approved Cronos installer transaction."
fi
[[ "$EUID" -eq 0 ]] || fail "this repair requires root."

SDDM_ROOT="${CRONOS_SDDM_ACCESS_ROOT:-/usr/share/sddm}"
THEME_PARENT="${CRONOS_SDDM_ACCESS_THEME_PARENT:-$SDDM_ROOT/themes}"
THEME_DIR="${CRONOS_SDDM_ACCESS_THEME_DIR:-$THEME_PARENT/cronos}"
CONFIG_DIR="${CRONOS_SDDM_ACCESS_CONFIG_DIR:-/etc/sddm.conf.d}"
CONFIG_FILE="${CRONOS_SDDM_ACCESS_CONFIG_FILE:-$CONFIG_DIR/50-cronos-theme.conf}"

if [[ "$TEST_MODE" != 1 ]]; then
  [[ "$SDDM_ROOT" == /usr/share/sddm &&
     "$THEME_PARENT" == /usr/share/sddm/themes &&
     "$THEME_DIR" == /usr/share/sddm/themes/cronos &&
     "$CONFIG_DIR" == /etc/sddm.conf.d &&
     "$CONFIG_FILE" == /etc/sddm.conf.d/50-cronos-theme.conf ]] ||
    fail "production SDDM paths are fixed."
fi

for path in "$SDDM_ROOT" "$THEME_PARENT" "$THEME_DIR" "$CONFIG_DIR" "$CONFIG_FILE"; do
  [[ ! -L "$path" ]] || fail "a managed SDDM path is a symlink; it was preserved: $path"
done
[[ -d "$SDDM_ROOT" && -d "$THEME_PARENT" && -d "$THEME_DIR" && -d "$CONFIG_DIR" ]] ||
  fail "the managed SDDM directories are incomplete; no permissions were changed."
[[ -f "$THEME_DIR/.cronos-managed" && ! -L "$THEME_DIR/.cronos-managed" ]] ||
  fail "the installed SDDM theme is not marked as Cronos-managed; it was preserved."
grep -Fqx 'cronos-sddm-theme-v1' "$THEME_DIR/.cronos-managed" ||
  fail "the installed SDDM management marker is not recognized; it was preserved."
[[ -f "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] ||
  fail "the Cronos SDDM drop-in is missing or unsafe; it was preserved."
grep -Fqx '[Theme]' "$CONFIG_FILE" && grep -Fqx 'Current=cronos' "$CONFIG_FILE" ||
  fail "the SDDM drop-in does not explicitly select the managed Cronos theme; it was preserved."

repair_directory() {
  local directory="$1" owner mode permissions
  [[ -d "$directory" && ! -L "$directory" ]] ||
    fail "an SDDM parent directory is missing or unsafe: $directory"
  owner="$(stat -c '%u' -- "$directory")" || fail "cannot inspect directory ownership: $directory"
  mode="$(stat -c '%a' -- "$directory")" || fail "cannot inspect directory permissions: $directory"
  [[ "$owner" == 0 ]] || fail "SDDM directory is not root-owned; it was preserved: $directory"
  permissions=$((8#$mode))
  if (( (permissions & 0005) == 0005 )); then
    say "OK: $directory is traversable and readable by the SDDM greeter (mode $mode)."
  elif [[ "$mode" == 700 ]]; then
    if [[ "$MODE" == dry-run ]]; then
      say "REPAIR NEEDED: $directory is root-only (0700); Cronos will set 0755 so the SDDM greeter can read its files."
    else
      chmod 0755 -- "$directory" || fail "could not set standard SDDM directory permissions: $directory"
      [[ "$(stat -c '%a' -- "$directory")" == 755 ]] ||
        fail "SDDM directory permission verification failed: $directory"
      say "FIXED: $directory is now 0755."
    fi
  else
    fail "SDDM directory has custom restrictive permissions (mode $mode); it was preserved: $directory"
  fi
}

repair_file() {
  local file="$1" owner mode permissions
  [[ -f "$file" && ! -L "$file" ]] || fail "managed SDDM file is missing or unsafe: $file"
  owner="$(stat -c '%u' -- "$file")" || fail "cannot inspect file ownership: $file"
  mode="$(stat -c '%a' -- "$file")" || fail "cannot inspect file permissions: $file"
  [[ "$owner" == 0 ]] || fail "managed SDDM file is not root-owned; it was preserved: $file"
  permissions=$((8#$mode))
  if (( (permissions & 0004) == 0004 )); then
    say "OK: $file is readable by the SDDM greeter (mode $mode)."
  elif [[ "$mode" =~ ^[0-7]{3,4}$ ]]; then
    if [[ "$MODE" == dry-run ]]; then
      say "REPAIR NEEDED: $file lacks other-read permission; Cronos will set 0644."
    else
      chmod 0644 -- "$file" || fail "could not make the managed SDDM file greeter-readable: $file"
      [[ "$(stat -c '%a' -- "$file")" == 644 ]] ||
        fail "SDDM file permission verification failed: $file"
      say "FIXED: $file is now 0644."
    fi
  else
    fail "managed SDDM file has an invalid mode; it was preserved: $file"
  fi
}

# SDDM reads these files as its unprivileged greeter user. Repair only root-owned
# 0700 directories and root-owned Cronos-managed files after validating markers.
repair_directory "$(dirname -- "$(dirname -- "$SDDM_ROOT")")"
repair_directory "$(dirname -- "$SDDM_ROOT")"
repair_directory "$SDDM_ROOT"
repair_directory "$THEME_PARENT"
repair_directory "$THEME_DIR"
repair_directory "$(dirname -- "$CONFIG_DIR")"
repair_directory "$CONFIG_DIR"
repair_file "$THEME_DIR/.cronos-managed"
repair_file "$THEME_DIR/Main.qml"
repair_file "$THEME_DIR/theme.conf"
repair_file "$THEME_DIR/metadata.desktop"
repair_file "$THEME_DIR/background.svg"
repair_file "$CONFIG_FILE"
say "SDDM theme and configuration access checks completed."
