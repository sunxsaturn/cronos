-- cronos user shortcuts for DMS 2.1 + Hyprland 0.57+.
-- DMS owns this fragment and exposes shortcuts in its graphical settings UI.
-- Do not put custom shortcuts in the generated binds.lua file.

local mod = "SUPER"
local home = os.getenv("HOME") or ""
local screenshot_command = home .. "/.local/bin/cronos-screenshot"

hl.bind(mod .. " + RETURN", hl.dsp.exec_cmd("kitty"), {
    description = "Open Kitty terminal",
})
hl.bind(mod .. " + D", hl.dsp.exec_cmd("dms ipc call spotlight toggle"), {
    description = "Open DMS search",
})
hl.bind(mod .. " + Q", hl.dsp.exec_cmd("hyprctl dispatch killactive"), {
    description = "Close focused window",
})
hl.bind(mod .. " + R", hl.dsp.exec_cmd("firefox"), {
    description = "Open Firefox",
})
hl.bind(mod .. " + LEFT", hl.dsp.focus({ direction = "l" }), {
    description = "Focus window to the left",
})
hl.bind(mod .. " + RIGHT", hl.dsp.focus({ direction = "r" }), {
    description = "Focus window to the right",
})
hl.bind(mod .. " + UP", hl.dsp.focus({ direction = "u" }), {
    description = "Focus window above",
})
hl.bind(mod .. " + DOWN", hl.dsp.focus({ direction = "d" }), {
    description = "Focus window below",
})
hl.bind(mod .. " + PRINT", hl.dsp.exec_cmd(screenshot_command), {
    description = "Capture a region, save PNG, and copy it",
})

-- DMS-native panels and session actions. Power actions are manual-only.
hl.bind(mod .. " + X", hl.dsp.exec_cmd("dms ipc call powermenu toggle"), {
    description = "Open the DMS power menu",
})
hl.bind(mod .. " + L", hl.dsp.exec_cmd("dms ipc call lock lock"), {
    description = "Lock the session manually",
})
hl.bind(mod .. " + V", hl.dsp.exec_cmd("dms ipc call clipboard toggle"), {
    description = "Open DMS clipboard history",
})
hl.bind(mod .. " + N", hl.dsp.exec_cmd("dms ipc call notifications toggle"), {
    description = "Open DMS notification center",
})
hl.bind(mod .. " + A", hl.dsp.exec_cmd("dms ipc call control-center toggle"), {
    description = "Open DMS Control Center",
})
hl.bind(mod .. " + M", hl.dsp.exec_cmd("dms ipc call dash toggle media"), {
    description = "Open DMS media dashboard",
})
hl.bind(mod .. " + W", hl.dsp.exec_cmd("dms ipc call dash toggle wallpaper"), {
    description = "Open DMS wallpaper dashboard",
})
hl.bind(mod .. " + SHIFT + N", hl.dsp.exec_cmd("dms ipc call notepad open"), {
    description = "Open DMS notepad",
})
hl.bind(mod .. " + SHIFT + S", hl.dsp.exec_cmd("dms ipc call settings focusOrToggle"), {
    description = "Open DMS settings",
})
hl.bind("CTRL + ALT + ESC", hl.dsp.exec_cmd("dms ipc call processlist focusOrToggle"), {
    description = "Open DMS process monitor",
})

-- Fn-row behavior depends on the keysyms emitted by the physical keyboard.
-- Validate the actual Fn events with wev after the fresh Arch installation.
-- Use DMS's native MPRIS IPC so media controls share its media integration.
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("dms ipc call mpris previous"), {
    description = "Previous track",
})
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("dms ipc call mpris playPause"), {
    description = "Play or pause media",
})
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("dms ipc call mpris next"), {
    description = "Next track",
})

-- Use DMS audio IPC so its PipeWire control and on-screen feedback stay integrated.
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("dms ipc call audio mute"), {
    description = "Mute or unmute the default output",
})
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("dms ipc call audio decrement 5"), {
    description = "Lower output volume by 5%",
})
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("dms ipc call audio increment 5"), {
    description = "Raise output volume by 5%",
})
