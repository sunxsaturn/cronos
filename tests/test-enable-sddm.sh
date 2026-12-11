#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/enable-sddm.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-sddm-enable-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

fail() { printf 'SDDM enable test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

BIN="$TMP/bin"
TEST_UID="$(id -u)"
THEME="$TMP/theme"
CONFIG="$TMP/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$BIN" "$THEME" "$(dirname "$CONFIG")"

cat > "$THEME/Main.qml" <<'QML'
import QtQuick 2.15
Rectangle { color: "#080b13" }
QML
printf '[SddmGreeterTheme]\nMainScript=Main.qml\n' > "$THEME/metadata.desktop"
printf '[Theme]\nCurrent=cronos\n' > "$CONFIG"

cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
state="$MOCK_STATE_DIR"
action="$1"
if [[ "$action" == show ]]; then
  unit="$2"
  property="$3"
  file="$state/$unit"
  case "$property" in
    --property=LoadState) key=load ;;
    --property=UnitFileState) key=enabled ;;
    --property=ActiveState) key=active ;;
    *) exit 91 ;;
  esac
  if [[ -f "$file.$key" ]]; then
    cat "$file.$key"
  else
    case "$key" in
      load) printf 'not-found\n' ;;
      enabled) printf 'disabled\n' ;;
      active) printf 'inactive\n' ;;
    esac
  fi
  exit 0
fi
unit="${!#}"
file="$state/$unit"
case "$action" in
  get-default)
    cat "$MOCK_DEFAULT"
    ;;
  enable)
    printf '%s\n' "$*" >> "$MOCK_ACTIONS"
    [[ "$unit" == sddm.service ]] || exit 92
    printf 'enabled\n' > "$file.enabled"
    ;;
  disable)
    printf '%s\n' "$*" >> "$MOCK_ACTIONS"
    [[ "$unit" == sddm.service ]] || exit 93
    printf 'disabled\n' > "$file.enabled"
    ;;
  set-default)
    printf '%s\n' "$*" >> "$MOCK_ACTIONS"
    printf '%s\n' "$2" > "$MOCK_DEFAULT"
    rm -f -- "$MOCK_DEFAULT_TARGET_PATH"
    ln -s -- "/usr/lib/systemd/system/$2" "$MOCK_DEFAULT_TARGET_PATH"
    ;;
  start)
    printf '%s\n' "$*" >> "$MOCK_ACTIONS"
    [[ "$unit" == sddm.service ]] || exit 95
    [[ "${MOCK_FAIL_SDDM_START:-0}" != 1 ]] || exit 96
    printf 'active\n' > "$file.active"
    ;;
  *) exit 94 ;;
esac
MOCK
chmod +x "$BIN/systemctl"

cat > "$BIN/loginctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$1" in
  list-sessions)
    if [[ "${MOCK_GRAPHICAL_SESSION:-0}" == 1 ]]; then
      printf '7 %s cronos-user seat0 tty1\n' "$MOCK_SESSION_UID"
    fi
    ;;
  show-session)
    [[ "$2" == 7 ]] || exit 97
    case "$3" in
      --property=Type) printf 'wayland\n' ;;
      --property=Active) printf 'yes\n' ;;
      *) exit 98 ;;
    esac
    ;;
  *) exit 99 ;;
esac
MOCK
chmod +x "$BIN/loginctl"

make_state() {
  local name="$1"
  local dir="$TMP/$name"
  mkdir -p "$dir/state" "$dir/lock" "$dir/system"
  printf 'loaded\n' > "$dir/state/sddm.service.load"
  printf 'disabled\n' > "$dir/state/sddm.service.enabled"
  printf 'inactive\n' > "$dir/state/sddm.service.active"
  printf 'multi-user.target\n' > "$dir/default-target"
  ln -s /usr/lib/systemd/system/multi-user.target "$dir/system/default.target"
  printf '%s\n' "$dir"
}

run_enable() {
  local name="$1"
  shift
  local dir="$TMP/$name"
  local theme="${MOCK_THEME:-$THEME}"
  env \
    PATH="$BIN:$PATH" \
    MOCK_STATE_DIR="$dir/state" \
    MOCK_ACTIONS="$dir/actions.log" \
    MOCK_DEFAULT="$dir/default-target" \
    MOCK_DEFAULT_TARGET_PATH="$dir/system/default.target" \
    CRONOS_SDDM_ENABLE_TEST_MODE=1 \
    CRONOS_SDDM_ENABLE_SYSTEMCTL="$BIN/systemctl" \
    CRONOS_SDDM_ENABLE_LOGINCTL="$BIN/loginctl" \
    MOCK_SESSION_UID="$TEST_UID" \
    SUDO_UID="$TEST_UID" \
    CRONOS_SDDM_ENABLE_CONFIG="$CONFIG" \
    CRONOS_SDDM_ENABLE_THEME="$theme" \
    CRONOS_SDDM_ENABLE_DISPLAY_ALIAS="$dir/system/display-manager.service" \
    CRONOS_SDDM_ENABLE_LOCK="$dir/lock/enable.lock" \
    CRONOS_SDDM_ENABLE_DEFAULT_TARGET="$dir/system/default.target" \
    bash "$SCRIPT" "$@"
}

# Read-only preview reports the current default and creates no lock.
DRY="$(make_state dry-run)"
preview="$(run_enable dry-run --dry-run)" || fail "SDDM dry-run failed"
grep -Fq 'Current default target: multi-user.target' <<< "$preview" || fail "current target was not reported"
grep -Fq 'Target after setup: graphical.target' <<< "$preview" || fail "graphical target was not planned"
[[ ! -s "$DRY/actions.log" ]] || fail "dry-run changed systemd state"
[[ ! -e "$DRY/lock/enable.lock" ]] || fail "dry-run created the system lock"
pass "SDDM preview is read-only and preserves the current session"

if env -u CRONOS_SDDM_ENABLE_TEST_MODE bash "$SCRIPT" --apply --yes > "$TMP/unapproved-yes.log" 2>&1; then
  fail "--yes bypassed the explicit installer approval gate"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TMP/unapproved-yes.log" ||
  fail "unattended SDDM enable approval refusal was not reported"

# No SDDM theme or incorrect config means no display-manager changes.
NO_THEME="$TMP/no-theme"
mkdir -p "$NO_THEME/state" "$NO_THEME/lock" "$NO_THEME/system"
printf 'multi-user.target\n' > "$NO_THEME/default-target"
ln -s /usr/lib/systemd/system/multi-user.target "$NO_THEME/system/default.target"
if MOCK_THEME="$TMP/missing-theme" run_enable no-theme --dry-run > "$TMP/no-theme.log" 2>&1; then
  fail "missing SDDM theme was accepted"
fi
grep -Fq 'installed Cronos SDDM theme is missing' "$TMP/no-theme.log" || fail "missing theme refusal was not reported"
pass "SDDM is not enabled before the Cronos theme is installed"

# Existing display manager and custom system targets are preserved.
CONFLICT="$(make_state conflict)"
printf 'loaded\n' > "$CONFLICT/state/gdm.service.load"
printf 'enabled\n' > "$CONFLICT/state/gdm.service.enabled"
printf 'inactive\n' > "$CONFLICT/state/gdm.service.active"
if run_enable conflict --dry-run > "$TMP/conflict.log" 2>&1; then
  fail "enabled GDM was not detected"
fi
grep -Fq 'gdm.service is active or enabled' "$TMP/conflict.log" || fail "other display manager refusal was not reported"
[[ ! -s "$CONFLICT/actions.log" ]] || fail "display manager conflict changed systemd state"
pass "existing display managers are not replaced"

CUSTOM="$(make_state custom-target)"
printf 'custom.target\n' > "$CUSTOM/default-target"
if run_enable custom-target --dry-run > "$TMP/custom.log" 2>&1; then
  fail "a custom default target was accepted"
fi
grep -Fq 'not managed by Cronos' "$TMP/custom.log" || fail "custom target refusal was not reported"
pass "custom default systemd targets are preserved"

MASKED="$(make_state masked)"

printf 'masked\n' > "$MASKED/state/sddm.service.enabled"
if run_enable masked --dry-run > "$TMP/masked.log" 2>&1; then
  fail "masked SDDM service was accepted"
fi
grep -Fq 'sddm.service is masked' "$TMP/masked.log" || fail "masked SDDM refusal was not reported"
pass "masked SDDM units are preserved"

# Mutating paths execute only inside a rootless user namespace and use the
# mock systemd manager with all state beneath the private fixture directory.
if command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  run_namespace() {
    local name="$1"
    shift
    local dir="$TMP/$name"
    unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_STATE_DIR="$dir/state" \
      MOCK_ACTIONS="$dir/actions.log" \
      MOCK_DEFAULT="$dir/default-target" \
      MOCK_DEFAULT_TARGET_PATH="$dir/system/default.target" \
      CRONOS_SDDM_ENABLE_TEST_MODE=1 \
      CRONOS_SDDM_ENABLE_SYSTEMCTL="$BIN/systemctl" \
      CRONOS_SDDM_ENABLE_LOGINCTL="$BIN/loginctl" \
      MOCK_SESSION_UID="$TEST_UID" \
      SUDO_UID="$TEST_UID" \
      CRONOS_SDDM_ENABLE_CONFIG="$CONFIG" \
      CRONOS_SDDM_ENABLE_THEME="$THEME" \
      CRONOS_SDDM_ENABLE_DISPLAY_ALIAS="$dir/system/display-manager.service" \
      CRONOS_SDDM_ENABLE_LOCK="$dir/lock/enable.lock" \
      CRONOS_SDDM_ENABLE_DEFAULT_TARGET="$dir/system/default.target" \
      bash "$SCRIPT" "$@"
  }

  APPROVED="$(make_state namespace-success)"
  if ! run_namespace namespace-success --apply --yes > "$TMP/success.log"; then
    fail "approved SDDM enablement failed in isolated namespace"
  fi
  [[ "$(cat "$APPROVED/state/sddm.service.enabled")" == enabled ]] || fail "SDDM was not enabled"
  [[ "$(cat "$APPROVED/default-target")" == graphical.target ]] || fail "graphical.target was not selected"
  [[ "$(grep -Fxc 'enable sddm.service' "$APPROVED/actions.log")" -eq 1 ]] || fail "SDDM was not enabled exactly once"
  [[ "$(grep -Fxc 'set-default graphical.target' "$APPROVED/actions.log")" -eq 1 ]] || fail "graphical target was not selected exactly once"
  [[ "$(wc -l < "$APPROVED/actions.log")" -eq 2 ]] || fail "unexpected systemd actions: $(cat "$APPROVED/actions.log")"
  ! grep -Fxq 'start sddm.service' "$APPROVED/actions.log" || fail "SDDM greeter was started before reboot"
  [[ "$(cat "$APPROVED/state/sddm.service.active")" == inactive ]] || fail "SDDM was unexpectedly started in the installer session"
  grep -Fq 'Reboot the computer to enter Cronos' "$TMP/success.log" || fail "reboot instruction was not shown"
  pass "approved setup enables SDDM and graphical.target but leaves the TTY session untouched until reboot"

  # Repeat setup must not re-enable the unit or change the graphical target.
  before="$(sha256sum "$APPROVED/default-target" | awk '{print $1}')"
  if ! run_namespace namespace-success --apply --yes > "$TMP/repeat.log"; then
    fail "idempotent SDDM setup failed"
  fi
  [[ "$before" == "$(sha256sum "$APPROVED/default-target" | awk '{print $1}')" ]] || fail "repeat setup changed the default target"
  [[ "$(wc -l < "$APPROVED/actions.log")" -eq 2 ]] || fail "repeat setup performed additional systemd actions: $(cat "$APPROVED/actions.log")"
  pass "repeat SDDM setup is idempotent"

  # An already-running SDDM service must be preserved without restart.
  GRAPHICAL="$(make_state existing-graphical)"
  printf 'active\n' > "$GRAPHICAL/state/sddm.service.active"
  if ! unshare --user --map-root-user -- env \
      PATH="$BIN:$PATH" \
      MOCK_STATE_DIR="$GRAPHICAL/state" \
      MOCK_ACTIONS="$GRAPHICAL/actions.log" \
      MOCK_DEFAULT="$GRAPHICAL/default-target" \
      MOCK_DEFAULT_TARGET_PATH="$GRAPHICAL/system/default.target" \
      CRONOS_SDDM_ENABLE_TEST_MODE=1 \
      CRONOS_SDDM_ENABLE_SYSTEMCTL="$BIN/systemctl" \
      CRONOS_SDDM_ENABLE_LOGINCTL="$BIN/loginctl" \
      CRONOS_SDDM_ENABLE_CONFIG="$CONFIG" \
      CRONOS_SDDM_ENABLE_THEME="$THEME" \
      CRONOS_SDDM_ENABLE_DISPLAY_ALIAS="$GRAPHICAL/system/display-manager.service" \
      CRONOS_SDDM_ENABLE_LOCK="$GRAPHICAL/lock/enable.lock" \
      CRONOS_SDDM_ENABLE_DEFAULT_TARGET="$GRAPHICAL/system/default.target" \
      bash "$SCRIPT" --apply --yes > "$TMP/graphical.log"; then
    fail "setup failed with an existing graphical session"
  fi
  ! grep -Fxq 'start sddm.service' "$GRAPHICAL/actions.log" || fail "already-running SDDM was restarted"
  [[ "$(cat "$GRAPHICAL/state/sddm.service.active")" == active ]] || fail "an already-running SDDM service was interrupted"
  grep -Fq 'SDDM was already active; it was left untouched' "$TMP/graphical.log" || fail "active SDDM preservation was not reported"
  pass "an already-running SDDM service is preserved without restart"

  # If graphical target selection fails after enablement, the SDDM unit is
  # disabled again and the existing multi-user target is restored.
  FAILED="$(make_state namespace-failed)"
  # Inject a set-default failure through a command wrapper around systemctl.
  FAIL_BIN="$TMP/fail-bin"
  mkdir -p "$FAIL_BIN"
  cat > "$FAIL_BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "$1" == set-default && "$2" == graphical.target ]]; then
  exit 2
fi
exec "$REAL_SYSTEMCTL" "$@"
MOCK
  chmod +x "$FAIL_BIN/systemctl"
  if unshare --user --map-root-user -- env \
      PATH="$FAIL_BIN:$BIN:$PATH" \
      REAL_SYSTEMCTL="$BIN/systemctl" \
      MOCK_STATE_DIR="$FAILED/state" \
      MOCK_ACTIONS="$FAILED/actions.log" \
      MOCK_DEFAULT="$FAILED/default-target" \
      MOCK_DEFAULT_TARGET_PATH="$FAILED/system/default.target" \
      CRONOS_SDDM_ENABLE_TEST_MODE=1 \
      CRONOS_SDDM_ENABLE_SYSTEMCTL="$FAIL_BIN/systemctl" \
      CRONOS_SDDM_ENABLE_CONFIG="$CONFIG" \
      CRONOS_SDDM_ENABLE_THEME="$THEME" \
      CRONOS_SDDM_ENABLE_DISPLAY_ALIAS="$FAILED/system/display-manager.service" \
      CRONOS_SDDM_ENABLE_LOCK="$FAILED/lock/enable.lock" \
      CRONOS_SDDM_ENABLE_DEFAULT_TARGET="$FAILED/system/default.target" \
      bash "$SCRIPT" --apply --yes > "$TMP/fail.log" 2>&1; then
    fail "failed target selection unexpectedly succeeded"
  fi
  [[ "$(cat "$FAILED/state/sddm.service.enabled")" == disabled ]] || fail "SDDM enablement was not rolled back"
  [[ "$(cat "$FAILED/default-target")" == multi-user.target ]] || fail "default target was changed despite failure"
  grep -Fq 'disable sddm.service' "$FAILED/actions.log" || fail "SDDM unit was not disabled during rollback"
  pass "failed graphical-target selection rolls back only new SDDM enablement"
else
  printf 'SKIP: unprivileged user namespaces are unavailable; SDDM enablement remains a fresh-install acceptance gate.\n'
fi

printf '\nSDDM enable tests: PASS\n'
