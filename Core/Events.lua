local _, addon = ...

-- Events: what is pending, the flush that works it off once per frame, the range poll and
-- the event handler.

local internal = addon.internal
local GetActionBarPage = internal.GetActionBarPage
local GetBonusBarOffset = internal.GetBonusBarOffset
local invalidate_binding_caches = internal.invalidate_binding_caches
local addon_pattern_registry = internal.addon_pattern_registry
local refresh_loaded_integrations = internal.refresh_loaded_integrations
local register_addon_patterns = internal.register_addon_patterns
local initialize_keybind_patterns = internal.initialize_keybind_patterns
local handle_key_press = internal.handle_key_press
local handle_key_release = internal.handle_key_release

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

-- For the other files of Core/.
internal.open_events_registered = open_events_registered
