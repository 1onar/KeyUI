local _, addon = ...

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
    -- Presence alone is not the deciding factor: all four clients document these,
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

-- Global keybind patterns cache (initialized on load)
local keybind_patterns = {}

-- binding_info_cache: action string -> what KeyUI does with it (matched pattern entry,
-- CLICK fallback, OPie, readable label); see binding_info further down. It depends on the
-- string alone, plus the pattern list and the labels other addons register, so it is
-- dropped on UPDATE_BINDINGS/BINDINGS_LOADED and whenever the pattern list changes.
--
-- Which action a key has is deliberately not cached: GetBindingAction is cheap, and a
-- key -> action cache depends on UPDATE_BINDINGS arriving for every change. One missed
-- event left a key showing the old binding until the next one (4.4.0-beta1).
local binding_info_cache = {}

local function invalidate_binding_caches()
    wipe(binding_info_cache)
end

-- Initialize keybind patterns with addon integrations
-- Addon integration patterns, registered dynamically when addons are loaded
local registered_addons = {}
addon.loaded_integrations = addon.loaded_integrations or {}

local addon_pattern_registry = {
    ElvUI = {
        { pattern = "^CLICK ElvUI_Bar(%d+)Button(%d+):LeftButton$", handler = "process_elvui", kind = "addon_slot", error_prefix = "KeyUI: ElvUI integration error:" },
        { pattern = "^ELVUIBAR(%d+)BUTTON(%d+)$", handler = "process_elvui", kind = "addon_slot", error_prefix = "KeyUI: ElvUI integration error:" },
    },
    Bartender4 = {
        { pattern = "^CLICK BT4StanceButton(%d+):LeftButton$", handler = "process_addon_stance", error_prefix = "KeyUI: Bartender4 stance integration error:" },
        { pattern = "^CLICK BT4Button(%d+):Keybind$", handler = "process_bartender", kind = "addon_slot", error_prefix = "KeyUI: Bartender4 integration error:" },
    },
    Dominos = {
        { pattern = "^CLICK DominosActionButton(%d+):HOTKEY$", handler = "process_dominos", kind = "addon_slot", error_prefix = "KeyUI: Dominos integration error:" },
        { pattern = "^CLICK DominosActionButton(%d+)Hotkey:HOTKEY$", handler = "process_dominos", kind = "addon_slot", error_prefix = "KeyUI: Dominos integration error:" },
    },
    OPie = {
        { pattern = "^CLICK ORL_RProxy.*$", handler = "process_opie", pass_binding = false, error_prefix = "KeyUI: OPie integration error:" },
    },
    BindPad = {
        { pattern = "^CLICK BindPadMacro:(.+)$", handler = "process_bindpad", error_prefix = "KeyUI: BindPad integration error:" },
        { pattern = "^CLICK BindPadKey:SPELL (.+)$", handler = "process_bindpad", error_prefix = "KeyUI: BindPad integration error:" },
        { pattern = "^CLICK BindPadKey:ITEM (.+)$", handler = "process_bindpad", error_prefix = "KeyUI: BindPad integration error:" },
        { pattern = "^CLICK BindPadKey:MACRO (.+)$", handler = "process_bindpad", error_prefix = "KeyUI: BindPad integration error:" },
    },
}

local function refresh_loaded_integrations()
    addon.loaded_integrations = addon.loaded_integrations or {}
    for addon_name in pairs(addon_pattern_registry) do
        addon.loaded_integrations[addon_name] = addon.compat.is_addon_loaded(addon_name)
    end
end

-- Registers patterns for a supported addon if it is loaded and not yet registered
local function register_addon_patterns(addon_name)
    if registered_addons[addon_name] then return end
    local specs = addon_pattern_registry[addon_name]
    if specs and addon.compat.is_addon_loaded(addon_name) then
        for _, spec in ipairs(specs) do
            keybind_patterns[#keybind_patterns + 1] = {
                pattern = spec.pattern,
                -- How resolve_action_slot finds this binding's action slot without
                -- drawing anything; nil when it has none.
                kind = spec.kind,
                handler = function(binding, button)
                    local method = addon[spec.handler]
                    if type(method) ~= "function" then
                        return
                    end

                    local success, err
                    if spec.pass_binding == false then
                        success, err = pcall(method, addon, button)
                    else
                        success, err = pcall(method, addon, binding, button)
                    end

                    if not success then
                        print(spec.error_prefix or "KeyUI: Integration error:", err)
                    end
                end,
            }
        end
        registered_addons[addon_name] = true
        addon.loaded_integrations[addon_name] = true
        -- Bindings remembered as unmatched may match the new patterns.
        wipe(binding_info_cache)
    end
end

-- An ordered list, not a pattern-keyed map: addon:set_key walks it and stops at the
-- first hit, and `pairs` over a hash table has no defined order, so which handler won
-- for a binding that matches more than one pattern could differ between sessions.
-- The order below is also the order of decreasing frequency, and addon integrations
-- append themselves after it.
local function initialize_keybind_patterns()
    keybind_patterns = {
        -- ACTIONBUTTON
        { pattern = "^ACTIONBUTTON(%d+)$", kind = "actionbutton", handler = function(binding, button)
            local slot = tonumber(binding:match("ACTIONBUTTON(%d+)"))
            return addon:process_actionbutton_slot(slot, button)
        end },

        -- MULTIACTIONBARBUTTON
        { pattern = "^MULTIACTIONBAR(%d+)BUTTON(%d+)$", kind = "multiactionbar", handler = function(binding, button)
            local bar, bar_button = binding:match("^MULTIACTIONBAR(%d+)BUTTON(%d+)$")
            if not bar or not bar_button then return end
            return addon:process_multiactionbar_slot(tonumber(bar), tonumber(bar_button), button)
        end },

        -- BONUSACTIONBUTTON
        { pattern = "^BONUSACTIONBUTTON(%d+)$", handler = function(binding, button)
            return addon:process_pet_action_slot(binding, button)
        end },

        -- SHAPESHIFTBUTTON
        { pattern = "^SHAPESHIFTBUTTON(%d+)$", handler = function(binding, button)
            local slot = tonumber(binding:match("SHAPESHIFTBUTTON(%d+)"))
            return addon:process_shapeshift_slot(slot, button)
        end },

        -- Spell
        { pattern = "^Spell (.+)$", handler = function(binding, button)
            local spell_name = binding:match("^Spell (.+)$")
            return addon:process_spell(spell_name, button)
        end },

        -- Macro
        { pattern = "^Macro (.+)$", handler = function(binding, button)
            local macro_name = binding:match("^Macro (.+)$")
            return addon:process_macro(macro_name, button)
        end },
    }

    -- Register patterns for any supported addons already loaded.
    -- The table above was just replaced, so anything an earlier ADDON_LOADED had
    -- appended is gone. Without clearing the bookkeeping too, register_addon_patterns
    -- would short-circuit and that addon's patterns would stay missing for the rest
    -- of the session -- which is what happened to every integration whose folder sorts
    -- after "KeyUI" and therefore loads after KeyUI's event frame exists.
    wipe(registered_addons)
    wipe(binding_info_cache)
    for addon_name in pairs(addon_pattern_registry) do
        register_addon_patterns(addon_name)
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

function addon:IsPerformanceDebugEnabled()
    return type(keyui_settings) == "table" and keyui_settings.performance_debug == true
end

function addon:DebugLog(prefix, message)
    if not self:IsPerformanceDebugEnabled() then
        return
    end
    if type(message) ~= "string" then
        message = tostring(message)
    end
    print(("KeyUI[%s]: %s"):format(prefix or "debug", message))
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

function addon:ResetPerformanceStats()
    self.perf_stats = {
        refresh_layouts_calls = 0,
        refresh_layouts_total_ms = 0,
        refresh_keys_calls = 0,
        refresh_keys_total_ms = 0,
        events = {},
        pool_created = {
            keyboard = 0,
            mouse = 0,
            controller = 0,
        },
        pool_peak = {
            keyboard = 0,
            mouse = 0,
            controller = 0,
        },
        pool_last_active = {
            keyboard = 0,
            mouse = 0,
            controller = 0,
        },
    }
end

function addon:RecordPerformanceSample(sample_key, elapsed_ms)
    if not self:IsPerformanceDebugEnabled() then
        return
    end
    if type(elapsed_ms) ~= "number" or elapsed_ms < 0 then
        return
    end

    local stats = self.perf_stats
    if not stats then
        self:ResetPerformanceStats()
        stats = self.perf_stats
    end

    if sample_key == "refresh_layouts" then
        stats.refresh_layouts_calls = stats.refresh_layouts_calls + 1
        stats.refresh_layouts_total_ms = stats.refresh_layouts_total_ms + elapsed_ms
    elseif sample_key == "refresh_keys" then
        stats.refresh_keys_calls = stats.refresh_keys_calls + 1
        stats.refresh_keys_total_ms = stats.refresh_keys_total_ms + elapsed_ms
    end
end

function addon:RecordPerformanceEvent(event_name)
    if not self:IsPerformanceDebugEnabled() then
        return
    end
    if type(event_name) ~= "string" then
        return
    end

    local stats = self.perf_stats
    if not stats then
        self:ResetPerformanceStats()
        stats = self.perf_stats
    end

    stats.events[event_name] = (stats.events[event_name] or 0) + 1
end

function addon:UpdatePerformanceOverlayText()
    local frame = self.performance_overlay
    if not frame or not frame.text then
        return
    end

    local stats = self.perf_stats or {}
    local layout_calls = stats.refresh_layouts_calls or 0
    local key_calls = stats.refresh_keys_calls or 0
    local layout_avg = layout_calls > 0 and ((stats.refresh_layouts_total_ms or 0) / layout_calls) or 0
    local key_avg = key_calls > 0 and ((stats.refresh_keys_total_ms or 0) / key_calls) or 0

    local top_event_name = "-"
    local top_event_count = 0
    for event_name, count in pairs(stats.events or {}) do
        if count > top_event_count then
            top_event_name = event_name
            top_event_count = count
        end
    end

    local pools = self.key_button_pools or {}
    local keyboard_pool_size = type(pools.keyboard) == "table" and #pools.keyboard or 0
    local mouse_pool_size = type(pools.mouse) == "table" and #pools.mouse or 0
    local controller_pool_size = type(pools.controller) == "table" and #pools.controller or 0

    local pool_created = stats.pool_created or {}
    local pool_peak = stats.pool_peak or {}
    local pool_last_active = stats.pool_last_active or {}

    frame.text:SetText((
        "KeyUI Performance\n" ..
        "refresh_layouts: %d (avg %.2f ms)\n" ..
        "refresh_keys: %d (avg %.2f ms)\n" ..
        "top event: %s (%d)\n" ..
        "pool size k/m/c: %d/%d/%d\n" ..
        "pool created k/m/c: %d/%d/%d\n" ..
        "pool active k/m/c: %d/%d/%d\n" ..
        "pool peak k/m/c: %d/%d/%d"
    ):format(
        layout_calls, layout_avg, key_calls, key_avg, top_event_name, top_event_count,
        keyboard_pool_size, mouse_pool_size, controller_pool_size,
        pool_created.keyboard or 0, pool_created.mouse or 0, pool_created.controller or 0,
        pool_last_active.keyboard or 0, pool_last_active.mouse or 0, pool_last_active.controller or 0,
        pool_peak.keyboard or 0, pool_peak.mouse or 0, pool_peak.controller or 0
    ))
end

function addon:EnsurePerformanceOverlay()
    if self.performance_overlay then
        return self.performance_overlay
    end

    local existing_frame = _G["KeyUIPerformanceOverlay"]
    if existing_frame then
        self.performance_overlay = existing_frame
        return existing_frame
    end

    local frame = CreateFrame("Frame", "KeyUIPerformanceOverlay", UIParent, "BackdropTemplate")
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -16)
    frame:SetSize(340, 145)
    frame:SetFrameStrata("TOOLTIP")
    frame:SetBackdrop({
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
        edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    frame:SetBackdropColor(0, 0, 0, 0.75)

    local text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -8)
    text:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 8)
    text:SetJustifyH("LEFT")
    text:SetJustifyV("TOP")

    frame.text = text
    frame:Hide()
    self.performance_overlay = frame

    return frame
end

function addon:UpdatePerformanceOverlayVisibility()
    local enabled = self:IsPerformanceDebugEnabled() and self.open

    if enabled then
        local frame = self:EnsurePerformanceOverlay()
        frame:Show()
        if not self.performance_overlay_ticker and C_Timer and C_Timer.NewTicker then
            self.performance_overlay_ticker = C_Timer.NewTicker(1, function()
                addon:UpdatePerformanceOverlayText()
            end)
        end
        self:UpdatePerformanceOverlayText()
    else
        if self.performance_overlay then
            self.performance_overlay:Hide()
        end
        if self.performance_overlay_ticker then
            self.performance_overlay_ticker:Cancel()
            self.performance_overlay_ticker = nil
        end
    end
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

function addon:load_spellbook()
    addon.spells = {}
    addon.spells_tab_order = {}  -- preserves API order: General → Class → Spec(s)

    -- Two skill lines can carry the same name. Merging them under one tab keeps both
    -- sets of spells, where keying a fresh table by name dropped the first silently
    -- while still listing the tab twice.
    local function open_spell_tab(name)
        local tab = addon.spells[name]
        if not tab then
            tab = {}
            addon.spells[name] = tab
            table.insert(addon.spells_tab_order, name)
        end
        return tab
    end

    if API_COMPAT.has_modern_spellbook then
        -- RETAIL: Modern C_SpellBook API
        for i = 1, C_SpellBook.GetNumSpellBookSkillLines() do
            local skillLineInfo = C_SpellBook.GetSpellBookSkillLineInfo(i)
            local name = skillLineInfo.name
            local offset, numSlots = skillLineInfo.itemIndexOffset, skillLineInfo.numSpellBookItems

            if name then
                local tab = open_spell_tab(name)
                for j = offset + 1, offset + numSlots do
                    local spellBookItemInfo = C_SpellBook.GetSpellBookItemInfo(j, Enum.SpellBookSpellBank.Player)
                    local spellName = spellBookItemInfo.name
                    local spellID = spellBookItemInfo.spellID
                    local isPassive = spellBookItemInfo.isPassive

                    if spellName and not isPassive then
                        table.insert(tab, { name = spellName, id = spellID, rank = spellBookItemInfo.subName, slot = j })
                    end
                end
            end
        end
    elseif API_COMPAT.has_legacy_spell_api then
        -- ANNIVERSARY/CLASSIC: Legacy global spell API
        local BOOKTYPE_SPELL = "spell"
        local numTabs = GetNumSpellTabs()

        for tabIndex = 1, numTabs do
            local name, _, offset, numSlots, _, offSpecID = GetSpellTabInfo(tabIndex)

            -- Anniversary: offSpecID is 0 for normal tabs, not nil
            if name and (not offSpecID or offSpecID == 0) then  -- Skip off-spec tabs
                local tab = open_spell_tab(name)

                for slotIndex = offset + 1, offset + numSlots do
                    local spellType, spellID = GetSpellBookItemInfo(slotIndex, BOOKTYPE_SPELL)

                    -- spellType: "SPELL", "PETACTION", "FUTURESPELL", "FLYOUT"
                    if spellType == "SPELL" or spellType == "FUTURESPELL" then
                        local spellName = GetSpellInfo(spellID)
                        local isPassive = IsPassiveSpell(slotIndex, BOOKTYPE_SPELL)

                        if spellName and not isPassive then
                            local _, subName = GetSpellBookItemName(slotIndex, BOOKTYPE_SPELL)
                            table.insert(tab, { name = spellName, id = spellID, rank = subName, slot = slotIndex })
                        end
                    end
                end
            end
        end
    else
        -- Fallback: No spell API available
        print("KeyUI: Warning - No compatible spell API found")
    end

    -- Forever and the Classic clients list every rank of a spell under the same name.
    -- Only such spells get their rank in the binding command, so Retail subtexts such
    -- as "Racial" never end up in one.
    for _, tab in pairs(addon.spells) do
        local count = {}
        for _, spell in ipairs(tab) do
            count[spell.name] = (count[spell.name] or 0) + 1
        end
        for _, spell in ipairs(tab) do
            spell.multi_rank = count[spell.name] > 1
        end
    end
end

-- The rank shown in the spellbook ("Rank 3"), or nil. The spellbook leaves subName
-- empty while the spell's data is still loading; by the time a menu opens it is there.
local function spell_rank(spell)
    local rank = spell.rank
    if (rank == nil or rank == "") and spell.id and C_Spell.GetSpellSubtext then
        rank = C_Spell.GetSpellSubtext(spell.id)
    end
    if rank ~= nil and rank ~= "" then
        return rank
    end
end

-- Puts the spell on the cursor from its spellbook slot, which carries the exact rank.
-- C_Spell.PickupSpell / PickupSpell by ID hand out the highest rank instead (issue #76).
-- The slot is checked first: a spell learned since the menu was built shifts the slots.
local function pickup_spellbook_entry(spell)
    local slot = spell.slot
    if slot then
        if API_COMPAT.has_modern_spellbook and C_SpellBook.PickupSpellBookItem then
            local info = C_SpellBook.GetSpellBookItemInfo(slot, Enum.SpellBookSpellBank.Player)
            if info and info.spellID == spell.id then
                C_SpellBook.PickupSpellBookItem(slot, Enum.SpellBookSpellBank.Player)
                return
            end
        elseif API_COMPAT.has_legacy_spell_api and PickupSpellBookItem then
            local _, slot_spell_id = GetSpellBookItemInfo(slot, "spell")
            if slot_spell_id == spell.id then
                PickupSpellBookItem(slot, "spell")
                return
            end
        end
    end
    if API_COMPAT.has_modern_spellbook then
        C_Spell.PickupSpell(spell.id)
    else
        PickupSpell(spell.id)  -- Legacy API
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
        addon:generate_keyboard_key_frames(keyui_settings.key_bind_settings_keyboard.currentboard)
    end

    -- if the mouse is locked and not edited we refresh the mouse board holding the keys
    if addon.mouse_locked ~= false and addon.keys_mouse_edited ~= true then
        addon:generate_mouse_key_frames(keyui_settings.key_bind_settings_mouse.currentboard)
    end

    -- if the controller is locked and not edited we refresh the controller board holding the keys
    if addon.controller_locked ~= false and addon.keys_controller_edited ~= true then
        addon:generate_controller_key_frames(keyui_settings.key_bind_settings_controller.currentboard)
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

-- Update the visual state of all toggle buttons across frames
function addon:UpdateAllToggleVisuals()
    local function update_visual(button, enabled, frame)
        if not button then return end
        if not button.LeftActive then return end
        if enabled then
            button.LeftActive:Show()
            button.MiddleActive:Show()
            button.RightActive:Show()
            button.Left:Hide()
            button.Middle:Hide()
            button.Right:Hide()
            button.LeftHighlight:Hide()
            button.MiddleHighlight:Hide()
            button.RightHighlight:Hide()
            -- Only change alpha if buttons are not in faded state
            if not (frame and frame._buttons_faded) then
                button:SetAlpha(1)
            end
        else
            button.LeftActive:Hide()
            button.MiddleActive:Hide()
            button.RightActive:Hide()
            button.Left:Show()
            button.Middle:Show()
            button.Right:Show()
            if not (frame and frame._buttons_faded) then
                button:SetAlpha(0.5)
            end
        end
    end

    local frames = { addon.keyboard_frame, addon.mouse_image, addon.controller_frame }
    for _, frame in ipairs(frames) do
        if frame then
            update_visual(frame.background_button, frame._bg_setting and keyui_settings[frame._bg_setting], frame)
            update_visual(frame.esc_button, keyui_settings.close_on_esc, frame)
            update_visual(frame.combat_button, addon:GetCombatMode() == "stay", frame)
            update_visual(frame.lock_button, keyui_settings.position_locked, frame)
            update_visual(frame.ghost_button, keyui_settings.click_through, frame)
        end
    end
end

-- The buttons on top of a device frame, by field name. Frames lack the ones they don't have.
local FRAME_BUTTON_NAMES = {
    "close_button", "controls_button", "options_button",
    "menu_button",
    "background_button", "esc_button", "combat_button",
    "lock_button", "ghost_button"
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
        if name == "background_button" and frame._bg_setting and keyui_settings[frame._bg_setting] then return 1 end
        if name == "esc_button" and keyui_settings.close_on_esc then return 1 end
        if name == "combat_button" and addon:GetCombatMode() == "stay" then return 1 end
        if name == "lock_button" and keyui_settings.position_locked then return 1 end
        if name == "ghost_button" and keyui_settings.click_through then return 1 end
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

-- Create all left-side toggle buttons on a visualization frame
-- use_bottom_tabs: if true, creates PanelTabButtonTemplate (bottom tabs) instead of PanelTopTabButtonTemplate (top tabs)
-- bg_setting: the keyui_settings key for this frame's background toggle (e.g. "show_keyboard_background")
function addon:CreateLockToggleButtons(frame, frame_level, custom_font, use_bottom_tabs, bg_setting)
    local USE_ATLAS = addon.VERSION.USE_ATLAS

    -- Store the bg_setting on the frame for use by SetupButtonFade/UpdateAllToggleVisuals
    frame._bg_setting = bg_setting

    local function toggle_textures(button, showInactive)
        if not button.LeftActive then return end
        if showInactive then
            button.LeftActive:Hide()
            button.MiddleActive:Hide()
            button.RightActive:Hide()
            button.Left:Show()
            button.Middle:Show()
            button.Right:Show()
        else
            button.LeftActive:Show()
            button.MiddleActive:Show()
            button.RightActive:Show()
            button.Left:Hide()
            button.Middle:Hide()
            button.Right:Hide()
            button.LeftHighlight:Hide()
            button.MiddleHighlight:Hide()
            button.RightHighlight:Hide()
        end
    end

    -- Text anchor depends on tab style
    local text_anchor = use_bottom_tabs and "CENTER" or "BOTTOM"
    local text_offset_y = use_bottom_tabs and 0 or 4

    -- Helper: create a single toggle button and set up common properties
    local function create_toggle_button(field_name, label, tooltip_title, tooltip_desc, is_active_fn, on_click_fn, prev_button)
        local button
        if use_bottom_tabs then
            if USE_ATLAS then
                button = CreateFrame("Button", nil, frame, "PanelTabButtonTemplate")
            else
                button = addon:CreateTabButton(frame)
            end
        else
            if USE_ATLAS then
                button = CreateFrame("Button", nil, frame, "PanelTopTabButtonTemplate")
            else
                button = addon:CreateTopTabButton(frame)
            end
        end

        -- Positioning: first button anchors to frame, subsequent chain from previous
        if prev_button then
            button:SetPoint("BOTTOMLEFT", prev_button, "BOTTOMRIGHT", 4, 0)
        elseif not use_bottom_tabs then
            button:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 8, 0)
        end

        button:SetFrameLevel(frame_level - 1)
        button:SetText(label)
        button:SetNormalFontObject(custom_font)
        button:SetHighlightFontObject(custom_font)
        button:SetDisabledFontObject(custom_font)

        local fontString = button:GetFontString()
        fontString:ClearAllPoints()
        fontString:SetPoint(text_anchor, button, text_anchor, 0, text_offset_y)
        fontString:SetTextColor(1, 1, 1)

        -- Initial inactive state
        toggle_textures(button, true)
        button:SetAlpha(0.5)

        button:SetScript("OnEnter", function(self)
            self:SetAlpha(1)
            toggle_textures(self, false)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip_SetTitle(GameTooltip, tooltip_title)
            GameTooltip_AddNormalLine(GameTooltip, tooltip_desc, true)
            GameTooltip:Show()
        end)

        button:SetScript("OnLeave", function(self)
            GameTooltip:Hide()
            if is_active_fn() then
                return
            end
            self:SetAlpha(0.5)
            toggle_textures(self, true)
        end)

        button:SetScript("OnClick", on_click_fn)

        frame[field_name] = button
        return button
    end

    -- 1. Background button (frame-specific setting)
    local bg_btn = create_toggle_button(
        "background_button", "Background",
        "Background", "Show or hide the frame background",
        function() return keyui_settings[bg_setting] end,
        function()
            keyui_settings[bg_setting] = not keyui_settings[bg_setting]
            addon:ApplyFrameBackgrounds()
            addon:UpdateAllToggleVisuals()
        end,
        nil -- first button, anchored to frame
    )

    -- 2. ESC button (global setting)
    local esc_btn = create_toggle_button(
        "esc_button", "ESC",
        "ESC", "Close windows with the ESC key",
        function() return keyui_settings.close_on_esc end,
        function()
            keyui_settings.close_on_esc = not keyui_settings.close_on_esc
            addon:ApplyEscClose()
            addon:UpdateAllToggleVisuals()
        end,
        bg_btn
    )

    -- 3. Combat button (global setting)
    local combat_btn = create_toggle_button(
        "combat_button", "Combat",
        "Combat", "Stay open during combat",
        function() return keyui_settings.stay_open_in_combat end,
        function()
            keyui_settings.stay_open_in_combat = not keyui_settings.stay_open_in_combat
            addon:UpdateAllToggleVisuals()
        end,
        esc_btn
    )

    -- 4. Lock button (global setting)
    local lock_btn = create_toggle_button(
        "lock_button", "Lock",
        "Lock", "Lock frame positions to prevent accidental movement",
        function() return keyui_settings.position_locked end,
        function()
            keyui_settings.position_locked = not keyui_settings.position_locked
            -- Disable ghost mode when unlocking
            if not keyui_settings.position_locked then
                keyui_settings.click_through = false
                addon:ApplyClickThrough()
            end
            addon:UpdateAllToggleVisuals()
        end,
        combat_btn
    )

    -- 5. Ghost button (global setting, requires Lock)
    create_toggle_button(
        "ghost_button", "Ghost",
        "Ghost", "Make visualization frames click-through (requires Lock)",
        function() return keyui_settings.click_through end,
        function()
            if not keyui_settings.position_locked then return end
            keyui_settings.click_through = not keyui_settings.click_through
            addon:ApplyClickThrough()
            addon:UpdateAllToggleVisuals()
        end,
        lock_btn
    )

    -- Set initial visuals
    addon:UpdateAllToggleVisuals()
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
    addon:UpdateAllToggleVisuals()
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
            addon:UpdateAllToggleVisuals()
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
            addon:UpdateAllToggleVisuals()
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
            addon:UpdateAllToggleVisuals()
        end), "Lock", "Lock frame positions to prevent accidental movement")

    add_tooltip(rootDescription:CreateCheckbox("Ghost",
        function() return keyui_settings.click_through end,
        function()
            if not keyui_settings.position_locked then return end
            keyui_settings.click_through = not keyui_settings.click_through
            addon:ApplyClickThrough()
            addon:UpdateAllToggleVisuals()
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

function addon:create_tooltip()
    -- Create the tooltip frame with the GlowBoxTemplate.
    local keyui_tooltip_frame = CreateFrame("Frame", nil, UIParent, "GlowBoxTemplate")
    addon.keyui_tooltip_frame = keyui_tooltip_frame -- Save the tooltip to the addon table for reuse.

    keyui_tooltip_frame:SetFrameStrata("TOOLTIP")
    keyui_tooltip_frame:SetHeight(50)

    -- Add a text to the tooltip.
    keyui_tooltip_frame.key = keyui_tooltip_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    keyui_tooltip_frame.key:SetPoint("CENTER", keyui_tooltip_frame, "CENTER", 0, 10)
    keyui_tooltip_frame.key:SetTextColor(1, 1, 1)
    keyui_tooltip_frame.key:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(keyui_tooltip_frame.key, 1.0)

    keyui_tooltip_frame.binding = keyui_tooltip_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    keyui_tooltip_frame.binding:SetPoint("CENTER", keyui_tooltip_frame, "CENTER", 0, -10)
    keyui_tooltip_frame.binding:SetTextColor(1, 1, 1)
    keyui_tooltip_frame.binding:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(keyui_tooltip_frame.binding, 1.0)

    -- Hide the GameTooltip when this custom tooltip hides.
    keyui_tooltip_frame:SetScript("OnHide", function() GameTooltip:Hide() end)

    return keyui_tooltip_frame
end

-- This function is called when the Mouse cursor hovers over a key binding button. It displays a tooltip description of the spell or ability.
function addon:button_mouse_over(button)
    if not addon.keyui_tooltip_frame then
        addon:create_tooltip()
    end
    if not addon.keyui_tooltip_frame then
        return
    end

    local raw_key = button.raw_key or ""
    local readable_key = (addon.short_keys and addon.short_keys[raw_key]) or _G["KEY_" .. raw_key] or raw_key
    local short_key = button.short_key:GetText()
    local readable_binding = button.readable_binding:GetText() or ""
    local short_modifier_string = (addon.current_modifier_string or "")

    -- Position the tooltip next to the hovered button
    addon.keyui_tooltip_frame:SetPoint("BOTTOMLEFT", button, "BOTTOMRIGHT", 6, 5)

    -- Adjust the tooltip size and text positions for gamepad buttons
    if addon.gamepad_buttons[raw_key] then
        addon.keyui_tooltip_frame:SetHeight(74) -- Increase height for gamepad buttons
        addon.keyui_tooltip_frame.key:SetScale(0.8)
        addon.keyui_tooltip_frame.key:SetPoint("CENTER", addon.keyui_tooltip_frame, "CENTER", 0, 14) -- Adjust key text position
        addon.keyui_tooltip_frame.binding:SetPoint("CENTER", addon.keyui_tooltip_frame, "CENTER", 0, -22) -- Adjust binding text position
    else
        addon.keyui_tooltip_frame:SetHeight(50) -- Default height for non-gamepad buttons
        addon.keyui_tooltip_frame.key:SetScale(1)
        addon.keyui_tooltip_frame.key:SetPoint("CENTER", addon.keyui_tooltip_frame, "CENTER", 0, 10) -- Default key text position
        addon.keyui_tooltip_frame.binding:SetPoint("CENTER", addon.keyui_tooltip_frame, "CENTER", 0, -10) -- Default binding text position
    end

    -- Display the key text with or without modifiers
    if short_key then
        if addon.no_modifier_keys[raw_key] then
            addon.keyui_tooltip_frame.key:SetText(short_key)
        else
            if keyui_settings.dynamic_modifier then
                addon.keyui_tooltip_frame.key:SetText(short_modifier_string .. (readable_key or short_key))
            else
                addon.keyui_tooltip_frame.key:SetText(short_modifier_string .. short_key)
            end
        end
    else
        addon.keyui_tooltip_frame.key:SetText("")
    end

    -- Display the readable binding text
    addon.keyui_tooltip_frame.binding:SetText(readable_binding or "")

    -- Adjust tooltip width based on the longer text dimension + 20
    local binding_width = addon.keyui_tooltip_frame.binding:GetText() and addon.keyui_tooltip_frame.binding:GetWidth() or 0
    local key_width = addon.keyui_tooltip_frame.key:GetText() and addon.keyui_tooltip_frame.key:GetWidth() or 0
    addon.keyui_tooltip_frame:SetWidth(math.max(binding_width, key_width) + 20)

    -- Show the tooltip
    addon.keyui_tooltip_frame:Show()

    -- Display the GameTooltip if the hovered button has an active slot
    if addon.current_hovered_button.active_slot then
        GameTooltip:SetOwner(addon.current_hovered_button, "ANCHOR_NONE")
        GameTooltip:SetPoint("TOPLEFT", button, "BOTTOMLEFT")
        GameTooltip:SetAction(addon.current_hovered_button.active_slot) -- Use SetAction for ActionButtons
        GameTooltip:Show()
    elseif addon.current_hovered_button.spellid then
        GameTooltip:SetOwner(addon.current_hovered_button, "ANCHOR_NONE")
        GameTooltip:SetPoint("TOPLEFT", button, "BOTTOMLEFT")
        GameTooltip:SetSpellByID(addon.current_hovered_button.spellid)
        GameTooltip:Show()
    elseif addon.current_hovered_button.pet_action_index then
        GameTooltip:SetOwner(addon.current_hovered_button, "ANCHOR_NONE")
        GameTooltip:SetPoint("TOPLEFT", button, "BOTTOMLEFT")
        GameTooltip:SetPetAction(addon.current_hovered_button.pet_action_index)
        GameTooltip:Show()
    else
        -- Hide the GameTooltip if no active slot is found
        GameTooltip:Hide()
    end
end

-- Lookup table for bindings with specific icons (defined once, reused per call)
local specific_bindings = {
    EXTRAACTIONBUTTON1 = 4200126,
    MOVEFORWARD = "Interface\\AddOns\\KeyUI\\Media\\Icons\\arrow_up",
    MOVEBACKWARD = "Interface\\AddOns\\KeyUI\\Media\\Icons\\arrow_down",
    STRAFELEFT = "Interface\\AddOns\\KeyUI\\Media\\Icons\\arrow_left",
    STRAFERIGHT = "Interface\\AddOns\\KeyUI\\Media\\Icons\\arrow_right",
    TURNLEFT = "Interface\\AddOns\\KeyUI\\Media\\Icons\\circle_left",
    TURNRIGHT = "Interface\\AddOns\\KeyUI\\Media\\Icons\\circle_right",
}

local function matches_opie_binding(binding)
    if type(binding) ~= "string" or binding == "" then
        return false
    end

    if binding:match("^CLICK ORL_RProxy") then
        return true
    end

    local binding_name = _G["BINDING_NAME_" .. binding]
    return type(binding_name) == "string" and binding_name:lower():find("opie", 1, true) ~= nil
end

-- What KeyUI does with one binding string, worked out once per string instead of once
-- per key on every refresh: the first matching keybind_patterns entry (addon:set_key
-- walks the list in order and stops at the first hit), otherwise whether it takes the
-- generic CLICK fallback or counts as an OPie ring. `label` is filled in lazily by
-- addon:create_action_labels. Slots are deliberately not part of this: Bartender,
-- Dominos and ElvUI page their buttons by changing attributes live, so a slot has to be
-- resolved again each time.
local function binding_info(binding)
    local info = binding_info_cache[binding]
    if info then
        return info
    end

    info = { entry = false }
    for i = 1, #keybind_patterns do
        local entry = keybind_patterns[i]
        if binding:find(entry.pattern) then
            info.entry = entry
            break
        end
    end

    if not info.entry then
        local click_frame_name, click_button = binding:match("^CLICK ([^:]+):(.+)$")
        info.click_fallback = click_frame_name ~= nil
            and (click_button == "HOTKEY" or click_button == "LeftButton")
        info.opie = matches_opie_binding(binding)
    end

    binding_info_cache[binding] = info
    return info
end

-- The icon size of a key. A flat keyboard key's icon fills the key, 1 px inside its edges
-- and square on wide keys; any other key uses the icon size of its layout.
local function key_icon_size(button)
    if button.key_style == "flat" then
        local side = math.min(button:GetWidth(), button:GetHeight()) - 2
        return side, side
    end
    local size = button.original_icon_size
    if size then
        return size.width, size.height
    end
    return 50, 50
end

-- The size of a key's red (unbound) or yellow (held modifier) highlight.
local function key_highlight_size(button)
    local inset = button.key_style == "flat" and 2 or 10
    return button:GetWidth() - inset, button:GetHeight() - inset
end

-- Highlights a modifier button when the corresponding key is held down
local function highlight_modifier_button(button)
    button.highlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Background\\yellow_bg")
    button.highlight:SetSize(key_highlight_size(button))
    button.highlight:Show()
end

-- Determines the texture displayed on the button based on the key binding.
function addon:set_key(button)

    -- Reset button state
    addon:reset_button_state(button)

    -- Style and opacity (issue #77). The style comes first: it decides the icon size.
    addon:ApplyKeyStyle(button)
    button:SetAlpha(keyui_settings.key_opacity or 1)

    -- Reset the icon to the size of the key's style and layout
    button.icon:SetSize(key_icon_size(button))

    -- Get the binding string
    local binding = addon:get_binding(button.raw_key)

    -- Store the interface command (Blizzard Interface Commands)
    button.binding = binding

    -- Process the binding through its pattern handler if the binding is not empty
    if binding ~= "" then
        local info = binding_info(binding)
        local matched = false
        if info.entry then
            info.entry.handler(binding, button)
            matched = true
        end

        if not matched then
            if info.click_fallback then
                local slot = addon:resolve_addon_slot(binding)
                if slot then
                    button.slot = slot

                    if HasAction(slot) then
                        local texture = GetActionTexture(slot)
                        if texture then
                            addon:SetButtonActionSlot(button, slot)
                            button.icon:SetTexture(texture)
                            button.icon:Show()
                        end
                    end

                    addon:update_assisted_combat_indicator(button, slot)
                    matched = true
                end
            end
        end

        if not matched and info.opie then
            addon:process_opie(button)
        end

        if specific_bindings[binding] then
            button.icon:SetTexture(specific_bindings[binding])
            if binding ~= "EXTRAACTIONBUTTON1" then
                button.icon:SetSize(30, 30)
            end
            button.icon:Show()
        end

        -- Handle interface action labels
        addon:create_action_labels(binding, button)
    else
        -- Nothing in WoW's binding table. Clique keeps its click-casts outside
        -- that table, so check there before treating the key as unbound -- from
        -- the player's point of view those keys are very much bound.
        local clique_shown = addon:apply_clique_binding(
            button, addon.current_modifier_string .. (button.raw_key or ""))

        -- Handle empty bindings if the option is enabled
        if not clique_shown and keyui_settings.show_empty_binds then
            addon:update_empty_binds(button)
        end

        -- Highlight the modifier button if it is pressed
        if keyui_settings.listen_to_modifier == true then
            if IsLeftAltKeyDown() and button.raw_key == "LALT" then
                highlight_modifier_button(button)
            end
            if IsRightAltKeyDown() and button.raw_key == "RALT" then
                highlight_modifier_button(button)
            end
            if IsLeftControlKeyDown() and button.raw_key == "LCTRL" then
                highlight_modifier_button(button)
            end
            if IsRightControlKeyDown() and button.raw_key == "RCTRL" then
                highlight_modifier_button(button)
            end
            if IsLeftShiftKeyDown() and button.raw_key == "LSHIFT" then
                highlight_modifier_button(button)
            end
            if IsRightShiftKeyDown() and button.raw_key == "RSHIFT" then
                highlight_modifier_button(button)
            end
        end
    end

    -- Update key text at the end
    addon:update_button_key_text(button)

    -- Update overlays after binding is resolved
    addon:UpdateButtonCooldown(button)
    addon:UpdateButtonUsable(button)
    addon:UpdateButtonCount(button)
    addon:UpdateButtonRange(button)
    addon:UpdateButtonOverlays(button)
end

-- Resets the button's state
function addon:reset_button_state(button)
    button.slot = nil
    addon:SetButtonActionSlot(button, nil)
    button.spellid = nil
    button.pet_action_index = nil
    button.binding = nil
    button.is_active = nil
    button.is_castable = nil
    -- Where addon:refresh_icons re-reads this key's icon from; set by the process_*
    -- handlers. Keys with an active_slot read it from the slot instead.
    button.icon_spell = nil
    button.icon_macro = nil
    button.icon_form = nil
    button._icon_tex = nil
    button.icon:SetTexture(nil)
    button.icon:Hide()
    button.icon:SetVertexColor(1, 1, 1)
    button.readable_binding:Hide()
    button.readable_binding:SetText("")
    button.highlight:Hide()
    if button.assisted_combat_clip then
        button.assisted_combat_clip:Hide()
    end
    if button.count_text then button.count_text:SetText("") end
    if button.short_key then addon.set_range_color(button, false) end
    addon:ClearButtonCooldown(button)
    if button.charge_cooldown then button.charge_cooldown:Hide() end
    if button.loc_cooldown    then button.loc_cooldown:Hide()    end
end

-- ============================================================================
-- Cooldown Overlay System
-- ============================================================================

-- Reads cooldown data for a button based on its resolved binding type.
-- Priority: active_slot > spellid > pet_action_index
-- Returns: start, duration, modRate  (nil, nil, nil if no cooldown source)
function addon:GetButtonCooldownData(button)
    if button.active_slot then
        local slot = button.active_slot
        local start, duration, modRate

        if API_COMPAT.has_modern_action_cooldown then
            local info = C_ActionBar.GetActionCooldown(slot)
            if info then
                start, duration, modRate = info.startTime, info.duration, info.modRate
            end
        else
            local _
            start, duration, _, modRate = GetActionCooldown(slot)
        end

        -- In Retail combat these may be "secret" values, which raise on comparison and are
        -- rejected by SetCooldown. Report "no data" so callers clear instead of erroring;
        -- such buttons are served by GetButtonCooldownDurationObject anyway.
        local ok, has_main = pcall(function()
            return start and start > 0 and duration and duration > 0
        end)
        if not ok then
            return nil, nil, nil
        end
        if has_main then
            return start, duration, modRate
        end

        -- No main cooldown – check charge recovery (covers charge-based spells).
        if API_COMPAT.has_modern_action_charges then
            local ci = C_ActionBar.GetActionCharges(slot)
            if ci and ci.maxCharges > 1 and ci.currentCharges < ci.maxCharges
                    and ci.cooldownStartTime and ci.cooldownStartTime > 0 then
                return ci.cooldownStartTime, ci.cooldownDuration, ci.chargeModRate or 1.0
            end
        else
            local charges, maxCharges, cs, cd, cr = GetActionCharges(slot)
            if maxCharges and maxCharges > 1 and charges and charges < maxCharges
                    and cs and cs > 0 then
                return cs, cd, cr or 1.0
            end
        end

        return start, duration, modRate  -- 0, 0, x → no cooldown
    end

    if button.spellid then
        if API_COMPAT.has_modern_spell_cooldown then
            local info = C_Spell.GetSpellCooldown(button.spellid)
            if info then
                return info.startTime, info.duration, info.modRate
            end
        else
            local start, duration = GetSpellCooldown(button.spellid)
            return start, duration, 1.0
        end
    end

    if button.pet_action_index then
        local start, duration = GetPetActionCooldown(button.pet_action_index)
        return start, duration, 1.0
    end

    return nil, nil, nil
end

-- Clears the cooldown overlay on a single button.
-- Creates and configures a cooldown overlay frame for a button icon.
-- CooldownFrameTemplate is required to initialize the C++ swipe renderer.
-- The swipe covers the icon, whatever size the key's style and layout give it.
function addon.CreateCooldownFrame(button)
    local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cd:ClearAllPoints() -- override template's setAllPoints="true"
    cd:SetFrameLevel(button:GetFrameLevel() + 1)
    cd:SetAllPoints(button.icon)
    cd:SetDrawBling(false)
    cd:SetDrawEdge(true)
    cd:SetDrawSwipe(true)
    cd:SetSwipeColor(0, 0, 0, 0.8)
    return cd
end

-- Creates a stack/charge count FontString anchored to the bottom-right of the icon.
function addon.CreateCountText(button)
    local ct = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
    ct:SetPoint("BOTTOMRIGHT", button.icon, "BOTTOMRIGHT", -2, 2)
    ct:SetText("")
    return ct
end

function addon:ClearButtonCooldown(button)
    if button.cooldown then
        button.cooldown:Clear()
    end
end

-- Reports whether a cooldown/charge/loss-of-control info table describes a running
-- cooldown. In 12.0 `isActive` stays readable to tainted code while the timings beside
-- it may be secret, so nothing else in the table is touched here.
function addon:CooldownInfoIsActive(info)
    if not info then return false end
    -- isActive carries NeverSecret = true in SpellSharedDocumentation.lua, so it is
    -- readable even while the timings beside it are not. No pcall needed, and this
    -- runs for every button on every refresh.
    return info.isActive == true
end

-- True while a loss-of-control effect should stand in for the normal cooldown.
-- shouldReplaceNormalCooldown is NeverSecret as well; Blizzard gates the normal and
-- charge swipes on it in Blizzard_ActionBar/ActionButton.lua:858-860, and without it
-- KeyUI draws the ordinary cooldown on top of the red loss-of-control swipe.
function addon:LossOfControlReplacesCooldown(slot)
    if not slot or not C_ActionBar or not C_ActionBar.GetActionLossOfControlCooldownInfo then
        return false
    end
    local info = C_ActionBar.GetActionLossOfControlCooldownInfo(slot)
    return (info and info.shouldReplaceNormalCooldown) == true
end

-- Returns the 12.0 duration object for a button's base cooldown plus whether this button
-- is served by duration objects at all. Callers must not fall back to the numeric path
-- when `handled` is true: on Retail the numbers behind it are secret during combat.
-- Priority mirrors GetButtonCooldownData, including its charge-recovery fallback.
function addon:GetButtonCooldownDurationObject(button)
    local slot = button.active_slot
    if slot and API_COMPAT.has_action_duration_objects and API_COMPAT.cooldowns_may_be_secret then
        -- A loss-of-control effect replaces the normal cooldown; UpdateButtonLoCCooldown
        -- draws it, so this must not draw over it.
        if addon:LossOfControlReplacesCooldown(slot) then
            return nil, true
        end
        if addon:CooldownInfoIsActive(C_ActionBar.GetActionCooldown(slot)) then
            return C_ActionBar.GetActionCooldownDuration(slot), true
        end
        -- No base cooldown – show charge recovery instead, as the numeric path does.
        if C_ActionBar.GetActionChargeDuration
            and addon:CooldownInfoIsActive(C_ActionBar.GetActionCharges(slot)) then
            return C_ActionBar.GetActionChargeDuration(slot), true
        end
        return nil, true
    end

    if button.spellid and API_COMPAT.has_spell_duration_objects and API_COMPAT.cooldowns_may_be_secret then
        if addon:CooldownInfoIsActive(C_Spell.GetSpellCooldown(button.spellid)) then
            return C_Spell.GetSpellCooldownDuration(button.spellid), true
        end
        return nil, true
    end

    return nil, false
end

-- Updates the cooldown overlay on a single button based on current game state.
function addon:UpdateButtonCooldown(button)
    local cd = button.cooldown
    if not cd then return end

    if not keyui_settings.show_actionbar_mode or not button.icon:IsShown() then
        cd:Clear()
        return
    end

    -- Retail 12.0: hand the widget an opaque duration object. Tainted code may not read
    -- the timings inside it, but passing it straight through is allowed – this is the
    -- only way to keep cooldowns updating during combat.
    if cd.SetCooldownFromDurationObject then
        local duration_object, handled = addon:GetButtonCooldownDurationObject(button)
        if handled then
            if duration_object then
                cd:SetCooldownFromDurationObject(duration_object)
            else
                cd:Clear()
            end
            return
        end
    end

    -- Numeric path: every client without secret cooldowns, and pet actions everywhere.
    local start, duration, modRate = addon:GetButtonCooldownData(button)
    -- Secret timings raise on comparison rather than returning false. Either way there is
    -- nothing safe to draw, and SetCooldown rejects them outright from tainted execution.
    local ok, has_cooldown = pcall(function()
        return start and start > 0 and duration and duration > 0
    end)
    if not (ok and has_cooldown) then
        cd:Clear()
        return
    end

    cd:SetCooldown(start, duration, modRate or 1.0)
end

-- Refreshes cooldown overlays on all visible buttons.
function addon:refresh_cooldowns()
    if not keyui_settings.show_actionbar_mode then
        addon:clear_all_cooldowns()
        return
    end
    for _, button in ipairs(addon.keys_keyboard) do
        addon:UpdateButtonCooldown(button)
    end
    for _, button in ipairs(addon.keys_mouse) do
        addon:UpdateButtonCooldown(button)
    end
    for _, button in ipairs(addon.keys_controller) do
        addon:UpdateButtonCooldown(button)
    end
end

-- Clears all cooldown overlays on all buttons.
function addon:clear_all_cooldowns()
    for _, button in ipairs(addon.keys_keyboard) do
        addon:ClearButtonCooldown(button)
    end
    for _, button in ipairs(addon.keys_mouse) do
        addon:ClearButtonCooldown(button)
    end
    for _, button in ipairs(addon.keys_controller) do
        addon:ClearButtonCooldown(button)
    end
end

-- ── Usable State ─────────────────────────────────────────────────────────────

function addon:GetButtonUsableColors(button)
    if not button.active_slot then return 1, 1, 1 end
    local isUsable, notEnoughMana
    if API_COMPAT.has_modern_action_usable then
        isUsable, notEnoughMana = C_ActionBar.IsUsableAction(button.active_slot)
    else
        isUsable, notEnoughMana = IsUsableAction(button.active_slot)
    end
    if isUsable then return 1.0, 1.0, 1.0
    elseif notEnoughMana then return 0.5, 0.5, 1.0
    else return 0.4, 0.4, 0.4 end
end

function addon:UpdateButtonUsable(button)
    if not button.icon:IsShown() or not keyui_settings.show_actionbar_mode then
        button.icon:SetVertexColor(1, 1, 1); return
    end
    button.icon:SetVertexColor(addon:GetButtonUsableColors(button))
end

function addon:refresh_usable()
    for _, b in ipairs(addon.keys_keyboard)    do addon:UpdateButtonUsable(b) end
    for _, b in ipairs(addon.keys_mouse)       do addon:UpdateButtonUsable(b) end
    for _, b in ipairs(addon.keys_controller)  do addon:UpdateButtonUsable(b) end
end

function addon:clear_all_usable()
    for _, b in ipairs(addon.keys_keyboard)    do b.icon:SetVertexColor(1, 1, 1) end
    for _, b in ipairs(addon.keys_mouse)       do b.icon:SetVertexColor(1, 1, 1) end
    for _, b in ipairs(addon.keys_controller)  do b.icon:SetVertexColor(1, 1, 1) end
end

-- ── Stack / Charge Counter ────────────────────────────────────────────────────

function addon:GetButtonCountText(button)
    if not button.active_slot then return "" end
    local slot = button.active_slot
    if API_COMPAT.has_modern_display_count then
        -- Never nil, and secret in combat on Retail and Forever (SecretWhenCooldownsRestricted):
        -- hand it to SetText untouched, as Blizzard's ActionButton UpdateCount does. An
        -- `or ""` here would test the secret string, which tainted code may not.
        return C_ActionBar.GetActionDisplayCount(slot)
    end
    -- Only for a client without GetActionDisplayCount (none of the five today).
    if IsConsumableAction(slot) or IsStackableAction(slot) then
        local count = GetActionCount(slot)
        if count > 9999 then return "*" end
        return count > 0 and tostring(count) or ""
    end
    local charges, maxCharges = GetActionCharges(slot)
    if maxCharges and maxCharges > 1 then return tostring(charges) end
    return ""
end

function addon:UpdateButtonCount(button)
    if not button.count_text then return end
    if not keyui_settings.show_actionbar_mode or not button.icon:IsShown() then
        button.count_text:SetText(""); return
    end
    button.count_text:SetText(addon:GetButtonCountText(button))
end

function addon:refresh_counts()
    for _, b in ipairs(addon.keys_keyboard)    do addon:UpdateButtonCount(b) end
    for _, b in ipairs(addon.keys_mouse)       do addon:UpdateButtonCount(b) end
    for _, b in ipairs(addon.keys_controller)  do addon:UpdateButtonCount(b) end
end

function addon:clear_all_counts()
    for _, b in ipairs(addon.keys_keyboard)    do if b.count_text then b.count_text:SetText("") end end
    for _, b in ipairs(addon.keys_mouse)       do if b.count_text then b.count_text:SetText("") end end
    for _, b in ipairs(addon.keys_controller)  do if b.count_text then b.count_text:SetText("") end end
end

-- ── Range Indicator ───────────────────────────────────────────────────────────

-- Range polling runs ten times a second over every button on every visible device,
-- so only touch the font string when the state actually flips.
local function set_range_color(button, out_of_range)
    if button._range_out == out_of_range then
        return
    end
    button._range_out = out_of_range
    if out_of_range then
        button.short_key:SetTextColor(1, 0.2, 0.2)
    else
        button.short_key:SetTextColor(1, 1, 1)
    end
end
addon.set_range_color = set_range_color

function addon:UpdateButtonRange(button)
    if not button.short_key then return end
    if not keyui_settings.show_actionbar_mode or not button.active_slot then
        set_range_color(button, false)
        return
    end

    local inRange
    if API_COMPAT.has_modern_action_in_range then
        inRange = C_ActionBar.IsActionInRange(button.active_slot)
    else
        inRange = IsActionInRange(button.active_slot)
    end

    -- nil = no target or slot transitioning → freeze current color, no update
    if inRange == nil then return end

    set_range_color(button, inRange == false)
end

function addon:refresh_range()
    for _, b in ipairs(addon.keys_keyboard)    do addon:UpdateButtonRange(b) end
    for _, b in ipairs(addon.keys_mouse)       do addon:UpdateButtonRange(b) end
    for _, b in ipairs(addon.keys_controller)  do addon:UpdateButtonRange(b) end
end

function addon:clear_all_range()
    for _, b in ipairs(addon.keys_keyboard)    do if b.short_key then addon.set_range_color(b, false) end end
    for _, b in ipairs(addon.keys_mouse)       do if b.short_key then addon.set_range_color(b, false) end end
    for _, b in ipairs(addon.keys_controller)  do if b.short_key then addon.set_range_color(b, false) end end
end

-- Shows the pushed texture on the mapped action bar button when hovering a KeyUI button
function addon:show_pushed_texture(active_slot)
    if not keyui_settings.show_pushed_texture then return end
    if not active_slot then return end

    local mapped_button = addon.button_texture_mapping[tostring(active_slot)]
    if mapped_button then
        local normal_texture = mapped_button:GetNormalTexture()
        if normal_texture and normal_texture:IsVisible() then
            local pushed_texture = mapped_button:GetPushedTexture()
            if pushed_texture then
                pushed_texture:Show()
                addon.current_pushed_button = pushed_texture
            end
        end
    end
end

-- Handles drag-drop actions on a KeyUI button (place or pickup action)
function addon:handle_action_drag(button)
    if addon:IsRetailActionMutationBlocked() then
        addon:WarnRetailActionMutationBlockedOnce()
        return
    end
    if InCombatLockdown() then return end

    local target_slot = button and tonumber(button.slot)
    if not target_slot or target_slot <= 0 then
        return
    end

    local cursor_kind, cursor_data = GetCursorInfo()
    local source_slot = nil
    if cursor_kind == "action" then
        source_slot = tonumber(cursor_data)
        if not source_slot or source_slot <= 0 then
            source_slot = nil
        end
    end

    local affected_slots = {
        [target_slot] = true,
    }
    if source_slot and source_slot ~= target_slot then
        affected_slots[source_slot] = true
    end

    if cursor_kind then
        if C_ActionBar and C_ActionBar.PutActionInSlot then
            C_ActionBar.PutActionInSlot(target_slot)
        else
            PlaceAction(target_slot)
        end
    else
        PickupAction(target_slot)
    end

    addon:sync_dragged_action_slots(button, affected_slots)
end

-- Binding action for a full key such as "ALT-CTRL-1", overrides included, "" if unbound.
-- A spell key routed through KeyUI's Mouseover Cast button (MouseoverCast.lua) reads as
-- the "Spell <name>" binding it stands for, so label, tooltip and report stay the same.
local function lookup_binding(key)
    local action = GetBindingAction(key, true) or ""
    local spell = action:match("^CLICK KeyUISpellCast:(.+)$")
    if spell then
        return "Spell " .. spell
    end
    return action
end

-- Retrieves the binding action
function addon:get_binding(raw_key)
    return lookup_binding(self.current_modifier_string .. (raw_key or ""))
end

-- Shows or hides the Assisted Combat (Single-Button Assistant) indicator on a KeyUI button
function addon:update_assisted_combat_indicator(button, slot)
    if not slot then return end

    -- Assisted Combat only exists in Retail & Anniversary
    if not C_ActionBar or not C_ActionBar.IsAssistedCombatAction then
        return
    end

    local isAssistedCombat = C_ActionBar.IsAssistedCombatAction(slot)

    if isAssistedCombat then
        if not button.assisted_combat_clip then
            -- Clip frame constrains the overlay to the icon area
            local clip = CreateFrame("Frame", nil, button)
            clip:SetClipsChildren(true)
            clip:SetSize(button.icon:GetWidth(), button.icon:GetHeight())
            clip:SetPoint("CENTER", button, "CENTER", 0, 4)
            button.assisted_combat_clip = clip

            local overlay = clip:CreateTexture(nil, "OVERLAY")
            addon:SetTexture(overlay, "UI-HUD-RotationHelper-Inactive",
                "Interface\\AddOns\\KeyUI\\Media\\Atlas\\CombatAssistantSingleButton",
                {0.905273, 0.967773, 0.0766602, 0.10791})
            overlay:SetSize(button:GetWidth() * 1.3, button:GetHeight() * 1.3)
            overlay:SetPoint("CENTER", clip, "CENTER")
            button.assisted_combat_overlay = overlay
        end
        button.assisted_combat_clip:Show()
    elseif button.assisted_combat_clip then
        button.assisted_combat_clip:Hide()
    end
end

-- Update the Assist-Overlay texture to Active (rotating) in combat, Inactive outside.
function addon:refresh_assist_overlays()
    if not C_ActionBar or not C_ActionBar.IsAssistedCombatAction then return end
    local inCombat = UnitAffectingCombat and UnitAffectingCombat("player")
    local atlasName = inCombat and "UI-HUD-RotationHelper-Active" or "UI-HUD-RotationHelper-Inactive"
    local uv = inCombat and {0.905273, 0.967773, 0.0444336, 0.0756836}
                         or {0.905273, 0.967773, 0.0766602, 0.10791}
    local file = "Interface\\AddOns\\KeyUI\\Media\\Atlas\\CombatAssistantSingleButton"
    local function update(list)
        for _, b in ipairs(list) do
            if b.assisted_combat_overlay and b.assisted_combat_clip and b.assisted_combat_clip:IsShown() then
                addon:SetTexture(b.assisted_combat_overlay, atlasName, file, uv)
            end
        end
    end
    update(addon.keys_keyboard)
    update(addon.keys_mouse)
    update(addon.keys_controller)
end

-- Get spell ID from action slot (version-compatible)
-- Retail & Anniversary have C_ActionBar.GetSpell, MoP Classic & Classic Era don't
local function GetSpellFromActionSlot(slot)
    if API_COMPAT.has_actionbar_getspell then
        return C_ActionBar.GetSpell(slot)
    else
        local actionType, actionID = GetActionInfo(slot)
        if actionType == "spell" then
            return actionID
        end
    end
    return nil
end

-- The action slot behind ACTIONBUTTON<button_index>. Shared by
-- addon:process_actionbutton_slot and addon:resolve_action_slot so the drawn key and its
-- secure attributes cannot disagree. `silent` keeps an unresolved Dominos frame out of
-- the /keyui diag counters, for lookups that only fill attributes.
local function actionbutton_slot(button_index, silent)
    local loaded_integrations = addon.loaded_integrations or {}

    -- Dominos can remap ACTIONBUTTON1-12 through secure frame state/paging.
    -- Prefer the live Dominos frame action slot when available.
    if loaded_integrations.Dominos and button_index >= 1 and button_index <= 12 then
        local dominos_frame_name = ("DominosActionButton%d"):format(button_index)
        if _G[dominos_frame_name] then
            local dominos_binding = ("CLICK %s:HOTKEY"):format(dominos_frame_name)
            local resolved_slot = addon:resolve_addon_slot(dominos_binding, silent)
            if resolved_slot then
                return resolved_slot
            end
        end
    end

    -- Adjust the slot based on bonus bar offset and action bar page
    return addon:get_action_button_slot(button_index)
end

-- Handles processing for ACTIONBUTTON
function addon:process_actionbutton_slot(slot, button)
    if not slot then return end

    local adjusted_slot = actionbutton_slot(slot)
    button.slot = adjusted_slot

    -- Always set type="action" so OnReceiveDrag fires for cursor-drops (even on empty slots)
    addon:SetButtonActionSlot(button, adjusted_slot)

    -- Check if the slot has an action assigned
    if HasAction(adjusted_slot) then
        local texture = GetActionTexture(adjusted_slot)
        if texture then
            button.icon:SetTexture(texture)
            button.icon:Show()

            -- Store the spell ID if the action contains a spell
            local spellID = GetSpellFromActionSlot(adjusted_slot)
            if spellID then
                button.spellid = spellID
            end
        end

        -- Show Assisted Combat indicator if this slot contains the rotation helper
        addon:update_assisted_combat_indicator(button, adjusted_slot)
    end
end

-- Number of buttons per action bar page (Blizzard standard)
local NUM_ACTIONBAR_BUTTONS = 12

-- Adjusts the slot for ACTIONBUTTON bindings based on the class, stance, or action bar page
function addon:get_action_button_slot(action_slot)
    -- Stance/form bonus bars (Rogue Stealth, Druid forms, etc.)
    if addon.bonusbar_offset ~= 0 and addon.current_actionbar_page == 1 then
        if addon.bonusbar_offset >= 1 and addon.bonusbar_offset <= 4 then
            return action_slot + (addon.bonusbar_offset + 5) * NUM_ACTIONBAR_BUTTONS
        end
    end

    -- Special bonus bar (e.g. Dragonriding)
    if addon.bonusbar_offset == 5 and addon.current_actionbar_page == 1 then
        return action_slot + 10 * NUM_ACTIONBAR_BUTTONS
    end

    -- Standard action bar pages 2-6
    if addon.current_actionbar_page >= 2 and addon.current_actionbar_page <= 6 then
        return action_slot + (addon.current_actionbar_page - 1) * NUM_ACTIONBAR_BUTTONS
    end

    return action_slot -- Default page 1, slots 1-12
end

-- Slot offsets for each multi-action bar index (Blizzard's bar-to-slot mapping)
local multiactionbar_offsets = {
    [0] = 0,     -- Main action bar
    [1] = 60,    -- Bottom left action bar
    [2] = 48,    -- Bottom right action bar
    [3] = 24,    -- Right action bar
    [4] = 36,    -- Right action bar 2
    [5] = 144,   -- Action bar 5
    [6] = 156,   -- Action bar 6
    [7] = 168,   -- Action bar 7
}

local function multiactionbar_slot(bar, bar_button)
    local offset = bar and bar_button and multiactionbar_offsets[bar]
    if not offset then return nil end
    return offset + bar_button
end

-- Handles processing for MULTIACTIONBAR
function addon:process_multiactionbar_slot(bar, bar_button, button)
    local slot = multiactionbar_slot(bar, bar_button)
    if not slot then return end

    button.slot = slot

    -- Check if the slot has an action assigned
    if slot and HasAction(slot) then
        addon:SetButtonActionSlot(button, slot)
        button.icon:SetTexture(GetActionTexture(slot))
        button.icon:Show()

        -- Store the spell ID if the action contains a spell
        local spellID = GetSpellFromActionSlot(slot)
        if spellID then
            button.spellid = spellID
        end

        -- Show Assisted Combat indicator if this slot contains the rotation helper
        addon:update_assisted_combat_indicator(button, slot)
    end
end

-- Handles processing for BONUSACTIONBUTTON
function addon:process_pet_action_slot(binding, button)
    if not PetHasActionBar() then
        button.icon:Hide()
        button.slot = nil
        button.spellid = nil
        button.pet_action_index = nil -- Clear pet action index when no pet action bar
        return
    end

    -- Match the button index from the binding
    local pet_action_index = tonumber(binding:match("^BONUSACTIONBUTTON(%d+)$"))
    if not pet_action_index then return end

    -- Get pet action information
    local _, pet_texture, is_token, _, _, _, spell_id =
        GetPetActionInfo(pet_action_index)

    -- Handle the texture if it's a token
    if is_token then
        pet_texture = _G[pet_texture] or ("Interface\\Icons\\" .. pet_texture) -- Fallback to WoW's icon folder
    end

    if pet_texture then
        button.icon:SetTexture(pet_texture)
        button.icon:Show()

        if spell_id then
            -- Pet spell
            button.slot = nil -- No slot for pet spells
            button.spellid = spell_id
            button.pet_action_index = nil -- Not a pet mode
        else
            -- Pet mode (e.g., Stay, Follow, Move To)
            button.slot = nil
            button.spellid = nil
            button.pet_action_index = pet_action_index -- Set pet action index
        end
    end
end

-- Handles processing for SHAPESHIFTBUTTON bindings
function addon:process_shapeshift_slot(slot, button)
    if not slot then return end

    -- Retrieve information about the shapeshift form
    local icon, is_active, is_castable, spellID = GetShapeshiftFormInfo(slot)

    if icon then
        button.icon:SetTexture(icon)         -- Set the icon texture
        button.icon:Show()                   -- Show the icon
        button.icon_form = slot              -- refresh_icons re-reads the form icon
        button.slot = nil
        addon:SetButtonActionSlot(button, nil)
        button.pet_action_index = nil
        button.spellid = spellID             -- Store the spell ID
        button.is_active = is_active         -- Track whether the form is active
        button.is_castable = is_castable     -- Track whether the form is castable
    end
end

-- Handles processing for addon stance bindings that mirror SHAPESHIFTBUTTON actions
function addon:process_addon_stance(binding, button)
    if type(binding) ~= "string" then
        return
    end

    local stance_index = binding:match("^CLICK BT4StanceButton(%d+):LeftButton$")
    stance_index = tonumber(stance_index)
    if not stance_index then
        return
    end

    local icon, is_active, is_castable, spellID = GetShapeshiftFormInfo(stance_index)
    if icon then
        button.icon:SetTexture(icon)
        button.icon:Show()
        button.icon_form = stance_index
        button.slot = nil
        addon:SetButtonActionSlot(button, nil)
        button.pet_action_index = nil
        button.spellid = spellID
        button.is_active = is_active
        button.is_castable = is_castable
    end
end

-- Handles processing for Spell bindings
function addon:process_spell(spell_name, button)
    if not spell_name then return end

    -- Retrieve and store the spell ID for cooldown tracking
    local spellID = C_Spell.GetSpellIDForSpellIdentifier(spell_name)
    if spellID then
        button.spellid = spellID
    end

    -- Retrieve the spell's icon
    local spell_icon = C_Spell.GetSpellTexture(spell_name)

    -- Remembered even without an icon: refresh_icons follows overrides with it and
    -- shows the icon once the texture arrives.
    button.icon_spell = spell_name

    if spell_icon then
        button.icon:SetTexture(spell_icon)  -- Set the icon texture
        button.icon:Show()                  -- Show the icon
    end
end

-- Handles processing for Macro bindings
function addon:process_macro(macro_name, button)
    if not macro_name then return end

    -- Retrieve the macro's info
    local _, icon = GetMacroInfo(macro_name)

    -- Remembered even without an icon; see process_spell.
    button.icon_macro = macro_name

    if icon then
        button.icon:SetTexture(icon)  -- Set the icon texture
        button.icon:Show()            -- Show the icon
    end
end

local function parse_click_binding(binding)
    if type(binding) ~= "string" then
        return nil, nil
    end

    local frame_name, click_button = binding:match("^CLICK ([^:]+):(.+)$")
    return frame_name, click_button
end

local function normalize_action_slot(value)
    local slot = tonumber(value)
    if slot and slot > 0 then
        return slot
    end
    return nil
end

function addon:refresh_keys_for_slots(slot_changes)
    if type(slot_changes) ~= "table" then
        return false
    end

    local normalized_slots = {}
    for slot in pairs(slot_changes) do
        local normalized = normalize_action_slot(slot)
        if normalized then
            normalized_slots[normalized] = true
        end
    end

    if not next(normalized_slots) then
        return false
    end

    local refreshed = false
    local function refresh_collection(collection)
        if type(collection) ~= "table" then
            return
        end

        for i = 1, #collection do
            local button = collection[i]
            if button then
                local slot = normalize_action_slot(button.active_slot) or normalize_action_slot(button.slot)
                if slot and normalized_slots[slot] then
                    addon:set_key(button)
                    refreshed = true
                end
            end
        end
    end

    if addon.is_keyboard_visible ~= false then
        refresh_collection(addon.keys_keyboard)
    end
    if addon.is_mouse_visible ~= false then
        refresh_collection(addon.keys_mouse)
    end
    if addon.is_controller_visible ~= false then
        refresh_collection(addon.keys_controller)
    end

    return refreshed
end

local function collect_click_binding_frames(binding)
    local frame_name = parse_click_binding(binding)
    if not frame_name then
        return nil
    end

    local frames = {}
    local seen = {}

    local function add_frame(frame)
        if frame and not seen[frame] then
            seen[frame] = true
            table.insert(frames, frame)
        end
    end

    local frame = _G[frame_name]
    add_frame(frame)

    if frame and frame.GetParent then
        add_frame(frame:GetParent())
    end

    local base_frame_name = frame_name:match("^(.-)Hotkey$")
    if base_frame_name and base_frame_name ~= "" then
        local base_frame = _G[base_frame_name]
        add_frame(base_frame)

        if base_frame and base_frame.GetParent then
            add_frame(base_frame:GetParent())
        end
    end

    return frames
end

local function sorted_slot_list(slot_set)
    local slots = {}

    if type(slot_set) ~= "table" then
        return slots
    end

    for slot in pairs(slot_set) do
        local normalized = normalize_action_slot(slot)
        if normalized then
            table.insert(slots, normalized)
        end
    end

    table.sort(slots)
    return slots
end

local function try_frame_refresh(frame, method_name)
    if not frame then
        return
    end

    local method = frame[method_name]
    if type(method) == "function" then
        pcall(method, frame)
    end
end

local function get_action_slot_from_frame(frame)
    local current = frame
    local depth = 0

    while current and depth < 8 do
        if current.GetAttribute then
            local action = current:GetAttribute("action")
            local slot = normalize_action_slot(action)
            if slot then
                return slot
            end
        end

        local frame_action_slot = normalize_action_slot(current.action)
        if frame_action_slot then
            return frame_action_slot
        end

        if current._state_type == "action" then
            local state_action_slot = normalize_action_slot(current._state_action)
            if state_action_slot then
                return state_action_slot
            end
        end

        if not current.GetParent then
            break
        end

        local parent = current:GetParent()
        if not parent or parent == current then
            break
        end

        current = parent
        depth = depth + 1
    end

    return nil
end

function addon:refresh_binding_frames_for_slot(binding, slot)
    local normalized_slot = normalize_action_slot(slot)
    if not normalized_slot then
        return
    end

    local frames = collect_click_binding_frames(binding)
    if not frames then
        return
    end

    for _, frame in ipairs(frames) do
        local frame_slot = get_action_slot_from_frame(frame)
        if frame_slot == normalized_slot then
            try_frame_refresh(frame, "UpdateIcon")
            try_frame_refresh(frame, "UpdateShown")
        end
    end
end

function addon:refresh_dominos_slot(slot)
    local normalized_slot = normalize_action_slot(slot)
    if not normalized_slot then
        return
    end

    local dominos = _G.Dominos
    local action_buttons = dominos and dominos.ActionButtons
    if not action_buttons or type(action_buttons.ForActionSlot) ~= "function" then
        return
    end

    pcall(action_buttons.ForActionSlot, action_buttons, normalized_slot, "UpdateShown")
    pcall(action_buttons.ForActionSlot, action_buttons, normalized_slot, "UpdateIcon")
end

function addon:sync_dragged_action_slots(button, slot_set)
    local binding = button and button.binding

    for _, slot in ipairs(sorted_slot_list(slot_set)) do
        if binding and binding ~= "" then
            addon:refresh_binding_frames_for_slot(binding, slot)
        end
        addon:refresh_dominos_slot(slot)
    end
    -- Drag completion may equip/unequip items → refresh green equipped border
    -- and restore secure type attribute. Defer one frame for WoW to update slot data.
    C_Timer.After(0, function()
        addon:refresh_equipped()
        if button then
            -- Forget what was written so the sync rewrites this key in full.
            button._secure_attrs = nil
            addon:MarkSecureAttributesDirty()
        end
    end)
end

-- Last-resort CLICK fallback when no live frame attributes are available.
--
-- These frame names belong to Dominos, not to Blizzard -- Blizzard's own buttons are
-- MultiBarRightButton1 etc., without the "Action" (Blizzard_ActionBar/ActionButtonUtil.lua,
-- ActionBarButtonNames). Dominos derives them from the action slot in
-- Dominos/bars/actionBar/buttons.lua:264-292, and for the first four bars its arithmetic
-- happens to agree with Blizzard's page offsets. For MultiBar5/6/7 it does not: Dominos
-- names slot 133 "MultiBar5ActionButton1", where Blizzard's MultiBar5 starts at slot 145.
-- Using multiactionbar_offsets for those three resolved every such binding twelve slots
-- too high, so the fallback needs its own table.
local dominos_click_offsets = {
    multibar_right        = 24,   -- slots 25-36
    multibar_left         = 36,   -- slots 37-48
    multibar_bottom_right = 48,   -- slots 49-60
    multibar_bottom_left  = 60,   -- slots 61-72
    multibar5             = 132,  -- slots 133-144
    multibar6             = 144,  -- slots 145-156
    multibar7             = 156,  -- slots 157-168
}

local function resolve_multibar_click_slot(binding)
    if type(binding) ~= "string" then
        return nil, nil
    end

    local multibar_right = binding:match("^CLICK MultiBarRightActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBarRightActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBarRightActionButton(%d+):LeftButton$")
    if multibar_right then
        return dominos_click_offsets.multibar_right + tonumber(multibar_right), "multibar_right_click_fallback"
    end

    local multibar_left = binding:match("^CLICK MultiBarLeftActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBarLeftActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBarLeftActionButton(%d+):LeftButton$")
    if multibar_left then
        return dominos_click_offsets.multibar_left + tonumber(multibar_left), "multibar_left_click_fallback"
    end

    local multibar_bottom_right = binding:match("^CLICK MultiBarBottomRightActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBarBottomRightActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBarBottomRightActionButton(%d+):LeftButton$")
    if multibar_bottom_right then
        return dominos_click_offsets.multibar_bottom_right + tonumber(multibar_bottom_right), "multibar_bottom_right_click_fallback"
    end

    local multibar_bottom_left = binding:match("^CLICK MultiBarBottomLeftActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBarBottomLeftActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBarBottomLeftActionButton(%d+):LeftButton$")
    if multibar_bottom_left then
        return dominos_click_offsets.multibar_bottom_left + tonumber(multibar_bottom_left), "multibar_bottom_left_click_fallback"
    end

    local multibar5 = binding:match("^CLICK MultiBar5ActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBar5ActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBar5ActionButton(%d+):LeftButton$")
    if multibar5 then
        return dominos_click_offsets.multibar5 + tonumber(multibar5), "multibar5_click_fallback"
    end

    local multibar6 = binding:match("^CLICK MultiBar6ActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBar6ActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBar6ActionButton(%d+):LeftButton$")
    if multibar6 then
        return dominos_click_offsets.multibar6 + tonumber(multibar6), "multibar6_click_fallback"
    end

    local multibar7 = binding:match("^CLICK MultiBar7ActionButton(%d+)Hotkey:HOTKEY$")
        or binding:match("^CLICK MultiBar7ActionButton(%d+):HOTKEY$")
        or binding:match("^CLICK MultiBar7ActionButton(%d+):LeftButton$")
    if multibar7 then
        return dominos_click_offsets.multibar7 + tonumber(multibar7), "multibar7_click_fallback"
    end

    return nil, nil
end

local MAX_UNRESOLVED_CLICK_BINDINGS = 200

local function unresolved_count(bindings)
    local count = 0
    if type(bindings) ~= "table" then
        return count
    end
    for _ in pairs(bindings) do
        count = count + 1
    end
    return count
end

function addon:TrackUnresolvedClickBinding(binding, reason)
    if type(binding) ~= "string" or binding == "" then
        return
    end

    if type(self.unresolved_click_bindings) ~= "table" then
        self.unresolved_click_bindings = {}
    end

    local unresolved = self.unresolved_click_bindings
    local existing = unresolved[binding]
    if existing then
        existing.count = (existing.count or 0) + 1
        existing.reason = reason or existing.reason or "unknown"
        return
    end

    if unresolved_count(unresolved) >= MAX_UNRESOLVED_CLICK_BINDINGS then
        return
    end

    unresolved[binding] = {
        count = 1,
        reason = reason or "unknown",
    }
end

function addon:PrintUnresolvedClickBindings(limit)
    local unresolved = self.unresolved_click_bindings
    if type(unresolved) ~= "table" or not next(unresolved) then
        print("KeyUI: No unresolved CLICK bindings recorded.")
        return
    end

    local entries = {}
    for binding, info in pairs(unresolved) do
        table.insert(entries, {
            binding = binding,
            count = (type(info) == "table" and info.count) or 1,
            reason = (type(info) == "table" and info.reason) or "unknown",
        })
    end

    table.sort(entries, function(a, b)
        if a.count == b.count then
            return a.binding < b.binding
        end
        return a.count > b.count
    end)

    local max_items = tonumber(limit) or 15
    if max_items < 1 then
        max_items = 1
    end
    if max_items > MAX_UNRESOLVED_CLICK_BINDINGS then
        max_items = MAX_UNRESOLVED_CLICK_BINDINGS
    end

    print(("KeyUI: Unresolved CLICK bindings (%d tracked, showing up to %d):"):format(#entries, max_items))
    for i = 1, math.min(max_items, #entries) do
        local entry = entries[i]
        print(("  %dx [%s] %s"):format(entry.count, entry.reason, entry.binding))
    end
end

local function clear_resolved_click_binding(binding)
    if type(addon.unresolved_click_bindings) == "table" and type(binding) == "string" then
        addon.unresolved_click_bindings[binding] = nil
    end
end

-- `silent`: do not record a failure for /keyui diag. SyncSecureAttributes looks up all
-- eight modifier layers of every key, and would otherwise count each unresolved binding
-- eight times over on every sync.
function addon:resolve_addon_slot(binding, silent)
    if type(binding) ~= "string" then
        return nil
    end

    local unresolved_reason = "no_resolver_match"
    local is_click_binding = binding:match("^CLICK ") ~= nil
    local is_elvui_binding = binding:match("^ELVUIBAR(%d+)BUTTON(%d+)$") ~= nil

    local function resolve_slot(slot, reason)
        if slot then
            clear_resolved_click_binding(binding)
            return slot
        end
        if reason then
            unresolved_reason = reason
        end
        return nil
    end

    -- Resolver priority (high -> low):
    -- 1) Live frame attributes (`frame_attr_chain`) from CLICK target/parents
    -- 2) HOTKEY child -> base frame fallback (`base_frame_hotkey_trim`)
    -- 3) Addon-specific numeric fallbacks (BT4/Dominos direct patterns)
    -- 4) Generic MultiBar CLICK fallback offsets as a last resort
    if binding:match("^CLICK BT4StanceButton(%d+):LeftButton$") then
        return nil
    end

    local frame_name = nil
    local click_frame_name = parse_click_binding(binding)
    if click_frame_name then
        frame_name = click_frame_name
    else
        local elv_bar, elv_button = binding:match("^ELVUIBAR(%d+)BUTTON(%d+)$")
        if elv_bar and elv_button then
            frame_name = ("ElvUI_Bar%sButton%s"):format(elv_bar, elv_button)
        end
    end

    if frame_name then
        local frame = _G[frame_name]
        local slot = get_action_slot_from_frame(frame)
        local resolved = resolve_slot(slot, "frame_attr_chain")
        if resolved then return resolved end

        local base_frame_name = frame_name:match("^(.-)Hotkey$")
        if base_frame_name and base_frame_name ~= "" then
            local base_frame = _G[base_frame_name]
            slot = get_action_slot_from_frame(base_frame)
            resolved = resolve_slot(slot, "base_frame_hotkey_trim")
            if resolved then return resolved end
        end
    end

    local bt4_slot = binding:match("^CLICK BT4Button(%d+):Keybind$")
    if bt4_slot then
        return resolve_slot(tonumber(bt4_slot), "bartender_numeric_fallback")
    end

    local dominos_slot = binding:match("^CLICK DominosActionButton(%d+):HOTKEY$")
    if dominos_slot then
        return resolve_slot(tonumber(dominos_slot), "dominos_numeric_fallback")
    end

    local dominos_hotkey_slot = binding:match("^CLICK DominosActionButton(%d+)Hotkey:HOTKEY$")
    if dominos_hotkey_slot then
        return resolve_slot(tonumber(dominos_hotkey_slot), "dominos_hotkey_numeric_fallback")
    end

    local multibar_slot, multibar_reason = resolve_multibar_click_slot(binding)
    if multibar_slot then
        return resolve_slot(multibar_slot, multibar_reason)
    end

    if (is_click_binding or is_elvui_binding) and not silent then
        addon:TrackUnresolvedClickBinding(binding, unresolved_reason)
    end

    return nil
end

-- Handles processing for ElvUI action bar buttons
function addon:process_elvui(binding, button)
    local slot = addon:resolve_addon_slot(binding)
    if slot then
        button.slot = slot

        if HasAction(slot) then
            local texture = GetActionTexture(slot)
            if texture then
                addon:SetButtonActionSlot(button, slot)
                button.icon:SetTexture(texture)
                button.icon:Show()
            end
        end

        addon:update_assisted_combat_indicator(button, slot)
    end
end

-- Handles processing for Bartender 4 button bindings
function addon:process_bartender(binding, button)
    local slot = addon:resolve_addon_slot(binding)
    if slot then
        button.slot = slot

        if HasAction(slot) then
            local texture = GetActionTexture(slot)
            if texture then
                addon:SetButtonActionSlot(button, slot)
                button.icon:SetTexture(texture)
                button.icon:Show()
            end
        end

        addon:update_assisted_combat_indicator(button, slot)
    end
end

-- Handles processing for Dominos action button bindings
function addon:process_dominos(binding, button)
    local slot = addon:resolve_addon_slot(binding)
    if slot then
        button.slot = slot

        if HasAction(slot) then
            local texture = GetActionTexture(slot)
            if texture then
                addon:SetButtonActionSlot(button, slot)
                button.icon:SetTexture(texture)
                button.icon:Show()
            end
        end

        addon:update_assisted_combat_indicator(button, slot)
    end
end

-- ---------------------------------------------------------------------------
-- Action slots without drawing, light icon refresh, secure attributes
-- ---------------------------------------------------------------------------

-- process_elvui/bartender/dominos and the generic CLICK fallback in set_key only give a
-- key its action slot when the slot holds something with an icon.
local function addon_slot_with_action(binding, silent)
    local slot = addon:resolve_addon_slot(binding, silent)
    if slot and HasAction(slot) and GetActionTexture(slot) then
        return slot
    end
    return nil
end

-- n of "ACTIONBUTTON<n>", parsed once per binding string.
local function actionbutton_index(binding, info)
    local index = info.button_index
    if index == nil then
        index = tonumber(binding:match("^ACTIONBUTTON(%d+)$")) or false
        info.button_index = index
    end
    return index or nil
end

-- The slot a key's binding points at right now, before the "is anything in it" check:
-- what the process_* handlers store in button.slot. Only for bindings whose slot can
-- move on its own -- ACTIONBUTTON with the page and bonus bar, addon buttons with their
-- addon's paging. Returns false for every other binding.
local function live_binding_slot(binding, info)
    local kind = info.entry and info.entry.kind
    if kind == "actionbutton" then
        local button_index = actionbutton_index(binding, info)
        return button_index and actionbutton_slot(button_index, true) or nil
    elseif kind == "addon_slot" or (not info.entry and info.click_fallback) then
        return addon:resolve_addon_slot(binding, true)
    end
    return false
end

-- The action slot addon:set_key would give a key bound to `binding` (its active_slot),
-- worked out without touching the key. Uses the same helpers and the same rules as the
-- process_* handlers: ACTIONBUTTON keeps its slot even when empty, so a cursor drop can
-- land there; every other kind only counts when the slot is filled.
function addon:resolve_action_slot(binding)
    if type(binding) ~= "string" or binding == "" then
        return nil
    end

    local info = binding_info(binding)
    local kind = info.entry and info.entry.kind

    if kind == "actionbutton" then
        local button_index = actionbutton_index(binding, info)
        return button_index and actionbutton_slot(button_index, true) or nil
    elseif kind == "multiactionbar" then
        local bar, bar_button = binding:match("^MULTIACTIONBAR(%d+)BUTTON(%d+)$")
        local slot = multiactionbar_slot(tonumber(bar), tonumber(bar_button))
        if slot and HasAction(slot) then
            return slot
        end
        return nil
    elseif kind == "addon_slot" or (not info.entry and info.click_fallback) then
        return addon_slot_with_action(binding, true)
    end
    return nil
end

-- Re-reads only the icon of each shown key. For events that change what an icon looks
-- like but not what a key is bound to: spell overrides (SPELL_UPDATE_ICON), macro
-- conditions, attack icons that follow the shapeshift form (Blizzard re-reads the
-- texture on UPDATE_SHAPESHIFT_FORM for the same reason, ActionButton.lua). A full
-- set_key pass per such event used to rebuild every key several times a second in combat.
--
-- That full pass also happened to catch addon bars paging through their own state
-- drivers (Bartender, Dominos, ElvUI), which no Blizzard event announces reliably. So
-- each key first checks whether its binding now points at a different slot, and only
-- such a key is rebuilt. Returns true when it was.
local function refresh_button_icon(button)
    local binding = button.binding
    if binding and binding ~= "" then
        local live_slot = live_binding_slot(binding, binding_info(binding))
        if live_slot ~= false and live_slot ~= button.slot then
            addon:set_key(button)
            return true
        end
    end

    if not button.icon:IsShown() then
        -- An icon that was not there yet when the key was drawn: item and spell textures
        -- can arrive after the first query, and nothing tells KeyUI when. The full
        -- set_key pass this replaced picked them up on the next state event; this does
        -- the same for the one key.
        if addon:IconBecameAvailable(button) then
            addon:set_key(button)
            return true
        end
        return false
    end

    local texture
    if button.active_slot then
        texture = GetActionTexture(button.active_slot)
    elseif button.icon_form then
        texture = GetShapeshiftFormInfo(button.icon_form)
    elseif button.icon_spell then
        texture = C_Spell.GetSpellTexture(button.icon_spell)
    elseif button.icon_macro then
        local _, icon = GetMacroInfo(button.icon_macro)
        texture = icon
    end

    if texture and texture ~= button._icon_tex then
        button._icon_tex = texture
        button.icon:SetTexture(texture)
    end
    return false
end

-- Whether a key drawn without an icon could show one now. Checks the same sources the
-- process_* handlers read: the action slot (button.slot is set even when the slot had no
-- texture), or the spell or macro the key is bound to.
function addon:IconBecameAvailable(button)
    local slot = button.active_slot or button.slot
    if slot then
        return HasAction(slot) and GetActionTexture(slot) ~= nil
    end
    if button.icon_spell then
        return C_Spell.GetSpellTexture(button.icon_spell) ~= nil
    end
    if button.icon_macro then
        local _, icon = GetMacroInfo(button.icon_macro)
        return icon ~= nil
    end
    return false
end

local function refresh_collection_icons(collection)
    local rebuilt = 0
    for i = 1, #collection do
        if refresh_button_icon(collection[i]) then
            rebuilt = rebuilt + 1
        end
    end
    return rebuilt
end

-- Returns how many keys had to be rebuilt because their slot moved.
function addon:refresh_icons()
    local rebuilt = 0
    if addon.is_keyboard_visible ~= false then
        rebuilt = rebuilt + refresh_collection_icons(addon.keys_keyboard)
    end
    if addon.is_mouse_visible ~= false then
        rebuilt = rebuilt + refresh_collection_icons(addon.keys_mouse)
    end
    if addon.is_controller_visible ~= false then
        rebuilt = rebuilt + refresh_collection_icons(addon.keys_controller)
    end
    if rebuilt > 0 then
        addon:MarkSecureAttributesDirty()
    end
    return rebuilt
end

-- Secure attributes ----------------------------------------------------------
--
-- A KeyUI key is a SecureActionButtonTemplate, so clicking it uses the action in its
-- "action" attribute -- and attributes cannot be written during combat. Reading
-- bindings can, so the display keeps following modifiers, pages and forms in combat; the
-- click would not, and kept using whatever slot was written before the fight.
--
-- The secure template picks a modified attribute by itself, though: holding Shift makes
-- it look for "shift-type"/"shift-action" first (SecureButton_GetModifierPrefix,
-- SecureTemplates.lua). So all eight modifier layers are worked out ahead of time and
-- written as prefixed attributes while that is still allowed. A Shift+click in combat
-- then uses the Shift layer's slot without anything being written.
--
-- Limits: what is written is the state at the last sync. Paging during combat (forms,
-- stealth, Bartender/Dominos/ElvUI paging, vehicles) still shows the right icons but
-- clicks the slot from before the page change; see COMPATIBILITY.md.

local secure_sync_scheduled = false

-- Per-layer attributes follow the held modifiers, which only matches the display while
-- KeyUI itself follows them: "Detect Modifier" on and no modifier checkbox pinned. In
-- every other case the keys show one layer, and the click uses that one layer too.
function addon:UsesPerLayerSecureAttributes()
    return keyui_settings.listen_to_modifier == true
        and not (self.alt_checkbox or self.ctrl_checkbox or self.shift_checkbox)
end

local function write_secure_attribute(button, name, value)
    local written = button._secure_attrs
    if not written then
        written = {}
        button._secure_attrs = written
    end
    local marker = value
    if marker == nil then
        marker = addon.SECURE_ATTRIBUTE_NIL
    end
    if written[name] == marker then
        return
    end
    written[name] = marker
    button:SetAttribute(name, value)
end

-- Attribute names per layer: see SECURE_MODIFIER_LAYERS (Frames/ActionButton.lua) for why
-- the modified layers carry a "*" suffix.
local function sync_button_attributes(button, per_layer)
    local layers = addon.SECURE_MODIFIER_LAYERS
    local raw_key = button.raw_key or ""

    for i = 1, #layers do
        local entry = layers[i]
        local slot
        if per_layer then
            if raw_key ~= "" then
                slot = addon:resolve_action_slot(lookup_binding(entry.layer .. raw_key))
            end
        elseif entry.prefix == "" then
            slot = button.active_slot
        end

        if entry.prefix == "" then
            write_secure_attribute(button, entry.type_attr, slot and "action" or nil)
            write_secure_attribute(button, entry.action_attr, slot)
        elseif per_layer then
            -- A layer without a slot must not fall through to the unprefixed "type":
            -- that would use the bare layer's action. Left without an "action",
            -- SecureActionButtonMixin:CalculateAction would even fall back to slot 1.
            write_secure_attribute(button, entry.type_attr, slot and "action" or ATTRIBUTE_NOOP)
            write_secure_attribute(button, entry.action_attr, slot)
        else
            write_secure_attribute(button, entry.type_attr, nil)
            write_secure_attribute(button, entry.action_attr, nil)
        end
    end
end

-- Writes the secure click attributes of every shown key, if anything changed since the
-- last sync. Never during combat: the attributes stay as they are and
-- PLAYER_REGEN_ENABLED syncs again. Only values that differ from the last write reach
-- SetAttribute.
function addon:SyncSecureAttributes()
    if not self.secure_attrs_dirty then
        return
    end
    if InCombatLockdown() then
        return
    end
    self.secure_attrs_dirty = false

    local per_layer = self:UsesPerLayerSecureAttributes()
    if self.is_keyboard_visible ~= false then
        for i = 1, #self.keys_keyboard do sync_button_attributes(self.keys_keyboard[i], per_layer) end
    end
    if self.is_mouse_visible ~= false then
        for i = 1, #self.keys_mouse do sync_button_attributes(self.keys_mouse[i], per_layer) end
    end
    if self.is_controller_visible ~= false then
        for i = 1, #self.keys_controller do sync_button_attributes(self.keys_controller[i], per_layer) end
    end
end

local function run_scheduled_secure_sync()
    secure_sync_scheduled = false
    addon:SyncSecureAttributes()
end

-- Flags the attributes as stale and syncs them on the next frame, once, however many
-- refreshes ask for it in between.
function addon:MarkSecureAttributesDirty()
    self.secure_attrs_dirty = true
    if secure_sync_scheduled then
        return
    end
    secure_sync_scheduled = true
    C_Timer.After(0, run_scheduled_secure_sync)
end

-- ---------------------------------------------------------------------------
-- Clique integration (read-only)
-- ---------------------------------------------------------------------------
-- Clique does its click-casting through secure attributes on unit frames, so
-- its bindings never reach GetBindingAction and KeyUI cannot see them the way
-- it sees everything else. They are readable from its AceDB saved variable
-- instead: CliqueDB3.profiles[<profile>].bindings, a list of entries shaped
--
--   { key = "ALT-CTRL-SHIFT-BUTTON1", type = "spell", spell = "Healing Touch",
--     icon = "Interface\\Icons\\...", unit = "mouseover", sets = { ... } }
--
-- The key strings use the same ALT-CTRL-SHIFT ordering that
-- addon:update_modifier_string builds, so entries match KeyUI keys directly.
--
-- Strictly read-only: KeyUI never writes to another addon's database, and it
-- never binds these keys itself (see addon.display_only_keys in Mappings.lua).

local clique_lookup = nil
local clique_generation = -1
addon.clique_generation = 0

-- Resolves Clique's active profile the way AceDB-3.0 does (AceDB-3.0.lua:254-281).
local function clique_binding_list()
    local sv = _G.CliqueDB3
    if type(sv) ~= "table" or type(sv.profiles) ~= "table" then
        return nil
    end

    local char_key = (UnitName("player") or "") .. " - " .. (GetRealmName() or "")
    local profile_key = char_key
    if type(sv.profileKeys) == "table" and sv.profileKeys[char_key] then
        profile_key = sv.profileKeys[char_key]
    end

    local profile = sv.profiles[profile_key]
    if type(profile) ~= "table" or type(profile.bindings) ~= "table" then
        return nil
    end
    return profile.bindings
end

-- Human-readable label for a Clique entry. Returns nil when the entry carries
-- nothing worth showing, so the caller can leave the key blank.
local function clique_entry_label(entry)
    if entry.type == "spell" then
        return entry.spell
    elseif entry.type == "item" then
        return entry.item
    elseif entry.type == "macro" then
        return MACRO or "Macro"
    elseif entry.type == "target" then
        return TARGET or "Target"
    elseif entry.type == "menu" then
        -- No MENU global exists in any of the four clients' GlobalStrings, so this
        -- was always the literal anyway.
        return "Menu"
    end
    return entry.spell or entry.item
end

-- Rebuilt whenever addon.clique_generation advances; Clique edits mutate the
-- same table in place, so there is nothing else to watch.
local function clique_map()
    if clique_lookup and clique_generation == addon.clique_generation then
        return clique_lookup
    end

    local map = {}
    local bindings = clique_binding_list()
    if bindings then
        for _, entry in pairs(bindings) do
            if type(entry) == "table" and type(entry.key) == "string" and entry.key ~= "" then
                -- First entry wins: Clique may hold several bindings on one key
                -- for different unit sets, and KeyUI has one slot to show.
                if not map[entry.key] then
                    map[entry.key] = entry
                end
            end
        end
    end

    clique_lookup = map
    clique_generation = addon.clique_generation
    return map
end

-- Draws the Clique binding for `key` onto `button`. Sets no secure attributes
-- and no action slot: this is display only, the cast itself stays Clique's job.
-- Returns true when something was drawn.
function addon:apply_clique_binding(button, key)
    if not key or key == "" then
        return false
    end

    local entry = clique_map()[key]
    if not entry then
        return false
    end

    if entry.icon then
        button.icon:SetTexture(entry.icon)
        button.icon:Show()
    end

    -- No action slot to read a cooldown from, but a spell has an id, and that is all
    -- the spellid branch of GetButtonCooldownData needs.
    if entry.type == "spell" and entry.spell then
        button.spellid = C_Spell.GetSpellIDForSpellIdentifier(entry.spell)
    end

    local label = clique_entry_label(entry)
    if label and label ~= "" then
        button.readable_binding:SetText(label)
        button.readable_binding:Show()
    end

    return true
end

-- Handles processing for OPie ring bindings
function addon:process_opie(button)
    -- Assign the OPie ring icon to the button
    local opie_icon = "Interface\\AddOns\\OPie\\gfx\\opie_ring_icon.tga"
    button.icon:SetTexture(opie_icon)   -- Set the texture to the OPie ring icon
    button.icon:Show()                  -- Display the icon on the button
end

-- Logic for BindPad key bindings
function addon:process_bindpad(binding, button)
    -- Iterate over all BindPad slots to find a matching action
    for slot in BindPadCore.AllSlotInfoIter() do
        -- Check if the slot's action matches the current binding
        if slot.action == binding then

            -- If the slot has a texture, set it on the button icon
            if slot.texture then
                button.icon:SetTexture(slot.texture)
                button.icon:Show()
            end

            break  -- Exit the loop once the matching slot is found
        end
    end
end

-- Whether this client has an atlas, asked once per name.
local atlas_known = {}
local function has_atlas(name)
    local known = atlas_known[name]
    if known == nil then
        known = (C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name)) ~= nil
        atlas_known[name] = known
    end
    return known
end

-- The glyph atlas for a controller key under the current controller family, or nil.
local function controller_glyph_atlas(raw_key)
    local system = addon.controller_system
    local atlas
    if system == "ds4" or system == "ds5" then
        atlas = addon.playstation_buttons[raw_key]
    elseif system == "xbox" then
        atlas = addon.xbox_buttons[raw_key]
    elseif system == "deck" then
        atlas = addon.deck_buttons[raw_key]
    end
    if atlas and has_atlas(atlas) then
        return atlas
    end
    return nil
end

-- Determines the text displayed on the button based on the button and binding
function addon:update_button_key_text(button)

    -- Set visible key name based on the current modifier string
    local original_text = button.raw_key or "" -- Ensure original_text is never nil

    -- Controller buttons show the glyph of the chosen controller family, as an atlas.
    -- Anniversary and Classic Era lack every Gamepad_* atlas, and an unknown atlas in |A:
    -- markup draws nothing, which left those keys blank; they keep their text there.
    local atlas = controller_glyph_atlas(original_text)
    if atlas and button.short_key then
        button.short_key:SetText(string.format("|A:%s:32:32|a", atlas))
        return
    end

    -- For non-gamepad buttons, follow the usual logic for readable text
    local readable_text = addon.short_keys[original_text] or _G["KEY_" .. original_text] or original_text

    -- Set the short key format if button.short_key exists
    if button.short_key then

        -- Check if the button's width or height is 42 or less
        if (button:GetWidth() <= 42) or (button:GetHeight() <= 42) then
            -- Hide the short_key if the button is too small
            button.short_key:Hide()
        else
            -- Adjust the width of the short_key based on the button's width
            button.short_key:SetWidth(button:GetWidth() - 6)
            button.short_key:Show() -- Ensure it is visible if not hidden
        end

        -- Check if the key should be displayed without modifiers
        if addon.no_modifier_keys[original_text] then
            -- If the key is in the no_modifier_keys list, display it without modifiers
            button.short_key:SetText(readable_text)
        else
            -- Process the key with modifiers based on the settings
            if not keyui_settings.dynamic_modifier then -- Check if dynamic modifier is disabled
                button.short_key:SetText(readable_text) -- Set only the readable text, without a modifier
            else
                -- a-/c-/s- form of the modifiers, built once per change in update_modifier_string
                local shorten_modifier_string = addon.short_modifier_string or ""

                -- Append the shortened modifier string to the readable text
                if shorten_modifier_string ~= "" then
                    button.short_key:SetText(shorten_modifier_string .. readable_text)
                else
                    button.short_key:SetText(readable_text) -- Fallback to just readable_text if no modifiers
                end
            end
        end
    end

    -- Calculate the maximum allowed characters based on button width
    local max_allowed_chars = math.floor(button:GetWidth() / 9)
    local combined_text = button.short_key:GetText() or "" -- Combined text with modifiers if present / Use empty string if GetText() returns nil

    -- Condensed font if the combined text exceeds max_allowed_chars, Regular otherwise.
    -- SetFont makes the font string lay its text out again, and this runs for every key
    -- on every refresh, so only call it when the choice actually changes.
    local font_path
    if string.len(combined_text) > max_allowed_chars then
        font_path = addon:GetCondensedFont()
    else
        font_path = addon:GetFont()
    end
    local font_size = addon:GetFontSize(1.0)
    if button._short_key_font ~= font_path or button._short_key_size ~= font_size then
        button._short_key_font = font_path
        button._short_key_size = font_size
        button.short_key:SetFont(font_path, font_size, "OUTLINE")
    end
end

local function get_dominos_button_index_from_frame(frame_name, parent)
    local dominos_button_index = frame_name and (
        frame_name:match("^DominosActionButton(%d+)Hotkey$")
        or frame_name:match("^DominosActionButton(%d+)$")
    ) or nil

    if not dominos_button_index and parent and parent.GetName then
        local parent_name = parent:GetName()
        if type(parent_name) == "string" then
            dominos_button_index = parent_name:match("^DominosActionButton(%d+)Hotkey$")
                or parent_name:match("^DominosActionButton(%d+)$")
        end
    end

    return dominos_button_index
end

local function resolve_click_binding_label(binding)
    local frame_name = parse_click_binding(binding)
    if not frame_name then
        return nil
    end

    local frame = _G[frame_name]
    local parent = frame and frame.GetParent and frame:GetParent() or nil

    -- Dominos bar 1 can expose commandName=ACTIONBUTTONN; prefer Dominos label
    -- for Dominos frames to avoid regressing to the generic Blizzard wording.
    local dominos_button_index = get_dominos_button_index_from_frame(frame_name, parent)
    if dominos_button_index then
        return "Dominos Action Button " .. dominos_button_index
    end

    local command_name = nil
    if frame and frame.GetAttribute then
        command_name = frame:GetAttribute("commandName")
    end
    if (not command_name or command_name == "") and parent and parent.GetAttribute then
        command_name = parent:GetAttribute("commandName")
    end

    if command_name and command_name ~= "" then
        local readable = _G["BINDING_NAME_" .. command_name]
        if type(readable) == "string" and readable ~= "" then
            return readable
        end
    end

    return nil
end

-- Works out the readable label for a binding string. Pure per string, so
-- create_action_labels keeps the result in binding_info.
local function compute_action_label(binding)
    local binding_name = resolve_click_binding_label(binding)
    local loaded_integrations = addon.loaded_integrations or {}

    -- Check if ElvUI is loaded and handle its bindings
    if loaded_integrations.ElvUI and not binding_name then
        local function resolve_elvui_binding_name(bar_index, button_index)
            local elv_binding = ("ELVUIBAR%sBUTTON%s"):format(bar_index, button_index)
            return _G["BINDING_NAME_" .. elv_binding] or ("ElvUI ActionBar " .. bar_index .. " Button " .. button_index)
        end

        if binding:match("^CLICK ElvUI_Bar(%d+)Button(%d+):LeftButton$") then
            local bar_index, button_index = binding:match("^CLICK ElvUI_Bar(%d+)Button(%d+):LeftButton$")
            binding_name = resolve_elvui_binding_name(bar_index, button_index)
        elseif binding:match("^ELVUIBAR(%d+)BUTTON(%d+)$") then
            local bar_index, button_index = binding:match("^ELVUIBAR(%d+)BUTTON(%d+)$")
            binding_name = resolve_elvui_binding_name(bar_index, button_index)
        end
    end

    -- Check if Bartender4 is loaded and handle its bindings
    if loaded_integrations.Bartender4 and not binding_name then
        if binding:match("^CLICK BT4Button(%d+):Keybind$") then
            local button_index = binding:match("^CLICK BT4Button(%d+):Keybind$")
            binding_name = _G["BINDING_NAME_" .. binding] or ("Bartender Action Button " .. button_index)
        elseif binding:match("^CLICK BT4StanceButton(%d+):LeftButton$") then
            local stance_index = binding:match("^CLICK BT4StanceButton(%d+):LeftButton$")
            binding_name = _G["BINDING_NAME_" .. binding] or ("Bartender Stance Button " .. stance_index)
        end
    end

    -- Check if Dominos is loaded and handle its bindings
    if loaded_integrations.Dominos and not binding_name then
        if binding:match("^CLICK DominosActionButton(%d+):HOTKEY$") then
            local button_index = binding:match("^CLICK DominosActionButton(%d+):HOTKEY$")
            binding_name = "Dominos Action Button " .. button_index
        elseif binding:match("^CLICK DominosActionButton(%d+)Hotkey:HOTKEY$") then
            local button_index = binding:match("^CLICK DominosActionButton(%d+)Hotkey:HOTKEY$")
            binding_name = "Dominos Action Button " .. button_index
        end
    end

    -- Check if BindPad is loaded and handle its bindings
    if loaded_integrations.BindPad and not binding_name then
        if binding:match("^CLICK BindPadMacro:([^:]+)$") then
            local macro_name = binding:match("^CLICK BindPadMacro:([^:]+)$")
            binding_name = "BindPad Macro: " .. macro_name

        elseif binding:match("^CLICK BindPadKey:SPELL (.+)$") then
            local spell_name = binding:match("^CLICK BindPadKey:SPELL (.+)$")
            binding_name = "BindPad Spell: " .. spell_name

        elseif binding:match("^CLICK BindPadKey:ITEM (.+)$") then
            local item_name = binding:match("^CLICK BindPadKey:ITEM (.+)$")
            binding_name = "BindPad Item: " .. item_name
        elseif binding:match("^CLICK BindPadKey:MACRO (.+)$") then
            local macro_name = binding:match("^CLICK BindPadKey:MACRO (.+)$")
            binding_name = "BindPad Macro Key: " .. macro_name
        end
    end

    -- Fallback if no special pattern is matched
    if not binding_name then
        binding_name = _G["BINDING_NAME_" .. binding] or binding
    end

    return binding_name
end

-- Sets and displays the interface action label
function addon:create_action_labels(binding, button)
    -- Adjust the width of the readable_binding based on button width
    button.readable_binding:SetWidth(button:GetWidth() - 4)

    local info = binding_info(binding)
    local binding_name = info.label
    if not binding_name then
        binding_name = compute_action_label(binding)
        info.label = binding_name
    end

    -- Set the readable binding text
    button.readable_binding:SetText(binding_name)

    -- Show the readable binding if the option is enabled
    if keyui_settings.show_interface_binds then
        button.readable_binding:Show()
    end
end

-- Highlights empty key binds by changing the background color of unused keys.
function addon:update_empty_binds(button)

    -- Check if the key is not on the excluded list
    if not addon.no_highlight[button.raw_key] then  -- Skip keys that are in the excluded list
        button.highlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Background\\red_bg")  -- Apply a red background to indicate empty keys
        button.highlight:SetSize(key_highlight_size(button))  -- Fit the key, with a margin
        button.highlight:Show()  -- Display the highlight for the key
    end
end

-- Updates the textures/texts of the keys bindings.
function addon:refresh_keys()
    -- Clique edits mutate its tables in place, so rebuild the lookup each pass.
    addon.clique_generation = (addon.clique_generation or 0) + 1
    -- Slots may have moved; the click attributes follow on the next frame (out of combat).
    addon:MarkSecureAttributesDirty()

    local perf_start = get_perf_timestamp()

    -- if the keyboard is visible we create the keys
    if addon.is_keyboard_visible ~= false then -- true
        -- Set the keys
        for i = 1, #addon.keys_keyboard do
            addon:set_key(addon.keys_keyboard[i])
        end
    end

    -- if the mouse is visible we create the keys
    if addon.is_mouse_visible ~= false then -- true
        for j = 1, #addon.keys_mouse do
            addon:set_key(addon.keys_mouse[j])
        end
    end

    -- if the controller is visible we create the keys
    if addon.is_controller_visible ~= false then -- true
        for k = 1, #addon.keys_controller do
            addon:set_key(addon.keys_controller[k])
        end
    end

    if perf_start then
        local perf_end = get_perf_timestamp()
        if perf_end then
            addon:RecordPerformanceSample("refresh_keys", perf_end - perf_start)
        end
    end
end

local function refresh_modifier_layer_for_collection(collection)
    if type(collection) ~= "table" then
        return 0
    end

    local changed_count = 0
    for i = 1, #collection do
        local button = collection[i]
        if button then
            local old_binding = button.binding or ""
            local new_binding = addon:get_binding(button.raw_key) or ""

            if old_binding ~= new_binding then
                addon:set_key(button)
                changed_count = changed_count + 1
            else
                button.binding = new_binding

                if new_binding == "" then
                    button.highlight:Hide()
                    button.readable_binding:Hide()
                    button.readable_binding:SetText("")

                    -- A Clique key looks empty in both layers, so the comparison above
                    -- takes this branch and the key would keep the previous layer's icon
                    -- while losing its label. Redraw it from the modifier layer we are
                    -- switching to, exactly as addon:set_key does.
                    -- apply_clique_binding sets a spellid for spell entries but never
                    -- clears one, so drop the previous layer's before asking again.
                    local old_spellid = button.spellid
                    button.spellid = nil
                    button.icon:SetTexture(nil)
                    button.icon:Hide()
                    local clique_shown = addon:apply_clique_binding(
                        button, addon.current_modifier_string .. (button.raw_key or ""))

                    if not clique_shown and keyui_settings.show_empty_binds then
                        addon:update_empty_binds(button)
                    end

                    addon:UpdateButtonCooldown(button)
                    -- The tooltip reads spellid; counting the key as changed lets the
                    -- caller redraw it if this is the hovered one.
                    if button.spellid ~= old_spellid then
                        changed_count = changed_count + 1
                    end

                    if keyui_settings.listen_to_modifier == true then
                        if IsLeftAltKeyDown() and button.raw_key == "LALT" then
                            highlight_modifier_button(button)
                        end
                        if IsRightAltKeyDown() and button.raw_key == "RALT" then
                            highlight_modifier_button(button)
                        end
                        if IsLeftControlKeyDown() and button.raw_key == "LCTRL" then
                            highlight_modifier_button(button)
                        end
                        if IsRightControlKeyDown() and button.raw_key == "RCTRL" then
                            highlight_modifier_button(button)
                        end
                        if IsLeftShiftKeyDown() and button.raw_key == "LSHIFT" then
                            highlight_modifier_button(button)
                        end
                        if IsRightShiftKeyDown() and button.raw_key == "RSHIFT" then
                            highlight_modifier_button(button)
                        end
                    end
                end

                addon:update_button_key_text(button)
            end
        end
    end

    return changed_count
end

-- Redraws only the keys whose binding differs from what they show, and refreshes the
-- caption of the rest. Used when the modifier layer changes and on UPDATE_BINDINGS:
-- neither moves a key, so neither needs refresh_layouts. That also keeps both working in
-- combat, where refresh_layouts is deferred until the fight ends.
function addon:refresh_changed_bindings()
    local changed_count = 0
    if addon.is_keyboard_visible ~= false then
        changed_count = changed_count + refresh_modifier_layer_for_collection(addon.keys_keyboard)
    end
    if addon.is_mouse_visible ~= false then
        changed_count = changed_count + refresh_modifier_layer_for_collection(addon.keys_mouse)
    end
    if addon.is_controller_visible ~= false then
        changed_count = changed_count + refresh_modifier_layer_for_collection(addon.keys_controller)
    end
    return changed_count
end

function addon:update_modifier_string()
    local modif = addon.modif
    addon.current_modifier_string = (modif.ALT and "ALT-" or "")
        .. (modif.CTRL and "CTRL-" or "")
        .. (modif.SHIFT and "SHIFT-" or "")
    -- The a-/c-/s- form update_button_key_text shows with "dynamic modifier" on.
    addon.short_modifier_string = (modif.ALT and "a-" or "")
        .. (modif.CTRL and "c-" or "")
        .. (modif.SHIFT and "s-" or "")
end

local function add_button_to_lookup(lookup, button)
    if not lookup or not button or not button.raw_key then
        return
    end

    local existing = lookup[button.raw_key]
    if not existing then
        lookup[button.raw_key] = button
        return
    end

    if existing.raw_key then
        lookup[button.raw_key] = { existing, button }
        return
    end

    table.insert(existing, button)
end

local function for_each_lookup_button(entry, callback)
    if not entry or type(callback) ~= "function" then
        return
    end

    if entry.raw_key then
        callback(entry)
        return
    end

    for i = 1, #entry do
        local button = entry[i]
        if button then
            callback(button)
        end
    end
end

local function pick_primary_lookup_button(entry)
    if not entry then
        return nil
    end
    if entry.raw_key then
        return entry
    end
    for i = 1, #entry do
        local button = entry[i]
        if button and button.active_slot then
            return button
        end
    end
    for i = 1, #entry do
        if entry[i] then
            return entry[i]
        end
    end
    return nil
end

-- Keypress visualization: builds a lookup from raw_key to one-or-many buttons for all visible devices
function addon:build_key_lookup()
    addon.key_lookup = {}
    if addon.is_keyboard_visible ~= false then
        for i = 1, #addon.keys_keyboard do
            local button = addon.keys_keyboard[i]
            add_button_to_lookup(addon.key_lookup, button)
        end
    end
    if addon.is_mouse_visible ~= false then
        for i = 1, #addon.keys_mouse do
            local button = addon.keys_mouse[i]
            add_button_to_lookup(addon.key_lookup, button)
        end
    end
    if addon.is_controller_visible ~= false then
        for i = 1, #addon.keys_controller do
            local button = addon.keys_controller[i]
            add_button_to_lookup(addon.key_lookup, button)
        end
    end
end

-- Interval in seconds for polling IsKeyDown to detect key release
local KEYPRESS_POLL_INTERVAL = 0.05

-- Shows a border highlight on a KeyUI button while its key is held down
local function flash_keypress_highlight(button, key)
    if not button.keypress_highlight then return end
    -- Skip modifier keys — they are already highlighted via the modifier system
    if key == "LSHIFT" or key == "RSHIFT" or key == "LCTRL" or key == "RCTRL" or key == "LALT" or key == "RALT" then return end
    button.keypress_highlight:Show()
    -- Cancel any existing ticker for this button
    if button.keypress_ticker then button.keypress_ticker:Cancel() end
    -- Poll IsKeyDown to hide highlight when key is released
    button.keypress_ticker = C_Timer.NewTicker(KEYPRESS_POLL_INTERVAL, function()
        if not IsKeyDown(key) then
            button.keypress_highlight:Hide()
            button.keypress_ticker:Cancel()
            button.keypress_ticker = nil
        end
    end)
end

-- Hides the keypress highlight on a button
local function hide_keypress_highlight(button)
    if not button.keypress_highlight then return end
    button.keypress_highlight:Hide()
end

-- Creates and manages the invisible input frame for keypress visualization
function addon:enable_keypress_input()
    if addon.keypress_frame then
        if not addon.key_lookup then addon:build_key_lookup() end
        addon.keypress_frame:Show()
        addon.keypress_frame:EnableKeyboard(true)
        return
    end

    local frame = CreateFrame("Frame", "KeyUIKeypressFrame", UIParent)
    frame:SetSize(1, 1)
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 0, 0)
    frame:EnableKeyboard(true)
    frame:SetPropagateKeyboardInput(true)

    frame:SetScript("OnKeyDown", function(_, key)
        if not addon.key_lookup then return end
        local lookup_entry = addon.key_lookup[key]
        local primary_button = pick_primary_lookup_button(lookup_entry)
        for_each_lookup_button(lookup_entry, function(button)
            flash_keypress_highlight(button, key)
        end)

        -- Also show the PushedTexture on the mapped action bar button
        if primary_button and primary_button.active_slot and keyui_settings.show_pushed_texture then
            addon:show_pushed_texture(primary_button.active_slot)
            -- Hide pushed texture when key is released
            if addon.pushed_ticker then addon.pushed_ticker:Cancel() end
            addon.pushed_ticker = C_Timer.NewTicker(KEYPRESS_POLL_INTERVAL, function()
                if not IsKeyDown(key) then
                    if addon.current_pushed_button then
                        addon.current_pushed_button:Hide()
                        addon.current_pushed_button = nil
                    end
                    addon.pushed_ticker:Cancel()
                    addon.pushed_ticker = nil
                end
            end)
        end
    end)

    addon.keypress_frame = frame
end

-- Disables the keypress input frame
function addon:disable_keypress_input()
    if addon.keypress_frame then
        addon.keypress_frame:EnableKeyboard(false)
        addon.keypress_frame:Hide()
    end
    -- Cancel pushed texture ticker
    if addon.pushed_ticker then
        addon.pushed_ticker:Cancel()
        addon.pushed_ticker = nil
    end
    if addon.current_pushed_button then
        addon.current_pushed_button:Hide()
        addon.current_pushed_button = nil
    end
    -- Clear any active highlights and cancel their tickers
    if addon.key_lookup then
        for _, entry in pairs(addon.key_lookup) do
            for_each_lookup_button(entry, function(button)
                if button.keypress_ticker then
                    button.keypress_ticker:Cancel()
                    button.keypress_ticker = nil
                end
                hide_keypress_highlight(button)
            end)
        end
    end
end

-- Define modifier keys used in HandleKeyPress and HandleKeyRelease
local modifier_keys = {
    LALT = { mod = "ALT", control_key = "alt_cb" },
    RALT = { mod = "ALT", control_key = "alt_cb" },
    LCTRL = { mod = "CTRL", control_key = "ctrl_cb" },
    RCTRL = { mod = "CTRL", control_key = "ctrl_cb" },
    LSHIFT = { mod = "SHIFT", control_key = "shift_cb" },
    RSHIFT = { mod = "SHIFT", control_key = "shift_cb" },
}

-- With or without "dynamic modifier": the diff pass rewrites every caption anyway, so
-- the modifier prefix shown on unchanged keys follows too; a full refresh_keys per
-- modifier press is not needed.
local function refresh_after_modifier_change()
    local changed_count = addon:refresh_changed_bindings()
    -- Per-layer attributes already cover every modifier combination; only the
    -- single-layer kind follows the modifier that is down right now.
    if changed_count > 0 and not addon:UsesPerLayerSecureAttributes() then
        addon:MarkSecureAttributesDirty()
    end
    if changed_count > 0 and addon.current_hovered_button then
        addon:button_mouse_over(addon.current_hovered_button)
    end
end

-- Function to handle key press events
local function handle_key_press(key)
    -- Check if the key is a modifier
    local modifier_data = modifier_keys[key]
    if modifier_data then
        -- Set the corresponding modifier flag
        addon.modif[modifier_data.mod] = true

        -- Update control frame checkbox
        if addon.controls_frame and addon.controls_frame[modifier_data.control_key] then
            addon.controls_frame[modifier_data.control_key]:SetChecked(true)
        end
    end

    -- Refresh modifiers and keys
    addon:update_modifier_string()
    refresh_after_modifier_change()
end

-- Function to handle key release events
local function handle_key_release(key)
    -- Check if the key is a modifier
    local modifier_data = modifier_keys[key]
    if modifier_data then
        -- Clear the corresponding modifier flag
        addon.modif[modifier_data.mod] = false

        -- Uncheck the control frame checkbox
        if addon.controls_frame and addon.controls_frame[modifier_data.control_key] then
            addon.controls_frame[modifier_data.control_key]:SetChecked(false)
        end
    end

    -- Refresh modifiers and keys
    addon:update_modifier_string()
    refresh_after_modifier_change()
end

-- Edit mode names a key after what was pressed on it, held modifiers included, so a
-- layout can carry keys like CTRL-1 (what many MMO mouse side buttons send).
-- get_binding prefixes current_modifier_string -- the modifier checkboxes -- on top of
-- raw_key, so a modifier already in that string is left out here; adding it twice
-- produced lookups like ALT-ALT-X. handle_key_press cannot supply the held modifiers
-- instead: MODIFIER_STATE_CHANGED only reaches it while every device is locked, which
-- is never the case in edit mode.
local function held_modifier_prefix(key)
    if addon.no_modifier_keys[key] then
        return ""
    end

    local active = addon.current_modifier_string or ""
    local prefix = ""
    if IsAltKeyDown() and not active:find("ALT-", 1, true) then
        prefix = prefix .. "ALT-"
    end
    if IsControlKeyDown() and not active:find("CTRL-", 1, true) then
        prefix = prefix .. "CTRL-"
    end
    if IsShiftKeyDown() and not active:find("SHIFT-", 1, true) then
        prefix = prefix .. "SHIFT-"
    end
    return prefix
end

-- OnMouseDown reports mouse buttons by their widget names; the binding system knows them
-- as BUTTON1..BUTTONn. A key named "Button4" would never match a binding.
local MOUSE_BUTTON_BINDING_NAMES = {
    LeftButton = "BUTTON1",
    RightButton = "BUTTON2",
    MiddleButton = "BUTTON3",
}

local function binding_key_name(key)
    local number = key:match("^Button(%d+)$")
    if number then
        return "BUTTON" .. number
    end
    return MOUSE_BUTTON_BINDING_NAMES[key] or key
end

-- Shared KeyDown function for all buttons (keyboard + mouse)
function addon:handle_key_down(frame, key)
    -- Callers pass addon.current_hovered_button, which OnLeave clears while the OnKeyDown
    -- script stays installed – so a keypress just after leaving a key arrives with no frame.
    if not frame then return end

    key = binding_key_name(key)
    frame.raw_key = held_modifier_prefix(key) .. key

    -- Hide pushed texture
    local adjustedSlot = frame.active_slot
    local mappedButton = addon.button_texture_mapping[tostring(adjustedSlot)]
    if mappedButton then
        local pushedTexture = mappedButton:GetPushedTexture()
        if pushedTexture then
            pushedTexture:Hide() -- Hide the pushed texture
        end
    end

    addon:refresh_keys()
end

function addon:handle_gamepad_down(frame, key)
    -- Same stale-hover race as handle_key_down.
    if not frame then return end

    frame.raw_key = held_modifier_prefix(key) .. key

    addon:refresh_keys()
end

-- Shared MouseWheel function with modifier support
function addon:handle_mouse_wheel(frame, delta)
    if not frame then return end

    if delta > 0 then
        frame.raw_key = held_modifier_prefix("MOUSEWHEELUP") .. "MOUSEWHEELUP"
    elseif delta < 0 then
        frame.raw_key = held_modifier_prefix("MOUSEWHEELDOWN") .. "MOUSEWHEELDOWN"
    end

    addon:refresh_keys()
end

-- Edit mode on a key: drag it, or Shift+click to remove it. The callers only get here
-- while their device is unlocked for editing. The key is a secure button, so neither
-- works in combat lockdown.
function addon:handle_drag_or_size(frame, button)
    if addon:IsBlockedByCombat() then
        return
    end
    -- An edit that combat interrupted goes on once the player has said so.
    if addon:IsEditResumePending() then
        return
    end

    if button == "LeftButton" and IsShiftKeyDown() then
        frame:Hide()
    elseif button == "LeftButton" then
        addon:StartFrameDrag(frame)
        addon.is_moving = true -- Add a flag to indicate the frame is being moved
    end
end

function addon:handle_release(frame, button)
    if button == "LeftButton" and addon.is_moving then
        -- Nothing left to stop when combat began during the drag (StopAllFrameDrags).
        addon:StopFrameDrag(frame)
        addon.is_moving = false -- Reset the flag when the movement is stopped
    end
end

-- ============================================================================
-- MenuUtil Context Menu System (Modern WoW 11.0.0+ API)
-- ============================================================================

-- Binds `command` to `key` (nil unbinds) and saves the binding set. SetBinding is
-- #nocombat on every client, so in combat lockdown nothing is changed and false comes
-- back. The menus below are reachable in combat with combat mode "Stay open".
local function set_binding_and_save(key, command)
    if addon:IsBlockedByCombat() then
        return false
    end
    SetBinding(key, command)
    SaveBindings(GetCurrentBindingSet())
    return true
end

-- Helper function: Build spells submenu
local function build_spells_submenu(parentMenu, target)
    -- Guard: Ensure addon.spells is loaded
    if not addon.spells or next(addon.spells) == nil then
        -- Fallback: Load spellbook on-demand if not already loaded
        addon:load_spellbook()
    end

    for _, tabName in ipairs(addon.spells_tab_order or {}) do
        local tabButton = parentMenu:CreateButton(tabName)

        -- Add individual spells for this tab
        for _, spell in ipairs(addon.spells[tabName] or {}) do
            local spell_name = spell.name
            local spell_id = spell.id
            local rank = spell_rank(spell)
            -- "Fireball (Rank 3)" in the menu; "Spell Fireball(Rank 3)" is the binding
            -- command the client resolves to exactly that rank.
            local label = rank and (spell_name .. " |cff9d9d9d(" .. rank .. ")|r") or spell_name
            local bound_name = (rank and spell.multi_rank) and (spell_name .. "(" .. rank .. ")") or spell_name
            local printed_name = rank and (spell_name .. " (" .. rank .. ")") or spell_name

            -- IMPORTANT: Check spell_id exists BEFORE calling any APIs
            if spell_id then
                local is_known = false
                local spell_icon = nil

                -- Version-aware spell checking
                if API_COMPAT.has_modern_spellbook then
                    -- RETAIL: Use C_SpellBook API
                    is_known = C_SpellBook.IsSpellKnown(spell_id)
                    spell_icon = C_Spell.GetSpellTexture(spell_id)
                elseif API_COMPAT.has_legacy_spell_api then
                    -- CLASSIC: what the global IsSpellKnown does there. That global is
                    -- only a forwarder in Blizzard_DeprecatedSpellBook (loaded while
                    -- loadDeprecationFallbacks is on), and it asks IsSpellInSpellBook
                    -- without overrides, not C_SpellBook.IsSpellKnown.
                    is_known = C_SpellBook.IsSpellInSpellBook(spell_id, Enum.SpellBookSpellBank.Player, false)
                    spell_icon = GetSpellTexture(spell_id)
                end

            if is_known then
                local spellButton = tabButton:CreateButton(label, function()
                    local key = target.key
                    local command = "Spell " .. bound_name
                    local targetSlot = target.slot

                    if targetSlot ~= nil then
                        if addon:IsRetailActionMutationBlocked() then
                            addon:WarnRetailActionMutationBlockedOnce()
                            return
                        end

                        pickup_spellbook_entry(spell)
                        PlaceAction(targetSlot)
                        ClearCursor()
                        print("KeyUI: Bound |cffa335ee" .. printed_name .. "|r to |cffff8000" .. key .. "|r (" .. target.binding_name .. ")")
                    else
                        if not set_binding_and_save(key, command) then
                            return
                        end
                        print("KeyUI: Bound |cffa335ee" .. printed_name .. "|r to |cffff8000" .. key .. "|r")
                    end
                end)

                -- Add icon via initializer
                if spell_icon then
                    spellButton:AddInitializer(function(button, description, menu)
                        local iconTexture = button:AttachTexture()
                        iconTexture:SetSize(16, 16)
                        iconTexture:SetPoint("LEFT", button, "LEFT", 4, 0)
                        iconTexture:SetTexture(spell_icon)

                        if button.fontString then
                            button.fontString:ClearAllPoints()
                            button.fontString:SetPoint("LEFT", iconTexture, "RIGHT", 4, 0)
                        end
                    end)
                end
            end
            end  -- Close the new 'if spell_id then' block
        end
    end

    -- Assisted Combat (Single-Button Assistant) entry at the bottom of the spells menu.
    -- Show this when the runtime explicitly reports availability.
    if API_COMPAT.has_assisted_combat and C_AssistedCombat.IsAvailable()
        and C_ActionBar and C_ActionBar.FindAssistedCombatActionButtons then
        local acSpellID = C_AssistedCombat.GetActionSpell()
        local acIcon = acSpellID and C_Spell.GetSpellTexture(acSpellID)

        local acButton = parentMenu:CreateButton(_G["ASSISTED_COMBAT_ROTATION"] or "Assisted Combat", function()
            local key = target.key

            if target.shown_slot ~= nil then
                if addon:IsRetailActionMutationBlocked() then
                    addon:WarnRetailActionMutationBlockedOnce()
                    return
                end

                -- Copy the Assisted Combat action from an existing slot to the target slot
                local acSlots = C_ActionBar.FindAssistedCombatActionButtons()
                if acSlots and #acSlots > 0 then
                    PickupAction(acSlots[1])
                    PlaceAction(target.shown_slot)
                    ClearCursor()
                    local acName = _G["ASSISTED_COMBAT_ROTATION"] or "Assisted Combat"
                    print("KeyUI: Bound |cffa335ee" .. acName .. "|r to |cffff8000" .. key .. "|r")
                end
            else
                local acName = _G["ASSISTED_COMBAT_ROTATION"] or "Assisted Combat"
                print("KeyUI: " .. acName .. " can only be bound to action bar slots.")
                print("KeyUI: Right-click on an action bar button (ACTIONBUTTON1-12 etc.), not on unbound keys.")
            end
        end)

        if acIcon then
            acButton:AddInitializer(function(button, description, menu)
                local iconTexture = button:AttachTexture()
                iconTexture:SetSize(16, 16)
                iconTexture:SetPoint("LEFT", button, "LEFT", 4, 0)
                iconTexture:SetTexture(acIcon)

                if button.fontString then
                    button.fontString:ClearAllPoints()
                    button.fontString:SetPoint("LEFT", iconTexture, "RIGHT", 4, 0)
                end
            end)
        end
    end
end

-- Helper function: Build macros submenu
-- 12.0 moved the macro limits out of the global namespace into Constants.MacroConsts.
-- The literals are the long-standing Blizzard values, used when neither source exists.
local function macro_limits()
    local consts = Constants and Constants.MacroConsts
    local account_max = (consts and consts.MAX_ACCOUNT_MACROS) or _G.MAX_ACCOUNT_MACROS or 120
    local character_max = (consts and consts.MAX_CHARACTER_MACROS) or _G.MAX_CHARACTER_MACROS or 18
    return account_max, character_max
end

local function build_macros_submenu(parentMenu, target)
    local account_macro_max, character_macro_max = macro_limits()

    -- General Macros (1-account_macro_max)
    local generalMacroMenu = parentMenu:CreateButton("General Macro")
    for i = 1, account_macro_max do
        local macro_index = i
        local title, icon, _ = GetMacroInfo(macro_index)
        if title then
            local macroButton = generalMacroMenu:CreateButton(title, function()
                local actionSlot = target.slot
                local key = target.key
                local command = "Macro " .. title

                if actionSlot then
                    if addon:IsRetailActionMutationBlocked() then
                        addon:WarnRetailActionMutationBlockedOnce()
                        return
                    end

                    PickupMacro(macro_index)
                    PlaceAction(actionSlot)
                    ClearCursor()
                    print("KeyUI: Bound Macro |cffa335ee" .. title .. "|r to |cffff8000" .. key .. "|r (" .. target.binding_name .. ")")
                else
                    if not set_binding_and_save(key, command) then
                        return
                    end
                    print("KeyUI: Bound Macro |cffa335ee" .. title .. "|r to |cffff8000" .. key .. "|r")
                end
            end)

            -- Add icon if available
            if icon then
                macroButton:AddInitializer(function(button, description, menu)
                    local iconTexture = button:AttachTexture()
                    iconTexture:SetSize(16, 16)
                    iconTexture:SetPoint("LEFT", button, "LEFT", 4, 0)
                    iconTexture:SetTexture(icon)

                    if button.fontString then
                        button.fontString:ClearAllPoints()
                        button.fontString:SetPoint("LEFT", iconTexture, "RIGHT", 4, 0)
                    end
                end)
            end
        end
    end

    -- Player Macros (account_macro_max+1 to account_macro_max+character_macro_max)
    local playerMacroMenu = parentMenu:CreateButton("Player Macro")
    for i = account_macro_max + 1, account_macro_max + character_macro_max do
        local macro_index = i
        local title, icon, _ = GetMacroInfo(macro_index)
        if title then
            local macroButton = playerMacroMenu:CreateButton(title, function()
                local actionSlot = target.slot
                local key = target.key
                local command = "Macro " .. title

                if actionSlot then
                    if addon:IsRetailActionMutationBlocked() then
                        addon:WarnRetailActionMutationBlockedOnce()
                        return
                    end

                    PickupMacro(macro_index)
                    PlaceAction(actionSlot)
                    ClearCursor()
                    print("KeyUI: Bound Macro |cffa335ee" .. title .. "|r to |cffff8000" .. key .. "|r (" .. target.binding_name .. ")")
                else
                    if not set_binding_and_save(key, command) then
                        return
                    end
                    print("KeyUI: Bound macro |cffa335ee" .. title .. "|r to |cffff8000" .. key .. "|r")
                end
            end)

            if icon then
                macroButton:AddInitializer(function(button, description, menu)
                    local iconTexture = button:AttachTexture()
                    iconTexture:SetSize(16, 16)
                    iconTexture:SetPoint("LEFT", button, "LEFT", 4, 0)
                    iconTexture:SetTexture(icon)

                    if button.fontString then
                        button.fontString:ClearAllPoints()
                        button.fontString:SetPoint("LEFT", iconTexture, "RIGHT", 4, 0)
                    end
                end)
            end
        end
    end
end

-- Walking all ~300 GetNumBindings() entries and allocating a table per binding is too
-- much to redo every time the context menu opens. The set only moves on UPDATE_BINDINGS.
local interface_bindings

function addon:InvalidateInterfaceBindings()
    interface_bindings = nil
end

-- The menu label for a binding or category name: the global string the name points to, or
-- the name itself. Blizzard's categories name a global string (BINDING_HEADER_MOVEMENT), but
-- an addon may name its category anything, its own global table included; a table as menu
-- text makes Blizzard's menu warn "bad argument #1 to 'SetTextToFit'" (issue #86).
local function global_label(global_name, fallback)
    local label = _G[global_name]
    if type(label) == "string" and label ~= "" then
        return label
    end
    return fallback
end

local function enumerate_interface_bindings()
    if interface_bindings then
        return interface_bindings
    end

    local categories = {}       -- { [categoryKey] = { {command, readableName}, ... } }
    local category_order = {}   -- preserve WoW's category order
    local category_labels = {}  -- { [categoryKey] = menu label }

    for i = 1, GetNumBindings() do
        local command, category = GetBinding(i)
        if command and category
            and not command:find("HEADER_BLANK") and not category:find("HEADER_BLANK")
            and not command:find("^PREFACE_") then
            if not categories[category] then
                categories[category] = {}
                table.insert(category_order, category)
                category_labels[category] = global_label(category, category)
            end
            local readable = global_label("BINDING_NAME_" .. command, command)
            table.insert(categories[category], { command, readable })
        end
    end

    interface_bindings = { categories = categories, order = category_order, labels = category_labels }
    return interface_bindings
end

-- Helper function: Build interface bindings submenu
local function build_interface_bindings_submenu(parentMenu, target)
    local enumerated = enumerate_interface_bindings()

    for _, category in ipairs(enumerated.order) do
        local categoryMenu = parentMenu:CreateButton(enumerated.labels[category])

        for _, binding in ipairs(enumerated.categories[category]) do
            local binding_name = binding[1]
            local binding_readable = binding[2]

            categoryMenu:CreateButton(binding_readable, function()
                local key = target.key
                if not set_binding_and_save(key, binding_name) then
                    return
                end
                print("KeyUI: Bound |cffa335ee" .. binding_readable .. "|r to |cffff8000" .. key .. "|r")
            end)
        end
    end
end

-- Main context menu generator for MenuUtil
function addon.context_menu_generator(owner, rootDescription)
    -- Display-only keys get no assignment menu at all. KeyUI binds through the
    -- global SetBinding, so offering "assign a spell" on BUTTON1 would hand the
    -- player a way to hijack their own left click. Say why instead of showing a
    -- menu that silently does nothing.
    local clicked = addon.current_clicked_key
    if addon.display_only_keys[clicked.raw_key or ""] then
        rootDescription:CreateTitle(clicked.raw_key)
        local note = rootDescription:CreateButton("Display only", function() end)
        note:SetEnabled(false)
        return
    end

    -- What the entries act on, settled now: with Shift held for the right-click and let go
    -- before the entry is picked, the key shows its plain layer again by then.
    local target = {
        key = addon.current_modifier_string .. (clicked.raw_key or ""),
        shown_slot = addon.current_slot,
        slot = addon.current_slot or addon.action_slot_mapping[clicked.binding],
        binding_name = clicked.readable_binding:GetText() or "",
    }

    -- Spells submenu
    local spellsMenu = rootDescription:CreateButton(_G["SPELLS"] or "Spells")
    build_spells_submenu(spellsMenu, target)

    -- Macros submenu
    local macrosMenu = rootDescription:CreateButton(_G["MACRO"])
    build_macros_submenu(macrosMenu, target)

    -- Interface Bindings submenu
    local uiBindMenu = rootDescription:CreateButton(_G["INTERFACE_LABEL"])
    build_interface_bindings_submenu(uiBindMenu, target)

    -- Unbind action (direct button)
    rootDescription:CreateButton(_G["UNBIND"], function()
        if clicked.raw_key ~= "" then
            if not set_binding_and_save(target.key) then
                return
            end
            print("KeyUI: Unbound key |cffff8000" .. target.key .. "|r")
        end
    end)
end

-- Event frame to handle all relevant events
local eventFrame = CreateFrame("Frame")
local function reset_pending_updates()
    addon.pending = {
        bindings = false,
        layout = false,
        keys = false,
        spellbook = false,
        tooltip = false,
        cooldowns = false,
        usable = false,
        counts = false,
        flash = false,
        equipped = false,
        petautocast = false,
        assist_overlay = false,
        icons = false,
        slot_changes = {},
    }
end

reset_pending_updates()
addon.flush_scheduled = false

local function mark_pending(flag)
    addon.pending[flag] = true
end

local function mark_slot_changed(slot)
    if type(slot) == "number" then
        addon.pending.slot_changes[slot] = true
    end
    mark_pending("keys")
end

local function has_ambiguous_slot_mappings()
    local loaded = addon.loaded_integrations or {}
    return loaded.Dominos or loaded.Bartender4 or loaded.ElvUI
end

local flush_pending_updates
local function schedule_flush()
    if addon.flush_scheduled then
        return
    end

    addon.flush_scheduled = true
    if C_Timer and C_Timer.After then
        C_Timer.After(0, flush_pending_updates)
    else
        flush_pending_updates()
    end
end

flush_pending_updates = function()
    addon.flush_scheduled = false

    local pending = addon.pending
    local should_refresh_layouts = pending.layout
    local should_refresh_bindings = pending.bindings
    local should_refresh_icons = pending.icons
    local should_refresh_keys = pending.keys
    local should_refresh_tooltip = pending.tooltip
    local should_reload_spellbook = pending.spellbook
    local should_refresh_cooldowns = pending.cooldowns
    local should_refresh_usable = pending.usable
    local should_refresh_counts = pending.counts
    local should_refresh_flash = pending.flash
    local should_refresh_equipped = pending.equipped
    local should_refresh_petautocast = pending.petautocast
    local should_refresh_assist_overlays = pending.assist_overlay
    local pending_slot_changes = pending.slot_changes

    reset_pending_updates()

    -- Avoid expensive spellbook rebuilds while closed unless we do not have any cache yet.
    if should_reload_spellbook and (addon.open or not addon.spells or next(addon.spells) == nil) then
        addon:load_spellbook()
    end

    if not addon.open then
        return
    end

    if should_refresh_layouts then
        addon:refresh_layouts()
    else
        -- A full refresh_keys covers bindings and icons as well; the cheaper passes below
        -- only run when it did not happen.
        local did_full_refresh = false
        if should_refresh_keys then
            local did_partial_refresh = false
            if pending_slot_changes and next(pending_slot_changes) and not has_ambiguous_slot_mappings() then
                did_partial_refresh = addon:refresh_keys_for_slots(pending_slot_changes)
            end
            if not did_partial_refresh then
                addon:refresh_keys()
                did_full_refresh = true
            end
            -- A slot that filled or emptied can change another modifier layer's
            -- attributes even when no key on screen shows that slot right now.
            addon:MarkSecureAttributesDirty()
        end

        if should_refresh_bindings and not did_full_refresh then
            if addon:refresh_changed_bindings() > 0 and addon.current_hovered_button then
                should_refresh_tooltip = true
            end
            -- Any layer may have changed, not just the one on screen.
            addon:MarkSecureAttributesDirty()
        end

        if should_refresh_icons and not did_full_refresh then
            if addon:refresh_icons() > 0 and addon.current_hovered_button then
                should_refresh_tooltip = true
            end
        end
    end

    if should_refresh_cooldowns then
        addon:refresh_cooldowns()
    end

    if should_refresh_usable then
        addon:refresh_usable()
    end

    if should_refresh_counts then
        addon:refresh_counts()
    end

    if should_refresh_cooldowns then
        addon:refresh_charge_cooldowns()
        addon:refresh_loc_cooldowns()
    end

    if should_refresh_flash then
        addon:refresh_flash()
    end

    if should_refresh_equipped then
        addon:refresh_equipped()
    end

    if should_refresh_petautocast then
        addon:refresh_pet_autocast()
    end

    if should_refresh_assist_overlays then
        addon:refresh_assist_overlays()
    end

    if should_refresh_tooltip and addon.current_hovered_button then
        addon:button_mouse_over(addon.current_hovered_button)
    end
end

-- Range indicator polling (0.1 s throttle, mirrors Blizzard Classic approach).
-- The frame stays hidden while KeyUI is closed so the handler is not called every
-- frame for a session in which the player never opens the addon; addon:show_frames
-- turns it back on.
do
    local t = 0
    local f = CreateFrame("Frame")
    f:Hide()
    addon.range_poll_frame = f
    f:SetScript("OnUpdate", function(self, elapsed)
        if not addon.open then
            self:Hide()
            return
        end
        t = t + elapsed
        if t >= 0.1 then
            t = 0
            addon:refresh_range()
        end
    end)
end

-- Events KeyUI needs whether or not it is open: start-up, integrations loading, combat
-- transitions (deferred hides, ESC handling, the secure attribute sync, hiding for the
-- fight and coming back) and binding
-- changes (the binding info cache must never go stale, open or not).
local permanent_events = {
    "PLAYER_LOGIN",
    "PLAYER_LOGOUT",
    "ADDON_LOADED",
    "PLAYER_REGEN_ENABLED",
    "PLAYER_REGEN_DISABLED",
    "UPDATE_BINDINGS",
    "BINDINGS_LOADED", -- skipped by compat.register_event where the client lacks it
}

-- Events that only matter for keys on screen. They are registered while KeyUI is open
-- and dropped while it is closed -- by default that includes every fight, since KeyUI
-- closes or hides when combat starts -- so a closed KeyUI costs nothing per event.
-- `unit` entries go through RegisterUnitEvent.
local open_only_events = {
    { "UPDATE_BONUS_ACTIONBAR" },
    { "ACTIONBAR_PAGE_CHANGED" },
    { "ACTIVE_TALENT_GROUP_CHANGED" },
    { "SPELLS_CHANGED" },
    { "MODIFIER_STATE_CHANGED" },
    { "ACTIONBAR_SLOT_CHANGED" },
    { "ACTIONBAR_UPDATE_STATE" },
    { "UPDATE_SHAPESHIFT_FORM" },
    { "UPDATE_SHAPESHIFT_FORMS" },
    { "UPDATE_SHAPESHIFT_USABLE" },
    { "UPDATE_SHAPESHIFT_COOLDOWN" },
    { "ACTIONBAR_UPDATE_USABLE" },
    { "SPELL_UPDATE_COOLDOWN" },
    { "SPELL_UPDATE_CHARGES" },
    { "SPELL_UPDATE_ICON" },
    { "UPDATE_MACROS" },
    { "PET_BAR_UPDATE" },
    { "PET_BAR_UPDATE_COOLDOWN" },
    { "PET_BAR_UPDATE_USABLE" },
    { "UNIT_PET", "player" },
    { "UPDATE_VEHICLE_ACTIONBAR" },
    -- auto-attack flash
    { "PLAYER_ENTER_COMBAT" },
    { "PLAYER_LEAVE_COMBAT" },
    { "START_AUTOREPEAT_SPELL" },
    { "STOP_AUTOREPEAT_SPELL" },
    -- equipped border
    { "UNIT_INVENTORY_CHANGED", "player" },
    { "UPDATE_INVENTORY_ALERTS" },
    -- loss-of-control cooldown
    { "LOSS_OF_CONTROL_ADDED" },
    { "LOSS_OF_CONTROL_UPDATE" },
    -- proc glow
    { "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW" },
    { "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" },
}

for _, event_name in ipairs(permanent_events) do
    addon.compat.register_event(eventFrame, event_name)
end

local open_events_registered = {}

local function register_open_events()
    for _, spec in ipairs(open_only_events) do
        local event_name = spec[1]
        if not open_events_registered[event_name]
            and addon.compat.register_event(eventFrame, event_name, spec[2]) then
            open_events_registered[event_name] = true
        end
    end
end

local function unregister_open_events()
    for event_name in pairs(open_events_registered) do
        eventFrame:UnregisterEvent(event_name)
    end
    wipe(open_events_registered)
end

local function hide_all_proc_glows()
    for _, collection in ipairs({ addon.keys_keyboard, addon.keys_mouse, addon.keys_controller }) do
        for i = 1, #collection do
            addon:HideButtonProcGlow(collection[i])
        end
    end
end

-- Held modifiers are tracked through MODIFIER_STATE_CHANGED, which a closed KeyUI does
-- not hear. Read them again on opening, as that handler would have left them.
local function sync_modifiers_from_keyboard()
    if keyui_settings.listen_to_modifier ~= true then
        return
    end
    if addon.alt_checkbox or addon.ctrl_checkbox or addon.shift_checkbox then
        return
    end

    addon.modif.ALT = IsAltKeyDown() and true or false
    addon.modif.CTRL = IsControlKeyDown() and true or false
    addon.modif.SHIFT = IsShiftKeyDown() and true or false

    local controls = addon.controls_frame
    if controls then
        if controls.alt_cb then controls.alt_cb:SetChecked(addon.modif.ALT) end
        if controls.ctrl_cb then controls.ctrl_cb:SetChecked(addon.modif.CTRL) end
        if controls.shift_cb then controls.shift_cb:SetChecked(addon.modif.SHIFT) end
    end

    addon:update_modifier_string()
end

-- Called by addon:set_open on every open/close transition.
function addon:on_open_state_changed(is_open)
    if is_open then
        register_open_events()
        -- Nothing tracked these while closed.
        addon.bonusbar_offset = GetBonusBarOffset()
        addon.current_actionbar_page = GetActionBarPage()
        sync_modifiers_from_keyboard()
        if addon.flash_frame then
            addon.flash_frame:Show()
        end
    else
        unregister_open_events()
        -- SPELL_ACTIVATION_OVERLAY_GLOW_HIDE no longer arrives, so a glow shown now
        -- would still be up when KeyUI opens again.
        hide_all_proc_glows()
    end
end

-- Shared event handler function
eventFrame:SetScript("OnEvent", function(self, event, ...)
    addon:RecordPerformanceEvent(event)

    if event == "PLAYER_LOGIN" then
        refresh_loaded_integrations()
        initialize_keybind_patterns()

        addon.bonusbar_offset = GetBonusBarOffset()
        addon.current_actionbar_page = GetActionBarPage()

        if not addon.spells or next(addon.spells) == nil then
            addon:load_spellbook()
        end
        return
    end

    if event == "ADDON_LOADED" then
        local loaded_addon_name = ...
        if loaded_addon_name and addon_pattern_registry[loaded_addon_name] then
            addon.loaded_integrations[loaded_addon_name] = true
            register_addon_patterns(loaded_addon_name)
            if addon.open then
                mark_pending("layout")
                schedule_flush()
            end
        end
        return
    end

    if event == "UPDATE_BINDINGS" or event == "BINDINGS_LOADED" then
        -- Drop the caches right away, not in the deferred flush, so nothing reads a
        -- binding that has just changed.
        addon:InvalidateInterfaceBindings()
        invalidate_binding_caches()
        if not addon.open then
            return
        end
        -- No key moves when a binding changes: redraw the keys whose binding differs,
        -- which -- unlike refresh_layouts -- also works during combat.
        mark_pending("bindings")
        schedule_flush()
        return
    end

    if event == "PLAYER_REGEN_ENABLED" then
        addon.in_combat = false
        addon.retail_action_block_warned_this_combat = false
        addon.combat_block_warned_this_combat = false
        addon.combat_hide_hint_shown = false
        -- Restore ESC close now that Hide() is permitted again
        addon:ApplyEscClose()
        -- Process frames that were deferred because Hide() is blocked during combat
        if addon.combat_hide_queue then
            for frame in pairs(addon.combat_hide_queue) do
                frame:Hide()
            end
            addon.combat_hide_queue = nil
        end
        addon:FlushDeferredUiUpdates()
        -- Attributes the fight left stale (pages, forms, layers) can be written again.
        addon:SyncSecureAttributes()
        if addon.open then
            mark_pending("assist_overlay")
            schedule_flush()
            if keyui_settings.show_keypress_highlight then
                addon:enable_keypress_input()
            end
        end
        if addon.suspension then
            if addon.suspension.held and not addon:GetEditedDevice() then
                -- Held back and nothing to keep: that is a closed KeyUI.
                addon:DropSuspension()
            else
                addon:Resume()
            end
        end
        return
    end

    if event == "PLAYER_REGEN_DISABLED" then
        addon.in_combat = true
        addon.retail_action_block_warned_this_combat = false
        addon.combat_block_warned_this_combat = false
        -- Withdraw from UISpecialFrames so an ESC press does not trigger a blocked Hide()
        addon:ApplyEscClose()
        addon:disable_keypress_input()
        -- A key hovered in edit mode takes keyboard input, and OnLeave cannot switch that
        -- off once lockdown has begun. Switch every key off while that is still allowed
        -- (addon.in_combat is already set, so the hovered key is not spared).
        addon:ReleaseKeyCapture()
        -- Nor can a drag be ended once lockdown has begun.
        addon:StopAllFrameDrags()
        local combat_mode = addon:GetCombatMode()
        if addon.suspension then
            -- Hidden already and not back yet (the delay after the last fight): this
            -- fight keeps it away as well.
            addon:Suspend()
        elseif addon.open and combat_mode == "stay" then
            -- Lockdown begins once this event has been handled (the hides below rely on
            -- that as well), so this is the last moment to write anything still
            -- pending. SyncSecureAttributes checks InCombatLockdown itself.
            addon:SyncSecureAttributes()
            addon:refresh_assist_overlays()
        elseif addon.open then
            -- "hide" takes KeyUI off the screen until PLAYER_REGEN_ENABLED resumes it.
            -- When that cannot be done any more it closes, like "close".
            if not (combat_mode == "hide" and addon:Suspend()) then
                addon:hide_all_frames()
            end
        end
        return
    end

    if event == "PLAYER_LOGOUT" then
        addon:save_keyboard_position()
        addon:save_mouse_position()
        addon:save_controller_position()
        return
    end

    -- Everything below is registered only while KeyUI is open.

    if event == "MODIFIER_STATE_CHANGED" then
        local key, state = ...

        if addon.keyboard_locked ~= false and addon.mouse_locked ~= false and addon.controller_locked ~= false then
            if keyui_settings.listen_to_modifier == true then
                if addon.alt_checkbox == false and addon.ctrl_checkbox == false and addon.shift_checkbox == false then
                    if state == 1 then
                        handle_key_press(key)
                    else
                        handle_key_release(key)
                    end

                    if addon.current_hovered_button then
                        mark_pending("tooltip")
                    end

                    if addon.current_pushed_button then
                        addon.current_pushed_button:Hide()
                    end
                end
            end
        end
        -- Modifier changes the active slot → equipped border may need to update.
        mark_pending("equipped")
        schedule_flush()
        return
    end

    if event == "UPDATE_BONUS_ACTIONBAR" then
        addon.bonusbar_offset = GetBonusBarOffset()
        mark_pending("keys")
    elseif event == "ACTIONBAR_PAGE_CHANGED" then
        addon.current_actionbar_page = GetActionBarPage()
        mark_pending("keys")
    elseif event == "ACTIONBAR_SLOT_CHANGED" then
        mark_slot_changed(...)
        mark_pending("equipped")
    elseif event == "ACTIVE_TALENT_GROUP_CHANGED" then
        -- A spec swap rebinds nothing and moves no key; slots and spells are what change.
        mark_pending("keys")
        mark_pending("spellbook")
    elseif event == "SPELLS_CHANGED" then
        mark_pending("spellbook")
        mark_pending("keys")
    elseif event == "UPDATE_MACROS" then
        -- Name and icon of keys bound straight to a macro ("Macro <name>").
        mark_pending("keys")
    elseif event == "UNIT_PET" then
        -- Registered for "player" only.
        mark_pending("keys")
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        mark_pending("cooldowns")
    elseif event == "SPELL_UPDATE_CHARGES" then
        mark_pending("cooldowns")
        mark_pending("counts")
    elseif event == "ACTIONBAR_UPDATE_USABLE" then
        mark_pending("usable")
    -- State events. These fire many times a second in combat and change no binding and
    -- no slot, so they get the matching cheap pass instead of a set_key on every key.
    -- Blizzard's own buttons do the same (ActionButton.lua: UpdateState on
    -- ACTIONBAR_UPDATE_STATE; StanceBar.lua and PetActionBar.lua: cooldowns only).
    elseif event == "ACTIONBAR_UPDATE_STATE" then
        -- Current/auto-repeat state drives the attack flash; macro icons follow it too.
        mark_pending("flash")
        mark_pending("icons")
    elseif event == "UPDATE_SHAPESHIFT_FORM" or event == "SPELL_UPDATE_ICON" then
        -- Attack and form icons change with the form; the page change that may come
        -- with it arrives as UPDATE_BONUS_ACTIONBAR.
        mark_pending("icons")
    elseif event == "UPDATE_SHAPESHIFT_USABLE" or event == "PET_BAR_UPDATE_USABLE" then
        mark_pending("usable")
    elseif event == "UPDATE_SHAPESHIFT_COOLDOWN" or event == "PET_BAR_UPDATE_COOLDOWN" then
        mark_pending("cooldowns")
    elseif event == "UPDATE_SHAPESHIFT_FORMS" or event == "UPDATE_VEHICLE_ACTIONBAR" or event == "PET_BAR_UPDATE" then
        -- Forms learned, vehicle bar swapped, pet bar rebuilt: what the keys show changes.
        mark_pending("keys")
        mark_pending("usable")
        if event == "PET_BAR_UPDATE" then mark_pending("petautocast") end
    elseif event == "PLAYER_ENTER_COMBAT" or event == "PLAYER_LEAVE_COMBAT"
        or event == "START_AUTOREPEAT_SPELL" or event == "STOP_AUTOREPEAT_SPELL" then
        mark_pending("flash")
    elseif event == "UNIT_INVENTORY_CHANGED" or event == "UPDATE_INVENTORY_ALERTS" then
        mark_pending("equipped")
    elseif event == "LOSS_OF_CONTROL_ADDED" or event == "LOSS_OF_CONTROL_UPDATE" then
        mark_pending("cooldowns")
    elseif event == "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW" then
        local spellID = ...
        if spellID then
            addon:HandleProcGlowShow(spellID)
        end
        return
    elseif event == "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" then
        local spellID = ...
        if spellID then
            addon:HandleProcGlowHide(spellID)
        end
        return
    else
        return
    end

    schedule_flush()
end)

-- /keyui report ----------------------------------------------------------------
-- One copyable line describing what KeyUI sees right now, so that a tester's "the keys
-- are empty or wrong" comes with the facts: client, state, and per bound key its
-- binding, slot, whether the slot holds an action, whether the icon shows and which
-- slot a plain left-click uses. Single line on purpose: the popup's edit box is
-- single-line.

local MAX_REPORT_LENGTH = 20000

-- The slot a plain left-click would use, read the way the secure template reads it.
local function report_click_slot(button)
    if not SecureButton_GetModifiedAttribute then
        return "?"
    end
    if SecureButton_GetModifiedAttribute(button, "type", "LeftButton") ~= "action" then
        return "-"
    end
    return tostring(SecureButton_GetModifiedAttribute(button, "action", "LeftButton") or 1)
end

-- Who takes key input: "capture" counts the keys that do (each swallows keypresses), and
-- "keypress" tells whether the keypress-highlight frame listens (it passes them on).
local function report_key_input()
    local capture = 0
    for _, keys in ipairs({ addon.keys_keyboard, addon.keys_mouse, addon.keys_controller }) do
        for i = 1, #(keys or {}) do
            local button = keys[i]
            if button.IsKeyboardEnabled and button:IsKeyboardEnabled() then
                capture = capture + 1
            end
        end
    end
    local frame = addon.keypress_frame
    local keypress = frame and frame:IsShown() and frame:IsKeyboardEnabled() and "on" or "off"
    return ("capture=%d keypress=%s"):format(capture, keypress)
end

-- "mouseover" is the client's Mouseover Cast option; "routed" counts the keys bound to a
-- spell that KeyUI sends through its button so they follow it (MouseoverCast.lua).
local function report_mouseover_cast()
    local routed = 0
    for _ in pairs(addon.GetMouseoverCastOverrides and addon:GetMouseoverCastOverrides() or {}) do
        routed = routed + 1
    end
    local enabled = C_CVar.GetCVarBool("enableMouseoverCast") and "on" or "off"
    return ("mouseover=%s routed=%d%s"):format(enabled, routed,
        addon.mouseover_cast_pending and " pending" or "")
end

local function report_device(tag, keys, visible, current_layouts)
    local layout_name = type(current_layouts) == "table" and next(current_layouts) or nil
    local entries, unbound = {}, 0
    for i = 1, #keys do
        local button = keys[i]
        local binding = button.binding or ""
        local icon_shown = button.icon and button.icon:IsShown() and button.icon:GetTexture() ~= nil
        if binding == "" and not icon_shown then
            unbound = unbound + 1
        else
            local slot = button.active_slot or button.slot
            entries[#entries + 1] = ("%s=%s s%s H%s I%s C%s"):format(
                button.raw_key or "?", binding ~= "" and binding or "(clique/other)",
                tostring(slot or "-"),
                slot and (HasAction(slot) and "+" or "-") or ".",
                icon_shown and "+" or "-",
                report_click_slot(button))
        end
    end
    return ("%s[%s %s keys=%d unbound=%d]: %s"):format(tag, tostring(layout_name or "-"),
        visible and "shown" or "hidden", #keys, unbound, table.concat(entries, "; "))
end

function addon:BuildDiagnosticReport()
    local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("KeyUI", "Version") or "?"
    local game_version, game_build = GetBuildInfo()

    local integrations = {}
    for name, loaded in pairs(addon.loaded_integrations or {}) do
        if loaded then integrations[#integrations + 1] = name end
    end
    table.sort(integrations)

    local open_event_count = 0
    for _ in pairs(open_events_registered) do
        open_event_count = open_event_count + 1
    end

    local parts = {
        ("KeyUI %s on %s %s.%s"):format(tostring(version), addon.VERSION.string,
            tostring(game_version), tostring(game_build)),
        ("open=%s events=%d lockdown=%s mods=%s page=%s bonus=%s detect=%s per_layer=%s"):format(
            tostring(addon.open), open_event_count, tostring(InCombatLockdown()),
            addon.current_modifier_string ~= "" and addon.current_modifier_string or "-",
            tostring(addon.current_actionbar_page), tostring(addon.bonusbar_offset),
            tostring(keyui_settings.listen_to_modifier), tostring(addon:UsesPerLayerSecureAttributes())),
        report_key_input(),
        report_mouseover_cast(),
        "addons=" .. (#integrations > 0 and table.concat(integrations, ",") or "-"),
        report_device("kb", addon.keys_keyboard, addon.is_keyboard_visible == true,
            keyui_settings.layout_current_keyboard),
        report_device("mouse", addon.keys_mouse, addon.is_mouse_visible == true,
            keyui_settings.layout_current_mouse),
        report_device("pad", addon.keys_controller, addon.is_controller_visible == true,
            keyui_settings.layout_current_controller),
    }

    -- Only while suspended, so the report of an open or closed KeyUI reads as before.
    local suspension = addon.suspension
    if suspension then
        table.insert(parts, 3, ("suspended=%s held=%s edit=%s"):format(
            suspension.in_combat and "combat" or "-", tostring(suspension.held == true),
            tostring(addon:GetEditedDevice())))
    end

    local report = table.concat(parts, " | ")
    if #report > MAX_REPORT_LENGTH then
        report = report:sub(1, MAX_REPORT_LENGTH) .. " ...(cut)"
    end
    return report
end

StaticPopupDialogs["KEYUI_REPORT"] = {
    text = "KeyUI report: press Ctrl+A, then Ctrl+C, and send the text.",
    button1 = CLOSE,
    hasEditBox = true,
    -- Popups are pooled and keep the last dialog's letter limit (Blizzard's own use 24
    -- or 32), which would cut the report. 0 means no limit.
    maxLetters = 0,
    editBoxWidth = 350,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self)
        local editBox = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
        if not editBox then
            return
        end
        if editBox.SetMaxLetters then
            editBox:SetMaxLetters(0)
        end
        editBox:SetText(addon:BuildDiagnosticReport())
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

-- /keyui controls: opens (or closes) the Controls window on the first shown device,
-- opening KeyUI first when it is closed.
function addon:ToggleControlsFromCommand()
    if not addon.open then
        -- Opening needs no combat lockdown; see the minimap button.
        if InCombatLockdown() then
            print("KeyUI: Cannot open while in combat.")
            return
        end
        -- Hidden and due back: load() brings KeyUI back as it was, the Controls window
        -- included if it was open. Toggling it on top of that would close it again, or
        -- discard a layout edit that is waiting for its answer.
        local resumed = addon.suspension ~= nil
        addon:load()
        if resumed then
            return
        end
    end

    -- By the frame on screen, not by the show_* setting: a device closed with its Close
    -- tab has no tab in the Controls window (update_tab_visibility).
    local devices = {
        { addon.keyboard_frame, "keyboard" },
        { addon.mouse_image, "mouse" },
        { addon.controller_frame, "controller" },
    }
    for _, device in ipairs(devices) do
        if frame_shown(device[1]) then
            addon:ToggleControlsFrame(device[1], device[2])
            return
        end
    end
    -- No device is shown: load() opened the device selection instead.
end

-- SlashCmdList["KeyUI"] - Registers a command to load the addon.
SLASH_KeyUI1 = "/kui"
SLASH_KeyUI2 = "/keyui"
local function print_keyui_command_help()
    print("KeyUI: /keyui")
    print("KeyUI: /keyui open")
    print("KeyUI: /keyui help")
    print("KeyUI: /keyui options")
    print("KeyUI: /keyui controls")
    print("KeyUI: /keyui perf [on|off|reset]")
    print("KeyUI: /keyui diag [limit]")
    print("KeyUI: /keyui diagreset")
    print("KeyUI: /keyui report")
end

-- /keyui, /keyui open, /keyui toggle. Hidden for a fight, KeyUI cannot be shown now; the
-- command asks for it back afterwards, also when the minimap button had called that off.
local function open_from_command()
    if addon.suspension and InCombatLockdown() then
        if addon.suspension.held then
            addon:SetSuspensionHeld(false)
        else
            print("KeyUI: Will reopen after combat.")
        end
        return
    end
    addon:load()
end

SlashCmdList["KeyUI"] = function(msg)
    local trimmed = type(msg) == "string" and msg:match("^%s*(.-)%s*$") or ""
    if trimmed == "" then
        open_from_command()
        return
    end

    local command, argument = trimmed:match("^(%S+)%s*(.-)%s*$")
    command = command and command:lower() or ""
    argument = argument or ""

    if command == "help" then
        print_keyui_command_help()
        return
    end

    if command == "open" or command == "toggle" then
        open_from_command()
        return
    end

    -- With the frame buttons hidden (frame_buttons = "hidden") these are the way to the
    -- Options panel and the Controls window.
    if command == "options" then
        addon:OpenSettings()
        return
    end

    if command == "controls" then
        addon:ToggleControlsFromCommand()
        return
    end

    if command == "perf" then
        local mode = argument:lower()
        if mode == "on" then
            keyui_settings.performance_debug = true
            addon:ResetPerformanceStats()
            addon:UpdatePerformanceOverlayVisibility()
            print("KeyUI: performance_debug enabled.")
        elseif mode == "off" then
            keyui_settings.performance_debug = false
            addon:UpdatePerformanceOverlayVisibility()
            print("KeyUI: performance_debug disabled.")
        elseif mode == "reset" then
            addon:ResetPerformanceStats()
            addon:UpdatePerformanceOverlayText()
            print("KeyUI: performance stats reset.")
        else
            keyui_settings.performance_debug = not keyui_settings.performance_debug
            addon:UpdatePerformanceOverlayVisibility()
            print(("KeyUI: performance_debug %s."):format(keyui_settings.performance_debug and "enabled" or "disabled"))
        end
        return
    end

    if command == "diag" then
        addon:PrintUnresolvedClickBindings(tonumber(argument) or 15)
        return
    end

    if command == "report" then
        StaticPopup_Show("KEYUI_REPORT")
        return
    end

    if command == "diagreset" then
        addon.unresolved_click_bindings = {}
        print("KeyUI: unresolved CLICK binding diagnostics cleared.")
        return
    end

    print(("KeyUI: Unknown command '%s'."):format(command))
    print_keyui_command_help()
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
