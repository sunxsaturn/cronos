#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_INSTALLER_TEST_MODE:-0}"

fail() { printf 'cronos installer: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos installer: %s\n' "$*"; }

usage() {
  cat <<'USAGE'
Usage: scripts/install-cronos.sh [--dry-run | --apply [--yes]]

The default is a read-only preview. --apply requests one explicit approval,
then performs the staged Cronos installation on a fresh minimal Arch system.
--apply --yes is reserved for a trusted parent installer that already
obtained explicit approval (CRONOS_INSTALLER_APPROVED=1).

The installer records completed stages beneath the user's private state
directory so a failed run can resume. It never reboots automatically.
USAGE
}

while (($#)); do
  case "$1" in
    --dry-run) MODE="dry-run"; shift ;;
    --apply) MODE="apply"; shift ;;
    --yes) CONFIRM_YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1 (try --help)" ;;
  esac
done
[[ "$MODE" == "apply" || "$CONFIRM_YES" -eq 0 ]] || fail "--yes is valid only with --apply."
[[ "$TEST_MODE" == "0" || "$TEST_MODE" == "1" ]] || fail "the test-mode flag is invalid."
SOURCE_REVISION="${CRONOS_SOURCE_REVISION:-}"
if [[ "$TEST_MODE" == "1" ]]; then
  SOURCE_REVISION="${SOURCE_REVISION:-test-fixture}"
else
  [[ "$SOURCE_REVISION" =~ ^[0-9a-f]{40}$ ]] ||
    fail "a verified 40-character source revision is required; invoke Cronos through the public installer."
fi
if [[ "$CONFIRM_YES" -eq 1 && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for a trusted parent installer after explicit approval."
fi

[[ "$EUID" -ne 0 ]] || fail "run as the intended desktop user, not root."
[[ -n "${HOME:-}" && -d "$HOME" ]] || fail "HOME must exist."
for command_name in bash realpath findmnt flock install mkdir chmod tee dirname; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done
if ! command -v sudo >/dev/null 2>&1 && ! command -v su >/dev/null 2>&1; then
  fail "neither sudo nor su is available; Cronos needs an existing root-authentication path to install its own dependencies."
fi

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
for required in install-packages.sh configure-timeshift.sh create-install-snapshot.sh configure-base-services.sh configure-storage-mounts.sh \
  configure-firewall.sh install-sddm-theme.sh enable-sddm.sh deploy-user-config.sh \
  configure-dms-session.sh install-flatpak-fallbacks.sh accept-cronos.sh normalize-pacman-conf.sh seed-dms-settings.py repair-graphical-boot.sh repair-sddm-access.sh install-runtime-requirements.sh repair-user-session.sh configure-display.sh migrate-user-bindings.py migrate-focus-follows-mouse.py configure-focus-follows-mouse.py; do
  [[ -f "$ROOT/scripts/$required" && ! -L "$ROOT/scripts/$required" ]] ||
    fail "required Cronos installer component is missing or unsafe: $required"
done
if [[ "$TEST_MODE" != "1" ]]; then
  [[ -f "$ROOT/.cronos-source-revision" && ! -L "$ROOT/.cronos-source-revision" ]] ||
    fail "the extracted source revision marker is missing or unsafe."
  [[ "$(<"$ROOT/.cronos-source-revision")" == "$SOURCE_REVISION" ]] ||
    fail "the extracted source revision does not match the verified installer revision."
fi

if [[ "$TEST_MODE" != "1" ]]; then
  [[ -r /etc/os-release ]] || fail "cannot verify the operating system."
  # shellcheck disable=SC1091
  source /etc/os-release
  [[ "${ID:-}" == "arch" ]] || fail "Cronos supports Arch Linux only."
  [[ "$(uname -m)" == "x86_64" ]] || fail "Cronos supports Arch Linux x86_64 only."
  root_fstype="$(findmnt -n -o FSTYPE -T / 2>/dev/null)" ||
    fail "cannot identify the root filesystem."
  [[ "$root_fstype" == "ext4" ]] ||
    fail "the current Timeshift and update policy requires an ext4 root filesystem; found '$root_fstype'."
  [[ -d /sys/bus/pci/devices ]] || fail "PCI sysfs is unavailable; AMD graphics cannot be verified."
  amd_gpu=0
  for device in /sys/bus/pci/devices/*; do
    [[ -r "$device/vendor" && -r "$device/class" ]] || continue
    if [[ "$(<"$device/vendor")" == "0x1002" && "$(<"$device/class")" == 0x03* ]]; then
      amd_gpu=1
      break
    fi
  done
  [[ "$amd_gpu" -eq 1 ]] || fail "no AMD display controller was detected; this Cronos profile is AMD-only."
fi

HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="${XDG_STATE_HOME:-$HOME_REAL/.local/state}"
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in
  "$HOME_REAL/"*) ;;
  *) fail "XDG_STATE_HOME resolves outside HOME and was refused." ;;
esac
STATE_DIR="$STATE_REAL/cronos/installer"
MARKER_DIR="$STATE_DIR/completed"
REVISION_FILE="$STATE_DIR/source-revision"
LOG_FILE="$STATE_DIR/install.log"
LOCK_FILE="$STATE_DIR/install.lock"
for path in "$STATE_REAL/cronos" "$STATE_DIR" "$MARKER_DIR"; do
  [[ ! -L "$path" ]] || fail "installer state path is a symlink and was preserved: $path"
done
if [[ -e "$REVISION_FILE" || -L "$REVISION_FILE" ]]; then
  [[ -f "$REVISION_FILE" && ! -L "$REVISION_FILE" ]] ||
    fail "the stored installer source revision is not a regular file; it was preserved."
  stored_revision="$(<"$REVISION_FILE")"
  if [[ "$stored_revision" != "$SOURCE_REVISION" ]]; then
    # A source revision may advance only after every system/user deployment
    # stage has a regular completion marker. This permits the public one-line
    # installer to deliver safe maintenance fixes after installation, while
    # still refusing to resume a genuinely partial transaction with new code.
    required_completed_stages=(
      packages timeshift-config pre-desktop-snapshot runtime-packages
      base-services storage firewall sddm-theme user-config dms-session
      flatpak sddm-enable sddm-repair
    )
    fully_deployed=1
    for stage in "${required_completed_stages[@]}"; do
      marker="$MARKER_DIR/$stage.done"
      if [[ ! -f "$marker" || -L "$marker" ]]; then
        fully_deployed=0
        break
      fi
    done
    [[ "$fully_deployed" -eq 1 ]] ||
      fail "this installation was started from source revision '$stored_revision' and has incomplete stages; refusing to resume with '$SOURCE_REVISION'."

    revision_temp="$(mktemp "$STATE_DIR/.source-revision.XXXXXXXX")" ||
      fail "could not stage the verified source-revision update."
    printf '%s\n' "$SOURCE_REVISION" > "$revision_temp"
    chmod 0600 -- "$revision_temp"
    if ! mv -fT -- "$revision_temp" "$REVISION_FILE"; then
      rm -f -- "$revision_temp"
      fail "could not atomically advance the source revision; the previous revision was preserved."
    fi
    say "All installation stages are complete; advanced the managed source revision from '$stored_revision' to '$SOURCE_REVISION' for safe maintenance."
  fi
else
  shopt -s nullglob
  existing_markers=("$MARKER_DIR"/*.done)
  shopt -u nullglob
  (("${#existing_markers[@]}" == 0)) ||
    fail "legacy completion markers have no source-revision binding; refusing an unsafe resume."
fi

is_done() {
  local marker="$MARKER_DIR/$1.done"
  [[ ! -e "$marker" && ! -L "$marker" ]] && return 1
  [[ -f "$marker" && ! -L "$marker" ]] ||
    fail "installer completion marker is not a regular file; it was preserved: $marker"
  return 0
}

# Completion markers can outlive a reinstallation when HOME is kept on a
# separate partition. Never trust the SDDM stage marker without verifying the
# exact managed theme and drop-in that the marker is meant to represent.
SDDM_THEME_DIR="${CRONOS_INSTALLER_SDDM_THEME:-/usr/share/sddm/themes/cronos}"
SDDM_THEME_CONFIG="${CRONOS_INSTALLER_SDDM_CONFIG:-/etc/sddm.conf.d/50-cronos-theme.conf}"
if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$SDDM_THEME_DIR" == "/usr/share/sddm/themes/cronos" &&
     "$SDDM_THEME_CONFIG" == "/etc/sddm.conf.d/50-cronos-theme.conf" ]] ||
    fail "production SDDM verification paths are fixed."
fi

sddm_theme_is_installed() {
  local file
  [[ -d "$SDDM_THEME_DIR" && ! -L "$SDDM_THEME_DIR" ]] || return 1
  [[ -f "$SDDM_THEME_DIR/.cronos-managed" && ! -L "$SDDM_THEME_DIR/.cronos-managed" ]] || return 1
  grep -Fqx 'cronos-sddm-theme-v1' "$SDDM_THEME_DIR/.cronos-managed" || return 1
  for file in Main.qml theme.conf metadata.desktop background.svg; do
    [[ -f "$SDDM_THEME_DIR/$file" && ! -L "$SDDM_THEME_DIR/$file" ]] || return 1
  done
  [[ -f "$SDDM_THEME_CONFIG" && ! -L "$SDDM_THEME_CONFIG" && -r "$SDDM_THEME_CONFIG" ]] || return 1
  grep -Fqx '[Theme]' "$SDDM_THEME_CONFIG" &&
    grep -Fqx 'Current=cronos' "$SDDM_THEME_CONFIG"
}

sddm_theme_stage_done() {
  sddm_theme_is_installed
}

if is_done complete && [[ "$MODE" == "dry-run" ]]; then
  say "the installer already has a complete-stage marker; dry-run makes no changes."
  exit 0
fi

run_preview() {
  local script="$1"
  shift
  say "Preview: $script"
  if [[ "$script" == "configure-timeshift.sh" ]]; then
    # Test fixtures and redirected paths must never leak into a real install preview.
    env -u CRONOS_TIMESHIFT_TEST_MODE \
      -u CRONOS_TIMESHIFT_FINDMNT \
      -u CRONOS_TIMESHIFT_PYTHON \
      -u CRONOS_TIMESHIFT_CONFIG \
      -u CRONOS_TIMESHIFT_DEFAULT_CONFIG \
      -u CRONOS_TIMESHIFT_ROOT_PATH \
      bash "$ROOT/scripts/$script" "$@"
  else
    bash "$ROOT/scripts/$script" "$@"
  fi
}

preview_remaining() {
  local key script
  if ! is_done timeshift-config; then
    if [[ "$TEST_MODE" != "1" && -e /etc/timeshift/timeshift.json && ! -r /etc/timeshift/timeshift.json ]]; then
      say "An existing root-only Timeshift configuration cannot be inspected as the desktop user; its full safety validation will run in the approved root stage."
    else
      run_preview configure-timeshift.sh --dry-run
    fi
    say "After packages and code checks, Cronos will create a verified root-only Timeshift restore point before service or desktop changes."
  elif ! is_done pre-desktop-snapshot; then
    say "The Timeshift configuration is complete; a verified restore point will be created before other system changes."
  fi
  local -a steps=(
    "runtime-packages:install-runtime-requirements.sh"
    "runtime-packages:install-runtime-requirements.sh"
    "base-services:configure-base-services.sh"
    "storage:configure-storage-mounts.sh"
    "firewall:configure-firewall.sh"
    "sddm-theme:install-sddm-theme.sh"
    "user-config:deploy-user-config.sh"
    "flatpak:install-flatpak-fallbacks.sh"
  )
  for entry in "${steps[@]}"; do
    key="${entry%%:*}"
    script="${entry#*:}"
    if [[ "$key" == "sddm-theme" ]]; then
      sddm_theme_stage_done && continue
    else
      is_done "$key" && continue
    fi
    run_preview "$script" --dry-run
  done
  if sddm_theme_is_installed; then
    # Check the final SDDM state even when an old completion marker exists.
    run_preview enable-sddm.sh --dry-run
  else
    say "SDDM enablement preview is deferred until the Cronos theme and configuration are installed."
  fi
}

if [[ "$MODE" == "dry-run" ]]; then
  if is_done packages; then
    say "official package stage is already marked complete."
  else
    run_preview install-packages.sh --dry-run
  fi
  preview_remaining
  say "dry-run complete; no packages, services, mounts, firewall rules, or user files were changed."
  exit 0
fi

if [[ "$CONFIRM_YES" -eq 0 ]]; then
  [[ -t 0 && -t 1 && -r /dev/tty ]] ||
    fail "--apply requires an interactive terminal and explicit confirmation."
  printf '\nThis will full-upgrade Arch and install Cronos, enable NetworkManager/Bluetooth,\n'
  printf 'initialize Timeshift and create a root-only pre-desktop system restore point,\n'
  printf 'prepare eligible local data-disk mounts, apply the default-deny inbound firewall,\n'
  printf 'install the Cronos SDDM theme, deploy the DMS session/configuration, install the\n'
  printf 'two approved per-user Flathub fallbacks, and enable SDDM for the next boot.\n'
  printf 'No drives will be formatted, no personal files backed up, and no reboot started.\n'
  printf 'Continue on this fresh minimal Arch installation? [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no changes were made."; exit 0; }
fi

DESKTOP_USER="$(id -un)"
DESKTOP_UID="$(id -u)"
DESKTOP_GID="$(id -g)"
[[ "$DESKTOP_USER" != root && "$DESKTOP_UID" =~ ^[0-9]+$ && "$DESKTOP_GID" =~ ^[0-9]+$ && "$DESKTOP_UID" -ge 1000 ]] ||
  fail "the invoking account is not a regular desktop user; no system stage was started."
ROOT_ELEVATION=""
if command -v sudo >/dev/null 2>&1 && sudo -v; then
  ROOT_ELEVATION="sudo"
elif command -v su >/dev/null 2>&1; then
  say "Using the system root-password path (su) to bootstrap the sudo package."
  su -c true root || fail "root authentication failed through both sudo and su; no installation stage was started."
  ROOT_ELEVATION="su"
else
  fail "no working privilege-escalation path is available."
fi
mkdir -p -- "$MARKER_DIR"
[[ ! -L "$STATE_DIR" && ! -L "$MARKER_DIR" ]] ||
  fail "installer state directory changed during setup."
chmod 700 -- "$STATE_DIR" "$MARKER_DIR"
[[ ! -L "$LOCK_FILE" ]] || fail "installer lock path is a symlink; it was preserved."
[[ ! -e "$LOG_FILE" && ! -L "$LOG_FILE" ]] || [[ -f "$LOG_FILE" && ! -L "$LOG_FILE" ]] ||
  fail "installer log path is not a regular file; it was preserved."
if [[ ! -e "$LOG_FILE" ]]; then
  install -m 0600 /dev/null "$LOG_FILE"
fi
exec > >(tee -a "$LOG_FILE") 2>&1
exec {lock_fd}>"$LOCK_FILE"
flock -n "$lock_fd" || fail "another Cronos installation is already running."

if [[ ! -e "$REVISION_FILE" ]]; then
  revision_temp="$(mktemp "$STATE_DIR/.source-revision.XXXXXXXX")" ||
    fail "could not stage the immutable installer source revision."
  printf '%s\n' "$SOURCE_REVISION" > "$revision_temp"
  chmod 0600 "$revision_temp"
  ln -- "$revision_temp" "$REVISION_FILE" ||
    { rm -f -- "$revision_temp"; fail "could not record the installer source revision."; }
  rm -f -- "$revision_temp"
fi

mark_done() {
  local marker="$MARKER_DIR/$1.done"
  [[ ! -e "$marker" && ! -L "$marker" ]] ||
    fail "a completion marker appeared during this stage; it was preserved: $marker"
  install -m 0600 /dev/null "$marker"
}

run_root_stage() {
  local key="$1" script="$2"
  shift 2
  if [[ "$key" == "sddm-theme" ]]; then
    if sddm_theme_is_installed; then
      if ! is_done sddm-theme; then
        mark_done sddm-theme
        say "Verified the existing managed SDDM theme and recorded its completion."
      else
        say "SKIP verified completed stage: sddm-theme"
      fi
      return 0
    fi
    # A stale marker must not suppress restoration after a root reinstall.
    if is_done sddm-theme; then
      rm -- "$MARKER_DIR/sddm-theme.done"
      say "Discarded a stale SDDM theme completion marker; the managed theme/configuration is missing."
    fi
    if is_done sddm-enable; then
      rm -- "$MARKER_DIR/sddm-enable.done"
      say "Discarded the dependent SDDM enablement marker so it will be revalidated after theme repair."
    fi
  fi
  if is_done "$key"; then
    say "SKIP completed stage: $key"
    return 0
  fi
  say "Apply system stage: $key"
  if [[ "$ROOT_ELEVATION" == "sudo" ]]; then
    if ! sudo env SUDO_USER="$DESKTOP_USER" SUDO_UID="$DESKTOP_UID" SUDO_GID="$DESKTOP_GID" CRONOS_INSTALLER_APPROVED=1 bash "$ROOT/scripts/$script" "$@"; then
      fail "stage '$key' failed. Completed stages are recorded; fix the reported issue and rerun to resume. Log: $LOG_FILE"
    fi
  else
    local command_text quoted
    printf -v quoted '%q' "$ROOT/scripts/$script"
    command_text="env SUDO_USER=$(printf '%q' "$DESKTOP_USER") SUDO_UID=$(printf '%q' "$DESKTOP_UID") SUDO_GID=$(printf '%q' "$DESKTOP_GID") CRONOS_INSTALLER_APPROVED=1 bash $quoted"
    for argument in "$@"; do
      printf -v quoted '%q' "$argument"
      command_text+=" $quoted"
    done
    if ! su -c "$command_text" root; then
      fail "stage '$key' failed. Completed stages are recorded; fix the reported issue and rerun to resume. Log: $LOG_FILE"
    fi
  fi
  mark_done "$key"
}

run_root_maintenance() {
  local script="$1"
  shift
  say "Apply safe maintenance: $script"
  if [[ "$ROOT_ELEVATION" == "sudo" ]]; then
    sudo env SUDO_USER="$DESKTOP_USER" SUDO_UID="$DESKTOP_UID" SUDO_GID="$DESKTOP_GID" CRONOS_INSTALLER_APPROVED=1 bash "$ROOT/scripts/$script" "$@" ||
      fail "maintenance '$script' failed. Review the displayed service diagnostics and rerun the same public installer."
  else
    local command_text quoted
    printf -v quoted '%q' "$ROOT/scripts/$script"
    command_text="env SUDO_USER=$(printf '%q' "$DESKTOP_USER") SUDO_UID=$(printf '%q' "$DESKTOP_UID") SUDO_GID=$(printf '%q' "$DESKTOP_GID") CRONOS_INSTALLER_APPROVED=1 bash $quoted"
    for argument in "$@"; do
      printf -v quoted '%q' "$argument"
      command_text+=" $quoted"
    done
    su -c "$command_text" root ||
      fail "maintenance '$script' failed. Review the displayed service diagnostics and rerun the same public installer."
  fi
}

run_user_maintenance() {
  local script="$1"
  shift
  say "Apply safe user maintenance: $script"
  CRONOS_INSTALLER_APPROVED=1 bash "$ROOT/scripts/$script" "$@" ||
    fail "user maintenance '$script' failed. Existing non-empty user configuration was preserved; review the reported path and rerun the same public installer."
}

run_user_stage() {
  local key="$1" script="$2"
  shift 2
  if is_done "$key"; then
    say "SKIP completed stage: $key"
    return 0
  fi
  say "Apply user stage: $key"
  if ! env CRONOS_INSTALLER_APPROVED=1 bash "$ROOT/scripts/$script" "$@"; then
    fail "stage '$key' failed. Completed stages are recorded; fix the reported issue and rerun to resume. Log: $LOG_FILE"
  fi
  mark_done "$key"
}


# Reapply the live desktop after safe managed-file migration. This runs only
# inside an already-authenticated Hyprland session; it never restarts SDDM,
# logs out, or reboots. Reset and start the one-shot units in dependency order
# so a previous failed first-login attempt is retried immediately.
run_graphical_session_recovery() {
  if [[ -z "${WAYLAND_DISPLAY:-}" || -z "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
    say "No live Hyprland session detected; graphical repairs remain queued for the next desktop login."
    return 0
  fi
  command -v hyprctl >/dev/null 2>&1 || fail "hyprctl is missing from the live Hyprland session."
  command -v systemctl >/dev/null 2>&1 || fail "systemctl is missing from the live Hyprland session."
  say "Applying backup-first migration of legacy Cronos user-session files."
  CRONOS_INSTALLER_APPROVED=1 bash "$ROOT/scripts/repair-user-session.sh" --apply --yes ||
    fail "the safe user-session migration failed; previous files are backed up and the graphical session was not restarted."
  say "Reloading corrected Cronos user configuration in the active Hyprland session."
  hyprctl reload || fail "Hyprland rejected the migrated configuration; graphical services were not started."
  systemctl --user daemon-reload || fail "could not reload the user systemd manager."
  systemctl --user reset-failed cronos-display-setup.service cronos-thunar-setup.service cronos-acceptance-session.service ||
    fail "could not clear the prior failed first-login service state."
  systemctl --user start cronos-display-setup.service ||
    fail "the one-time monitor setup failed; see its user journal."
  systemctl --user start cronos-thunar-setup.service ||
    fail "Thunar setup failed in the live session; see its user journal."
  systemctl --user start cronos-acceptance-session.service ||
    fail "graphical acceptance failed in the live session; see its user journal."
  say "Monitor setup, Thunar configuration and graphical acceptance completed in the active Hyprland session."
}

if ! is_done packages; then
  run_preview install-packages.sh --dry-run
  run_root_stage packages install-packages.sh --apply --yes
else
  say "SKIP completed stage: packages"
fi

# Run every deterministic test before changing services, storage, firewall,
# SDDM or desktop settings. A failing test prevents the configuration stages.
say "Run automatic pre-deployment acceptance."
if ! bash "$ROOT/scripts/accept-cronos.sh" --automated; then
  fail "automatic code acceptance failed; no later installation stage will run. Fix the failed check and rerun the same public installer."
fi

if is_done complete; then
  say "The system already has a complete-stage marker. Repairing missing Cronos user defaults and graphical boot without replaying completed installation stages."
  run_user_maintenance deploy-user-config.sh --apply --yes
  run_root_maintenance install-runtime-requirements.sh --apply --yes
  # Upgrade managed helper files before DMS setup verifies its own destinations.
  run_user_maintenance repair-user-session.sh --apply --yes
  # Repair the DMS startup block even on completed installations. This is
  # important after an earlier --no-systemd deployment left "dms run" in the
  # compositor config while Cronos also enabled dms.service on the session target.
  run_user_maintenance configure-dms-session.sh
  run_graphical_session_recovery
  run_root_maintenance repair-graphical-boot.sh --apply --yes
  say "The managed SDDM theme metadata, boot target and display-manager state were checked."
  say "Reboot the computer to enter Cronos. The installer will not start the greeter or switch away from this TTY."
  exit 0
fi

# Validate every remaining component after package installation, while keeping
# all later stages unapplied until every read-only check succeeds.
preview_remaining

run_root_stage timeshift-config configure-timeshift.sh --apply --yes
run_root_stage pre-desktop-snapshot create-install-snapshot.sh --apply --yes
run_root_stage runtime-packages install-runtime-requirements.sh --apply --yes
run_root_stage base-services configure-base-services.sh --apply --yes
run_root_stage storage configure-storage-mounts.sh --apply --yes
run_root_stage firewall configure-firewall.sh --apply --yes
run_root_stage sddm-theme install-sddm-theme.sh --apply --yes
if ! is_done sddm-enable; then
  # Repair immediately before the unprivileged validation so it cannot inspect
  # the SDDM drop-in before root-only path permissions are corrected.
  run_root_maintenance repair-sddm-access.sh --apply --yes
  run_preview enable-sddm.sh --dry-run
fi

run_user_stage user-config deploy-user-config.sh --apply --yes
# Recheck the essential user defaults even if a previous completion marker
# exists; the deployment helper only fills missing/empty files and preserves
# non-empty files and symlinks.
run_user_maintenance deploy-user-config.sh --apply --yes
# Migrate existing Cronos-owned helpers with private backups before DMS
# validates that its managed helper destinations are already current.
run_user_maintenance repair-user-session.sh --apply --yes
if is_done dms-session; then
  # A prior release could have deployed DMS's standalone "dms run" hook.
  # Reconcile the session startup even when its original stage marker exists.
  run_user_maintenance configure-dms-session.sh
else
  run_user_stage dms-session configure-dms-session.sh
fi
run_graphical_session_recovery
run_user_stage flatpak install-flatpak-fallbacks.sh --apply --yes
run_root_stage sddm-enable enable-sddm.sh --apply --yes
run_root_stage sddm-repair repair-graphical-boot.sh --apply --yes

# Verify installed packages, services, fstab, SDDM, Flatpak and session wiring.
if ! bash "$ROOT/scripts/accept-cronos.sh" --install; then
  fail "post-install system acceptance failed. Completed stages are retained; rerun the same public installer after reviewing the log."
fi

say "system acceptance passed."
say "First-login graphical acceptance runs automatically inside Hyprland."
say "Cronos is marked complete only after that graphical acceptance passes."
say "SDDM is enabled and graphical.target is selected; the current TTY session remains open."
say "Reboot the computer to enter Cronos. The installer does not start the greeter, log out, or switch sessions."
say "A verified root-only Timeshift restore point is available before desktop configuration; use Timeshift only for a user-directed system restore."
say "Installation log: $LOG_FILE"
