-- Cronos starting values; DMS Settings can change these graphically.
-- DMS owns this module under ~/.config/hypr/dms/layout.lua.
-- Matugen owns the dynamic palette; do not hard-code border colors here.

hl.config({
    general = {
        gaps_in = 6,
        gaps_out = 10,
        border_size = 2,
        layout = "dwindle",
    },
    dwindle = {
        preserve_split = true,
        pseudotile = true,
    },
    decoration = {
        rounding = 12,
        active_opacity = 0.8,
        inactive_opacity = 0.6,
        blur = {
            enabled = true,
            size = 5,
            passes = 2,
        },
    },
})

-- The AOC Q27G2SG4 supports 2560x1440 @ 155 Hz. highrr avoids its 59.95 Hz fallback.
hl.monitor({
    output = "",
    mode = "highrr",
    position = "auto",
    scale = 1.25,
})

hl.layer_rule({
    match = { namespace = "dms" },
    no_anim = true,
})
