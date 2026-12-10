#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE")/.." && pwd)"
SCRIPT="$ROOT/scripts/check-fresh-official-packages.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-fresh-package-test.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'Fresh package metadata test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/bin" "$TEMP_ROOT/gpg" "$TEMP_ROOT/tmp"
printf 'Server = https://mirror.example.invalid/$repo/os/$arch\n' > "$TEMP_ROOT/mirrorlist"

cat > "$TEMP_ROOT/bin/pacman-conf" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$1" == --config ]] || exit 81
config="$2"
shift 2
[[ "$1" == --repo-list ]] || exit 82
grep -Fq 'DBPath = ' "$config" || exit 83
grep -Fq 'CacheDir = ' "$config" || exit 84
grep -Fq 'LogFile = ' "$config" || exit 85
[[ "$(grep -c '^\[core\]$\|^\[extra\]$\|^\[multilib\]$' "$config")" -eq 3 ]] || exit 86
printf 'core\nextra\nmultilib\n'
MOCK

cat > "$TEMP_ROOT/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$CRONOS_TEST_CALL_LOG"
args=("$@")
config=""
dbpath=""
cachedir=""
for ((i=0; i<${#args[@]}; i++)); do
  case "${args[i]}" in
    --config) ((i+=1)); config="${args[i]}" ;;
    --dbpath) ((i+=1)); dbpath="${args[i]}" ;;
    --cachedir) ((i+=1)); cachedir="${args[i]}" ;;
  esac
done
[[ "$config" == "$CRONOS_TEST_TEMP"/cronos-fresh-pacman.*/pacman.conf ]] || exit 87
[[ "$dbpath" == "$CRONOS_TEST_TEMP"/cronos-fresh-pacman.*/db ]] || exit 88
[[ "$cachedir" == "$CRONOS_TEST_TEMP"/cronos-fresh-pacman.*/cache ]] || exit 89

if [[ " $* " == *" --refresh "* ]]; then
  [[ " $* " == *" --sync "* ]] || exit 90
  [[ " $* " != *" --sysupgrade "* ]] || exit 91
  mkdir -p "$dbpath/sync"
  : > "$dbpath/sync/core.db"
  : > "$dbpath/sync/extra.db"
  : > "$dbpath/sync/multilib.db"
  exit 0
fi

if [[ " $* " == *" -Sl "* ]]; then
  repository=""
  for arg in "$@"; do
    [[ "$arg" == "-Sl" ]] && continue
    repository="$arg"
  done
  awk -F '\t' -v repo="$repository" '
    $1 == "package" || $1 == "" || $1 ~ /^#/ { next }
    ($2 == repo && ($3 == "required" || $3 == "conditional")) { print $2, $1, "1.0-1" }
  ' "$CRONOS_TEST_MANIFEST_DIR"/*.tsv 2>/dev/null
  exit 0
fi

if [[ " $* " == *" --print "* ]]; then
  after_sync=0
  skip_next=0
  for arg in "$@"; do
    if [[ "$arg" == "--sync" ]]; then after_sync=1; continue; fi
    [[ "$after_sync" -eq 1 ]] || continue
    if [[ "$skip_next" -eq 1 ]]; then skip_next=0; continue; fi
    case "$arg" in
      --print-format) skip_next=1 ;;
      --*) ;;
      */*) printf '%s\n' "$arg" ;;
    esac
  done
  printf 'core/glibc\n'
  exit 0
fi

printf 'Unexpected pacman call: %s\n' "$*" >&2
exit 93
MOCK
chmod +x "$TEMP_ROOT/bin/pacman" "$TEMP_ROOT/bin/pacman-conf"

export TMPDIR="$TEMP_ROOT/tmp"
export CRONOS_TEST_TEMP="$TEMP_ROOT/tmp"
export CRONOS_TEST_CALL_LOG="$TEMP_ROOT/calls.log"
export CRONOS_TEST_MANIFEST_DIR="$ROOT/manifests"
export CRONOS_FRESH_REAL_PACMAN="$TEMP_ROOT/bin/pacman"
export CRONOS_FRESH_REAL_PACMAN_CONF="$TEMP_ROOT/bin/pacman-conf"
export CRONOS_FRESH_MIRRORLIST="$TEMP_ROOT/mirrorlist"
export CRONOS_FRESH_GPG_DIR="$TEMP_ROOT/gpg"
export CRONOS_FRESH_DB_TIMEOUT=30

"$SCRIPT" > "$TEMP_ROOT/pass.log"
grep -q 'Fresh official package metadata validation passed' "$TEMP_ROOT/pass.log" ||
  fail "fresh metadata validation did not complete"
[[ "$(find "$TEMP_ROOT/tmp" -mindepth 1 -maxdepth 1 -type d -name 'cronos-fresh-pacman.*' | wc -l)" -eq 0 ]] ||
  fail "temporary pacman state was not cleaned up"
grep -q -- '--sync --refresh --noconfirm --noprogressbar' "$CRONOS_TEST_CALL_LOG" ||
  fail "fresh metadata refresh command was not run"
if grep -Eq -- '--sysupgrade|--downloadonly|--root|--dbpath /var/lib/pacman' "$CRONOS_TEST_CALL_LOG"; then
  fail "fresh metadata validation attempted a package upgrade, package cache download, alternate root, or live DB path"
fi
pass "fresh metadata uses a dedicated temporary pacman DB, cache and log"
pass "only core/extra/multilib are enabled in the generated configuration"
pass "the checker resolves required and conditional package dependency closures"
pass "temporary metadata is removed without touching the live pacman state"

: > "$CRONOS_TEST_CALL_LOG"
if CRONOS_FRESH_MIRRORLIST="$TEMP_ROOT/missing-mirrorlist" "$SCRIPT" > "$TEMP_ROOT/missing.log" 2>&1; then
  fail "missing mirrorlist was accepted"
fi
[[ ! -s "$CRONOS_TEST_CALL_LOG" ]] || fail "pacman ran despite a missing mirrorlist"
pass "missing mirror metadata fails closed before pacman runs"

printf '\nFresh package metadata tests: PASS\n'
