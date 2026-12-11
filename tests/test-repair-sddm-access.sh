#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/repair-sddm-access.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-sddm-access-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'SDDM access repair test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

if ! command -v unshare >/dev/null 2>&1 || ! unshare --user --map-root-user true >/dev/null 2>&1; then
  printf 'SKIP: unprivileged user namespaces are unavailable; SDDM directory access remains an install-time gate.\n'
  exit 0
fi

make_fixture() {
  local root="$1"
  mkdir -p "$root/usr/share/sddm/themes/cronos" "$root/etc/sddm.conf.d"
  printf 'cronos-sddm-theme-v1\n' > "$root/usr/share/sddm/themes/cronos/.cronos-managed"
  # Mirror the required files installed by install-sddm-theme.sh. Their real
  # contents are covered by the dedicated SDDM theme test; this fixture is
  # specifically for path and read-permission recovery.
  printf 'import QtQuick 2.15\n' > "$root/usr/share/sddm/themes/cronos/Main.qml"
  printf '[General]\n' > "$root/usr/share/sddm/themes/cronos/theme.conf"
  printf 'QtVersion=6\n' > "$root/usr/share/sddm/themes/cronos/metadata.desktop"
  printf '<svg/>\n' > "$root/usr/share/sddm/themes/cronos/background.svg"
  printf '[Theme]\nCurrent=cronos\n' > "$root/etc/sddm.conf.d/50-cronos-theme.conf"
  chmod 0700 "$root/usr/share/sddm" "$root/usr/share/sddm/themes" "$root/etc/sddm.conf.d"
  chmod 0755 "$root/usr/share/sddm/themes/cronos"
  chmod 0644 "$root/usr/share/sddm/themes/cronos/.cronos-managed"
  chmod 0600 "$root/etc/sddm.conf.d/50-cronos-theme.conf"
}
run() {
  local root="$1"; shift
  unshare --user --map-root-user -- env \
    CRONOS_SDDM_ACCESS_TEST_MODE=1 \
    CRONOS_SDDM_ACCESS_ROOT="$root/usr/share/sddm" \
    CRONOS_SDDM_ACCESS_THEME_PARENT="$root/usr/share/sddm/themes" \
    CRONOS_SDDM_ACCESS_THEME_DIR="$root/usr/share/sddm/themes/cronos" \
    CRONOS_SDDM_ACCESS_CONFIG_DIR="$root/etc/sddm.conf.d" \
    CRONOS_SDDM_ACCESS_CONFIG_FILE="$root/etc/sddm.conf.d/50-cronos-theme.conf" \
    bash "$SCRIPT" "$@"
}

FRESH="$TMP/fresh"
make_fixture "$FRESH"
run "$FRESH" --dry-run > "$TMP/preview.log" || fail "safe preview rejected the managed SDDM paths"
[[ "$(stat -c %a "$FRESH/usr/share/sddm")" == 700 ]] || fail "dry-run changed the SDDM parent directory"
[[ "$(stat -c %a "$FRESH/usr/share/sddm/themes")" == 700 ]] || fail "dry-run changed the theme parent directory"
[[ "$(stat -c %a "$FRESH/etc/sddm.conf.d")" == 700 ]] || fail "dry-run changed the config directory"
pass "dry-run identifies root-only SDDM directories without changing them"

run "$FRESH" --apply --yes > "$TMP/apply.log" || fail "approved SDDM directory repair failed"
for dir in "$FRESH/usr/share/sddm" "$FRESH/usr/share/sddm/themes" "$FRESH/etc/sddm.conf.d"; do
  [[ "$(stat -c %a "$dir")" == 755 ]] || fail "directory was not repaired to 0755: $dir"
done
[[ "$(stat -c %a "$FRESH/etc/sddm.conf.d/50-cronos-theme.conf")" == 644 ]] ||
  fail "Cronos SDDM drop-in was not repaired to 0644"
grep -Fq 'SDDM theme and configuration access checks completed' "$TMP/apply.log" || fail "successful repair was not reported"
pass "only verified root-owned Cronos SDDM directories are repaired to 0755"

run "$FRESH" --apply --yes > "$TMP/repeat.log" || fail "idempotent directory repair failed"
grep -Fq 'OK:' "$TMP/repeat.log" || fail "already-readable directories were not accepted"
pass "repeat repair is idempotent"

CUSTOM="$TMP/custom"
make_fixture "$CUSTOM"
chmod 0750 "$CUSTOM/etc/sddm.conf.d"
if run "$CUSTOM" --apply --yes > "$TMP/custom.log" 2>&1; then
  fail "custom restrictive config-directory permissions were changed automatically"
fi
[[ "$(stat -c %a "$CUSTOM/etc/sddm.conf.d")" == 750 ]] || fail "custom directory permissions were changed"
grep -Fq 'custom restrictive permissions' "$TMP/custom.log" || fail "custom permission refusal was not reported"
pass "custom restrictive permissions are preserved"

UNMANAGED="$TMP/unmanaged"
make_fixture "$UNMANAGED"
printf 'unmanaged\n' > "$UNMANAGED/usr/share/sddm/themes/cronos/.cronos-managed"
if run "$UNMANAGED" --apply --yes > "$TMP/unmanaged.log" 2>&1; then
  fail "unmanaged theme directory was modified"
fi
[[ "$(stat -c %a "$UNMANAGED/etc/sddm.conf.d")" == 700 ]] || fail "unmanaged paths were modified"
grep -Fq 'management marker is not recognized' "$TMP/unmanaged.log" || fail "unmanaged marker refusal was not reported"
pass "unmanaged SDDM paths are preserved"

SYMLINK="$TMP/symlink"
make_fixture "$SYMLINK"
rm -rf "$SYMLINK/etc/sddm.conf.d"
ln -s ../other "$SYMLINK/etc/sddm.conf.d"
if run "$SYMLINK" --apply --yes > "$TMP/symlink.log" 2>&1; then
  fail "symlinked SDDM config directory was accepted"
fi
grep -Fq 'managed SDDM path is a symlink' "$TMP/symlink.log" || fail "symlink refusal was not reported"
pass "symlinked SDDM directories are rejected without following them"

printf '\nSDDM path access tests: PASS\n'
