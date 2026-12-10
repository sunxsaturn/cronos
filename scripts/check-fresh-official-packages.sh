#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE")/.." && pwd)"
REAL_PACMAN="$(command -v ${CRONOS_FRESH_REAL_PACMAN:-pacman})"
REAL_PACMAN_CONF="$(command -v ${CRONOS_FRESH_REAL_PACMAN_CONF:-pacman-conf})"
CURL_BIN="$(command -v ${CRONOS_FRESH_CURL:-curl})"
MIRRORLIST="${CRONOS_FRESH_MIRRORLIST:-/etc/pacman.d/mirrorlist}"

fail() {
  printf 'Fresh official package check: %s\n' "$*" >&2
  exit 1
}

[[ -x "$REAL_PACMAN" ]] || fail "pacman is unavailable."
[[ -x "$REAL_PACMAN_CONF" ]] || fail "pacman-conf is unavailable."
[[ -x "$CURL_BIN" ]] || fail "curl is unavailable."
[[ -r "$MIRRORLIST" ]] || fail "the Arch mirror list is missing or unreadable: $MIRRORLIST"
command -v mktemp >/dev/null 2>&1 || fail "mktemp is required."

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
mkdir -m 700 -- "$DB_PATH/sync"

# No pacman refresh transaction is run here: only repository DB archives
# are downloaded over HTTPS. Package queries are pinned to this disposable DB.
cat > "$CONFIG_PATH" <<EOF
[options]
Architecture = auto
DBPath = $DB_PATH
CacheDir = $CACHE_PATH
LogFile = $WORK/pacman.log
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

for repository in core extra multilib; do
  servers="$("$REAL_PACMAN_CONF" --config "$CONFIG_PATH" --repo "$repository" Server 2>&1)" ||
    fail "could not resolve official mirror URLs for $repository: $servers"
  [[ -n "$servers" ]] || fail "no mirror URLs are configured for $repository."
  mapfile -t server_list <<< "$servers"
  database="$DB_PATH/sync/$repository.db"
  downloaded=0

  for server in "${server_list[@]}"; do
    [[ -n "$server" ]] || continue
    server="${server//\$repo/$repository}"
    server="${server//\$arch/x86_64}"
    [[ "$server" == https://* ]] || continue
    url="${server%/}/$repository.db"
    rm -f -- "$database"
    if "$CURL_BIN" --proto '=https' --tlsv1.2 --location --fail --silent --show-error \
      --connect-timeout 10 --max-time 60 --retry 1 --max-filesize 50000000 \
      "$url" --output "$database"; then
      if [[ -s "$database" ]]; then
        downloaded=1
        break
      fi
    fi
  done

  [[ "$downloaded" -eq 1 ]] ||
    fail "could not download a fresh $repository.db from any configured HTTPS mirror."
  printf 'Downloaded fresh %s repository metadata into temporary storage.\n' "$repository"
done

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

printf 'Fresh official repository metadata is ready; resolving package manifests and complete dependency closures...\n'
CRONOS_PACMAN="$BIN_PATH/pacman" \
CRONOS_PACMAN_CONF="$BIN_PATH/pacman-conf" \
  bash "$ROOT/scripts/check-official-packages.sh" --status required
CRONOS_PACMAN="$BIN_PATH/pacman" \
CRONOS_PACMAN_CONF="$BIN_PATH/pacman-conf" \
  bash "$ROOT/scripts/check-official-packages.sh" --status conditional

printf '\nFresh official package metadata validation passed.\n'
printf 'Only temporary repository database archives were downloaded over HTTPS; no package files were downloaded or installed, and the host pacman database/cache/configuration were not changed.\n'
