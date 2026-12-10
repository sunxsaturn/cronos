#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/cronos-screenshot.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-screenshot-test.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'TEST FAILURE: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/bin" "$TEMP_ROOT/pictures"

cat > "$TEMP_ROOT/bin/hyprshot" <<'HYPRSHOT'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == --mode && "${2:-}" == region && "${3:-}" == --raw ]] || {
  printf 'Hyprshot was not called in raw region mode.\n' >&2
  exit 41
}
printf '\211PNG\r\n\032\ncronos-test-image'
HYPRSHOT

cat > "$TEMP_ROOT/bin/wl-copy" <<'WLCOPY'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == --type && "${2:-}" == image/png ]] || exit 42
cat > "${CRONOS_TEST_CLIPBOARD:?}"
WLCOPY

chmod +x "$TEMP_ROOT/bin/hyprshot" "$TEMP_ROOT/bin/wl-copy"

HOME="$TEMP_ROOT/home" \
XDG_PICTURES_DIR="$TEMP_ROOT/pictures" \
CRONOS_TEST_CLIPBOARD="$TEMP_ROOT/clipboard.png" \
PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/output.log"

mapfile -t screenshots < <(find "$TEMP_ROOT/pictures/Screenshots" -maxdepth 1 -type f -name 'cronos-*.png' -print)
[[ "${#screenshots[@]}" -eq 1 ]] || fail "expected exactly one screenshot file"
cmp -s "${screenshots[0]}" "$TEMP_ROOT/clipboard.png" || fail "clipboard bytes differ from saved PNG"
grep -q 'Screenshot saved and copied to clipboard' "$TEMP_ROOT/output.log" ||
  fail "success message was not printed"
[[ "$(wc -l < "$TEMP_ROOT/output.log")" -eq 2 ]] ||
  fail "success message must print the saved path on its own line"
[[ "$(sed -n '2p' "$TEMP_ROOT/output.log")" == "${screenshots[0]}" ]] ||
  fail "success message did not report the exact saved screenshot path"

pass "Hyprshot uses region mode"
pass "the PNG is saved under Pictures/Screenshots"
pass "the exact same PNG bytes are copied to the Wayland clipboard"

# A dangling symlink at the next timestamped destination must never be
# followed by tee; a collision selects a new filename atomically.
stamp="20000101-000000"
broken_target="$TEMP_ROOT/not-created-outside.png"
: > "$TEMP_ROOT/pictures/Screenshots/cronos-$stamp.png"
ln -s "$broken_target" "$TEMP_ROOT/pictures/Screenshots/cronos-$stamp-1.png"
CRONOS_SCREENSHOT_TIMESTAMP="$stamp" \
HOME="$TEMP_ROOT/home" \
XDG_PICTURES_DIR="$TEMP_ROOT/pictures" \
CRONOS_TEST_CLIPBOARD="$TEMP_ROOT/clipboard-second.png" \
PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/second-output.log"
[[ ! -e "$broken_target" ]] || fail "screenshot capture followed a dangling destination symlink"
[[ -L "$TEMP_ROOT/pictures/Screenshots/cronos-$stamp-1.png" ]] || fail "dangling destination symlink was replaced"
[[ -s "$TEMP_ROOT/pictures/Screenshots/cronos-$stamp-2.png" ]] || fail "collision did not select a fresh screenshot filename"
pass "screenshot filename collisions and dangling symlinks are handled without following paths"
printf '\nScreenshot workflow tests passed.\n'
