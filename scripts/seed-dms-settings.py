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
    # Preserve the user's live DMS wallpaper-derived palette and application integration.
    "animationDuration": 900,
    "bluetoothMprisEnabled": True,
    "blurBorderColor": "primary",
    "blurBorderEnabled": True,
    "blurBorderOpacity": 0.4,
    "blurBorderSeeded": True,
    "blurEnabled": True,
    "blurForegroundLayers": False,
    "blurStrength": 56,
    "clockFormat": "24h",
    "currentThemeCategory": "dynamic",
    "currentThemeName": "dynamic",
    "cursorSettings": {
        "theme": "Cronos-Dynamic-Cursor",
        "size": 24,
        "niri": {"hideWhenTyping": False, "hideAfterInactiveMs": 0},
        "hyprland": {
            "hideOnKeyPress": False,
            "hideOnTouch": False,
            "inactiveTimeout": 0,
            "warpOnMonitorChange": -1,
        },
        "dwl": {"cursorHideTimeout": 0},
        "mango": {"cursorHideTimeout": 0},
    },
    "dankLauncherV2BorderEnabled": False,
    "displayFontFamily": "JetBrainsMono Nerd Font",
    "dmsWindowsFloatingSeeded": ["hyprland"],
    "fadeToDpmsEnabled": False,
    "focusRingEnabled": True,
    "focusRingWidth": 1.5,
    "fontFamily": "JetBrainsMono Nerd Font",
    "fontScale": 1.2,
    "fontWeight": 400,
    "foregroundLayerTransparency": 0,
    "frameEnabled": False,
    "generateThemeAtStartup": True,
    "hyprlandBlurProportional": True,
    "hyprlandGlowEnabled": True,
    "hyprlandGroupbarBlur": True,
    "hyprlandTilingLayout": "dwindle",
    "hyprlandWindowOpacity": 81,
    "hyprlandWobbleEnabled": True,
    "iconThemeDark": "Cronos-Papirus-Dark",
    "iconThemeLight": "Cronos-Papirus-Dark",
    "iconThemePerMode": False,
    "interfaceStyle": "expressive",
    "matugenContrast": 0.0,
    "matugenScheme": "scheme-tonal-spot",
    "matugenSeedColor": "",
    "matugenSmartMode": False,
    "matugenSourceMode": "dominant",
    "matugenSpec": "2025",
    "matugenTargetMonitor": "",
    "matugenTemplateEquibop": True,
    "matugenTemplateFcitx5": True,
    "matugenTemplateFirefox": True,
    "matugenTemplateGtk": True,
    "matugenTemplateHyprland": True,
    "matugenTemplateKitty": True,
    "matugenTemplateQt5ct": True,
    "matugenTemplateQt6ct": True,
    "matugenTemplateQtengine": True,
    "matugenTemplateVencord": True,
    "matugenTemplateVesktop": True,
    "monoFontFamily": "JetBrainsMono Nerd Font",
    "notepadFontFamily": "JetBrainsMono Nerd Font",
    "notepadUseMonospace": True,
    "notificationPopupPosition": 3,
    "osdMediaPlaybackEnabled": True,
    "popupTransparency": 0.8,
    "powerMenuActions": ["reboot", "poweroff"],
    "powerMenuGridLayout": True,
    "radiusStrength": 50,
    "runDmsMatugenTemplates": True,
    "runUserMatugenTemplates": True,
    "showSeconds": True,
    "showWeekNumber": False,
    "syncModeWithPortal": True,
    "terminalOpacity": 80,
    "terminalPalette": "medium",
    "terminalsAlwaysDark": True,
    "barConfigs": [{
        "id": "default",
        "name": "Cronos",
        "enabled": True,
        "position": 1,
        "screenPreferences": ["all"],
        "showOnLastDisplay": True,
        "leftWidgets": [
            "powerMenuButton",
            "launcherButton",
            "workspaceSwitcher",
            "runningApps",
            {"enabled": True, "id": "weather"},
            "network_speed_monitor",
        ],
        "centerWidgets": ["clock"],
        "rightWidgets": [
            "capsLockIndicator",
            "cpuUsage",
            "memUsage",
            "cpuTemp",
            "gpuTemp",
            {"enabled": True, "id": "systemTray"},
            "clipboard",
            "colorPicker",
            "systemUpdate",
            "controlCenterButton",
        ],
        "spacing": 4,
        "innerPadding": 8,
        "barInsetPadding": 10,
        "batteryColorMode": "theme",
        "barLengthPadding": 0,
        "barLengthMode": "full",
        "barLengthPercent": 100,
        "followInterfaceStyle": True,
        "transparency": 1.0,
        "surfaceColor": "default",
        "surfaceCustomColor": "#6750A4",
        "widgetFollowInterfaceStyle": True,
        "widgetTransparency": 1.0,
        "squareCorners": False,
        "noBackground": False,
        "widgetStyle": "pills",
        "maximizeWidgetIcons": True,
        "maximizeWidgetText": False,
        "widgetPadding": 7,
        "widgetOutlineColor": "primary",
        "widgetOutlineEnabled": False,
        "widgetOutlineOpacity": 1.0,
        "widgetOutlineThickness": 1,
        "fontScale": 1.58,
        "iconScale": 1.93,
        "autoHide": False,
        "autoHideStrict": False,
        "autoHideDelay": 250,
        "showOnWindowsOpen": False,
        "openOnOverview": False,
        "visible": True,
        "popupGapsAuto": True,
        "maximizeDetection": True,
        "hideOnFullscreen": False,
        "scrollEnabled": True,
        "middleClickAction": "none",
        "rightClickAction": "none",
        "clickActionFollowMouse": False,
        "shadowIntensity": 0,
        "shadowOpacity": 60,
        "shadowColorMode": "default",
        "shadowCustomColor": "#000000",
        "shadowDirectionMode": "inherit",
        "shadowDirection": "top",
        "borderEnabled": False,
        "borderColor": "primary",
        "borderOpacity": 1.0,
        "borderThickness": 1,
        "gothCornersEnabled": False,
        "gothCornerRadiusOverride": False,
        "gothCornerRadiusValue": 12,
        "island": True,
        "islandAlongOffset": 0,
        "islandCompactThickness": 48,
        "islandFloating": False,
        "islandHighContrast": False,
        "islandHomeClockDisplay": "both",
        "islandHomeLayout": [
            {"id": "media", "enabled": True},
            {"id": "clock", "enabled": True},
            {"id": "notifications", "enabled": True},
            {"id": "privacy", "enabled": True},
            {"id": "workspaces", "enabled": False},
            {"id": "weather", "enabled": False},
            {"id": "status", "enabled": False},
            {"id": "volume", "enabled": False},
            {"id": "brightness", "enabled": False},
            {"id": "keyboardLayout", "enabled": False},
            {"id": "tray", "enabled": False},
        ],
        "islandInteractionMode": "hybrid",
        "islandMediaLyrics": True,
        "islandNotch": False,
        "islandOuterGap": 4,
        "islandPalette": "dim",
        "islandPlacement": "free",
        "islandReserveThickness": 63,
        "islandRouteClipboard": "island",
        "islandRouteControlCenter": "island",
        "islandRouteDash": "island",
        "islandRouteLauncher": "island",
        "islandRouteMedia": "island",
        "islandRouteNotificationCenter": "island",
        "islandRoutePowerMenu": "island",
        "islandRouteWallpaper": "island",
        "islandRouteWeather": "island",
        "islandWidgetStash": {"sectionId": "center"},
    }],
    "dockConfigs": [{
        "id": "dock",
        "enabled": False,
        "autoHide": False,
        "borderColor": "surfaceText",
        "borderEnabled": False,
        "borderOpacity": 1.0,
        "borderThickness": 1,
        "followInterfaceStyle": True,
        "iconSize": 46,
        "indicatorStyle": "circle",
        "isolateDisplays": False,
        "itemSpacing": 10,
        "launcherEnabled": True,
        "launcherLogoBrightness": 0.5,
        "launcherLogoColorOverride": "",
        "launcherLogoContrast": 1.0,
        "launcherLogoMode": "os",
        "launcherLogoSizeOffset": 0,
        "magnificationScale": 130,
        "maxVisibleApps": 0,
        "maxVisibleRunningApps": 0,
        "position": 1,
        "restoreSpecialWorkspaceOnClick": False,
        "screenPreferences": ["all"],
        "showOnFullscreen": False,
        "showOnLastDisplay": True,
        "showOverflowBadge": True,
        "showTrash": False,
        "smartAutoHide": False,
        "spacing": 10,
        "taskbarAlign": "center",
        "transparency": 1.0,
        "widgetExpansion": "popout",
        "widgets": [
            {"enabled": True, "widgetId": "dockLauncher"},
            {"enabled": True, "widgetId": "appsDock"},
            {"enabled": True, "widgetId": "dockTrash"},
        ],
        "middleClickAction": "close",
    }],
    "weatherProviders": [
        {"enabled": True, "id": "openmeteo"},
        {"enabled": True, "id": "metno"},
    ],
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
