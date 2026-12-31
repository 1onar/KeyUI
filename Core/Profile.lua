local _, addon = ...

-- Profiles and layouts as data: serialising, export and import, renaming and copying
-- layouts, the full reset, and the popups for all of these.

local internal = addon.internal
local UI_CONSTANTS = addon.UI_CONSTANTS
local hide_widget = internal.hide_widget

local PROFILE_EXPORT_VERSION = 1
local LAYOUT_EXPORT_VERSION = 1

local get_layout_meta
local layout_type_labels = {
    keyboard = "Keyboard",
    mouse = "Mouse",
    controller = "Controller",
}

local MAX_LAYOUT_NAME_LENGTH = addon.MAX_LAYOUT_NAME_LENGTH or 120
local MAX_IMPORT_STRING_LENGTH = 512 * 1024
local MAX_DESERIALIZE_DEPTH = 128
local MAX_DESERIALIZE_NODES = 200000

local function sanitize_layout_name(name)
    if type(name) ~= "string" then
        return ""
    end
    return (name:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function normalize_layout_name(name)
    local normalized = sanitize_layout_name(name)
    if normalized == "" then
        return nil, "Name cannot be empty."
    end
    if #normalized > MAX_LAYOUT_NAME_LENGTH then
        return nil, ("Name is too long (max %d characters)."):format(MAX_LAYOUT_NAME_LENGTH)
    end
    return normalized
end

function addon:NormalizeLayoutName(name)
    return normalize_layout_name(name)
end

local default_layout_fields = {
    keyboard = "default_keyboard_layouts",
    mouse = "default_mouse_layouts",
    controller = "default_controller_layouts",
}

-- Whether `name` is the internal name of a built-in layout ("QWERTZ_100%", "xbox", ...).
-- A custom layout under such a name used to be replaced by the built-in one the next
-- time KeyUI opened, so no custom layout may take one.
function addon:IsDefaultLayoutName(layout_type, name)
    local defaults = self[default_layout_fields[layout_type] or ""]
    return type(defaults) == "table" and name ~= nil and defaults[name] ~= nil
end

local function built_in_name_error(name)
    return ("'%s' is the name of a built-in layout. Please choose another name."):format(name)
end

local function validate_import_string_size(serialized, label)
    if #serialized > MAX_IMPORT_STRING_LENGTH then
        return false, ("%s exceeds %d bytes."):format(label or "Serialized payload", MAX_IMPORT_STRING_LENGTH)
    end
    return true
end

local function deep_copy(value, copies)
    if type(value) ~= "table" then
        return value
    end

    copies = copies or {}
    if copies[value] then
        return copies[value]
    end

    local clone = {}
    copies[value] = clone

    for key, inner in pairs(value) do
        clone[deep_copy(key, copies)] = deep_copy(inner, copies)
    end

    return clone
end

local serialize_value -- forward declaration

local function serialize_table(tbl)
    local out = { "{" }

    for index = 1, #tbl do
        out[#out + 1] = serialize_value(index)
        out[#out + 1] = serialize_value(tbl[index])
    end

    local extra_keys = {}
    for key in pairs(tbl) do
        if not (type(key) == "number" and key % 1 == 0 and key >= 1 and key <= #tbl) then
            extra_keys[#extra_keys + 1] = key
        end
    end

    table.sort(extra_keys, function(a, b)
        return tostring(a) < tostring(b)
    end)

    for _, key in ipairs(extra_keys) do
        out[#out + 1] = serialize_value(key)
        out[#out + 1] = serialize_value(tbl[key])
    end

    out[#out + 1] = "}"
    return table.concat(out)
end

serialize_value = function(value)
    local value_type = type(value)
    if value_type == "string" then
        return "s" .. #value .. ":" .. value
    elseif value_type == "number" then
        return "n" .. tostring(value) .. ";"
    elseif value_type == "boolean" then
        return value and "b1;" or "b0;"
    elseif value_type == "table" then
        return serialize_table(value)
    else
        error("Unsupported type: " .. value_type)
    end
end

local function deserialize_value(data, index, depth, parse_state)
    depth = depth or 0
    parse_state = parse_state or { nodes = 0 }

    if depth > MAX_DESERIALIZE_DEPTH then
        error("Serialized payload is too deeply nested")
    end

    parse_state.nodes = parse_state.nodes + 1
    if parse_state.nodes > MAX_DESERIALIZE_NODES then
        error("Serialized payload is too complex")
    end

    local prefix = data:sub(index, index)

    if prefix == "s" then
        local colon = data:find(":", index + 1, true)
        if not colon then error("Malformed string token") end
        local length = tonumber(data:sub(index + 1, colon - 1))
        if not length then error("Invalid string length") end
        if length < 0 or length > MAX_IMPORT_STRING_LENGTH then
            error("String length exceeds limit")
        end

        local start_pos = colon + 1
        local end_pos = start_pos + length - 1
        if end_pos > #data then error("String length exceeds payload") end

        local value = data:sub(start_pos, end_pos)
        return value, end_pos + 1
    elseif prefix == "n" then
        local semi = data:find(";", index + 1, true)
        if not semi then error("Malformed number token") end
        local number_value = tonumber(data:sub(index + 1, semi - 1))
        if not number_value then error("Invalid number value") end
        return number_value, semi + 1
    elseif prefix == "b" then
        local semi = data:find(";", index + 1, true)
        if not semi then error("Malformed boolean token") end
        local bool_value = data:sub(index + 1, semi - 1)
        if bool_value ~= "1" and bool_value ~= "0" then
            error("Invalid boolean value")
        end
        return bool_value == "1", semi + 1
    elseif prefix == "{" then
        local tbl = {}
        local cursor = index + 1
        while cursor <= #data do
            local control = data:sub(cursor, cursor)
            if control == "}" then
                return tbl, cursor + 1
            end
            local key
            key, cursor = deserialize_value(data, cursor, depth + 1, parse_state)
            local value
            value, cursor = deserialize_value(data, cursor, depth + 1, parse_state)
            tbl[key] = value
        end
        error("Unterminated table token")
    else
        error("Unknown token '" .. prefix .. "'")
    end
end

-- Saved with the settings, but no part of a profile: they say where this installation
-- stands, not how KeyUI is set up. Left out of an export, and an import leaves them alone
-- (profiles exported before this carry them).
local PROFILE_LOCAL_SETTINGS = { "performance_debug", "tutorial_completed" }

function addon:BuildProfileSnapshot()
    local settings = deep_copy(keyui_settings)
    for _, key in ipairs(PROFILE_LOCAL_SETTINGS) do
        settings[key] = nil
    end
    return {
        version = PROFILE_EXPORT_VERSION,
        schemaVersion = addon.SETTINGS_SCHEMA_VERSION or 1,
        settings = settings,
    }
end

function addon:SerializeProfile(snapshot)
    return self:SerializeTable(snapshot)
end

function addon:DeserializeProfile(serialized)
    return self:DeserializeTable(serialized)
end

function addon:GetProfileExportString()
    local snapshot = self:BuildProfileSnapshot()
    local ok, payload = pcall(self.SerializeProfile, self, snapshot)
    if not ok then
        return nil, payload
    end
    return payload
end

function addon:ApplyProfileSnapshot(snapshot)
    if type(snapshot) ~= "table" then
        return false, "Invalid profile data"
    end

    if snapshot.version ~= PROFILE_EXPORT_VERSION then
        return false, "Unsupported profile version"
    end

    if type(snapshot.settings) ~= "table" then
        return false, "Profile missing settings data"
    end

    if self.ValidateProfileSnapshot then
        local valid, validation_error = self:ValidateProfileSnapshot(snapshot)
        if not valid then
            return false, validation_error or "Profile validation failed"
        end
    end

    local sanitized = deep_copy(snapshot.settings)

    -- A layout edit does not outlive the layouts it was made on, asked about or not.
    self:HideEditResumePrompt()

    -- Before the settings change hands: a device frame saves its position when it hides,
    -- which would overwrite the imported one.
    -- No per-device "dirty" flag needed: load() below rebuilds every shown device.
    self:hide_all_frames()

    -- LibDBIcon keeps the minimap table it was given at login and writes the button's
    -- position there, so that table stays and only its content is replaced.
    local minimap_db = keyui_settings.minimap
    local local_settings = {}
    for _, key in ipairs(PROFILE_LOCAL_SETTINGS) do
        local_settings[key] = keyui_settings[key]
    end
    wipe(keyui_settings)
    for key, value in pairs(sanitized) do
        keyui_settings[key] = value
    end
    for _, key in ipairs(PROFILE_LOCAL_SETTINGS) do
        keyui_settings[key] = local_settings[key]
    end
    if type(minimap_db) == "table" and type(sanitized.minimap) == "table" then
        wipe(minimap_db)
        for key, value in pairs(sanitized.minimap) do
            minimap_db[key] = value
        end
        keyui_settings.minimap = minimap_db
    end

    self:InitializeSettings()
    keyui_settings.schema_version = addon.SETTINGS_SCHEMA_VERSION or keyui_settings.schema_version

    -- What was built with the old settings and is not redrawn by load().
    self:PlaceDeviceFrame("keyboard")
    self:PlaceDeviceFrame("mouse")
    self:PlaceDeviceFrame("controller")
    self:ApplyEscClose()
    self:DiscardControlWidgets()
    self:RefreshAllFonts()
    self:SyncMinimapButton()

    if keyui_settings.show_keyboard or keyui_settings.show_mouse or keyui_settings.show_controller then
        self:load()
    end

    print("KeyUI: Profile imported.")
    return true
end

function addon:ImportProfileString(serialized)
    if type(serialized) ~= "string" then
        return false, "Invalid profile string"
    end
    -- Applying a profile closes and reopens KeyUI, which combat lockdown refuses.
    if InCombatLockdown() then
        return false, "Profiles can't be imported during combat."
    end

    local trimmed = serialized:match("^%s*(.-)%s*$")
    if trimmed == "" then
        return false, "Profile string is empty"
    end
    local size_ok, size_error = validate_import_string_size(trimmed, "Profile string")
    if not size_ok then
        return false, size_error
    end

    local ok, data_or_error = self:DeserializeProfile(trimmed)
    if not ok then
        return false, data_or_error
    end

    local success, apply_error = self:ApplyProfileSnapshot(data_or_error)
    if not success then
        return false, apply_error
    end

    if Settings and SettingsPanel and SettingsPanel:IsShown() then
        HideUIPanel(SettingsPanel)
    end

    return true
end

function addon:RenameLayout(layout_type, old_name, new_name)
    local meta = get_layout_meta(layout_type)
    if not meta then
        return false, "Unsupported layout type."
    end

    local container = meta.edited()
    local layout = container and container[old_name]
    if not layout then
        return false, "Layout not found."
    end

    local normalized_name, name_error = self:NormalizeLayoutName(new_name)
    if not normalized_name then
        return false, name_error
    end
    new_name = normalized_name

    if self:IsDefaultLayoutName(layout_type, new_name) then
        return false, built_in_name_error(new_name)
    end
    if container[new_name] then
        return false, "A layout with that name already exists."
    end

    container[new_name] = layout
    container[old_name] = nil

    local current_container = meta.current()
    if current_container[old_name] then
        current_container[new_name] = current_container[old_name]
        current_container[old_name] = nil
    end

    local keybind = meta.keybind()
    if keybind.currentboard == old_name then
        keybind.currentboard = new_name
    end

    local selector_field = meta.selector
    if selector_field and addon[selector_field] then
        addon[selector_field]:SetDefaultText(new_name)
    end

    print(("KeyUI: Renamed %s layout '%s' to '%s'."):format(layout_type_labels[layout_type] or layout_type, old_name, new_name))
    addon:refresh_layouts()
    return true
end

function addon:CopyLayout(layout_type, source_name, new_name)
    local meta = get_layout_meta(layout_type)
    if not meta then
        return false, "Unsupported layout type."
    end

    local container = meta.edited()
    local source = container and container[source_name]
    if not source then
        return false, "Layout not found."
    end

    local normalized_name, name_error = self:NormalizeLayoutName(new_name)
    if not normalized_name then
        return false, name_error
    end
    new_name = normalized_name

    if self:IsDefaultLayoutName(layout_type, new_name) then
        return false, built_in_name_error(new_name)
    end
    if container[new_name] then
        return false, "A layout with that name already exists."
    end

    container[new_name] = deep_copy(source)

    local current_container = meta.current()
    wipe(current_container)
    current_container[new_name] = container[new_name]
    if layout_type == "controller" then
        addon:SyncControllerSystem()
    end

    local keybind = meta.keybind()
    keybind.currentboard = new_name

    local selector_field = meta.selector
    if selector_field and addon[selector_field] then
        addon[selector_field]:SetDefaultText(new_name)
    end

    print(("KeyUI: Copied %s layout '%s' to '%s'."):format(layout_type_labels[layout_type] or layout_type, source_name, new_name))
    addon:refresh_layouts()
    return true
end

-- Checks the name typed into the Save Layout dialog. Returns the normalized name, or nil
-- after telling the player why the layout cannot be saved under it, or nil and "pending"
-- while KEYUI_LAYOUT_OVERWRITE asks whether to replace another custom layout of that
-- name; its Replace button saves again with `force`. Saving the custom layout that is
-- being edited under its own name replaces it without asking: that is what Save is for.
function addon:CheckLayoutSaveName(layout_type, layout_name, force)
    local name, name_error = self:NormalizeLayoutName(layout_name)
    if not name then
        print("KeyUI: " .. (name_error or "Please enter a name for the layout before saving."))
        return nil
    end
    if self:IsDefaultLayoutName(layout_type, name) then
        print("KeyUI: " .. built_in_name_error(name))
        return nil
    end
    local meta = get_layout_meta(layout_type)
    local existing = meta and meta.edited()[name]
    if existing and not force then
        local active = meta.current()[name]
        if not (active and self:LayoutsEqual(active, existing)) then
            StaticPopup_Show("KEYUI_LAYOUT_OVERWRITE", layout_type_labels[layout_type] or layout_type, name, {
                layoutType = layout_type,
                layoutName = name,
            })
            return nil, "pending"
        end
    end
    return name
end

function addon:ShowProfileExportPopup()
    StaticPopup_Show("KEYUI_EXPORT_PROFILE")
end

function addon:ShowProfileImportPopup()
    StaticPopup_Show("KEYUI_IMPORT_PROFILE")
end

function addon:ShowLayoutRenamePopup(layout_type, layout_name)
    StaticPopup_Show("KEYUI_LAYOUT_RENAME", nil, nil, {
        layoutType = layout_type,
        layoutName = layout_name,
    })
end

function addon:ShowLayoutCopyPopup(layout_type, layout_name)
    StaticPopup_Show("KEYUI_LAYOUT_COPY", nil, nil, {
        layoutType = layout_type,
        layoutName = layout_name,
    })
end

function addon:SerializeTable(payload)
    return serialize_value(payload)
end

function addon:DeserializeTable(serialized)
    if type(serialized) ~= "string" then
        return false, "Serialized payload must be a string"
    end
    local size_ok, size_error = validate_import_string_size(serialized, "Serialized payload")
    if not size_ok then
        return false, size_error
    end

    local success, value_or_error = pcall(function()
        local value, position = deserialize_value(serialized, 1, 0, { nodes = 0 })
        if position <= #serialized then
            local remainder = serialized:sub(position):match("^%s*(.-)%s*$")
            if remainder ~= "" then
                error("Trailing data in serialized string")
            end
        end
        return value
    end)

    if not success then
        return false, value_or_error
    end

    return true, value_or_error
end

local layout_meta_map = {
    keyboard = {
        edited = function()
            keyui_settings.layout_edited_keyboard = keyui_settings.layout_edited_keyboard or {}
            return keyui_settings.layout_edited_keyboard
        end,
        current = function()
            keyui_settings.layout_current_keyboard = keyui_settings.layout_current_keyboard or {}
            return keyui_settings.layout_current_keyboard
        end,
        keybind = function()
            keyui_settings.key_bind_settings_keyboard = keyui_settings.key_bind_settings_keyboard or {}
            return keyui_settings.key_bind_settings_keyboard
        end,
        selector = "keyboard_selector",
        show_setting = "show_keyboard",
    },
    mouse = {
        edited = function()
            keyui_settings.layout_edited_mouse = keyui_settings.layout_edited_mouse or {}
            return keyui_settings.layout_edited_mouse
        end,
        current = function()
            keyui_settings.layout_current_mouse = keyui_settings.layout_current_mouse or {}
            return keyui_settings.layout_current_mouse
        end,
        keybind = function()
            keyui_settings.key_bind_settings_mouse = keyui_settings.key_bind_settings_mouse or {}
            return keyui_settings.key_bind_settings_mouse
        end,
        selector = "mouse_selector",
        show_setting = "show_mouse",
    },
    controller = {
        edited = function()
            keyui_settings.layout_edited_controller = keyui_settings.layout_edited_controller or {}
            return keyui_settings.layout_edited_controller
        end,
        current = function()
            keyui_settings.layout_current_controller = keyui_settings.layout_current_controller or {}
            return keyui_settings.layout_current_controller
        end,
        keybind = function()
            keyui_settings.key_bind_settings_controller = keyui_settings.key_bind_settings_controller or {}
            return keyui_settings.key_bind_settings_controller
        end,
        selector = "controller_selector",
        show_setting = "show_controller",
    },
}

get_layout_meta = function(layout_type)
    return layout_meta_map[layout_type]
end

local function get_layout_container(layout_type)
    local meta = get_layout_meta(layout_type)
    if not meta then return end
    return meta.edited()
end

-- A free name for a new custom layout: neither taken by another custom layout nor the
-- name of a built-in one.
local function ensure_unique_layout_name(container, base_name, layout_type)
    local function taken(candidate)
        return container[candidate] ~= nil or addon:IsDefaultLayoutName(layout_type, candidate)
    end
    local candidate = base_name
    if not taken(candidate) then
        return candidate
    end
    local suffix = 2
    repeat
        candidate = ("%s (%d)"):format(base_name, suffix)
        suffix = suffix + 1
    until not taken(candidate)
    return candidate
end

function addon:SerializeLayoutPayload(layout_type, layout_name, layout_data)
    local normalized_name, name_error = self:NormalizeLayoutName(layout_name)
    if not normalized_name then
        return nil, name_error
    end

    if type(layout_data) ~= "table" then
        return nil, "Layout data is invalid."
    end

    if self.ValidateLayoutData then
        local valid, validation_error = self:ValidateLayoutData(layout_type, layout_data)
        if not valid then
            return nil, validation_error or "Layout validation failed."
        end
    end

    local payload = {
        version = LAYOUT_EXPORT_VERSION,
        layoutType = layout_type,
        name = normalized_name,
        layout = deep_copy(layout_data),
    }

    local ok, encoded = pcall(self.SerializeTable, self, payload)
    if not ok then
        return nil, encoded
    end
    return encoded
end

function addon:DeserializeLayoutPayload(serialized)
    local ok, payload = self:DeserializeTable(serialized)
    if not ok then
        return false, payload
    end

    if type(payload) ~= "table" then
        return false, "Layout payload malformed."
    end

    if payload.version ~= LAYOUT_EXPORT_VERSION then
        return false, "Unsupported layout version."
    end

    if type(payload.layoutType) ~= "string" then
        return false, "Layout type missing."
    end

    if type(payload.layout) ~= "table" then
        return false, "Layout data missing."
    end

    if self.ValidateLayoutPayload then
        local valid, validation_error = self:ValidateLayoutPayload(payload)
        if not valid then
            return false, validation_error or "Layout validation failed."
        end
    end

    return true, payload
end

function addon:ImportLayoutString(layout_type, serialized)
    if type(serialized) ~= "string" then
        return false, "Invalid layout string."
    end

    local trimmed = serialized:match("^%s*(.-)%s*$")
    if trimmed == "" then
        return false, "Layout string is empty."
    end
    local size_ok, size_error = validate_import_string_size(trimmed, "Layout string")
    if not size_ok then
        return false, size_error
    end

    local ok, payload = self:DeserializeLayoutPayload(trimmed)
    if not ok then
        return false, payload
    end

    if payload.layoutType ~= layout_type then
        local expected = layout_type_labels[layout_type] or layout_type
        local actual = layout_type_labels[payload.layoutType] or payload.layoutType
        return false, ("Layout is for %s, not %s."):format(actual, expected)
    end

    local meta = get_layout_meta(layout_type)
    if not meta then
        return false, "Unsupported layout category."
    end

    local container = meta.edited()

    local base_name
    if type(payload.name) == "string" then
        base_name = self:NormalizeLayoutName(payload.name)
    end
    if not base_name then
        base_name = ("Imported %s Layout"):format(layout_type_labels[layout_type] or "")
    end

    local unique_name = ensure_unique_layout_name(container, base_name, layout_type)
    container[unique_name] = deep_copy(payload.layout)

    local current_container = meta.current()
    wipe(current_container)
    current_container[unique_name] = container[unique_name]
    if layout_type == "controller" then
        addon:SyncControllerSystem()
    end

    local keybind = meta.keybind()
    keybind.currentboard = unique_name

    local selector_field = meta.selector
    if selector_field and addon[selector_field] then
        addon[selector_field]:SetDefaultText(unique_name)
    end

    print(("KeyUI: Imported %s layout '%s'."):format(layout_type_labels[layout_type] or layout_type, unique_name))
    if addon.open then
        addon:refresh_layouts()
    elseif meta.show_setting and keyui_settings[meta.show_setting] then
        addon:load()
    end
    return true
end

function addon:ShowLayoutExportPopup(layout_type, layout_name, layout_data)
    local encoded, err = self:SerializeLayoutPayload(layout_type, layout_name, layout_data)
    if not encoded then
        print(("KeyUI: Unable to export layout - %s"):format(err or "Unknown error"))
        return
    end

    -- The device and the name go in as text arguments, which the client formats into the
    -- dialog text and sizes the dialog for. The dialog used to set them in OnShow on
    -- self.text, a field no client has (it is Text), so they never showed.
    StaticPopup_Show("KEYUI_EXPORT_LAYOUT", layout_type_labels[layout_type] or "KeyUI", layout_name or "Layout", {
        payload = encoded,
        name = layout_name,
        layoutType = layout_type,
    })
end

function addon:ShowLayoutImportPopup(layout_type)
    StaticPopup_Show("KEYUI_IMPORT_LAYOUT", layout_type_labels[layout_type] or "KeyUI", nil, {
        layoutType = layout_type,
    })
end

local function clear_key_collection(collection)
    if not collection then return end
    for i = #collection, 1, -1 do
        local button = collection[i]
        if button then
            if button.keypress_ticker then
                button.keypress_ticker:Cancel()
                button.keypress_ticker = nil
            end
            if button.Hide then
                button:Hide()
            end
            addon:SetKeyCaptureEnabled(button, false)
        end
        collection[i] = nil
    end
end

local function clear_key_button_pool(pool)
    if type(pool) ~= "table" then
        return
    end
    local discarded = {}
    for i = #pool, 1, -1 do
        local button = pool[i]
        if button then
            if button.keypress_ticker then
                button.keypress_ticker:Cancel()
                button.keypress_ticker = nil
            end
            if button.keypress_highlight then
                button.keypress_highlight:Hide()
            end
            addon:SetKeyCaptureEnabled(button, false)
            button:Hide()
            discarded[button] = true
        end
        pool[i] = nil
    end
    addon:ReleaseFontStrings(discarded)
end

-- Nilled by a reset or a profile import and rebuilt from scratch afterwards, with the
-- settings of that moment, so their font strings go too.
local DISCARDED_WIDGETS = {
    "dropdown",
    "keyboard_selector",
    "mouse_selector",
    "controller_selector",
    "keyui_tooltip_frame",
    "name_input_dialog",
    "edit_layout_dialog",
    "controls_frame",
}

function addon:DiscardControlWidgets()
    local discarded = {}
    for _, field in ipairs(DISCARDED_WIDGETS) do
        if self[field] then
            hide_widget(self[field])
            discarded[self[field]] = true
        end
        self[field] = nil
    end
    self:ReleaseFontStrings(discarded)

    -- The modifier checkboxes went with the Controls window, so what they pinned goes too.
    -- The next window comes up unticked; after a profile import the keys stayed on the
    -- pinned layer with no ticked checkbox to take them off it. A modifier held on the
    -- keyboard is read again when KeyUI opens (sync_modifiers_from_keyboard).
    self.modif = { ALT = false, CTRL = false, SHIFT = false }
    self.alt_checkbox = false
    self.ctrl_checkbox = false
    self.shift_checkbox = false
    self:update_modifier_string()
end

local function hide_resettable_frames(self)
    hide_widget(self.keyboard_frame)
    hide_widget(self.mouse_image)
    hide_widget(self.mouse_frame)
    hide_widget(self.controller_frame)
    hide_widget(self.controller_image)
    hide_widget(self.controls_frame)
    hide_widget(self.selection_frame)
    hide_widget(self.keyui_tooltip_frame)
    hide_widget(self.edit_resume_prompt)
    hide_widget(self.dropdown)
    hide_widget(self.name_input_dialog)
    hide_widget(self.edit_layout_dialog)
    hide_widget(self.keyboard_selector)
    hide_widget(self.mouse_selector)
    hide_widget(self.controller_selector)
    hide_widget(self.performance_overlay)

    if self.performance_overlay_ticker then
        self.performance_overlay_ticker:Cancel()
        self.performance_overlay_ticker = nil
    end

    self:DiscardControlWidgets()

    self.current_clicked_key = nil
    self.current_hovered_button = nil
    self.current_pushed_button = nil
end

local function reset_saved_variables()
    local minimap_db = keyui_settings.minimap
    wipe(keyui_settings)
    keyui_settings.minimap = minimap_db or {}
    wipe(keyui_settings.minimap)
    keyui_settings.minimap.hide = false

    addon:InitializeSettings()
end

local function reset_runtime_flags(self)
    self.suspension = nil
    clear_key_collection(self.keys_keyboard)
    clear_key_collection(self.keys_mouse)
    clear_key_collection(self.keys_controller)
    clear_key_button_pool(self.key_button_pools and self.key_button_pools.keyboard)
    clear_key_button_pool(self.key_button_pools and self.key_button_pools.mouse)
    clear_key_button_pool(self.key_button_pools and self.key_button_pools.controller)

    self.keys_keyboard = {}
    self.keys_mouse = {}
    self.keys_controller = {}
    self.key_button_pools = {
        keyboard = {},
        mouse = {},
        controller = {},
    }
    self.key_lookup = {}

    self.keyboard_locked = true
    self.mouse_locked = true
    self.controller_locked = true

    self.keys_keyboard_edited = false
    self.keys_mouse_edited = false
    self.keys_controller_edited = false

    self:set_open(false)
    self.in_combat = false
    self.is_keyboard_visible = false
    self.is_mouse_visible = false
    self.is_controller_visible = false

    self.controller_system = nil

    self.modif = { ALT = false, CTRL = false, SHIFT = false }
    self.current_modifier_string = ""
    self.short_modifier_string = ""
    self.alt_checkbox = false
    self.ctrl_checkbox = false
    self.shift_checkbox = false
    self.active_control_tab = ""

    self.deferred_ui_updates = {
        refresh_layouts = false,
        apply_click_through = false,
    }
    self.retail_action_block_warned_this_combat = false

    self.tutorial_frame1_created = false
    self.tutorial_frame2_created = false
    self.unresolved_click_bindings = {}
    self:ResetPerformanceStats()
end

local function reset_frame_positions(self)
    if self.keyboard_frame then
        self.keyboard_frame:ClearAllPoints()
        self.keyboard_frame:SetPoint("CENTER", UIParent, "CENTER", -300, 0)
        self.keyboard_frame:SetScale(1)
        if self.keyboard_frame.edit_frame then
            self.keyboard_frame.edit_frame:Hide()
        end
    end

    if self.mouse_image then
        self.mouse_image:ClearAllPoints()
        self.mouse_image:SetPoint("CENTER", UIParent, "CENTER", 450, 0)
        self.mouse_image:SetScale(1)
        if self.mouse_image.edit_frame then
            self.mouse_image.edit_frame:Hide()
        end
    end

    if self.mouse_frame then
        self.mouse_frame:ClearAllPoints()
        if self.mouse_image then
            self.mouse_frame:SetPoint("RIGHT", self.mouse_image, "LEFT", 5, -25)
        else
            self.mouse_frame:SetPoint("RIGHT", UIParent, "CENTER", 0, -25)
        end
        self.mouse_frame:SetScale(1)
    end

    if self.controller_frame then
        self.controller_frame:ClearAllPoints()
        self.controller_frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        self.controller_frame:SetScale(1)
        if self.controller_frame.edit_frame then
            self.controller_frame.edit_frame:Hide()
        end
    end

    if self.controller_image then
        self.controller_image:Hide()
    end

    if self.controls_frame then
        self.controls_frame:ClearAllPoints()
        self.controls_frame:SetPoint("TOP", UIParent, "TOP", 0, -50)
        local expanded_height = keyui_settings.controls_expanded
            and UI_CONSTANTS.controls_height_expanded
            or UI_CONSTANTS.controls_height_collapsed
        self.controls_frame:SetHeight(expanded_height)
    end

    if self.selection_frame then
        self.selection_frame:ClearAllPoints()
        self.selection_frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
end

function addon:ResetAddonSettings()
    -- Hides and rebuilds frames that parent secure buttons. The confirmation popup can
    -- still be accepted after a fight has started.
    if self:IsBlockedByCombat() then
        return
    end
    hide_resettable_frames(self)
    reset_saved_variables()
    reset_runtime_flags(self)
    reset_frame_positions(self)
    self:ApplyEscClose()
    self:SyncMinimapButton()

    -- Refresh Settings Panel UI to reflect reset values
    if Settings and Settings.SetValue then
        -- Update all registered settings to trigger UI refresh
        Settings.SetValue("KEYUI_MINIMAP_BUTTON", not keyui_settings.minimap.hide)
        Settings.SetValue("KEYUI_SHOW_KEYBOARD", keyui_settings.show_keyboard)
        Settings.SetValue("KEYUI_SHOW_MOUSE", keyui_settings.show_mouse)
        Settings.SetValue("KEYUI_SHOW_CONTROLLER", keyui_settings.show_controller)
        Settings.SetValue("KEYUI_FRAME_BUTTONS", keyui_settings.frame_buttons)
        Settings.SetValue("KEYUI_KEY_STYLE", keyui_settings.key_style)
        Settings.SetValue("KEYUI_KEY_OPACITY", math.floor(keyui_settings.key_opacity * 100 + 0.5))
        Settings.SetValue("KEYUI_COMBAT_MODE", keyui_settings.combat_mode)
        Settings.SetValue("KEYUI_FONT_FACE", keyui_settings.font_face)
        Settings.SetValue("KEYUI_FONT_SIZE", keyui_settings.font_base_size)
    end

    addon:RefreshAllFonts()

    print("KeyUI: Settings reset to defaults.")
end

StaticPopupDialogs["KEYUI_EXPORT_PROFILE"] = {
    text = "Copy the profile string below to share your KeyUI configuration.",
    button1 = CLOSE,
    hasEditBox = true,
    -- Popups are pooled, and the client applies maxLetters only when a dialog sets it
    -- (GameDialog.lua, all five clients): without it, a limit left by a Blizzard dialog
    -- (24, 32, ...) would cut the text. 0 means no limit.
    maxLetters = 0,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self)
        local editBox = self.editBox or self.EditBox
        if not editBox then
            return
        end
        local text, err = addon:GetProfileExportString()
        if text then
            editBox:SetText(text)
        else
            editBox:SetText(err or "Failed to generate profile string.")
        end
        editBox:SetFocus()
        editBox:HighlightText()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        self:ClearFocus()
    end,
}

StaticPopupDialogs["KEYUI_IMPORT_PROFILE"] = {
    text = "Paste a KeyUI profile string to import:",
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
    -- Popups are pooled, and the client applies maxLetters only when a dialog sets it
    -- (GameDialog.lua, all five clients): without it, a limit left by a Blizzard dialog
    -- (24, 32, ...) would cut the text. 0 means no limit.
    maxLetters = 0,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self)
        local editBox = self.editBox or self.EditBox
        if not editBox then
            return
        end
        editBox:SetText("")
        editBox:SetFocus()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        StaticPopup_OnClick(self:GetParent(), 1)
    end,
    OnAccept = function(self)
        local editBox = self.editBox or self.EditBox
        local text = editBox and editBox:GetText() or ""
        local ok, err = addon:ImportProfileString(text)
        if not ok then
            print(("KeyUI: Import failed - %s"):format(err or "Unknown error"))
        end
    end,
}

StaticPopupDialogs["KEYUI_EXPORT_LAYOUT"] = {
    text = "Copy the %s layout '%s' string below:",
    button1 = CLOSE,
    hasEditBox = true,
    -- Popups are pooled, and the client applies maxLetters only when a dialog sets it
    -- (GameDialog.lua, all five clients): without it, a limit left by a Blizzard dialog
    -- (24, 32, ...) would cut the text. 0 means no limit.
    maxLetters = 0,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self, data)
        local editBox = self.editBox or self.EditBox
        if not editBox then
            return
        end

        editBox:SetText(data and data.payload or "Failed to build layout string.")
        editBox:SetFocus()
        editBox:HighlightText()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        self:ClearFocus()
    end,
}

StaticPopupDialogs["KEYUI_IMPORT_LAYOUT"] = {
    text = "Paste a %s layout string to import:",
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
    -- Popups are pooled, and the client applies maxLetters only when a dialog sets it
    -- (GameDialog.lua, all five clients): without it, a limit left by a Blizzard dialog
    -- (24, 32, ...) would cut the text. 0 means no limit.
    maxLetters = 0,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self, data)
        local editBox = self.editBox or self.EditBox
        if not editBox then
            return
        end

        editBox:SetText("")
        editBox:SetFocus()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        StaticPopup_OnClick(self:GetParent(), 1)
    end,
    OnAccept = function(self, data)
        local editBox = self.editBox or self.EditBox
        local text = editBox and editBox:GetText() or ""
        local layout_type = data and data.layoutType or "keyboard"
        local ok, err = addon:ImportLayoutString(layout_type, text)
        if not ok then
            print(("KeyUI: Layout import failed - %s"):format(err or "Unknown error"))
        end
    end,
}

StaticPopupDialogs["KEYUI_LAYOUT_RENAME"] = {
    text = "Enter a new name for this layout:",
    button1 = SAVE,
    button2 = CANCEL,
    hasEditBox = true,
    -- Set for the same reason as on the import/export popups; names may be this long.
    maxLetters = MAX_LAYOUT_NAME_LENGTH,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self, data)
        local editBox = self.editBox or self.EditBox
        if not editBox then return end
        editBox:SetText(data and data.layoutName or "")
        editBox:HighlightText()
        editBox:SetFocus()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        StaticPopup_OnClick(self:GetParent(), 1)
    end,
    OnAccept = function(self, data)
        local editBox = self.editBox or self.EditBox
        local new_name = editBox and editBox:GetText() or ""
        local layout_type = data and data.layoutType or "keyboard"
        local old_name = data and data.layoutName or ""
        local ok, err = addon:RenameLayout(layout_type, old_name, new_name)
        if not ok then
            print(("KeyUI: Unable to rename layout - %s"):format(err or "Unknown error"))
            -- Truthy keeps the popup up (StaticPopup_OnClick on every client), with the
            -- name still in it; it used to close and the name had to be typed again.
            return true
        else
            self:Hide()
        end
    end,
}

-- Asked by addon:CheckLayoutSaveName. The client formats the text with the device label
-- and the layout name as arguments, so a "%" in the name is harmless.
StaticPopupDialogs["KEYUI_LAYOUT_OVERWRITE"] = {
    text = "A %s layout named '%s' already exists. Replace it?",
    button1 = ACCEPT,
    button2 = CANCEL,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnAccept = function(_, data)
        local save = data and addon["save_" .. tostring(data.layoutType) .. "_layout"]
        if not save then
            return
        end
        if save(addon, data.layoutName, true) and addon.controls_frame then
            addon.controls_frame:Show()
        end
    end,
    -- Back to the name dialog, where the edits can go under another name or be cancelled.
    -- ESC lands here as well.
    OnCancel = function()
        if addon.name_input_dialog then
            addon.name_input_dialog:Show()
        end
    end,
}

StaticPopupDialogs["KEYUI_LAYOUT_COPY"] = {
    text = "Enter a name for the copied layout:",
    button1 = ACCEPT,
    button2 = CANCEL,
    hasEditBox = true,
    -- Set for the same reason as on the import/export popups; names may be this long.
    maxLetters = MAX_LAYOUT_NAME_LENGTH,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self, data)
        local editBox = self.editBox or self.EditBox
        if not editBox then return end
        local base = data and data.layoutName and (data.layoutName .. " Copy") or "New Layout"
        local layout_type = data and data.layoutType or "keyboard"
        local container = get_layout_container(layout_type) or {}
        local normalized_base = sanitize_layout_name(base)
        if normalized_base == "" then
            normalized_base = "New Layout"
        end
        if #normalized_base > MAX_LAYOUT_NAME_LENGTH then
            normalized_base = normalized_base:sub(1, MAX_LAYOUT_NAME_LENGTH)
        end
        local suggestion = ensure_unique_layout_name(container, normalized_base, layout_type)
        editBox:SetText(suggestion)
        editBox:HighlightText()
        editBox:SetFocus()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        StaticPopup_OnClick(self:GetParent(), 1)
    end,
    OnAccept = function(self, data)
        local editBox = self.editBox or self.EditBox
        local new_name = editBox and editBox:GetText() or ""
        local layout_type = data and data.layoutType or "keyboard"
        local source_name = data and data.layoutName or ""
        local ok, err = addon:CopyLayout(layout_type, source_name, new_name)
        if not ok then
            print(("KeyUI: Unable to copy layout - %s"):format(err or "Unknown error"))
            -- As for the rename: the popup stays, with the name still in it.
            return true
        else
            self:Hide()
        end
    end,
}
