#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
export LC_ALL=C

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_INSTALL_TEST_MODE:-0}"

fail() { printf 'cronos package installation: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos package installation: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/install-packages.sh [--dry-run | --apply [--yes]]

Preview is the default. --apply requires root, a valid SUDO_USER from
the intended desktop account, and the exact interactive confirmation "yes".
Invoke it through sudo from that user's account. --apply --yes is reserved
for a main Cronos installer transaction that already obtained approval.

The installer uses official Arch repositories only, installs required
manifest packages and AMD-conditional graphics packages in one full
pacman -Syu --needed transaction, and never installs AUR/Flatpak packages.
It enables only the official multilib repository when necessary for Steam.
USAGE
}

while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1 (try --help)" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] ||
  fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] ||
  fail "the test-mode flag is invalid."
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
PACMAN_BIN="${CRONOS_INSTALL_PACMAN:-/usr/bin/pacman}"
PACMAN_CONF_BIN="${CRONOS_INSTALL_PACMAN_CONF:-/usr/bin/pacman-conf}"
FINDMNT_BIN="${CRONOS_INSTALL_FINDMNT:-/usr/bin/findmnt}"
PYTHON_BIN="${CRONOS_INSTALL_PYTHON:-/usr/bin/python}"
FRESH_CHECK_SCRIPT="${CRONOS_INSTALL_FRESH_CHECK_SCRIPT:-$ROOT/scripts/check-fresh-official-packages.sh}"
LOGIN_SHELL_SCRIPT="$ROOT/scripts/configure-login-shell.sh"
PACMAN_CONF_FILE="${CRONOS_INSTALL_PACMAN_CONF_FILE:-/etc/pacman.conf}"
STATE_DIR="${CRONOS_INSTALL_STATE_DIR:-/var/lib/cronos}"
STATE_FILE="${CRONOS_INSTALL_STATE_FILE:-$STATE_DIR/install-state.json}"
LOCK_FILE="${CRONOS_INSTALL_LOCK_FILE:-/var/lock/cronos-package-install.lock}"
DB_LOCK="${CRONOS_INSTALL_DB_LOCK:-/var/lib/pacman/db.lck}"
SYSFS_ROOT="${CRONOS_INSTALL_SYSFS_ROOT:-/sys/bus/pci/devices}"
STAT_BIN="${CRONOS_INSTALL_STAT:-/usr/bin/stat}"

if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$PACMAN_BIN" == "/usr/bin/pacman" &&
     "$PACMAN_CONF_BIN" == "/usr/bin/pacman-conf" &&
     "$FINDMNT_BIN" == "/usr/bin/findmnt" &&
     "$PYTHON_BIN" == "/usr/bin/python" &&
     "$STAT_BIN" == "/usr/bin/stat" &&
     "$FRESH_CHECK_SCRIPT" == "$ROOT/scripts/check-fresh-official-packages.sh" &&
     "$LOGIN_SHELL_SCRIPT" == "$ROOT/scripts/configure-login-shell.sh" &&
     "$PACMAN_CONF_FILE" == "/etc/pacman.conf" &&
     "$STATE_DIR" == "/var/lib/cronos" &&
     "$STATE_FILE" == "/var/lib/cronos/install-state.json" &&
     "$LOCK_FILE" == "/var/lock/cronos-package-install.lock" &&
     "$DB_LOCK" == "/var/lib/pacman/db.lck" &&
     "$SYSFS_ROOT" == "/sys/bus/pci/devices" ]] ||
    fail "system paths and executables are fixed outside test mode."
fi

for command_name in "$PACMAN_BIN" "$PACMAN_CONF_BIN" "$FINDMNT_BIN" "$STAT_BIN" \
  realpath install cp chmod chown mktemp mv rm mkdir dirname flock awk grep date stat sed tail; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing."
done
PYTHON_AVAILABLE=0
if [[ -x "$PYTHON_BIN" ]]; then PYTHON_AVAILABLE=1; fi
[[ -f "$FRESH_CHECK_SCRIPT" && ! -L "$FRESH_CHECK_SCRIPT" ]] ||
  fail "the fresh official package checker is missing or unsafe."
[[ -f "$ROOT/scripts/normalize-pacman-conf.sh" && ! -L "$ROOT/scripts/normalize-pacman-conf.sh" ]] ||
  fail "the automatic official-only repository normalizer is missing or unsafe."
[[ -f "$LOGIN_SHELL_SCRIPT" && ! -L "$LOGIN_SHELL_SCRIPT" ]] ||
  fail "the guarded Zsh login-shell helper is missing or unsafe."
[[ -r /etc/os-release ]] || fail "cannot verify the operating system."
# shellcheck disable=SC1091
source /etc/os-release
[[ "${ID:-}" == "arch" ]] || fail "Cronos package installation is supported only on Arch Linux."
[[ "$(uname -m)" == "x86_64" ]] || fail "Cronos supports Arch Linux x86_64 only."
[[ "$EUID" -eq 0 || "$MODE" == "dry-run" ]] ||
  fail "--apply requires root. Run the installer through sudo after reviewing its preview."
if [[ "$MODE" == "apply" && "$TEST_MODE" != "1" ]]; then
  [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root ]] ||
    fail "run package apply through sudo from the intended desktop account; root/system accounts are not changed."
fi

[[ -f "$PACMAN_CONF_FILE" && ! -L "$PACMAN_CONF_FILE" && -r "$PACMAN_CONF_FILE" ]] ||
  fail "pacman.conf is missing, unreadable, or a symlink; it was preserved."
[[ ! -e "$DB_LOCK" && ! -L "$DB_LOCK" ]] ||
  fail "the pacman database is locked by another package operation."

root_fstype="$("$FINDMNT_BIN" -n -o FSTYPE -T / 2>/dev/null)" ||
  fail "cannot identify the root filesystem."
root_uuid="$("$FINDMNT_BIN" -n -o UUID -T / 2>/dev/null)" ||
  fail "cannot identify the root filesystem UUID."
[[ "$root_fstype" == "ext4" ]] ||
  fail "Cronos currently requires an ext4 root filesystem for supported system snapshots; found '$root_fstype'."
[[ "$root_uuid" =~ ^[[:alnum:]-]+$ ]] || fail "the root filesystem UUID is missing or invalid."

# The supported hardware profile is AMD. Use sysfs only; no lspci package or
# package installation is needed to identify a PCI display controller.
[[ -d "$SYSFS_ROOT" ]] || fail "PCI sysfs is unavailable; AMD graphics cannot be verified."
amd_gpu=0
for device in "$SYSFS_ROOT"/*; do
  [[ -r "$device/vendor" && -r "$device/class" ]] || continue
  vendor="$(<"$device/vendor")"
  class="$(<"$device/class")"
  if [[ "$vendor" == "0x1002" && "$class" == 0x03* ]]; then
    amd_gpu=1
    break
  fi
done
[[ "$amd_gpu" -eq 1 ]] ||
  fail "no AMD display controller was detected; the current graphics stack is validated for the AMD target only."

# An existing desktop must not be silently migrated. Repeat transactions are
# permitted only after a complete, root-owned Cronos package install marker exists.
STATE_ALREADY_COMPLETE=0
if [[ -e "$STATE_FILE" || -L "$STATE_FILE" ]]; then
  [[ -f "$STATE_FILE" && ! -L "$STATE_FILE" && -r "$STATE_FILE" ]] ||
    fail "the Cronos install-state marker is not a readable regular file; it was preserved."
  [[ "$PYTHON_AVAILABLE" -eq 1 ]] ||
    fail "a Cronos package-state marker exists but Python is missing; refusing to inspect or overwrite it."
  if ! "$PYTHON_BIN" - "$STATE_FILE" <<'PY'
import json, sys
try:
    with open(sys.argv[1], "r", encoding="utf-8") as stream:
        state = json.load(stream)
except (OSError, json.JSONDecodeError) as exc:
    print(f"invalid Cronos install state: {exc}", file=sys.stderr)
    raise SystemExit(1)
if not isinstance(state, dict) or state.get("project") != "cronos" or state.get("package_transaction") != "complete":
    print("existing install state is not a completed Cronos package installation", file=sys.stderr)
    raise SystemExit(1)
PY
  then
    fail "the existing install-state marker is not a completed Cronos installation; it was preserved."
  fi
  [[ "$("$STAT_BIN" -c %u -- "$STATE_FILE")" == "0" ]] ||
    fail "the existing Cronos install-state marker is not root-owned; it was preserved."
  marker_mode="$("$STAT_BIN" -c %a -- "$STATE_FILE")"
  [[ "$marker_mode" =~ ^[0-7]{3,4}$ ]] && (( (8#$marker_mode & 0022) == 0 )) ||
    fail "the existing Cronos install-state marker is writable by group/others; it was preserved."
  STATE_ALREADY_COMPLETE=1
else
  for desktop_package in hyprland dux-shell gnome-shell plasma-workspace xfce4-session cinnamon mate-session-manager lxqt-session; do
    if "$PACMAN_BIN" -Q "$desktop_package" >/dev/null 2>&1; then
      fail "an existing desktop package was detected ($desktop_package). Cronos does not migrate an existing desktop; use a fresh minimal Arch installation."
    fi
  done
fi

repo_output="$(awk '
/^[[:space:]]*\[[^]]+\][[:space:]]*(#.*)?$/ {
  name = $0
  sub(/^[[:space:]]*\[/, "", name)
  sub(/\].*$/, "", name)
  if (name != "options") print name
}' "$PACMAN_CONF_FILE")" ||
  fail "cannot inspect the configured repository sections in pacman.conf."
declare -A enabled_repos=()
declare -a unsupported_repos=()
while IFS= read -r repo; do
  [[ -n "$repo" ]] || continue
  case "$repo" in
    core|extra|multilib) enabled_repos["$repo"]=1 ;;
    *) unsupported_repos+=("$repo") ;;
  esac
done <<< "$repo_output"

# The approved apply stage normalizes pacman.conf before the first package
# transaction. Missing official sections are restored from Arch's mirrorlist.
multilib_needed=0
if [[ -z "${enabled_repos[multilib]+x}" ]]; then
  multilib_needed=1
fi

declare -a packages=()
declare -A seen_packages=()
shopt -s nullglob
manifest_files=("$ROOT"/manifests/*.tsv)
(("${#manifest_files[@]}" > 0)) || fail "no package manifests were found."
for manifest in "${manifest_files[@]}"; do
  [[ "$(basename -- "$manifest")" != "flatpak.tsv" ]] || continue
  while IFS=$'\t' read -r package repository status purpose || [[ -n "${package:-}" ]]; do
    [[ -n "${package:-}" && "$package" != package && "$package" != \#* ]] || continue
    [[ "$status" == required || "$status" == conditional ]] || continue
    [[ "$status" != conditional || "$amd_gpu" -eq 1 ]] || continue
    [[ -n "${purpose:-}" ]] || fail "package rationale is missing in $manifest."
    case "$repository" in core|extra|multilib) ;; *) fail "non-official package repository declared in $manifest: $repository" ;; esac
    if [[ "$repository" == multilib && "$multilib_needed" -eq 1 ]]; then
      : # The official multilib repository will be enabled after approval.
    fi
    [[ -z "${seen_packages[$package]+x}" ]] || fail "duplicate manifest package: $package"
    seen_packages["$package"]=1
    packages+=("$package")
  done < "$manifest"
done
(("${#packages[@]}" > 0)) || fail "no required or hardware-conditional packages were selected."

say "Cronos fresh-Arch package transaction preview"
printf '  OS: %s (%s)\n' "${PRETTY_NAME:-Arch Linux}" "$(uname -m)"
printf '  Root filesystem: %s (%s)\n' "$root_fstype" "$root_uuid"
printf '  AMD display controller: detected\n'
printf '  Repositories after normalization: core, extra, multilib\n'
printf '  Repository policy: disable unsupported sections and replace custom sources with /etc/pacman.d/mirrorlist before any package transaction\n'
if (("${#unsupported_repos[@]}" > 0)); then
  printf '  Unsupported repositories to disable automatically: %s\n' "$(IFS=', '; printf '%s' "${unsupported_repos[*]}")"
fi
printf '  Package source: official Arch repositories only\n'
if [[ "$PYTHON_AVAILABLE" -eq 1 ]]; then
  printf '  Transaction: one full pacman -Syu --needed operation\n'
else
  printf '  Transaction: first bootstrap official Python using a full pacman -Syu --needed operation, then install the approved package set with a second full upgrade transaction\n'
fi
printf '  Required/conditional packages (%d):\n' "${#packages[@]}"
printf '    %s\n' "${packages[@]}"
printf '  Optional/candidate packages: not selected\n'
printf '  AUR packages: none\n'
printf '  Flathub fallback apps: installed separately per-user after the native package stage\n'
printf '  Install-state marker: %s\n' "$STATE_FILE"

# Verify current official package metadata and all direct/transitive sources.
say "Validating fresh official Arch package metadata (read-only)"
bash "$FRESH_CHECK_SCRIPT"

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no package, repository, system configuration, or user file was changed."
  if [[ "$PYTHON_AVAILABLE" -eq 0 ]]; then
    say "Python is absent; an approved apply will first run a full system upgrade installing the official core/python package before using Python-backed helpers."
  fi
  exit 0
fi

[[ ! -e "$STATE_DIR" || ( -d "$STATE_DIR" && ! -L "$STATE_DIR" ) ]] ||
  fail "the Cronos state directory is not a real directory; it was preserved."
if [[ "$MODE" == "apply" ]]; then
  if [[ -e "$STATE_DIR" ]]; then
    [[ "$("$STAT_BIN" -c %u -- "$STATE_DIR")" == "0" ]] ||
      fail "the existing Cronos state directory is not root-owned; it was preserved."
    state_mode="$("$STAT_BIN" -c %a -- "$STATE_DIR")"
    [[ "$state_mode" =~ ^[0-7]{3,4}$ ]] && (( (8#$state_mode & 0022) == 0 )) ||
      fail "the existing Cronos state directory is writable by group/others; it was preserved."
  fi
  [[ ! -L "$LOCK_FILE" ]] || fail "the Cronos package lock path is a symlink; it was preserved."
  if [[ -e "$LOCK_FILE" ]]; then
    [[ -f "$LOCK_FILE" && "$("$STAT_BIN" -c %u -- "$LOCK_FILE")" == "0" ]] ||
      fail "the existing Cronos package lock file is not root-owned; it was preserved."
  fi
fi

if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] ||
    fail "--apply requires an interactive terminal and explicit confirmation."
  printf '\nThis will perform a full Arch system upgrade and install the packages shown above. It will not remove packages or reboot. Continue? [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no system changes were made."; exit 0; }
fi

# Prepare the root-owned state directory and lock only after explicit approval.
if [[ ! -e "$STATE_DIR" ]]; then
  mkdir -m 0755 -- "$STATE_DIR"
  chown root:root -- "$STATE_DIR"
fi
exec {lock_fd}>"$LOCK_FILE"
flock -n "$lock_fd" || fail "another Cronos package transaction is already running."

# Normalize every effective Pacman source before ANY package download.
# This helper uses existing base-system tools and therefore works before Python.
backup_file=""
normalize_output=""
if ! normalize_output="$(
  CRONOS_PACMAN_CONF_FILE="$PACMAN_CONF_FILE" \
  CRONOS_PACMAN_CONF_BIN="$PACMAN_CONF_BIN" \
  CRONOS_PACMAN_NORMALIZE_TEST_MODE="$TEST_MODE" \
  bash "$ROOT/scripts/normalize-pacman-conf.sh" --apply --yes
)"; then
  fail "could not safely disable unsupported pacman repositories and normalize official sources."
fi
printf '%s\n' "$normalize_output"
backup_file="$(sed -n 's/^Original pacman.conf backup: //p' <<< "$normalize_output" | tail -n 1)"

# A minimal Arch install may not include Python yet. Bootstrap it with a FULL
# upgrade before invoking Python-backed configuration/state helpers.
if [[ "$PYTHON_AVAILABLE" -eq 0 ]]; then
  [[ ! -e "$DB_LOCK" && ! -L "$DB_LOCK" ]] ||
    fail "the pacman database became locked before the Python prerequisite transaction."
  say "Python is not installed; bootstrapping official core/python with a full system upgrade."
  "$PACMAN_BIN" --sync --refresh --sysupgrade --needed --noconfirm python ||
    fail "the full Arch upgrade/Python prerequisite transaction failed; no Cronos repository or user configuration was changed."
  [[ -x "$PYTHON_BIN" ]] || fail "the Python prerequisite transaction completed but $PYTHON_BIN is still unavailable."
  "$PYTHON_BIN" --version || fail "the installed Python runtime could not start."
  PYTHON_AVAILABLE=1
fi

[[ ! -e "$DB_LOCK" && ! -L "$DB_LOCK" ]] ||
  fail "the pacman database became locked before the package transaction."
"$PACMAN_BIN" --database --check ||
  fail "the installed package database has dependency errors; resolve them before installation."

say "Installing the approved official package set with a full system upgrade"
"$PACMAN_BIN" --sync --refresh --sysupgrade --needed --noconfirm "${packages[@]}" ||
  fail "the full pacman package transaction failed. No automatic package removal or rollback was attempted; resolve pacman errors before continuing."

say "Setting the invoking desktop user\047s login shell to Zsh"
CRONOS_INSTALLER_APPROVED=1 bash "$LOGIN_SHELL_SCRIPT" --apply --yes ||
  fail "the official packages were installed, but the intended desktop user\047s Zsh login shell could not be configured. The completion marker was not written; review the account and shell allowlist before retrying."

# Write a small completion marker only after pacman confirms the whole transaction.
[[ ! -L "$STATE_DIR" && -d "$STATE_DIR" ]] || fail "the Cronos state directory changed unexpectedly."
if [[ "$STATE_ALREADY_COMPLETE" -eq 0 ]]; then
  [[ ! -e "$STATE_FILE" && ! -L "$STATE_FILE" ]] || {
    # A marker appearing during the transaction is preserved; packages are
    # installed but a future run must inspect the state before proceeding.
    fail "the install-state marker appeared during the transaction; it was preserved."
  }
  temp_state="$(mktemp "$STATE_DIR/.install-state.XXXXXXXX")" ||
    fail "packages installed, but could not stage the Cronos completion marker."
  "$PYTHON_BIN" - "$temp_state" "$root_uuid" <<'PY'
import json, os, sys
path, root_uuid = sys.argv[1:3]
state = {
    "schema_version": 1,
    "project": "cronos",
    "package_transaction": "complete",
    "root_uuid": root_uuid,
    "hardware_profile": "amd",
}
with open(path, "w", encoding="utf-8") as stream:
    json.dump(state, stream, indent=2)
    stream.write("\n")
os.chmod(path, 0o644)
PY
  chown root:root -- "$temp_state"
  ln -- "$temp_state" "$STATE_FILE" ||
    { rm -f -- "$temp_state"; fail "packages installed, but the completion marker could not be committed."; }
  rm -f -- "$temp_state"
else
  say "Existing completed Cronos install-state marker preserved."
fi

say "The Cronos official package transaction completed successfully."
say "No AUR or Flathub applications were installed by pacman. No packages were removed and no reboot was initiated."
[[ -z "$backup_file" ]] || say "Original pacman.conf backup: $backup_file"
