#!/usr/bin/env bash
# Cronos first-login display configuration; marker protects subsequent GUI changes.
set -Eeuo pipefail
umask 077

fail() { printf 'cronos display setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos display setup: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as the desktop user, not root."
[[ -v WAYLAND_DISPLAY && -n "$WAYLAND_DISPLAY" && -v HYPRLAND_INSTANCE_SIGNATURE && -n "$HYPRLAND_INSTANCE_SIGNATURE" ]] ||
  fail "a live Hyprland session is required."
for command_name in hyprctl python3 realpath stat install mkdir chmod; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done

HOME_REAL="$(realpath -e -- "$HOME")"
[[ "$(stat -c %u -- "$HOME_REAL")" == "$(id -u)" ]] || fail "HOME is not owned by the current user."
STATE_BASE="$HOME_REAL/.local/state"
if [[ -v XDG_STATE_HOME && -n "$XDG_STATE_HOME" ]]; then STATE_BASE="$XDG_STATE_HOME"; fi
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME." ;; esac
STATE_ROOT="$STATE_REAL/cronos"
[[ ! -L "$STATE_ROOT" ]] || fail "Cronos state directory is a symlink; it was preserved."
mkdir -p -- "$STATE_ROOT"
chmod 700 -- "$STATE_ROOT"
MARKER="$STATE_ROOT/display-configured.done"
[[ ! -L "$MARKER" ]] || fail "display completion marker is a symlink; it was preserved."
if [[ -e "$MARKER" ]]; then
  [[ -f "$MARKER" && "$(stat -c %u -- "$MARKER")" == "$(id -u)" ]] ||
    fail "display completion marker is not a user-owned regular file; it was preserved."
  say "the one-time display profile was already applied; later DMS GUI changes are left untouched."
  exit 0
fi

monitor_json="$(hyprctl -j monitors 2>&1)" || fail "could not read Hyprland monitor capabilities: $monitor_json"
plan="$(python3 - "$monitor_json" <<'PY'
import json
import re
import sys

try:
    monitors = json.loads(sys.argv[1])
except json.JSONDecodeError as exc:
    raise SystemExit(f"Hyprland returned invalid monitor JSON: {exc}")
if not isinstance(monitors, list) or not monitors:
    raise SystemExit("Hyprland reported no active monitors.")

for monitor in monitors:
    if not isinstance(monitor, dict):
        raise SystemExit("Hyprland returned an invalid monitor record.")
    name = monitor.get("name")
    if not isinstance(name, str) or not re.fullmatch(r"[A-Za-z0-9_.:-]+", name):
        raise SystemExit("Hyprland returned an unsafe monitor name.")
    modes = monitor.get("availableModes")
    candidates = []
    if isinstance(modes, list):
        for mode in modes:
            if not isinstance(mode, str):
                continue
            match = re.fullmatch(r"(\d+)x(\d+)@([0-9]+(?:\.[0-9]+)?)(?:Hz)?", mode)
            if not match:
                continue
            width, height = int(match.group(1)), int(match.group(2))
            refresh = float(match.group(3))
            if width > 0 and height > 0 and 1.0 <= refresh <= 1000.0:
                candidates.append((width * height, refresh, width, height, mode))
    if not candidates:
        raise SystemExit(f"No valid modes were reported for {name}.")
    _, refresh, width, height, _selected = max(candidates)
    print(f"{name}\t{width}x{height}@{refresh}")
PY
)" || fail "could not choose a safe display mode: $plan"

count=0
while IFS=$'\t' read -r output mode; do
  [[ -n "$output" && -n "$mode" ]] || continue
  # Hyprland 0.55+ uses the Lua configuration parser; the legacy
  # keyword monitor IPC is rejected by non-legacy parsers. Names and modes
  # were validated before interpolation into this fixed Lua expression.
  expression="hl.monitor({ output = \"$output\", mode = \"$mode\", position = \"auto\", scale = 1.25 })"
  result="$(hyprctl eval "$expression" 2>&1)" ||
    fail "Hyprland rejected $output mode $mode through Lua monitor IPC: $result"
  say "$output -> $mode (scale 1.25)"
  count=$((count + 1))
done <<< "$plan"
(( count > 0 )) || fail "no monitor modes were applied."

python3 - "$plan" <<'PY'
import json
import subprocess
import sys
import time

expected = {}
for line in sys.argv[1].splitlines():
    name, mode = line.split("\t", 1)
    resolution, refresh = mode.split("@", 1)
    width, height = (int(v) for v in resolution.split("x", 1))
    expected[name] = (width, height, float(refresh.removesuffix("Hz")))

# Hyprland applies a mode asynchronously: the IPC call can return before
# the DRM/Wayland output has finished its modeset. Poll briefly instead of
# treating that normal transition as a failed installation.
deadline = time.monotonic() + 12.0
last_actual = None
last_error = None
while time.monotonic() < deadline:
    result = subprocess.run(
        ["hyprctl", "-j", "monitors"],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode == 0:
        try:
            actual = json.loads(result.stdout)
            if isinstance(actual, list):
                last_actual = actual
                found = {m.get("name"): m for m in actual if isinstance(m, dict)}
                mismatches = []
                for name, (width, height, refresh) in expected.items():
                    monitor = found.get(name)
                    if monitor is None:
                        mismatches.append(f"{name}: monitor not present")
                        continue
                    current = (
                        int(monitor.get("width", 0)),
                        int(monitor.get("height", 0)),
                        float(monitor.get("refreshRate", 0)),
                    )
                    if current[0] != width or current[1] != height or abs(current[2] - refresh) > 1.0:
                        mismatches.append(
                            f"{name}: current {current[0]}x{current[1]}@{current[2]:.3f}Hz; "
                            f"expected {width}x{height}@{refresh:.3f}Hz"
                        )
                if not mismatches:
                    print("Verified all selected monitor modes after the compositor modeset.")
                    raise SystemExit(0)
                last_error = "; ".join(mismatches)
        except (json.JSONDecodeError, TypeError, ValueError) as exc:
            last_error = f"invalid monitor verification response: {exc}"
    else:
        last_error = result.stderr.strip() or f"hyprctl exited {result.returncode}"
    time.sleep(0.25)

raise SystemExit(
    "Timed out waiting for Hyprland to apply the selected display mode. "
    + (last_error or "No monitor status was available.")
)
PY

temporary="$(mktemp "$STATE_ROOT/.display-configured.XXXXXXXX")" ||
  fail "could not stage display completion marker."
printf 'mode=highest-resolution-then-refresh\nscale=1.25\n' > "$temporary"
chmod 600 -- "$temporary"
ln -- "$temporary" "$MARKER" || { rm -f -- "$temporary"; fail "could not record the verified display profile."; }
rm -f -- "$temporary"
say "verified first-session display profile applied. Later DMS display settings will be respected."
