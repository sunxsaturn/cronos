#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/migrate-legacy-runtime-marker.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-legacy-marker-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Legacy marker migration test: FAIL: %s\\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged desktop user."
LEGACY_REVISION="fd2fd6ad96dc80d827812478976728e5b91b1dd0"

make_home() {
  local home="$1"
  mkdir -p "$home/.local/state/cronos/installer/completed"
  printf '%s\\n' "$LEGACY_REVISION" > "$home/.local/state/cronos/installer/source-revision"
}

HOME_ONE="$TMP/home-one"
make_home "$HOME_ONE"
install -m 0600 /dev/null "$HOME_ONE/.local/state/cronos/installer/completed/runtime-packages.done"
HOME="$HOME_ONE" bash "$SCRIPT" > "$TMP/first.log"
ARCHIVED="$HOME_ONE/.local/state/cronos/installer/completed-archive/$LEGACY_REVISION/runtime-packages.done"
[[ ! -e "$HOME_ONE/.local/state/cronos/installer/completed/runtime-packages.done" ]] ||
  fail "the stale marker remains in the active completion directory."
[[ -f "$ARCHIVED" && ! -L "$ARCHIVED" && "$(stat -c %a "$ARCHIVED")" == 600 ]] ||
  fail "the original marker was not preserved in the private archive."
grep -Fq "Archived the known obsolete runtime marker" "$TMP/first.log" ||
  fail "the migration was not reported."
pass "the exact known marker is atomically archived and preserved"

HOME="$HOME_ONE" bash "$SCRIPT" > "$TMP/repeat.log"
grep -Fq "already safely archived" "$TMP/repeat.log" ||
  fail "repeat migration is not idempotent."
[[ -f "$ARCHIVED" ]] || fail "repeat migration changed the archived marker."
pass "repeat migration is idempotent"

HOME_TWO="$TMP/home-two"
make_home "$HOME_TWO"
install -m 0600 /dev/null "$HOME_TWO/.local/state/cronos/installer/completed/runtime-packages.done"
printf '%s\\n' aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa > "$HOME_TWO/.local/state/cronos/installer/source-revision"
HOME="$HOME_TWO" bash "$SCRIPT" > "$TMP/unrelated.log"
[[ -f "$HOME_TWO/.local/state/cronos/installer/completed/runtime-packages.done" ]] ||
  fail "a marker for an unrelated revision was touched."
grep -Fq "No migration needed" "$TMP/unrelated.log" ||
  fail "unrelated revision was not reported as a no-op."
pass "unrelated source revisions and markers are left untouched"

HOME_THREE="$TMP/home-three"
make_home "$HOME_THREE"
printf 'do-not-move\\n' > "$TMP/outside-marker"
ln -s "$TMP/outside-marker" "$HOME_THREE/.local/state/cronos/installer/completed/runtime-packages.done"
if HOME="$HOME_THREE" bash "$SCRIPT" > "$TMP/symlink.log" 2>&1; then
  fail "a symlinked marker was accepted."
fi
[[ -L "$HOME_THREE/.local/state/cronos/installer/completed/runtime-packages.done" ]] ||
  fail "the unsafe symlink was changed."
grep -Fq 'not a regular file' "$TMP/symlink.log" ||
  fail "symlink rejection was not explained."
pass "symlinked markers fail closed without altering their targets"

HOME_FOUR="$TMP/home-four"
make_home "$HOME_FOUR"
install -m 0600 /dev/null "$HOME_FOUR/.local/state/cronos/installer/completed/runtime-packages.done"
ln "$HOME_FOUR/.local/state/cronos/installer/completed/runtime-packages.done" "$TMP/second-link"
if HOME="$HOME_FOUR" bash "$SCRIPT" > "$TMP/hardlink.log" 2>&1; then
  fail "a multiply-linked marker was accepted."
fi
[[ -f "$HOME_FOUR/.local/state/cronos/installer/completed/runtime-packages.done" ]] ||
  fail "the unsafe hard-linked marker was changed."
pass "hard-linked markers fail closed"

printf '\\nLegacy marker migration tests: PASS\\n'
