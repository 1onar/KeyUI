-- The Controls window: the size slider and its two arrows, every checkbox, the expander,
-- the device tabs, the window itself and the name dialog of the layout editor.
local T = ...
local H, addon, S = T.H, T.addon, T.S

S.actions[3] = { kind = "spell", id = 133, texture = 135812 }
S.bindings["SHIFT-1"] = "ACTIONBUTTON2"
S.bindings["ALT-CTRL-SHIFT-1"] = "ACTIONBUTTON3"

-- Saved the other way round than the defaults, to see the window read them.
local settings = T.settings()
settings.show_empty_binds = false
settings.show_interface_binds = false
settings.show_pushed_texture = false
settings.show_keypress_highlight = false
settings.listen_to_modifier = false
settings.dynamic_modifier = true
settings.show_actionbar_mode = false
settings.controls_expanded = false
-- KeyUI stays open in a fight, so the cases can look at the window during one.
settings.combat_mode = "stay"
T.login(settings)
T.open()

local FRAMES = { keyboard = "keyboard_frame", mouse = "mouse_image", controller = "controller_frame" }
local controls

local function open_controls(device)
    if addon.controls_frame and addon.controls_frame:IsShown() then addon.controls_frame:Hide() end
    addon:ToggleControlsFrame(addon[FRAMES[device]], device)
    controls = addon.controls_frame
    return controls
end

local function slot_of(key) return key.active_slot or key.slot end

local CHECKBOXES = {
    { "empty_keys", "show_empty_binds" },
    { "interface_keys", "show_interface_binds" },
    { "highlight_buttons", "show_pushed_texture" },
    { "keypress_highlight", "show_keypress_highlight" },
    { "detect_modifier", "listen_to_modifier" },
    { "dynamic_modifier", "dynamic_modifier" },
    { "actionbar_mode", "show_actionbar_mode" },
}

T.case("the window shows what was saved", function()
    open_controls("keyboard")
    for _, entry in ipairs(CHECKBOXES) do
        local checkbox = controls[entry[1] .. "_cb"]
        T.check(checkbox:GetChecked() == keyui_settings[entry[2]], "%s is %s, the setting %s", entry[1],
            tostring(checkbox:GetChecked()), tostring(keyui_settings[entry[2]]))
    end
    for _, name in ipairs({ "alt", "ctrl", "shift" }) do
        T.check(not controls[name .. "_cb"]:GetChecked(), "%s starts checked", name)
    end
    T.check(controls:GetHeight() == 200 and not controls.empty_keys_cb:IsShown(),
        "a collapsed window is %s high and shows its checkboxes: %s", tostring(controls:GetHeight()),
        tostring(controls.empty_keys_cb:IsShown()))
end)

-- Where the controls sit in the window: two columns of options, the modifiers in a row.
T.case("where the controls sit", function()
    open_controls("keyboard")
    local function at(widget)
        local point, relative, relative_point, x, y = widget:GetPoint()
        local name = "?"
        for field, value in pairs(controls) do
            if value == relative then name = field end
        end
        return ("%s %s %s %g %g"):format(tostring(point), relative == controls and "window" or name,
            tostring(relative_point), x or 0, y or 0)
    end
    local wanted = {
        { "layout_text", "LEFT window TOPLEFT 25 -40" },
        { "size_label_text", "LEFT window TOPLEFT 25 -110" },
        { "size_slider", ("LEFT window TOPLEFT %g -110"):format(500 / 4.5 + 16) },
        { "size_value_text", "BOTTOM size_slider TOP 0 -6" },
        { "back_button", "RIGHT size_slider LEFT -4 0" },
        { "forward_button", "LEFT size_slider RIGHT 4 0" },
        { "empty_keys_cb", "LEFT window TOPLEFT 19 -160" },
        { "interface_keys_cb", "LEFT window TOPLEFT 19 -195" },
        { "highlight_buttons_cb", "LEFT window TOPLEFT 19 -230" },
        { "actionbar_mode_cb", "LEFT window TOPLEFT 19 -265" },
        { "detect_modifier_cb", "LEFT window TOPLEFT 250 -160" },
        { "dynamic_modifier_cb", "LEFT window TOPLEFT 250 -195" },
        { "keypress_highlight_cb", "LEFT window TOPLEFT 250 -230" },
        { "alt_cb", "CENTER window TOP -130 -315" },
        { "ctrl_cb", "CENTER alt_cb CENTER 110 0" },
        { "shift_cb", "CENTER ctrl_cb CENTER 110 0" },
        { "empty_keys_text", "LEFT empty_keys_cb RIGHT 10 0" },
        { "keypress_highlight_text", "LEFT keypress_highlight_cb RIGHT 10 0" },
        { "alt_text", "LEFT alt_cb RIGHT 4 0" },
        { "shift_text", "LEFT shift_cb RIGHT 4 0" },
        { "expander_text", "CENTER window BOTTOM 0 30" },
        { "divider_frame", "BOTTOM expander_text TOP 0 0" },
        { "edit_layout_button", "LEFT layout_text RIGHT 230 1" },
    }
    for _, entry in ipairs(wanted) do
        T.check(at(controls[entry[1]]) == entry[2], "%s sits at %s", entry[1], at(controls[entry[1]]))
    end
    local captions = {}
    for _, name in ipairs({ "empty_keys", "interface_keys", "highlight_buttons", "keypress_highlight", "detect_modifier",
        "dynamic_modifier", "actionbar_mode", "alt", "ctrl", "shift" }) do
        captions[#captions + 1] = tostring(controls[name .. "_text"]:GetText())
    end
    T.check(table.concat(captions, ", ") == "Empty Keys, Interface Binds, Hover Highlight, Keypress Highlight, "
        .. "Detect Modifier, Dynamic Modifier, Action Bar Mode, Alt, Ctrl, Shift", "the captions read %s",
        table.concat(captions, ", "))
end)

T.case("the expander", function()
    open_controls("keyboard")
    local names = { "empty_keys", "interface_keys", "highlight_buttons", "keypress_highlight", "detect_modifier",
        "dynamic_modifier", "actionbar_mode", "alt", "ctrl", "shift" }
    local collapsed_text = controls.expander_text:GetText()
    H.run_script(controls.expander_text, "OnMouseDown", "LeftButton")
    T.check(keyui_settings.controls_expanded == true and controls:GetHeight() == 400,
        "expanded: setting %s, height %s", tostring(keyui_settings.controls_expanded), tostring(controls:GetHeight()))
    T.check(controls.expander_text:GetText() ~= collapsed_text, "the expander keeps its text")
    for _, name in ipairs(names) do
        T.check(controls[name .. "_cb"]:IsShown() and controls[name .. "_text"]:IsShown(), "%s is not shown expanded", name)
    end
    H.run_script(controls.expander_text, "OnMouseDown", "LeftButton")
    T.check(keyui_settings.controls_expanded == false and controls:GetHeight() == 200
        and controls.expander_text:GetText() == collapsed_text, "collapsing does not undo expanding")
    for _, name in ipairs(names) do
        T.check(not controls[name .. "_cb"]:IsShown() and not controls[name .. "_text"]:IsShown(),
            "%s is shown collapsed", name)
    end
    H.run_script(controls.expander_text, "OnMouseDown", "LeftButton")
end)

T.case("every checkbox sets its setting and names itself", function()
    open_controls("keyboard")
    for _, entry in ipairs(CHECKBOXES) do
        local checkbox = controls[entry[1] .. "_cb"]
        local before = keyui_settings[entry[2]]
        checkbox:Click()
        T.check(keyui_settings[entry[2]] == not before, "%s: a click leaves %s at %s", entry[1], entry[2],
            tostring(keyui_settings[entry[2]]))
        checkbox:Click()
        T.check(keyui_settings[entry[2]] == before, "%s: a second click leaves %s at %s", entry[1], entry[2],
            tostring(keyui_settings[entry[2]]))
    end
    for _, name in ipairs({ "empty_keys", "interface_keys", "highlight_buttons", "keypress_highlight",
        "detect_modifier", "dynamic_modifier", "actionbar_mode", "alt", "ctrl", "shift" }) do
        local checkbox = controls[name .. "_cb"]
        GameTooltip:Hide()
        H.run_script(checkbox, "OnEnter")
        T.check(GameTooltip:IsShown() and type(checkbox.tooltipText) == "string" and #checkbox.tooltipText > 10,
            "%s has no tooltip", name)
        H.run_script(checkbox, "OnLeave")
        T.check(not GameTooltip:IsShown(), "%s leaves its tooltip up", name)
    end
end)

T.case("Empty Keys marks unbound keys", function()
    open_controls("keyboard")
    local unbound, bound = T.key("keyboard", "P"), T.key("keyboard", "1")
    controls.empty_keys_cb:Click()
    H.flush()
    T.check(unbound.highlight:IsShown() and tostring(unbound.highlight:GetTexture()):find("red_bg", 1, true),
        "the unbound key is not marked: shown %s, texture %s", tostring(unbound.highlight:IsShown()),
        tostring(unbound.highlight:GetTexture()))
    T.check(not tostring(bound.highlight:GetTexture()):find("red_bg", 1, true) or not bound.highlight:IsShown(),
        "the bound key is marked as empty")
    controls.empty_keys_cb:Click()
    H.flush()
    T.check(not unbound.highlight:IsShown() or not tostring(unbound.highlight:GetTexture()):find("red_bg", 1, true),
        "the mark stays with the option off")
end)

T.case("Interface Binds shows the name of a command", function()
    open_controls("keyboard")
    local w = T.key("keyboard", "W")
    T.check(not w.readable_binding:IsShown(), "the name shows with the option off")
    controls.interface_keys_cb:Click()
    H.flush()
    T.check(w.readable_binding:IsShown() and (w.readable_binding:GetText() or "") ~= "",
        "W shows no command name: shown %s, text %s", tostring(w.readable_binding:IsShown()),
        tostring(w.readable_binding:GetText()))
    controls.interface_keys_cb:Click()
    H.flush()
    T.check(not w.readable_binding:IsShown(), "the name stays with the option off")
end)

T.case("Hover Highlight presses the action bar button", function()
    open_controls("keyboard")
    local key = T.key("keyboard", "1")
    local pushed = _G.ActionButton1:GetPushedTexture()
    pushed:Hide()
    H.run_script(key, "OnEnter")
    T.check(not pushed:IsShown(), "the bar button is pressed with the option off")
    H.run_script(key, "OnLeave")
    controls.highlight_buttons_cb:Click()
    H.run_script(key, "OnEnter")
    T.check(pushed:IsShown(), "hovering key 1 does not press ActionButton1")
    H.run_script(key, "OnLeave")
    T.check(not pushed:IsShown(), "ActionButton1 stays pressed after the pointer left")
    controls.highlight_buttons_cb:Click()
end)

T.case("Keypress Highlight listens to the keyboard only while it is on", function()
    open_controls("keyboard")
    local function listening()
        return addon.keypress_frame ~= nil and addon.keypress_frame:IsShown() and addon.keypress_frame:IsKeyboardEnabled()
    end
    T.check(not listening(), "key presses are read with the option off")
    controls.keypress_highlight_cb:Click()
    T.check(listening(), "key presses are not read with the option on")
    controls.keypress_highlight_cb:Click()
    T.check(not listening(), "key presses are still read after switching the option off")

    H.enter_combat()
    controls.keypress_highlight_cb:Click()
    T.check(keyui_settings.show_keypress_highlight == true and not listening(), "key presses are read in combat")
    H.leave_combat()
    H.flush()
    T.check(listening(), "key presses are not read after the fight")
    controls.keypress_highlight_cb:Click()
end)

T.case("Alt, Ctrl and Shift pick the layer the keys show", function()
    open_controls("keyboard")
    local key = T.key("keyboard", "1")
    T.check(slot_of(key) == 1, "key 1 shows slot %s", tostring(slot_of(key)))
    controls.shift_cb:Click()
    H.flush()
    T.check(addon.modif.SHIFT == true and addon.shift_checkbox == true and slot_of(key) == 2,
        "Shift: key 1 shows slot %s", tostring(slot_of(key)))
    controls.alt_cb:Click()
    controls.ctrl_cb:Click()
    H.flush()
    T.check(addon.current_modifier_string == "ALT-CTRL-SHIFT-" and slot_of(key) == 3,
        "all three: layer %s, key 1 shows slot %s", tostring(addon.current_modifier_string), tostring(slot_of(key)))
    controls.alt_cb:Click()
    controls.ctrl_cb:Click()
    controls.shift_cb:Click()
    H.flush()
    T.check(addon.current_modifier_string == "" and slot_of(key) == 1 and not addon.shift_checkbox
        and not addon.alt_checkbox and not addon.ctrl_checkbox,
        "unchecked again: layer '%s', key 1 shows slot %s", tostring(addon.current_modifier_string), tostring(slot_of(key)))
end)

T.case("Detect Modifier follows the held keys", function()
    open_controls("keyboard")
    local key = T.key("keyboard", "1")
    H.set_modifier("shift", true)
    H.flush()
    T.check(slot_of(key) == 1, "a held Shift changes the keys with the option off (slot %s)", tostring(slot_of(key)))
    H.set_modifier("shift", false)
    controls.detect_modifier_cb:Click()
    H.flush()
    H.set_modifier("shift", true)
    H.flush()
    T.check(slot_of(key) == 2 and controls.shift_cb:GetChecked(),
        "a held Shift: key 1 shows slot %s, the Shift box is %s", tostring(slot_of(key)), tostring(controls.shift_cb:GetChecked()))
    H.set_modifier("shift", false)
    H.flush()
    T.check(slot_of(key) == 1 and not controls.shift_cb:GetChecked(), "releasing Shift leaves slot %s", tostring(slot_of(key)))
    controls.detect_modifier_cb:Click()
    H.flush()
end)

T.case("the size slider and its arrows", function()
    open_controls("keyboard")
    local slider, frame = controls.size_slider, addon.keyboard_frame
    T.check(slider:GetValue() == frame:GetScale() and controls.size_value_text:GetText() == "1.00",
        "the slider reads %s (%s), the frame is at %s", tostring(slider:GetValue()), tostring(controls.size_value_text:GetText()),
        tostring(frame:GetScale()))
    slider:SetValue(1.237)
    T.check(math.abs(frame:GetScale() - 1.24) < 1e-9 and controls.size_value_text:GetText() == "1.24"
        and math.abs(slider:GetValue() - 1.24) < 1e-9, "1.237 gives scale %s, text %s", tostring(frame:GetScale()),
        tostring(controls.size_value_text:GetText()))
    controls.forward_button:Click()
    T.check(math.abs(frame:GetScale() - 1.29) < 1e-9, "the right arrow gives %s", tostring(frame:GetScale()))
    controls.back_button:Click()
    controls.back_button:Click()
    T.check(math.abs(frame:GetScale() - 1.19) < 1e-9, "the left arrow twice gives %s", tostring(frame:GetScale()))
    for _ = 1, 30 do controls.forward_button:Click() end
    T.check(frame:GetScale() == 1.5 and controls.size_value_text:GetText() == "1.50", "the upper end is %s", tostring(frame:GetScale()))
    for _ = 1, 40 do controls.back_button:Click() end
    T.check(frame:GetScale() == 0.5 and controls.size_value_text:GetText() == "0.50", "the lower end is %s", tostring(frame:GetScale()))
    T.check(addon.mouse_image:GetScale() == 1 and addon.controller_frame:GetScale() == 1, "another device changed size")

    -- In combat the device frames cannot be scaled: the slider goes back, the player is told.
    H.enter_combat()
    local mark = #H.printed
    slider:SetValue(1.0)
    T.check(frame:GetScale() == 0.5 and slider:GetValue() == 0.5, "in combat the frame is at %s, the slider at %s",
        tostring(frame:GetScale()), tostring(slider:GetValue()))
    T.check(#H.printed > mark, "nothing says why the slider went back")
    H.leave_combat()
    H.flush()
    slider:SetValue(1.0)
    T.check(frame:GetScale() == 1, "after the fight the slider gives %s", tostring(frame:GetScale()))
end)

-- The two looks of a tab: lit (its active textures) or resting. Blizzard's tab templates
-- are only a name to the stand-in, so this looks at the tabs KeyUI builds itself, on the
-- clients where it does.
T.case("the tabs light up", function()
    local function lit(button)
        local active = button.LeftActive:IsShown() and button.MiddleActive:IsShown() and button.RightActive:IsShown()
        local resting = button.Left:IsShown() and button.Middle:IsShown() and button.Right:IsShown()
        T.check(active ~= resting, "a tab shows both of its looks, or neither")
        return active
    end
    local keyboard, pad = addon.keyboard_frame, addon.controller_frame
    if not keyboard.close_button.LeftActive then return end
    if addon.controls_frame and addon.controls_frame:IsShown() then addon.controls_frame:Hide() end

    for _, frame in ipairs({ keyboard, pad }) do
        for _, field in ipairs({ "close_button", "controls_button", "options_button" }) do
            local tab = frame[field]
            T.check(not lit(tab), "%s is lit with the pointer away", field)
            H.run_script(tab, "OnEnter")
            T.check(lit(tab), "%s is not lit under the pointer", field)
            H.run_script(tab, "OnLeave")
            T.check(not lit(tab), "%s stays lit after the pointer left", field)
        end
    end

    -- Controls stays lit while the window is open, on the other device frames too.
    H.run_script(keyboard.controls_button, "OnEnter")
    keyboard.controls_button:Click()
    H.run_script(keyboard.controls_button, "OnLeave")
    controls = addon.controls_frame
    T.check(controls:IsShown() and lit(keyboard.controls_button) and lit(pad.controls_button),
        "Controls open: lit on the keyboard %s, on the controller %s", tostring(lit(keyboard.controls_button)),
        tostring(lit(pad.controls_button)))
    T.check(not lit(keyboard.options_button) and not lit(pad.close_button), "another tab is lit with Controls open")

    -- In the window, the tab of the device it is on.
    local function window_tabs()
        return (lit(controls.keyboard_button) and "keyboard " or "") .. (lit(controls.mouse_button) and "mouse " or "")
            .. (lit(controls.controller_button) and "controller " or "")
    end
    T.check(window_tabs() == "keyboard ", "opened from the keyboard, lit in the window: %s", window_tabs())
    controls.controller_button:Click()
    T.check(window_tabs() == "controller ", "after a click on Controller, lit in the window: %s", window_tabs())
    controls.mouse_button:Click()
    T.check(window_tabs() == "mouse ", "after a click on Mouse, lit in the window: %s", window_tabs())

    keyboard.controls_button:Click()
    H.run_script(keyboard.controls_button, "OnLeave")
    T.check(not controls:IsShown() and not lit(keyboard.controls_button) and not lit(pad.controls_button),
        "Controls closed: lit on the keyboard %s, on the controller %s", tostring(lit(keyboard.controls_button)),
        tostring(lit(pad.controls_button)))
end)

T.case("the tabs", function()
    open_controls("keyboard")
    addon.mouse_image:SetScale(0.8)
    addon.controller_frame:SetScale(1.3)
    local tabs = { keyboard = controls.keyboard_button, mouse = controls.mouse_button, controller = controls.controller_button }
    local scales = { keyboard = 1, mouse = 0.8, controller = 1.3 }
    for _, device in ipairs({ "mouse", "controller", "keyboard" }) do
        T.check(tabs[device]:IsShown(), "no %s tab", device)
        tabs[device]:Click()
        T.check(addon.active_control_tab == device, "the %s tab leaves the tab at %s", device, tostring(addon.active_control_tab))
        T.check(math.abs(controls.size_slider:GetValue() - scales[device]) < 1e-9, "%s tab: the slider reads %s", device,
            tostring(controls.size_slider:GetValue()))
        -- A layout menu is built when its tab is first shown.
        for other in pairs(tabs) do
            local selector = addon[other .. "_selector"]
            local shown = selector ~= nil and selector:IsShown()
            T.check(shown == (other == device), "%s tab: the %s layout menu is %s", device, other,
                selector and tostring(shown) or "missing")
        end
        T.check(addon.keyboard_frame:GetScale() == 1 and addon.mouse_image:GetScale() == 0.8
            and addon.controller_frame:GetScale() == 1.3, "%s tab: switching tabs changed a size", device)
    end
    addon.mouse_image:SetScale(1)
    addon.controller_frame:SetScale(1)

    -- A device that is closed has no tab.
    controls:Hide()
    addon.mouse_image.close_button:Click()
    H.flush()
    open_controls("keyboard")
    T.check(not controls.mouse_button:IsShown() and controls.keyboard_button:IsShown() and controls.controller_button:IsShown(),
        "tabs with the mouse closed: keyboard %s, mouse %s, controller %s", tostring(controls.keyboard_button:IsShown()),
        tostring(controls.mouse_button:IsShown()), tostring(controls.controller_button:IsShown()))
    -- The tabs that are left close ranks, each a third of the window wide.
    local function tab_at(tab)
        local point, relative, relative_point, x, y = tab:GetPoint()
        return ("%s %s %s %g %g"):format(tostring(point), relative == controls and "window"
            or relative == controls.keyboard_button and "keyboard" or relative == controls.mouse_button and "mouse" or "?",
            tostring(relative_point), x, y)
    end
    T.check(tab_at(controls.keyboard_button) == "TOPLEFT window BOTTOMLEFT 8 0"
        and tab_at(controls.controller_button) == "BOTTOMLEFT keyboard BOTTOMRIGHT 8 0",
        "with the mouse closed the tabs sit at %s and %s", tab_at(controls.keyboard_button), tab_at(controls.controller_button))
    controls:Hide()
    addon:SetDeviceShown("mouse", true)
    H.flush()
    open_controls("mouse")
    T.check(tab_at(controls.keyboard_button) == "TOPLEFT window BOTTOMLEFT 8 0"
        and tab_at(controls.mouse_button) == "BOTTOMLEFT keyboard BOTTOMRIGHT 8 0"
        and tab_at(controls.controller_button) == "BOTTOMLEFT mouse BOTTOMRIGHT 8 0",
        "all three tabs sit at %s, %s and %s", tab_at(controls.keyboard_button), tab_at(controls.mouse_button),
        tab_at(controls.controller_button))
    for device, tab in pairs(tabs) do
        local caption = tab:GetFontString()
        T.check(tab:GetWidth() == 156 and caption:GetWidth() == 156 and tab:GetText()
            == device:sub(1, 1):upper() .. device:sub(2), "the %s tab is %s wide, its caption '%s' %s", device,
            tostring(tab:GetWidth()), tostring(tab:GetText()), tostring(caption:GetWidth()))
    end
    controls:Hide()
end)

-- Edit Layout starts on the layer without a modifier, and remembers none.
T.case("Edit Layout unticks the modifiers", function()
    open_controls("keyboard")
    local key = T.key("keyboard", "1")
    controls.shift_cb:Click()
    controls.ctrl_cb:Click()
    H.flush()
    controls.edit_layout_button:Click()
    H.flush()
    T.check(not addon.modif.SHIFT and not addon.modif.CTRL and addon.shift_checkbox == false and addon.ctrl_checkbox == false
        and not controls.shift_cb:GetChecked() and not controls.ctrl_cb:GetChecked(),
        "after Edit Layout: held %s/%s, remembered %s/%s, ticked %s/%s", tostring(addon.modif.SHIFT), tostring(addon.modif.CTRL),
        tostring(addon.shift_checkbox), tostring(addon.ctrl_checkbox), tostring(controls.shift_cb:GetChecked()),
        tostring(controls.ctrl_cb:GetChecked()))
    T.check(addon.current_modifier_string == "" and slot_of(key) == 1, "the keys are on layer '%s', key 1 shows slot %s",
        tostring(addon.current_modifier_string), tostring(slot_of(key)))
    addon.edit_layout_dialog.cancel_button:Click()
    H.flush()
end)

T.case("the window is moved, kept in place when locked, and closed", function()
    open_controls("keyboard")
    local left, _, _, top = H.rect(controls)
    H.run_script(controls, "OnMouseDown", "LeftButton")
    T.check(H.move(controls, 25, -40), "the window is not dragged")
    H.run_script(controls, "OnMouseUp", "LeftButton")
    local new_left, _, _, new_top = H.rect(controls)
    T.check(new_left == left + 25 and new_top == top - 40, "the window is at %s, %s", tostring(new_left), tostring(new_top))
    keyui_settings.position_locked = true
    H.run_script(controls, "OnMouseDown", "LeftButton")
    T.check(not H.move(controls, 10, 10), "the window moves with the position locked")
    H.run_script(controls, "OnMouseUp", "LeftButton")
    keyui_settings.position_locked = false
    controls.close_button:Click()
    T.check(not controls:IsShown(), "the cross does not close the window")
end)

T.case("the name dialog of the layout editor", function()
    open_controls("mouse")
    controls.edit_layout_button:Click()
    T.check(not controls:IsShown() and addon.edit_layout_dialog:IsShown() and addon.mouse_locked == false,
        "Edit Layout: window %s, dialog %s, locked %s", tostring(controls:IsShown()),
        tostring(addon.edit_layout_dialog:IsShown()), tostring(addon.mouse_locked))
    addon.edit_layout_dialog.save_button:Click()
    local dialog = addon.name_input_dialog
    T.check(dialog:IsShown() and dialog.input_box:GetText() == ""
        and dialog.instruction:GetText() == "Enter a name to save the Mouse layout.",
        "the name dialog reads '%s'", tostring(dialog.instruction:GetText()))

    -- Cancel goes back to the edit, not out of it.
    dialog.cancel_button:Click()
    T.check(not dialog:IsShown() and addon.edit_layout_dialog:IsShown() and addon.mouse_locked == false,
        "Cancel: name dialog %s, edit dialog %s, locked %s", tostring(dialog:IsShown()),
        tostring(addon.edit_layout_dialog:IsShown()), tostring(addon.mouse_locked))

    -- No name: nothing is saved and the dialog stays.
    addon.edit_layout_dialog.save_button:Click()
    local mark = #H.printed
    dialog.save_button:Click()
    T.check(dialog:IsShown() and next(keyui_settings.layout_edited_mouse) == nil and #H.printed > mark,
        "an empty name: dialog %s, saved %s", tostring(dialog:IsShown()), tostring(next(keyui_settings.layout_edited_mouse)))

    dialog.input_box:SetText("Named")
    dialog.save_button:Click()
    H.flush()
    T.check(not dialog:IsShown() and keyui_settings.layout_edited_mouse.Named ~= nil and controls:IsShown()
        and addon.mouse_locked ~= false and next(keyui_settings.layout_current_mouse) == "Named",
        "saved: dialog %s, layout %s, window %s, locked %s", tostring(dialog:IsShown()),
        tostring(keyui_settings.layout_edited_mouse.Named ~= nil), tostring(controls:IsShown()), tostring(addon.mouse_locked))

    -- Enter in the box is the Save button: it refuses an empty name and saves a good one.
    open_controls("mouse")
    controls.edit_layout_button:Click()
    addon.edit_layout_dialog.save_button:Click()
    mark = #H.printed
    H.run_script(dialog.input_box, "OnEnterPressed")
    T.check(dialog:IsShown() and keyui_settings.layout_edited_mouse[""] == nil and #H.printed > mark,
        "Enter on an empty name: dialog %s", tostring(dialog:IsShown()))
    dialog.input_box:SetText("By Enter")
    H.run_script(dialog.input_box, "OnEnterPressed")
    H.flush()
    T.check(not dialog:IsShown() and keyui_settings.layout_edited_mouse["By Enter"] ~= nil and controls:IsShown()
        and addon.mouse_locked ~= false and next(keyui_settings.layout_current_mouse) == "By Enter",
        "Enter: dialog %s, layout %s, window %s, locked %s", tostring(dialog:IsShown()),
        tostring(keyui_settings.layout_edited_mouse["By Enter"] ~= nil), tostring(controls:IsShown()), tostring(addon.mouse_locked))

    -- The frame being edited wears its edit border: from Edit Layout on, through the name
    -- dialog and back, until the edit is saved or given up.
    for _, entry in ipairs({ { "keyboard", "keyboard_frame" }, { "mouse", "mouse_image" }, { "controller", "controller_frame" } }) do
        local device, border = entry[1], addon[entry[2]].edit_frame
        open_controls(device)
        T.check(not border:IsShown(), "%s: the edit border is lit before the edit", device)
        controls.edit_layout_button:Click()
        T.check(border:IsShown() and addon[device .. "_locked"] == false and addon.edit_layout_dialog.title:GetText()
            == "Edit " .. device:sub(1, 1):upper() .. device:sub(2) .. " Layout",
            "%s: Edit Layout leaves the border %s, locked %s, the dialog titled %s", device, tostring(border:IsShown()),
            tostring(addon[device .. "_locked"]), tostring(addon.edit_layout_dialog.title:GetText()))
        addon.edit_layout_dialog.save_button:Click()
        T.check(border:IsShown() and addon[device .. "_locked"] == true, "%s: naming leaves the border %s, locked %s",
            device, tostring(border:IsShown()), tostring(addon[device .. "_locked"]))
        addon.name_input_dialog.cancel_button:Click()
        T.check(border:IsShown() and addon[device .. "_locked"] == false, "%s: back from naming the border is %s, locked %s",
            device, tostring(border:IsShown()), tostring(addon[device .. "_locked"]))
        addon.edit_layout_dialog.cancel_button:Click()
        T.check(not border:IsShown() and addon[device .. "_locked"] == true, "%s: Cancel leaves the border %s, locked %s",
            device, tostring(border:IsShown()), tostring(addon[device .. "_locked"]))
    end
    open_controls("mouse")

    -- The dialogs can be moved like the window.
    controls.edit_layout_button:Click()
    for _, frame in ipairs({ addon.edit_layout_dialog }) do
        local left = H.rect(frame)
        H.run_script(frame, "OnMouseDown", "LeftButton")
        T.check(H.move(frame, 30, 0) and H.rect(frame) == left + 30, "the edit dialog is not dragged")
        H.run_script(frame, "OnMouseUp", "LeftButton")
    end
    addon.edit_layout_dialog.cancel_button:Click()
    T.check(not addon.edit_layout_dialog:IsShown() and addon.mouse_locked ~= false and addon:GetEditedDevice() == nil,
        "Cancel leaves the edit on %s", tostring(addon:GetEditedDevice()))
end)
