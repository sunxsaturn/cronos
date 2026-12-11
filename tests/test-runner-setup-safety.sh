#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/setup-self-hosted-runner-v7.sh"
TEMP_ROOT="$(mktemp -d "/tmp/cronos-runner-safety.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'Runner setup safety test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

[[ "$EUID" -ne 0 ]] || fail "run as the unprivileged desktop user."

# Reject symlinked parents before asking for a GitHub token or writing any
# runner/service files.
OUTSIDE="$TEMP_ROOT/outside"
mkdir -p "$OUTSIDE"

check_symlink_rejected() {
  local home_dir="$1" link_path="$2" label="$3" output="$TEMP_ROOT/$3.log"
  mkdir -p "$(dirname -- "$link_path")"
  ln -s "$OUTSIDE" "$link_path"
  if HOME="$home_dir" bash "$SCRIPT" >"$output" 2>&1; then
    fail "$label symlink was accepted"
  fi
  grep -Fqi 'symlink' "$output" || fail "$label symlink rejection was not explained"
  [[ -z "$(find "$OUTSIDE" -mindepth 1 -maxdepth 1 -print -quit)" ]] ||
    fail "$label symlink test wrote outside the temporary home"
}

HOME_ONE="$TEMP_ROOT/home-one"
mkdir -p "$HOME_ONE"
check_symlink_rejected "$HOME_ONE" "$HOME_ONE/.local" "home-local"

HOME_TWO="$TEMP_ROOT/home-two"
mkdir -p "$HOME_TWO/.local"
check_symlink_rejected "$HOME_TWO" "$HOME_TWO/.local/share" "local-share"

HOME_THREE="$TEMP_ROOT/home-three"
mkdir -p "$HOME_THREE/.config"
check_symlink_rejected "$HOME_THREE" "$HOME_THREE/.config/systemd" "config-systemd"

pass "runner setup refuses symlinked HOME path components before network access or writes"
grep -Fq -- '--location' "$SCRIPT" || fail "official runner archive download must follow HTTPS release redirects"
grep -Fq -- '--proto-redir' "$SCRIPT" || fail "runner archive redirects must remain HTTPS-only"
grep -Fq -- '--replace' "$SCRIPT" || fail "re-registration must replace the stale runner left by the OS reinstall"
pass "official runner archive downloads follow redirects without allowing protocol downgrade"
printf '\nRunner setup safety tests passed.\n'
