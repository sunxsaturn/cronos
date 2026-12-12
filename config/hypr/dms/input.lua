-- US International with dead keys (XKB "intl" variant).
-- DMS Settings -> Input can adjust these values graphically.
-- Focus follows the pointer; the touchpad uses natural scrolling and tap-to-click.
hl.config({
    input = {
        kb_layout = "us",
        kb_variant = "intl",
        follow_mouse = 1,
        mouse_refocus = true,
        touchpad = {
            natural_scroll = true,
            tap_to_click = true,
        },
    },
})
