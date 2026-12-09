-- cronos Swayimg profile for the official Arch Extra Swayimg 5.7 package.
-- Configuration is installed as ~/.config/swayimg/init.lua.
-- No image export, save, remove, rename, or metadata-write action is bound.

swayimg.mode = "viewer"
swayimg.fullscreen = true
swayimg.decoration = false
swayimg.antialiasing = true
swayimg.exif_orientation = true

-- Numeric order gives 1, 2, 10 rather than 1, 10, 2.
-- Include neighboring files when launched with a single image.
swayimg.imagelist.order = "numeric"
swayimg.imagelist.recursive = false
swayimg.imagelist.adjacent = true
swayimg.imagelist.fsmon = true

-- Metadata overlay is visible at startup and can be toggled with T.
swayimg.text.visible = true
-- Keep image metadata visible for a full day; T can hide/show it sooner.
swayimg.text.timeout = 86400
swayimg.text.status_timeout = 3
swayimg.text.font = "JetBrainsMono Nerd Font Mono"
swayimg.text.size = 14
swayimg.text.spacing = 4
swayimg.text.padding = 14
swayimg.text.color = 0xffe8eaf2
swayimg.text.background = 0xa0000000
swayimg.text.shadow = 0x80000000

local metadata_overlay = {
    topleft = {
        "File:\t{name}",
        "Format:\t{format}",
        "File size:\t{sizehr}",
    },
    topright = {
        "Resolution:\t{frame.width} x {frame.height}",
        "Image:\t{list.index} / {list.total}",
    },
    bottomleft = {
        "Zoom:\t{scale}",
    },
}

swayimg.viewer.default_scale = "real"
swayimg.viewer.default_position = "center"
swayimg.viewer.loop = true
swayimg.viewer.text = metadata_overlay
swayimg.viewer.set_window_background(0xff0b0e19)

swayimg.slideshow.timeout = 5
swayimg.slideshow.default_scale = "real"
swayimg.slideshow.default_position = "center"
swayimg.slideshow.loop = true
swayimg.slideshow.text = metadata_overlay
swayimg.slideshow.set_window_background(0xff0b0e19)

-- Viewer controls: arrow keys move between adjacent images. PgUp/PgDn
-- remain available as additional previous/next controls.
swayimg.viewer.on_key("left", function()
    swayimg.viewer.open("prev")
end)
swayimg.viewer.on_key("right", function()
    swayimg.viewer.open("next")
end)
swayimg.viewer.on_key("t", function()
    swayimg.text.visible = not swayimg.text.visible
end)
swayimg.viewer.on_key("f", function()
    swayimg.fullscreen = not swayimg.fullscreen
end)
swayimg.viewer.on_key("]", function()
    swayimg.viewer.rotate(90)
end)
swayimg.viewer.on_key("[", function()
    swayimg.viewer.rotate(270)
end)
swayimg.viewer.on_key("equal", function()
    local scale = swayimg.viewer.scale
    swayimg.viewer.scale = scale + scale / 10
end)
swayimg.viewer.on_key("minus", function()
    local scale = swayimg.viewer.scale
    swayimg.viewer.scale = math.max(0.05, scale - scale / 10)
end)
swayimg.viewer.on_key("backspace", function()
    swayimg.viewer.reset()
end)
swayimg.viewer.on_key("s", function()
    swayimg.mode = "slideshow"
end)

-- The wheel zooms around the pointer position, without requiring Ctrl.
swayimg.viewer.on_scroll(function(_, _, vertical)
    if vertical and vertical ~= 0 then
        local mouse = swayimg.get_mouse_pos()
        local scale = swayimg.viewer.scale
        swayimg.viewer.set_abs_scale(
            math.max(0.05, scale - scale * vertical / 10),
            mouse.x,
            mouse.y
        )
    end
end)

-- Slideshow starts sequentially at five seconds per image. The following
-- controls adjust interval and playback without editing this file.
local slideshow_interval = 5
local slideshow_random = false
local slideshow_loop = true

swayimg.slideshow.on_key("left", function()
    swayimg.slideshow.open("prev")
end)
swayimg.slideshow.on_key("right", function()
    swayimg.slideshow.open("next")
end)
swayimg.slideshow.on_key("t", function()
    swayimg.text.visible = not swayimg.text.visible
end)
swayimg.slideshow.on_key("s", function()
    swayimg.mode = "viewer"
end)
swayimg.slideshow.on_key("Escape", function()
    swayimg.mode = "viewer"
end)
swayimg.slideshow.on_key("]", function()
    swayimg.slideshow.rotate(90)
end)
swayimg.slideshow.on_key("[", function()
    swayimg.slideshow.rotate(270)
end)
swayimg.slideshow.on_key("plus", function()
    slideshow_interval = math.min(300, slideshow_interval + 1)
    swayimg.slideshow.timeout = slideshow_interval
    swayimg.text.status = "Slideshow interval: " .. slideshow_interval .. " seconds"
end)
swayimg.slideshow.on_key("minus", function()
    slideshow_interval = math.max(1, slideshow_interval - 1)
    swayimg.slideshow.timeout = slideshow_interval
    swayimg.text.status = "Slideshow interval: " .. slideshow_interval .. " seconds"
end)
swayimg.slideshow.on_key("Ctrl-r", function()
    slideshow_random = true
    swayimg.imagelist.order = "random"
    swayimg.text.status = "Slideshow order: random"
end)
swayimg.slideshow.on_key("Ctrl-n", function()
    slideshow_random = false
    swayimg.imagelist.order = "numeric"
    swayimg.text.status = "Slideshow order: sequential"
end)
swayimg.slideshow.on_key("l", function()
    slideshow_loop = not slideshow_loop
    swayimg.slideshow.loop = slideshow_loop
    swayimg.text.status = slideshow_loop and "Loop enabled" or "Loop disabled"
end)
