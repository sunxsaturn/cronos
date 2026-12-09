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
