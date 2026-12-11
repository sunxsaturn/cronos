#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-display.sh"
TMP="$(mktemp -d "/tmp/cronos-display-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail(){ printf 'Display setup test: FAIL: %s\n' "$*" >&2; exit 1; }
pass(){ printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged desktop user"
BIN="$TMP/bin"
HOME_DIR="$TMP/home"
JSON="$TMP/monitors.json"
LOG="$TMP/hyprctl.log"
mkdir -p "$BIN" "$HOME_DIR"
cat > "$JSON" <<'JSON'
[{
  "name":"DP-1",
  "width":2560,
  "height":1440,
  "refreshRate":59.951,
  "availableModes":[
    "2560x1440@59.95Hz",
    "2560x1440@155.00Hz",
    "2560x1440@143.91Hz",
    "1920x1080@120.00Hz"
  ]
}]
JSON
cat > "$BIN/hyprctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$MOCK_HYPRCTL_LOG"
if [[ "$1" == "-j" && "$2" == "monitors" ]]; then
  cat "$MOCK_MONITORS"
  exit 0
fi
if [[ "$1" == "eval" ]]; then
  python3 - "$MOCK_MONITORS" "$2" <<'PY'
import json
import re
import sys
path, expression = sys.argv[1:3]
match = re.fullmatch(
    r'hl\.monitor\(\{ output = "([A-Za-z0-9_.:-]+)", mode = "(\d+x\d+@[0-9.]+)", position = "auto", scale = 1\.25 \}\)',
    expression,
)
if not match:
    raise SystemExit("invalid Lua monitor expression passed to hyprctl eval")
name, mode = match.groups()
mode_match = re.fullmatch(r"(\d+)x(\d+)@([0-9.]+)", mode)
if not mode_match:
    raise SystemExit("invalid mode passed to Lua monitor API")
with open(path, encoding="utf-8") as stream:
    data = json.load(stream)
for monitor in data:
    if monitor["name"] == name:
        monitor["width"] = int(mode_match.group(1))
        monitor["height"] = int(mode_match.group(2))
        monitor["refreshRate"] = float(mode_match.group(3))
with open(path, "w", encoding="utf-8") as stream:
    json.dump(data, stream)
PY
  printf 'ok\n'
  exit 0
fi
exit 2
MOCK
chmod +x "$BIN/hyprctl"

run_display() {
  env HOME="$HOME_DIR" \
    XDG_STATE_HOME="$HOME_DIR/.local/state" \
    WAYLAND_DISPLAY=wayland-test \
    HYPRLAND_INSTANCE_SIGNATURE=cronos-test \
    MOCK_MONITORS="$JSON" \
    MOCK_HYPRCTL_LOG="$LOG" \
    PATH="$BIN:/usr/bin:/bin" \
    bash "$SCRIPT"
}
run_display > "$TMP/first.log"
grep -Fq 'eval hl.monitor({ output = "DP-1", mode = "2560x1440@155.0", position = "auto", scale = 1.25 })' "$LOG" ||
  fail "the highest refresh rate was not applied through Hyprland's Lua monitor API"
if grep -Fq 'keyword monitor' "$LOG"; then
  fail "the legacy monitor keyword path was used with the Lua configuration parser"
fi
grep -Fq 'DP-1 -> 2560x1440@155.0' "$TMP/first.log" ||
  fail "the applied 155 Hz display mode was not reported"
[[ -f "$HOME_DIR/.local/state/cronos/display-configured.done" ]] ||
  fail "a verified display marker was not created"
grep -Fq 'verified first-session display profile applied' "$TMP/first.log" ||
  fail "the first display profile was not verified"
pass "the monitor is configured to 2560x1440 at its highest available refresh rate"

calls_before="$(wc -l < "$LOG")"
run_display > "$TMP/repeat.log"
calls_after="$(wc -l < "$LOG")"
[[ "$calls_before" == "$calls_after" ]] ||
  fail "repeat login overrode a later user display preference"
grep -Fq 'already applied; later DMS GUI changes are left untouched' "$TMP/repeat.log" ||
  fail "the one-time display marker was not respected"
pass "repeat login preserves later DMS GUI display choices"
printf '\nDisplay setup tests: PASS\n'
