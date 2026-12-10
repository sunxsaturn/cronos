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

-- Fn-row behavior depends on the keysyms emitted by the physical keyboard.
-- Validate the actual Fn events with wev after the fresh Arch installation.
hl.bind("XF86AudioPrev", hl.dsp.exec_cmd("playerctl previous"), {
    description = "Previous track",
})
hl.bind("XF86AudioPlay", hl.dsp.exec_cmd("playerctl play-pause"), {
    description = "Play or pause media",
})
hl.bind("XF86AudioNext", hl.dsp.exec_cmd("playerctl next"), {
    description = "Next track",
})

-- PipeWire volume controls. The upper bound prevents accidental amplification.
hl.bind("XF86AudioMute", hl.dsp.exec_cmd("wpctl set-mute @DEFAULT_AUDIO_SINK@ toggle"), {
    description = "Mute or unmute the default output",
})
hl.bind("XF86AudioLowerVolume", hl.dsp.exec_cmd("wpctl set-volume @DEFAULT_AUDIO_SINK@ 5%-"), {
    description = "Lower output volume",
})
hl.bind("XF86AudioRaiseVolume", hl.dsp.exec_cmd("wpctl set-volume -l 1.0 @DEFAULT_AUDIO_SINK@ 5%+"), {
    description = "Raise output volume",
})
