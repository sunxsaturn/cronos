local config_path = assert(arg[1], "usage: lua test-swayimg-config.lua config/swayimg/init.lua")

local function fake_mode()
    local object = {
        handlers = {},
        calls = {},
        scale = 1.0,
    }
    return setmetatable(object, {
        __index = function(self, key)
            if key == "on_key" then
                return function(name, callback)
                    self.handlers[name] = callback
                end
            end
            if key == "on_scroll" then
                return function(callback)
                    self.scroll_handler = callback
                end
            end
            return function(...)
                self.calls[#self.calls + 1] = { method = key, args = { ... } }
            end
        end,
    })
end

local swayimg = {
    mode = "unset",
    fullscreen = false,
    text = { visible = false },
    imagelist = {},
    viewer = fake_mode(),
    slideshow = fake_mode(),
    get_mouse_pos = function()
        return { x = 40, y = 70 }
    end,
}
local environment = setmetatable({ swayimg = swayimg }, { __index = _G })
local chunk, load_error = loadfile(config_path, "t", environment)
assert(chunk, load_error)
chunk()

local function check(condition, message)
    assert(condition, message)
    print("PASS: " .. message)
end

local function last_call(object, method)
    for i = #object.calls, 1, -1 do
        if object.calls[i].method == method then
            return object.calls[i]
        end
    end
    return nil
end

check(swayimg.mode == "viewer", "viewer mode is the startup mode")
check(swayimg.fullscreen == true, "fullscreen is enabled at startup")
check(swayimg.decoration == false, "window decorations are disabled")
check(swayimg.imagelist.order == "numeric", "neighbor navigation uses natural numeric ordering")
check(swayimg.imagelist.adjacent == true, "neighboring files are loaded when one image is opened")
check(swayimg.viewer.default_scale == "real", "viewer opens images at 100 percent")
check(swayimg.viewer.loop == true, "viewer image navigation loops")
check(swayimg.text.visible == true, "metadata overlay is visible initially")
check(swayimg.viewer.text.topleft[1]:find("{name}", 1, true) ~= nil, "overlay includes filename")
check(swayimg.viewer.text.topleft[2]:find("{format}", 1, true) ~= nil, "overlay includes image format")
check(swayimg.viewer.text.topleft[3]:find("{sizehr}", 1, true) ~= nil, "overlay includes human-readable file size")
check(swayimg.viewer.text.topright[1]:find("{frame.width}", 1, true) ~= nil, "overlay includes image dimensions")
check(swayimg.slideshow.timeout == 5, "slideshow starts at five seconds per image")
check(swayimg.slideshow.loop == true, "slideshow loops by default")

swayimg.viewer.handlers.left()
check(last_call(swayimg.viewer, "open").args[1] == "prev", "left arrow opens the previous image")
swayimg.viewer.handlers.right()
check(last_call(swayimg.viewer, "open").args[1] == "next", "right arrow opens the next image")

swayimg.viewer.handlers["]"]()
check(last_call(swayimg.viewer, "rotate").args[1] == 90, "right bracket rotates the current view clockwise")
swayimg.viewer.handlers["["]()
check(last_call(swayimg.viewer, "rotate").args[1] == 270, "left bracket rotates the current view counter-clockwise")

swayimg.viewer.handlers.t()
check(swayimg.text.visible == false, "T toggles the metadata overlay")
swayimg.viewer.handlers.t()
check(swayimg.text.visible == true, "T can restore the metadata overlay")

swayimg.viewer.scroll_handler("", 0, 1)
local zoom = last_call(swayimg.viewer, "set_abs_scale")
check(zoom.args[1] < 1.0 and zoom.args[2] == 40 and zoom.args[3] == 70, "mouse wheel zooms around the pointer")

swayimg.mode = "slideshow"
swayimg.slideshow.handlers.plus()
check(swayimg.slideshow.timeout == 6, "plus increases the slideshow interval")
swayimg.slideshow.handlers.minus()
check(swayimg.slideshow.timeout == 5, "minus decreases the slideshow interval")
swayimg.slideshow.handlers["Ctrl-r"]()
check(swayimg.imagelist.order == "random", "Ctrl+R selects random slideshow order")
swayimg.slideshow.handlers["Ctrl-n"]()
check(swayimg.imagelist.order == "numeric", "Ctrl+N restores sequential slideshow order")
swayimg.slideshow.handlers.l()
check(swayimg.slideshow.loop == false, "L toggles slideshow looping off")
swayimg.slideshow.handlers.l()
check(swayimg.slideshow.loop == true, "L toggles slideshow looping on")
swayimg.slideshow.handlers.left()
check(last_call(swayimg.slideshow, "open").args[1] == "prev", "left arrow navigates backward during slideshow")
swayimg.slideshow.handlers.right()
check(last_call(swayimg.slideshow, "open").args[1] == "next", "right arrow navigates forward during slideshow")
swayimg.slideshow.handlers.s()
check(swayimg.mode == "viewer", "S stops the slideshow and returns to the viewer")

-- The profile deliberately contains no file export, remove, rename or save operation.
local source = assert(io.open(config_path, "r")):read("*a")
check(not source:find("viewer.export", 1, true), "viewer has no export binding")
check(not source:find("slideshow.export", 1, true), "slideshow has no export binding")
check(not source:find("os.remove", 1, true), "profile does not delete original files")
check(not source:find("os.rename", 1, true), "profile does not rename original files")

print("\nSwayimg config tests passed.")
