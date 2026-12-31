-- Where things are: the coordinates a saved layout gets, a key that is dragged, a device
-- frame that is moved and scaled. The stand-in works rectangles out from anchors, sizes and
-- scales (wow.lua, "Geometry"), so these are the numbers the game would save.
local T = ...
local H, addon = T.H, T.addon

T.login(T.settings())
T.open()

local DEVICES = { "keyboard", "mouse", "controller" }
local FRAMES = { keyboard = "keyboard_frame", mouse = "mouse_image", controller = "controller_frame" }
local POSITIONS = { keyboard = "keyboard_position", mouse = "mouse_position", controller = "controller_position" }

local function sorted_names(layouts)
    local names = {}
    for name in pairs(layouts) do names[#names + 1] = name end
    table.sort(names)
    return names
end

-- Edit Layout, Save, a name, Save: what the Controls window does for the device.
local function begin_edit(device)
    if not addon.controls_frame or not addon.controls_frame:IsShown() or addon.active_control_tab ~= device then
        if addon.controls_frame and addon.controls_frame:IsShown() then addon.controls_frame:Hide() end
        addon:ToggleControlsFrame(addon[FRAMES[device]], device)
    end
    addon.controls_frame.edit_layout_button:Click()
end

local function save_as(device, name)
    addon.edit_layout_dialog.save_button:Click()
    addon.name_input_dialog.input_box:SetText(name)
    addon.name_input_dialog.save_button:Click()
    H.flush()
    return keyui_settings["layout_edited_" .. device][name]
end

local function drag(widget, dx, dy)
    H.run_script(widget, "OnMouseDown", "LeftButton")
    local moved = H.move(widget, dx, dy)
    H.run_script(widget, "OnMouseUp", "LeftButton")
    return moved
end

-- A built-in layout saved without touching a key is the same layout: same keys in the same
-- order at the same place and size. (A keyboard row may leave the icon size out; the saved
-- row then carries the default.)
for _, device in ipairs(DEVICES) do
    T.case(device .. ": every built-in layout is saved as it was loaded", function()
        local layouts = addon["default_" .. device .. "_layouts"]
        for _, name in ipairs(sorted_names(layouts)) do
            local source = layouts[name]
            addon["select_" .. device .. "_layout"](addon, name)
            H.flush()
            begin_edit(device)
            local saved = save_as(device, "Unchanged")
            if T.check(saved ~= nil, "%s is not saved (popup %s)", name, tostring(H.last_popup)) then
                T.check(#saved == #source, "%s: %d keys saved, %d loaded", name, #saved, #source)
                for i = 1, math.min(#saved, #source) do
                    for column = 1, #source[i] do
                        if saved[i][column] ~= source[i][column] then
                            T.problem(("%s: key %d (%s) column %d is %s, was %s"):format(name, i, tostring(source[i][1]),
                                column, tostring(saved[i][column]), tostring(source[i][column])))
                            break
                        end
                    end
                end
                if device == "controller" then
                    T.check(saved.layout_type == source.layout_type, "%s: family %s saved as %s", name,
                        tostring(source.layout_type), tostring(saved.layout_type))
                end
            end
            keyui_settings["layout_edited_" .. device].Unchanged = nil
        end
    end)
end

-- A key dragged by so many screen pixels moves by that distance divided by the scale of
-- its frame, and nothing else moves.
for _, device in ipairs(DEVICES) do
    for _, scale in ipairs({ 1, 1.25 }) do
        T.case(("%s: a dragged key at scale %s"):format(device, scale), function()
            local layouts = addon["default_" .. device .. "_layouts"]
            local name = sorted_names(layouts)[1]
            addon["select_" .. device .. "_layout"](addon, name)
            H.flush()
            addon[FRAMES[device]]:SetScale(scale)
            begin_edit(device)
            local before = save_as(device, "Before")
            if not T.check(before ~= nil and #before >= 3, "the layout is not saved") then return end

            -- The saved layout is the one in use now.
            begin_edit(device)
            -- Not the first or the last key: on a keyboard the top left key defines the origin.
            local index = math.floor(#before / 2)
            local key = addon["keys_" .. device][index]
            if not T.check(drag(key, 50, -25), "the key is not dragged") then return end
            local after = save_as(device, "After")
            if not T.check(after ~= nil and #after == #before, "the edited layout is not saved") then return end
            for i = 1, #before do
                local dx, dy = after[i][2] - before[i][2], after[i][3] - before[i][3]
                local want_x, want_y = 0, 0
                if i == index then want_x, want_y = 50 / scale, -25 / scale end
                T.check(math.abs(dx - want_x) <= 0.5 and math.abs(dy - want_y) <= 0.5,
                    "key %d (%s) moved by %s, %s; expected %s, %s", i, tostring(before[i][1]), dx, dy, want_x, want_y)
                T.check(after[i][4] == before[i][4] and after[i][5] == before[i][5], "key %d changed size", i)
            end
            keyui_settings["layout_edited_" .. device].Before = nil
            keyui_settings["layout_edited_" .. device].After = nil
            addon[FRAMES[device]]:SetScale(1)
            addon["select_" .. device .. "_layout"](addon, name)
            H.flush()
        end)
    end
end

-- A keyboard layout whose top row was removed starts at the top again: the saved rows are
-- shifted so that the highest key sits at the usual padding, and keep their distances.
T.case("keyboard: a layout without its top row is moved up", function()
    local layouts = addon.default_keyboard_layouts
    local name = layouts["QWERTZ_100%"] and "QWERTZ_100%" or sorted_names(layouts)[1]
    local source = layouts[name]
    addon:select_keyboard_layout(name)
    H.flush()
    begin_edit("keyboard")
    local top, removed = nil, 0
    for i = 1, #source do
        if top == nil or source[i][3] > top then top = source[i][3] end
    end
    H.set_modifier("shift", true)
    for i = 1, #source do
        if source[i][3] == top then
            H.run_script(addon.keys_keyboard[i], "OnMouseDown", "LeftButton")
            H.run_script(addon.keys_keyboard[i], "OnMouseUp", "LeftButton")
            removed = removed + 1
        end
    end
    H.set_modifier("shift", false)
    local saved = save_as("keyboard", "No Top Row")
    if not T.check(saved ~= nil and #saved == #source - removed and removed > 0,
        "%d keys saved after removing %d of %d", saved and #saved or -1, removed, #source) then return end

    local kept, next_top = {}, nil
    for i = 1, #source do
        if source[i][3] ~= top then
            kept[#kept + 1] = source[i]
            if next_top == nil or source[i][3] > next_top then next_top = source[i][3] end
        end
    end
    local shift = top - next_top
    for i = 1, #saved do
        T.check(saved[i][1] == kept[i][1] and saved[i][2] == kept[i][2] and saved[i][3] == kept[i][3] + shift,
            "key %d: %s at %s, %s; expected %s at %s, %s", i, tostring(saved[i][1]), tostring(saved[i][2]),
            tostring(saved[i][3]), tostring(kept[i][1]), tostring(kept[i][2]), tostring(kept[i][3] + shift))
    end
    keyui_settings.layout_edited_keyboard["No Top Row"] = nil
    addon:select_keyboard_layout(name)
    H.flush()
end)

-- A device frame that was moved and scaled is at the same place after closing and opening
-- KeyUI, and after logging in again with the saved variables.
T.case("a moved and scaled frame comes back where it was", function()
    if addon.controls_frame and addon.controls_frame:IsShown() then addon.controls_frame:Hide() end
    local want = {}
    for i, device in ipairs(DEVICES) do
        local frame = addon[FRAMES[device]]
        frame:SetScale(0.75 + i * 0.25)
        T.check(drag(frame, 40 * i, -30 * i), "%s: the frame is not dragged", device)
        local left, bottom, right, top = H.rect(frame)
        want[device] = { left, bottom, right, top }
    end
    addon:hide_all_frames()
    H.flush()
    for i, device in ipairs(DEVICES) do
        local saved = keyui_settings[POSITIONS[device]]
        T.check(saved and saved.x and saved.y and saved.scale == 0.75 + i * 0.25,
            "%s: position saved as %s, %s at scale %s", device, tostring(saved and saved.x), tostring(saved and saved.y),
            tostring(saved and saved.scale))
    end
    T.open()
    for _, device in ipairs(DEVICES) do
        local left, bottom, right, top = H.rect(addon[FRAMES[device]])
        local w = want[device]
        T.check(left and math.abs(left - w[1]) < 0.01 and math.abs(bottom - w[2]) < 0.01
            and math.abs(right - w[3]) < 0.01 and math.abs(top - w[4]) < 0.01,
            "%s: reopened at %s, %s (was %s, %s)", device, tostring(left), tostring(top), tostring(w[1]), tostring(w[4]))
    end
end)

T.case("a locked position is not dragged", function()
    keyui_settings.position_locked = true
    for _, device in ipairs(DEVICES) do
        local frame = addon[FRAMES[device]]
        H.run_script(frame, "OnMouseDown", "LeftButton")
        T.check(not H.move(frame, 10, 10), "%s: the frame moves with the position locked", device)
        H.run_script(frame, "OnMouseUp", "LeftButton")
    end
    keyui_settings.position_locked = false
end)

T.case("no frame is dragged in combat", function()
    H.enter_combat()
    for _, device in ipairs(DEVICES) do
        local frame = addon[FRAMES[device]]
        if frame:IsShown() then
            H.run_script(frame, "OnMouseDown", "LeftButton")
            T.check(not H.move(frame, 10, 10), "%s: the frame moves in combat", device)
            H.run_script(frame, "OnMouseUp", "LeftButton")
        end
    end
    H.leave_combat()
end)
