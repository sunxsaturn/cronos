#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/cronos-acceptance-test.XXXXXXXX)"
trap 'rm -rf -- "$TMP"' EXIT
BIN="$TMP/bin"
HOME_DIR="$TMP/home"
mkdir -p "$BIN" "$HOME_DIR/.config/hypr"
cat > "$HOME_DIR/.config/hypr/hyprland.lua" <<'LUA'
-- DMS_STARTUP_BEGIN
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
end)
-- DMS_STARTUP_END
require("dms.input")
require("dms.windowrules")
LUA
fail(){ printf 'Cronos acceptance test: FAIL: %s\n' "$*" >&2; exit 1; }
pass(){ printf 'PASS: %s\n' "$*"; }
cat > "$BIN/hyprctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  configerrors)
    if [[ "$MOCK_HYPR_ERRORS" == 1 ]]; then printf 'Config parse error in test fixture\n'; else printf 'No config errors found.\n'; fi
    ;;
  "getoption input:follow_mouse") printf 'int: 1\nset: true\n' ;;
  "getoption input:kb_layout") printf 'str: us\\nset: true\\n' ;;
  "getoption input:kb_variant") printf 'str: intl\\nset: true\\n' ;;
  "-j monitors") printf '[{"name":"TEST-0","width":2560,"height":1440,"refreshRate":155}]\n' ;;
  binds) printf '%s\n' XF86AudioPrev XF86AudioPlay XF86AudioNext XF86AudioMute XF86AudioLowerVolume XF86AudioRaiseVolume PRINT ;;
  *) exit 90 ;;
esac
MOCK
cat > "$BIN/dms" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  "ipc call settings tabs") printf '[]\n' ;;
  "ipc call settings get acMonitorTimeout"|"ipc call settings get acLockTimeout"|"ipc call settings get acSuspendTimeout"|"ipc call settings get acPostLockMonitorTimeout"|"ipc call settings get batteryMonitorTimeout"|"ipc call settings get batteryLockTimeout"|"ipc call settings get batterySuspendTimeout"|"ipc call settings get batteryPostLockMonitorTimeout") printf '0\n' ;;
  "ipc call settings get updaterAllowAUR"|"ipc call settings get updaterIncludeFlatpak"|"ipc call settings get fadeToDpmsEnabled"|"ipc call settings get lockBeforeSuspend") printf 'false\n' ;;
  *) exit 91 ;;
esac
MOCK
cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  "--user is-active --quiet dms.service"|"--user is-active --quiet pipewire.service"|"--user is-active --quiet wireplumber.service") exit 0 ;;
  "--user show-environment")
    printf 'WAYLAND_DISPLAY=%s\n' "${WAYLAND_DISPLAY:-}"
    printf 'HYPRLAND_INSTANCE_SIGNATURE=%s\n' "${HYPRLAND_INSTANCE_SIGNATURE:-}"
    ;;
  "--user show cronos-dms-safety-defaults.service --property=Result --value"|"--user show cronos-display-setup.service --property=Result --value"|"--user show cronos-thunar-setup.service --property=Result --value") printf 'success\n' ;;
  *) exit 92 ;;
esac
MOCK
cat > "$BIN/powerprofilesctl" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  list) printf '  balanced:\n  performance:\n' ;;
  get) printf 'performance\n' ;;
  *) exit 2 ;;
esac
MOCK
cat > "$BIN/pgrep" <<'MOCK'
#!/usr/bin/env bash
exit 1
MOCK
cat > "$BIN/wpctl" <<'MOCK'
#!/usr/bin/env bash
printf 'PipeWire mock status\n'
MOCK
cat > "$BIN/xfconf-query" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$*" in
  *"/last-view"*)
    count=0
    [[ -f "$MOCK_XFCONF_COUNTER" ]] && count="$(<"$MOCK_XFCONF_COUNTER")"
    if (( count < 2 )); then
      printf '%s\\n' "$((count + 1))" > "$MOCK_XFCONF_COUNTER"
      exit 93
    fi
    printf 'ThunarDetailsView\n'
    ;;
  *"/automount-drives/enabled"*) printf 'true\n' ;;
  *) exit 93 ;;
esac
MOCK
chmod +x "$BIN/"*
export HOME="$HOME_DIR"
export XDG_STATE_HOME="$HOME_DIR/.local/state"
export PATH="$BIN:$PATH"
export WAYLAND_DISPLAY=wayland-test
export HYPRLAND_INSTANCE_SIGNATURE=test-instance
export MOCK_HYPR_ERRORS=0
export MOCK_XFCONF_COUNTER="$TMP/xfconf-counter"
cat > "$BIN/sleep" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
chmod +x "$BIN/sleep"
bash "$ROOT/scripts/accept-cronos.sh" --session > "$TMP/pass.log" 2>&1 ||
  { cat "$TMP/pass.log" >&2; fail "a valid mocked graphical session was rejected"; }
grep -Fq 'automatic first-login graphical acceptance passed' "$TMP/pass.log" ||
  fail "successful session acceptance was not reported"
[[ -f "$HOME_DIR/.local/state/cronos/installer/completed/complete.done" ]] ||
  fail "successful graphical acceptance did not write the completion marker"
[[ -f "$HOME_DIR/.local/state/cronos/acceptance/session.json" ]] ||
  fail "successful graphical acceptance did not write its report"
pass "healthy graphical session passes and marks Cronos complete"
rm -rf "$HOME_DIR/.local/state/cronos"
export MOCK_HYPR_ERRORS=1
if bash "$ROOT/scripts/accept-cronos.sh" --session > "$TMP/fail.log" 2>&1; then fail "Hyprland parse errors were accepted"; fi
grep -Fq 'Hyprland reported configuration errors' "$TMP/fail.log" ||
  fail "the Hyprland configuration failure was not explained"
[[ ! -e "$HOME_DIR/.local/state/cronos/installer/completed/complete.done" ]] ||
  fail "a failed graphical acceptance incorrectly marked Cronos complete"
pass "graphical failures remain visible and never mark the installation complete"

# A directory or symlink at the completion marker path must not be mistaken
# for a successful final acceptance marker.
mkdir -p "$HOME_DIR/.local/state/cronos/installer/completed/complete.done"
export MOCK_HYPR_ERRORS=0
if bash "$ROOT/scripts/accept-cronos.sh" --session > "$TMP/marker-type.log" 2>&1; then
  fail "a directory was accepted as the completion marker"
fi
grep -Fq 'completion marker exists but is not a regular file' "$TMP/marker-type.log" ||
  fail "an invalid completion marker was not rejected"
[[ ! -f "$HOME_DIR/.local/state/cronos/acceptance/session.json" ]] ||
  fail "an invalid marker still produced a success report"
pass "invalid completion marker types are rejected without a false success report"

# The system acceptance stage runs as the desktop user, so nftables state
# must be inspected using the administrator path rather than unprivileged nft.
grep -Fq 'HYPRLAND_SESSION_ENTRY="/usr/share/wayland-sessions/hyprland.desktop"' "$ROOT/scripts/accept-cronos.sh" ||
  fail "system acceptance does not verify the Hyprland Wayland session entry used by SDDM"
grep -Fq 'sudo /usr/bin/nft list table inet cronos_filter' "$ROOT/scripts/accept-cronos.sh" ||
  fail "system acceptance tries to inspect nftables without administrator privileges"
pass "system acceptance checks the Cronos nftables table through sudo"

# fstab verification resolves real device UUIDs and checks target paths. Run it
# with administrator access and retain its diagnostics rather than hiding errors.
grep -Fq 'sudo /usr/bin/findmnt --verify --verbose --tab-file /etc/fstab' "$ROOT/scripts/accept-cronos.sh" ||
  fail "system acceptance does not verify fstab with administrator privileges and verbose diagnostics"
grep -Fq 'fstab validation failed: ${fstab_report:-findmnt returned a failure without diagnostics.}' "$ROOT/scripts/accept-cronos.sh" ||
  fail "system acceptance discards the findmnt failure diagnostic"
pass "system acceptance verifies fstab as root and preserves failure diagnostics"

if grep -Eiq 'xfconf-query.*--get(-type)?' "$ROOT/scripts/accept-cronos.sh" "$ROOT/scripts/configure-thunar.sh"; then
  fail "Thunar and graphical acceptance use unsupported xfconf-query read options"
fi
pass "Thunar and graphical acceptance use the supported xfconf-query property-read syntax"

printf '\nCronos automatic acceptance tests: PASS\n'
