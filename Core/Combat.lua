local _, addon = ...

-- Combat: what may not be done during a fight is put off or refused here. Hiding frames,
-- frame drags, hiding KeyUI for a fight and bringing it back, deferred UI updates.

local internal = addon.internal
local hide_widget = internal.hide_widget
local is_in_combat_lockdown = internal.is_in_combat_lockdown
local frame_shown = internal.frame_shown

-- "Retail" in these names means the Mainline client family, Forever included.
function addon:IsRetailActionMutationBlocked()
    return addon.VERSION and addon.VERSION.isModern and is_in_combat_lockdown()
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
