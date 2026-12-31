-- A first start: no saved variables. /keyui asks which devices to show, Load opens them,
-- and the tutorial leads to the layout menu.
local T = ...
local H, addon = T.H, T.addon

T.login(nil)

T.case("defaults", function()
    T.check(type(keyui_settings) == "table", "no saved variables table after login")
    T.check(keyui_settings.show_keyboard == false and keyui_settings.show_mouse == false
        and keyui_settings.show_controller == false, "a device is on by default")
    T.check(keyui_settings.tutorial_completed == false, "the tutorial counts as completed")
    T.check(keyui_settings.combat_mode == "close", "combat mode %s", tostring(keyui_settings.combat_mode))
end)

-- Written out here and not read from addon.SETTINGS: a default that changes there by
-- accident changes every installation that never touched the setting.
T.case("every default", function()
    local expected = {
        show_keyboard = false, show_mouse = false, show_controller = false,
        show_keyboard_background = true, fill_keyboard_gaps = false, show_mouse_graphic = true,
        show_controller_background = true, show_pushed_texture = true, close_on_esc = true,
        show_empty_binds = false, show_interface_binds = false, tutorial_completed = false,
        listen_to_modifier = true, dynamic_modifier = false, controls_expanded = false,
        show_keypress_highlight = true, show_actionbar_mode = true, show_charge_cooldown = true,
        show_loc_cooldown = true, show_attack_flash = true, show_proc_glow = true,
        show_equipped_border = true, show_pet_autocast = true, position_locked = false,
        click_through = false, performance_debug = false,
        font_base_size = 16, key_opacity = 1, font_face = "Expressway",
        frame_buttons = "transparent", key_style = "keycap", combat_mode = "close",
        schema_version = addon.SETTINGS_SCHEMA_VERSION,
    }
    local tables = {
        "layout_current_keyboard", "layout_current_mouse", "layout_current_controller",
        "layout_edited_keyboard", "layout_edited_mouse", "layout_edited_controller",
        "key_bind_settings_keyboard", "key_bind_settings_mouse", "key_bind_settings_controller",
    }
    local positions = { "keyboard_position", "mouse_position", "controller_position" }
    local seen = { minimap = true }
    for key, value in pairs(expected) do
        seen[key] = true
        T.check(keyui_settings[key] == value, "%s starts as %s, expected %s", key, tostring(keyui_settings[key]),
            tostring(value))
    end
    for _, key in ipairs(tables) do
        seen[key] = true
        T.check(type(keyui_settings[key]) == "table" and next(keyui_settings[key]) == nil, "%s does not start empty", key)
    end
    for _, key in ipairs(positions) do
        seen[key] = true
        local position = keyui_settings[key]
        T.check(type(position) == "table" and position.x == nil and position.y == nil and position.scale == 1,
            "%s does not start as no position at scale 1", key)
    end
    T.check(type(keyui_settings.minimap) == "table" and keyui_settings.minimap.hide == false, "the minimap button starts hidden")
    for key in pairs(keyui_settings) do
        T.check(seen[key], "%s is saved on a first start and not checked here", key)
    end
    for key in pairs(addon.SETTINGS) do
        T.check(seen[key], "%s is a setting and not checked here", key)
    end
end)

T.case("values out of range", function()
    local cases = {
        { "font_base_size", 9, 10 }, { "font_base_size", 25, 24 }, { "font_base_size", "big", 16 },
        { "key_opacity", 0.1, 0.2 }, { "key_opacity", 2, 1 }, { "key_opacity", 0 / 0, 1 },
        { "font_face", "", "Expressway" }, { "font_face", 7, "Expressway" },
        { "frame_buttons", "always", "transparent" }, { "key_style", "round", "keycap" },
        { "combat_mode", "flee", "close" }, { "close_on_esc", "yes", true }, { "click_through", 1, false },
    }
    for _, case in ipairs(cases) do
        local settings = { [case[1]] = case[2] }
        addon:NormalizeSettingTypes(settings)
        T.check(settings[case[1]] == case[3], "%s = %s becomes %s, expected %s", case[1], tostring(case[2]),
            tostring(settings[case[1]]), tostring(case[3]))
    end
    local settings = { keyboard_position = { x = 5, scale = 9 }, mouse_position = "left", layout_edited_mouse = 3 }
    addon:NormalizeSettingTypes(settings)
    T.check(settings.keyboard_position.x == nil and settings.keyboard_position.scale == 1.5, "half a position is kept")
    T.check(type(settings.mouse_position) == "table" and type(settings.layout_edited_mouse) == "table",
        "a setting that should be a table stays something else")
end)

local selection
T.case("selection window", function()
    T.open()
    selection = addon.selection_frame
    if not T.check(selection and selection:IsShown(), "/keyui with every device off shows no selection window") then
        return
    end
    T.check(not addon.open, "KeyUI counts as open behind the selection window")
    T.check(not selection.load_button:IsEnabled(), "Load can be clicked with no device chosen")

    local tile = selection.tiles.show_mouse
    H.run_script(tile, "OnMouseDown")
    T.check(keyui_settings.show_mouse == true and tile.border_frame:IsShown(), "a click on the Mouse tile does not choose it")
    T.check(selection.load_button:IsEnabled(), "Load stays disabled with the mouse chosen")
    H.run_script(tile, "OnMouseDown")
    T.check(keyui_settings.show_mouse == false and not tile.border_frame:IsShown()
        and not selection.load_button:IsEnabled(), "a second click does not take the choice back")
end)

T.case("cancel", function()
    if not selection then return end
    H.run_script(selection.tiles.show_keyboard, "OnMouseDown")
    selection.cancel_button:Click()
    T.check(not selection:IsShown() and not addon.open, "Cancel leaves the window or KeyUI up")
    T.check(keyui_settings.show_keyboard == false, "Cancel keeps the chosen device")
end)

T.case("load the mouse and the keyboard", function()
    if not selection then return end
    T.open()
    T.check(selection:IsShown(), "the selection window does not come back")
    H.run_script(selection.tiles.show_mouse, "OnMouseDown")
    H.run_script(selection.tiles.show_keyboard, "OnMouseDown")
    selection.load_button:Click()
    T.check(not selection:IsShown(), "Load leaves the selection window up")
    T.check(addon.open and addon.keyboard_frame and addon.keyboard_frame:IsShown()
        and addon.mouse_image and addon.mouse_image:IsShown(), "Load does not open the chosen devices")
    T.check(not (addon.controller_frame and addon.controller_frame:IsShown()), "the controller opens unchosen")
end)

T.case("tutorial", function()
    if not addon.open then return end
    local hint = addon.tutorial_frame1
    T.check(hint and hint:IsVisible() and select(2, hint:GetPoint()) == addon.keyboard_frame.controls_button,
        "no hint at the Controls tab of the keyboard")
    addon.keyboard_frame.controls_button:Click()
    local hint2 = addon.tutorial_frame2
    T.check(hint2 and hint2:IsVisible() and select(2, hint2:GetPoint()) == addon.keyboard_selector,
        "no hint at the layout menu")
    T.check(not (hint and hint:IsVisible()), "the first hint stays with the Controls window open")
    addon.keyboard_selector:Click()
    T.check(keyui_settings.tutorial_completed == true and not hint2:IsVisible(),
        "a click on the layout menu does not complete the tutorial")
end)

T.case("ESC closes the selection window", function()
    addon:hide_all_frames()
    keyui_settings.show_keyboard, keyui_settings.show_mouse = false, false
    T.open()
    T.check(selection:IsShown(), "no selection window")
    H.press_escape()
    T.check(not selection:IsShown(), "ESC leaves the selection window up")
end)
