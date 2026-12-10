#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
fail() { printf 'cronos public installer: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos public installer: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as the intended desktop user, not root."
[[ -t 1 && -r /dev/tty ]] || fail "the public installer requires a terminal. Run the command directly in your terminal."
for required in curl tar mktemp mkdir rm; do
  command -v "$required" >/dev/null 2>&1 || fail "required command '$required' is missing."
done
WORK_DIR="$(mktemp -d /tmp/cronos-public-installer.XXXXXXXX)"
cleanup() { rm -rf -- "$WORK_DIR"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
SOURCE_DIR="$WORK_DIR/source"
ARCHIVE="$WORK_DIR/cronos-main.tar.gz"
ARCHIVE_URL="https://codeload.github.com/sunxsaturn/cronos/tar.gz/refs/heads/main"
mkdir -m 700 -- "$SOURCE_DIR"
say "Downloading the current public Cronos main branch into a private temporary directory."
if ! curl -fsSL --proto '=https' --proto-redir '=https' --retry 3 --connect-timeout 15 --max-time 900 -o "$ARCHIVE" "$ARCHIVE_URL"; then
  fail "could not download the Cronos source archive from GitHub."
fi
tar -tzf "$ARCHIVE" >/dev/null 2>&1 || fail "the downloaded GitHub archive is not a valid gzip tar archive."
if ! tar --extract --gzip --file "$ARCHIVE" --directory "$SOURCE_DIR" --strip-components=1 --no-same-owner --no-same-permissions; then
  fail "could not safely extract the Cronos source archive."
fi
INSTALLER="$SOURCE_DIR/scripts/install-cronos.sh"
[[ -f "$INSTALLER" && ! -L "$INSTALLER" ]] || fail "the staged Cronos orchestrator is missing or unsafe."
[[ -f "$SOURCE_DIR/scripts/install-packages.sh" && ! -L "$SOURCE_DIR/scripts/install-packages.sh" ]] || fail "the staged official package bootstrap is missing or unsafe."
say "Development/pre-release installer: fresh-Arch and graphical acceptance are not yet complete."
say "The staged installer will show the planned system changes and require you to type yes exactly."
say "No system changes are authorized by this bootstrap itself; the staged install obtains approval before applying changes."
say "If a stage fails, rerun this same public command to resume from recorded completed stages."
if bash "$INSTALLER" --apply </dev/tty; then
  say "the staged Cronos installer completed."
  exit 0
else
  status=$?
  say "the staged installer exited with status $status; its log and completed-stage markers are retained under your user state directory."
  exit "$status"
fi
