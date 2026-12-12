#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
MODE="install"
if (($#)); then
  case "$1" in
    --automated) MODE="automated" ;;
    --install) MODE="install" ;;
    --session) MODE="session" ;;
    -h|--help) printf 'Usage: accept-cronos.sh [--automated|--install|--session]\n'; exit 0 ;;
    *) printf 'cronos acceptance: unknown mode: %s\n' "$1" >&2; exit 2 ;;
  esac
fi
fail(){ printf 'cronos acceptance: FAIL: %s\n' "$*" >&2; exit 1; }
pass(){ printf 'cronos acceptance: PASS: %s\n' "$*"; }
note(){ printf 'cronos acceptance: %s\n' "$*"; }
SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

automated() {
  # The parent installer carries this capability only for approved stages.
  # Never leak it into regression tests that verify unapproved actions fail closed.
  unset CRONOS_INSTALLER_APPROVED
  # The pinned production revision is not a fixture input for isolated tests.
  unset CRONOS_SOURCE_REVISION
  command -v python >/dev/null 2>&1 || fail "Python is not installed."
  bash -n "$ROOT/install.sh" "$ROOT/scripts/"*.sh "$ROOT/tests/"*.sh
  python - "$ROOT/scripts/configure-storage-mounts.py" <<'PY'
import ast
import pathlib
import sys
ast.parse(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
PY
  bash "$ROOT/tests/check-policy.sh"
  count=0
  for test_file in "$ROOT"/tests/test-*.sh; do
    [[ -f "$test_file" && ! -L "$test_file" ]] || fail "invalid test file: $test_file"
    note "Running $(basename -- "$test_file")"
    bash "$test_file"
    count=$((count + 1))
  done
  ((count > 0)) || fail "no test scripts were discovered."
  if command -v lua5.4 >/dev/null 2>&1; then
    for lua_file in "$ROOT"/config/hypr/dms/*.lua "$ROOT/config/swayimg/init.lua"; do
      [[ -f "$lua_file" ]] || continue
      LUA_CHECK_FILE="$lua_file" lua5.4 -e 'assert(loadfile(os.getenv("LUA_CHECK_FILE")))'
    done
    lua5.4 "$ROOT/tests/test-swayimg-config.lua" "$ROOT/config/swayimg/init.lua"
  else
    note "Lua 5.4 is not installed; runtime Lua checks are deferred to the live session."
  fi
  if command -v shellcheck >/dev/null 2>&1; then
    shellcheck "$ROOT/install.sh" "$ROOT/scripts/"*.sh "$ROOT/tests/"*.sh
  else
    note "ShellCheck unavailable; Bash syntax and tests still passed."
  fi
  pass "all $count automated repository tests passed."
}

save_report() {
  python - "$ACCEPT_DIR/$1.json" "$MODE" <<'PY'
import json, os, sys
path, mode = sys.argv[1:3]
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as stream:
    json.dump({"project":"cronos","mode":mode,"status":"passed","automatic":True}, stream, indent=2)
    stream.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

system_acceptance() {
  [[ -r /etc/os-release ]] || fail "OS metadata is unavailable."
  # shellcheck disable=SC1091
  source /etc/os-release
  [[ "$ID" == arch && "$(uname -m)" == x86_64 ]] || fail "installed OS must be Arch Linux x86_64."
  [[ "$(findmnt -n -o FSTYPE -T /)" == ext4 ]] || fail "root filesystem is not ext4."
  amd=0
  for device in /sys/bus/pci/devices/*; do
    [[ -r "$device/vendor" && -r "$device/class" ]] || continue
    vendor="$(cat "$device/vendor")"
    class="$(cat "$device/class")"
    if [[ "$vendor" == 0x1002 && "$class" == 0x03* ]]; then amd=1; break; fi
  done
  [[ "$amd" -eq 1 ]] || fail "no AMD display controller detected."
  [[ "$(pacman-conf --repo-list)" == $'core\nextra\nmultilib' ]] || fail "repositories are not exactly official core/extra/multilib."

  checked=0
  for manifest in "$ROOT"/manifests/*.tsv; do
    [[ "$(basename -- "$manifest")" != flatpak.tsv ]] || continue
    while IFS=$'\t' read -r package repository status purpose || [[ -n "$package" ]]; do
      [[ -n "$package" && "$package" != package && "$package" != \#* ]] || continue
      [[ "$status" == required || "$status" == conditional ]] || continue
      pacman -Q "$package" >/dev/null 2>&1 || fail "required package missing: $package"
      checked=$((checked + 1))
    done < "$manifest"
  done
  ((checked > 0)) || fail "no native packages checked."
  pass "verified $checked required and conditional Arch packages."

  for unit in NetworkManager.service bluetooth.service cronos-firewall.service; do
    systemctl is-enabled --quiet "$unit" || fail "$unit is not enabled."
    systemctl is-active --quiet "$unit" || fail "$unit is not active."
  done
  systemctl is-enabled --quiet sddm.service || fail "SDDM is not enabled."
  [[ "$(systemctl get-default)" == graphical.target ]] || fail "graphical.target is not the default."
  sudo /usr/bin/nft list table inet cronos_filter >/dev/null 2>&1 ||
    fail "the Cronos nftables table could not be verified with administrator privileges; it may be missing/inactive or administrator inspection was denied."
  # Verify fstab with administrator access so device and mountpoint checks are complete.
  # Preserve diagnostics: a real invalid entry must remain a hard failure and be actionable.
  if ! fstab_report="$(sudo /usr/bin/findmnt --verify --verbose --tab-file /etc/fstab 2>&1)"; then
    fail "fstab validation failed: ${fstab_report:-findmnt returned a failure without diagnostics.}"
  fi
  pass "fstab entries verified."
  STATE_BASE="$HOME/.local/state"
  if [[ -n "${XDG_STATE_HOME:-}" ]]; then STATE_BASE="$XDG_STATE_HOME"; fi
  [[ -f "$STATE_BASE/cronos/installer/completed/pre-desktop-snapshot.done" &&
     ! -L "$STATE_BASE/cronos/installer/completed/pre-desktop-snapshot.done" ]] ||
    fail "the verified pre-desktop Timeshift snapshot stage is not recorded."
  [[ -f /etc/sddm.conf.d/50-cronos-theme.conf && ! -L /etc/sddm.conf.d/50-cronos-theme.conf ]] ||
    fail "Cronos SDDM drop-in is missing or unsafe."
  grep -Fqx '[Theme]' /etc/sddm.conf.d/50-cronos-theme.conf || fail "SDDM theme section missing."
  grep -Fqx 'Current=cronos' /etc/sddm.conf.d/50-cronos-theme.conf || fail "Cronos SDDM theme is not selected."
  [[ -f /usr/share/sddm/themes/cronos/Main.qml ]] || fail "Cronos SDDM QML entry point is missing."
  HYPRLAND_SESSION_ENTRY="/usr/share/wayland-sessions/hyprland.desktop"
  [[ -s "$HYPRLAND_SESSION_ENTRY" && ! -L "$HYPRLAND_SESSION_ENTRY" ]] ||
    fail "SDDM's Hyprland Wayland session entry is missing; automatic graphical login cannot start Hyprland."

  USER_CONFIG="$HOME/.config"
  if printenv XDG_CONFIG_HOME >/dev/null 2>&1; then
    candidate="$(printenv XDG_CONFIG_HOME)"
    [[ -z "$candidate" ]] || USER_CONFIG="$candidate"
  fi
  WANTS="$USER_CONFIG/systemd/user/hyprland-session.target.wants"
  [[ -L "$WANTS/dms.service" ]] || fail "DMS is not linked to Hyprland's session target."
  for unit in cronos-dms-safety-defaults.service cronos-display-setup.service cronos-thunar-setup.service cronos-acceptance-session.service; do
    [[ -L "$WANTS/$unit" ]] || fail "$unit is not enabled for Hyprland."
  done
  systemctl --user show dms.service --property=LoadState --value 2>/dev/null | grep -Fxq loaded ||
    fail "DMS user service is not loaded."
  HYPRLAND_LUA="$USER_CONFIG/hypr/hyprland.lua"
  [[ -f "$HYPRLAND_LUA" && ! -L "$HYPRLAND_LUA" ]] ||
    fail "the DMS-managed Hyprland Lua configuration is missing or unsafe."
  grep -Fq 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")' "$HYPRLAND_LUA" ||
    fail "Hyprland does not import its graphical environment into the systemd user manager."
  if grep -Fq 'hl.exec_cmd("systemctl --user start hyprland-session.target")' "$HYPRLAND_LUA"; then
    fail "the obsolete manual session-target start remains; Hyprland 0.57+ starts this target itself."
  fi
  if grep -Fq 'hl.exec_cmd("dms run")' "$HYPRLAND_LUA"; then
    fail "the obsolete standalone DMS launch hook remains alongside dms.service."
  fi
  [[ -f "$USER_CONFIG/hypr/dms/binds-user.lua" ]] ||
    fail "DMS/Hyprland user configuration is incomplete."
  [[ -x "$HOME/.local/bin/cronos-screenshot" && -x "$HOME/.local/bin/cronos-acceptance" && -x "$HOME/.local/bin/cronos-display-setup" ]] ||
    fail "required Cronos user helpers are missing."
  [[ -x "$HOME/.local/libexec/cronos/configure-thunar.sh" ]] || fail "Thunar first-session helper is missing."
  login_shell="$(getent passwd "$(id -un)" | awk -F: '{print $7}')"
  [[ "$login_shell" == /usr/bin/zsh ]] || fail "desktop user's login shell is not Zsh."
  [[ -s "$HOME/.zshrc" ]] || fail "Cronos Zsh startup configuration is missing; the desktop shell would launch the first-run setup prompt."

  apps="$(flatpak list --user --app --columns=application)" || fail "cannot inspect per-user Flatpak apps."
  while IFS=$'\t' read -r app_id remote status purpose || [[ -n "$app_id" ]]; do
    [[ -n "$app_id" && "$app_id" != package && "$app_id" != \#* ]] || continue
    grep -Fxq "$app_id" <<< "$apps" || fail "approved Flatpak app missing: $app_id"
  done < "$ROOT/manifests/flatpak.tsv"
  save_report install
  pass "system acceptance passed; graphical acceptance is queued for first Hyprland login."
}

session_acceptance() {
  [[ "$EUID" -ne 0 ]] || fail "must run as the desktop user."
  wayland="$(printenv WAYLAND_DISPLAY 2>/dev/null || true)"
  instance="$(printenv HYPRLAND_INSTANCE_SIGNATURE 2>/dev/null || true)"
  [[ -n "$wayland" && -n "$instance" ]] || fail "not running inside a live Hyprland session."
  for cmd in hyprctl dms systemctl pgrep wpctl xfconf-query python powerprofilesctl sleep; do
    command -v "$cmd" >/dev/null 2>&1 || fail "session command missing: $cmd"
  done
  errors="$(hyprctl configerrors 2>&1)" || fail "hyprctl configerrors failed: $errors"
  if [[ -n "$errors" ]] && ! grep -Eiq 'no config errors|no errors' <<< "$errors"; then
    fail "Hyprland reported configuration errors: $errors"
  fi
  focus_option="$(hyprctl getoption input:follow_mouse 2>&1)" ||
    fail "could not inspect the active focus-follows-mouse setting: $focus_option"
  grep -Eq '(^|[[:space:]])int:[[:space:]]*1([[:space:]]|$)' <<< "$focus_option" ||
    fail "focus-follows-mouse is not active (input:follow_mouse must be 1; got: $focus_option)."
  keyboard_layout="$(hyprctl getoption input:kb_layout 2>&1)" ||
    fail "could not inspect the active keyboard layout: $keyboard_layout"
  grep -Eq 'str:[[:space:]]*"?us"?([[:space:]]|$)' <<< "$keyboard_layout" ||
    fail "US keyboard layout is not active (input:kb_layout must be us; got: $keyboard_layout)."
  keyboard_variant="$(hyprctl getoption input:kb_variant 2>&1)" ||
    fail "could not inspect the active keyboard variant: $keyboard_variant"
  grep -Eq 'str:[[:space:]]*"?intl"?([[:space:]]|$)' <<< "$keyboard_variant" ||
    fail "US-International dead-key variant is not active (input:kb_variant must be intl; got: $keyboard_variant)."
  monitors="$(hyprctl -j monitors 2>&1)" || fail "could not inspect monitors: $monitors"
  python - "$monitors" <<'PY'
import json, sys
monitors = json.loads(sys.argv[1])
if not isinstance(monitors, list) or not monitors:
    raise SystemExit("Hyprland has no active monitor.")
for item in monitors:
    if not isinstance(item, dict) or not item.get("name") or int(item.get("width", 0)) < 1 or int(item.get("height", 0)) < 1:
        raise SystemExit("Hyprland returned an invalid active monitor.")
PY
  HYPRLAND_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hyprland.lua"
  [[ -f "$HYPRLAND_CONFIG" && ! -L "$HYPRLAND_CONFIG" ]] ||
    fail "the DMS-managed Hyprland Lua configuration is missing or unsafe."
  grep -Fq 'require("dms.input")' "$HYPRLAND_CONFIG" ||
    fail "the active Hyprland config does not load the DMS input module."
  grep -Fq 'require("dms.windowrules")' "$HYPRLAND_CONFIG" ||
    fail "the active Hyprland config does not load the DMS window-rules module."
  grep -Fq 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")' "$HYPRLAND_CONFIG" ||
    fail "Hyprland does not import its graphical environment into the systemd user manager."
  if grep -Fq 'hl.exec_cmd("systemctl --user start hyprland-session.target")' "$HYPRLAND_CONFIG" ||
     grep -Fq 'hl.exec_cmd("dms run")' "$HYPRLAND_CONFIG"; then
    fail "a duplicate DMS or Hyprland session-target launch hook remains."
  fi
  systemctl --user is-active --quiet dms.service || fail "DMS is not active."
  imported_environment="$(systemctl --user show-environment 2>&1)" ||
    fail "could not inspect the systemd user-session environment."
  grep -Fqx "WAYLAND_DISPLAY=$wayland" <<< "$imported_environment" ||
    fail "WAYLAND_DISPLAY was not imported into the systemd user manager."
  grep -Fqx "HYPRLAND_INSTANCE_SIGNATURE=$instance" <<< "$imported_environment" ||
    fail "HYPRLAND_INSTANCE_SIGNATURE was not imported into the systemd user manager."
  systemctl --user show cronos-dms-safety-defaults.service --property=Result --value 2>/dev/null |
    grep -Fxq success || fail "DMS no-idle safety configuration failed."
  systemctl --user show cronos-display-setup.service --property=Result --value 2>/dev/null |
    grep -Fxq success || fail "the first-login highest-resolution/highest-refresh monitor setup failed."
  systemctl --user show cronos-thunar-setup.service --property=Result --value 2>/dev/null |
    grep -Fxq success || fail "Thunar first-session configuration failed."
  dms ipc call settings tabs >/dev/null 2>&1 || fail "DMS IPC is not responding."
  for key in acMonitorTimeout acLockTimeout acSuspendTimeout acPostLockMonitorTimeout batteryMonitorTimeout batteryLockTimeout batterySuspendTimeout batteryPostLockMonitorTimeout; do
    value="$(dms ipc call settings get "$key" 2>&1)" || fail "could not read DMS safety setting $key."
    [[ "$value" == 0 ]] || fail "DMS $key is $value; it must be 0."
  done
  for key in updaterAllowAUR updaterIncludeFlatpak fadeToDpmsEnabled lockBeforeSuspend; do
    value="$(dms ipc call settings get "$key" 2>&1)" || fail "could not read DMS setting $key."
    [[ "$value" == false ]] || fail "DMS $key is $value; it must be false."
  done
  power_profiles="$(powerprofilesctl list 2>&1)" || fail "could not inspect supported power profiles."
  if grep -Eiq '^[[:space:]]*[*]?[[:space:]]*performance([[:space:]]*:|[[:space:]]*$)' <<< "$power_profiles"; then
    selected_profile="$(powerprofilesctl get 2>&1)" || fail "could not verify the selected power profile."
    [[ "$selected_profile" == "performance" ]] ||
      fail "the platform advertises performance mode but the active profile is '$selected_profile'."
  else
    note "the platform does not expose a performance profile; no unsupported CPU policy was forced."
  fi
  if pgrep -x hypridle >/dev/null 2>&1; then fail "hypridle is running."; fi
  if pgrep -x swayidle >/dev/null 2>&1; then fail "swayidle is running."; fi
  systemctl --user is-active --quiet pipewire.service || fail "PipeWire is not active."
  systemctl --user is-active --quiet wireplumber.service || fail "WirePlumber is not active."
  wpctl status >/dev/null 2>&1 || fail "PipeWire audio IPC failed."

  binds="$(hyprctl binds 2>&1)" || fail "could not inspect keybindings."
  for key in XF86AudioPrev XF86AudioPlay XF86AudioNext XF86AudioMute XF86AudioLowerVolume XF86AudioRaiseVolume; do
    grep -Fq "$key" <<< "$binds" || fail "media binding is not loaded: $key"
  done
  grep -Eiq 'PRINT|Print' <<< "$binds" || fail "region screenshot binding is not loaded."
  read_xfconf_property() {
    local channel="$1" property="$2" value attempt
    # Xfconf's D-Bus activation can lag the Thunar setup oneshot briefly.
    # Retry property reads for up to ten seconds before failing acceptance.
    for ((attempt = 1; attempt <= 10; attempt++)); do
      if value="$(xfconf-query --channel "$channel" --property "$property" 2>/dev/null)" &&
         [[ -n "$value" ]]; then
        printf '%s' "$value"
        return 0
      fi
      sleep 1
    done
    return 1
  }
  view="$(read_xfconf_property thunar /last-view)" ||
    fail "Thunar Xfconf preferences remained unavailable after waiting for the user D-Bus service."
  [[ "$view" == ThunarDetailsView ]] || fail "Thunar detailed view preference is incorrect."
  automount="$(read_xfconf_property thunar-volman /automount-drives/enabled)" ||
    fail "Thunar Volman settings remained unavailable after waiting for the user D-Bus service."
  [[ "$automount" == true ]] || fail "Thunar drive automount is not enabled."

  mkdir -p -- "$MARKER_DIR"
  chmod 700 -- "$MARKER_DIR"
  if [[ -e "$MARKER_DIR/complete.done" || -L "$MARKER_DIR/complete.done" ]]; then
    [[ -f "$MARKER_DIR/complete.done" && ! -L "$MARKER_DIR/complete.done" ]] ||
      fail "the completion marker exists but is not a regular file; it was preserved."
  else
    install -m 0600 /dev/null "$MARKER_DIR/complete.done"
  fi
  save_report session
  pass "automatic first-login graphical acceptance passed; Cronos is marked complete."
}

if [[ "$MODE" == automated ]]; then automated; exit 0; fi
command -v realpath >/dev/null 2>&1 || fail "realpath is required."
command -v tee >/dev/null 2>&1 || fail "tee is required."
command -v python >/dev/null 2>&1 || fail "Python is required."
HOME_REAL="$(realpath -e -- "$HOME")"
STATE_BASE="$HOME_REAL/.local/state"
if printenv XDG_STATE_HOME >/dev/null 2>&1; then candidate="$(printenv XDG_STATE_HOME)"; [[ -z "$candidate" ]] || STATE_BASE="$candidate"; fi
STATE_REAL="$(realpath -m -- "$STATE_BASE")"
case "$STATE_REAL/" in "$HOME_REAL/"*) ;; *) fail "XDG_STATE_HOME resolves outside HOME."; esac
STATE_ROOT="$STATE_REAL/cronos"
ACCEPT_DIR="$STATE_ROOT/acceptance"
INSTALLER_DIR="$STATE_ROOT/installer"
MARKER_DIR="$INSTALLER_DIR/completed"
[[ ! -L "$STATE_ROOT" && ! -L "$ACCEPT_DIR" && ! -L "$INSTALLER_DIR" && ! -L "$MARKER_DIR" ]] || fail "Cronos acceptance state contains a symlink."
mkdir -p -- "$ACCEPT_DIR"
chmod 700 -- "$STATE_ROOT" "$ACCEPT_DIR"
LOG_FILE="$ACCEPT_DIR/acceptance.log"
: >> "$LOG_FILE"
chmod 600 -- "$LOG_FILE"
exec > >(tee -a "$LOG_FILE") 2>&1
if [[ "$MODE" == install ]]; then system_acceptance; else session_acceptance; fi
