#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
CHECKER="$ROOT/scripts/check-official-packages.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-package-tests.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'TEST FAILURE: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/db"
for repo in core extra multilib; do : > "$TEMP_ROOT/db/$repo"; done

# Create a deterministic fake sync database from required manifest records.
for manifest in "$ROOT"/manifests/*.tsv; do
  [[ "$(basename -- "$manifest")" != "flatpak.tsv" ]] || continue
  while IFS=$'\t' read -r package repository status _ || [[ -n "${package:-}" ]]; do
    [[ -z "${package:-}" || "$package" == \#* || "$package" == package ]] && continue
    if [[ "$status" == required ]]; then
      printf '%s %s 1.0-1\n' "$repository" "$package" >> "$TEMP_ROOT/db/$repository"
    fi
  done < "$manifest"
done

cat > "$TEMP_ROOT/pacman" <<'PACMAN'
#!/usr/bin/env bash
set -Eeuo pipefail
case "${1:-}" in
  -Sl)
    [[ -n "${2:-}" ]] || exit 90
    repo="$2"
    [[ -r "${CRONOS_TEST_DB:?}/$repo" ]] || exit 91
    cat "$CRONOS_TEST_DB/$repo"
    ;;
  --sync)
    [[ "${CRONOS_TEST_RESOLVE_FAIL:-0}" != 1 ]] || {
      printf 'mock dependency resolution failure\n' >&2
      exit 93
    }
    shift
    targets=()
    while (($#)); do
      case "$1" in
        --print|--noconfirm) shift ;;
        --print-format) shift 2 ;;
        */*) targets+=("$1"); shift ;;
        *) printf 'unexpected resolver argument: %s\n' "$1" >&2; exit 94 ;;
      esac
    done
    printf '%s\n' "${targets[@]}"
    printf 'core/glibc\n'
    if [[ "${CRONOS_TEST_BAD_CLOSURE:-0}" == 1 ]]; then
      printf 'aur/foreign-dependency\n'
    fi
    ;;
  *)
    printf 'unexpected pacman invocation\n' >&2
    exit 95
    ;;
esac
PACMAN

cat > "$TEMP_ROOT/pacman-conf" <<'PACMANCONF'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == --repo-list ]] || exit 92
if [[ "${CRONOS_TEST_THIRD_PARTY:-0}" == 1 ]]; then
  printf 'core\nextra\nmultilib\nchaotic-aur\n'
elif [[ "${CRONOS_TEST_NO_MULTILIB:-0}" == 1 ]]; then
  printf 'core\nextra\n'
else
  printf 'core\nextra\nmultilib\n'
fi
PACMANCONF
chmod +x "$TEMP_ROOT/pacman" "$TEMP_ROOT/pacman-conf"

run_check() {
  CRONOS_PACMAN="$TEMP_ROOT/pacman" \
  CRONOS_PACMAN_CONF="$TEMP_ROOT/pacman-conf" \
  CRONOS_TEST_DB="$TEMP_ROOT/db" \
    "$CHECKER" --status required
}

run_check > "$TEMP_ROOT/pass.log" || fail "valid official package databases and dependency closure were rejected"
grep -q 'Resolved ' "$TEMP_ROOT/pass.log" || fail "success summary was not printed"
grep -q 'OK  dependency core/glibc' "$TEMP_ROOT/pass.log" || fail "transitive official dependency was not checked"
! grep -Eq 'com\\.heroicgameslauncher\\.hgl|com\\.ktechpit\\.whatsie' "$TEMP_ROOT/pass.log" ||
  fail "Flathub application IDs entered the native Arch package resolver"
pass "direct manifest packages and transitive dependencies resolve from official repositories"

cp -a "$TEMP_ROOT/db" "$TEMP_ROOT/missing-db"
grep -v '^extra dux-shell ' "$TEMP_ROOT/missing-db/extra" > "$TEMP_ROOT/missing-db/extra.new" || true
mv "$TEMP_ROOT/missing-db/extra.new" "$TEMP_ROOT/missing-db/extra"
if CRONOS_PACMAN="$TEMP_ROOT/pacman" CRONOS_PACMAN_CONF="$TEMP_ROOT/pacman-conf" \
  CRONOS_TEST_DB="$TEMP_ROOT/missing-db" "$CHECKER" --status required >"$TEMP_ROOT/missing.log" 2>&1; then
  fail "missing package was incorrectly accepted"
fi
grep -q "dux-shell" "$TEMP_ROOT/missing.log" || fail "missing-package error did not identify the package"
pass "missing packages fail closed with a precise diagnostic"

if CRONOS_PACMAN="$TEMP_ROOT/pacman" CRONOS_PACMAN_CONF="$TEMP_ROOT/pacman-conf" \
  CRONOS_TEST_DB="$TEMP_ROOT/db" CRONOS_TEST_THIRD_PARTY=1 \
  "$CHECKER" --status required >"$TEMP_ROOT/third-party.log" 2>&1; then
  fail "third-party repository was incorrectly accepted"
fi
grep -q "chaotic-aur" "$TEMP_ROOT/third-party.log" || fail "third-party repository error was not identified"
pass "non-official pacman repositories are rejected"

if CRONOS_PACMAN="$TEMP_ROOT/pacman" CRONOS_PACMAN_CONF="$TEMP_ROOT/pacman-conf" \
  CRONOS_TEST_DB="$TEMP_ROOT/db" CRONOS_TEST_NO_MULTILIB=1 \
  "$CHECKER" --status required >"$TEMP_ROOT/multilib.log" 2>&1; then
  fail "disabled required repository was incorrectly accepted"
fi
grep -q "multilib" "$TEMP_ROOT/multilib.log" || fail "disabled-repository error was not identified"
pass "disabled official repositories block packages that require them"

if CRONOS_PACMAN="$TEMP_ROOT/pacman" CRONOS_PACMAN_CONF="$TEMP_ROOT/pacman-conf" \
  CRONOS_TEST_DB="$TEMP_ROOT/db" CRONOS_TEST_BAD_CLOSURE=1 \
  "$CHECKER" --status required >"$TEMP_ROOT/bad-closure.log" 2>&1; then
  fail "dependency closure from an unapproved source was incorrectly accepted"
fi
grep -q "foreign-dependency" "$TEMP_ROOT/bad-closure.log" || fail "unapproved dependency error did not identify the package"
pass "unapproved transitive dependency sources are rejected"

if CRONOS_PACMAN="$TEMP_ROOT/pacman" CRONOS_PACMAN_CONF="$TEMP_ROOT/pacman-conf" \
  CRONOS_TEST_DB="$TEMP_ROOT/db" CRONOS_TEST_RESOLVE_FAIL=1 \
  "$CHECKER" --status required >"$TEMP_ROOT/resolve-fail.log" 2>&1; then
  fail "dependency resolution failure was incorrectly accepted"
fi
grep -q "full dependency closure" "$TEMP_ROOT/resolve-fail.log" || fail "resolver failure error was not identified"
pass "incomplete dependency resolution fails closed"

printf '\nAll package-source resolver tests passed.\n'
