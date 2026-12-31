local _, addon = ...

-- What a key shows about its action besides the icon: cooldown, usable tint, count, range
-- and the Assisted Combat mark. Charges, loss of control, flash, procs and auto-cast are in
-- Frames/ActionButton.lua.

local API_COMPAT = addon.api_compat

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
