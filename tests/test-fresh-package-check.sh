#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$BASH_SOURCE")/.." && pwd)"
SCRIPT="$ROOT/scripts/check-fresh-official-packages.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-fresh-package-test.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'Fresh package metadata test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/bin" "$TEMP_ROOT/tmp"
printf 'Server = https://mirror.example.invalid/$repo/os/$arch\n' > "$TEMP_ROOT/mirrorlist"

cat > "$TEMP_ROOT/bin/pacman-conf" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$1" == --config ]] || exit 81
config="$2"
shift 2
grep -Fq 'DBPath = ' "$config" || exit 83
grep -Fq 'CacheDir = ' "$config" || exit 84
grep -Fq 'LogFile = ' "$config" || exit 85
if [[ "$1" == --repo-list ]]; then
  [[ "$(grep -c '^\[core\]$\|^\[extra\]$\|^\[multilib\]$' "$config")" -eq 3 ]] || exit 86
  printf 'core\nextra\nmultilib\n'
  exit 0
fi
if [[ "$1" == --repo && "$3" == Server ]]; then
  repository="$2"
  printf 'https://mirror.example.invalid/%s/os/x86_64\n' "$repository"
  exit 0
fi
exit 82
MOCK

cat > "$TEMP_ROOT/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$CRONOS_TEST_CURL_LOG"
url=""
output=""
while (($#)); do
  case "$1" in
    --output) output="$2"; shift 2 ;;
    https://*) url="$1"; shift ;;
    *) shift ;;
  esac
done
[[ "$url" == https://mirror.example.invalid/* ]] || exit 71
[[ "$url" != *'/packages/'* ]] || exit 72
[[ -n "$output" ]] || exit 73
printf 'mock repository database\n' > "$output"
MOCK

cat > "$TEMP_ROOT/bin/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$CRONOS_TEST_PACMAN_LOG"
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
[[ -s "$dbpath/sync/core.db" && -s "$dbpath/sync/extra.db" && -s "$dbpath/sync/multilib.db" ]] || exit 94

if [[ " $* " == *" -Sl "* ]]; then
  repository=""
  after_list=0
  for arg in "$@"; do
    if [[ "$arg" == "-Sl" ]]; then after_list=1; continue; fi
    [[ "$after_list" -eq 1 ]] && repository="$arg"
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
chmod +x "$TEMP_ROOT/bin/pacman" "$TEMP_ROOT/bin/pacman-conf" "$TEMP_ROOT/bin/curl"

export TMPDIR="$TEMP_ROOT/tmp"
export CRONOS_TEST_TEMP="$TEMP_ROOT/tmp"
export CRONOS_TEST_PACMAN_LOG="$TEMP_ROOT/pacman.log"
export CRONOS_TEST_CURL_LOG="$TEMP_ROOT/curl.log"
export CRONOS_TEST_MANIFEST_DIR="$ROOT/manifests"
export CRONOS_FRESH_REAL_PACMAN="$TEMP_ROOT/bin/pacman"
export CRONOS_FRESH_REAL_PACMAN_CONF="$TEMP_ROOT/bin/pacman-conf"
export CRONOS_FRESH_CURL="$TEMP_ROOT/bin/curl"
export CRONOS_FRESH_MIRRORLIST="$TEMP_ROOT/mirrorlist"

"$SCRIPT" > "$TEMP_ROOT/pass.log"
grep -q 'Fresh official package metadata validation passed' "$TEMP_ROOT/pass.log" ||
  fail "fresh metadata validation did not complete"
[[ "$(grep -c '\.db --output' "$CRONOS_TEST_CURL_LOG")" -eq 3 ]] ||
  fail "the script did not download exactly three official repository databases"
grep -q 'https://mirror.example.invalid/core/os/x86_64/core.db' "$CRONOS_TEST_CURL_LOG" ||
  fail "the core database URL was not expanded correctly"
if grep -Eiq '/(core|extra|multilib)/.*\.pkg\.tar|--sysupgrade|--refresh|--root' "$CRONOS_TEST_CURL_LOG" "$CRONOS_TEST_PACMAN_LOG"; then
  fail "fresh metadata validation attempted package downloads, refresh transactions or alternate-root operations"
fi
[[ "$(find "$TEMP_ROOT/tmp" -mindepth 1 -maxdepth 1 -type d -name 'cronos-fresh-pacman.*' | wc -l)" -eq 0 ]] ||
  fail "temporary pacman state was not cleaned up"
pass "only official repository databases are downloaded into isolated temporary storage"
pass "pacman package-source and dependency-closure queries use the temporary database"
pass "the host's live pacman database, package cache and installed packages are never changed"

: > "$CRONOS_TEST_PACMAN_LOG"
: > "$CRONOS_TEST_CURL_LOG"
if CRONOS_FRESH_MIRRORLIST="$TEMP_ROOT/missing-mirrorlist" "$SCRIPT" > "$TEMP_ROOT/missing.log" 2>&1; then
  fail "missing mirrorlist was accepted"
fi
[[ ! -s "$CRONOS_TEST_CURL_LOG" && ! -s "$CRONOS_TEST_PACMAN_LOG" ]] ||
  fail "pacman or curl ran despite a missing mirrorlist"
pass "missing mirror metadata fails closed before downloads or pacman queries"

printf '\nFresh package metadata tests: PASS\n'
