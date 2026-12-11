#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
SCRIPT="$ROOT/scripts/install-sddm-theme.sh"
THEME="$ROOT/config/sddm/cronos"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-sddm-theme-test.XXXXXXXX")"
cleanup_test_files() {
  rm -rf -- "$TMP" 2>/dev/null && return 0
  case "${ROOT_TEST_MODE:-none}" in
    unshare)
      unshare --user --map-root-user -- rm -rf -- "$TMP"
      ;;
    sudo)
      sudo -n rm -rf -- "$TMP"
      ;;
    *)
      printf 'SDDM theme test: ERROR: could not clean its temporary fixtures.\n' >&2
      return 1
      ;;
  esac
}
trap cleanup_test_files EXIT

fail() { printf 'SDDM theme test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
[[ "$EUID" -ne 0 ]] || fail "run as an unprivileged user."

BIN="$TMP/bin"
THEMES="$TMP/themes"
CONFIG="$TMP/etc/sddm.conf.d"
MAIN="$TMP/etc/sddm.conf"
QML="$TMP/qml"
GREETER="$BIN/sddm-greeter-qt6"
TARGET="$THEMES/cronos"
DROPIN="$CONFIG/50-cronos-theme.conf"
mkdir -p "$BIN" "$THEMES" "$QML" "$TMP/etc"
printf '#!/usr/bin/env bash\nexit 0\n' > "$GREETER"
chmod +x "$GREETER"
printf 'module SddmComponents\n' > "$QML/qmldir"

run_theme() {
  CRONOS_SDDM_THEME_TEST_MODE=1 \
  CRONOS_SDDM_THEME_SOURCE="$THEME" \
  CRONOS_SDDM_THEME_PARENT="$THEMES" \
  CRONOS_SDDM_THEME_DIR="$TARGET" \
  CRONOS_SDDM_MAIN_CONFIG="$MAIN" \
  CRONOS_SDDM_CONFIG_DIR="$CONFIG" \
  CRONOS_SDDM_CONFIG_FILE="$DROPIN" \
  CRONOS_SDDM_GREETER="$GREETER" \
  CRONOS_SDDM_COMPONENTS="$QML/qmldir" \
  bash "$SCRIPT" "$@"
}

[[ -f "$THEME/Main.qml" && -f "$THEME/theme.conf" && -f "$THEME/metadata.desktop" && -f "$THEME/background.svg" ]] ||
  fail "the original theme source set is incomplete"
grep -Fqx 'QtVersion=6' "$THEME/metadata.desktop" ||
  fail "the SDDM theme does not explicitly request the Qt 6 greeter"
grep -Fq 'sddm.login(userField.text, passwordField.text, sessionIndex)' "$THEME/Main.qml" ||
  fail "the greeter does not submit the username, password and selected session"
grep -Fq 'echoMode: TextInput.Password' "$THEME/Main.qml" ||
  fail "the password field is not masked"
grep -Fq 'passwordField.text = ""' "$THEME/Main.qml" ||
  fail "failed login does not clear the password field"
grep -Fq 'model: sessionModel' "$THEME/Main.qml" ||
  fail "the theme does not expose installed sessions"
grep -Fq 'color: "#c00b1020"' "$THEME/Main.qml" ||
  fail "the login panel is not translucent and dark"
grep -Fq 'defaultBackground=background.svg' "$THEME/theme.conf" ||
  fail "the greeter fallback background is not configured"
grep -Fq 'file:///var/tmp/cronos-sddm-palette.json' "$THEME/Main.qml" ||
  fail "the greeter does not read the live non-sensitive Matugen palette"
grep -Fqx 'import QtQuick.Window 2.15' "$THEME/Main.qml" ||
  fail "the greeter must explicitly import the QtQuick.Window Screen type"
grep -Fqx '    width: Screen.width' "$THEME/Main.qml" ||
  fail "the greeter width must adapt to the active display"
grep -Fqx '    height: Screen.height' "$THEME/Main.qml" ||
  fail "the greeter height must adapt to the active display"
pass "original greeter includes masked authentication, session selection and translucent styling"

preview="$(run_theme --dry-run)" || fail "safe SDDM theme dry-run failed"
grep -Fq "Theme destination: $TARGET" <<< "$preview" || fail "dry-run omitted the theme destination"
grep -Fq "New SDDM drop-in: $DROPIN" <<< "$preview" || fail "dry-run omitted the configuration drop-in"
grep -Fq 'preview only' <<< "$preview" || fail "dry-run did not state that it is read-only"
[[ ! -e "$TARGET" && ! -L "$TARGET" ]] || fail "dry-run created the theme directory"
[[ ! -e "$DROPIN" && ! -L "$DROPIN" ]] || fail "dry-run created the SDDM configuration"
[[ ! -e "$CONFIG" ]] || fail "dry-run created the SDDM configuration directory"
pass "default dry-run previews theme installation without creating system paths"

printf '[Theme]\nCurrent=breeze\n' > "$MAIN"
if run_theme --dry-run > "$TMP/main-conflict.log" 2>&1; then
  fail "an existing main SDDM theme selection was ignored"
fi
grep -Fq 'existing SDDM Current= selection' "$TMP/main-conflict.log" || fail "main SDDM conflict was not reported"
[[ ! -e "$TARGET" ]] || fail "theme was installed despite the existing SDDM theme selection"
rm -f "$MAIN"
pass "an existing sddm.conf theme selection is preserved and blocks installation"

mkdir -p "$CONFIG"
printf '[Theme]\nCurrent=other\n' > "$CONFIG/20-existing.conf"
if run_theme --dry-run > "$TMP/dropin-conflict.log" 2>&1; then
  fail "an existing SDDM drop-in theme selection was ignored"
fi
grep -Fq 'existing SDDM Current= selection' "$TMP/dropin-conflict.log" || fail "drop-in SDDM conflict was not reported"
rm -f "$CONFIG/20-existing.conf"
pass "existing SDDM drop-in theme selections are preserved"

mkdir -p "$TARGET"
printf 'preserve\n' > "$TARGET/owner-file"
if run_theme --dry-run > "$TMP/theme-exists.log" 2>&1; then
  fail "an unmanaged existing theme directory was accepted"
fi
grep -Fq 'not an intact, verified Cronos-managed theme' "$TMP/theme-exists.log" ||
  fail "unmanaged theme refusal was not reported"
grep -Fq 'preserve' "$TARGET/owner-file" || fail "existing unmanaged theme content changed"
rm -rf "$TARGET"
pass "unmanaged or modified theme destinations are never overwritten"

# A complete managed theme with only its drop-in missing is a recoverable
# partial installation. Preview must recognize it without changing files.
mkdir -p "$TARGET"
cp -R "$THEME/." "$TARGET/"
printf 'cronos-sddm-theme-v1\n' > "$TARGET/.cronos-managed"
managed_preview="$(run_theme --dry-run)" || fail "managed theme recovery preview failed"
grep -Fq 'Existing managed Cronos theme: verified' <<< "$managed_preview" ||
  fail "managed theme recovery was not identified"
grep -Fq 'theme files will be preserved' <<< "$managed_preview" ||
  fail "preview did not preserve the existing managed theme"
grep -Fq 'configuration drop-in: will be created if still absent during apply' <<< "$managed_preview" ||
  fail "preview did not limit recovery to the missing SDDM drop-in"
[[ ! -e "$DROPIN" && ! -L "$DROPIN" ]] || fail "managed theme recovery preview created the drop-in"
[[ -f "$TARGET/Main.qml" && -f "$TARGET/theme.conf" ]] || fail "managed theme was modified during preview"
rm -rf "$TARGET"
pass "missing SDDM drop-in is safely previewed for an intact Cronos-managed theme"

printf 'preserve config\n' > "$DROPIN"
if run_theme --dry-run > "$TMP/config-exists.log" 2>&1; then
  fail "an existing Cronos SDDM configuration was accepted"
fi
grep -Fq 'not an intact, root-owned Cronos drop-in' "$TMP/config-exists.log" || fail "existing config refusal was not reported"
grep -Fq 'preserve config' "$DROPIN" || fail "existing SDDM drop-in changed"
rm -f "$DROPIN"
pass "an existing Cronos SDDM drop-in is never overwritten"

if run_theme --apply --yes > "$TMP/nonroot-apply.log" 2>&1; then
  fail "unprivileged SDDM theme apply unexpectedly succeeded"
fi
grep -Fq -- '--apply requires root' "$TMP/nonroot-apply.log" || fail "root-only apply guard was not enforced"
[[ ! -e "$TARGET" && ! -e "$DROPIN" ]] || fail "unprivileged apply created system files"
pass "applying the SDDM theme is root-only"

if env -u CRONOS_SDDM_THEME_TEST_MODE bash "$SCRIPT" --apply --yes > "$TMP/unapproved-yes.log" 2>&1; then
  fail "--yes bypassed the explicit installer approval gate"
fi
grep -Fq -- "--yes is reserved for the top-level installer" "$TMP/unapproved-yes.log" ||
  fail "unattended SDDM theme approval refusal was not reported"
if CRONOS_SDDM_THEME_TEST_MODE=0 CRONOS_SDDM_THEME_PARENT="$TMP/override" bash "$SCRIPT" --dry-run > "$TMP/production-path.log" 2>&1; then
  fail "production SDDM destination override was accepted"
fi
grep -Fq "production SDDM theme paths and greeter are fixed" "$TMP/production-path.log" ||
  fail "production SDDM path refusal was not reported"

# Exercise a successful first-time installation in an isolated rootless user
# namespace when the host allows unprivileged user namespaces. All destinations
# remain beneath this test's temporary directory.
ROOT_TEST_MODE="none"
if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
  ROOT_TEST_MODE="sudo"
elif command -v unshare >/dev/null 2>&1 && unshare --user --map-root-user true >/dev/null 2>&1; then
  ROOT_TEST_MODE="unshare"
fi

run_root_test() {
  if [[ "$ROOT_TEST_MODE" == "unshare" ]]; then
    unshare --user --map-root-user -- "$@"
  else
    sudo -n "$@"
  fi
}

if [[ "$ROOT_TEST_MODE" != "none" ]]; then
  APPLY_ROOT="$TMP/namespace-apply"
  APPLY_THEMES="$APPLY_ROOT/themes"
  APPLY_CONFIG="$APPLY_ROOT/etc/sddm.conf.d"
  APPLY_MAIN="$APPLY_ROOT/etc/sddm.conf"
  APPLY_DROPIN="$APPLY_CONFIG/50-cronos-theme.conf"
  APPLY_TARGET="$APPLY_THEMES/cronos"
  mkdir -p "$APPLY_ROOT/etc"
  run_root_test env \
    CRONOS_SDDM_THEME_TEST_MODE=1 \
    CRONOS_SDDM_THEME_SOURCE="$THEME" \
    CRONOS_SDDM_THEME_PARENT="$APPLY_THEMES" \
    CRONOS_SDDM_THEME_DIR="$APPLY_TARGET" \
    CRONOS_SDDM_MAIN_CONFIG="$APPLY_MAIN" \
    CRONOS_SDDM_CONFIG_DIR="$APPLY_CONFIG" \
    CRONOS_SDDM_CONFIG_FILE="$APPLY_DROPIN" \
    CRONOS_SDDM_GREETER="$GREETER" \
    CRONOS_SDDM_COMPONENTS="$QML/qmldir" \
    bash "$SCRIPT" --apply --yes > "$TMP/namespace-apply.log" ||
      fail "the confirmed isolated first-time SDDM installation failed"
  [[ -f "$APPLY_TARGET/.cronos-managed" ]] || fail "installed theme marker is missing"
  grep -Fqx 'cronos-sddm-theme-v1' "$APPLY_TARGET/.cronos-managed" ||
    fail "installed theme marker content is invalid"
  cmp -s "$THEME/Main.qml" "$APPLY_TARGET/Main.qml" ||
    fail "installed greeter source does not match the repository source"
  grep -Fqx '[Theme]' "$APPLY_DROPIN" || fail "new SDDM drop-in is missing its Theme section"
  grep -Fqx 'Current=cronos' "$APPLY_DROPIN" || fail "new SDDM drop-in did not select Cronos"
  grep -Fqx 'CursorTheme=Vimix-cursors' "$APPLY_DROPIN" || fail "SDDM greeter fallback cursor theme is missing"
  grep -Fqx 'CursorSize=24' "$APPLY_DROPIN" || fail "SDDM greeter cursor size is inconsistent"
  [[ "$(stat -c %a "$APPLY_DROPIN")" == 644 ]] || fail "SDDM drop-in permissions are not 0644"
  if find "$APPLY_THEMES" -mindepth 1 -maxdepth 1 -type d -name '.cronos-theme.*' | grep -q .; then
    fail "successful install left behind a temporary theme staging directory"
  fi
  grep -Fq 'installed the original Cronos Qt6 SDDM theme' "$TMP/namespace-apply.log" ||
    fail "successful theme installation was not reported"
  pass "confirmed SDDM installation creates only the new theme directory and drop-in in an isolated namespace"

  RECOVERY_ROOT="$TMP/namespace-recovery"
  RECOVERY_THEMES="$RECOVERY_ROOT/themes"
  RECOVERY_CONFIG="$RECOVERY_ROOT/etc/sddm.conf.d"
  RECOVERY_TARGET="$RECOVERY_THEMES/cronos"
  RECOVERY_DROPIN="$RECOVERY_CONFIG/50-cronos-theme.conf"
  mkdir -p "$RECOVERY_TARGET" "$RECOVERY_ROOT/etc"
  cp -R "$THEME/." "$RECOVERY_TARGET/"
  printf '%s\n' 'cronos-sddm-theme-v1' > "$RECOVERY_TARGET/.cronos-managed"
  if [[ "$ROOT_TEST_MODE" == "sudo" ]]; then
    sudo -n chown -R root:root "$RECOVERY_TARGET"
  fi
  run_root_test env \
    CRONOS_SDDM_THEME_TEST_MODE=1 \
    CRONOS_SDDM_THEME_SOURCE="$THEME" \
    CRONOS_SDDM_THEME_PARENT="$RECOVERY_THEMES" \
    CRONOS_SDDM_THEME_DIR="$RECOVERY_TARGET" \
    CRONOS_SDDM_MAIN_CONFIG="$RECOVERY_ROOT/etc/sddm.conf" \
    CRONOS_SDDM_CONFIG_DIR="$RECOVERY_CONFIG" \
    CRONOS_SDDM_CONFIG_FILE="$RECOVERY_DROPIN" \
    CRONOS_SDDM_GREETER="$GREETER" \
    CRONOS_SDDM_COMPONENTS="$QML/qmldir" \
    bash "$SCRIPT" --apply --yes > "$TMP/namespace-recovery.log" ||
      fail "managed theme recovery failed in isolated namespace"
  grep -Fqx '[Theme]' "$RECOVERY_DROPIN" || fail "recovery did not create the SDDM Theme section"
  grep -Fqx 'Current=cronos' "$RECOVERY_DROPIN" || fail "recovery did not select the Cronos theme"
  # The public installer extracts source files under umask 077. Once this
  # fixture is changed to root ownership, mode-0600 files are no longer
  # readable by the test user. Compare them in the same privileged context
  # that created the fixture so a permission denial cannot masquerade as a
  # content change.
  for file in Main.qml theme.conf metadata.desktop background.svg; do
    run_root_test cmp -s "$THEME/$file" "$RECOVERY_TARGET/$file" ||
      fail "managed theme recovery modified or replaced the existing theme file: $file"
  done
  grep -Fq 'restored the missing SDDM configuration' "$TMP/namespace-recovery.log" ||
    fail "managed theme recovery did not report its limited repair"
  pass "verified existing Cronos theme recovery creates only the missing SDDM configuration"

  # Reproduce the current host failure: a canonical Cronos drop-in is
  # root-owned beneath a 0700 directory and therefore invisible to preview.
  HIDDEN_ROOT="$TMP/hidden-config"
  HIDDEN_THEMES="$HIDDEN_ROOT/themes"
  HIDDEN_CONFIG="$HIDDEN_ROOT/etc/sddm.conf.d"
  HIDDEN_TARGET="$HIDDEN_THEMES/cronos"
  HIDDEN_DROPIN="$HIDDEN_CONFIG/50-cronos-theme.conf"
  mkdir -p "$HIDDEN_TARGET" "$HIDDEN_CONFIG"
  cp -R "$THEME/." "$HIDDEN_TARGET/"
  printf '%s\n' 'cronos-sddm-theme-v1' > "$HIDDEN_TARGET/.cronos-managed"
  printf '[Theme]\nCurrent=cronos\nCursorTheme=Vimix-cursors\nCursorSize=24\n' > "$HIDDEN_DROPIN"
  if [[ "$ROOT_TEST_MODE" == "sudo" ]]; then
    sudo -n chown -R root:root "$HIDDEN_ROOT"
    sudo -n chmod 0700 "$HIDDEN_CONFIG"
    sudo -n chmod 0600 "$HIDDEN_DROPIN"
  fi
  hidden_preview="$(run_theme --dry-run)" ||
    fail "unprivileged preview failed when the SDDM drop-in directory was root-only"
  grep -Fq 'New SDDM drop-in:' <<< "$hidden_preview" ||
    fail "root-only config preview omitted the expected drop-in path"
  if [[ "$ROOT_TEST_MODE" == "sudo" ]]; then
    run_root_test env \
      CRONOS_SDDM_THEME_TEST_MODE=1 \
      CRONOS_SDDM_THEME_SOURCE="$THEME" \
      CRONOS_SDDM_THEME_PARENT="$HIDDEN_THEMES" \
      CRONOS_SDDM_THEME_DIR="$HIDDEN_TARGET" \
      CRONOS_SDDM_MAIN_CONFIG="$HIDDEN_ROOT/etc/sddm.conf" \
      CRONOS_SDDM_CONFIG_DIR="$HIDDEN_CONFIG" \
      CRONOS_SDDM_CONFIG_FILE="$HIDDEN_DROPIN" \
      CRONOS_SDDM_GREETER="$GREETER" \
      CRONOS_SDDM_COMPONENTS="$QML/qmldir" \
      bash "$SCRIPT" --apply --yes > "$TMP/hidden-config-apply.log" ||
        fail "root apply rejected the exact existing Cronos drop-in hidden from preview"
    grep -Fq 'verified the existing Cronos SDDM theme and drop-in' "$TMP/hidden-config-apply.log" ||
      fail "root apply did not recognize and preserve the canonical existing drop-in"
    sudo -n grep -Fqx '[Theme]' "$HIDDEN_DROPIN" || fail "existing Cronos drop-in was altered"
    sudo -n grep -Fqx 'Current=cronos' "$HIDDEN_DROPIN" || fail "existing Cronos theme selection was altered"
    [[ "$(sudo -n stat -c %a "$HIDDEN_CONFIG")" == 700 &&
       "$(sudo -n stat -c %a "$HIDDEN_DROPIN")" == 600 ]] ||
      fail "theme setup modified inaccessible SDDM permissions instead of deferring to access repair"
    pass "root apply preserves a canonical Cronos drop-in hidden by root-only directory permissions"
  else
    printf 'SKIP: passwordless sudo is unavailable; inaccessible-config apply case deferred.\n'
  fi
else
  printf 'SKIP: neither user namespaces nor passwordless sudo is available; root-only SDDM apply remains an install-time acceptance gate.\n'
fi

printf '\nSDDM theme tests: PASS\n'
