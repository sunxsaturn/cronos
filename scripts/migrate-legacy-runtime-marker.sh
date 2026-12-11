#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

fail() { printf 'cronos legacy installer-state migration: ERROR: %s\\n' "$*" >&2; exit 1; }
say() { printf 'cronos legacy installer-state migration: %s\\n' "$*"; }

[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" && ! -L "$HOME" ]] || fail "HOME is missing or unsafe."
for command_name in realpath stat mkdir chmod mv flock id; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command is missing: $command_name"
done

HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
[[ "$STATE_BASE" == /* ]] || fail "XDG_STATE_HOME must be absolute."
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "state directory resolves outside HOME." ;; esac

CRONOS_STATE="$STATE_REAL/cronos"
INSTALLER_DIR="$CRONOS_STATE/installer"
MARKER_DIR="$INSTALLER_DIR/completed"
REVISION_FILE="$INSTALLER_DIR/source-revision"
LOCK_FILE="$INSTALLER_DIR/install.lock"
LEGACY_REVISION="fd2fd6ad96dc80d827812478976728e5b91b1dd0"
MARKER="$MARKER_DIR/runtime-packages.done"
ARCHIVE_DIR="$INSTALLER_DIR/completed-archive/$LEGACY_REVISION"
ARCHIVED_MARKER="$ARCHIVE_DIR/runtime-packages.done"

# This recovery is intentionally scoped to one observed interrupted install.
[[ ! -L "$CRONOS_STATE" && ! -L "$INSTALLER_DIR" && ! -L "$MARKER_DIR" ]] ||
  fail "installer state contains a symlink; nothing was changed."
if [[ ! -f "$REVISION_FILE" || -L "$REVISION_FILE" ]]; then
  say "No revision-bound interrupted installer state needs migration."
  exit 0
fi
[[ "$(stat -c %u -- "$REVISION_FILE")" == "$(id -u)" &&
   "$(stat -c %h -- "$REVISION_FILE")" == 1 ]] ||
  fail "the stored revision file is not user-owned and single-linked; it was preserved."
STORED_REVISION="$(<"$REVISION_FILE")"
if [[ "$STORED_REVISION" != "$LEGACY_REVISION" ]]; then
  say "No migration needed for stored revision $STORED_REVISION."
  exit 0
fi

if [[ ! -e "$MARKER" && ! -L "$MARKER" ]]; then
  if [[ -f "$ARCHIVED_MARKER" && ! -L "$ARCHIVED_MARKER" ]]; then
    say "The legacy runtime marker is already safely archived."
    exit 0
  fi
  say "The legacy runtime marker is absent; no state change is needed."
  exit 0
fi
[[ -f "$MARKER" && ! -L "$MARKER" ]] ||
  fail "the legacy runtime marker is not a regular file; it was preserved."
[[ "$(stat -c %u -- "$MARKER")" == "$(id -u)" &&
   "$(stat -c %h -- "$MARKER")" == 1 &&
   "$(stat -c %s -- "$MARKER")" == 0 ]] ||
  fail "the legacy runtime marker is not an owned, single-linked, empty completion marker; it was preserved."

[[ ! -L "$LOCK_FILE" ]] || fail "the installer lock is a symlink; it was preserved."
if [[ -e "$LOCK_FILE" ]]; then
  [[ -f "$LOCK_FILE" && "$(stat -c %u -- "$LOCK_FILE")" == "$(id -u)" &&
     "$(stat -c %h -- "$LOCK_FILE")" == 1 ]] ||
    fail "the installer lock is not a user-owned regular file; it was preserved."
fi
exec {lock_fd}>>"$LOCK_FILE"
flock -n "$lock_fd" || fail "Cronos installer is active; the marker was left untouched."

[[ ! -L "$INSTALLER_DIR/completed-archive" &&
   ! -L "$INSTALLER_DIR/completed-archive/$LEGACY_REVISION" ]] ||
  fail "the marker archive path contains a symlink; it was preserved."
mkdir -p -- "$ARCHIVE_DIR"
chmod 700 -- "$INSTALLER_DIR/completed-archive" "$ARCHIVE_DIR"
[[ ! -e "$ARCHIVED_MARKER" && ! -L "$ARCHIVED_MARKER" ]] ||
  fail "an archive destination already exists; neither copy was changed."

mv -T -- "$MARKER" "$ARCHIVED_MARKER"
[[ ! -e "$MARKER" && -f "$ARCHIVED_MARKER" && ! -L "$ARCHIVED_MARKER" ]] ||
  fail "the archived marker could not be verified after migration."
say "Archived the known obsolete runtime marker without deleting it: $ARCHIVED_MARKER"
say "The current installer will re-verify runtime requirements before recording a fresh completion marker."
