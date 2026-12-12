-- Cronos-only shortcuts for DMS 2.1 + Hyprland 0.57+.
-- Keep this file limited to user-owned overrides; DMS continues to own its
-- standard window navigation, panel, launcher and power-menu bindings.

-- Normal tiled Kitty windows. The window-state guard below prevents clients
-- from reopening fullscreen/maximized after the first OS window.
hl.unbind("SUPER + Return")
hl.bind("SUPER + Return", hl.dsp.exec_cmd("kitty --single-instance=no --start-as=normal"), {
    description = "Open a normal Kitty window",
})
-- Super+T is intentionally unbound in the live DMS profile.
hl.unbind("SUPER + T")

-- DMS regenerates windowrules.lua from its graphical editor. Keep this
-- mandatory Kitty rule in Cronos-owned binds-user.lua so DMS cannot replace it.
hl.window_rule({
    name = "cronos-kitty-window-state-guard",
    match = { class = "^(kitty)$" },
    fullscreen = false,
    fullscreen_state = "0 0",
    maximize = false,
    tile = true,
    pseudo = false,
    suppress_event = "fullscreen maximize fullscreenoutput",
})

-- Region screenshot: save the PNG and copy the exact same image to clipboard.
hl.unbind("SUPER + PRINT")
hl.bind("SUPER + PRINT", hl.dsp.exec_cmd((os.getenv("HOME") or "") .. "/.local/bin/cronos-screenshot"), {
    description = "Capture a region, save PNG, and copy it",
})

-- DMS quick-access shortcuts from the current user profile.
hl.unbind("CTRL + ALT + F")
hl.bind("CTRL + ALT + F", hl.dsp.exec_cmd("firefox"), {
    description = "Open Firefox",
})
hl.unbind("CTRL + ALT + N")
hl.bind("CTRL + ALT + N", hl.dsp.exec_cmd("dms ipc call notifications toggle"), {
    description = "Open DMS notification center",
})
hl.unbind("CTRL + ALT + W")
hl.bind("CTRL + ALT + W", hl.dsp.exec_cmd("dms ipc call dash toggle wallpaper"), {
    description = "Open DMS wallpaper dashboard",
})
hl.unbind("CTRL + ALT + S")
hl.bind("CTRL + ALT + S", hl.dsp.exec_cmd("dms ipc call settings focusOrToggle"), {
    description = "Open DMS settings",
})
hl.unbind("CTRL + ALT + Escape")
hl.bind("CTRL + ALT + Escape", hl.dsp.exec_cmd("dms ipc call processlist focusOrToggle"), {
    description = "Open DMS process monitor",
})

-- Keep the user's media controls and five-percent volume increments.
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

-- Replace any DMS or previous user binding on these requested keys.
hl.unbind("SUPER + D")
hl.bind("SUPER + D", hl.dsp.exec_cmd("dms ipc call launcher toggleWith apps"), { description = "Open the application launcher" })
hl.unbind("SUPER + E")
hl.bind("SUPER + E", hl.dsp.exec_cmd("thunar"), { description = "Open Thunar" })
hl.unbind("SUPER + R")
hl.bind("SUPER + R", hl.dsp.exec_cmd("firefox"), { description = "Open Firefox" })
