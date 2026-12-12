-- DMS Settings -> Applications -> Window rules can edit these graphically.

-- Kitty starts as a normal tiled window, including subsequent OS windows.
-- Keep both the compositor and client fullscreen states clear, and ignore
-- app-originated fullscreen/maximize requests. Manual compositor shortcuts
-- remain available.
hl.window_rule({
    name = "cronos-kitty-start-tiled",
    match = { class = "^(kitty)$" },
    fullscreen = false,
    fullscreen_state = "0 0",
    maximize = false,
    tile = true,
    suppress_event = "fullscreen maximize fullscreenoutput",
})

hl.window_rule({
    name = "cronos-firefox-workspace",
    match = { class = "^(firefox)$" },
    workspace = "1 silent",
})
hl.window_rule({
    name = "cronos-spotify-workspace",
    match = { class = "^(Spotify|spotify)$" },
    workspace = "1 silent",
})
hl.window_rule({
    name = "cronos-steam-workspace",
    match = { class = "^(steam|steam_app_[0-9]+)$" },
    workspace = "2 silent",
})
hl.window_rule({
    name = "cronos-discord-workspace",
    match = { class = "^(discord|Discord)$" },
    workspace = "2 silent",
})
-- Papers opens separate document windows; Hyprland groups them as tabs.
-- This keeps document switching in the desktop without replacing Papers.
hl.window_rule({
    name = "cronos-papers-document-tabs",
    match = { class = "^(org\\.gnome\\.Papers)$" },
    group = "set",
})
hl.window_rule({
    name = "cronos-modal-dialogs",
    match = { modal = true },
    float = true,
    center = true,
})
hl.window_rule({
    name = "cronos-dms-shell",
    match = { class = "^(dev\\.duxlabs\\.shell)$" },
    float = true,
    center = true,
})
