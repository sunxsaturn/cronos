-- US International with dead keys (XKB "intl" variant).
-- DMS Settings -> Input can adjust this without editing Lua.
-- Focus follows the pointer by default; DMS can change it graphically.
hl.config({
    input = {
        kb_layout = "us",
        kb_variant = "intl",
        follow_mouse = 1,
        mouse_refocus = true,
    },
})
