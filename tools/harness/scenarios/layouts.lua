-- Every built-in layout is valid, draws its keys and can be picked from the layout menu
-- of its device; a custom layout can be picked, copied, renamed, exported and deleted there.
local T = ...
local H, addon = T.H, T.addon

T.login(T.settings())
T.open()

local DEVICES = {
    { "keyboard", "keyboard_frame" }, { "mouse", "mouse_image" }, { "controller", "controller_frame" },
}

local function shown_keys(device)
    local count = 0
    for _, button in ipairs(addon["keys_" .. device]) do
        if button:IsShown() then count = count + 1 end
    end
    return count
end
local function sorted_names(layouts)
    local names = {}
    for name in pairs(layouts) do names[#names + 1] = name end
    table.sort(names)
    return names
end

local total = 0
for _, entry in ipairs(DEVICES) do
    local device = entry[1]
    T.case("built-in " .. device .. " layouts", function()
        local layouts = addon["default_" .. device .. "_layouts"]
        for _, name in ipairs(sorted_names(layouts)) do
            total = total + 1
            local layout = layouts[name]
            local ok, err = addon:ValidateLayoutData(device, layout)
            T.check(ok, "%s is not a valid layout: %s", name, tostring(err))
            addon["select_" .. device .. "_layout"](addon, name)
            H.flush()
            T.check(next(keyui_settings["layout_current_" .. device]) == name, "%s is not the layout in use", name)
            T.check(shown_keys(device) == #layout, "%s: %d keys on screen, the layout has %d", name,
                shown_keys(device), #layout)
            local exported = addon:SerializeLayoutPayload(device, name, layout)
            T.check(type(exported) == "string", "%s cannot be exported", name)
            for i = 1, #H.errors do T.problem(name .. ": Lua error: " .. H.errors[i]) end
            wipe(H.errors)
        end
    end)
end
T.check(total == 55, "%d built-in layouts, expected 55", total)

-- The layout menu of each device: every built-in layout is in it, and every entry of it
-- picks a layout that exists.
for _, entry in ipairs(DEVICES) do
    local device, frame_field = entry[1], entry[2]
    T.case(device .. " layout menu", function()
        addon:ToggleControlsFrame(addon[frame_field], device)
        local selector = addon[device .. "_selector"]
        if not T.check(selector and selector:IsShown(), "no layout menu on the %s tab", device) then return end
        H.open_dropdown(selector)
        T.check(H.menu_texts["Default Layouts"] and H.menu_texts["Custom Layouts"] and H.menu_actions["Import Layout"],
            "the menu lacks a title or Import Layout")

        local picks, seen = {}, {}
        for text, fn in pairs(H.menu_actions) do
            if text ~= "Import Layout" and not text:find(" > Import Layout", 1, true) and not seen[fn] then
                seen[fn] = true
                picks[#picks + 1] = { text, fn }
            end
        end
        local layouts, reached = addon["default_" .. device .. "_layouts"], {}
        for _, pick in ipairs(picks) do
            pick[2]()
            H.flush()
            local name = next(keyui_settings["layout_current_" .. device])
            if T.check(name ~= nil and layouts[name] ~= nil, "the entry '%s' picks no built-in layout (%s)",
                pick[1], tostring(name)) then
                reached[name] = true
                T.check(shown_keys(device) == #layouts[name], "the entry '%s' shows %d of %d keys", pick[1],
                    shown_keys(device), #layouts[name])
                T.check(type(selector._default_text) == "string" and selector._default_text ~= "Select Layout",
                    "the entry '%s' leaves the menu button reading %s", pick[1], tostring(selector._default_text))
            end
        end
        for _, name in ipairs(sorted_names(layouts)) do
            T.check(reached[name], "the built-in layout %s is not in the menu", name)
        end
        addon.controls_frame:Hide()
    end)
end

-- Custom layouts in the menu.
for _, entry in ipairs(DEVICES) do
    local device, frame_field = entry[1], entry[2]
    T.case("custom " .. device .. " layout in the menu", function()
        local edited = keyui_settings["layout_edited_" .. device]
        local source_name = next(keyui_settings["layout_current_" .. device])
        local rows = {}
        for i = 1, 3 do rows[i] = addon["default_" .. device .. "_layouts"][source_name][i] end
        -- A controller layout names its family; the menu lists only those that do.
        rows.layout_type = addon["default_" .. device .. "_layouts"][source_name].layout_type
        edited["Mine"] = rows

        addon:ToggleControlsFrame(addon[frame_field], device)
        local selector = addon[device .. "_selector"]
        H.open_dropdown(selector)
        if not T.check(H.menu_actions.Mine ~= nil, "the custom layout is not in the menu") then return end
        H.menu_actions.Mine()
        H.flush()
        T.check(next(keyui_settings["layout_current_" .. device]) == "Mine" and shown_keys(device) == 3,
            "picking the custom layout shows %d keys of %s", shown_keys(device),
            tostring(next(keyui_settings["layout_current_" .. device])))
        T.check(selector._default_text == "Mine", "the menu button reads %s", tostring(selector._default_text))

        H.menu_actions["Mine > Export Layout"]()
        T.check(H.last_popup == "KEYUI_EXPORT_LAYOUT" and #(StaticPopup1.EditBox:GetText() or "") > 20,
            "Export Layout shows %s", tostring(H.last_popup))
        H.popup_key("ESCAPE")

        H.menu_actions["Mine > Copy Layout"]()
        T.check(H.last_popup == "KEYUI_LAYOUT_COPY" and StaticPopup1.EditBox:GetText() ~= nil,
            "Copy Layout shows %s", tostring(H.last_popup))
        StaticPopup1.EditBox:SetText("Mine Too")
        H.popup_key("ENTER")
        T.check(edited["Mine Too"] ~= nil and edited.Mine ~= nil, "the copy was not made")
        T.check(next(keyui_settings["layout_current_" .. device]) == "Mine Too", "the copy is not the layout in use")

        H.open_dropdown(selector)
        H.menu_actions["Mine Too > Rename Layout"]()
        T.check(H.last_popup == "KEYUI_LAYOUT_RENAME" and StaticPopup1.EditBox:GetText() == "Mine Too",
            "Rename Layout shows %s with '%s'", tostring(H.last_popup), tostring(StaticPopup1.EditBox:GetText()))
        StaticPopup1.EditBox:SetText("Mine")
        H.popup_click(1)
        T.check(StaticPopup1:IsShown() and edited["Mine Too"] ~= nil, "a name that is taken closes the rename popup")
        StaticPopup1.EditBox:SetText("Renamed")
        H.popup_click(1)
        T.check(not StaticPopup1:IsShown() and edited.Renamed ~= nil and edited["Mine Too"] == nil,
            "the layout was not renamed")
        T.check(next(keyui_settings["layout_current_" .. device]) == "Renamed",
            "the layout in use is still called %s", tostring(next(keyui_settings["layout_current_" .. device])))

        -- The two small buttons on the entry: the gear opens the submenu, the cross deletes.
        H.open_dropdown(selector)
        local gear, cross
        for _, utility in ipairs(H.menu_utility_buttons) do
            if utility.entry == "Renamed" then
                if not gear then gear = utility.button else cross = cross or utility.button end
            end
        end
        if T.check(gear and cross, "the custom entry has no gear and delete buttons") then
            H.run_script(gear, "OnEnter")
            H.run_script(gear, "OnLeave")
            gear:Click()
            H.menu_closed = nil
            cross:Click()
            T.check(H.last_popup == "KEYUI_LAYOUT_CONFIRM_DELETE" and H.menu_closed, "the cross does not ask about deleting")
            T.check((StaticPopup1.Text:GetText() or ""):find("'Renamed'", 1, true) ~= nil, "the question does not name the layout")
            H.popup_click(2)
            T.check(edited.Renamed ~= nil, "No deletes the layout")
            cross:Click()
            H.popup_click(1)
            H.flush()
            T.check(edited.Renamed == nil and next(keyui_settings["layout_current_" .. device]) == nil,
                "Yes does not delete the layout in use")
            T.check(shown_keys(device) == 0 and selector._default_text == "Select Layout",
                "the deleted layout stays on screen (%d keys, menu button '%s')", shown_keys(device),
                tostring(selector._default_text))
        end

        H.open_dropdown(selector)
        H.menu_actions["Import Layout"]()
        T.check(H.last_popup == "KEYUI_IMPORT_LAYOUT", "Import Layout shows %s", tostring(H.last_popup))
        H.popup_key("ESCAPE")
        edited.Mine = nil
        addon["select_" .. device .. "_layout"](addon, source_name)
        addon.controls_frame:Hide()
    end)
end
