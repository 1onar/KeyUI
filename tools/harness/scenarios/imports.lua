-- What an import refuses: every string that is not a layout or a profile KeyUI can use
-- is turned down with its reason, and nothing of it reaches the settings.
local T = ...
local H, addon = T.H, T.addon

-- A controller layout saved without a family, as a string written by hand left it.
local saved = T.settings()
saved.layout_edited_controller = {
    ["Old Pad"] = { { "PADDUP", -40, 100, 50, 50 }, { "PADDDOWN", 40, 100, 50, 50 } },
    ["Deck Pad"] = { { "PADDUP", -40, 100, 50, 50 }, layout_type = "deck" },
}
T.login(saved)
T.open()

local function row(key, x) return { key, x or 6, -6, 60, 60, 50, 50 } end
local function payload(change)
    local data = { version = 1, layoutType = "keyboard", name = "Probe", layout = { row("Q"), row("W", 70) } }
    if change then change(data) end
    return addon:SerializeTable(data)
end
local function settings_snapshot()
    return addon:SerializeTable(keyui_settings)
end

-- { what, string or function building it, fragment of the reason }
local LAYOUT_CASES = {
    { "no string", function() return 5 end, "Invalid layout string" },
    { "blank", "   ", "Layout string is empty" },
    { "too long", function() return ("x"):rep(512 * 1024 + 1) end, "exceeds" },
    { "no table", "s5:hello", "Layout payload malformed" },
    { "garbage", "not a layout", "" },
    { "unknown token", "x1;", "Unknown token" },
    { "string cut short", "s50:abc", "String length exceeds payload" },
    { "string without length", "sabc", "" },
    { "bad number", "nabc;", "Invalid number value" },
    { "number without end", "n12", "Malformed number token" },
    { "bad boolean", "b7;", "Invalid boolean value" },
    { "open table", "{s1:a", "" },
    { "other version", function() return payload(function(d) d.version = 99 end) end, "Unsupported layout version" },
    { "no type", function() return payload(function(d) d.layoutType = nil end) end, "Layout type missing" },
    { "unknown type", function() return payload(function(d) d.layoutType = "joystick" end) end, "Unsupported layout type" },
    { "no layout", function() return payload(function(d) d.layout = nil end) end, "Layout data missing" },
    { "for the mouse", function() return payload(function(d) d.layoutType = "mouse" end) end, "Layout is for Mouse, not Keyboard" },
    { "empty name", function() return payload(function(d) d.name = "   " end) end, "Layout name cannot be empty" },
    { "name too long", function() return payload(function(d) d.name = ("n"):rep(500) end) end, "Layout name is too long" },
    { "row is no table", function() return payload(function(d) d.layout[2] = "W" end) end, "entry 2 must be a table" },
    { "key label is a number", function() return payload(function(d) d.layout[1][1] = 7 end) end, "entry 1 has invalid key label" },
    { "x is a string", function() return payload(function(d) d.layout[1][2] = "left" end) end, "entry 1 has invalid coordinates" },
    { "far off screen", function() return payload(function(d) d.layout[1][2] = 1e9 end) end, "entry 1 coordinates exceed bounds" },
    { "width is a string", function() return payload(function(d) d.layout[1][4] = "wide" end) end, "entry 1 has invalid dimensions" },
    { "huge key", function() return payload(function(d) d.layout[1][4] = 1e9 end) end, "entry 1 dimensions exceed bounds" },
    { "icon width is a string", function() return payload(function(d) d.layout[1][6] = "big" end) end, "invalid icon width" },
    { "icon height is a string", function() return payload(function(d) d.layout[1][7] = "big" end) end, "invalid icon height" },
    { "controller family", function()
        return payload(function(d) d.layoutType = "controller" d.layout.layout_type = 5 end)
    end, "" },
    { "nested too deep", function()
        return ("{s1:a"):rep(200) .. "n1;" .. ("}"):rep(200)
    end, "" },
}

T.case("layout strings refused", function()
    local before = settings_snapshot()
    for _, case in ipairs(LAYOUT_CASES) do
        local text = type(case[2]) == "function" and case[2]() or case[2]
        local ok, err = addon:ImportLayoutString("keyboard", text)
        T.check(ok == false, "%s: imported", case[1])
        T.check(type(err) == "string" and err ~= "" and err:find(case[3], 1, true) ~= nil,
            "%s: refused with '%s', expected '%s'", case[1], tostring(err), case[3])
    end
    T.check(settings_snapshot() == before, "a refused layout changed the settings")
end)

T.case("controller family refused for the controller", function()
    local text = payload(function(d) d.layoutType = "controller" d.layout.layout_type = "wheel" end)
    local ok, err = addon:ImportLayoutString("controller", text)
    T.check(ok == false and tostring(err):find("layout_type is invalid", 1, true),
        "a controller layout of an unknown family: %s, %s", tostring(ok), tostring(err))
end)

-- The layout menu of the controller lists a custom layout by its family; one without gets
-- "generic", at the import and for the layouts already saved.
T.case("a controller layout without a family", function()
    local edited = keyui_settings.layout_edited_controller
    T.check(edited["Old Pad"].layout_type == "generic", "the saved layout has the family %s after the login",
        tostring(edited["Old Pad"].layout_type))
    T.check(edited["Deck Pad"].layout_type == "deck", "a saved layout lost its family: %s", tostring(edited["Deck Pad"].layout_type))
    T.check(addon.controller_system == "xbox", "the built-in layout in use has the family %s", tostring(addon.controller_system))

    local function pad(change)
        return payload(function(d)
            d.layoutType = "controller"
            d.name = "Pad"
            d.layout = { { "PADDUP", -40, 100, 50, 50 }, { "PADDDOWN", 40, 100, 50, 50 } }
            if change then change(d) end
        end)
    end
    local ok, err = addon:ImportLayoutString("controller", pad())
    if T.check(ok == true, "not imported: %s", tostring(err)) then
        T.check(edited.Pad and edited.Pad.layout_type == "generic", "the imported layout has the family %s",
            tostring(edited.Pad and edited.Pad.layout_type))
        T.check(next(keyui_settings.layout_current_controller) == "Pad" and addon.controller_system == "generic",
            "the imported layout is not in use: %s, %s", tostring(next(keyui_settings.layout_current_controller)),
            tostring(addon.controller_system))
        T.check(T.key("controller", "PADDUP") and T.key("controller", "PADDDOWN"), "the imported keys are not on screen")
    end
    ok, err = addon:ImportLayoutString("controller", pad(function(d) d.name = "Pad DS5" d.layout.layout_type = "ds5" end))
    T.check(ok == true and edited["Pad DS5"] and edited["Pad DS5"].layout_type == "ds5",
        "a layout that names its family: %s, %s", tostring(ok), tostring(err))

    addon:ToggleControlsFrame(addon.controller_frame, "controller")
    H.open_dropdown(addon.controller_selector)
    for _, name in ipairs({ "Old Pad", "Deck Pad", "Pad", "Pad DS5" }) do
        T.check(H.menu_actions[name] ~= nil, "%s is not in the layout menu", name)
    end
    addon.controls_frame:Hide()

    -- A keyboard layout gets no family.
    local keyboard = next(keyui_settings.layout_current_keyboard)
    T.check(addon:ImportLayoutString("keyboard", payload(function(d) d.name = "Plain" end)) == true
        and keyui_settings.layout_edited_keyboard.Plain.layout_type == nil, "a keyboard layout got a family")
    keyui_settings.layout_edited_keyboard.Plain = nil
    addon:UseLayoutByName("keyboard", keyboard)
    addon:UseLayoutByName("controller", "xbox")
    addon:refresh_layouts()
end)

T.case("too many rows", function()
    local rows = {}
    for i = 1, 2000 do rows[i] = row("K" .. i, i) end
    local ok, err = addon:ValidateLayoutData("keyboard", rows)
    T.check(ok == false and tostring(err):find("too many entries", 1, true), "2000 rows: %s, %s", tostring(ok), tostring(err))
    ok, err = addon:ValidateLayoutData("joystick", {})
    T.check(ok == false and tostring(err):find("Unsupported layout type", 1, true), "unknown type: %s", tostring(err))
    ok, err = addon:ValidateLayoutData("keyboard", "rows")
    T.check(ok == false and tostring(err):find("must be a table", 1, true), "no table: %s", tostring(err))
end)

T.case("a good layout string, by the popup", function()
    local mark = #H.printed
    addon:ShowLayoutImportPopup("keyboard")
    T.check(H.last_popup == "KEYUI_IMPORT_LAYOUT", "popup %s", tostring(H.last_popup))
    T.check((StaticPopup1.Text:GetText() or ""):find("Keyboard", 1, true) ~= nil,
        "the import popup does not name the device: %s", tostring(StaticPopup1.Text:GetText()))
    StaticPopup1.EditBox:SetText("  " .. payload() .. "\n")
    H.popup_key("ENTER")
    T.check(not StaticPopup1:IsShown(), "the popup stays after Enter")
    T.check(keyui_settings.layout_edited_keyboard.Probe ~= nil
        and next(keyui_settings.layout_current_keyboard) == "Probe", "the layout was not imported and selected")
    T.check(T.printed(mark, "Imported Keyboard layout 'Probe'"), "the import is not announced")
    T.check(T.key("keyboard", "Q") and T.key("keyboard", "W"), "the imported keys are not on screen")

    -- A second import of the same name gets a name of its own.
    addon:ShowLayoutImportPopup("keyboard")
    StaticPopup1.EditBox:SetText(payload())
    H.popup_click(1)
    local names = 0
    for name in pairs(keyui_settings.layout_edited_keyboard) do
        if name:find("Probe", 1, true) then names = names + 1 end
    end
    T.check(names == 2, "%d layouts named Probe after two imports, expected 2", names)

    -- A refused string says why and changes nothing.
    mark = #H.printed
    addon:ShowLayoutImportPopup("keyboard")
    StaticPopup1.EditBox:SetText("nonsense")
    H.popup_click(1)
    T.check(T.printed(mark, "Layout import failed"), "a refused string is not reported")
    addon:ShowLayoutImportPopup("mouse")
    H.popup_key("ESCAPE")
    T.check(not StaticPopup1:IsShown(), "Escape leaves the import popup up")
end)

T.case("layout export popup", function()
    addon:ShowLayoutExportPopup("keyboard", "Probe", keyui_settings.layout_edited_keyboard.Probe)
    T.check(H.last_popup == "KEYUI_EXPORT_LAYOUT", "popup %s", tostring(H.last_popup))
    local text = StaticPopup1.Text:GetText() or ""
    T.check(text:find("Keyboard", 1, true) and text:find("'Probe'", 1, true),
        "the export popup names neither device nor layout: %s", text)
    local exported = StaticPopup1.EditBox:GetText()
    local ok, data = addon:DeserializeLayoutPayload(exported)
    T.check(ok and data.name == "Probe" and #data.layout == 2, "the exported string does not read back")
    H.popup_key("ENTER")
    H.popup_key("ESCAPE")
    T.check(not StaticPopup1:IsShown(), "Escape leaves the export popup up")

    local mark = #H.printed
    addon:ShowLayoutExportPopup("keyboard", "   ", {})
    T.check(T.printed(mark, "Unable to export layout"), "a layout without a name is exported")
end)

-- Profiles ---------------------------------------------------------------

local function profile(change)
    local snapshot = addon:BuildProfileSnapshot()
    if change then change(snapshot, snapshot.settings) end
    return addon:SerializeProfile(snapshot)
end

local PROFILE_CASES = {
    { "no string", function() return {} end, "Invalid profile string" },
    { "blank", " \n ", "Profile string is empty" },
    { "too long", function() return ("x"):rep(512 * 1024 + 1) end, "exceeds" },
    { "garbage", "hello", "" },
    { "no table", "n5;", "" },
    { "other version", function() return profile(function(p) p.version = 99 end) end, "Unsupported profile version" },
    { "version is a string", function() return profile(function(p) p.version = "1" end) end, "" },
    { "schema version is a string", function() return profile(function(p) p.schemaVersion = "x" end) end, "schema version is invalid" },
    { "no settings", function() return profile(function(p) p.settings = nil end) end, "missing settings" },
    { "settings from a newer KeyUI", function() return profile(function(_, s) s.schema_version = 999 end) end, "newer than this addon" },
    { "currentboard is a number", function()
        return profile(function(_, s) s.key_bind_settings_keyboard = { currentboard = 5 } end)
    end, "Invalid currentboard type" },
    { "layout without a name", function()
        return profile(function(_, s) s.layout_edited_keyboard = { ["  "] = { row("Q") } } end)
    end, "has empty name" },
    { "layout name too long", function()
        return profile(function(_, s) s.layout_edited_keyboard = { [("n"):rep(500)] = { row("Q") } } end)
    end, "is too long" },
    { "layout with a bad row", function()
        return profile(function(_, s) s.layout_edited_controller = { Pad = { { 5, 0, 0, 50, 50 } } } end)
    end, "Layout 'Pad' in 'layout_edited_controller' is invalid" },
}

T.case("profile strings refused", function()
    local before = settings_snapshot()
    for _, case in ipairs(PROFILE_CASES) do
        local text = type(case[2]) == "function" and case[2]() or case[2]
        local ok, err = addon:ImportProfileString(text)
        T.check(ok == false, "%s: imported", case[1])
        T.check(type(err) == "string" and err ~= "" and err:find(case[3], 1, true) ~= nil,
            "%s: refused with '%s', expected '%s'", case[1], tostring(err), case[3])
    end
    T.check(settings_snapshot() == before, "a refused profile changed the settings")
    T.check(addon.open and addon.keyboard_frame:IsShown(), "a refused profile closed KeyUI")
end)

-- A setting of the wrong type is put right, not refused: the profile is taken with the
-- default in its place.
T.case("profile with settings of the wrong type", function()
    local ok, err = addon:ImportProfileString(profile(function(_, s)
        s.key_bind_settings_mouse = "x"
        s.layout_edited_mouse = "x"
        s.show_mouse = "yes"
        s.key_opacity = 7
        s.font_face = 5
        s.key_style = "round"
        s.combat_mode = "sometimes"
        s.frame_buttons = 1
        s.keyboard_position = "top"
        s.minimap = "hidden"
    end))
    T.check(ok, "refused: %s", tostring(err))
    T.check(type(keyui_settings.key_bind_settings_mouse) == "table"
        and type(keyui_settings.layout_edited_mouse) == "table", "a table setting stays a string")
    T.check(keyui_settings.show_mouse == false and keyui_settings.key_opacity == 1
        and keyui_settings.font_face == "Expressway" and keyui_settings.key_style == "keycap"
        and keyui_settings.combat_mode == "close" and keyui_settings.frame_buttons == "transparent"
        and type(keyui_settings.keyboard_position) == "table" and type(keyui_settings.minimap) == "table",
        "a setting of the wrong type was taken over as it came")
    keyui_settings.show_mouse = true
    T.open()
end)

T.case("profile in combat", function()
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    local ok, err = addon:ImportProfileString(profile())
    T.check(ok == false and tostring(err):find("during combat", 1, true), "imported in combat: %s", tostring(err))
    H.leave_combat()
end)

T.case("profile by the popups", function()
    addon:ShowProfileExportPopup()
    T.check(H.last_popup == "KEYUI_EXPORT_PROFILE", "popup %s", tostring(H.last_popup))
    local exported = StaticPopup1.EditBox:GetText()
    H.popup_key("ENTER")
    H.popup_key("ESCAPE")
    T.check(not StaticPopup1:IsShown(), "Escape leaves the export popup up")

    keyui_settings.key_opacity = 0.5
    addon:ShowProfileImportPopup()
    T.check(StaticPopup1.EditBox:GetText() == "", "the import popup opens with text in it")
    StaticPopup1.EditBox:SetText(exported)
    H.popup_key("ENTER")
    T.check(keyui_settings.key_opacity == 1, "the profile was not imported: opacity %s", tostring(keyui_settings.key_opacity))
    T.check(not StaticPopup1:IsShown(), "the popup stays after the import")

    local mark = #H.printed
    addon:ShowProfileImportPopup()
    StaticPopup1.EditBox:SetText("nonsense")
    H.popup_click(1)
    T.check(T.printed(mark, "Import failed"), "a refused profile is not reported")
    addon:ShowProfileImportPopup()
    H.popup_key("ESCAPE")
    T.check(not StaticPopup1:IsShown(), "Escape leaves the import popup up")
end)
