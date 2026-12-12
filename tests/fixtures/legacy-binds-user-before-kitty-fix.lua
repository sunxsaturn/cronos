-- Cronos-only shortcuts for DMS 2.1 + Hyprland 0.57+.
-- DMS already owns Super+Return (Kitty), Super+Q, Super+Arrow focus,
-- Super+X/A/V/M/N and its standard media keys. Do not duplicate them here.

local home = os.getenv("HOME") or ""
local screenshot_command = home .. "/.local/bin/cronos-screenshot"

hl.bind("SUPER + PRINT", hl.dsp.exec_cmd(screenshot_command), {
    description = "Capture a region, save PNG, and copy it",
})
hl.bind("CTRL + ALT + F", hl.dsp.exec_cmd("firefox"), {
    description = "Open Firefox",
})
hl.bind("CTRL + ALT + N", hl.dsp.exec_cmd("dms ipc call notifications toggle"), {
    description = "Open DMS notification center",
})
hl.bind("CTRL + ALT + W", hl.dsp.exec_cmd("dms ipc call dash toggle wallpaper"), {
    description = "Open DMS wallpaper dashboard",
})
hl.bind("CTRL + ALT + S", hl.dsp.exec_cmd("dms ipc call settings focusOrToggle"), {
    description = "Open DMS settings",
})
hl.bind("CTRL + ALT + Escape", hl.dsp.exec_cmd("dms ipc call processlist focusOrToggle"), {
    description = "Open DMS process monitor",
})

-- Replace DMS's native media handlers before binding the approved 5% volume steps.
hl.unbind("XF86AudioPrev")
hl.unbind("XF86AudioPlay")
hl.unbind("XF86AudioNext")
hl.unbind("XF86AudioMute")
hl.unbind("XF86AudioLowerVolume")
hl.unbind("XF86AudioRaiseVolume")

hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("dms ipc call mpris previous"), {
    description = "Previous track",
})
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("dms ipc call mpris playPause"), {
    description = "Play or pause media",
})
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("dms ipc call mpris next"), {
    description = "Next track",
})
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("dms ipc call audio mute"), {
    description = "Mute or unmute the default output",
})
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("dms ipc call audio decrement 5"), {
    description = "Lower output volume by 5%",
})
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("dms ipc call audio increment 5"), {
    description = "Raise output volume by 5%",
})
