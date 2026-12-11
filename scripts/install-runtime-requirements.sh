#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
export LC_ALL=C

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_RUNTIME_REQUIREMENTS_TEST_MODE:-0}"
fail() { printf 'cronos runtime requirements: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos runtime requirements: %s\n' "$*"; }

while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) printf 'Usage: install-runtime-requirements.sh [--dry-run | --apply [--yes]]\n'; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == 0 || "$TEST_MODE" == 1 ]] || fail "invalid test mode."
if [[ "$CONFIRM_YES" == 1 && "$TEST_MODE" != 1 && "${CRONOS_INSTALLER_APPROVED:-0}" != 1 ]]; then
  fail "--yes is reserved for the verified Cronos installer after explicit approval."
fi
[[ "$MODE" != apply || "$EUID" -eq 0 || "$TEST_MODE" == 1 ]] || fail "--apply requires root."

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
PACMAN_BIN="${CRONOS_RUNTIME_PACMAN:-/usr/bin/pacman}"
PACMAN_CONF_BIN="${CRONOS_RUNTIME_PACMAN_CONF:-/usr/bin/pacman-conf}"
SNAPSHOT_HELPER="${CRONOS_RUNTIME_SNAPSHOT_HELPER:-$ROOT/scripts/create-install-snapshot.sh}"
if [[ "$TEST_MODE" != 1 ]]; then
  [[ "$PACMAN_BIN" == /usr/bin/pacman && "$PACMAN_CONF_BIN" == /usr/bin/pacman-conf &&
     "$SNAPSHOT_HELPER" == "$ROOT/scripts/create-install-snapshot.sh" ]] ||
    fail "production package and snapshot paths are fixed."
fi
for command_name in "$PACMAN_BIN" "$PACMAN_CONF_BIN" awk; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command is missing: $command_name"
done
[[ -f "$SNAPSHOT_HELPER" && ! -L "$SNAPSHOT_HELPER" ]] ||
  fail "the approved root-only Timeshift snapshot helper is missing or unsafe."

# These resolve first-boot faults reported by PipeWire, Easy Effects and cfg80211.
# Each package is pinned to one official Arch repository.
declare -a packages=(rtkit lsp-plugins-lv2 wireless-regdb)
declare -A expected_repo=([rtkit]=extra [lsp-plugins-lv2]=extra [wireless-regdb]=core)
repo_list="$("$PACMAN_CONF_BIN" --repo-list)" || fail "cannot inspect enabled pacman repositories."
declare -A enabled_repo=()
while IFS= read -r repo; do
  [[ -n "$repo" ]] || continue
  case "${repo,,}" in
    core|extra|multilib) enabled_repo["${repo,,}"]=1 ;;
    *) fail "unapproved pacman repository '$repo' is enabled; no package transaction was started." ;;
  esac
done < <(awk '{ for (i = 1; i <= NF; i++) print $i }' <<< "$repo_list")
[[ -n "${enabled_repo[core]+x}" && -n "${enabled_repo[extra]+x}" ]] ||
  fail "official core and extra repositories must both be enabled."

declare -a missing=()
for package in "${packages[@]}"; do
  expected="${expected_repo[$package]}"
  package_info="$("$PACMAN_BIN" -Si "$package" 2>&1)" ||
    { printf '%s\n' "$package_info" >&2; fail "official metadata for $package is unavailable."; }
  actual_repo="$(awk -F: 'tolower($1) ~ /^[[:space:]]*repository[[:space:]]*$/ { gsub(/^[[:space:]]+|[[:space:]]+$/, "", $2); print tolower($2); exit }' <<< "$package_info")"
  [[ "$actual_repo" == "$expected" ]] ||
    fail "$package resolved to repository '${actual_repo:-unknown}', expected official '$expected'; no package transaction was started."
  if "$PACMAN_BIN" -Q "$package" >/dev/null 2>&1; then
    say "Already installed: $package ($expected)"
  else
    missing+=("$package")
  fi
done

if (("${#missing[@]}" == 0)); then
  say "All first-boot runtime requirements are already installed; no snapshot or package transaction is needed."
  exit 0
fi
say "Missing official runtime requirements: ${missing[*]}"
say "The apply stage uses one full pacman -Syu transaction, never a partial upgrade."
say "A fresh root-only Timeshift snapshot is created first; /home, /root, /mnt and /media remain excluded."
if [[ "$MODE" == dry-run ]]; then
  say "preview only; no snapshot or package transaction was performed."
  exit 0
fi
if [[ "$CONFIRM_YES" == 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] || fail "--apply requires a terminal and exact approval."
  printf 'Create a verified root-only snapshot and install these official packages? [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read approval."
  [[ "$answer" == yes ]] || { say "cancelled; no packages were installed."; exit 0; }
fi

bash "$SNAPSHOT_HELPER" --apply --yes ||
  fail "the required pre-package Timeshift snapshot failed; no pacman transaction was started."
"$PACMAN_BIN" -Syu --needed --noconfirm "${missing[@]}" ||
  fail "the full Arch upgrade/package transaction failed; no partial upgrade was attempted."
for package in "${missing[@]}"; do
  "$PACMAN_BIN" -Q "$package" >/dev/null 2>&1 ||
    fail "pacman returned success but $package is not installed."
done
say "All three runtime requirements are installed and verified from official Arch repositories."
say "No services were force-restarted and no reboot was initiated."
