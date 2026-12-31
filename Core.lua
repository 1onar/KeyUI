local _, addon = ...

-- What everything else stands on: the libraries, API_COMPAT and addon.compat, the key
-- pool, the minimap button, opening and closing, and the device frames. The rest of what
-- used to be this file is in Core/, loaded in this order (KeyUI.toc):
--   Combat        combat deferral, frame drags, hiding for a fight
--   FrameChrome   click-through, backgrounds, ESC, frame buttons, arrow menu, modes
--   Profile       serialising, profile and layout import/export, reset, popups
--   Bindings      patterns, action slots, pet bar, forms, bar addons, Clique
--   Overlays      cooldown, usable tint, count, range, Assisted Combat mark
--   Keys          tooltip, key text, labels, the refresh passes
--   Input         pressed keys, modifiers, edit-mode input, drags
--   ContextMenu   spellbook cache, the right-click menu of a key
--   Events        pending updates, the event handler
--   Diagnostics   performance overlay, /keyui report, slash commands
-- A local of one file that another needs goes through addon.internal: the file that owns
-- it sets internal.<name> at its end, a file that loads later reads it at its top.
local internal = addon.internal

-- Initialize libraries
local LibDBIcon = LibStub("LibDBIcon-1.0", true)
local LDB = LibStub("LibDataBroker-1.1")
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

local function frame_shown(frame)
    return frame ~= nil and frame:IsShown()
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

-- For the files of Core/.
internal.HasAction = HasAction
internal.GetActionTexture = GetActionTexture
internal.GetActionBarPage = GetActionBarPage
internal.GetBonusBarOffset = GetBonusBarOffset
internal.get_perf_timestamp = get_perf_timestamp
internal.hide_widget = hide_widget
internal.is_in_combat_lockdown = is_in_combat_lockdown
internal.frame_shown = frame_shown
