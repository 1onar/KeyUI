local _, addon = ...

local MAX_LAYOUT_NAME_LENGTH = 120
local MAX_LAYOUT_ENTRIES = 600
local MAX_LAYOUT_ABS_COORD = 10000
local MAX_LAYOUT_DIMENSION = 4000

addon.MAX_LAYOUT_NAME_LENGTH = MAX_LAYOUT_NAME_LENGTH

local VALID_LAYOUT_TYPES = {
    keyboard = true,
    mouse = true,
    controller = true,
}

local CONTROLLER_LAYOUT_TYPES = {
    generic = true,
    xbox = true,
    ds4 = true,
    ds5 = true,
    deck = true,
}

-- A number that is neither NaN nor infinite. An imported string can carry "nan" or
-- "inf" (tonumber accepts both), and NaN fails every < and > test, so a plain range
-- check would let it through to SetPoint and SetSize.
local function is_finite(value)
    return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function trim(value)
    if type(value) ~= "string" then
        return ""
    end
    return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- Visibility of the buttons on top of the device frames (Options, Controls, Close and the
-- arrow menu): faded while the pointer is away, shown only on mouseover, or never.
addon.FRAME_BUTTON_MODES = {
    transparent = true,
    mouseover = true,
    hidden = true,
}

-- Look of the keyboard keys: drawn as keycaps (raised edge, icon above the centre) or flat
-- (no edge, the icon fills the key). Issue #77.
addon.KEY_STYLES = {
    keycap = true,
    flat = true,
}

-- What an open KeyUI does when combat starts: close, hide and come back by itself after
-- the fight ("hide"), or stay where it is.
addon.COMBAT_MODES = {
    close = true,
    hide = true,
    stay = true,
}

local function normalize_bool(settings, key, default)
    if settings[key] == nil then
        settings[key] = default
    elseif type(settings[key]) ~= "boolean" then
        settings[key] = default
    end
end

local function normalize_number(settings, key, default, min_value, max_value)
    local value = settings[key]
    if not is_finite(value) then
        value = default
    end
    if min_value and value < min_value then
        value = min_value
    end
    if max_value and value > max_value then
        value = max_value
    end
    settings[key] = value
end

local function normalize_table(settings, key)
    if type(settings[key]) ~= "table" then
        settings[key] = {}
    end
end

-- A saved frame position goes straight to SetPoint and SetScale, which raise on anything
-- but a number. Half a position is none. The scale range is that of the size slider.
local function normalize_position(settings, key)
    normalize_table(settings, key)
    local position = settings[key]
    if not (is_finite(position.x) and is_finite(position.y)) then
        position.x, position.y = nil, nil
    end
    normalize_number(position, "scale", 1, 0.5, 1.5)
end

local function validate_keybind_settings(settings, key)
    local bucket = settings[key]
    if bucket == nil then
        return true
    end
    if type(bucket) ~= "table" then
        return false, ("Invalid settings bucket '%s'."):format(key)
    end
    if bucket.currentboard ~= nil and type(bucket.currentboard) ~= "string" then
        return false, ("Invalid currentboard type in '%s'."):format(key)
    end
    return true
end

function addon:NormalizeSettingTypes(settings)
    if type(settings) ~= "table" then
        return false, "Settings payload is invalid."
    end

    normalize_bool(settings, "show_keyboard", false)
    normalize_bool(settings, "show_mouse", false)
    normalize_bool(settings, "show_controller", false)
    normalize_bool(settings, "show_keyboard_background", true)
    normalize_bool(settings, "fill_keyboard_gaps", false)
    normalize_bool(settings, "show_mouse_graphic", true)
    normalize_bool(settings, "show_controller_background", true)
    normalize_bool(settings, "show_pushed_texture", true)
    normalize_bool(settings, "close_on_esc", true)
    normalize_bool(settings, "show_empty_binds", false)
    normalize_bool(settings, "show_interface_binds", false)
    normalize_bool(settings, "tutorial_completed", false)
    normalize_bool(settings, "listen_to_modifier", true)
    normalize_bool(settings, "dynamic_modifier", false)
    normalize_bool(settings, "controls_expanded", false)
    normalize_bool(settings, "show_keypress_highlight", true)
    normalize_bool(settings, "show_actionbar_mode", true)
    normalize_bool(settings, "show_charge_cooldown", true)
    normalize_bool(settings, "show_loc_cooldown", true)
    normalize_bool(settings, "show_attack_flash", true)
    normalize_bool(settings, "show_proc_glow", true)
    normalize_bool(settings, "show_equipped_border", true)
    normalize_bool(settings, "show_pet_autocast", true)
    normalize_bool(settings, "position_locked", false)
    normalize_bool(settings, "click_through", false)
    normalize_bool(settings, "performance_debug", false)

    normalize_number(settings, "font_base_size", 16, 10, 24)
    normalize_number(settings, "key_opacity", 1, 0.2, 1)

    if type(settings.font_face) ~= "string" or settings.font_face == "" then
        settings.font_face = "Expressway"
    end

    if not addon.FRAME_BUTTON_MODES[settings.frame_buttons] then
        settings.frame_buttons = "transparent"
    end

    if not addon.KEY_STYLES[settings.key_style] then
        settings.key_style = "keycap"
    end

    if not addon.COMBAT_MODES[settings.combat_mode] then
        settings.combat_mode = "close"
    end

    normalize_position(settings, "keyboard_position")
    normalize_position(settings, "mouse_position")
    normalize_position(settings, "controller_position")
    normalize_table(settings, "layout_current_keyboard")
    normalize_table(settings, "layout_current_mouse")
    normalize_table(settings, "layout_current_controller")
    normalize_table(settings, "layout_edited_keyboard")
    normalize_table(settings, "layout_edited_mouse")
    normalize_table(settings, "layout_edited_controller")
    normalize_table(settings, "key_bind_settings_keyboard")
    normalize_table(settings, "key_bind_settings_mouse")
    normalize_table(settings, "key_bind_settings_controller")

    if type(settings.minimap) ~= "table" then
        settings.minimap = {}
    end
    normalize_bool(settings.minimap, "hide", false)
    if not is_finite(settings.minimap.minimapPos) then
        settings.minimap.minimapPos = nil
    end

    local schema_version = settings.schema_version
    if type(schema_version) ~= "number" then
        schema_version = 0
    end
    if schema_version > addon.SETTINGS_SCHEMA_VERSION then
        return false, "Settings schema is newer than this addon version."
    end
    settings.schema_version = addon.SETTINGS_SCHEMA_VERSION

    return true
end

function addon:ValidateLayoutData(layout_type, layout_data)
    if not VALID_LAYOUT_TYPES[layout_type] then
        return false, "Unsupported layout type."
    end

    if type(layout_data) ~= "table" then
        return false, "Layout data must be a table."
    end

    local entry_count = 0
    for index, row in ipairs(layout_data) do
        entry_count = entry_count + 1
        if entry_count > MAX_LAYOUT_ENTRIES then
            return false, "Layout has too many entries."
        end
        if type(row) ~= "table" then
            return false, ("Layout entry %d must be a table."):format(index)
        end

        local key = row[1]
        local x = row[2]
        local y = row[3]
        local width = row[4]
        local height = row[5]

        if type(key) ~= "string" then
            return false, ("Layout entry %d has invalid key label."):format(index)
        end
        if not is_finite(x) or not is_finite(y) then
            return false, ("Layout entry %d has invalid coordinates."):format(index)
        end
        if math.abs(x) > MAX_LAYOUT_ABS_COORD or math.abs(y) > MAX_LAYOUT_ABS_COORD then
            return false, ("Layout entry %d coordinates exceed bounds."):format(index)
        end

        if not is_finite(width) or not is_finite(height) then
            return false, ("Layout entry %d has invalid dimensions."):format(index)
        end
        if width <= 0 or height <= 0 or width > MAX_LAYOUT_DIMENSION or height > MAX_LAYOUT_DIMENSION then
            return false, ("Layout entry %d dimensions exceed bounds."):format(index)
        end

        if layout_type == "keyboard" then
            local icon_width = row[6]
            local icon_height = row[7]
            if icon_width ~= nil and (not is_finite(icon_width) or icon_width <= 0 or icon_width > MAX_LAYOUT_DIMENSION) then
                return false, ("Keyboard layout entry %d has invalid icon width."):format(index)
            end
            if icon_height ~= nil and (not is_finite(icon_height) or icon_height <= 0 or icon_height > MAX_LAYOUT_DIMENSION) then
                return false, ("Keyboard layout entry %d has invalid icon height."):format(index)
            end
        end
    end

    -- ipairs stops at the first missing row, while the key generators and the serializer
    -- go by `#`, which may count past it. A row numbered beyond the ones checked above
    -- (rows 1, 2 and 4) would reach them unchecked, and the gap would raise there.
    for key in pairs(layout_data) do
        if type(key) == "number" and not (key >= 1 and key <= entry_count and key % 1 == 0) then
            return false, "Layout entries must be numbered from 1 without gaps."
        end
    end

    if layout_type == "controller" then
        local controller_type = layout_data.layout_type
        if controller_type ~= nil then
            if type(controller_type) ~= "string" or not CONTROLLER_LAYOUT_TYPES[controller_type] then
                return false, "Controller layout_type is invalid."
            end
        end
    end

    return true
end

-- Renumbers the rows of a layout from 1 without gaps, in place and in their order; what
-- sits under a number without being a row is dropped. Returns true when anything changed.
-- For layouts already in the saved variables: an import refuses a gap (ValidateLayoutData),
-- but a layout saved before that check must not raise in the key generators at every
-- refresh, and closing the gap loses nothing.
local function repair_layout_rows(layout_data)
    local numbers = {}
    for key in pairs(layout_data) do
        if type(key) == "number" then
            numbers[#numbers + 1] = key
        end
    end
    table.sort(numbers)

    local contiguous = true
    for index, key in ipairs(numbers) do
        if key ~= index or type(layout_data[key]) ~= "table" then
            contiguous = false
            break
        end
    end
    if contiguous then
        return false
    end

    local rows = {}
    for _, key in ipairs(numbers) do
        if type(layout_data[key]) == "table" then
            rows[#rows + 1] = layout_data[key]
        end
        layout_data[key] = nil
    end
    for index, row in ipairs(rows) do
        layout_data[index] = row
    end
    return true
end

local LAYOUT_BUCKETS = {
    "layout_edited_keyboard", "layout_edited_mouse", "layout_edited_controller",
    "layout_current_keyboard", "layout_current_mouse", "layout_current_controller",
}

-- Called at login and after a profile import, once the layout tables exist.
function addon:RepairSavedLayouts(settings)
    for _, bucket_name in ipairs(LAYOUT_BUCKETS) do
        local bucket = settings[bucket_name]
        if type(bucket) == "table" then
            for name, layout_data in pairs(bucket) do
                if type(layout_data) ~= "table" then
                    bucket[name] = nil
                else
                    repair_layout_rows(layout_data)
                end
            end
        end
    end
end

local function validate_layout_bucket(settings, layout_type, key)
    local bucket = settings[key]
    if bucket == nil then
        return true
    end
    if type(bucket) ~= "table" then
        return false, ("Layout bucket '%s' is invalid."):format(key)
    end

    for name, layout_data in pairs(bucket) do
        local normalized_name = trim(name)
        if normalized_name == "" then
            return false, ("Layout in '%s' has empty name."):format(key)
        end
        if #normalized_name > MAX_LAYOUT_NAME_LENGTH then
            return false, ("Layout name in '%s' is too long."):format(key)
        end

        local ok, err = addon:ValidateLayoutData(layout_type, layout_data)
        if not ok then
            return false, ("Layout '%s' in '%s' is invalid: %s"):format(normalized_name, key, err)
        end
    end

    return true
end

function addon:ValidateProfileSnapshot(snapshot)
    if type(snapshot) ~= "table" then
        return false, "Invalid profile data."
    end

    if type(snapshot.version) ~= "number" then
        return false, "Profile version is invalid."
    end

    if snapshot.schemaVersion ~= nil and type(snapshot.schemaVersion) ~= "number" then
        return false, "Profile schema version is invalid."
    end

    if type(snapshot.settings) ~= "table" then
        return false, "Profile missing settings data."
    end

    local settings = snapshot.settings
    local ok, err = self:NormalizeSettingTypes(settings)
    if not ok then
        return false, err
    end

    ok, err = validate_keybind_settings(settings, "key_bind_settings_keyboard")
    if not ok then return false, err end
    ok, err = validate_keybind_settings(settings, "key_bind_settings_mouse")
    if not ok then return false, err end
    ok, err = validate_keybind_settings(settings, "key_bind_settings_controller")
    if not ok then return false, err end

    ok, err = validate_layout_bucket(settings, "keyboard", "layout_edited_keyboard")
    if not ok then return false, err end
    ok, err = validate_layout_bucket(settings, "mouse", "layout_edited_mouse")
    if not ok then return false, err end
    ok, err = validate_layout_bucket(settings, "controller", "layout_edited_controller")
    if not ok then return false, err end
    ok, err = validate_layout_bucket(settings, "keyboard", "layout_current_keyboard")
    if not ok then return false, err end
    ok, err = validate_layout_bucket(settings, "mouse", "layout_current_mouse")
    if not ok then return false, err end
    ok, err = validate_layout_bucket(settings, "controller", "layout_current_controller")
    if not ok then return false, err end

    return true
end

function addon:ValidateLayoutPayload(payload)
    if type(payload) ~= "table" then
        return false, "Layout payload malformed."
    end
    if type(payload.layoutType) ~= "string" then
        return false, "Layout type missing."
    end
    if not VALID_LAYOUT_TYPES[payload.layoutType] then
        return false, "Unsupported layout type."
    end
    if type(payload.layout) ~= "table" then
        return false, "Layout data missing."
    end

    local name = payload.name
    if name ~= nil then
        local normalized_name = trim(name)
        if normalized_name == "" then
            return false, "Layout name cannot be empty."
        end
        if #normalized_name > MAX_LAYOUT_NAME_LENGTH then
            return false, "Layout name is too long."
        end
        payload.name = normalized_name
    end

    return self:ValidateLayoutData(payload.layoutType, payload.layout)
end
