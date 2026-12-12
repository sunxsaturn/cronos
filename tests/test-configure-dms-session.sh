#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/configure-dms-session.sh"
TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cronos-dms-setup-test.XXXXXXXX")"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() { printf 'TEST FAILURE: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }

mkdir -p "$TEMP_ROOT/bin" "$TEMP_ROOT/home/.config/hypr" "$TEMP_ROOT/home/.local/bin"
# deploy-user-config owns creation of the acceptance helper; the session helper
# must leave an existing file to the dedicated backup-first repair path.
install -m 0755 "$ROOT/scripts/accept-cronos.sh" "$TEMP_ROOT/home/.local/bin/cronos-acceptance"

# Simulate a config previously emitted by DMS's --no-systemd mode. The
# installer must migrate only the marked DMS startup block and keep a backup.
cat > "$TEMP_ROOT/home/.config/hypr/hyprland.lua" <<'LUA'
-- DMS_STARTUP_BEGIN
hl.env("TERMINAL", "kitty")
hl.on("hyprland.start", function()
    hl.exec_cmd("dms run")
end)
-- DMS_STARTUP_END

require("dms.colors")
require("dms.layout")
LUA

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

cat > "$TEMP_ROOT/bin/thunar" <<'THUNAR'
#!/usr/bin/env bash
exit 0
THUNAR

cat > "$TEMP_ROOT/bin/xfconf-query" <<'XFCONF'
#!/usr/bin/env bash
set -Eeuo pipefail
[[ "$*" == *"--channel thunar"* ]] || exit 90
if [[ "$*" == *" --list"* ]]; then
  printf '/last-view\n'
  exit 0
fi
property=""
type="string"
value=""
action=""
create=0
while (($#)); do
  case "$1" in
    --channel) shift 2 ;;
    --property) property="$2"; shift 2 ;;
    --create) create=1; shift ;;
    --type) type="$2"; shift 2 ;;
    --get) action=get; shift ;;
    --get-type) action=get-type; shift ;;
    --set) action=set; value="$2"; shift 2 ;;
    --reset) action=reset; shift ;;
    *) shift ;;
  esac
done
[[ -n "$property" && -n "$action" ]] || exit 91
key="$(printf '%s' "$property" | tr '/' '_')"
mkdir -p "$MOCK_XFCONF_DIR"
case "$action" in
  get)
    [[ -f "$MOCK_XFCONF_DIR/$key.value" ]] || exit 1
    cat "$MOCK_XFCONF_DIR/$key.value"
    ;;
  get-type)
    [[ -f "$MOCK_XFCONF_DIR/$key.type" ]] || exit 1
    cat "$MOCK_XFCONF_DIR/$key.type"
    ;;
  set)
    printf '%s' "$value" > "$MOCK_XFCONF_DIR/$key.value"
    if [[ "$create" == 1 ]]; then printf '%s' "$type" > "$MOCK_XFCONF_DIR/$key.type"; fi
    [[ -f "$MOCK_XFCONF_DIR/$key.type" ]] || printf '%s' "$type" > "$MOCK_XFCONF_DIR/$key.type"
    ;;
  reset)
    rm -f "$MOCK_XFCONF_DIR/$key.value" "$MOCK_XFCONF_DIR/$key.type"
    ;;
esac
XFCONF
cat > "$TEMP_ROOT/bin/hyprcursor-util" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
source_dir=""
output_dir=""
while (($#)); do
  case "$1" in --create) source_dir="$2"; shift 2 ;; --output) output_dir="$2"; shift 2 ;; *) shift ;; esac
done
mkdir -p "$output_dir/theme_Cronos-Dynamic-Cursor"
cp -a "$source_dir/manifest.hl" "$output_dir/theme_Cronos-Dynamic-Cursor/"
cp -a "$source_dir/hyprcursors" "$output_dir/theme_Cronos-Dynamic-Cursor/"
STUB
cat > "$TEMP_ROOT/bin/rsvg-convert" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
output=""
while (($#)); do case "$1" in --output) output="$2"; shift 2 ;; *) shift ;; esac; done
printf 'mock-png\\n' > "$output"
STUB
cat > "$TEMP_ROOT/bin/xcursorgen" <<'STUB'
#!/usr/bin/env bash
set -Eeuo pipefail
output="${@: -1}"
printf 'mock-xcursor\\n' > "$output"
STUB
chmod +x "$TEMP_ROOT/bin/Hyprland" "$TEMP_ROOT/bin/dms" "$TEMP_ROOT/bin/systemctl" "$TEMP_ROOT/bin/thunar" "$TEMP_ROOT/bin/xfconf-query" "$TEMP_ROOT/bin/hyprcursor-util" "$TEMP_ROOT/bin/rsvg-convert" "$TEMP_ROOT/bin/xcursorgen"

HOME="$TEMP_ROOT/home" \
XDG_CONFIG_HOME="$TEMP_ROOT/home/.config" \
XDG_STATE_HOME="$TEMP_ROOT/home/.local/state" \
CRONOS_WALLPAPER_LIBRARY_ROOT="$TEMP_ROOT/not-mounted" \
CRONOS_WALLPAPER_SOURCE="$TEMP_ROOT/not-mounted/Wallpapers Sun" \
CRONOS_TEST_LOG="$TEMP_ROOT/commands.log" \
CRONOS_XFCONF_QUERY="$TEMP_ROOT/bin/xfconf-query" \
MOCK_XFCONF_DIR="$TEMP_ROOT/home/.local/state/mock-xfconf" \
CRONOS_CURSOR_TEST_MODE=1 \
CRONOS_CURSOR_TEST_PALETTE_PATH="$TEMP_ROOT/sddm-palette.json" \
CRONOS_INSTALLER_APPROVED=1 \
WAYLAND_DISPLAY="" \
HYPRLAND_INSTANCE_SIGNATURE="" \
PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/output.log"

grep -Fqx 'dms setup headless --compositor hyprland --terminal kitty --skip-existing' "$TEMP_ROOT/commands.log" ||
  fail "DMS was not configured headlessly with its native systemd session integration"
if grep -Fxq 'dms setup' "$TEMP_ROOT/commands.log"; then
  fail "the interactive DMS setup wizard was invoked"
fi
grep -Fqx 'systemctl --user add-wants hyprland-session.target dms.service' "$TEMP_ROOT/commands.log" ||
  fail "DMS must be linked directly to the Hyprland session target without requiring a running compositor"
if grep -Fq 'dms systemd enable' "$TEMP_ROOT/commands.log"; then
  fail "the interactive/session-detecting DMS systemd command was invoked from the TTY installer"
fi
if grep -Fq -- '--no-systemd' "$TEMP_ROOT/commands.log"; then
  fail "DMS was explicitly switched into standalone mode"
fi
HYPRLAND_CONFIG="$TEMP_ROOT/home/.config/hypr/hyprland.lua"
grep -Fq 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")' "$HYPRLAND_CONFIG" ||
  fail "the DMS startup hook does not import the Wayland environment into systemd"
if grep -Fq 'hl.exec_cmd("systemctl --user start hyprland-session.target")' "$HYPRLAND_CONFIG"; then
  fail "the redundant explicit session-target start remains on Hyprland 0.57+"
fi
if grep -Fq 'hl.exec_cmd("dms run")' "$HYPRLAND_CONFIG"; then
  fail "the standalone DMS process hook remains and would conflict with dms.service"
fi
backup_count="$(find "$TEMP_ROOT/home/.config/hypr" -maxdepth 1 -name 'hyprland.lua.cronos-backup-*' -type f | wc -l)"
[[ "$backup_count" -eq 1 ]] || fail "the legacy Hyprland config was not backed up before migration"
grep -Fq 'require("dms.colors")' "$HYPRLAND_CONFIG" ||
  fail "migration unexpectedly removed user Hyprland config outside the DMS startup block"
grep -Fqx 'require("dms.input")' "$HYPRLAND_CONFIG" ||
  fail "the active Hyprland config does not load the DMS input module"
grep -Fqx 'require("dms.windowrules")' "$HYPRLAND_CONFIG" ||
  fail "the active Hyprland config does not load the DMS window-rules module"
grep -Eq 'follow_mouse[[:space:]]*=[[:space:]]*1' "$TEMP_ROOT/home/.config/hypr/dms/input.lua" ||
  fail "focus-follows-mouse was not enabled in the active DMS input module"
grep -Eq 'mouse_refocus[[:space:]]*=[[:space:]]*true' "$TEMP_ROOT/home/.config/hypr/dms/input.lua" ||
  fail "Hyprland mouse refocus is not explicitly enabled in the DMS input module"
grep -Eq 'natural_scroll[[:space:]]*=[[:space:]]*true' "$ROOT/config/hypr/dms/input.lua" ||
  fail "natural touchpad scrolling was not imported from DMS"
grep -Eq 'tap_to_click[[:space:]]*=[[:space:]]*true' "$ROOT/config/hypr/dms/input.lua" ||
  fail "touchpad tap-to-click was not imported from DMS"
for setting in \
  'gaps_in = 4' 'gaps_out = 4' 'rounding = 16' \
  'active_opacity = 0.81' 'inactive_opacity = 0.81' \
  'size = 9' 'proportional = true' 'enabled = true' \
  'render_power = 4' 'stiffness = 200'; do
  grep -Fq "$setting" "$ROOT/config/hypr/dms/layout.lua" ||
    fail "DMS layout customization is missing: $setting"
done
for rule in \
  'workspace = "1 silent"' \
  'workspace = "2 silent"' \
  'opaque = true'; do
  grep -Fq "$rule" "$ROOT/config/hypr/dms/windowrules.lua" ||
    fail "DMS window rule is missing: $rule"
done
if grep -Fq 'center = true' "$ROOT/config/hypr/dms/windowrules.lua"; then
  fail "window-rule centering does not match the live DMS profile"
fi
KITTY_BINDINGS="$ROOT/config/hypr/dms/binds-user.lua"
grep -Fq 'name = "cronos-kitty-window-state-guard"' "$KITTY_BINDINGS" || fail "the durable Kitty window-state rule is missing"
grep -Fq 'fullscreen_state = "0 0"' "$KITTY_BINDINGS" || fail "Kitty client/compositor fullscreen state is not cleared"
grep -Fq 'suppress_event = "fullscreen maximize fullscreenoutput"' "$KITTY_BINDINGS" || fail "Kitty fullscreen/maximize events are not suppressed"
grep -Fq 'pseudo = false' "$KITTY_BINDINGS" ||
  fail "the DMS user-binding module does not keep Kitty in ordinary tiling"
! grep -Fq 'pseudotile = true' "$ROOT/config/hypr/dms/layout.lua" ||
  fail "the DMS layout contains the removed global Dwindle pseudotile option"
pass "the DMS input and Cronos-owned user-binding modules provide focus and durable tiled Kitty defaults"

# Also migrate the DMS 2.1 systemd template, which still adds an explicit
# target start even though Arch Hyprland 0.57+ now starts that target itself.
python - "$HYPRLAND_CONFIG" <<'PY'
import sys
path = sys.argv[1]
data = open(path, encoding="utf-8").read()
start = data.index("-- DMS_STARTUP_BEGIN")
end = data.index("-- DMS_STARTUP_END", start) + len("-- DMS_STARTUP_END")
block = '''-- DMS_STARTUP_BEGIN
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
    if not os.getenv("HYPRLAND_NO_SD_TARGET") then
        hl.exec_cmd("systemctl --user start hyprland-session.target")
    end
end)
-- DMS_STARTUP_END'''
open(path, "w", encoding="utf-8").write(data[:start] + block + data[end:])
PY
HOME="$TEMP_ROOT/home" \
XDG_CONFIG_HOME="$TEMP_ROOT/home/.config" \
XDG_STATE_HOME="$TEMP_ROOT/home/.local/state" \
CRONOS_WALLPAPER_LIBRARY_ROOT="$TEMP_ROOT/not-mounted" \
CRONOS_WALLPAPER_SOURCE="$TEMP_ROOT/not-mounted/Wallpapers Sun" \
CRONOS_TEST_LOG="$TEMP_ROOT/commands-second.log" \
CRONOS_XFCONF_QUERY="$TEMP_ROOT/bin/xfconf-query" \
MOCK_XFCONF_DIR="$TEMP_ROOT/home/.local/state/mock-xfconf" \
CRONOS_CURSOR_TEST_MODE=1 \
CRONOS_CURSOR_TEST_PALETTE_PATH="$TEMP_ROOT/sddm-palette.json" \
CRONOS_INSTALLER_APPROVED=1 \
WAYLAND_DISPLAY="" \
HYPRLAND_INSTANCE_SIGNATURE="" \
PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/output-second.log"
if grep -Fq 'hl.exec_cmd("systemctl --user start hyprland-session.target")' "$HYPRLAND_CONFIG"; then
  fail "the redundant DMS 2.1 target-start hook was not removed"
fi
grep -Fq 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")' "$HYPRLAND_CONFIG" ||
  fail "native DMS systemd startup lost the Wayland environment import"
backup_count="$(find "$TEMP_ROOT/home/.config/hypr" -maxdepth 1 -name 'hyprland.lua.cronos-backup-*' -type f | wc -l)"
[[ "$backup_count" -eq 2 ]] || fail "the DMS systemd startup migration did not preserve a second backup"
pass "DMS 2.1 redundant session-target startup is removed on Hyprland 0.57+"
setup_line="$(grep -nFx 'dms setup headless --compositor hyprland --terminal kitty --skip-existing' "$TEMP_ROOT/commands.log" | cut -d: -f1)"
link_line="$(grep -nFx 'systemctl --user add-wants hyprland-session.target dms.service' "$TEMP_ROOT/commands.log" | cut -d: -f1)"
[[ "$setup_line" -lt "$link_line" ]] || fail "DMS config generation must complete before its session-target link is created"
grep -qx 'systemctl --user daemon-reload' "$TEMP_ROOT/commands.log" ||
  fail "user systemd was not reloaded"
grep -Fqx 'systemctl --user enable cronos-dms-safety-defaults.service cronos-display-setup.service cronos-thunar-setup.service cronos-acceptance-session.service' "$TEMP_ROOT/commands.log" ||
  fail "first-login safety, Thunar and acceptance services were not enabled together"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-dms-safety-defaults" ]] ||
  fail "DMS safety helper was not installed in the user binary directory"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-update" ]] ||
  fail "Cronos approval-based update helper was not installed in the user binary directory"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-timeshift-setup" ]] ||
  fail "guided Timeshift setup launcher was not installed in the user binary directory"
[[ -f "$TEMP_ROOT/home/.local/libexec/cronos/configure-timeshift.sh" ]] ||
  fail "Timeshift configuration helper was not deployed into the user libexec directory"
[[ -s "$TEMP_ROOT/home/.local/share/applications/cronos-timeshift-setup.desktop" ]] ||
  fail "graphical Timeshift setup entry was not deployed"
grep -Fq 'cronos-timeshift-setup' "$TEMP_ROOT/home/.local/share/applications/cronos-timeshift-setup.desktop" ||
  fail "graphical Timeshift entry does not launch the guided setup helper"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-sddm-wallpaper" ]] ||
  fail "guided SDDM wallpaper launcher was not installed in the user binary directory"
[[ -f "$TEMP_ROOT/home/.local/libexec/cronos/snapshot-sddm-wallpaper.sh" ]] ||
  fail "SDDM wallpaper snapshot helper was not deployed into the user libexec directory"
[[ -s "$TEMP_ROOT/home/.local/share/applications/cronos-sddm-wallpaper.desktop" ]] ||
  fail "graphical SDDM wallpaper entry was not deployed"
grep -Fq 'cronos-sddm-wallpaper' "$TEMP_ROOT/home/.local/share/applications/cronos-sddm-wallpaper.desktop" ||
  fail "graphical SDDM wallpaper entry does not launch its guided helper"
[[ -s "$TEMP_ROOT/home/.config/systemd/user/cronos-dms-safety-defaults.service" ]] ||
  fail "DMS safety service was not installed in the user unit directory"
[[ -s "$TEMP_ROOT/home/.config/systemd/user/cronos-thunar-setup.service" ]] ||
  fail "deferred Thunar service was not installed in the user unit directory"
grep -Fq 'ExecStart=%h/.local/libexec/cronos/configure-thunar.sh --apply --yes' "$TEMP_ROOT/home/.config/systemd/user/cronos-thunar-setup.service" ||
  fail "Thunar service does not invoke the deployed GUI-session helper"
[[ -s "$TEMP_ROOT/home/.config/systemd/user/cronos-acceptance-session.service" ]] ||
  fail "automatic graphical acceptance service was not installed"
grep -Fq 'ExecStart=%h/.local/bin/cronos-acceptance --session' "$TEMP_ROOT/home/.config/systemd/user/cronos-acceptance-session.service" ||
  fail "automatic acceptance service does not invoke the session acceptance helper"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-acceptance" ]] ||
  fail "automatic acceptance helper was not installed in the user binary directory"
[[ -x "$TEMP_ROOT/home/.local/bin/cronos-display-setup" ]] ||
  fail "first-login display helper was not installed in the user binary directory"
[[ -s "$TEMP_ROOT/home/.config/systemd/user/cronos-display-setup.service" ]] ||
  fail "first-login display setup service was not installed"
grep -Fq 'ExecStart=%h/.local/bin/cronos-display-setup' "$TEMP_ROOT/home/.config/systemd/user/cronos-display-setup.service" ||
  fail "display setup service does not invoke the one-time monitor helper"
[[ -x "$TEMP_ROOT/home/.local/libexec/cronos/configure-thunar.sh" ]] ||
  fail "Thunar GUI-session helper was not installed in the user libexec directory"
grep -Fq '[Install]' "$TEMP_ROOT/home/.config/systemd/user/cronos-dms-safety-defaults.service" ||
  fail "DMS safety service has no install section"
grep -Fq 'WantedBy=hyprland-session.target' "$TEMP_ROOT/home/.config/systemd/user/cronos-dms-safety-defaults.service" ||
  fail "DMS safety service is not attached to the Hyprland session target"
[[ -x "$TEMP_ROOT/home/.local/libexec/cronos/generate-papirus-overlay.sh" ]] ||
  fail "Matugen Papirus generator was not deployed into the user libexec directory"
[[ -x "$TEMP_ROOT/home/.local/libexec/cronos/generate-cronos-cursor.sh" ]] ||
  fail "Matugen dynamic cursor generator was not deployed into the user libexec directory"
[[ -s "$TEMP_ROOT/home/.local/share/icons/Cronos-Dynamic-Cursor/manifest.hl" ]] ||
  fail "generated Hyprcursor theme is missing"
[[ -s "$TEMP_ROOT/home/.local/share/icons/Cronos-Dynamic-Cursor/cursors/left_ptr" ]] ||
  fail "generated XCursor pointer is missing"
[[ -s "$TEMP_ROOT/sddm-palette.json" ]] ||
  fail "SDDM palette snapshot was not published"
[[ -s "$TEMP_ROOT/home/.config/matugen/templates/cronos-icon-palette.json" ]] ||
  fail "Matugen Cronos icon palette template was not deployed"
[[ -s "$TEMP_ROOT/home/.config/matugen/config.toml" ]] ||
  fail "Matugen Cronos icon integration was not configured"
[[ -s "$TEMP_ROOT/home/.local/share/icons/Cronos-Papirus-Dark/index.theme" ]] ||
  fail "generated Cronos Papirus icon theme is missing"
grep -Fq '[templates.cronos-icon-palette]' "$TEMP_ROOT/home/.config/matugen/config.toml" ||
  fail "Matugen post-hook template was not registered"
pass "DMS session setup installs its helper and service without root access"
pass "DMS config generation runs without a live compositor, then systemd links DMS to Hyprland's native session target"

DMS_SETTINGS="$TEMP_ROOT/home/.config/dms/settings.json"
[[ -f "$DMS_SETTINGS" && ! -L "$DMS_SETTINGS" ]] ||
  fail "a fresh install did not seed the native DMS profile"
[[ "$(stat -c '%a' "$DMS_SETTINGS")" == "600" ]] ||
  fail "the first-run DMS settings file is not private (0600)"
python - "$DMS_SETTINGS" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as stream:
    settings = json.load(stream)
bars = settings.get("barConfigs")
if not isinstance(bars, list) or len(bars) != 1:
    raise SystemExit("expected one seeded DMS bar")
bar = bars[0]
if bar.get("position") != 1:
    raise SystemExit("DMS bar is not positioned at the bottom")
if bar.get("leftWidgets") != [
    "powerMenuButton", "launcherButton", "workspaceSwitcher", "runningApps",
    {"enabled": True, "id": "weather"}, "network_speed_monitor"
]:
    raise SystemExit("DMS left-side widgets do not match the owner profile")
if bar.get("centerWidgets") != ["clock"]:
    raise SystemExit("DMS center must contain only the centered clock")
if bar.get("rightWidgets") != [
    "capsLockIndicator", "cpuUsage", "memUsage", "cpuTemp", "gpuTemp",
    {"enabled": True, "id": "systemTray"}, "clipboard", "colorPicker",
    "systemUpdate", "controlCenterButton"
]:
    raise SystemExit("DMS right-side widgets do not match the owner profile")
for key, value in {
    "fontScale": 1.58,
    "iconScale": 1.93,
    "barInsetPadding": 10,
    "batteryColorMode": "theme",
    "innerPadding": 8,
    "spacing": 4,
    "widgetPadding": 7,
    "widgetOutlineColor": "primary",
    "widgetOutlineEnabled": False,
    "widgetOutlineOpacity": 1.0,
    "widgetOutlineThickness": 1,
    "island": True,
    "islandCompactThickness": 48,
    "islandReserveThickness": 63,
    "islandInteractionMode": "hybrid",
    "islandMediaLyrics": True,
    "islandNotch": False,
    "islandPlacement": "free",
    "hideOnFullscreen": False,
    "showOnWindowsOpen": False,
    "autoHide": False,
}.items():
    if bar.get(key) != value:
        raise SystemExit(f"DMS bar setting mismatch for {key}: {bar.get(key)!r}")
home_layout = bar.get("islandHomeLayout", [])
if [(item.get("id"), item.get("enabled")) for item in home_layout] != [
    ("media", True), ("clock", True), ("notifications", True), ("privacy", True),
    ("workspaces", False), ("weather", False), ("status", False), ("volume", False),
    ("brightness", False), ("keyboardLayout", False), ("tray", False)
]:
    raise SystemExit("DMS island home layout does not match the owner profile")
dock_configs = settings.get("dockConfigs", [])
if not isinstance(dock_configs, list) or len(dock_configs) != 1 or dock_configs[0].get("enabled") is not False:
    raise SystemExit("DMS dock should remain disabled as in the owner profile")
if dock_configs[0].get("launcherLogoColorOverride") != "":
    raise SystemExit("DMS dock logo override does not match the owner profile")
if settings.get("dmsWindowsFloatingSeeded") != ["hyprland"]:
    raise SystemExit("DMS native floating-window defaults do not match the owner profile")
if settings.get("weatherProviders") != [
    {"enabled": True, "id": "openmeteo"},
    {"enabled": True, "id": "metno"},
]:
    raise SystemExit("DMS weather providers do not match the owner profile")

# DMS must be the wallpaper-derived accent engine, not a fixed stock theme.
expected = {
    "currentThemeCategory": "dynamic",
    "currentThemeName": "dynamic",
    "matugenScheme": "scheme-tonal-spot",
    "matugenSpec": "2025",
    "matugenSourceMode": "dominant",
    "runDmsMatugenTemplates": True,
    "runUserMatugenTemplates": True,
    "generateThemeAtStartup": True,
    "syncModeWithPortal": True,
    "terminalsAlwaysDark": True,
    "terminalOpacity": 80,
    "terminalPalette": "medium",
    "clockFormat": "24h",
    "showSeconds": True,
    "iconThemeDark": "Cronos-Papirus-Dark",
    "iconThemeLight": "Cronos-Papirus-Dark",
    "fontFamily": "JetBrainsMono Nerd Font",
    "monoFontFamily": "JetBrainsMono Nerd Font",
    "displayFontFamily": "JetBrainsMono Nerd Font",
    "fontScale": 1.2,
    "animationDuration": 900,
    "blurEnabled": True,
    "blurStrength": 56,
    "blurBorderEnabled": True,
    "blurBorderOpacity": 0.4,
    "hyprlandBlurProportional": True,
    "hyprlandGlowEnabled": True,
    "hyprlandWobbleEnabled": True,
    "hyprlandWindowOpacity": 81,
    "fadeToDpmsEnabled": False,
    "focusRingEnabled": True,
    "focusRingWidth": 1.5,
    "popupTransparency": 0.8,
    "radiusStrength": 50,
    "notificationPopupPosition": 3,
    "powerMenuActions": ["reboot", "poweroff"],
}
for key, value in expected.items():
    if settings.get(key) != value:
        raise SystemExit(f"DMS preference mismatch for {key}: {settings.get(key)!r}")
cursor = settings.get("cursorSettings", {})
if cursor.get("theme") != "Cronos-Dynamic-Cursor" or cursor.get("size") != 24:
    raise SystemExit("DMS native cursor settings do not match the Cronos cursor theme")
for key in (
    "matugenTemplateGtk", "matugenTemplateHyprland", "matugenTemplateQt6ct",
    "matugenTemplateQtengine", "matugenTemplateFirefox", "matugenTemplateKitty",
    "matugenTemplateFcitx5", "matugenTemplateVesktop", "matugenTemplateVencord",
    "matugenTemplateEquibop",
):
    if settings.get(key) is not True:
        raise SystemExit(f"DMS Matugen integration is disabled: {key}")

PY
pass "fresh DMS profile enables the wallpaper-derived Dynamic theme, Matugen app templates, shared icon/cursor themes and shared Nerd Font"
pass "fresh DMS profile enables native Power Menu, centered clock and built-in bar widgets"

for entry in \
  'hl.unbind("SUPER + D")' \
  'hl.bind("SUPER + D", hl.dsp.exec_cmd("dms ipc call launcher toggleWith apps")' \
  'hl.unbind("SUPER + E")' \
  'hl.bind("SUPER + E", hl.dsp.exec_cmd("thunar")' \
  'hl.unbind("SUPER + R")' \
  'hl.bind("SUPER + R", hl.dsp.exec_cmd("firefox")' \
  'hl.unbind("SUPER + PRINT")' \
  'hl.bind("SUPER + PRINT", hl.dsp.exec_cmd((os.getenv("HOME") or "") .. "/.local/bin/cronos-screenshot")' \
  'hl.unbind("SUPER + T")' \
  'hl.bind("CTRL + ALT + F"' \
  'hl.bind("CTRL + ALT + N"' \
  'hl.bind("CTRL + ALT + W"' \
  'hl.bind("CTRL + ALT + S"' \
  'hl.bind("CTRL + ALT + Escape"'; do
  grep -Fq "$entry" "$ROOT/config/hypr/dms/binds-user.lua" ||
    fail "Cronos-only shortcut is missing: $entry"
done
for conflict in \
  'hl.bind("SUPER + RETURN"' \
  'hl.bind("SUPER + Q"' \
  'hl.bind("SUPER + LEFT"' \
  'hl.bind("SUPER + RIGHT"' \
  'hl.bind("SUPER + UP"' \
  'hl.bind("SUPER + DOWN"' \
  'hl.bind("SUPER + X"' \
  'hl.bind("SUPER + V"' \
  'hl.bind("SUPER + A"' \
  'hl.bind("SUPER + M"' \
  'hl.bind("SUPER + N"'; do
  if grep -Fq "$conflict" "$ROOT/config/hypr/dms/binds-user.lua"; then
    fail "Cronos redefines a shortcut already owned by DMS: $conflict"
  fi
done
if grep -Fq ' + ESC' "$ROOT/config/hypr/dms/binds-user.lua"; then
  fail "unsupported ESC keysym remains in the DMS user bindings"
fi
if grep -Fq 'hl.bind("SUPER + T"' "$ROOT/config/hypr/dms/binds-user.lua"; then
  fail "Super+T must remain unbound, matching the live DMS profile"
fi
pass "Cronos-only shortcuts do not duplicate DMS's native terminal, navigation, panel or window actions"
[[ -f "$TEMP_ROOT/home/.local/state/cronos/dms-safety-defaults.pending" ]] ||
  fail "fresh DMS configuration did not queue first-run safety defaults"
pass "fresh DMS configuration queues the one-time power/screen safety policy"
grep -q "data volume directory is unavailable" "$TEMP_ROOT/output.log" ||
  fail "DMS wallpaper setup did not safely skip an absent data disk"
grep -q "Thunar preferences configured successfully" "$TEMP_ROOT/output.log" &&
  fail "Thunar preferences were applied from the TTY installer instead of the graphical session"

EXISTING_HOME="$TEMP_ROOT/existing-home"
mkdir -p "$EXISTING_HOME/.config/dms" "$EXISTING_HOME/.local/state" "$EXISTING_HOME/.local/bin"
install -m 0755 "$ROOT/scripts/accept-cronos.sh" "$EXISTING_HOME/.local/bin/cronos-acceptance"
printf '{"userSetting":true}\n' > "$EXISTING_HOME/.config/dms/settings.json"
mkdir -p "$EXISTING_HOME/.config/hypr"
cat > "$EXISTING_HOME/.config/hypr/hyprland.lua" <<'LUA'
-- DMS_STARTUP_BEGIN
hl.on("hyprland.start", function()
    hl.exec_cmd("dbus-update-activation-environment --systemd --all")
end)
-- DMS_STARTUP_END
LUA
HOME="$EXISTING_HOME" \
  CRONOS_INSTALLER_APPROVED=1 \
  XDG_CONFIG_HOME="$EXISTING_HOME/.config" \
  XDG_STATE_HOME="$EXISTING_HOME/.local/state" \
  CRONOS_WALLPAPER_LIBRARY_ROOT="$TEMP_ROOT/not-mounted" \
  CRONOS_WALLPAPER_SOURCE="$TEMP_ROOT/not-mounted/Wallpapers Sun" \
  CRONOS_TEST_LOG="$TEMP_ROOT/existing-commands.log" \
  CRONOS_XFCONF_QUERY="$TEMP_ROOT/bin/xfconf-query" \
  MOCK_XFCONF_DIR="$EXISTING_HOME/.local/state/mock-xfconf" \
  PATH="$TEMP_ROOT/bin:$PATH" \
  bash "$SCRIPT" > "$TEMP_ROOT/existing-output.log"
[[ -f "$EXISTING_HOME/.local/state/cronos/dms-safety-defaults.pending" ]] ||
  fail "approved safety defaults were not queued for an existing DMS profile"
grep -q '"userSetting":true' "$EXISTING_HOME/.config/dms/settings.json" ||
  fail "existing DMS settings were changed"
[[ "$(cat "$EXISTING_HOME/.config/dms/settings.json")" == '{"userSetting":true}' ]] ||
  fail "existing DMS settings were not preserved byte-for-byte"
pass "existing DMS profile contents are preserved while approved safety defaults are queued for GUI application"

LINK_HOME="$TEMP_ROOT/link-home"
OUTSIDE_SETTINGS="$TEMP_ROOT/outside-settings.json"
mkdir -p "$LINK_HOME/.config/dms"
printf '{"outside":true}\n' > "$OUTSIDE_SETTINGS"
ln -s "$OUTSIDE_SETTINGS" "$LINK_HOME/.config/dms/settings.json"
if HOME="$LINK_HOME" XDG_CONFIG_HOME="$LINK_HOME/.config" python "$ROOT/scripts/seed-dms-settings.py" > "$TEMP_ROOT/symlink-settings.log" 2>&1; then
  fail "symlinked DMS settings.json was accepted"
fi
grep -q "symlink or non-regular file" "$TEMP_ROOT/symlink-settings.log" ||
  fail "unsafe DMS settings rejection was not reported"
grep -q '"outside":true' "$OUTSIDE_SETTINGS" ||
  fail "the target of a DMS settings symlink was changed"
pass "symlinked DMS settings files are rejected without touching their targets"

UNSAFE_HOME="$TEMP_ROOT/unsafe-home"
OUTSIDE="$TEMP_ROOT/outside"
mkdir -p "$UNSAFE_HOME" "$OUTSIDE"
ln -s "$OUTSIDE" "$UNSAFE_HOME/.local"
if HOME="$UNSAFE_HOME" CRONOS_TEST_LOG="$TEMP_ROOT/unsafe.log" PATH="$TEMP_ROOT/bin:$PATH" bash "$SCRIPT" > "$TEMP_ROOT/unsafe-output.log" 2>&1; then
  fail "symlinked .local directory outside HOME was accepted"
fi
[[ ! -e "$OUTSIDE/bin/cronos-dms-safety-defaults" ]] || fail "DMS helper was written outside HOME"
pass "symlinked helper destinations outside HOME are rejected before any write"

CONFIG_UNSAFE_HOME="$TEMP_ROOT/config-unsafe-home"
CONFIG_OUTSIDE="$TEMP_ROOT/config-outside"
mkdir -p "$CONFIG_UNSAFE_HOME" "$CONFIG_OUTSIDE"
ln -s "$CONFIG_OUTSIDE" "$CONFIG_UNSAFE_HOME/.config"
if HOME="$CONFIG_UNSAFE_HOME" CRONOS_TEST_LOG="$TEMP_ROOT/config-unsafe.log" PATH="$TEMP_ROOT/bin:$PATH" bash "$SCRIPT" > "$TEMP_ROOT/config-unsafe-output.log" 2>&1; then
  fail "symlinked XDG config directory outside HOME was accepted"
fi
[[ ! -e "$CONFIG_OUTSIDE/systemd/user/cronos-dms-safety-defaults.service" ]] || fail "DMS service was written outside HOME"
pass "symlinked XDG config destinations outside HOME are rejected"

: > "$TEMP_ROOT/old-version.log"
if HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/home/.config" \
  XDG_STATE_HOME="$TEMP_ROOT/home/.local/state" \
  CRONOS_WALLPAPER_LIBRARY_ROOT="$TEMP_ROOT/not-mounted" \
  CRONOS_WALLPAPER_SOURCE="$TEMP_ROOT/not-mounted/Wallpapers Sun" \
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
