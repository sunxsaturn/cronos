#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-dms-session.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-dms-setup-test.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'TEST FAILURE: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/bin" "$TEMP_ROOT/home"

cat > "$TEMP_ROOT/bin/Hyprland" <<'HYPRLAND'
#!/usr/bin/env bash
[[ "${1:-}" == --version ]] || exit 91
printf 'Hyprland %s\n' "${CRONOS_TEST_HYPRLAND_VERSION:-0.57.2}"
HYPRLAND

cat > "$TEMP_ROOT/bin/dms" <<'DMS'
#!/usr/bin/env bash
printf 'dms %s\n' "$*" >> "${CRONOS_TEST_LOG:?}"
DMS

cat > "$TEMP_ROOT/bin/systemctl" <<'SYSTEMCTL'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "${CRONOS_TEST_LOG:?}"
SYSTEMCTL

chmod +x "$TEMP_ROOT/bin/Hyprland" "$TEMP_ROOT/bin/dms" "$TEMP_ROOT/bin/systemctl"

HOME="$TEMP_ROOT/home" \
CRONOS_TEST_LOG="$TEMP_ROOT/commands.log" \
PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/output.log"

grep -qx 'dms setup' "$TEMP_ROOT/commands.log" ||
  fail "DMS setup was not invoked"
grep -qx 'dms systemd enable --compositor hyprland' "$TEMP_ROOT/commands.log" ||
  fail "DMS was not linked to the Hyprland session target"
grep -qx 'systemctl --user daemon-reload' "$TEMP_ROOT/commands.log" ||
  fail "user systemd was not reloaded"
pass "DMS setup, compositor-session integration and user unit reload run in order"
[[ -f "$TEMP_ROOT/home/.local/state/cronos/dms-safety-defaults.pending" ]] ||
  fail "fresh DMS configuration did not queue first-run safety defaults"
pass "fresh DMS configuration queues the one-time power/screen safety policy"

EXISTING_HOME="$TEMP_ROOT/existing-home"
mkdir -p "$EXISTING_HOME/.config/dms" "$EXISTING_HOME/.local/state"
printf '{"userSetting":true}\n' > "$EXISTING_HOME/.config/dms/settings.json"
HOME="$EXISTING_HOME" \
  XDG_CONFIG_HOME="$EXISTING_HOME/.config" \
  XDG_STATE_HOME="$EXISTING_HOME/.local/state" \
  CRONOS_TEST_LOG="$TEMP_ROOT/existing-commands.log" \
  PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/existing-output.log"
[[ ! -e "$EXISTING_HOME/.local/state/cronos/dms-safety-defaults.pending" ]] ||
  fail "existing DMS settings were not preserved"
grep -q '"userSetting":true' "$EXISTING_HOME/.config/dms/settings.json" ||
  fail "existing DMS settings were changed"
pass "existing DMS profiles are preserved without first-run defaults"

: > "$TEMP_ROOT/old-version.log"
if HOME="$TEMP_ROOT/home" \
  CRONOS_TEST_LOG="$TEMP_ROOT/old-version.log" \
  CRONOS_TEST_HYPRLAND_VERSION="0.56.1" \
  PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/old-version-output.log" 2>&1; then
  fail "unsupported Hyprland version was accepted"
fi
[[ ! -s "$TEMP_ROOT/old-version.log" ]] ||
  fail "commands ran after unsupported Hyprland version was detected"
pass "Hyprland versions older than 0.57 are rejected before changes"

printf '\nDMS session setup tests passed.\n'
