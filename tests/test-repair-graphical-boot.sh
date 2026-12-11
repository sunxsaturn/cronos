#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/repair-graphical-boot.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-graphical-boot-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
fail() { printf 'Graphical boot repair test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
BIN="$TMP/bin"
THEME="$TMP/theme"
CONFIG="$TMP/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$BIN" "$THEME" "$(dirname -- "$CONFIG")" "$TMP/lock"
printf 'cronos-sddm-theme-v1\n' > "$THEME/.cronos-managed"
printf 'old metadata without QtVersion\n' > "$THEME/metadata.desktop"
printf '[Theme]\nCurrent=cronos\n' > "$CONFIG"

cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
state="$MOCK_STATE"
case "$1" in
  show)
    unit="$2"; property="$3"
    if [[ "$unit" == sddm.service ]]; then
      case "$property" in
        --property=LoadState) echo loaded ;;
        --property=UnitFileState) cat "$state/enabled" ;;
        --property=ActiveState) cat "$state/active" ;;
        *) exit 91 ;;
      esac
    else
      echo not-found
    fi
    ;;
  get-default) cat "$state/default" ;;
  enable) printf 'enabled\n' > "$state/enabled"; printf 'enable %s\n' "$2" >> "$MOCK_LOG" ;;
  set-default) printf '%s\n' "$2" > "$state/default"; printf 'set-default %s\n' "$2" >> "$MOCK_LOG" ;;
  reset-failed) printf 'inactive\n' > "$state/active" ;;
  start)
    printf 'start %s\n' "$2" >> "$MOCK_LOG"
    [[ "${MOCK_START_FAIL:-0}" != 1 ]] || exit 92
    printf 'active\n' > "$state/active"
    ;;
  status) echo 'mock SDDM status' ;;
  *) exit 93 ;;
esac
MOCK
chmod +x "$BIN/systemctl"

cat > "$BIN/loginctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
case "$1" in
  list-sessions)
    if [[ "${MOCK_GRAPHICAL_SESSION:-0}" == 1 ]]; then
      printf '4 %s user seat0 tty1\n' "$MOCK_UID"
    fi
    ;;
  show-session)
    [[ "$2" == 4 ]] || exit 94
    case "$3" in
      --property=Type) echo wayland ;;
      --property=Active) echo yes ;;
      *) exit 95 ;;
    esac
    ;;
  *) exit 96 ;;
esac
MOCK
chmod +x "$BIN/loginctl"

make_state() {
  local name="$1"
  mkdir -p "$TMP/$name"
  printf 'disabled\n' > "$TMP/$name/enabled"
  printf 'inactive\n' > "$TMP/$name/active"
  printf 'multi-user.target\n' > "$TMP/$name/default"
}
run_repair() {
  local name="$1"; shift
  env PATH="$BIN:$PATH" MOCK_STATE="$TMP/$name" MOCK_LOG="$TMP/$name/actions.log" MOCK_UID="$(id -u)" SUDO_UID="$(id -u)" \
    CRONOS_GRAPHICAL_BOOT_TEST_MODE=1 CRONOS_GRAPHICAL_BOOT_SYSTEMCTL="$BIN/systemctl" CRONOS_GRAPHICAL_BOOT_LOGINCTL="$BIN/loginctl" \
    CRONOS_GRAPHICAL_BOOT_THEME="$THEME" CRONOS_GRAPHICAL_BOOT_CONFIG="$CONFIG" CRONOS_GRAPHICAL_BOOT_METADATA="$ROOT/config/sddm/cronos/metadata.desktop" CRONOS_GRAPHICAL_BOOT_LOCK="$TMP/lock/$name.lock" \
    bash "$SCRIPT" --apply --yes "$@"
}

make_state fresh
run_repair fresh > "$TMP/fresh.log" || fail "fresh TTY recovery failed"
grep -Fqx 'QtVersion=6' "$THEME/metadata.desktop" || fail "installed metadata was not upgraded to Qt 6"
[[ "$(cat "$TMP/fresh/enabled")" == enabled ]] || fail "SDDM was not enabled"
[[ "$(cat "$TMP/fresh/default")" == graphical.target ]] || fail "graphical.target was not selected"
[[ "$(cat "$TMP/fresh/active")" == active ]] || fail "SDDM was not started from the TTY"
grep -Fq 'start sddm.service' "$TMP/fresh/actions.log" || fail "no greeter start was requested"
pass "managed Qt 6 metadata, boot target and TTY greeter startup are repaired"

make_state existing-session
env PATH="$BIN:$PATH" MOCK_STATE="$TMP/existing-session" MOCK_LOG="$TMP/existing-session/actions.log" MOCK_UID="$(id -u)" SUDO_UID="$(id -u)" MOCK_GRAPHICAL_SESSION=1 \
  CRONOS_GRAPHICAL_BOOT_TEST_MODE=1 CRONOS_GRAPHICAL_BOOT_SYSTEMCTL="$BIN/systemctl" CRONOS_GRAPHICAL_BOOT_LOGINCTL="$BIN/loginctl" \
  CRONOS_GRAPHICAL_BOOT_THEME="$THEME" CRONOS_GRAPHICAL_BOOT_CONFIG="$CONFIG" CRONOS_GRAPHICAL_BOOT_METADATA="$ROOT/config/sddm/cronos/metadata.desktop" CRONOS_GRAPHICAL_BOOT_LOCK="$TMP/lock/existing-session.lock" \
  bash "$SCRIPT" --apply --yes > "$TMP/existing-session.log" || fail "existing graphical session was not preserved"
! grep -Fq 'start sddm.service' "$TMP/existing-session/actions.log" || fail "SDDM was started over an existing graphical session"
grep -Fq 'active graphical session already exists' "$TMP/existing-session.log" || fail "session preservation was not reported"
pass "an existing graphical session is never interrupted"

make_state custom-target
printf 'custom.target\n' > "$TMP/custom-target/default"
if run_repair custom-target > "$TMP/custom.log" 2>&1; then fail "custom default target was overwritten"; fi
[[ "$(cat "$TMP/custom-target/default")" == custom.target ]] || fail "custom target was changed"
pass "custom default targets are preserved"

BAD="$TMP/bad-theme"
mkdir -p "$BAD"
printf 'unmanaged\n' > "$BAD/.cronos-managed"
if env PATH="$BIN:$PATH" MOCK_STATE="$TMP/fresh" MOCK_LOG="$TMP/bad.log" MOCK_UID="$(id -u)" SUDO_UID="$(id -u)" CRONOS_GRAPHICAL_BOOT_TEST_MODE=1 CRONOS_GRAPHICAL_BOOT_SYSTEMCTL="$BIN/systemctl" CRONOS_GRAPHICAL_BOOT_LOGINCTL="$BIN/loginctl" CRONOS_GRAPHICAL_BOOT_THEME="$BAD" CRONOS_GRAPHICAL_BOOT_CONFIG="$CONFIG" CRONOS_GRAPHICAL_BOOT_METADATA="$ROOT/config/sddm/cronos/metadata.desktop" CRONOS_GRAPHICAL_BOOT_LOCK="$TMP/lock/bad.lock" bash "$SCRIPT" --apply --yes > "$TMP/bad-theme.log" 2>&1; then
  fail "an unrecognized theme was modified"
fi
grep -Fq 'management marker is not recognized' "$TMP/bad-theme.log" || fail "unmanaged theme refusal was not reported"
pass "unmanaged SDDM themes are preserved"

printf '\nGraphical boot repair tests: PASS\n'