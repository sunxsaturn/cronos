#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_INSTALLER="$ROOT/scripts/install-cronos.sh"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/cronos-installer-test.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT
REPO="$TMP/repo"
BIN="$TMP/bin"
HOME_DIR="$TMP/home"
LOG="$TMP/calls.log"
mkdir -p "$REPO/scripts" "$BIN" "$HOME_DIR"

fail() { printf 'Cronos installer test: FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

cp "$SOURCE_INSTALLER" "$REPO/scripts/install-cronos.sh"
for script in install-packages.sh configure-timeshift.sh create-install-snapshot.sh configure-base-services.sh configure-storage-mounts.sh \
  configure-firewall.sh install-sddm-theme.sh enable-sddm.sh deploy-user-config.sh \
  configure-dms-session.sh install-flatpak-fallbacks.sh accept-cronos.sh normalize-pacman-conf.sh seed-dms-settings.py repair-graphical-boot.sh repair-sddm-access.sh install-runtime-requirements.sh repair-user-session.sh configure-display.sh migrate-user-bindings.py; do
  cat > "$REPO/scripts/$script" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'CALL:%s:%s\n' "$(basename "$0")" "$*" >> "${CRONOS_TEST_LOG:?}"
printf 'IDENTITY:%s:%s:%s\n' "${SUDO_USER:-missing}" "${SUDO_UID:-missing}" "${SUDO_GID:-missing}" >> "${CRONOS_TEST_LOG:?}"
if [[ "$(basename "$0")" == "configure-timeshift.sh" ]]; then
  printf 'TIMESHIFT_ENV:%s:%s:%s:%s:%s:%s\n' \
    "${CRONOS_TIMESHIFT_TEST_MODE-unset}" \
    "${CRONOS_TIMESHIFT_FINDMNT-unset}" \
    "${CRONOS_TIMESHIFT_PYTHON-unset}" \
    "${CRONOS_TIMESHIFT_CONFIG-unset}" \
    "${CRONOS_TIMESHIFT_DEFAULT_CONFIG-unset}" \
    "${CRONOS_TIMESHIFT_ROOT_PATH-unset}" >> "${CRONOS_TEST_LOG:?}"
fi
if [[ "$(basename "$0")" == "install-sddm-theme.sh" && " $* " == *" --apply "* ]]; then
  mkdir -p -- "$(dirname -- "${CRONOS_INSTALLER_SDDM_CONFIG:?}")" "${CRONOS_INSTALLER_SDDM_THEME:?}"
  printf '[Theme]\\nCurrent=cronos\\n' > "$CRONOS_INSTALLER_SDDM_CONFIG"
  printf 'cronos-sddm-theme-v1\\n' > "$CRONOS_INSTALLER_SDDM_THEME/.cronos-managed"
  for file in Main.qml theme.conf metadata.desktop background.svg; do
    : > "$CRONOS_INSTALLER_SDDM_THEME/$file"
  done
fi
if [[ "${CRONOS_TEST_FAIL_STAGE:-}" == "$(basename "$0")" && " $* " == *" --apply "* ]]; then
  exit 42
fi
MOCK
  chmod +x "$REPO/scripts/$script"
done

cat > "$BIN/sudo" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'SUDO:%s\n' "$*" >> "${CRONOS_TEST_LOG:?}"
if [[ "${1:-}" == "-v" ]]; then
  [[ "${CRONOS_TEST_SUDO_UNAVAILABLE:-0}" != 1 ]]
  exit
fi
[[ "${1:-}" == env ]] || exit 90
shift
while (($#)) && [[ "$1" == *=* ]]; do
  export "$1"
  shift
done
exec "$@"
MOCK
chmod +x "$BIN/sudo"
cat > "$BIN/su" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'SU:%s\n' "$*" >> "${CRONOS_TEST_LOG:?}"
[[ "${1:-}" == "-c" ]] || exit 91
bash -c "$2"
MOCK
chmod +x "$BIN/su"

cat > "$BIN/hyprctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf 'GRAPHICAL:hyprctl:%s\n' "$*" >> "${CRONOS_TEST_LOG:?}"
MOCK
chmod +x "$BIN/hyprctl"
cat > "$BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${1:-}" == "--user" ]] || exit 92
shift
printf 'GRAPHICAL:systemctl:%s\n' "$*" >> "${CRONOS_TEST_LOG:?}"
MOCK
chmod +x "$BIN/systemctl"

SDDM_FIXTURE="$HOME_DIR/sddm"
SDDM_FIXTURE_THEME="$SDDM_FIXTURE/themes/cronos"
SDDM_FIXTURE_CONFIG="$SDDM_FIXTURE/etc/sddm.conf.d/50-cronos-theme.conf"
BASE_ENV=(
  "HOME=$HOME_DIR"
  "XDG_STATE_HOME=$HOME_DIR/.local/state"
  "PATH=$BIN:$PATH"
  "CRONOS_INSTALLER_TEST_MODE=1"
  "CRONOS_TEST_LOG=$LOG"
  "CRONOS_INSTALLER_SDDM_THEME=$SDDM_FIXTURE_THEME"
  "CRONOS_INSTALLER_SDDM_CONFIG=$SDDM_FIXTURE_CONFIG"
  "WAYLAND_DISPLAY=wayland-test"
  "HYPRLAND_INSTANCE_SIGNATURE=cronos-test"
)

env "${BASE_ENV[@]}" bash "$REPO/scripts/install-cronos.sh" --dry-run > "$TMP/dry-run.log"
grep -Fq 'CALL:install-packages.sh:--dry-run' "$LOG" || fail "package preview was not run"
grep -Fq 'CALL:configure-storage-mounts.sh:--dry-run' "$LOG" || fail "storage preview was not run"
grep -Fq 'CALL:deploy-user-config.sh:--dry-run' "$LOG" || fail "user-config preview was not run"
! grep -Fq 'SUDO:' "$LOG" || fail "dry-run unexpectedly requested sudo"
[[ ! -e "$HOME_DIR/.local/state/cronos/installer" ]] || fail "dry-run created installer state"
pass "dry-run previews package/storage/user configuration without sudo or state changes"

: > "$LOG"
env "${BASE_ENV[@]}" \
  CRONOS_TIMESHIFT_TEST_MODE=1 \
  CRONOS_TIMESHIFT_FINDMNT=/tmp/untrusted-findmnt \
  CRONOS_TIMESHIFT_PYTHON=/tmp/untrusted-python \
  CRONOS_TIMESHIFT_CONFIG=/tmp/untrusted-timeshift.json \
  CRONOS_TIMESHIFT_DEFAULT_CONFIG=/tmp/untrusted-default.json \
  CRONOS_TIMESHIFT_ROOT_PATH=/tmp \
  bash "$REPO/scripts/install-cronos.sh" --dry-run > "$TMP/clean-timeshift-preview.log"
grep -Fqx 'TIMESHIFT_ENV:unset:unset:unset:unset:unset:unset' "$LOG" ||
  fail "production Timeshift preview inherited test-mode or redirected-path overrides"
pass "production Timeshift preview discards test-only environment overrides"

if env "${BASE_ENV[@]}" bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/unapproved.log" 2>&1; then
  fail "unapproved unattended top-level apply unexpectedly succeeded"
fi
grep -Fq 'trusted parent installer after explicit approval' "$TMP/unapproved.log" ||
  fail "unapproved --yes was not refused"
pass "top-level unattended apply requires prior explicit approval"

if env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 CRONOS_TEST_FAIL_STAGE=configure-firewall.sh \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/failure.log" 2>&1; then
  fail "mock firewall failure was not propagated"
fi
STATE="$HOME_DIR/.local/state/cronos/installer/completed"
for stage in packages timeshift-config pre-desktop-snapshot runtime-packages base-services storage; do
  [[ -f "$STATE/$stage.done" && ! -L "$STATE/$stage.done" ]] ||
    fail "successful stage '$stage' was not recorded"
done
[[ ! -e "$STATE/firewall.done" && ! -L "$STATE/firewall.done" ]] ||
  fail "failed firewall stage was incorrectly marked complete"
[[ ! -e "$STATE/sddm-theme.done" ]] ||
  fail "later SDDM stage ran after firewall failure"
pass "failed stages stop the transaction and retain completed-stage markers"

[[ -f "$HOME_DIR/.local/state/cronos/installer/source-revision" ]] ||
  fail "the installer did not persist the source revision before applying stages"
[[ "$(<"$HOME_DIR/.local/state/cronos/installer/source-revision")" == "test-fixture" ]] ||
  fail "the installer persisted an unexpected test source revision"
if env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 CRONOS_SOURCE_REVISION=changed-fixture \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/revision-mismatch.log" 2>&1; then
  fail "a different source revision was allowed to resume a partial installation"
fi
grep -Fq "refusing to resume" "$TMP/revision-mismatch.log" ||
  fail "source revision mismatch was not reported"
pass "partial installations are bound to their original source revision"

if ! env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/resume.log" 2>&1; then
  cat "$TMP/resume.log" >&2
  fail "installer failed while resuming the approved partial installation"
fi
grep -Fq 'SKIP completed stage: packages' "$TMP/resume.log" || fail "resume did not skip the package stage"
grep -Fq 'SKIP completed stage: base-services' "$TMP/resume.log" || fail "resume did not skip base services"
grep -Fq 'SKIP completed stage: storage' "$TMP/resume.log" || fail "resume did not skip storage"
[[ ! -e "$STATE/complete.done" ]] || fail "installer marked completion before first-login graphical acceptance"
grep -Fq 'CALL:accept-cronos.sh:--automated' "$LOG" || fail "automatic pre-deployment acceptance did not run"
grep -Fq 'CALL:accept-cronos.sh:--install' "$LOG" || fail "automatic post-install acceptance did not run"
repair_user_line="$(grep -n 'CALL:repair-user-session.sh:--apply --yes' "$LOG" | head -n 1 | cut -d: -f1)"
hypr_reload_line="$(grep -n '^GRAPHICAL:hyprctl:reload
pass "system acceptance passes, but completion is deferred until the first graphical session"

# Force the su-only escalation route. The invoking desktop user's numeric
# identity must reach root helpers, especially the filesystem mount planner.
SU_HOME="$TMP/su-home"
SU_FIXTURE="$SU_HOME/sddm"
SU_FIXTURE_THEME="$SU_FIXTURE/themes/cronos"
SU_FIXTURE_CONFIG="$SU_FIXTURE/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$SU_HOME"
env "HOME=$SU_HOME" "XDG_STATE_HOME=$SU_HOME/.local/state" "PATH=$BIN:$PATH" \
  "CRONOS_INSTALLER_TEST_MODE=1" "CRONOS_TEST_LOG=$TMP/su-calls.log" \
  "CRONOS_INSTALLER_SDDM_THEME=$SU_FIXTURE_THEME" \
  "CRONOS_INSTALLER_SDDM_CONFIG=$SU_FIXTURE_CONFIG" \
  "CRONOS_TEST_SUDO_UNAVAILABLE=1" "CRONOS_INSTALLER_APPROVED=1" \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/su-resume.log"
desktop_user="$(id -un)"
desktop_uid="$(id -u)"
desktop_gid="$(id -g)"
grep -Fqx "IDENTITY:$desktop_user:$desktop_uid:$desktop_gid" "$TMP/su-calls.log" ||
  fail "su fallback did not pass the desktop user's UID/GID to root stages"
grep -Fq "CALL:configure-storage-mounts.sh:--apply --yes" "$TMP/su-calls.log" ||
  fail "the storage stage did not execute through su fallback"
pass "su fallback preserves the invoking user's UID/GID for FAT/exFAT/NTFS mount planning"


apply_lines="$(grep -n 'CALL:.*:.*--apply' "$LOG" | tail -n 12 | cut -d: -f1)"
last_apply="$(printf '%s\n' "$apply_lines" | tail -n 1)"
sddm_access_line="$(grep -n 'CALL:repair-sddm-access.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_theme_line="$(grep -n 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_preview_line="$(grep -n 'CALL:enable-sddm.sh:--dry-run' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_enable_line="$(grep -n 'CALL:enable-sddm.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$sddm_access_line" && "$sddm_theme_line" -lt "$sddm_access_line" &&
   "$sddm_access_line" -lt "$sddm_preview_line" && "$sddm_preview_line" -lt "$sddm_enable_line" ]] ||
  fail "SDDM path-access repair did not run after theme installation and before SDDM validation/application"
[[ "$((sddm_preview_line - sddm_access_line))" -le 2 ]] ||
  fail "SDDM permission repair was not immediately before the enablement preview"
pass "SDDM directory and drop-in accessibility is repaired immediately before enablement preview"



repair_line="$(grep -n 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$repair_line" && "$repair_line" == "$last_apply" ]] ||
  fail "graphical boot repair was not the final applied component"
pass "resume enables SDDM, then repairs and verifies graphical boot as the final stage"

# A user-home completion marker may survive an Arch reinstall while the
# system-owned SDDM files are lost. The installer must detect and restore them.
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the successful SDDM stage did not create its managed fixture"
rm -f -- "$SDDM_FIXTURE_CONFIG"
: > "$LOG"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/stale-sddm-marker.log"
grep -Fq 'Discarded a stale SDDM theme completion marker' "$TMP/stale-sddm-marker.log" ||
  fail "a stale SDDM theme marker was not invalidated"
grep -Fq 'CALL:install-sddm-theme.sh:--dry-run' "$LOG" ||
  fail "missing SDDM files were not included in the preflight preview"
grep -Fq 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" ||
  fail "the missing SDDM theme was not restored during resume"
grep -Fq 'CALL:enable-sddm.sh:--dry-run' "$LOG" ||
  fail "SDDM enablement was not revalidated after theme restoration"
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the SDDM theme/configuration was not restored"
pass "stale SDDM completion markers are detected and the missing theme is safely reinstalled"

# Simulate the separate first-login acceptance service: only that service may
# create the final marker, after the live graphical checks pass.
install -d -m 0700 "$STATE"
install -m 0600 /dev/null "$STATE/complete.done"

before_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/repeat.log"
after_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
[[ "$after_count" -eq $((before_count + 3)) ]] || fail "completed installer did not run targeted user-config, runtime-package and graphical repairs"
grep -Fq 'CALL:install-runtime-requirements.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not verify runtime requirements" 
grep -Fq 'GRAPHICAL:systemctl:start cronos-acceptance-session.service' "$LOG" ||
  fail "completed installation did not revalidate the live graphical session after user-config repair"
grep -Fq 'complete-stage marker' "$TMP/repeat.log" ||
  fail "completed repeat did not report existing completion"
grep -Fq 'CALL:deploy-user-config.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not restore missing user defaults"
grep -Fq 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not run the safe graphical repair"
pass "completed installations run only the targeted user-config and graphical-boot repairs"

printf '\nCronos installer orchestration tests: PASS\n'
 "$LOG" | head -n 1 | cut -d: -f1)"
display_start_line="$(grep -n '^GRAPHICAL:systemctl:start cronos-display-setup.service
pass "system acceptance passes, but completion is deferred until the first graphical session"

# Force the su-only escalation route. The invoking desktop user's numeric
# identity must reach root helpers, especially the filesystem mount planner.
SU_HOME="$TMP/su-home"
SU_FIXTURE="$SU_HOME/sddm"
SU_FIXTURE_THEME="$SU_FIXTURE/themes/cronos"
SU_FIXTURE_CONFIG="$SU_FIXTURE/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$SU_HOME"
env "HOME=$SU_HOME" "XDG_STATE_HOME=$SU_HOME/.local/state" "PATH=$BIN:$PATH" \
  "CRONOS_INSTALLER_TEST_MODE=1" "CRONOS_TEST_LOG=$TMP/su-calls.log" \
  "CRONOS_INSTALLER_SDDM_THEME=$SU_FIXTURE_THEME" \
  "CRONOS_INSTALLER_SDDM_CONFIG=$SU_FIXTURE_CONFIG" \
  "CRONOS_TEST_SUDO_UNAVAILABLE=1" "CRONOS_INSTALLER_APPROVED=1" \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/su-resume.log"
desktop_user="$(id -un)"
desktop_uid="$(id -u)"
desktop_gid="$(id -g)"
grep -Fqx "IDENTITY:$desktop_user:$desktop_uid:$desktop_gid" "$TMP/su-calls.log" ||
  fail "su fallback did not pass the desktop user's UID/GID to root stages"
grep -Fq "CALL:configure-storage-mounts.sh:--apply --yes" "$TMP/su-calls.log" ||
  fail "the storage stage did not execute through su fallback"
pass "su fallback preserves the invoking user's UID/GID for FAT/exFAT/NTFS mount planning"


apply_lines="$(grep -n 'CALL:.*:.*--apply' "$LOG" | tail -n 12 | cut -d: -f1)"
last_apply="$(printf '%s\n' "$apply_lines" | tail -n 1)"
sddm_access_line="$(grep -n 'CALL:repair-sddm-access.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_theme_line="$(grep -n 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_preview_line="$(grep -n 'CALL:enable-sddm.sh:--dry-run' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_enable_line="$(grep -n 'CALL:enable-sddm.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$sddm_access_line" && "$sddm_theme_line" -lt "$sddm_access_line" &&
   "$sddm_access_line" -lt "$sddm_preview_line" && "$sddm_preview_line" -lt "$sddm_enable_line" ]] ||
  fail "SDDM path-access repair did not run after theme installation and before SDDM validation/application"
[[ "$((sddm_preview_line - sddm_access_line))" -le 2 ]] ||
  fail "SDDM permission repair was not immediately before the enablement preview"
pass "SDDM directory and drop-in accessibility is repaired immediately before enablement preview"



repair_line="$(grep -n 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$repair_line" && "$repair_line" == "$last_apply" ]] ||
  fail "graphical boot repair was not the final applied component"
pass "resume enables SDDM, then repairs and verifies graphical boot as the final stage"

# A user-home completion marker may survive an Arch reinstall while the
# system-owned SDDM files are lost. The installer must detect and restore them.
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the successful SDDM stage did not create its managed fixture"
rm -f -- "$SDDM_FIXTURE_CONFIG"
: > "$LOG"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/stale-sddm-marker.log"
grep -Fq 'Discarded a stale SDDM theme completion marker' "$TMP/stale-sddm-marker.log" ||
  fail "a stale SDDM theme marker was not invalidated"
grep -Fq 'CALL:install-sddm-theme.sh:--dry-run' "$LOG" ||
  fail "missing SDDM files were not included in the preflight preview"
grep -Fq 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" ||
  fail "the missing SDDM theme was not restored during resume"
grep -Fq 'CALL:enable-sddm.sh:--dry-run' "$LOG" ||
  fail "SDDM enablement was not revalidated after theme restoration"
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the SDDM theme/configuration was not restored"
pass "stale SDDM completion markers are detected and the missing theme is safely reinstalled"

# Simulate the separate first-login acceptance service: only that service may
# create the final marker, after the live graphical checks pass.
install -d -m 0700 "$STATE"
install -m 0600 /dev/null "$STATE/complete.done"

before_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/repeat.log"
after_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
[[ "$after_count" -eq $((before_count + 3)) ]] || fail "completed installer did not run targeted user-config, runtime-package and graphical repairs"
grep -Fq 'CALL:install-runtime-requirements.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not verify runtime requirements" 
grep -Fq 'GRAPHICAL:systemctl:start cronos-acceptance-session.service' "$LOG" ||
  fail "completed installation did not revalidate the live graphical session after user-config repair"
grep -Fq 'complete-stage marker' "$TMP/repeat.log" ||
  fail "completed repeat did not report existing completion"
grep -Fq 'CALL:deploy-user-config.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not restore missing user defaults"
grep -Fq 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not run the safe graphical repair"
pass "completed installations run only the targeted user-config and graphical-boot repairs"

printf '\nCronos installer orchestration tests: PASS\n'
 "$LOG" | head -n 1 | cut -d: -f1)"
thunar_start_line="$(grep -n '^GRAPHICAL:systemctl:start cronos-thunar-setup.service
pass "system acceptance passes, but completion is deferred until the first graphical session"

# Force the su-only escalation route. The invoking desktop user's numeric
# identity must reach root helpers, especially the filesystem mount planner.
SU_HOME="$TMP/su-home"
SU_FIXTURE="$SU_HOME/sddm"
SU_FIXTURE_THEME="$SU_FIXTURE/themes/cronos"
SU_FIXTURE_CONFIG="$SU_FIXTURE/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$SU_HOME"
env "HOME=$SU_HOME" "XDG_STATE_HOME=$SU_HOME/.local/state" "PATH=$BIN:$PATH" \
  "CRONOS_INSTALLER_TEST_MODE=1" "CRONOS_TEST_LOG=$TMP/su-calls.log" \
  "CRONOS_INSTALLER_SDDM_THEME=$SU_FIXTURE_THEME" \
  "CRONOS_INSTALLER_SDDM_CONFIG=$SU_FIXTURE_CONFIG" \
  "CRONOS_TEST_SUDO_UNAVAILABLE=1" "CRONOS_INSTALLER_APPROVED=1" \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/su-resume.log"
desktop_user="$(id -un)"
desktop_uid="$(id -u)"
desktop_gid="$(id -g)"
grep -Fqx "IDENTITY:$desktop_user:$desktop_uid:$desktop_gid" "$TMP/su-calls.log" ||
  fail "su fallback did not pass the desktop user's UID/GID to root stages"
grep -Fq "CALL:configure-storage-mounts.sh:--apply --yes" "$TMP/su-calls.log" ||
  fail "the storage stage did not execute through su fallback"
pass "su fallback preserves the invoking user's UID/GID for FAT/exFAT/NTFS mount planning"


apply_lines="$(grep -n 'CALL:.*:.*--apply' "$LOG" | tail -n 12 | cut -d: -f1)"
last_apply="$(printf '%s\n' "$apply_lines" | tail -n 1)"
sddm_access_line="$(grep -n 'CALL:repair-sddm-access.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_theme_line="$(grep -n 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_preview_line="$(grep -n 'CALL:enable-sddm.sh:--dry-run' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_enable_line="$(grep -n 'CALL:enable-sddm.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$sddm_access_line" && "$sddm_theme_line" -lt "$sddm_access_line" &&
   "$sddm_access_line" -lt "$sddm_preview_line" && "$sddm_preview_line" -lt "$sddm_enable_line" ]] ||
  fail "SDDM path-access repair did not run after theme installation and before SDDM validation/application"
[[ "$((sddm_preview_line - sddm_access_line))" -le 2 ]] ||
  fail "SDDM permission repair was not immediately before the enablement preview"
pass "SDDM directory and drop-in accessibility is repaired immediately before enablement preview"



repair_line="$(grep -n 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$repair_line" && "$repair_line" == "$last_apply" ]] ||
  fail "graphical boot repair was not the final applied component"
pass "resume enables SDDM, then repairs and verifies graphical boot as the final stage"

# A user-home completion marker may survive an Arch reinstall while the
# system-owned SDDM files are lost. The installer must detect and restore them.
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the successful SDDM stage did not create its managed fixture"
rm -f -- "$SDDM_FIXTURE_CONFIG"
: > "$LOG"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/stale-sddm-marker.log"
grep -Fq 'Discarded a stale SDDM theme completion marker' "$TMP/stale-sddm-marker.log" ||
  fail "a stale SDDM theme marker was not invalidated"
grep -Fq 'CALL:install-sddm-theme.sh:--dry-run' "$LOG" ||
  fail "missing SDDM files were not included in the preflight preview"
grep -Fq 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" ||
  fail "the missing SDDM theme was not restored during resume"
grep -Fq 'CALL:enable-sddm.sh:--dry-run' "$LOG" ||
  fail "SDDM enablement was not revalidated after theme restoration"
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the SDDM theme/configuration was not restored"
pass "stale SDDM completion markers are detected and the missing theme is safely reinstalled"

# Simulate the separate first-login acceptance service: only that service may
# create the final marker, after the live graphical checks pass.
install -d -m 0700 "$STATE"
install -m 0600 /dev/null "$STATE/complete.done"

before_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/repeat.log"
after_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
[[ "$after_count" -eq $((before_count + 3)) ]] || fail "completed installer did not run targeted user-config, runtime-package and graphical repairs"
grep -Fq 'CALL:install-runtime-requirements.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not verify runtime requirements" 
grep -Fq 'GRAPHICAL:systemctl:start cronos-acceptance-session.service' "$LOG" ||
  fail "completed installation did not revalidate the live graphical session after user-config repair"
grep -Fq 'complete-stage marker' "$TMP/repeat.log" ||
  fail "completed repeat did not report existing completion"
grep -Fq 'CALL:deploy-user-config.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not restore missing user defaults"
grep -Fq 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not run the safe graphical repair"
pass "completed installations run only the targeted user-config and graphical-boot repairs"

printf '\nCronos installer orchestration tests: PASS\n'
 "$LOG" | head -n 1 | cut -d: -f1)"
acceptance_start_line="$(grep -n '^GRAPHICAL:systemctl:start cronos-acceptance-session.service
pass "system acceptance passes, but completion is deferred until the first graphical session"

# Force the su-only escalation route. The invoking desktop user's numeric
# identity must reach root helpers, especially the filesystem mount planner.
SU_HOME="$TMP/su-home"
SU_FIXTURE="$SU_HOME/sddm"
SU_FIXTURE_THEME="$SU_FIXTURE/themes/cronos"
SU_FIXTURE_CONFIG="$SU_FIXTURE/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$SU_HOME"
env "HOME=$SU_HOME" "XDG_STATE_HOME=$SU_HOME/.local/state" "PATH=$BIN:$PATH" \
  "CRONOS_INSTALLER_TEST_MODE=1" "CRONOS_TEST_LOG=$TMP/su-calls.log" \
  "CRONOS_INSTALLER_SDDM_THEME=$SU_FIXTURE_THEME" \
  "CRONOS_INSTALLER_SDDM_CONFIG=$SU_FIXTURE_CONFIG" \
  "CRONOS_TEST_SUDO_UNAVAILABLE=1" "CRONOS_INSTALLER_APPROVED=1" \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/su-resume.log"
desktop_user="$(id -un)"
desktop_uid="$(id -u)"
desktop_gid="$(id -g)"
grep -Fqx "IDENTITY:$desktop_user:$desktop_uid:$desktop_gid" "$TMP/su-calls.log" ||
  fail "su fallback did not pass the desktop user's UID/GID to root stages"
grep -Fq "CALL:configure-storage-mounts.sh:--apply --yes" "$TMP/su-calls.log" ||
  fail "the storage stage did not execute through su fallback"
pass "su fallback preserves the invoking user's UID/GID for FAT/exFAT/NTFS mount planning"


apply_lines="$(grep -n 'CALL:.*:.*--apply' "$LOG" | tail -n 12 | cut -d: -f1)"
last_apply="$(printf '%s\n' "$apply_lines" | tail -n 1)"
sddm_access_line="$(grep -n 'CALL:repair-sddm-access.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_theme_line="$(grep -n 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_preview_line="$(grep -n 'CALL:enable-sddm.sh:--dry-run' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_enable_line="$(grep -n 'CALL:enable-sddm.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$sddm_access_line" && "$sddm_theme_line" -lt "$sddm_access_line" &&
   "$sddm_access_line" -lt "$sddm_preview_line" && "$sddm_preview_line" -lt "$sddm_enable_line" ]] ||
  fail "SDDM path-access repair did not run after theme installation and before SDDM validation/application"
[[ "$((sddm_preview_line - sddm_access_line))" -le 2 ]] ||
  fail "SDDM permission repair was not immediately before the enablement preview"
pass "SDDM directory and drop-in accessibility is repaired immediately before enablement preview"



repair_line="$(grep -n 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$repair_line" && "$repair_line" == "$last_apply" ]] ||
  fail "graphical boot repair was not the final applied component"
pass "resume enables SDDM, then repairs and verifies graphical boot as the final stage"

# A user-home completion marker may survive an Arch reinstall while the
# system-owned SDDM files are lost. The installer must detect and restore them.
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the successful SDDM stage did not create its managed fixture"
rm -f -- "$SDDM_FIXTURE_CONFIG"
: > "$LOG"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/stale-sddm-marker.log"
grep -Fq 'Discarded a stale SDDM theme completion marker' "$TMP/stale-sddm-marker.log" ||
  fail "a stale SDDM theme marker was not invalidated"
grep -Fq 'CALL:install-sddm-theme.sh:--dry-run' "$LOG" ||
  fail "missing SDDM files were not included in the preflight preview"
grep -Fq 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" ||
  fail "the missing SDDM theme was not restored during resume"
grep -Fq 'CALL:enable-sddm.sh:--dry-run' "$LOG" ||
  fail "SDDM enablement was not revalidated after theme restoration"
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the SDDM theme/configuration was not restored"
pass "stale SDDM completion markers are detected and the missing theme is safely reinstalled"

# Simulate the separate first-login acceptance service: only that service may
# create the final marker, after the live graphical checks pass.
install -d -m 0700 "$STATE"
install -m 0600 /dev/null "$STATE/complete.done"

before_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/repeat.log"
after_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
[[ "$after_count" -eq $((before_count + 3)) ]] || fail "completed installer did not run targeted user-config, runtime-package and graphical repairs"
grep -Fq 'CALL:install-runtime-requirements.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not verify runtime requirements" 
grep -Fq 'GRAPHICAL:systemctl:start cronos-acceptance-session.service' "$LOG" ||
  fail "completed installation did not revalidate the live graphical session after user-config repair"
grep -Fq 'complete-stage marker' "$TMP/repeat.log" ||
  fail "completed repeat did not report existing completion"
grep -Fq 'CALL:deploy-user-config.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not restore missing user defaults"
grep -Fq 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not run the safe graphical repair"
pass "completed installations run only the targeted user-config and graphical-boot repairs"

printf '\nCronos installer orchestration tests: PASS\n'
 "$LOG" | head -n 1 | cut -d: -f1)"
[[ -n "$repair_user_line" && -n "$hypr_reload_line" && -n "$display_start_line" && -n "$thunar_start_line" && -n "$acceptance_start_line" &&
   "$repair_user_line" -lt "$hypr_reload_line" && "$hypr_reload_line" -lt "$display_start_line" &&
   "$display_start_line" -lt "$thunar_start_line" && "$thunar_start_line" -lt "$acceptance_start_line" ]] ||
  fail "live graphical recovery did not migrate user files, reload Hyprland, then run display, Thunar and acceptance in order"
pass "live recovery migrates stale user files, reloads Hyprland and applies display/Thunar repairs before acceptance"
pass "system acceptance passes, but completion is deferred until the first graphical session"

# Force the su-only escalation route. The invoking desktop user's numeric
# identity must reach root helpers, especially the filesystem mount planner.
SU_HOME="$TMP/su-home"
SU_FIXTURE="$SU_HOME/sddm"
SU_FIXTURE_THEME="$SU_FIXTURE/themes/cronos"
SU_FIXTURE_CONFIG="$SU_FIXTURE/etc/sddm.conf.d/50-cronos-theme.conf"
mkdir -p "$SU_HOME"
env "HOME=$SU_HOME" "XDG_STATE_HOME=$SU_HOME/.local/state" "PATH=$BIN:$PATH" \
  "CRONOS_INSTALLER_TEST_MODE=1" "CRONOS_TEST_LOG=$TMP/su-calls.log" \
  "CRONOS_INSTALLER_SDDM_THEME=$SU_FIXTURE_THEME" \
  "CRONOS_INSTALLER_SDDM_CONFIG=$SU_FIXTURE_CONFIG" \
  "CRONOS_TEST_SUDO_UNAVAILABLE=1" "CRONOS_INSTALLER_APPROVED=1" \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/su-resume.log"
desktop_user="$(id -un)"
desktop_uid="$(id -u)"
desktop_gid="$(id -g)"
grep -Fqx "IDENTITY:$desktop_user:$desktop_uid:$desktop_gid" "$TMP/su-calls.log" ||
  fail "su fallback did not pass the desktop user's UID/GID to root stages"
grep -Fq "CALL:configure-storage-mounts.sh:--apply --yes" "$TMP/su-calls.log" ||
  fail "the storage stage did not execute through su fallback"
pass "su fallback preserves the invoking user's UID/GID for FAT/exFAT/NTFS mount planning"


apply_lines="$(grep -n 'CALL:.*:.*--apply' "$LOG" | tail -n 12 | cut -d: -f1)"
last_apply="$(printf '%s\n' "$apply_lines" | tail -n 1)"
sddm_access_line="$(grep -n 'CALL:repair-sddm-access.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_theme_line="$(grep -n 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_preview_line="$(grep -n 'CALL:enable-sddm.sh:--dry-run' "$LOG" | tail -n 1 | cut -d: -f1)"
sddm_enable_line="$(grep -n 'CALL:enable-sddm.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$sddm_access_line" && "$sddm_theme_line" -lt "$sddm_access_line" &&
   "$sddm_access_line" -lt "$sddm_preview_line" && "$sddm_preview_line" -lt "$sddm_enable_line" ]] ||
  fail "SDDM path-access repair did not run after theme installation and before SDDM validation/application"
[[ "$((sddm_preview_line - sddm_access_line))" -le 2 ]] ||
  fail "SDDM permission repair was not immediately before the enablement preview"
pass "SDDM directory and drop-in accessibility is repaired immediately before enablement preview"



repair_line="$(grep -n 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" | tail -n 1 | cut -d: -f1)"
[[ -n "$repair_line" && "$repair_line" == "$last_apply" ]] ||
  fail "graphical boot repair was not the final applied component"
pass "resume enables SDDM, then repairs and verifies graphical boot as the final stage"

# A user-home completion marker may survive an Arch reinstall while the
# system-owned SDDM files are lost. The installer must detect and restore them.
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the successful SDDM stage did not create its managed fixture"
rm -f -- "$SDDM_FIXTURE_CONFIG"
: > "$LOG"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/stale-sddm-marker.log"
grep -Fq 'Discarded a stale SDDM theme completion marker' "$TMP/stale-sddm-marker.log" ||
  fail "a stale SDDM theme marker was not invalidated"
grep -Fq 'CALL:install-sddm-theme.sh:--dry-run' "$LOG" ||
  fail "missing SDDM files were not included in the preflight preview"
grep -Fq 'CALL:install-sddm-theme.sh:--apply --yes' "$LOG" ||
  fail "the missing SDDM theme was not restored during resume"
grep -Fq 'CALL:enable-sddm.sh:--dry-run' "$LOG" ||
  fail "SDDM enablement was not revalidated after theme restoration"
[[ -f "$SDDM_FIXTURE_CONFIG" && -f "$SDDM_FIXTURE_THEME/.cronos-managed" ]] ||
  fail "the SDDM theme/configuration was not restored"
pass "stale SDDM completion markers are detected and the missing theme is safely reinstalled"

# Simulate the separate first-login acceptance service: only that service may
# create the final marker, after the live graphical checks pass.
install -d -m 0700 "$STATE"
install -m 0600 /dev/null "$STATE/complete.done"

before_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
env "${BASE_ENV[@]}" CRONOS_INSTALLER_APPROVED=1 \
  bash "$REPO/scripts/install-cronos.sh" --apply --yes > "$TMP/repeat.log"
after_count="$(grep -c 'CALL:.*:.*--apply' "$LOG")"
[[ "$after_count" -eq $((before_count + 3)) ]] || fail "completed installer did not run targeted user-config, runtime-package and graphical repairs"
grep -Fq 'CALL:install-runtime-requirements.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not verify runtime requirements" 
grep -Fq 'GRAPHICAL:systemctl:start cronos-acceptance-session.service' "$LOG" ||
  fail "completed installation did not revalidate the live graphical session after user-config repair"
grep -Fq 'complete-stage marker' "$TMP/repeat.log" ||
  fail "completed repeat did not report existing completion"
grep -Fq 'CALL:deploy-user-config.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not restore missing user defaults"
grep -Fq 'CALL:repair-graphical-boot.sh:--apply --yes' "$LOG" ||
  fail "completed installation did not run the safe graphical repair"
pass "completed installations run only the targeted user-config and graphical-boot repairs"

printf '\nCronos installer orchestration tests: PASS\n'
