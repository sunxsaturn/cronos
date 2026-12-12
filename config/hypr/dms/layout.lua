-- Cronos starting values; DMS Settings can change these graphically.
-- Matugen owns the dynamic palette; do not hard-code border colors here.

hl.config({
    general = {
        gaps_in = 4,
        gaps_out = 4,
        border_size = 2,
        resize_on_border = false,
        layout = "dwindle",
    },
    dwindle = {
        preserve_split = false,
        smart_split = true,
        force_split = 0,
    },
    decoration = {
        rounding = 16,
        active_opacity = 0.81,
        inactive_opacity = 0.81,
        blur = {
            enabled = true,
            size = 9,
            passes = 2,
            proportional = true,
        },
        glow = {
            enabled = true,
            range = 5,
            render_power = 4,
        },
        wobble = {
            enabled = true,
            intensity = 0.2,
            stiffness = 200,
        },
    },
    group = {
        groupbar = {
            blur = true,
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

-- Preserve the live DMS layer behavior, including the stable island drag target.
hl.layer_rule({
    match = { namespace = "^dms:dankisland$" },
    no_anim = true,
})
hl.layer_rule({
    match = { namespace = "^dms:.*$" },
    xray = true,
})
hl.layer_rule({
    match = { namespace = "^dms:bar$" },
    xray = true,
})
hl.layer_rule({
    match = { namespace = "^dms:dankisland$" },
    xray = true,
})
