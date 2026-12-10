#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/generate-cronos-cursor.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-cursor-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Dynamic cursor test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
HOME_DIR="$TMP/home"
DATA="$HOME_DIR/.local/share"
STATE="$HOME_DIR/.local/state"
PALETTE="$STATE/cronos/matugen-icon-palette.json"
SDDM="$TMP/sddm-palette.json"
mkdir -p "$BIN" "$HOME_DIR" "$STATE/cronos"

# Use real Arch compiler tools when available; deterministic stubs keep the
# repository tests independent of optional packages on the CI host.
if ! command -v hyprcursor-util >/dev/null 2>&1; then
cat > "$BIN/hyprcursor-util" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
source_dir=""
output_dir=""
while (($#)); do
  case "$1" in --create) source_dir="$2"; shift 2 ;; --output) output_dir="$2"; shift 2 ;; *) shift ;; esac
done
mkdir -p "$output_dir/theme_Cronos-Dynamic-Cursor"
cp -a "$source_dir/manifest.hl" "$output_dir/theme_Cronos-Dynamic-Cursor/"
cp -a "$source_dir/hyprcursors" "$output_dir/theme_Cronos-Dynamic-Cursor/"
STUB
fi
if ! command -v rsvg-convert >/dev/null 2>&1; then
cat > "$BIN/rsvg-convert" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
output=""
while (($#)); do case "$1" in --output) output="$2"; shift 2 ;; *) shift ;; esac; done
printf 'mock-png\n' > "$output"
STUB
fi
if ! command -v xcursorgen >/dev/null 2>&1; then
cat > "$BIN/xcursorgen" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
output="${@: -1}"
printf 'mock-xcursor\n' > "$output"
STUB
fi
cat > "$BIN/hyprctl" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\\n' "$*" >> "${CRONOS_CURSOR_HYPRCTL_LOG:?}"
[[ "$*" == "setcursor Cronos-Dynamic-Cursor 24" ]]
STUB
chmod 0755 "$BIN/"* 2>/dev/null || true

run_generator() {
  env HOME="$HOME_DIR" XDG_DATA_HOME="$DATA" XDG_STATE_HOME="$STATE" CRONOS_CURSOR_TEST_MODE=1 CRONOS_CURSOR_TEST_PALETTE_PATH="$SDDM" WAYLAND_DISPLAY=wayland-cronos-test HYPRLAND_INSTANCE_SIGNATURE=cronos-test CRONOS_CURSOR_HYPRCTL_LOG="$TMP/hyprctl.log" PATH="$BIN:$PATH" bash "$SCRIPT" "$@"
}

run_generator --fallback > "$TMP/fallback.log" || fail "fallback cursor generation failed"
grep -Fqx 'setcursor Cronos-Dynamic-Cursor 24' "$TMP/hyprctl.log" || fail "active Hyprland cursor manager was not reloaded"
THEME="$DATA/icons/Cronos-Dynamic-Cursor"
[[ -f "$THEME/.cronos-managed" ]] || fail "managed cursor marker is missing"
grep -Fqx 'cronos-dynamic-cursor-v1' "$THEME/.cronos-managed" || fail "managed cursor marker is invalid"
[[ -s "$THEME/manifest.hl" && -d "$THEME/hyprcursors" ]] || fail "compiled Hyprcursor theme is incomplete"
[[ -s "$THEME/cursors/left_ptr" && -s "$THEME/cursors/xterm" ]] || fail "legacy XCursor pointer/text assets are missing"
[[ -s "$SDDM" ]] || fail "SDDM palette snapshot was not published"
python3 - "$SDDM" <<'PY'
import json,sys
with open(sys.argv[1],encoding="utf-8") as stream: palette=json.load(stream)
assert palette["accent"] == "#6487F5"
assert palette["accentText"] in ("#101521","#FFFFFF")
PY
pass "fallback creates native Hyprcursor, XCursor assets and a readable SDDM palette"

python3 - "$PALETTE" <<'PY'
import json,os,sys
os.makedirs(os.path.dirname(sys.argv[1]),exist_ok=True)
with open(sys.argv[1],"w",encoding="utf-8") as stream:
    json.dump({"primary":"#3C76D8","surface":"#111827","on_surface":"#E9EDF7","outline":"#64748B"},stream)
PY
printf 'user-owned cursor note\n' > "$THEME/custom-note.txt"
run_generator "$PALETTE" > "$TMP/dynamic.log" || fail "Matugen cursor update failed"
[[ "$(grep -Fc 'setcursor Cronos-Dynamic-Cursor 24' "$TMP/hyprctl.log")" -eq 2 ]] || fail "wallpaper regeneration did not reload the live cursor manager"
grep -Fq 'user-owned cursor note' "$THEME/custom-note.txt" || fail "user-added cursor theme file was lost"
python3 - "$SDDM" <<'PY'
import json,sys
with open(sys.argv[1],encoding="utf-8") as stream: palette=json.load(stream)
assert palette["accent"] == "#3C76D8", palette
PY
pass "wallpaper changes regenerate the accent and preserve unrelated user files"

OUTSIDE="$TMP/outside.json"
printf '{"primary":"#FF0000"}\n' > "$OUTSIDE"
before="$(sha256sum "$THEME/cursors/left_ptr" | awk '{print $1}')"
if run_generator "$OUTSIDE" > "$TMP/outside.log" 2>&1; then fail "external palette path was accepted"; fi
after="$(sha256sum "$THEME/cursors/left_ptr" | awk '{print $1}')"
[[ "$before" == "$after" ]] || fail "rejected external palette changed cursor assets"
pass "palette inputs outside Cronos state are rejected"

LINK_HOME="$TMP/link-home"
mkdir -p "$LINK_HOME/.local/share/icons" "$LINK_HOME/.local/state/cronos"
ln -s "$TMP/outside-cursor" "$LINK_HOME/.local/share/icons/Cronos-Dynamic-Cursor"
if env HOME="$LINK_HOME" XDG_DATA_HOME="$LINK_HOME/.local/share" XDG_STATE_HOME="$LINK_HOME/.local/state" CRONOS_CURSOR_TEST_MODE=1 CRONOS_CURSOR_TEST_PALETTE_PATH="$SDDM" PATH="$BIN:$PATH" bash "$SCRIPT" --fallback > "$TMP/link.log" 2>&1; then
  fail "symlinked cursor destination was accepted"
fi
[[ -L "$LINK_HOME/.local/share/icons/Cronos-Dynamic-Cursor" ]] || fail "rejected cursor symlink was removed"
pass "symlinked and unmanaged cursor destinations are preserved"

HARD_HOME="$TMP/hardlink-home"
mkdir -p "$HARD_HOME/.local/share/icons" "$HARD_HOME/.local/state/cronos"
HARD_THEME="$HARD_HOME/.local/share/icons/Cronos-Dynamic-Cursor"
cp -a "$THEME" "$HARD_THEME"
cp "$PALETTE" "$HARD_HOME/.local/state/cronos/matugen-icon-palette.json"
cp "$HARD_THEME/cursors/left_ptr" "$TMP/hardlink-target"
rm -f "$HARD_THEME/cursors/left_ptr"
ln "$TMP/hardlink-target" "$HARD_THEME/cursors/left_ptr"
before="$(sha256sum "$TMP/hardlink-target" | awk '{print $1}')"
if HOME="$HARD_HOME" XDG_DATA_HOME="$HARD_HOME/.local/share" XDG_STATE_HOME="$HARD_HOME/.local/state" \
   CRONOS_CURSOR_TEST_MODE=1 CRONOS_CURSOR_TEST_PALETTE_PATH="$SDDM" PATH="$BIN:$PATH" \
   bash "$SCRIPT" "$HARD_HOME/.local/state/cronos/matugen-icon-palette.json" > "$TMP/hardlink.log" 2>&1; then
  fail "hard-linked generated cursor asset was accepted"
fi
after="$(sha256sum "$TMP/hardlink-target" | awk '{print $1}')"
[[ "$before" == "$after" ]] || fail "rejected hard-linked cursor asset was modified"
[[ "$(stat -c %h "$TMP/hardlink-target")" -eq 2 ]] || fail "hard-linked cursor target was unexpectedly replaced"
pass "hard-linked cursor assets are rejected without modifying their external link target"

printf '\nDynamic cursor tests: PASS\n'
