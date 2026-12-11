#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "\${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/install-runtime-requirements.sh"
TMP="$(mktemp -d "\${TMPDIR:-/tmp}/cronos-runtime-packages-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail(){ printf 'Runtime requirements test: FAIL: %s\n' "$*" >&2; exit 1; }
pass(){ printf 'PASS: %s\n' "$*"; }
BIN="$TMP/bin"; DB="$TMP/db"; LOG="$TMP/calls.log"
mkdir -p "$BIN" "$DB"
cat > "$BIN/pacman-conf" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == "--repo-list" ]] || exit 2
printf '%s\n' "\${MOCK_REPOS:-core extra multilib}"
MOCK
cat > "$BIN/pacman" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'PACMAN:%s\n' "$*" >> "$MOCK_LOG"
case "$1" in
  -Si)
    case "$2" in
      rtkit|lsp-plugins-lv2) repo=Extra ;;
      wireless-regdb) repo=Core ;;
      *) exit 2 ;;
    esac
    printf 'Repository      : %s\nName            : %s\n' "$repo" "$2"
    ;;
  -Q)
    [[ -f "$MOCK_DB/$2" ]] || exit 1
    printf '%s 1.0-1\n' "$2"
    ;;
  -Syu)
    [[ "\${MOCK_FAIL_INSTALL:-0}" != 1 ]] || exit 42
    for arg in "$@"; do
      case "$arg" in rtkit|lsp-plugins-lv2|wireless-regdb) : > "$MOCK_DB/$arg" ;; esac
    done
    ;;
  *) exit 2 ;;
esac
MOCK
cat > "$BIN/snapshot" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'SNAPSHOT:%s\n' "$*" >> "$MOCK_LOG"
[[ "\${MOCK_FAIL_SNAPSHOT:-0}" != 1 ]]
MOCK
chmod +x "$BIN/pacman" "$BIN/pacman-conf" "$BIN/snapshot"
export MOCK_DB="$DB" MOCK_LOG="$LOG" PATH="$BIN:/usr/bin:/bin"
export CRONOS_RUNTIME_REQUIREMENTS_TEST_MODE=1
export CRONOS_RUNTIME_PACMAN="$BIN/pacman"
export CRONOS_RUNTIME_PACMAN_CONF="$BIN/pacman-conf"
export CRONOS_RUNTIME_SNAPSHOT_HELPER="$BIN/snapshot"

bash "$SCRIPT" --dry-run > "$TMP/preview.log"
grep -Fq 'Missing official runtime requirements: rtkit lsp-plugins-lv2 wireless-regdb' "$TMP/preview.log" ||
  fail "dry-run did not list all missing requirements"
! grep -Fq 'SNAPSHOT:' "$LOG" || fail "dry-run performed a snapshot"
! grep -Fq 'PACMAN:-Syu' "$LOG" || fail "dry-run performed a package transaction"
pass "dry-run reports missing runtime requirements without system changes"

if MOCK_REPOS='core extra thirdparty' bash "$SCRIPT" --dry-run > "$TMP/repo.log" 2>&1; then
  fail "an unapproved repository was accepted"
fi
grep -Fq "unapproved pacman repository 'thirdparty'" "$TMP/repo.log" ||
  fail "unapproved repository was not identified"
pass "unapproved repositories block runtime package transactions"

: > "$LOG"
if MOCK_FAIL_SNAPSHOT=1 bash "$SCRIPT" --apply --yes > "$TMP/snapshot-failure.log" 2>&1; then
  fail "snapshot failure unexpectedly succeeded"
fi
grep -Fq 'SNAPSHOT:--apply --yes' "$LOG" || fail "the snapshot helper was not called"
! grep -Fq 'PACMAN:-Syu' "$LOG" || fail "packages were installed despite snapshot failure"
pass "a failed root-only snapshot blocks the package transaction"

: > "$LOG"
bash "$SCRIPT" --apply --yes > "$TMP/apply.log"
snapshot_line="$(grep -n '^SNAPSHOT:' "$LOG" | cut -d: -f1)"
pacman_line="$(grep -n '^PACMAN:-Syu' "$LOG" | cut -d: -f1)"
[[ -n "$snapshot_line" && -n "$pacman_line" && "$snapshot_line" -lt "$pacman_line" ]] ||
  fail "full package upgrade did not follow the required snapshot"
grep -Fq -- '-Syu --needed --noconfirm rtkit lsp-plugins-lv2 wireless-regdb' "$LOG" ||
  fail "the approved transaction is not one full Arch upgrade with the exact requirements"
pass "apply snapshots before one full official-package transaction"

: > "$LOG"
bash "$SCRIPT" --apply --yes > "$TMP/repeat.log"
! grep -Fq 'SNAPSHOT:' "$LOG" || fail "repeat apply created an unnecessary snapshot"
! grep -Fq 'PACMAN:-Syu' "$LOG" || fail "repeat apply started an unnecessary package transaction"
grep -Fq 'All first-boot runtime requirements are already installed' "$TMP/repeat.log" ||
  fail "repeat apply did not verify installed packages"
pass "repeat apply is idempotent after all requirements are installed"

printf '\nRuntime requirements tests: PASS\n'
