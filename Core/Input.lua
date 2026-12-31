local _, addon = ...

-- Input: the pressed-key highlight, held modifiers, renaming a key in edit mode, dragging
-- actions and keys.

local internal = addon.internal

-- Shows the pushed texture on the mapped action bar button when hovering a KeyUI button
function addon:show_pushed_texture(slot)
    if not keyui_settings.show_pushed_texture then return end
    if not slot then return end

    local mapped_button = addon.button_texture_mapping[tostring(slot)]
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

local function add_button_to_lookup(button, lookup)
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
    addon:ForEachKey(add_button_to_lookup, true, addon.key_lookup)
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

    -- Hide pushed texture (of the slot the hover lit: addon:CreateKeyButton, OnEnter)
    local adjustedSlot = frame.slot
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

-- The key being dragged, with the anchor and the top left corner it had before the drag.
local drag_origin

local function remember_drag_origin(key)
    drag_origin = nil
    local point, relative, relative_point, x, y = key:GetPoint(1)
    local left, top = key:GetLeft(), key:GetTop()
    if point and relative and left and top then
        drag_origin = {
            key = key, point = point, relative = relative, relative_point = relative_point,
            x = x or 0, y = y or 0, left = left, top = top,
        }
    end
end

-- Hangs the key that was dragged back on the anchor it had, shifted by as far as it was
-- dragged. StartMoving takes a frame off its anchor, and StopMovingOrSizing leaves it
-- anchored to the screen (warcraft.wiki.gg/wiki/API_Frame_StartMoving): without this a
-- dropped key stayed where it was on the screen when its device frame was moved or scaled
-- afterwards. Call it once the drag has been stopped.
function addon:AnchorDraggedKey()
    local origin = drag_origin
    drag_origin = nil
    if not origin then
        return
    end
    local key = origin.key
    local left, top = key:GetLeft(), key:GetTop()
    if not left or not top then
        return
    end
    key:ClearAllPoints()
    key:SetPoint(origin.point, origin.relative, origin.relative_point,
        origin.x + (left - origin.left), origin.y + (top - origin.top))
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
        remember_drag_origin(frame)
        addon:StartFrameDrag(frame)
        addon.is_moving = true -- Add a flag to indicate the frame is being moved
    end
end

function addon:handle_release(frame, button)
    if button == "LeftButton" and addon.is_moving then
        -- Nothing left to stop when combat began during the drag (StopAllFrameDrags).
        addon:StopFrameDrag(frame)
        addon:AnchorDraggedKey()
        addon.is_moving = false -- Reset the flag when the movement is stopped
    end
end

-- For the other files of Core/.
internal.handle_key_press = handle_key_press
internal.handle_key_release = handle_key_release
