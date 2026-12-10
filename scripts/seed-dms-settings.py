#!/usr/bin/env python3
"""Create a Cronos-first DMS bar profile without overwriting user settings."""
from __future__ import annotations
import json, os, stat, tempfile
from pathlib import Path

def fail(message: str) -> None:
    raise SystemExit(f"cronos DMS settings: ERROR: {message}")

def inside(child: Path, parent: Path) -> bool:
    try:
        return os.path.commonpath((str(child), str(parent))) == str(parent)
    except ValueError:
        return False

home_value = os.environ.get("HOME", "")
if not home_value:
    fail("HOME is unavailable.")
home = Path(home_value).resolve(strict=True)
config_raw = Path(os.environ.get("XDG_CONFIG_HOME") or str(home / ".config"))
if not config_raw.is_absolute():
    fail("XDG_CONFIG_HOME must be absolute.")
config_root = config_raw.resolve(strict=False)
if not inside(config_root, home):
    fail("XDG_CONFIG_HOME resolves outside HOME; it was preserved.")

dms_dir = config_root / "dms"
if os.path.lexists(dms_dir):
    dms_stat = dms_dir.lstat()
    if stat.S_ISLNK(dms_stat.st_mode) or not stat.S_ISDIR(dms_stat.st_mode):
        fail("the DMS configuration directory is not a real directory; it was preserved.")
else:
    dms_dir.mkdir(mode=0o700, parents=True, exist_ok=True)

settings_path = dms_dir / "settings.json"
if os.path.lexists(settings_path):
    current = settings_path.lstat()
    if stat.S_ISLNK(current.st_mode) or not stat.S_ISREG(current.st_mode):
        fail("DMS settings.json is a symlink or non-regular file; it was preserved.")
    print("Existing DMS settings.json preserved; Cronos will not overwrite the user's profile.")
    raise SystemExit(0)

# DMS 2.1.2 treats an unversioned settings file as current, then supplies
# omitted top-level settings from its own native defaults.
settings = {
    # DMS itself is the color system: its native Dynamic theme follows the
    # wallpaper and drives DMS surfaces plus DMS-supported application templates.
    "currentThemeCategory": "dynamic",
    "currentThemeName": "dynamic",
    "matugenScheme": "scheme-tonal-spot",
    "matugenSmartMode": False,
    "matugenSourceMode": "dominant",
    "matugenContrast": 0.0,
    "matugenSeedColor": "",
    "matugenSpec": "2025",
    "matugenTargetMonitor": "",
    "runUserMatugenTemplates": True,
    "runDmsMatugenTemplates": True,
    "generateThemeAtStartup": True,
    "matugenTemplateGtk": True,
    "matugenTemplateHyprland": True,
    "matugenTemplateQt5ct": True,
    "matugenTemplateQt6ct": True,
    "matugenTemplateQtengine": True,
    "matugenTemplateFcitx5": True,
    "matugenTemplateFirefox": True,
    "matugenTemplateKitty": True,
    "matugenTemplateVesktop": True,
    "matugenTemplateVencord": True,
    "matugenTemplateEquibop": True,
    "syncModeWithPortal": True,
    "terminalsAlwaysDark": True,
    "terminalOpacity": 100,
    "terminalPalette": "default",
    # DMS applies this icon theme through its native GTK/Qt integration.
    "iconThemeDark": "Cronos-Papirus-Dark",
    "iconThemeLight": "Cronos-Papirus-Dark",
    "iconThemePerMode": False,
    "cursorSettings": {
        "theme": "Cronos-Dynamic-Cursor",
        "size": 24,
        "niri": {"hideWhenTyping": False, "hideAfterInactiveMs": 0},
        "hyprland": {
            "hideOnKeyPress": False,
            "hideOnTouch": False,
            "inactiveTimeout": 0,
            "warpOnMonitorChange": -1
        },
        "dwl": {"cursorHideTimeout": 0},
        "mango": {"cursorHideTimeout": 0}
    },
    # Keep all DMS text roles on the same installed Nerd Font as GTK and Kitty.
    "fontFamily": "JetBrainsMono Nerd Font",
    "monoFontFamily": "JetBrainsMono Nerd Font",
    "displayFontFamily": "JetBrainsMono Nerd Font",
    "fontWeight": 400,
    "fontScale": 1.0,
    "notepadUseMonospace": True,
    "notepadFontFamily": "JetBrainsMono Nerd Font",
    "interfaceStyle": "expressive",
    "barConfigs": [{
    "id": "default", "name": "Cronos", "enabled": True, "position": 1,
    "screenPreferences": ["all"], "showOnLastDisplay": True,
    "leftWidgets": ["powerMenuButton", "launcherButton", "workspaceSwitcher"],
    "centerWidgets": ["clock", "island"],
    "rightWidgets": [
        "music", "weather", "runningApps", "keyboard_layout_name", "capsLockIndicator",
        "network_speed_monitor", "cpuUsage", "memUsage", "cpuTemp", "gpuTemp",
        "diskUsage", "vpn", "idleInhibitor", "systemTray", "privacyIndicator",
        "clipboard", "notepadButton", "colorPicker", "systemUpdate",
        "notificationButton", "battery", "controlCenterButton"
    ],
    "spacing": 4, "innerPadding": 2, "barInsetPadding": -1, "barLengthPadding": 0,
    "barLengthMode": "full", "barLengthPercent": 100, "bottomGap": 0,
    "attachToScreenEdge": False, "followInterfaceStyle": True, "transparency": 1.0,
    "surfaceColor": "default", "surfaceCustomColor": "#6750A4",
    "widgetFollowInterfaceStyle": True, "widgetTransparency": 1.0,
    "squareCorners": False, "noBackground": False, "widgetStyle": "pills",
    "maximizeWidgetIcons": True, "maximizeWidgetText": False, "widgetPadding": 8,
    "batteryColorMode": "theme", "gothCornersEnabled": False,
    "gothCornerRadiusOverride": False, "gothCornerRadiusValue": 12,
    "borderEnabled": False, "borderColor": "primary", "borderOpacity": 1.0,
    "borderThickness": 1, "widgetOutlineEnabled": False, "widgetOutlineColor": "primary",
    "widgetOutlineOpacity": 1.0, "widgetOutlineThickness": 1, "fontScale": 1.0,
    "iconScale": 1.0, "autoHide": False, "autoHideStrict": False, "autoHideDelay": 250,
    "showOnWindowsOpen": False, "openOnOverview": False, "visible": True,
    "popupGapsAuto": True, "popupGapsManual": 4, "maximizeDetection": True,
    "useOverlayLayer": False, "hideOnFullscreen": False, "scrollEnabled": True,
    "scrollXBehavior": "focusWindow", "scrollYBehavior": "workspace",
    "middleClickAction": "none", "rightClickAction": "none",
    "clickActionFollowMouse": False, "shadowIntensity": 0, "shadowOpacity": 60,
    "shadowColorMode": "default", "shadowCustomColor": "#000000",
    "shadowDirectionMode": "inherit", "shadowDirection": "top",
    "clickThrough": False, "hoverPopouts": False, "hoverPopoutDelay": 150
    }]
}

fd, temp_name = tempfile.mkstemp(prefix=".settings.json.cronos-", dir=dms_dir)
temp_path = Path(temp_name)
try:
    os.fchmod(fd, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as stream:
        json.dump(settings, stream, indent=2)
        stream.write("\n")
        stream.flush()
        os.fsync(stream.fileno())
    try:
        os.link(temp_path, settings_path)
    except FileExistsError:
        if settings_path.is_symlink() or not settings_path.is_file():
            fail("a non-regular DMS settings path appeared during initialization; it was preserved.")
        print("DMS settings appeared concurrently; the existing profile was preserved.")
    directory_fd = os.open(dms_dir, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
    try:
        os.fsync(directory_fd)
    finally:
        os.close(directory_fd)
finally:
    try:
        temp_path.unlink()
    except FileNotFoundError:
        pass

if settings_path.exists():
    print("Created a private first-run DMS profile with the native bottom bar and Power Menu.")
