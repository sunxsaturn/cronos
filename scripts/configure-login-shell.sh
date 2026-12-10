#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_LOGIN_SHELL_TEST_MODE:-0}"
fail() { printf 'cronos login shell: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos login shell: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/configure-login-shell.sh [--dry-run | --apply [--yes]]

Set the intended desktop user's login shell to /usr/bin/zsh. Preview is the
default. Applying requires root and exact confirmation "yes".

Only SUDO_USER is eligible in production. The helper refuses root/system
accounts, requires /usr/bin/zsh to be listed in /etc/shells, and never edits
/etc/shells. It restores the previous shell if post-change verification fails.

--apply --yes is reserved for a main installer transaction already approved
by the user.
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

GETENT_BIN="${CRONOS_LOGIN_SHELL_GETENT:-/usr/bin/getent}"
USERMOD_BIN="${CRONOS_LOGIN_SHELL_USERMOD:-/usr/bin/usermod}"
SHELLS_FILE="${CRONOS_LOGIN_SHELLS_FILE:-/etc/shells}"
LOCK_FILE="${CRONOS_LOGIN_SHELL_LOCK:-/run/lock/cronos-login-shell.lock}"
ZSH_PATH="/usr/bin/zsh"
if [[ "$TEST_MODE" == "1" ]]; then
  ZSH_PATH="${CRONOS_LOGIN_SHELL_ZSH:-/usr/bin/zsh}"
fi

if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$GETENT_BIN" == "/usr/bin/getent" &&
     "$USERMOD_BIN" == "/usr/bin/usermod" &&
     "$SHELLS_FILE" == "/etc/shells" &&
     "$LOCK_FILE" == "/run/lock/cronos-login-shell.lock" &&
     "$ZSH_PATH" == "/usr/bin/zsh" ]] ||
    fail "production account-management paths and executables are fixed."
  TARGET_USER="${SUDO_USER:-}"
else
  TARGET_USER="${CRONOS_LOGIN_SHELL_USER:-${SUDO_USER:-}}"
fi

[[ -n "$TARGET_USER" && "$TARGET_USER" != root ]] ||
  fail "run through sudo from the intended desktop user's account; root/system accounts are not changed."
[[ "$TARGET_USER" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] ||
  fail "the requested target account name is invalid."

for command_name in "$GETENT_BIN" "$USERMOD_BIN" grep awk flock dirname; do
  command -v "$command_name" >/dev/null 2>&1 ||
    fail "required command '$command_name' is missing."
done
[[ -f "$SHELLS_FILE" && ! -L "$SHELLS_FILE" && -r "$SHELLS_FILE" ]] ||
  fail "/etc/shells is missing, unreadable or a symlink; it was preserved."
[[ -x "$ZSH_PATH" ]] || fail "Zsh is not installed at $ZSH_PATH."
grep -Fxq "$ZSH_PATH" "$SHELLS_FILE" ||
  fail "$ZSH_PATH is not listed in $SHELLS_FILE; the file was not changed."

account="$("$GETENT_BIN" passwd "$TARGET_USER" 2>/dev/null)" ||
  fail "the target account '$TARGET_USER' was not found."
IFS=: read -r account_name _ uid gid gecos home current_shell <<< "$account"
[[ "$account_name" == "$TARGET_USER" && "$uid" =~ ^[0-9]+$ ]] ||
  fail "the account record is malformed; no account was changed."
(( uid >= 1000 && uid < 60000 )) ||
  fail "the target account is not a regular desktop user (UID $uid); no change was made."
[[ -n "$home" && "$home" == /* && -d "$home" ]] ||
  fail "the target user's home directory is missing or invalid."
[[ "$current_shell" == /* ]] || fail "the current login shell path is invalid."

say "target user: $TARGET_USER (UID $uid)"
say "current shell: $current_shell"
say "planned shell: $ZSH_PATH"
if [[ "$current_shell" == "$ZSH_PATH" ]]; then
  say "the requested Zsh login shell is already configured; no changes are needed."
  exit 0
fi

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no account, shell list, home directory or system file was changed."
  exit 0
fi

[[ "$EUID" -eq 0 ]] || fail "--apply requires root; no account was changed."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] ||
    fail "--apply requires an interactive terminal; no account was changed."
  printf '\nSet %s login shell to Zsh? Only the shell field in the account database will change. [yes/NO] ' "$TARGET_USER"
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no account was changed."; exit 0; }
fi

LOCK_PARENT="$(dirname -- "$LOCK_FILE")"
[[ -d "$LOCK_PARENT" && ! -L "$LOCK_PARENT" ]] ||
  fail "the system lock directory is missing or a symlink."
[[ ! -L "$LOCK_FILE" ]] || fail "the login-shell lock path is a symlink."
exec {lock_fd}>"$LOCK_FILE"
flock -n "$lock_fd" || fail "another login-shell transaction is running."

account_now="$("$GETENT_BIN" passwd "$TARGET_USER" 2>/dev/null)" ||
  fail "the account disappeared during setup."
IFS=: read -r account_name_now _ uid_now _ _ home_now shell_now <<< "$account_now"
[[ "$uid_now" == "$uid" && "$home_now" == "$home" && "$shell_now" == "$current_shell" ]] ||
  fail "the account changed during setup; no shell change was made."

"$USERMOD_BIN" --shell "$ZSH_PATH" "$TARGET_USER" ||
  fail "could not set the Zsh login shell."

verify="$("$GETENT_BIN" passwd "$TARGET_USER" 2>/dev/null)" ||
  { "$USERMOD_BIN" --shell "$current_shell" "$TARGET_USER" >/dev/null 2>&1 || true; fail "could not verify the account after change; rollback was attempted."; }
IFS=: read -r verify_name _ verify_uid _ _ verify_home verify_shell <<< "$verify"
if [[ "$verify_name" != "$TARGET_USER" || "$verify_uid" != "$uid" ||
      "$verify_home" != "$home" || "$verify_shell" != "$ZSH_PATH" ]]; then
  if "$USERMOD_BIN" --shell "$current_shell" "$TARGET_USER"; then
    fail "Zsh shell verification failed; the previous shell was restored."
  else
    fail "Zsh shell verification failed and rollback was incomplete; inspect the account record."
  fi
fi

say "the login shell for $TARGET_USER is now $ZSH_PATH."
say "The change takes effect on the next login; the current session was not restarted."
