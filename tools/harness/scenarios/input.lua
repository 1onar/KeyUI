-- What the keys do with input: the pressed key lights up, edit mode names a key after
-- what is pressed on it, keys are dragged and removed, actions are dragged between slots.
local T = ...
local H, addon, S = T.H, T.addon, T.S

T.login(T.settings())
T.open()

T.case("a pressed key lights up", function()
    local q, one = T.key("keyboard", "Q"), T.key("keyboard", "1")
    T.check(addon.keypress_frame and addon.keypress_frame:IsShown(), "no key press frame with KeyUI open")
    S.keys_down.Q = true
    H.run_script(addon.keypress_frame, "OnKeyDown", "Q")
    T.check(q.keypress_highlight:IsShown(), "Q is held and not lit")
    H.tick()
    T.check(q.keypress_highlight:IsShown(), "Q goes dark while held")
    S.keys_down.Q = nil
    H.tick()
    T.check(not q.keypress_highlight:IsShown(), "Q stays lit after its release")

    -- A key on an action slot also shows the pushed look of that action button.
    S.keys_down["1"] = true
    H.run_script(addon.keypress_frame, "OnKeyDown", "1")
    T.check(one.keypress_highlight:IsShown(), "1 is held and not lit")
    T.check(addon.current_pushed_button ~= nil and addon.current_pushed_button:IsShown(),
        "the action button of slot 1 does not look pushed")
    S.keys_down["1"] = nil
    H.tick()
    T.check(not one.keypress_highlight:IsShown() and addon.current_pushed_button == nil,
        "1 or its action button stays pushed after the release")

    -- Modifier keys are shown by the modifier layer, not here; unknown keys do nothing.
    local shift = T.key("keyboard", "LSHIFT")
    H.run_script(addon.keypress_frame, "OnKeyDown", "LSHIFT")
    T.check(not (shift and shift.keypress_highlight:IsShown()), "LSHIFT is lit as a pressed key")
    H.run_script(addon.keypress_frame, "OnKeyDown", "NOSUCHKEY")

    -- Closing ends every highlight.
    S.keys_down.Q = true
    H.run_script(addon.keypress_frame, "OnKeyDown", "Q")
    addon:hide_all_frames()
    T.check(not q.keypress_highlight:IsShown() and not addon.keypress_frame:IsShown(),
        "a highlight or the key press frame outlives KeyUI")
    S.keys_down.Q = nil
    T.open()
    T.check(addon.keypress_frame:IsShown(), "the key press frame does not come back")

    keyui_settings.show_pushed_texture = false
    S.keys_down["1"] = true
    H.run_script(addon.keypress_frame, "OnKeyDown", "1")
    T.check(addon.current_pushed_button == nil, "the pushed look shows with the setting off")
    S.keys_down["1"] = nil
    H.tick()
    keyui_settings.show_pushed_texture = true
end)

-- With "Detect modifier" on, the key of a held modifier is lit, the left and the right
-- one apart.
T.case("a held modifier key is lit", function()
    local names = {
        LALT = "IsLeftAltKeyDown", RALT = "IsRightAltKeyDown", LCTRL = "IsLeftControlKeyDown",
        RCTRL = "IsRightControlKeyDown", LSHIFT = "IsLeftShiftKeyDown", RSHIFT = "IsRightShiftKeyDown",
    }
    local saved, held = {}, nil
    for raw, name in pairs(names) do
        saved[name] = _G[name]
        _G[name] = function() return held == raw end
    end
    local function lit()
        local found = {}
        for raw in pairs(names) do
            local key = T.key("keyboard", raw)
            if key and key.highlight:IsShown() then found[#found + 1] = raw end
        end
        table.sort(found)
        return table.concat(found, ",")
    end
    for raw in pairs(names) do
        if T.check(T.key("keyboard", raw) ~= nil, "no key %s in the layout", raw) then
            held = raw
            addon:refresh_keys()
            T.check(lit() == raw, "%s held, drawn anew: lit %s", raw, lit())
            T.check(T.key("keyboard", raw).highlight:GetTexture():find("yellow_bg", 1, true) ~= nil,
                "%s is lit with %s", raw, tostring(T.key("keyboard", raw).highlight:GetTexture()))
            -- The lighter pass, when a modifier changes.
            addon:refresh_changed_bindings()
            T.check(lit() == raw, "%s held, modifier layer refreshed: lit %s", raw, lit())
            held = nil
            addon:refresh_changed_bindings()
            T.check(lit() == "", "nothing held: lit %s", lit())
        end
    end
    held = "LALT"
    keyui_settings.listen_to_modifier = false
    addon:refresh_keys()
    T.check(lit() == "", "Detect modifier is off: lit %s", lit())
    addon:refresh_changed_bindings()
    T.check(lit() == "", "Detect modifier is off, modifier layer refreshed: lit %s", lit())
    keyui_settings.listen_to_modifier = true
    held = nil
    for name, fn in pairs(saved) do _G[name] = fn end
    addon:refresh_keys()
end)

local function edit(device)
    addon:ToggleControlsFrame(addon[device == "mouse" and "mouse_image" or device .. "_frame"], device)
    addon.controls_frame.edit_layout_button:Click()
end
local function cancel_edit()
    addon.edit_layout_dialog.cancel_button:Click()
    addon.controls_frame:Hide()
end

T.case("edit mode names a key after what is pressed on it", function()
    edit("keyboard")
    local key = T.key("keyboard", "Q")
    H.run_script(key, "OnEnter")
    T.check(addon.current_hovered_button == key and key:IsKeyboardEnabled(), "the hovered key takes no key input")

    H.run_script(key, "OnKeyDown", "F5")
    T.check(key.raw_key == "F5", "a key press names the key %s", tostring(key.raw_key))
    S.mods.ctrl = true
    H.run_script(key, "OnKeyDown", "7")
    T.check(key.raw_key == "CTRL-7", "Ctrl+7 names the key %s", tostring(key.raw_key))
    S.mods.alt, S.mods.shift = true, true
    H.run_script(key, "OnKeyDown", "7")
    T.check(key.raw_key == "ALT-CTRL-SHIFT-7", "Alt+Ctrl+Shift+7 names the key %s", tostring(key.raw_key))
    H.run_script(key, "OnKeyDown", "LCTRL")
    T.check(key.raw_key == "LCTRL", "a modifier key alone is named %s", tostring(key.raw_key))
    S.mods.ctrl, S.mods.alt, S.mods.shift = false, false, false

    H.run_script(key, "OnMouseWheel", 1)
    T.check(key.raw_key == "MOUSEWHEELUP", "wheel up names the key %s", tostring(key.raw_key))
    H.run_script(key, "OnMouseWheel", -1)
    T.check(key.raw_key == "MOUSEWHEELDOWN", "wheel down names the key %s", tostring(key.raw_key))
    H.run_script(key, "OnMouseWheel", 0)
    T.check(key.raw_key == "MOUSEWHEELDOWN", "a wheel event without a direction renames the key")

    H.run_script(key, "OnMouseDown", "MiddleButton")
    T.check(key.raw_key == "BUTTON3", "the middle button names the key %s", tostring(key.raw_key))
    H.run_script(key, "OnMouseDown", "Button5")
    T.check(key.raw_key == "BUTTON5", "mouse button 5 names the key %s", tostring(key.raw_key))
    H.run_script(key, "OnMouseDown", "RightButton")
    T.check(key.raw_key == "BUTTON5", "the right button renames the key (it opens the menu)")
    T.check(addon.keys_keyboard_edited == true, "renaming a key does not count as an edit")

    H.run_script(key, "OnLeave")
    T.check(not key:IsKeyboardEnabled(), "the key still takes key input after the pointer left")
    -- A key press that arrives after the pointer left has no key to name.
    addon:handle_key_down(nil, "F9")
    addon:handle_gamepad_down(nil, "PAD1")
    addon:handle_mouse_wheel(nil, 1)
    cancel_edit()
    T.check(T.key("keyboard", "Q") ~= nil, "Cancel does not bring the key's name back")
end)

T.case("edit mode on the controller and the mouse", function()
    edit("controller")
    local pad = addon.keys_controller[1]
    H.run_script(pad, "OnEnter")
    H.run_script(pad, "OnGamePadButtonDown", "PADRSHOULDER")
    T.check(pad.raw_key == "PADRSHOULDER", "a gamepad button names the key %s", tostring(pad.raw_key))
    S.mods.shift = true
    H.run_script(pad, "OnGamePadButtonDown", "PAD2")
    T.check(pad.raw_key == "SHIFT-PAD2", "Shift + gamepad button names the key %s", tostring(pad.raw_key))
    S.mods.shift = false
    H.run_script(pad, "OnLeave")
    cancel_edit()

    edit("mouse")
    local button = addon.keys_mouse[1]
    H.run_script(button, "OnEnter")
    H.run_script(button, "OnMouseDown", "Button4")
    T.check(button.raw_key == "BUTTON4" and addon.keys_mouse_edited == true,
        "mouse button 4 names the mouse key %s", tostring(button.raw_key))
    H.run_script(button, "OnLeave")
    cancel_edit()
end)

T.case("edit mode moves and removes keys", function()
    for _, device in ipairs({ "keyboard", "mouse", "controller" }) do
        edit(device)
        local key = addon["keys_" .. device][1]
        H.run_script(key, "OnMouseDown", "LeftButton")
        T.check(addon.is_moving == true, "%s: a left click does not start a drag", device)
        H.run_script(key, "OnMouseUp", "LeftButton")
        T.check(addon.is_moving == false, "%s: the drag does not end with the button", device)
        T.check(addon["keys_" .. device .. "_edited"] == true, "%s: a drag does not count as an edit", device)

        S.mods.shift = true
        H.run_script(key, "OnMouseDown", "LeftButton")
        S.mods.shift = false
        T.check(not key:IsShown(), "%s: Shift+click does not remove the key", device)
        cancel_edit()
        T.check(addon["keys_" .. device][1]:IsShown(), "%s: Cancel does not bring the removed key back", device)
    end
end)

-- Two things the keyboard keys used to do differently from the mouse and controller keys,
-- the same on all three since 4.8.0-beta2.
T.case("the keys of all devices do the same under the pointer", function()
    -- A key the pointer enters in edit mode takes key input, also while a key is being
    -- dragged, and the dragged key can be named right after the drop.
    for _, device in ipairs({ "keyboard", "mouse", "controller" }) do
        edit(device)
        local dragged, entered = addon["keys_" .. device][1], addon["keys_" .. device][2]
        H.run_script(dragged, "OnMouseDown", "LeftButton")
        H.run_script(entered, "OnEnter")
        T.check(addon.is_moving == true and entered:IsKeyboardEnabled(),
            "%s: a key entered during a drag takes key input: %s", device, tostring(entered:IsKeyboardEnabled()))
        H.run_script(entered, "OnLeave")
        H.run_script(dragged, "OnEnter")
        H.run_script(dragged, "OnMouseUp", "LeftButton")
        T.check(dragged:IsKeyboardEnabled(), "%s: the dropped key takes no key input", device)
        H.run_script(dragged, "OnKeyDown", "F7")
        T.check(dragged.raw_key == "F7", "%s: a key press after the drop names the key %s", device, tostring(dragged.raw_key))
        H.run_script(dragged, "OnLeave")
        cancel_edit()
    end

    -- A key bound to an empty slot of another bar than the main one makes the action
    -- button of that slot look pushed, as one on an empty slot of the main bar does.
    local before = { S.bindings["1"], S.bindings.BUTTON3, S.bindings.PADDUP }
    local empty = "MULTIACTIONBAR1BUTTON1"
    S.bindings["1"], S.bindings.BUTTON3, S.bindings.PADDUP = empty, empty, empty
    H.fire("UPDATE_BINDINGS")
    H.flush()
    for device, raw in pairs({ keyboard = "1", mouse = "BUTTON3", controller = "PADDUP" }) do
        local key = T.key(device, raw)
        if T.check(key and key.slot ~= nil and key.active_slot == nil, "%s: %s is not on an empty slot", device, raw) then
            H.run_script(key, "OnEnter")
            local pushed = addon.current_pushed_button
            T.check(pushed ~= nil and pushed:IsShown(), "%s: the action button of an empty slot does not look pushed", device)
            H.run_script(key, "OnLeave")
            T.check(addon.current_pushed_button == nil and not (pushed and pushed:IsShown()),
                "%s: the action button stays pushed after the pointer left", device)

            -- Naming the key in edit mode takes the pushed look off at once.
            edit(device)
            H.run_script(key, "OnEnter")
            pushed = addon.current_pushed_button
            H.run_script(key, "OnKeyDown", "F8")
            T.check(pushed ~= nil and not pushed:IsShown(), "%s: the action button stays pushed while the key is named", device)
            H.run_script(key, "OnLeave")
            cancel_edit()
        end
    end
    S.bindings["1"], S.bindings.BUTTON3, S.bindings.PADDUP = before[1], before[2], before[3]
    H.fire("UPDATE_BINDINGS")
    H.flush()
end)

T.case("a locked key is not dragged or renamed", function()
    local key = T.key("keyboard", "Q")
    H.run_script(key, "OnMouseDown", "LeftButton")
    H.run_script(key, "OnMouseDown", "MiddleButton")
    H.run_script(key, "OnMouseUp", "LeftButton")
    T.check(addon.is_moving ~= true and key.raw_key == "Q" and addon.keys_keyboard_edited == false,
        "a click on a locked key edits the layout")
end)

T.case("an action dragged from key to key", function()
    local one, two = T.key("keyboard", "1"), T.key("keyboard", "2")
    H.run_script(one, "OnDragStart", "LeftButton")
    H.flush()
    T.check(S.actions[1] == nil and S.cursor and S.cursor.id == 133, "the drag does not pick the action up")
    T.check(not one.icon:IsShown(), "key 1 keeps the icon of the action on the cursor")
    H.run_script(two, "OnReceiveDrag")
    H.flush()
    T.check(S.actions[2] and S.actions[2].id == 133 and S.cursor and S.cursor.id == 116,
        "the drop does not swap the action with the one in the slot")
    T.check(two.icon:GetTexture() == 135812, "key 2 shows %s after the drop", tostring(two.icon:GetTexture()))
    H.run_script(one, "OnReceiveDrag")
    H.flush()
    T.check(S.actions[1] and S.actions[1].id == 116 and S.cursor == nil, "the second drop does not empty the cursor")
    T.check(one.icon:IsShown() and one.icon:GetTexture() == 135846, "key 1 shows %s", tostring(one.icon:GetTexture()))

    -- Not from a key without a slot, not with the right button, not in combat.
    local q = T.key("keyboard", "Q")
    H.run_script(q, "OnDragStart", "LeftButton")
    H.run_script(one, "OnDragStart", "RightButton")
    T.check(S.cursor == nil and S.actions[1] ~= nil, "a drag started where none should")
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    H.run_script(one, "OnDragStart", "LeftButton")
    T.check(S.cursor == nil and S.actions[1] ~= nil, "an action is picked up in combat")
    H.leave_combat()

    -- The same on the mouse and the controller.
    local mouse_key, pad_key = T.key("mouse", "BUTTON3"), T.key("controller", "PADDUP")
    if T.check(mouse_key and pad_key, "no BUTTON3 or PADDUP key") then
        H.run_script(mouse_key, "OnDragStart", "LeftButton")
        H.flush()
        T.check(S.cursor and S.cursor.id == 133, "the mouse key does not pick its action up")
        H.run_script(pad_key, "OnReceiveDrag")
        H.flush()
        T.check(S.actions[1] and S.actions[1].id == 133, "the controller key does not take the action")
        H.run_script(mouse_key, "OnReceiveDrag")
        H.flush()
        T.check(S.cursor == nil, "the cursor still holds an action")
    end
end)
