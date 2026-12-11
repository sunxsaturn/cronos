#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

MODE="dry-run"
CONFIRM_YES=0
TEST_MODE="${CRONOS_SDDM_THEME_TEST_MODE:-0}"
fail() { printf 'cronos SDDM theme setup: ERROR: %s\n' "$*" >&2; exit 1; }
say() { printf 'cronos SDDM theme setup: %s\n' "$*"; }
usage() {
  cat <<'USAGE'
Usage: scripts/install-sddm-theme.sh [--dry-run | --apply [--yes]]

Preview is the default. --apply installs the Cronos Qt6 SDDM theme and creates
one configuration drop-in only when no existing Current= theme choice is
present. A complete, byte-for-byte verified Cronos-managed theme may have its
missing drop-in restored; unmanaged or modified theme directories are preserved.

--yes is reserved for a previously approved installer transaction.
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
if [[ "$CONFIRM_YES" -eq 1 && "$TEST_MODE" != "1" && "${CRONOS_INSTALLER_APPROVED:-0}" != "1" ]]; then
  fail "--yes is reserved for the top-level installer after explicit user approval."
fi


ROOT="$(cd -- "$(dirname -- "$0")/.." && pwd)"
THEME_SOURCE="${CRONOS_SDDM_THEME_SOURCE:-$ROOT/config/sddm/cronos}"
THEME_PARENT="${CRONOS_SDDM_THEME_PARENT:-/usr/share/sddm/themes}"
THEME_DIR="${CRONOS_SDDM_THEME_DIR:-$THEME_PARENT/cronos}"
MAIN_CONFIG="${CRONOS_SDDM_MAIN_CONFIG:-/etc/sddm.conf}"
CONFIG_DIR="${CRONOS_SDDM_CONFIG_DIR:-/etc/sddm.conf.d}"
CONFIG_FILE="${CRONOS_SDDM_CONFIG_FILE:-$CONFIG_DIR/50-cronos-theme.conf}"
GREETER="${CRONOS_SDDM_GREETER:-/usr/bin/sddm-greeter-qt6}"
COMPONENTS="${CRONOS_SDDM_COMPONENTS:-/usr/lib/qt6/qml/SddmComponents/qmldir}"

if [[ "$TEST_MODE" != "1" ]]; then
  [[ "$THEME_SOURCE" == "$ROOT/config/sddm/cronos" &&
     "$THEME_PARENT" == "/usr/share/sddm/themes" &&
     "$THEME_DIR" == "/usr/share/sddm/themes/cronos" &&
     "$MAIN_CONFIG" == "/etc/sddm.conf" &&
     "$CONFIG_DIR" == "/etc/sddm.conf.d" &&
     "$CONFIG_FILE" == "/etc/sddm.conf.d/50-cronos-theme.conf" &&
     "$GREETER" == "/usr/bin/sddm-greeter-qt6" &&
     "$COMPONENTS" == "/usr/lib/qt6/qml/SddmComponents/qmldir" ]] ||
    fail "production SDDM theme paths and greeter are fixed."
fi

for command_name in realpath grep find mktemp cp chown chmod install ln rm mkdir mv sha256sum stat cmp; do
  command -v "$command_name" >/dev/null 2>&1 || fail "required command '$command_name' is missing."
done
[[ -d "$THEME_SOURCE" && ! -L "$THEME_SOURCE" ]] || fail "the Cronos theme source directory is missing or is a symlink."
for required in Main.qml theme.conf metadata.desktop background.svg; do
  [[ -f "$THEME_SOURCE/$required" && ! -L "$THEME_SOURCE/$required" ]] ||
    fail "required theme file is missing or unsafe: $required"
done
grep -Fq 'sddm.login(' "$THEME_SOURCE/Main.qml" || fail "the theme is missing its SDDM login action."
grep -Fqx 'QtVersion=6' "$THEME_SOURCE/metadata.desktop" ||
  fail "the Cronos theme metadata must explicitly select the installed Qt 6 greeter."
grep -Fq 'background=/var/lib/cronos/sddm/background' "$THEME_SOURCE/theme.conf" ||
  fail "the theme does not use the managed wallpaper snapshot path."

if [[ -z "$GREETER" ]]; then
  GREETER="$(command -v sddm-greeter-qt6 2>/dev/null || true)"
fi
[[ -n "$GREETER" && -x "$GREETER" ]] || fail "the SDDM Qt6 greeter is not installed."
[[ -f "$COMPONENTS" && ! -L "$COMPONENTS" ]] || fail "the Qt6 SDDM components are not installed at $COMPONENTS."

[[ "$THEME_PARENT" == /* && "$THEME_DIR" == /* && "$CONFIG_DIR" == /* && "$CONFIG_FILE" == /* && "$MAIN_CONFIG" == /* ]] ||
  fail "all SDDM paths must be absolute."
[[ "$THEME_DIR" == "$THEME_PARENT/cronos" ]] || fail "the managed theme destination must be the Cronos subdirectory."
[[ "$CONFIG_FILE" == "$CONFIG_DIR/50-cronos-theme.conf" ]] || fail "the managed configuration path must be 50-cronos-theme.conf."

[[ ! -L "$THEME_PARENT" ]] || fail "the SDDM themes directory is a symlink; no files were changed."
if [[ -e "$THEME_PARENT" ]]; then
  [[ -d "$THEME_PARENT" ]] || fail "the SDDM themes path is not a directory."
fi
[[ ! -L "$CONFIG_DIR" ]] || fail "the SDDM configuration directory is a symlink; no files were changed."
if [[ -e "$CONFIG_DIR" ]]; then
  [[ -d "$CONFIG_DIR" ]] || fail "the SDDM configuration path is not a directory."
fi

theme_already_installed=0
verify_managed_theme() {
  local file
  [[ -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] || return 1
  [[ -f "$THEME_DIR/.cronos-managed" && ! -L "$THEME_DIR/.cronos-managed" ]] || return 1
  grep -Fqx 'cronos-sddm-theme-v1' "$THEME_DIR/.cronos-managed" || return 1
  for file in Main.qml theme.conf metadata.desktop background.svg; do
    [[ -f "$THEME_DIR/$file" && ! -L "$THEME_DIR/$file" ]] || return 1
    [[ "$(sha256sum < "$THEME_SOURCE/$file")" == "$(sha256sum < "$THEME_DIR/$file")" ]] || return 1
  done
}

if [[ -e "$THEME_DIR" || -L "$THEME_DIR" ]]; then
  if verify_managed_theme; then
    theme_already_installed=1
  else
    fail "the Cronos SDDM theme path already exists but is not an intact, verified Cronos-managed theme; it was preserved."
  fi
fi
config_already_installed=0
verify_managed_config() {
  [[ -f "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] || return 1
  [[ "$(stat -c '%u' -- "$CONFIG_FILE")" == "0" ]] || return 1
  cmp -s "$CONFIG_FILE" <(printf '[Theme]\\nCurrent=cronos\\nCursorTheme=Vimix-cursors\\nCursorSize=24\\n')
}

if [[ -e "$CONFIG_FILE" || -L "$CONFIG_FILE" ]]; then
  verify_managed_config ||
    fail "the Cronos SDDM configuration path already exists but is not an intact, root-owned Cronos drop-in; it was preserved."
  config_already_installed=1
fi

if [[ -f "$MAIN_CONFIG" ]]; then
  grep -Eiq '^[[:space:]]*Current[[:space:]]*=' "$MAIN_CONFIG" &&
    fail "an existing SDDM Current= selection was found in $MAIN_CONFIG; it was preserved."
fi
shopt -s nullglob
for config in "$CONFIG_DIR"/*.conf; do
  [[ -f "$config" && ! -L "$config" ]] || continue
  if [[ "$config" == "$CONFIG_FILE" && "$config_already_installed" -eq 1 ]]; then
    continue
  fi
  if grep -Eiq '^[[:space:]]*Current[[:space:]]*=' "$config"; then
    fail "an existing SDDM Current= selection was found in $config; it was preserved."
  fi
done

say "planned Qt6 SDDM theme setup:"
printf '  Theme source: %s\n' "$THEME_SOURCE"
printf '  Theme destination: %s\n' "$THEME_DIR"
printf '  New SDDM drop-in: %s\n' "$CONFIG_FILE"
printf '  Wallpaper snapshot: /var/lib/cronos/sddm/background\n'
if [[ "$theme_already_installed" -eq 1 ]]; then
  say "Existing managed Cronos theme: verified; theme files will be preserved."
else
  say "Theme directory: new installation."
fi
if [[ "$config_already_installed" -eq 1 ]]; then
  say "Existing Cronos configuration: exact managed drop-in verified; it will be preserved."
else
  say "Cronos configuration drop-in: will be created if still absent during apply."
fi
printf '  Existing theme selections: none detected\n'
printf '  Existing files: preserved\n'

if [[ "$MODE" == "dry-run" ]]; then
  say "preview only; no system files or SDDM settings were changed."
  exit 0
fi
[[ "$EUID" -eq 0 ]] || fail "--apply requires root; no system files were changed."
[[ -t 0 && -t 1 && -r /dev/tty ]] || [[ "$CONFIRM_YES" -eq 1 ]] ||
  fail "--apply requires an interactive terminal; no system files were changed."
if [[ "$CONFIRM_YES" -eq 0 ]]; then
  printf '\nInstall and select the Cronos SDDM theme? Existing SDDM configuration will not be replaced. [yes/NO] '
  IFS= read -r answer </dev/tty || fail "could not read explicit approval."
  [[ "$answer" == "yes" ]] || { say "cancelled; no files were changed."; exit 0; }
fi

[[ ! -e "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] || fail "the configuration destination appeared during setup; it was preserved."
[[ ! -L "$THEME_PARENT" && ! -L "$CONFIG_DIR" ]] || fail "an SDDM destination directory became a symlink."

for destination_dir in "$THEME_PARENT" "$CONFIG_DIR"; do
  if [[ ! -e "$destination_dir" && ! -L "$destination_dir" ]]; then
    install -d -m 0755 -- "$destination_dir" ||
      fail "could not create the SDDM directory with standard readable permissions: $destination_dir"
  else
    [[ -d "$destination_dir" && ! -L "$destination_dir" ]] ||
      fail "an existing SDDM destination directory is not a real directory; it was preserved: $destination_dir"
  fi
done

stage=""
config_temp=""
theme_created=0
config_created=0
if [[ "$config_already_installed" -eq 1 ]]; then
  verify_managed_config || fail "the existing Cronos SDDM configuration changed during setup; it was preserved."
else
  [[ ! -e "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] ||
    fail "the configuration destination appeared during setup; it was preserved."
fi
cleanup() {
  local status=$?
  if [[ -n "$config_temp" && -e "$config_temp" ]]; then rm -f -- "$config_temp"; fi
  if (( status != 0 )); then
    if [[ "$config_created" -eq 1 && -f "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] &&
       grep -Fqx '[Theme]' "$CONFIG_FILE" && grep -Fqx 'Current=cronos' "$CONFIG_FILE"; then
      rm -f -- "$CONFIG_FILE"
    fi
    if [[ "$theme_created" -eq 1 && -d "$THEME_DIR" && ! -L "$THEME_DIR" ]] &&
       [[ -f "$THEME_DIR/.cronos-managed" && ! -L "$THEME_DIR/.cronos-managed" ]] &&
       grep -Fqx 'cronos-sddm-theme-v1' "$THEME_DIR/.cronos-managed"; then
      rm -rf -- "$THEME_DIR"
    fi
  fi
  if [[ -n "$stage" && -d "$stage" ]]; then rm -rf -- "$stage"; fi
  return "$status"
}
trap cleanup EXIT

if [[ "$theme_already_installed" -eq 1 ]]; then
  verify_managed_theme || fail "the existing Cronos theme changed during recovery; it was preserved."
  [[ "$(stat -c %u -- "$THEME_DIR")" == "0" &&
     "$(stat -c %u -- "$THEME_DIR/.cronos-managed")" == "0" ]] ||
    fail "the existing Cronos theme is not root-owned; it was preserved."
  for file in Main.qml theme.conf metadata.desktop background.svg; do
    [[ "$(stat -c %u -- "$THEME_DIR/$file")" == "0" ]] ||
      fail "the existing Cronos theme contains a non-root-owned file; it was preserved: $file"
  done
else
  [[ ! -e "$THEME_DIR" && ! -L "$THEME_DIR" ]] ||
    fail "the theme destination appeared during setup; it was preserved."
  stage="$(mktemp -d "$THEME_PARENT/.cronos-theme.XXXXXXXX")" ||
    fail "could not create a theme staging directory."
  cp -R -- "$THEME_SOURCE/." "$stage/"
  printf 'cronos-sddm-theme-v1\n' > "$stage/.cronos-managed"
  chown -R root:root -- "$stage"
  find "$stage" -type d -exec chmod 0755 {} +
  find "$stage" -type f -exec chmod 0644 {} +
fi

if [[ "$config_already_installed" -eq 0 ]]; then
  config_temp="$(mktemp "$CONFIG_DIR/.50-cronos-theme.XXXXXXXX")" ||
    fail "could not create an SDDM configuration staging file."
  printf '[Theme]\\nCurrent=cronos\\nCursorTheme=Vimix-cursors\\nCursorSize=24\\n' > "$config_temp"
  chown root:root "$config_temp"
  chmod 0644 "$config_temp"
else
  say "The existing root-owned Cronos SDDM drop-in is valid; preserving it unchanged."
fi

if [[ "$theme_already_installed" -eq 0 ]]; then
  [[ ! -e "$THEME_DIR" && ! -L "$THEME_DIR" ]] ||
    fail "the theme destination changed during installation; it was preserved."
  mv -T -- "$stage" "$THEME_DIR"
  stage=""
  theme_created=1
fi
if [[ "$config_already_installed" -eq 0 ]]; then
  [[ ! -e "$CONFIG_FILE" && ! -L "$CONFIG_FILE" ]] ||
    fail "the configuration destination changed during installation; it was preserved."
  ln -- "$config_temp" "$CONFIG_FILE"
  config_created=1
  rm -f -- "$config_temp"
  config_temp=""
fi

if [[ "$theme_already_installed" -eq 1 && "$config_already_installed" -eq 0 ]]; then
  say "restored the missing SDDM configuration for the verified existing Cronos Qt6 theme."
elif [[ "$theme_already_installed" -eq 1 && "$config_already_installed" -eq 1 ]]; then
  say "verified the existing Cronos SDDM theme and drop-in; both were preserved."
else
  say "installed the original Cronos Qt6 SDDM theme and selected it with a new drop-in."
fi
say "existing SDDM configuration files were not replaced."
say "no service restart, login, wallpaper copy, or system reboot was initiated."
say "use the DMS 'Refresh Cronos Login Wallpaper' launcher to update the private wallpaper snapshot."
