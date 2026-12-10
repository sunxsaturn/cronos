#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/generate-papirus-overlay.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-papirus-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'Papirus overlay test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

HOME_DIR="$TMP/home"
DATA="$HOME_DIR/.local/share"
STATE="$HOME_DIR/.local/state"
ICON="$DATA/icons/Cronos-Papirus-Dark"
PALETTE="$STATE/cronos/matugen-icon-palette.json"
CURSOR_LOG="$TMP/cursor-generator.log"
mkdir -p "$HOME_DIR" "$STATE/cronos" "$HOME_DIR/.local/libexec/cronos"
cat > "$HOME_DIR/.local/libexec/cronos/generate-cronos-cursor.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$CRONOS_CURSOR_TEST_LOG"
STUB
chmod 0755 "$HOME_DIR/.local/libexec/cronos/generate-cronos-cursor.sh"

run_generator() {
  HOME="$HOME_DIR" \
  XDG_DATA_HOME="$DATA" \
  XDG_STATE_HOME="$STATE" \
  CRONOS_CURSOR_TEST_LOG="$CURSOR_LOG" \
  bash "$SCRIPT" "$@"
}

run_generator --fallback > "$TMP/fallback.log" || fail "fallback overlay generation failed"
[[ -f "$ICON/.cronos-managed" ]] || fail "managed overlay marker is missing"
grep -Fqx 'cronos-papirus-overlay-v1' "$ICON/.cronos-managed" || fail "managed overlay marker is invalid"
grep -Fq 'Inherits=Papirus-Dark,hicolor' "$ICON/index.theme" || fail "overlay does not inherit the official Papirus-Dark theme"
[[ -s "$ICON/places/scalable/folder.svg" && -s "$ICON/places/scalable/folder-open.svg" ]] || fail "generic folder icons were not generated"
[[ "$(find "$ICON" -type f | wc -l)" -eq 4 ]] || fail "the first-run overlay contains unexpected extra icon files"
python3 - "$ICON/places/scalable/folder.svg" <<'PY'
import colorsys, re, sys
svg = open(sys.argv[1], encoding="utf-8").read()
match = re.search(r'<path[^>]+fill="#([0-9A-Fa-f]{6})"', svg)
assert match
rgb = tuple(int(match.group(1)[i:i+2], 16)/255 for i in (0,2,4))
hue = colorsys.rgb_to_hsv(*rgb)[0] * 360
assert 190 <= hue <= 255, f"first-run fallback is not blue: {hue}"
PY
grep -Fqx -- "--fallback" "$CURSOR_LOG" || fail "first-run fallback did not invoke the cursor generator"
pass "first-run overlay inherits Papirus-Dark and creates only generic folder overrides"

# A yellow/orange/brown source must be mapped into the approved hue families.
python3 - "$PALETTE" <<'PY'
import json, sys, os
os.makedirs(os.path.dirname(sys.argv[1]), exist_ok=True)
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"primary": "#F4D347"}, stream)
PY
run_generator "$PALETTE" > "$TMP/yellow-source.log" || fail "restricted-hue palette generation failed"
grep -Fq 'Generated wallpaper accent' "$TMP/yellow-source.log" || fail "dynamic accent generation did not report its color"
python3 - "$ICON/places/scalable/folder.svg" <<'PY'
import colorsys, re, sys
with open(sys.argv[1], encoding="utf-8") as stream:
    svg = stream.read()
match = re.search(r'<path[^>]+fill="#([0-9A-Fa-f]{6})"', svg)
assert match, "folder SVG has no accent fill"
hex_color = match.group(1)
rgb = tuple(int(hex_color[i:i+2], 16)/255 for i in (0,2,4))
hue, saturation, value = colorsys.rgb_to_hsv(*rgb)
degrees = hue * 360
approved = any(a <= degrees <= b for a,b in ((0,8),(100,150),(200,255),(270,325),(352,360)))
assert approved, f"unapproved hue {degrees}"
assert not (10 < degrees < 90), "yellow/orange hue was not excluded"
assert not (330 < degrees < 345), "unapproved orange-red hue was not excluded"
PY
grep -Fqx -- "$PALETTE" "$CURSOR_LOG" || fail "Matugen refresh did not pass its palette to the cursor generator"
pass "yellow wallpaper accents are constrained to the approved red/green/blue/purple palette"

# Neutral wallpaper palettes do not produce muddy colors.
python3 - "$PALETTE" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"primary": "#808080"}, stream)
PY
run_generator "$PALETTE" > "$TMP/neutral.log" || fail "neutral palette generation failed"
grep -Fq 'Generated wallpaper accent #5883D6' "$TMP/neutral.log" || {
  # A neutral source must still produce a blue accent; accept its deterministic
  # safe-blue output if the conversion constant is changed deliberately.
  python3 - "$ICON/places/scalable/folder.svg" <<'PY'
import colorsys,re,sys
svg=open(sys.argv[1],encoding="utf-8").read()
m=re.search(r'<path[^>]+fill="#([0-9A-Fa-f]{6})"',svg)
assert m
rgb=tuple(int(m.group(1)[i:i+2],16)/255 for i in (0,2,4))
h=colorsys.rgb_to_hsv(*rgb)[0]*360
assert 190 <= h <= 255, f"neutral fallback is not blue: {h}"
PY
}
pass "neutral wallpaper colors use a readable blue fallback"

# A user-added icon is preserved by subsequent palette refreshes.
printf 'user-owned icon\n' > "$ICON/custom-user-icon.svg"
python3 - "$PALETTE" <<'PY'
import json, sys
with open(sys.argv[1], "w", encoding="utf-8") as stream:
    json.dump({"primary": "#A34BCC"}, stream)
PY
run_generator "$PALETTE" > "$TMP/purple.log" || fail "purple palette refresh failed"
grep -Fq 'user-owned icon' "$ICON/custom-user-icon.svg" || fail "user-added icon was lost during refresh"
pass "palette refresh preserves unrelated user-added overlay files"

# Palette files outside Cronos state are not read.
OUTSIDE="$TMP/outside.json"
printf '{"primary":"#FF0000"}\n' > "$OUTSIDE"
before="$(sha256sum "$ICON/places/scalable/folder.svg" | awk '{print $1}')"
if run_generator "$OUTSIDE" > "$TMP/outside.log" 2>&1; then
  fail "an external palette file was accepted"
fi
after="$(sha256sum "$ICON/places/scalable/folder.svg" | awk '{print $1}')"
[[ "$before" == "$after" ]] || fail "rejected external palette changed the installed folder icon"
pass "palette JSON must be contained within Cronos state"

# Existing unmanaged themes and symlinked managed files are preserved.
UNMANAGED_HOME="$TMP/unmanaged-home"
mkdir -p "$UNMANAGED_HOME/.local/share/icons/Cronos-Papirus-Dark"
printf 'owner theme\n' > "$UNMANAGED_HOME/.local/share/icons/Cronos-Papirus-Dark/index.theme"
if HOME="$UNMANAGED_HOME" \
   XDG_DATA_HOME="$UNMANAGED_HOME/.local/share" \
   XDG_STATE_HOME="$UNMANAGED_HOME/.local/state" \
   bash "$SCRIPT" --fallback > "$TMP/unmanaged.log" 2>&1; then
  fail "an unmanaged icon theme directory was accepted"
fi
grep -Fq 'not marked as Cronos-managed' "$TMP/unmanaged.log" || fail "unmanaged theme refusal was not reported"
grep -Fq 'owner theme' "$UNMANAGED_HOME/.local/share/icons/Cronos-Papirus-Dark/index.theme" || fail "unmanaged theme was modified"
pass "existing unmanaged icon themes are never overwritten"

LINK_HOME="$TMP/link-home"
mkdir -p "$LINK_HOME/.local/share/icons/Cronos-Papirus-Dark/places/scalable" "$LINK_HOME/.local/state/cronos"
printf 'cronos-papirus-overlay-v1\n' > "$LINK_HOME/.local/share/icons/Cronos-Papirus-Dark/.cronos-managed"
printf '[Icon Theme]\nInherits=Papirus-Dark\n' > "$LINK_HOME/.local/share/icons/Cronos-Papirus-Dark/index.theme"
printf 'user-controlled file\n' > "$TMP/user-icon.svg"
ln -s "$TMP/user-icon.svg" "$LINK_HOME/.local/share/icons/Cronos-Papirus-Dark/places/scalable/folder.svg"
mkdir -p "$LINK_HOME/.local/state/cronos"
cp "$PALETTE" "$LINK_HOME/.local/state/cronos/palette.json"
if HOME="$LINK_HOME" \
   XDG_DATA_HOME="$LINK_HOME/.local/share" \
   XDG_STATE_HOME="$LINK_HOME/.local/state" \
   bash "$SCRIPT" "$LINK_HOME/.local/state/cronos/palette.json" > "$TMP/link.log" 2>&1; then
  fail "symlinked generated icon was accepted"
fi
[[ -L "$LINK_HOME/.local/share/icons/Cronos-Papirus-Dark/places/scalable/folder.svg" ]] || fail "pre-existing icon symlink was removed"
grep -Fq 'user-controlled file' "$TMP/user-icon.svg" || fail "symlink target was modified"
pass "symlinked generated assets are rejected without following or replacing them"

printf '\nPapirus overlay tests: PASS\n'
