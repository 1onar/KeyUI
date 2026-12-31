local _, addon = ...
local internal = addon.internal

-- Initialize libraries
local LibDBIcon = LibStub("LibDBIcon-1.0", true)
local LDB = LibStub("LibDataBroker-1.1")

local PROFILE_EXPORT_VERSION = 1
local LAYOUT_EXPORT_VERSION = 1
local UI_CONSTANTS = addon.UI_CONSTANTS or {
    controls_height_collapsed = 200,
    controls_height_expanded = 400,
}
addon.UI_CONSTANTS = UI_CONSTANTS
addon.key_button_pools = addon.key_button_pools or {
    keyboard = {},
    mouse = {},
    controller = {},
}

-- ============================================================================
-- API Compatibility Layer
-- ============================================================================
local API_COMPAT = {
    has_modern_spellbook = (C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines ~= nil),
    has_legacy_spell_api = (_G.GetSpellBookItemInfo ~= nil and _G.GetNumSpellTabs ~= nil),
    has_assisted_combat = (C_AssistedCombat and C_AssistedCombat.IsAvailable ~= nil),
    has_actionbar_getspell = (C_ActionBar and C_ActionBar.GetSpell ~= nil),
    has_modern_action_cooldown = (C_ActionBar and C_ActionBar.GetActionCooldown ~= nil),
    has_modern_spell_cooldown  = (C_Spell and C_Spell.GetSpellCooldown ~= nil),
    has_modern_action_usable   = (C_ActionBar and C_ActionBar.IsUsableAction ~= nil),
    has_modern_action_in_range = (C_ActionBar and C_ActionBar.IsActionInRange ~= nil),
    has_modern_display_count   = (C_ActionBar and C_ActionBar.GetActionDisplayCount ~= nil),
    has_modern_action_charges  = (C_ActionBar and C_ActionBar.GetActionCharges ~= nil),
    -- 12.0 cooldown "duration objects": opaque handles a Cooldown widget accepts even
    -- when the timings inside them are secret to addon (tainted) code.
    --
    -- Presence alone is not the deciding factor: all five clients document these,
    -- so testing for them would put MoP, TBC and Era on the new path too. Only
    -- Retail 12.x actually hides timings from addons, and C_Secrets says so
    -- outright, so gate on that and leave Classic on the numeric path it has
    -- always used.
    has_action_duration_objects = (C_ActionBar and C_ActionBar.GetActionCooldownDuration ~= nil),
    has_spell_duration_objects  = (C_Spell and C_Spell.GetSpellCooldownDuration ~= nil),
    cooldowns_may_be_secret     = (C_Secrets and C_Secrets.HasSecretRestrictions
                                   and C_Secrets.HasSecretRestrictions()) or false,
}
addon.api_compat = API_COMPAT
addon.compat = addon.compat or {}

-- Action bar API. Since 12.0.0 the bare globals (HasAction, GetActionTexture, ...) are
-- only forwarders to C_ActionBar in Blizzard_DeprecatedActionBar -- on all five clients,
-- Classic included. That file loads only while the loadDeprecationFallbacks CVar is on,
-- and Blizzard marks it "will be removed at the next expansion"; without it every key
-- would come up empty. The forwarders pass arguments and results straight through, so
-- calling C_ActionBar directly changes nothing else. The global stays as a fallback for
-- a client that lacks the namespaced function.
local HasAction = (C_ActionBar and C_ActionBar.HasAction) or HasAction
local GetActionTexture = (C_ActionBar and C_ActionBar.GetActionTexture) or GetActionTexture
local GetActionBarPage = (C_ActionBar and C_ActionBar.GetActionBarPage) or GetActionBarPage
local GetBonusBarOffset = (C_ActionBar and C_ActionBar.GetBonusBarOffset) or GetBonusBarOffset

do
    local compat_build = (addon.VERSION and addon.VERSION.build) or select(4, GetBuildInfo()) or 0

    function addon.compat.is_addon_loaded(addon_name)
        if C_AddOns and C_AddOns.IsAddOnLoaded then
            local _, loaded = C_AddOns.IsAddOnLoaded(addon_name)
            return loaded == true
        end
        -- C_AddOns.IsAddOnLoaded exists on all five clients; the bare global it replaced
        -- exists on none of them any more.
        return false
    end

    function addon.compat.has_event(event_name)
        if event_name == "BINDINGS_LOADED" then
            -- BINDINGS_LOADED exists in Anniversary (2.5.x), Forever (1.60.x) and Retail (10+/11+/12+)
            return (compat_build >= 20500 and compat_build < 30000)
                or (compat_build >= 16000 and compat_build < 17000)
                or compat_build >= 100000
        end
        return true
    end

    -- `unit` registers through RegisterUnitEvent, so a raid's worth of other units'
    -- UNIT_* events never reaches the handler.
    function addon.compat.register_event(frame, event_name, unit)
        if not frame or not event_name then
            return false
        end
        if addon.compat.has_event(event_name) then
            if unit then
                frame:RegisterUnitEvent(event_name, unit)
            else
                frame:RegisterEvent(event_name)
            end
            return true
        end
        return false
    end
end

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

function addon:AcquireKeyButton(device, index)
    local pools = self.key_button_pools
    if type(pools) ~= "table" then
        return nil
    end

    local pool = pools[device]
    if type(pool) ~= "table" then
        return nil
    end

    local button = pool[index]
    if button then
        return button
    end

    local create_method = self["create_" .. device .. "_buttons"]
    if type(create_method) ~= "function" then
        return nil
    end

    button = create_method(self, index)
    pool[index] = button

    if self:IsPerformanceDebugEnabled() then
        local stats = self.perf_stats
        if not stats then
            self:ResetPerformanceStats()
            stats = self.perf_stats
        end
        local created = stats.pool_created or {}
        local peak = stats.pool_peak or {}
        created[device] = (created[device] or 0) + 1
        local current_size = #pool
        if current_size > (peak[device] or 0) then
            peak[device] = current_size
        end
        stats.pool_created = created
        stats.pool_peak = peak
    end

    return button
end

function addon:ReleaseUnusedKeyButtons(device, active_count, active_collection)
    local pool = self.key_button_pools and self.key_button_pools[device]
    if type(pool) ~= "table" then
        return
    end

    active_count = active_count or 0

    for index = active_count + 1, #pool do
        local button = pool[index]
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
        end
    end

    if type(active_collection) == "table" then
        for index = 1, active_count do
            active_collection[index] = pool[index]
        end
        for index = active_count + 1, #active_collection do
            active_collection[index] = nil
        end
    end

    if self:IsPerformanceDebugEnabled() then
        local stats = self.perf_stats
        if not stats then
            self:ResetPerformanceStats()
            stats = self.perf_stats
        end
        local active = stats.pool_last_active or {}
        active[device] = active_count
        stats.pool_last_active = active
    end
end

-- Helper function to open settings panel (Midnight compatibility)
function addon:OpenSettings()
    -- Settings.OpenToCategory dispatches to the protected C_SettingsUtil.OpenSettingsPanel
    -- on Retail 12.x and MoP 5.5.4+, which is blocked during combat from insecure OnClick.
    -- (Anniversary and Classic Era still use the unprotected SettingsInbound path.)
    if InCombatLockdown() then
        print("KeyUI: Cannot open settings while in combat.")
        return
    end
    if self.settingsCategory and self.settingsCategory.GetID then
        Settings.OpenToCategory(self.settingsCategory:GetID())
    else
        print("KeyUI: Settings panel not available. Please reload the UI with /reload")
    end
end

-- Minimap button setup using LibDataBroker
local miniButton = LDB:NewDataObject("KeyUI", {
    type = "data source",
    text = "KeyUI",
    icon = "Interface\\AddOns\\KeyUI\\Media\\keyui_icon.blp",
    OnClick = function(self, btn)
        if btn == "LeftButton" then
            if addon.open == true then
                -- Close is safe in combat via SafeHideFrame (deferred).
                addon:hide_all_frames()
            elseif addon.suspension and InCombatLockdown() then
                -- Hidden for the fight: nothing can be shown or closed now, so the click
                -- decides whether KeyUI comes back afterwards.
                addon:SetSuspensionHeld(not addon.suspension.held)
            else
                -- Opening requires no combat lockdown: Show on frames with
                -- SecureActionButtonTemplate children is blocked during combat.
                -- The combat mode only governs what an open KeyUI does, not opening.
                if InCombatLockdown() then
                    print("KeyUI: Cannot open while in combat.")
                else
                    addon:load()
                end
            end
        elseif btn == "RightButton" then
            -- Open the Blizzard settings page (Midnight 12.0+ compatibility)
            addon:OpenSettings()
        end
    end,

    OnTooltipShow = function(tooltip)
        if not tooltip or not tooltip.AddLine then return end

        -- Add the title
        tooltip:AddLine("KeyUI")

        -- Add blank line for spacing
        tooltip:AddLine(" ")

        -- The current combat behaviour, always shown so it is readable without opening the
        -- Combat submenu or Options.
        local mode = addon:GetCombatMode()
        local mode_label = mode
        for _, option in ipairs(addon.COMBAT_MODE_OPTIONS) do
            if option[1] == mode then
                mode_label = option[2]
                break
            end
        end
        tooltip:AddLine("|cffffffffWhen combat starts:|r |cFF00FF00" .. mode_label .. "|r")

        -- Hidden for a fight right now: the live state a Left-Click toggles. Matches the
        -- OnClick gate (addon.suspension and InCombatLockdown), so the hint is always true.
        local suspended = addon.suspension and InCombatLockdown()
        if suspended then
            if addon.suspension.held then
                tooltip:AddLine("|cffffffffHidden for combat:|r |cFF00FF00will stay closed afterwards|r")
            else
                tooltip:AddLine("|cffffffffHidden for combat:|r |cFF00FF00will reopen afterwards|r")
            end
        end

        -- Add blank line for spacing
        tooltip:AddLine(" ")

        -- Add description lines with custom colors
        if suspended then
            if addon.suspension.held then
                tooltip:AddLine("|cffffffffLeft-Click|r |cFF00FF00to reopen after combat|r")
            else
                tooltip:AddLine("|cffffffffLeft-Click|r |cFF00FF00to keep it closed|r")
            end
        else
            tooltip:AddLine("|cffffffffLeft-Click|r |cFF00FF00to toggle addon|r")
        end
        tooltip:AddLine("|cffffffffRight-Click|r |cFF00FF00to open options|r")
    end,
})

local function get_perf_timestamp()
    if debugprofilestop then
        return debugprofilestop()
    end
    return nil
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

function addon:SyncMinimapButton()
    if not LibDBIcon then
        return
    end

    -- Shows or hides the button and puts it where minimapPos says.
    LibDBIcon:Refresh("KeyUI", keyui_settings.minimap)
end

local function hide_widget(widget)
    if widget and widget.Hide then
        widget:Hide()
    end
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

-- Handle addon load event and initialize
EventUtil.ContinueOnAddOnLoaded(..., function()
    -- Load additional saved settings and update the UI
    addon:InitializeSettings()

    -- Register the minimap button using LibDBIcon
    LibDBIcon:Register("KeyUI", miniButton, keyui_settings.minimap)

    -- Initialize Settings panel
    if addon.InitializeSettingsPanel then
        addon.InitializeSettingsPanel()
    end
end)

-- The single place that flips addon.open. Opening and closing also decide whether KeyUI
-- listens to its high-frequency events at all (addon:on_open_state_changed, next to the
-- event frame below), so every transition has to come through here.
function addon:set_open(state)
    state = state == true
    local changed = (self.open == true) ~= state
    self.open = state
    self:UpdatePerformanceOverlayVisibility()
    if changed and self.on_open_state_changed then
        self:on_open_state_changed(state)
    end
end

-- Main function to load the addon.
function addon:load()

    -- Hidden and due back (addon:Suspend): opening is bringing that back, as it was.
    if addon.suspension then
        if not InCombatLockdown() then
            addon:ResumeNow()
        end
        return
    end

    if keyui_settings.show_keyboard == false and keyui_settings.show_mouse == false and keyui_settings.show_controller == false then
        -- Create the selection frame if not already created.
        if not addon.selection_frame then
            addon.selection_frame = addon:create_selection_frame()
        else
            addon.selection_frame:Show()
        end
    else
        -- Opening frames with secure children is blocked during combat lockdown.
        if InCombatLockdown() then
            return
        end

        addon:set_open(true)
        addon:show_frames()

        if keyui_settings.show_keyboard == true then

            -- Generate keyboard layout directly if the dropdown has not been created yet
            local active_keyboard_board = next(keyui_settings.layout_current_keyboard)

            if not addon.keyboard_selector then
                addon:generate_keyboard_layout(active_keyboard_board)
            end
        end

        if keyui_settings.show_mouse == true then

            -- Generate mouse layout directly if the dropdown has not been created yet
            local active_mouse_board = next(keyui_settings.layout_current_mouse)

            if not addon.mouse_selector then
                addon:generate_mouse_layout(active_mouse_board)
            end
        end

        if keyui_settings.show_controller == true then

            -- Generate controller layout directly if the dropdown has not been created yet
            local active_controller_board = next(keyui_settings.layout_current_controller)

            if not addon.controller_selector then
                addon:generate_controller_layout(active_controller_board)
            end
        end

        -- Initialize the tooltip if not already created.
        addon.keyui_tooltip_frame = addon.keyui_tooltip_frame or addon:create_tooltip()

        addon:RefreshAfterOpen()

        -- Show tutorial if not completed
        if keyui_settings.tutorial_completed ~= true and addon.tutorial_frame1_created ~= true then
            addon:create_tutorial_frame1()
        end
    end
end

-- Brings the keys up to date once the frames are on screen: KeyUI heard no events while
-- it was closed or suspended. Shared by addon:load and addon:ResumeNow.
function addon:RefreshAfterOpen()
    -- Load spells and refresh the key bindings.
    addon:load_spellbook()
    addon:refresh_layouts()

    -- No key may take key input while KeyUI is open and locked; it would swallow it.
    addon:ReleaseKeyCapture()

    -- Enable keypress visualization if setting is on and not in combat
    if keyui_settings.show_keypress_highlight and not addon.in_combat then
        addon:enable_keypress_input()
    end
end

local function is_in_combat_lockdown()
    if InCombatLockdown then
        return InCombatLockdown()
    end
    return addon.in_combat == true
end

-- "Retail" in these names means the Mainline client family, Forever included.
function addon:IsRetailActionMutationBlocked()
    return addon.VERSION and addon.VERSION.isModern and is_in_combat_lockdown()
end

local function frame_shown(frame)
    return frame ~= nil and frame:IsShown()
end

-- Hides a frame immediately outside combat, or defers it until PLAYER_REGEN_ENABLED.
-- Parent frames of SecureActionButtonTemplate buttons cannot be hidden during combat.
function addon:SafeHideFrame(frame)
    if not frame then return end
    if InCombatLockdown() then
        if not addon.combat_hide_queue then
            addon.combat_hide_queue = {}
        end
        addon.combat_hide_queue[frame] = true
        if not addon.combat_hide_hint_shown then
            addon.combat_hide_hint_shown = true
            print("KeyUI: Close will apply after combat ends.")
        end
    else
        frame:Hide()
    end
end

-- Drags of a device frame, or of a key in edit mode, that are still going on. Both are
-- frames the client protects in combat: once lockdown has begun StopMovingOrSizing is
-- refused (ADDON_ACTION_BLOCKED when the button is released), so a drag that is still
-- going on when combat starts is ended from PLAYER_REGEN_DISABLED, while that is allowed.
local dragged_frames = {}

function addon:StartFrameDrag(frame)
    frame:StartMoving()
    dragged_frames[frame] = true
end

-- Ends the drag of `frame`, if it is still going on.
function addon:StopFrameDrag(frame)
    if dragged_frames[frame] then
        dragged_frames[frame] = nil
        frame:StopMovingOrSizing()
    end
end

function addon:StopAllFrameDrags()
    for frame in pairs(dragged_frames) do
        frame:StopMovingOrSizing()
    end
    wipe(dragged_frames)
    addon.is_moving = false
end

-- ============================================================================
-- Suspend and resume
-- ============================================================================
-- Suspended is a third state next to open and closed: KeyUI is off the screen and idle
-- like a closed one (addon.open is false, so "closed means idle" holds), but it remembers
-- what was up and comes back by itself after the fight. Combat mode "Hide, then reopen"
-- (issue #82) is its only user: addon:Suspend at combat start, addon:Resume at its end.
--
-- addon.suspension while suspended:
--   in_combat      the fight KeyUI was hidden for is still going on
--   devices        the device frames that were shown: { keyboard =, mouse =, controller = };
--                  nil to go by the settings, as opening does
--   controls       whether the Controls window was open
--   held           the player asked for KeyUI to stay away (minimap button during the
--                  fight, or combat mode switched to Close): no automatic return. The
--                  next time KeyUI is opened it still comes back as it was.
--   held_by_mode   the hold came from the mode switch; switching back takes it off
--   token          counts up whenever a return is scheduled or called off, so that a
--                  timer from before can tell it is stale
--
-- A layout edit that was going on is not part of the snapshot: the moved and removed
-- keys, the lock and edited flags and the name typed so far all stay in place while the
-- frames are hidden, because a suspend does not run the discard a close runs. On return
-- addon:ShowEditResumePrompt asks whether to go on with the edit or to discard it.
--
-- Nothing of this is saved: after /reload or a logout KeyUI is simply closed.

-- Seconds between the end of the fight and KeyUI coming back. A second pull
-- within that time calls the return off, so KeyUI does not flicker between fights.
local RESUME_DELAY = 1.5

-- The device ("keyboard", "mouse" or "controller") whose layout is being edited: unlocked
-- in edit mode, or edited and waiting for its name. Nil when no edit is going on.
function addon:GetEditedDevice()
    for _, device in ipairs({ "keyboard", "mouse", "controller" }) do
        if addon[device .. "_locked"] == false or addon["keys_" .. device .. "_edited"] == true then
            return device
        end
    end
    return nil
end

-- Takes an open KeyUI off the screen until addon:Resume is called. Returns false when
-- there is nothing to suspend, or when it is too late to hide anything (combat lockdown
-- has begun); the caller then closes as before.
function addon:Suspend()
    local suspension = addon.suspension
    if suspension then
        -- Hidden already and not back yet: this fight keeps it away as well.
        suspension.in_combat = true
        suspension.token = suspension.token + 1
        return true
    end
    if not addon.open or is_in_combat_lockdown() then
        return false
    end

    suspension = {
        in_combat = true,
        devices = {
            keyboard = frame_shown(addon.keyboard_frame),
            mouse = frame_shown(addon.mouse_image),
            controller = frame_shown(addon.controller_frame),
        },
        controls = frame_shown(addon.controls_frame),
        token = 0,
    }
    -- Set before anything is hidden: with it, the OnHide hooks of the device frames do
    -- not take the hide for a close (on_frame_hide), which would discard a layout edit.
    addon.suspension = suspension

    -- A layout on its way to a name counts as an edit even with no key touched yet (Edit
    -- Layout, Save, typing a name): otherwise nothing would bring the name dialog back.
    -- The same while KEYUI_LAYOUT_OVERWRITE asks about that name with the dialog hidden.
    local tab = addon.active_control_tab
    local naming = frame_shown(addon.name_input_dialog) or StaticPopup_Visible("KEYUI_LAYOUT_OVERWRITE")
    if naming and addon["keys_" .. tostring(tab) .. "_edited"] == false then
        addon["keys_" .. tab .. "_edited"] = true
    end

    -- PLAYER_REGEN_DISABLED has ended the drags and switched key input off on every key
    -- by now (StopAllFrameDrags, ReleaseKeyCapture).
    addon:HideEditResumePrompt()
    -- Each on its own: any of these may not have been built yet.
    hide_widget(addon.keyboard_frame)
    hide_widget(addon.mouse_frame)
    hide_widget(addon.mouse_image)
    hide_widget(addon.controller_frame)
    hide_widget(addon.controls_frame)
    hide_widget(addon.name_input_dialog)
    hide_widget(addon.edit_layout_dialog)
    hide_widget(addon.keyui_tooltip_frame)
    -- "Replace it?" was asked about a name dialog that is gone now. Hiding the popup runs
    -- neither of its buttons; the name dialog comes back with the edit.
    StaticPopup_Hide("KEYUI_LAYOUT_OVERWRITE")
    addon:disable_keypress_input()
    addon:set_open(false)
    return true
end

-- Brings a suspended KeyUI back as it was. Not in combat lockdown: the device frames
-- cannot be shown then, and addon:Resume gets there again when the fight is over.
function addon:ResumeNow()
    local suspension = addon.suspension
    if not suspension or is_in_combat_lockdown() then
        return false
    end
    addon.suspension = nil

    local devices = suspension.devices or {
        keyboard = keyui_settings.show_keyboard == true,
        mouse = keyui_settings.show_mouse == true,
        controller = keyui_settings.show_controller == true,
    }
    local edited = addon:GetEditedDevice()
    if edited then
        -- The edit is on screen with its device, whatever the settings say by now.
        devices[edited] = true
        -- Up before the keys are: from here on none of them takes key input, even if
        -- the pointer is on one when it appears.
        addon:ShowEditResumePrompt(devices)
    elseif not (devices.keyboard or devices.mouse or devices.controller) then
        -- Nothing to bring back; opening decides (the device selection).
        addon:load()
        return true
    end

    addon:set_open(true)
    addon:show_frames(devices)
    -- refresh_layouts leaves a device that is unlocked or edited as it is, so the keys of
    -- a layout edit are still where the player put them.
    addon:RefreshAfterOpen()

    if edited then
        return true
    end
    if suspension.controls and addon.controls_frame then
        addon:update_tab_textures()
        addon.controls_frame:Show()
        addon:show_controls_button_highlight()
    end
    return true
end

-- The automatic return, once the delay is over. Does nothing while the fight goes on,
-- while the player holds KeyUI back or during lockdown.
function addon:TryResume()
    local suspension = addon.suspension
    if not suspension or suspension.held or suspension.in_combat or is_in_combat_lockdown() then
        return
    end
    addon:ResumeNow()
end

-- The fight is over: KeyUI returns after RESUME_DELAY.
function addon:Resume()
    local suspension = addon.suspension
    if not suspension then
        return
    end
    suspension.in_combat = nil
    if suspension.held then
        return
    end
    suspension.token = suspension.token + 1
    local token = suspension.token
    C_Timer.After(RESUME_DELAY, function()
        if addon.suspension == suspension and suspension.token == token then
            addon:TryResume()
        end
    end)
end

-- The player's say while KeyUI is hidden for a fight: stay away afterwards (held), or
-- come back after all.
function addon:SetSuspensionHeld(held, by_mode)
    local suspension = addon.suspension
    if not suspension then
        return
    end
    held = held == true
    if (suspension.held == true) == held then
        return
    end
    suspension.held = held
    suspension.held_by_mode = held and by_mode == true or nil
    suspension.token = suspension.token + 1
    if held then
        print("KeyUI: Will stay closed after combat.")
    else
        print("KeyUI: Will reopen after combat.")
        -- The fight may be over already (held during the delay).
        addon:TryResume()
    end
end

-- A close while the question about an interrupted edit is unanswered is no answer: the
-- edit is kept the way a suspension keeps it, held, and the next time KeyUI is opened
-- the question is back. `devices` as in addon.suspension.
function addon:KeepInterruptedEdit()
    local devices = addon.edit_resume_devices
    addon:HideEditResumePrompt()
    addon.suspension = { devices = devices, held = true, token = 0 }
end

-- Discards the layout edit of whichever device has one, as closing KeyUI does.
function addon:DiscardLayoutEdits()
    if addon.keyboard_locked == false or addon.keys_keyboard_edited == true then
        addon:discard_keyboard_changes()
    end
    if addon.mouse_locked == false or addon.keys_mouse_edited == true then
        addon:discard_mouse_changes()
    end
    if addon.controller_locked == false or addon.keys_controller_edited == true then
        addon:discard_controller_changes()
    end
end

-- Ends a suspension without a return: KeyUI is closed. A layout edit that was waiting
-- is discarded, as a close does it.
function addon:DropSuspension()
    if not addon.suspension then
        return
    end
    addon.suspension = nil
    addon:DiscardLayoutEdits()
end

function addon:WarnRetailActionMutationBlockedOnce()
    if not (addon.VERSION and addon.VERSION.isModern) then
        return
    end
    if addon.retail_action_block_warned_this_combat then
        return
    end
    addon.retail_action_block_warned_this_combat = true
    print("KeyUI: Action changes are blocked during combat.")
end

-- True during combat lockdown, with one chat line per fight. For the controls that only
-- work out of combat on every client: moving, scaling or hiding KeyUI's frames (they
-- parent secure buttons) and SetBinding/SaveBindings (#nocombat). With combat mode "Stay
-- open" all of them stay reachable during a fight; letting the call through only
-- earns an ADDON_ACTION_BLOCKED.
function addon:IsBlockedByCombat()
    if not is_in_combat_lockdown() then
        return false
    end
    if not addon.combat_block_warned_this_combat then
        addon.combat_block_warned_this_combat = true
        print("KeyUI: This can't be changed during combat.")
    end
    return true
end

function addon:MarkDeferredUiUpdate(flag)
    if not flag then
        return
    end
    if not self.deferred_ui_updates then
        self.deferred_ui_updates = {}
    end
    self.deferred_ui_updates[flag] = true
end

function addon:FlushDeferredUiUpdates()
    if is_in_combat_lockdown() then
        return
    end

    local deferred = self.deferred_ui_updates
    if not deferred then
        return
    end

    local should_refresh_layouts = deferred.refresh_layouts == true
    local should_apply_click_through = deferred.apply_click_through == true
    local should_apply_key_style = deferred.key_style == true
    local should_apply_device_shown = deferred.device_shown == true

    deferred.refresh_layouts = false
    deferred.apply_click_through = false
    deferred.key_style = false
    deferred.device_shown = false

    -- First: a device that comes up here is drawn by its own refresh_layouts.
    if should_apply_device_shown then
        for _, device in ipairs({ "keyboard", "mouse", "controller" }) do
            self:ApplyDeviceShown(device)
        end
    end

    if should_apply_key_style then
        self:ApplyKeyStyleToAll()
    end

    if should_refresh_layouts then
        self:refresh_layouts()
    end

    if should_apply_click_through and not should_refresh_layouts then
        self:ApplyClickThrough()
    end
end

-- Triggers the functions to update the keyboard and mouse layouts on the current configuration.
function addon:refresh_layouts()
    local perf_start = get_perf_timestamp()
    local function finish()
        if perf_start then
            local perf_end = get_perf_timestamp()
            if perf_end then
                addon:RecordPerformanceSample("refresh_layouts", perf_end - perf_start)
            end
        end
    end

    -- stop if the addon is not open
    if addon.open == false then
        finish()
        return
    end

    -- stop if keyboard and mouse are not visible
    if addon.is_keyboard_visible == false and addon.is_mouse_visible == false and addon.is_controller_visible == false then
        finish()
        return
    end

    if is_in_combat_lockdown() then
        addon:MarkDeferredUiUpdate("refresh_layouts")
        finish()
        return
    end

    -- if the keyboard is locked and not edited we refresh the keyboard board holding the keys
    if addon.keyboard_locked ~= false and addon.keys_keyboard_edited ~= true then
        addon:generate_keyboard_key_frames()
    end

    -- if the mouse is locked and not edited we refresh the mouse board holding the keys
    if addon.mouse_locked ~= false and addon.keys_mouse_edited ~= true then
        addon:generate_mouse_key_frames()
    end

    -- if the controller is locked and not edited we refresh the controller board holding the keys
    if addon.controller_locked ~= false and addon.keys_controller_edited ~= true then
        addon:generate_controller_key_frames()
    end

    -- The generators no longer apply click-through each; once covers all three devices.
    addon:ApplyClickThrough()

    -- update the textures/texts of the keys bindings.
    addon:refresh_keys()

    -- Rebuild key lookup for keypress visualization
    addon:build_key_lookup()
    finish()
end

-- Update the visibility of keyboard and mouse based on settings, only if addon is open.
-- `devices` (optional): { keyboard =, mouse =, controller = } to show instead of the ones
-- the settings name -- a resume brings back the frames that were up, and a device closed
-- with its Close button was not.
function addon:show_frames(devices)
    if addon.open == false then
        return
    end
    -- Defensive: Show on frames with secure children is blocked during combat.
    if InCombatLockdown() then
        return
    end

    local keyboard_frame = addon:get_keyboard_frame()
    local mouse_image = addon:get_mouse_image()
    local mouse_frame = addon:get_mouse_frame()
    local controller_frame = addon:get_controller_frame()
    local controller_image = addon:get_controller_image()

    devices = devices or {
        keyboard = keyui_settings.show_keyboard == true,
        mouse = keyui_settings.show_mouse == true,
        controller = keyui_settings.show_controller == true,
    }

    if devices.keyboard then
        addon.is_keyboard_visible = true
        keyboard_frame:Show()
    end

    if devices.mouse then
        addon.is_mouse_visible = true
        mouse_image:Show()
        mouse_frame:Show()
    end

    if devices.controller then
        addon.is_controller_visible = true
        controller_frame:Show()
        if controller_image then
            controller_image:Show()
        end
    end

    -- Resume range polling; its OnUpdate hides itself again when KeyUI closes.
    if addon.range_poll_frame then
        addon.range_poll_frame:Show()
    end

    -- Apply visual and interaction settings
    addon:ApplyFrameBackgrounds()
    addon:ApplyFrameButtonsMode()
    addon:ApplyClickThrough()
end

-- The frame that stands for a device being on screen (frame_shown), by device.
local DEVICE_FRAME_FIELDS = {
    keyboard = "keyboard_frame",
    mouse = "mouse_image",
    controller = "controller_frame",
}

-- Options -> Show Keyboard / Mouse / Controller. The setting says which devices KeyUI
-- opens with; an open KeyUI follows it at once. Bound straight to the saved variable, the
-- checkboxes used to do nothing until KeyUI was closed and opened again.
function addon:SetDeviceShown(device, shown)
    if not DEVICE_FRAME_FIELDS[device] then
        return
    end
    keyui_settings["show_" .. device] = shown == true
    addon:ApplyDeviceShown(device)
end

-- Shows or hides the frame of one device of an open KeyUI as its show_* setting says.
-- Only the device asked about: another one closed with its Close tab stays closed.
function addon:ApplyDeviceShown(device)
    -- Closed, or hidden for a fight: the setting is read when KeyUI opens.
    if not addon.open then
        return
    end
    -- The device frames parent secure buttons.
    if is_in_combat_lockdown() then
        addon:MarkDeferredUiUpdate("device_shown")
        return
    end

    local frame_field = DEVICE_FRAME_FIELDS[device]
    local want = keyui_settings["show_" .. device] == true
    if want == frame_shown(addon[frame_field]) then
        return
    end

    if want then
        addon:show_frames({ [device] = true })
        -- As addon:load does: the layout by name while no layout menu has been built.
        if not addon[device .. "_selector"] then
            addon["generate_" .. device .. "_layout"](addon, (next(keyui_settings["layout_current_" .. device])))
        end
        addon:refresh_layouts()
        addon:ReleaseKeyCapture()
    else
        -- As the device's Close tab does.
        addon["discard_" .. device .. "_changes"](addon)
        if addon.controls_frame then
            addon.controls_frame:Hide()
        end
        addon:SafeHideFrame(addon[frame_field])
    end
end

-- Apply click-through state to visualization frames and their child key buttons
function addon:ApplyClickThrough()
    if is_in_combat_lockdown() then
        addon:MarkDeferredUiUpdate("apply_click_through")
        return
    end

    local clickThrough = keyui_settings.click_through and keyui_settings.position_locked
    local enableMouse = not clickThrough

    -- Apply to keyboard frame and its key buttons
    if addon.keyboard_frame then
        addon.keyboard_frame:EnableMouse(enableMouse)
    end
    for _, button in ipairs(addon.keys_keyboard) do
        button:EnableMouse(enableMouse)
    end

    -- Apply to mouse image (main container) and its key buttons
    if addon.mouse_image then
        addon.mouse_image:EnableMouse(enableMouse)
    end
    for _, button in ipairs(addon.keys_mouse) do
        button:EnableMouse(enableMouse)
    end

    -- Apply to controller frame and its key buttons
    if addon.controller_frame then
        addon.controller_frame:EnableMouse(enableMouse)
    end
    for _, button in ipairs(addon.keys_controller) do
        button:EnableMouse(enableMouse)
    end

    -- Note: controls_frame is NOT affected - users must be able to interact with it
end

-- How far a keyboard key's gap fill reaches past each edge. Keys in the built-in layouts
-- sit 2 px apart, so 3 px closes every straight gap and leaves a thin dark rim outside.
addon.GAP_FILL_PADDING = 3

-- Show a keyboard key's gap fill while the key is shown, "Fill Gaps" is on and the frame
-- background is off (with the background on there is nothing to fill).
function addon:UpdateGapFill(button)
    if not button or not button.gap_fill then return end
    button.gap_fill:SetShown(button:IsShown()
        and keyui_settings.fill_keyboard_gaps == true
        and not keyui_settings.show_keyboard_background)
end

-- Apply frame background/graphic settings to each visualization frame
function addon:ApplyFrameBackgrounds()
    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 2, right = 2, top = 2, bottom = 2 }
    }

    if addon.keyboard_frame then
        if keyui_settings.show_keyboard_background then
            addon.keyboard_frame:SetBackdrop(backdropInfo)
            addon.keyboard_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)
        else
            addon.keyboard_frame:SetBackdrop(nil)
        end
    end
    for _, button in ipairs(addon.keys_keyboard) do
        addon:UpdateGapFill(button)
    end

    if addon.mouse_image and addon.mouse_image.Texture then
        if keyui_settings.show_mouse_graphic then
            addon.mouse_image.Texture:Show()
        else
            addon.mouse_image.Texture:Hide()
        end
    end

    if addon.controller_frame then
        if keyui_settings.show_controller_background then
            addon.controller_frame:SetBackdrop(backdropInfo)
            addon.controller_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)
        else
            addon.controller_frame:SetBackdrop(nil)
        end
    end
end

-- Apply ESC close behavior to all named frames
function addon:ApplyEscClose()
    local function set_esc_close_enabled(frame, enabled)
        if not frame then return end
        local frame_name = frame:GetName()
        if not frame_name then return end

        for i = #UISpecialFrames, 1, -1 do
            if UISpecialFrames[i] == frame_name then
                table.remove(UISpecialFrames, i)
            end
        end

        if enabled then
            tinsert(UISpecialFrames, frame_name)
        end
    end

    -- Blizzard's ESC handler (CloseSpecialWindows) calls Hide() on every frame listed in
    -- UISpecialFrames. KeyUI's frames parent SecureActionButtonTemplate buttons, so that
    -- Hide() is blocked during combat and surfaces as ADDON_ACTION_BLOCKED. Withdraw them
    -- for the duration of the fight and let PLAYER_REGEN_ENABLED put them back; frames are
    -- only ever created out of combat, so nothing re-registers behind this.
    --
    -- addon.in_combat, not only InCombatLockdown(): this runs from PLAYER_REGEN_DISABLED,
    -- and lockdown only begins once that event has been handled (Clique and Bartender4
    -- still write secure attributes in their handlers for it). Asking InCombatLockdown()
    -- there got false, so the frames stayed listed for the whole fight.
    local enabled = keyui_settings.close_on_esc and not (addon.in_combat or is_in_combat_lockdown())
    set_esc_close_enabled(addon.keyboard_frame, enabled)
    set_esc_close_enabled(addon.controls_frame, enabled)
    set_esc_close_enabled(addon.mouse_image, enabled)
    set_esc_close_enabled(addon.mouse_frame, enabled)
    set_esc_close_enabled(addon.controller_frame, enabled)
    -- The controller artwork registers itself at creation; without this the ESC toggle
    -- left it listed, and ESC hid the controller picture with ESC-close turned off.
    set_esc_close_enabled(addon.controller_image, enabled)
end

-- The buttons on top of a device frame, by field name. Frames lack the ones they don't have.
local FRAME_BUTTON_NAMES = {
    "close_button", "controls_button", "options_button",
    "menu_button",
}

local function get_frame_buttons_mode()
    local mode = keyui_settings.frame_buttons
    if addon.FRAME_BUTTON_MODES[mode] then
        return mode
    end
    return "transparent"
end

local function set_frame_buttons_shown(frame, shown)
    for _, name in ipairs(FRAME_BUTTON_NAMES) do
        local btn = frame[name]
        if btn then
            btn:SetShown(shown)
        end
    end
end

-- Applies keyui_settings.frame_buttons to every device frame built so far:
-- "transparent" shows the buttons (faded while the pointer is away), "mouseover" hides
-- them until the pointer is over the frame, "hidden" never shows them. The buttons are
-- plain (not secure), so this is allowed in combat.
function addon:ApplyFrameButtonsMode()
    local show = get_frame_buttons_mode() == "transparent"
    for _, frame in ipairs({ addon.keyboard_frame, addon.mouse_image, addon.controller_frame }) do
        if frame then
            set_frame_buttons_shown(frame, show)
            if frame._fade_out then
                frame._fade_out()
            end
        end
    end
end

-- Setup frame-level button fade: all tab buttons nearly disappear when mouse is not over the frame.
-- In "mouseover" mode they are hidden instead, and in "hidden" mode they never show.
function addon:SetupButtonFade(frame)
    local FADE_ALPHA = 0.15
    local button_names = FRAME_BUTTON_NAMES

    frame._buttons_faded = true

    local function is_any_hovered()
        if frame:IsMouseOver() then return true end
        -- The arrow menu opens above the frame; keep its button while the menu is open.
        if frame._open_menu and frame._open_menu:IsShown() then return true end
        for _, name in ipairs(button_names) do
            local btn = frame[name]
            if btn and btn:IsVisible() and btn:IsMouseOver() then return true end
        end
        return false
    end

    local function get_resting_alpha(name)
        if name == "menu_button" then return 1 end
        if name == "close_button" and frame == addon.mouse_image then return 1 end
        if name == "controls_button" and addon.controls_frame and addon.controls_frame:IsVisible() then return 1 end
        return 0.5
    end

    local function fade_in()
        frame._buttons_faded = false
        if get_frame_buttons_mode() == "mouseover" then
            set_frame_buttons_shown(frame, true)
        end
        for _, name in ipairs(button_names) do
            local btn = frame[name]
            if btn then
                if btn:IsMouseOver() then
                    btn:SetAlpha(1)
                else
                    btn:SetAlpha(get_resting_alpha(name))
                end
            end
        end
    end

    local function fade_out()
        frame._buttons_faded = true
        for _, name in ipairs(button_names) do
            local btn = frame[name]
            if btn then
                btn:SetAlpha(FADE_ALPHA)
            end
        end
        if get_frame_buttons_mode() ~= "transparent" then
            set_frame_buttons_shown(frame, false)
        end
    end
    frame._fade_out = fade_out

    local function schedule_fade()
        C_Timer.After(0.1, function()
            if not is_any_hovered() then
                fade_out()
            end
        end)
    end

    -- Set initial faded state and reset on every show
    set_frame_buttons_shown(frame, get_frame_buttons_mode() == "transparent")
    fade_out()

    if frame:GetScript("OnShow") then
        frame:HookScript("OnShow", function()
            fade_out()
        end)
    else
        frame:SetScript("OnShow", function()
            fade_out()
        end)
    end

    -- Hook button OnEnter/OnLeave for immediate fade_in when hovering a tab button
    for _, name in ipairs(button_names) do
        local btn = frame[name]
        if btn then
            local function on_enter(self)
                if frame._buttons_faded then
                    fade_in()
                else
                    self:SetAlpha(1)
                end
            end
            local function on_leave(self)
                if not frame._buttons_faded then
                    self:SetAlpha(get_resting_alpha(name))
                end
                schedule_fade()
            end
            if btn:GetScript("OnEnter") then
                btn:HookScript("OnEnter", on_enter)
            else
                btn:SetScript("OnEnter", on_enter)
            end
            if btn:GetScript("OnLeave") then
                btn:HookScript("OnLeave", on_leave)
            else
                btn:SetScript("OnLeave", on_leave)
            end
        end
    end

    -- Use OnUpdate polling to detect frame hover (OnEnter/OnLeave on the frame
    -- is unreliable because child key buttons intercept mouse events)
    local elapsed_acc = 0
    local function on_update(self, elapsed)
        elapsed_acc = elapsed_acc + elapsed
        if elapsed_acc < 0.1 then return end
        elapsed_acc = 0

        local hovered = is_any_hovered()
        if hovered and frame._buttons_faded then
            fade_in()
        elseif not hovered and not frame._buttons_faded then
            fade_out()
        end
    end

    if frame:GetScript("OnUpdate") then
        frame:HookScript("OnUpdate", on_update)
    else
        frame:SetScript("OnUpdate", on_update)
    end
end

-- The frame_buttons modes in menu order: value, label, description.
addon.FRAME_BUTTON_MODE_OPTIONS = {
    { "transparent", "Transparent", "Faded while the pointer is away from the frame" },
    { "mouseover", "Mouseover only", "Hidden until the pointer is over the frame" },
    { "hidden", "Hidden", "Never shown; use /keyui, /keyui options and /keyui controls" },
}

-- Sets how the buttons on top of the device frames show (see addon.FRAME_BUTTON_MODES).
function addon:SetFrameButtonsMode(mode)
    if not addon.FRAME_BUTTON_MODES[mode] then return end
    local previous = keyui_settings.frame_buttons
    keyui_settings.frame_buttons = mode
    addon:ApplyFrameButtonsMode()
    if mode == "hidden" and previous ~= "hidden" then
        print("KeyUI: Frame buttons hidden. /keyui options shows them again, /keyui controls opens the Controls window.")
    end
end

-- The key styles in menu order: value, label, description (issue #77).
addon.KEY_STYLE_OPTIONS = {
    { "keycap", "Keycap", "Keys drawn as keycaps, with a raised edge below the icon" },
    { "flat", "Flat", "Flat keys; the icon fills the key" },
}

-- Sets the look of the keyboard keys (see addon.KEY_STYLES).
function addon:SetKeyStyle(style)
    if not addon.KEY_STYLES[style] then return end
    keyui_settings.key_style = style
    addon:ApplyKeyStyleToAll()
end

-- Restyles the keyboard keys built so far and redraws them, as the icon size follows the
-- style. The style swaps the backdrop of the secure keys, so during a fight this waits
-- for FlushDeferredUiUpdates.
function addon:ApplyKeyStyleToAll()
    if is_in_combat_lockdown() then
        addon:MarkDeferredUiUpdate("key_style")
        return
    end
    for _, button in ipairs(addon.keys_keyboard or {}) do
        addon:ApplyKeyStyle(button)
    end
    if addon.open then
        addon:refresh_keys()
    end
end

-- Sets the opacity of the keys on all three devices (0.2 to 1). SetAlpha is not a
-- protected call, so this applies at once, also in combat.
function addon:SetKeyOpacity(value)
    value = tonumber(value)
    if not value or value ~= value then return end
    keyui_settings.key_opacity = math.min(1, math.max(0.2, value))
    addon:ApplyKeyOpacity()
end

function addon:ApplyKeyOpacity()
    local alpha = keyui_settings.key_opacity or 1
    for _, keys in ipairs({ addon.keys_keyboard, addon.keys_mouse, addon.keys_controller }) do
        for _, button in ipairs(keys or {}) do
            button:SetAlpha(alpha)
        end
    end
end

-- The combat modes as { value, label, description }, in menu order. The Combat submenu of
-- the arrow menus and the Options dropdown are both built from this list.
addon.COMBAT_MODE_OPTIONS = {
    { "close", "Close", "KeyUI closes when combat starts" },
    { "hide", "Hide, then reopen", "KeyUI hides when combat starts and comes back as it was after the fight" },
    { "stay", "Stay open", "KeyUI stays open during combat" },
}

function addon:GetCombatMode()
    local mode = keyui_settings.combat_mode
    return addon.COMBAT_MODES[mode] and mode or "close"
end

-- The one place the combat mode is changed from: the Combat submenu and Options.
function addon:SetCombatMode(mode)
    if not addon.COMBAT_MODES[mode] then
        return
    end
    keyui_settings.combat_mode = mode
    -- Switched to Close while hidden for a fight (or not back yet after it): no return.
    -- Switched away from Close again: that hold is off, one from the minimap button
    -- stays. Nothing can be shown before the fight ends, so Stay open waits until then.
    local suspension = addon.suspension
    if suspension and mode == "close" then
        addon:SetSuspensionHeld(true, true)
    elseif suspension and suspension.held_by_mode then
        addon:SetSuspensionHeld(false)
    end
end

-- Builds the entries of a device frame's arrow-up menu: Background (plus Fill Gaps on the
-- keyboard), ESC, Combat, Lock, Ghost, the Key Style submenu (keyboard only) and the
-- Buttons submenu.
-- bg_setting: the keyui_settings key of this frame's background toggle.
-- bg_description: the Background tooltip line.
function addon:BuildFrameMenu(rootDescription, bg_setting, bg_description)
    local function add_tooltip(description, title, line)
        description:SetTooltip(function(tooltip)
            GameTooltip_SetTitle(tooltip, title)
            GameTooltip_AddNormalLine(tooltip, line)
        end)
    end

    add_tooltip(rootDescription:CreateCheckbox("Background",
        function() return keyui_settings[bg_setting] end,
        function()
            keyui_settings[bg_setting] = not keyui_settings[bg_setting]
            addon:ApplyFrameBackgrounds()
        end), "Background", bg_description)

    if bg_setting == "show_keyboard_background" then
        add_tooltip(rootDescription:CreateCheckbox("Fill Gaps",
            function() return keyui_settings.fill_keyboard_gaps end,
            function()
                keyui_settings.fill_keyboard_gaps = not keyui_settings.fill_keyboard_gaps
                addon:ApplyFrameBackgrounds()
            end), "Fill Gaps", "Without the background, fill the gaps between neighbouring keys")
    end

    add_tooltip(rootDescription:CreateCheckbox("ESC",
        function() return keyui_settings.close_on_esc end,
        function()
            keyui_settings.close_on_esc = not keyui_settings.close_on_esc
            addon:ApplyEscClose()
        end), "ESC", "Close windows with the ESC key")

    local combat = rootDescription:CreateButton("Combat")
    add_tooltip(combat, "Combat", "What KeyUI does when combat starts while it is open")
    for _, option in ipairs(addon.COMBAT_MODE_OPTIONS) do
        local value, label, description = option[1], option[2], option[3]
        add_tooltip(combat:CreateRadio(label,
            function() return addon:GetCombatMode() == value end,
            function() addon:SetCombatMode(value) end,
            value), label, description)
    end

    add_tooltip(rootDescription:CreateCheckbox("Lock",
        function() return keyui_settings.position_locked end,
        function()
            keyui_settings.position_locked = not keyui_settings.position_locked
            -- Disable ghost mode when unlocking
            if not keyui_settings.position_locked then
                keyui_settings.click_through = false
                addon:ApplyClickThrough()
            end
        end), "Lock", "Lock frame positions to prevent accidental movement")

    add_tooltip(rootDescription:CreateCheckbox("Ghost",
        function() return keyui_settings.click_through end,
        function()
            if not keyui_settings.position_locked then return end
            keyui_settings.click_through = not keyui_settings.click_through
            addon:ApplyClickThrough()
        end), "Ghost", "Make visualization frames click-through (requires Lock)")

    if bg_setting == "show_keyboard_background" then
        local styles = rootDescription:CreateButton("Key Style")
        add_tooltip(styles, "Key Style", "How the keyboard keys are drawn")
        for _, option in ipairs(addon.KEY_STYLE_OPTIONS) do
            local value, label, description = option[1], option[2], option[3]
            add_tooltip(styles:CreateRadio(label,
                function() return addon:GetKeyStyle() == value end,
                function() addon:SetKeyStyle(value) end,
                value), label, description)
        end
    end

    local buttons = rootDescription:CreateButton("Buttons")
    add_tooltip(buttons, "Buttons", "How the buttons on top of the KeyUI windows show")
    for _, option in ipairs(addon.FRAME_BUTTON_MODE_OPTIONS) do
        local value, label, description = option[1], option[2], option[3]
        add_tooltip(buttons:CreateRadio(label,
            function() return keyui_settings.frame_buttons == value end,
            function() addon:SetFrameButtonsMode(value) end,
            value), label, description)
    end
end

-- Opens a device frame's menu above `button` (CreateContextMenu anchors it to the cursor).
-- The open menu is remembered on the frame: in "mouseover" mode the frame's buttons stay
-- while it is open, though the pointer has left the frame for the menu.
function addon:OpenFrameMenu(button, frame, generator)
    local menu = MenuUtil.CreateContextMenu(button, generator)
    if menu then
        menu:ClearAllPoints()
        menu:SetPoint("BOTTOMRIGHT", button, "TOPRIGHT", 0, 0)
    end
    frame._open_menu = menu
end

-- Creates the arrow-up menu button (left of the Options tab) of the keyboard and
-- controller frames.
function addon:CreateToggleMenuButton(frame, bg_setting)
    frame._bg_setting = bg_setting

    local menu_button = addon:CreateArrowUpButton(frame)
    menu_button:SetPoint("BOTTOMRIGHT", frame.options_button, "BOTTOMLEFT", -3, -2)
    frame.menu_button = menu_button

    menu_button:SetScript("OnClick", function(self)
        addon:OpenFrameMenu(self, frame, function(_, rootDescription)
            addon:BuildFrameMenu(rootDescription, bg_setting, "Show or hide the background")
        end)
    end)
end

-- Hides all UI elements when the addon is closed
function addon:hide_all_frames()
    -- Closing a KeyUI that was hidden and due back: it stays away.
    addon:DropSuspension()
    -- Closed with the question about an interrupted edit unanswered. Settled here and
    -- not only in on_frame_hide: in combat the hides below are queued, and the question
    -- must not stay up over a KeyUI that counts as closed.
    if addon:IsEditResumePending() then
        addon:KeepInterruptedEdit()
    end

    -- The fields, not the get_* getters: those would build a device's frames only to hide
    -- them, e.g. on a profile import before KeyUI was ever opened. SafeHideFrame skips nil.
    addon:SafeHideFrame(addon.keyboard_frame)
    addon:SafeHideFrame(addon.mouse_frame)
    addon:SafeHideFrame(addon.mouse_image)
    addon:SafeHideFrame(addon.controller_frame)

    if addon.controls_frame then
        addon.controls_frame:Hide()
    end

    if addon.selection_frame then
        addon.selection_frame:Hide()
    end

    if addon.name_input_dialog then
        addon.name_input_dialog:Hide()
    end

    if addon.edit_layout_dialog then
        addon.edit_layout_dialog:Hide()
    end

    addon:disable_keypress_input()

    addon.is_keyboard_visible = false
    addon.is_mouse_visible = false
    addon.is_controller_visible = false
    addon:set_open(false)
end

-- A device is open while its frame is shown (frame_shown). Its show_* setting says
-- nothing about that: the Options checkboxes and the device selection write the setting
-- without hiding the frame. Going by the setting marked KeyUI closed with a device still
-- on screen -- no events, frozen keys, and combat start left it up, since only an open
-- KeyUI is closed.
local function on_frame_hide(self)
    -- Hidden to come back (addon:Suspend): not a close, and a layout edit is kept.
    if addon.suspension then
        return
    end
    if not frame_shown(addon.keyboard_frame) and not frame_shown(addon.mouse_image)
        and not frame_shown(addon.controller_frame) then
        addon:set_open(false)

        -- Closed with the question about an interrupted edit still unanswered (ESC is
        -- a reflex after a fight): that is no answer. The edit is kept as it is for a
        -- suspension, and the next time KeyUI is opened the question is back.
        if addon:IsEditResumePending() then
            addon:KeepInterruptedEdit()
            return
        end

        -- Discard the editor changes of every device when closing
        addon:DiscardLayoutEdits()
        -- The name dialog of a layout with no key touched yet: no edit to discard, and
        -- nothing else takes it off the screen.
        if addon.HideLayoutEditDialogs then
            addon:HideLayoutEditDialogs()
        end
    end
end

-- The device frames get their open/close bookkeeping hooked on, not set: SetScript would
-- drop the OnShow that SetupButtonFade installed while the frame was built (it resets
-- the tab buttons to their faded look whenever the frame appears).
--
-- OnHide also fires when only UIParent goes away (Alt+Z, cinematics). The frame is
-- still shown then and comes back with UIParent, so that is not a close: treating it as
-- one marked KeyUI closed while its keys reappeared, and a closed KeyUI listens to no
-- events -- the keys froze until it was toggled.
local function hidden_with_parent_only(frame)
    return frame:IsShown()
end

-- Function to get or create the keyboard frame
function addon:get_keyboard_frame()
    -- Check if the keyboard_frame already exists
    if not addon.keyboard_frame then
        -- Create the keyboard frame and assign it to the addon table
        addon.keyboard_frame = addon:create_keyboard_frame()

        addon.keyboard_frame:HookScript("OnHide", function(frame)
            if hidden_with_parent_only(frame) then return end
            addon:save_keyboard_position()
            addon.is_keyboard_visible = false
            on_frame_hide()
        end)

        addon.keyboard_frame:HookScript("OnShow", function()
            addon.is_keyboard_visible = true
        end)
    end
    return addon.keyboard_frame
end

-- Function to get or create the mouse image frame
function addon:get_mouse_image()
    -- Check if the mouse_image already exists
    if not addon.mouse_image then
        -- Create the mouse image and assign it to the addon table
        addon.mouse_image = addon:create_mouse_image()

        addon.mouse_image:HookScript("OnHide", function(frame)
            if hidden_with_parent_only(frame) then return end
            addon:save_mouse_position()
            addon.is_mouse_visible = false
            on_frame_hide()
        end)

        addon.mouse_image:HookScript("OnShow", function()
            addon.is_mouse_visible = true
        end)
    end
    return addon.mouse_image
end

-- Function to get or create the mouse frame
function addon:get_mouse_frame()
    if not addon.mouse_frame then
        addon.mouse_frame = addon:create_mouse_frame()
    end
    return addon.mouse_frame
end

-- Function to get or create the controller frame
function addon:get_controller_frame()
    -- Check if the controller_frame already exists
    if not addon.controller_frame then
        -- Create the controller frame and assign it to the addon table
        addon.controller_frame = addon:create_controller_frame()

        addon.controller_frame:HookScript("OnHide", function(frame)
            if hidden_with_parent_only(frame) then return end
            addon:save_controller_position()
            addon.is_controller_visible = false
            on_frame_hide()
        end)

        addon.controller_frame:HookScript("OnShow", function()
            addon.is_controller_visible = true
        end)
    end
    return addon.controller_frame
end

-- Function to get or create the controller image
function addon:get_controller_image()
    if not addon.controller_image then
        addon.controller_image = addon:create_controller_image()
    end
    return addon.controller_image
end

-- Function to get or create the keyboard control
function addon:get_controls_frame()
    -- Check if the controls frame already exists
    if not addon.controls_frame then
        -- If it doesn't exist, create the controls frame and assign it to the addon
        addon.controls_frame = addon:create_controls()
        -- Immediately show the newly created controls frame
        addon.controls_frame:Show()
    end
    -- Return the controls frame (either existing or newly created)
    return addon.controls_frame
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

-- For the files of Core/.
internal.HasAction = HasAction
internal.GetActionTexture = GetActionTexture
internal.GetActionBarPage = GetActionBarPage
internal.GetBonusBarOffset = GetBonusBarOffset
internal.get_perf_timestamp = get_perf_timestamp
internal.frame_shown = frame_shown
