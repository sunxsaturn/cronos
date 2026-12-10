#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE")/.." && pwd)"
REAL_PACMAN="$(command -v ${CRONOS_FRESH_REAL_PACMAN:-pacman})"
REAL_PACMAN_CONF="$(command -v ${CRONOS_FRESH_REAL_PACMAN_CONF:-pacman-conf})"
MIRRORLIST="${CRONOS_FRESH_MIRRORLIST:-/etc/pacman.d/mirrorlist}"
GPG_DIR="${CRONOS_FRESH_GPG_DIR:-/etc/pacman.d/gnupg}"
TIMEOUT_SECONDS="${CRONOS_FRESH_DB_TIMEOUT:-180}"

fail() {
  printf 'Fresh official package check: %s\n' "$*" >&2
  exit 1
}

[[ -x "$REAL_PACMAN" ]] || fail "pacman is unavailable."
[[ -x "$REAL_PACMAN_CONF" ]] || fail "pacman-conf is unavailable."
[[ -r "$MIRRORLIST" ]] || fail "the Arch mirror list is missing or unreadable: $MIRRORLIST"
[[ -d "$GPG_DIR" && -r "$GPG_DIR" ]] || fail "the pacman signature keyring is missing or unreadable: $GPG_DIR"
[[ "$TIMEOUT_SECONDS" =~ ^[1-9][0-9]{1,3}$ ]] || fail "CRONOS_FRESH_DB_TIMEOUT must be between 10 and 9999 seconds."
command -v timeout >/dev/null 2>&1 || fail "the coreutils timeout command is required."
command -v mktemp >/dev/null 2>&1 || fail "mktemp is required."
command -v install >/dev/null 2>&1 || fail "install is required."

WORK="$(mktemp -d "${TMPDIR:-/tmp}/cronos-fresh-pacman.XXXXXXXX")"
cleanup() {
  local status=$?
  rm -rf -- "$WORK"
  return "$status"
}
trap cleanup EXIT

DB_PATH="$WORK/db"
CACHE_PATH="$WORK/cache"
CONFIG_PATH="$WORK/pacman.conf"
BIN_PATH="$WORK/bin"
mkdir -m 700 -- "$DB_PATH" "$CACHE_PATH" "$BIN_PATH"

# This isolated config contains only the three official stable repositories.
# All writable pacman paths live beneath WORK; the host's live state and keyring are untouched.
cat > "$CONFIG_PATH" <<EOF
[options]
Architecture = auto
DBPath = $DB_PATH
CacheDir = $CACHE_PATH
LogFile = $WORK/pacman.log
GPGDir = $GPG_DIR
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Include = $MIRRORLIST
Usage = Sync Search

[extra]
Include = $MIRRORLIST
Usage = Sync Search

[multilib]
Include = $MIRRORLIST
Usage = Sync Search
EOF
chmod 600 -- "$CONFIG_PATH"

repo_list="$("$REAL_PACMAN_CONF" --config "$CONFIG_PATH" --repo-list 2>&1)" ||
  fail "could not parse the isolated pacman configuration: $repo_list"
[[ "$repo_list" == $'core\nextra\nmultilib' ]] ||
  fail "the isolated configuration did not resolve to exactly core, extra and multilib."

# Wrappers pin every checker query to the isolated configuration and database.
cat > "$BIN_PATH/pacman" <<'WRAPPER'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$CRONOS_REAL_PACMAN" --config "$CRONOS_ISOLATED_CONFIG" --dbpath "$CRONOS_ISOLATED_DB" --cachedir "$CRONOS_ISOLATED_CACHE" "$@"
WRAPPER
cat > "$BIN_PATH/pacman-conf" <<'WRAPPER'
#!/usr/bin/env bash
set -Eeuo pipefail
exec "$CRONOS_REAL_PACMAN_CONF" --config "$CRONOS_ISOLATED_CONFIG" "$@"
WRAPPER
chmod 700 -- "$BIN_PATH/pacman" "$BIN_PATH/pacman-conf"

export CRONOS_REAL_PACMAN="$REAL_PACMAN"
export CRONOS_REAL_PACMAN_CONF="$REAL_PACMAN_CONF"
export CRONOS_ISOLATED_CONFIG="$CONFIG_PATH"
export CRONOS_ISOLATED_DB="$DB_PATH"
export CRONOS_ISOLATED_CACHE="$CACHE_PATH"

printf 'Refreshing official Arch repository metadata in an isolated temporary database...\n'
printf 'Repositories: core, extra, multilib\n'
printf 'Pacman DB/cache/log paths: temporary directory only\n'
if ! timeout "$TIMEOUT_SECONDS" "$REAL_PACMAN" \
  --config "$CONFIG_PATH" --dbpath "$DB_PATH" --cachedir "$CACHE_PATH" \
  --sync --refresh --noconfirm --noprogressbar; then
  fail "fresh official repository metadata could not be synchronized within $TIMEOUT_SECONDS seconds. No live pacman database or system files were changed."
fi

for repository in core extra multilib; do
  [[ -s "$DB_PATH/sync/$repository.db" ]] ||
    fail "the fresh $repository repository database was not created."
done

printf 'Fresh official repository metadata is ready; resolving packages and dependency closures...\n'
CRONOS_PACMAN="$BIN_PATH/pacman" \
CRONOS_PACMAN_CONF="$BIN_PATH/pacman-conf" \
  bash "$ROOT/scripts/check-official-packages.sh" --status required
CRONOS_PACMAN="$BIN_PATH/pacman" \
CRONOS_PACMAN_CONF="$BIN_PATH/pacman-conf" \
  bash "$ROOT/scripts/check-official-packages.sh" --status conditional

printf '\nFresh official package metadata validation passed.\n'
printf 'Only temporary repository databases were downloaded; no packages were installed and live pacman state was not changed.\n'
