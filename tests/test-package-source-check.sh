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
  while IFS=$'\t' read -r package repository status purpose || [[ -n "${package:-}" ]]; do
    [[ -z "${package:-}" || "$package" == \#* || "$package" == package ]] && continue
    if [[ "$status" == required ]]; then
      printf '%s %s 1.0-1\n' "$repository" "$package" >> "$TEMP_ROOT/db/$repository"
    fi
  done < "$manifest"
done

cat > "$TEMP_ROOT/pacman" <<'PACMAN'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == -Sl && -n "${2:-}" ]] || exit 90
repo="$2"
[[ -r "${CRONOS_TEST_DB:?}/$repo" ]] || exit 91
cat "$CRONOS_TEST_DB/$repo"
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

run_check > "$TEMP_ROOT/pass.log" || fail "valid official package database was rejected"
grep -q 'Resolved ' "$TEMP_ROOT/pass.log" || fail "success summary was not printed"
pass "required manifest packages resolve from their declared official repositories"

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

printf '\nAll package-source resolver tests passed.\n'
