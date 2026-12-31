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
