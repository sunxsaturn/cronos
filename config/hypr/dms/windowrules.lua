-- DMS Settings -> Applications -> Window rules can edit these graphically.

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
hl.window_rule({
    name = "cronos-papers-document-tabs",
    match = { class = "^(org\\.gnome\\.Papers)$" },
    group = "set",
})
hl.window_rule({
    name = "cronos-modal-dialogs",
    match = { modal = true },
    float = true,
})
hl.window_rule({
    name = "cronos-dms-floating-windows",
    match = { class = "^(dev\\.duxlabs\\.shell|com\\.danklinux\\.dms)$" },
    float = true,
})
hl.window_rule({
    name = "cronos-dms-window-opaque",
    match = { class = "^(dev\\.duxlabs\\.shell|com\\.danklinux\\.dms)$" },
    opaque = true,
})
