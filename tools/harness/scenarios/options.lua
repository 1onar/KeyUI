-- The Options panel (Settings.lua): every control reads and writes what it says, every
-- dropdown offers values the addon understands, the three buttons do their job.
local T = ...
local H, addon = T.H, T.addon

T.login(T.settings())
T.open()

local P = H.proxy_settings
local function set(variable, value)
    Settings.SetValue(variable, value)
    H.flush()
end

T.case("every control is complete", function()
    local expected = {
        KEYUI_MINIMAP_BUTTON = "checkbox", KEYUI_SHOW_KEYBOARD = "checkbox", KEYUI_SHOW_MOUSE = "checkbox",
        KEYUI_SHOW_CONTROLLER = "checkbox", KEYUI_FRAME_BUTTONS = "dropdown", KEYUI_KEY_STYLE = "dropdown",
        KEYUI_KEY_OPACITY = "slider", KEYUI_COMBAT_MODE = "dropdown", KEYUI_FONT_FACE = "dropdown",
        KEYUI_FONT_SIZE = "slider",
    }
    for variable, control in pairs(expected) do
        local proxy = P[variable]
        if T.check(proxy ~= nil, "%s is not registered", variable) then
            T.check(proxy.control == control, "%s is a %s", variable, tostring(proxy.control))
            T.check(type(proxy.name) == "string" and #proxy.name > 0 and type(proxy.tooltip) == "string" and #proxy.tooltip > 10,
                "%s has no name or tooltip", variable)
            local value = proxy.get()
            T.check(type(value) == proxy.type, "%s reads a %s, declared %s", variable, type(value), tostring(proxy.type))
            T.check(type(proxy.default) == proxy.type, "%s: the default is a %s", variable, type(proxy.default))
            if control == "dropdown" then
                local options, has_value, has_default = proxy.options(), false, false
                T.check(#options >= 2, "%s offers %d values", variable, #options)
                for _, option in ipairs(options) do
                    has_value = has_value or option[1] == value
                    has_default = has_default or option[1] == proxy.default
                    T.check(type(option[2]) == "string" and #option[2] > 0, "%s: value %s has no label", variable, tostring(option[1]))
                end
                T.check(has_value and has_default, "%s: value %s or default %s is not on offer", variable, tostring(value),
                    tostring(proxy.default))
            elseif control == "slider" then
                local slider = proxy.slider
                T.check(slider.min < slider.max and slider.step > 0 and value >= slider.min and value <= slider.max
                    and proxy.default >= slider.min and proxy.default <= slider.max,
                    "%s: %s (default %s) outside %s..%s", variable, tostring(value), tostring(proxy.default),
                    tostring(slider.min), tostring(slider.max))
            end
        end
    end
    for variable in pairs(P) do
        T.check(expected[variable] ~= nil, "%s is registered and not checked here", variable)
    end
    T.check(P.KEYUI_KEY_OPACITY.slider.formatter(55) == "55%", "the opacity label reads %s",
        tostring(P.KEYUI_KEY_OPACITY.slider.formatter(55)))

    -- What "Defaults" in the panel goes back to, and how far the sliders reach.
    local defaults = {
        KEYUI_MINIMAP_BUTTON = true, KEYUI_SHOW_KEYBOARD = false, KEYUI_SHOW_MOUSE = false,
        KEYUI_SHOW_CONTROLLER = false, KEYUI_FRAME_BUTTONS = "transparent", KEYUI_KEY_STYLE = "keycap",
        KEYUI_KEY_OPACITY = 100, KEYUI_COMBAT_MODE = "close", KEYUI_FONT_FACE = "Expressway", KEYUI_FONT_SIZE = 16,
    }
    for variable, default in pairs(defaults) do
        T.check(P[variable] and P[variable].default == default, "%s: the default is %s, expected %s", variable,
            tostring(P[variable] and P[variable].default), tostring(default))
    end
    local function range(variable, min, max, step)
        local slider = P[variable].slider
        T.check(slider.min == min and slider.max == max and slider.step == step, "%s goes from %s to %s in steps of %s",
            variable, tostring(slider.min), tostring(slider.max), tostring(slider.step))
    end
    range("KEYUI_KEY_OPACITY", 20, 100, 5)
    range("KEYUI_FONT_SIZE", 10, 24, 1)
end)

T.case("Minimap Button", function()
    local mark = #H.printed
    set("KEYUI_MINIMAP_BUTTON", false)
    T.check(keyui_settings.minimap.hide == true and H.minimap_shown == false and T.printed(mark, "disabled"),
        "off: hide %s, shown %s", tostring(keyui_settings.minimap.hide), tostring(H.minimap_shown))
    T.check(P.KEYUI_MINIMAP_BUTTON.get() == false, "the checkbox still reads on")
    set("KEYUI_MINIMAP_BUTTON", true)
    T.check(keyui_settings.minimap.hide == false and H.minimap_shown == true and T.printed(mark, "enabled"),
        "on: hide %s, shown %s", tostring(keyui_settings.minimap.hide), tostring(H.minimap_shown))
end)

T.case("Show Keyboard, Mouse, Controller", function()
    local frames = { KEYBOARD = "keyboard_frame", MOUSE = "mouse_image", CONTROLLER = "controller_frame" }
    for device, field in pairs(frames) do
        local variable, setting = "KEYUI_SHOW_" .. device, "show_" .. device:lower()
        set(variable, false)
        T.check(keyui_settings[setting] == false and not addon[field]:IsShown() and P[variable].get() == false,
            "%s off: setting %s, frame %s", device, tostring(keyui_settings[setting]), tostring(addon[field]:IsShown()))
        set(variable, true)
        T.check(keyui_settings[setting] == true and addon[field]:IsShown() and P[variable].get() == true,
            "%s on: setting %s, frame %s", device, tostring(keyui_settings[setting]), tostring(addon[field]:IsShown()))
    end
end)

T.case("Frame Buttons", function()
    local frame = addon.keyboard_frame
    local buttons = { "close_button", "controls_button", "options_button", "menu_button" }
    local function shown()
        local count = 0
        for _, name in ipairs(buttons) do
            if frame[name] and frame[name]:IsShown() then count = count + 1 end
        end
        return count
    end
    local all = shown()
    T.check(all >= 3, "only %d buttons on the keyboard frame", all)
    local mark = #H.printed
    set("KEYUI_FRAME_BUTTONS", "hidden")
    T.check(keyui_settings.frame_buttons == "hidden" and shown() == 0 and T.printed(mark, "/keyui options"),
        "hidden: %d buttons shown, setting %s", shown(), tostring(keyui_settings.frame_buttons))
    frame._mouse_over = true
    H.run_script(frame, "OnEnter")
    H.frame(0.2)
    T.check(shown() == 0, "hidden: the pointer brings %d buttons back", shown())
    set("KEYUI_FRAME_BUTTONS", "mouseover")
    H.frame(0.2)
    T.check(shown() == all, "mouseover with the pointer on the frame: %d of %d buttons", shown(), all)
    frame._mouse_over = false
    H.run_script(frame, "OnLeave")
    H.frame(0.5)
    H.flush()
    T.check(shown() == 0, "mouseover with the pointer away: %d buttons", shown())
    set("KEYUI_FRAME_BUTTONS", "transparent")
    T.check(shown() == all and frame.controls_button:GetAlpha() < 1, "transparent: %d of %d buttons at alpha %s", shown(),
        all, tostring(frame.controls_button:GetAlpha()))
    Settings.SetValue("KEYUI_FRAME_BUTTONS", "bogus")
    P.KEYUI_FRAME_BUTTONS.set("bogus")
    T.check(keyui_settings.frame_buttons == "transparent", "an unknown mode is taken: %s", tostring(keyui_settings.frame_buttons))
end)

T.case("Key Style", function()
    local key = T.key("keyboard", "1")
    for _, option in ipairs(P.KEYUI_KEY_STYLE.options()) do
        set("KEYUI_KEY_STYLE", option[1])
        T.check(addon:GetKeyStyle() == option[1] and key.key_style == option[1], "%s: the setting is %s, key 1 is drawn as %s",
            option[1], tostring(addon:GetKeyStyle()), tostring(key.key_style))
    end
    P.KEYUI_KEY_STYLE.set("bogus")
    T.check(P.KEYUI_KEY_STYLE.get() ~= "bogus", "an unknown key style is taken")
    set("KEYUI_KEY_STYLE", P.KEYUI_KEY_STYLE.default)
end)

T.case("Key Opacity", function()
    local keys = { T.key("keyboard", "1"), addon.keys_mouse[1], addon.keys_controller[1] }
    set("KEYUI_KEY_OPACITY", 45)
    T.check(math.abs(keyui_settings.key_opacity - 0.45) < 1e-9 and P.KEYUI_KEY_OPACITY.get() == 45,
        "45%% is saved as %s and read as %s", tostring(keyui_settings.key_opacity), tostring(P.KEYUI_KEY_OPACITY.get()))
    for _, key in ipairs(keys) do
        T.check(math.abs(key:GetAlpha() - 0.45) < 1e-9, "a key is at alpha %s", tostring(key:GetAlpha()))
    end
    -- A layout change keeps it.
    addon:SelectLayout("keyboard", next(keyui_settings.layout_current_keyboard))
    H.flush()
    T.check(math.abs(T.key("keyboard", "1"):GetAlpha() - 0.45) < 1e-9, "a new layout is drawn at alpha %s",
        tostring(T.key("keyboard", "1"):GetAlpha()))
    P.KEYUI_KEY_OPACITY.set(5)
    T.check(keyui_settings.key_opacity == 0.2, "5%% is saved as %s", tostring(keyui_settings.key_opacity))
    set("KEYUI_KEY_OPACITY", 100)
    T.check(keyui_settings.key_opacity == 1 and keys[1]:GetAlpha() == 1, "100%% leaves alpha %s", tostring(keys[1]:GetAlpha()))
end)

T.case("When Combat Starts", function()
    for _, option in ipairs(P.KEYUI_COMBAT_MODE.options()) do
        set("KEYUI_COMBAT_MODE", option[1])
        T.check(keyui_settings.combat_mode == option[1] and addon:GetCombatMode() == option[1], "%s is saved as %s",
            option[1], tostring(keyui_settings.combat_mode))
    end
    P.KEYUI_COMBAT_MODE.set("bogus")
    T.check(addon:GetCombatMode() ~= "bogus", "an unknown combat mode is taken")
    set("KEYUI_COMBAT_MODE", "close")
end)

T.case("Font and Font Size", function()
    addon:ToggleControlsFrame(addon.keyboard_frame, "keyboard")
    local label = addon.controls_frame.layout_text        -- registered at 1.25 times the base size
    local paths = {}
    for _, option in ipairs(P.KEYUI_FONT_FACE.options()) do
        set("KEYUI_FONT_FACE", option[1])
        local path = label:GetFont()
        T.check(keyui_settings.font_face == option[1] and path == addon.FONT_OPTIONS[option[1]].regular,
            "%s: the label uses %s", option[1], tostring(path))
        paths[path] = true
    end
    -- "System Default" is the client's own font: Friz Quadrata on an English client, so
    -- two of the six choices may be the same file.
    local distinct = 0
    for _ in pairs(paths) do distinct = distinct + 1 end
    T.check(distinct >= #P.KEYUI_FONT_FACE.options() - 1, "%d fonts on offer are %d files", #P.KEYUI_FONT_FACE.options(), distinct)
    set("KEYUI_FONT_FACE", P.KEYUI_FONT_FACE.default)

    for _, size in ipairs({ P.KEYUI_FONT_SIZE.slider.min, P.KEYUI_FONT_SIZE.slider.max, P.KEYUI_FONT_SIZE.default }) do
        set("KEYUI_FONT_SIZE", size)
        local _, label_size = label:GetFont()
        T.check(keyui_settings.font_base_size == size and label_size == math.floor(size * 1.25 + 0.5),
            "base size %s: the label is %s", tostring(size), tostring(label_size))
        local _, key_size = T.key("keyboard", "1").short_key:GetFont()
        T.check(key_size ~= nil and key_size > 0, "base size %s: key caption at %s", tostring(size), tostring(key_size))
    end
    addon.controls_frame:Hide()
end)

T.case("Export Profile, Import Profile, Full Reset", function()
    for _, name in ipairs({ "Export Profile", "Import Profile", "Full Reset" }) do
        T.check(type(H.settings_buttons[name]) == "function", "no %s button", name)
    end
    H.settings_buttons["Export Profile"]()
    T.check(H.last_popup == "KEYUI_EXPORT_PROFILE" and #StaticPopup1.EditBox:GetText() > 50, "Export Profile shows %s",
        tostring(H.last_popup))
    local exported = StaticPopup1.EditBox:GetText()
    H.popup_key("ESCAPE")

    H.settings_buttons["Import Profile"]()
    T.check(H.last_popup == "KEYUI_IMPORT_PROFILE", "Import Profile shows %s", tostring(H.last_popup))
    keyui_settings.show_empty_binds = not keyui_settings.show_empty_binds
    local changed = keyui_settings.show_empty_binds
    StaticPopup1.EditBox:SetText(exported)
    H.popup_click(1)
    H.flush()
    T.check(keyui_settings.show_empty_binds == not changed, "the imported profile is not applied")

    keyui_settings.layout_edited_mouse.Kept = { { "BUTTON1", 10, -10, 60, 60 } }
    H.settings_buttons["Full Reset"]()
    T.check(H.last_popup == "KEYUI_CONFIRM_RESET", "Full Reset shows %s", tostring(H.last_popup))
    H.popup_click(2)
    T.check(keyui_settings.layout_edited_mouse.Kept ~= nil, "No resets")
    H.settings_buttons["Full Reset"]()
    H.popup_click(1)
    H.flush()
    T.check(keyui_settings.layout_edited_mouse.Kept == nil and keyui_settings.tutorial_completed ~= true,
        "Yes leaves the custom layout %s, tutorial %s", tostring(keyui_settings.layout_edited_mouse.Kept),
        tostring(keyui_settings.tutorial_completed))
end)
