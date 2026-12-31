local _, addon = ...

-- The bare action bar globals are only forwarders to C_ActionBar since 12.0.0, on every
-- client, and vanish with the loadDeprecationFallbacks CVar; see the note in Core.lua.
-- The checks below test them for existence, so without this the proc glow and the
-- attack flash would just stop working.
local HasAction = (C_ActionBar and C_ActionBar.HasAction) or HasAction
local IsAttackAction = (C_ActionBar and C_ActionBar.IsAttackAction) or IsAttackAction
local IsCurrentAction = (C_ActionBar and C_ActionBar.IsCurrentAction) or IsCurrentAction
local IsAutoRepeatAction = (C_ActionBar and C_ActionBar.IsAutoRepeatAction) or IsAutoRepeatAction

-- Whether a cooldown with this start and duration is running. Called through pcall: on
-- Retail and Forever the two may be secret during a fight, and comparing a secret raises.
-- A function of its own rather than a closure at each call, which was made anew for every
-- key on every update.
local function is_running_cooldown(start, duration)
    return start and start > 0 and duration and duration > 0
end

-- The same for a charge that is coming back.
local function is_recharging(charges, maxCharges, start, duration)
    return maxCharges and maxCharges > 1 and charges and charges < maxCharges
        and start and start > 0 and duration and duration > 0
end

-- ============================================================================
-- ActionButton.lua – Shared factory functions for KeyUI secure action buttons
-- ============================================================================
-- All three surfaces (Keyboard, Mouse, Controller) share the same button
-- sub-element factories and update logic defined here.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Sub-element factories
-- ---------------------------------------------------------------------------

-- The main cooldown swipe is addon.CreateCooldownFrame in Core/Overlays.lua.

-- Charge-recharge cooldown: thin edge ring, no swipe, no countdown numbers.
-- Shown while chargeInfo.isActive, matching Blizzard's own ActionButton_ApplyCooldown.
-- No swipe is drawn, so this reads as a spark rather than a second cooldown.
function addon.CreateChargeCooldownFrame(button)
    local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cd:ClearAllPoints()
    cd:SetAllPoints(button.icon)
    cd:SetFrameLevel(button:GetFrameLevel() + 2)
    cd:SetDrawSwipe(false)
    cd:SetDrawEdge(true)
    cd:SetDrawBling(false)
    cd:SetHideCountdownNumbers(true)
    cd:Hide()
    return cd
end

-- Loss-of-Control cooldown: red swipe for stun/fear/silence.
-- Shown on top of the normal cooldown when LoC duration > main cooldown.
function addon.CreateLoCCooldownFrame(button)
    local cd = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
    cd:ClearAllPoints()
    cd:SetAllPoints(button.icon)
    cd:SetFrameLevel(button:GetFrameLevel() + 3)
    cd:SetSwipeColor(0.17, 0, 0, 0.8)
    cd:SetDrawEdge(true)
    cd:SetDrawBling(false)
    cd:SetHideCountdownNumbers(true)
    cd:Hide()
    return cd
end

-- Flash texture: semi-transparent red overlay that blinks during auto-attack.
function addon.CreateFlashTexture(button)
    local tex = button:CreateTexture(nil, "ARTWORK", nil, 1)
    tex:SetAllPoints(button.icon)
    tex:SetColorTexture(1, 0.1, 0.1, 0.4)
    tex:Hide()
    return tex
end

-- Equipped-item border: thin green overlay when an item on this slot is worn.
-- Implemented as a child Frame (FrameLevel+4) so it renders above the cooldown
-- child frames (+1, +2, +3) which otherwise obscure a plain texture on the parent.
function addon.CreateEquippedBorder(button)
    local f = CreateFrame("Frame", nil, button)
    -- Extend 5 px outward beyond the icon on each side; the atlas border texture has
    -- transparent padding before the visible border line so we need extra room.
    f:SetPoint("TOPLEFT",     button.icon, "TOPLEFT",     -5,  5)
    f:SetPoint("BOTTOMRIGHT", button.icon, "BOTTOMRIGHT",  5, -5)
    f:SetFrameLevel(button:GetFrameLevel() + 4)
    local tex = f:CreateTexture(nil, "OVERLAY")
    tex:SetAllPoints()
    addon:SetTexture(tex, "UI-HUD-ActionBar-IconFrame-Border",
        "Interface\\AddOns\\KeyUI\\Media\\Atlas\\CombatAssistantSingleButton",
        {0.707031, 0.886719, 0.462891, 0.506836})
    tex:SetVertexColor(0, 1.0, 0, 0.5)
    f:Hide()
    return f
end

-- Pet auto-cast overlay. Modern clients (Retail, Anniversary, MoP 5.5.4+) use
-- AutoCastOverlayTemplate; Classic Era and MoP 5.5.3 use AutoCastShineTemplate
-- which requires a named frame. Probe C_XMLUtil once (present in all clients)
-- instead of relying on build-range heuristics that break across MoP patches.
local autocast_template_name, autocast_needs_name
local function resolve_autocast_template()
    if autocast_template_name then return end
    if C_XMLUtil.GetTemplateInfo("AutoCastOverlayTemplate") then
        autocast_template_name, autocast_needs_name = "AutoCastOverlayTemplate", false
    else
        autocast_template_name, autocast_needs_name = "AutoCastShineTemplate", true
    end
end

function addon.CreateAutoCastOverlay(button, name_prefix)
    resolve_autocast_template()
    local overlay = CreateFrame("Frame",
        autocast_needs_name and (name_prefix .. "_AutoCast") or nil,
        button, autocast_template_name)
    overlay:SetAllPoints(button.icon)
    overlay:Hide()
    return overlay
end

-- ---------------------------------------------------------------------------
-- Slot attribute helper
-- ---------------------------------------------------------------------------

-- Records which action slot the key currently shows. Display only: the secure
-- attributes that make a click use the action are written by
-- addon:SyncSecureAttributes (below), the one place that writes them, because it
-- has to write all modifier layers at once and only ever outside combat.
function addon:SetButtonActionSlot(button, slot)
    if slot and slot > 0 then
        button.active_slot = slot
    else
        button.active_slot = nil
    end
end

-- Modifier prefixes in the order SecureButton_GetModifierPrefix builds them
-- (alt-ctrl-shift-), each paired with the binding layer that update_modifier_string
-- builds for the same keys (ALT-CTRL-SHIFT-).
--
-- type_attr/action_attr are the attribute names a click with exactly these modifiers
-- finds. The secure template asks GetAttribute(prefix, name, suffix), which tries
-- prefix..name..suffix, "*"..name..suffix, prefix..name.."*", "*"..name.."*" and
-- finally the bare name -- never prefix..name without a suffix. So a modified layer has
-- to be written as "shift-type*" ("shift-", any mouse button); "shift-type" would never
-- be read, and a Shift+click fell through to the bare layer's "type"/"action".
-- The bare layer stays at "type"/"action", the last step of that lookup.
addon.SECURE_MODIFIER_LAYERS = {}
for _, entry in ipairs({
    { prefix = "",                layer = "" },
    { prefix = "alt-",            layer = "ALT-" },
    { prefix = "ctrl-",           layer = "CTRL-" },
    { prefix = "shift-",          layer = "SHIFT-" },
    { prefix = "alt-ctrl-",       layer = "ALT-CTRL-" },
    { prefix = "alt-shift-",      layer = "ALT-SHIFT-" },
    { prefix = "ctrl-shift-",     layer = "CTRL-SHIFT-" },
    { prefix = "alt-ctrl-shift-", layer = "ALT-CTRL-SHIFT-" },
}) do
    local wildcard = entry.prefix == "" and "" or "*"
    entry.type_attr = entry.prefix .. "type" .. wildcard
    entry.action_attr = entry.prefix .. "action" .. wildcard
    addon.SECURE_MODIFIER_LAYERS[#addon.SECURE_MODIFIER_LAYERS + 1] = entry
end

-- Stands for "known to be nil" in a button's written-attribute cache, so that an
-- unset entry can keep meaning "never written, write it".
addon.SECURE_ATTRIBUTE_NIL = addon.SECURE_ATTRIBUTE_NIL or {}

-- Click attributes every KeyUI key carries from creation on. Call once, right after
-- CreateFrame, while combat lockdown cannot be active (frames are only built outside it).
--
-- Fire actions on release only. Registering LeftButtonDown/RightButtonDown caused the
-- secure UseAction to run before the drag threshold was reached, casting the spell when
-- the user tried to drag the slot. Retail additionally checks the ActionButtonUseKeyDown
-- CVar (default true), which would suppress the AnyUp event entirely; pinning
-- useOnKeyDown=false overrides the CVar so the click fires on release.
--
-- Right-click opens the assignment menu from the insecure OnMouseUp handler. AnyUp
-- delivers it to the secure handler too, and SecureButton_GetModifiedAttribute falls back
-- to the unsuffixed "type" when there is no "type2" -- so the right-click would use the
-- action as well, burning a GCD in combat. ATTRIBUTE_NOOP is Blizzard's own way to
-- exclude one button from a shared attribute. It is set for every modifier prefix, not
-- only the bare one: a shift-right-click looks up "shift-type2" first and never reaches
-- "type2", so without its own entry it would find the "shift-type*" that
-- SyncSecureAttributes writes. prefix.."type2" is the first name tried and wins.
function addon:InitSecureClickAttributes(button)
    button:RegisterForClicks("AnyUp")
    button:SetAttribute("useOnKeyDown", false)

    local written = {}
    local NIL = addon.SECURE_ATTRIBUTE_NIL
    for _, entry in ipairs(addon.SECURE_MODIFIER_LAYERS) do
        button:SetAttribute(entry.prefix .. "type2", ATTRIBUTE_NOOP)
        -- A fresh frame has none of these set; recording that saves the first sync from
        -- writing sixteen nils per key.
        written[entry.type_attr] = NIL
        written[entry.action_attr] = NIL
    end
    button._secure_attrs = written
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

-- The binding of a full key ("SHIFT-1"), as Core/Bindings.lua reads it. That file loads
-- after this one, so the function is looked up when it is called.
local function lookup_binding(key)
    return addon.internal.lookup_binding(key)
end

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
-- Edit-mode input capture
-- ---------------------------------------------------------------------------

-- Edit mode renames a key by hovering it and pressing the new key, turning the wheel or
-- pressing a gamepad button. For that the hovered key has to take keyboard, wheel and
-- gamepad input -- and a frame that takes input swallows it, so the key may only do so
-- while edit mode is on and the pointer is over it. Outside edit mode no key takes any.
--
-- EnableKeyboard, EnableMouseWheel and EnableGamePadButton are protected functions
-- (IsProtectedFunction in SimpleFrameAPIDocumentation.lua, all five clients), and KeyUI's
-- keys are secure buttons, so during combat they are left as they are. PLAYER_REGEN_DISABLED
-- switches the hovered key off just before lockdown begins, so nothing stays on.
function addon:SetKeyCaptureEnabled(button, enabled)
    if not button or InCombatLockdown() then
        return
    end
    -- An edit that combat interrupted takes no key input until the player has chosen to
    -- go on with it (addon:ShowEditResumePrompt): KeyUI came back without being asked.
    enabled = enabled == true and not addon:IsEditResumePending()
    button:EnableKeyboard(enabled)
    button:EnableMouseWheel(enabled)
    button:EnableGamePadButton(enabled)
end

-- Installs the edit-mode input handlers on a key, once, at creation. `is_unlocked` tells
-- whether the key's device is in edit mode and `mark_edited` flags its layout as changed.
-- The handlers check the lock again because the device can be locked while a key is
-- still hovered; such a key stops taking input right away.
function addon:InstallKeyEditHandlers(button, is_unlocked, mark_edited)
    button:SetScript("OnKeyDown", function(self, key)
        if not is_unlocked() then
            addon:SetKeyCaptureEnabled(self, false)
            return
        end
        addon:handle_key_down(addon.current_hovered_button, key)
        mark_edited()
    end)

    button:SetScript("OnGamePadButtonDown", function(self, key)
        if not is_unlocked() then
            addon:SetKeyCaptureEnabled(self, false)
            return
        end
        addon:handle_gamepad_down(addon.current_hovered_button, key)
        mark_edited()
    end)

    button:SetScript("OnMouseWheel", function(self, delta)
        if not is_unlocked() then
            addon:SetKeyCaptureEnabled(self, false)
            return
        end
        addon:handle_mouse_wheel(addon.current_hovered_button, delta)
        mark_edited()
    end)

    -- Switch the input off again explicitly. Setting a key or wheel handler may leave the
    -- frame taking that input (beta4 on Forever: with KeyUI open, no keypress reached the
    -- game until each of the 88 keys had swallowed one). Keys are only built out of combat.
    addon:SetKeyCaptureEnabled(button, false)
end

-- Switches key input off on every key of every device, except the key the pointer is on
-- while its device is in edit mode. Called when KeyUI opens, when a device leaves edit
-- mode (the hovered key gets no OnLeave then) and at combat start.
function addon:ReleaseKeyCapture()
    if InCombatLockdown() then
        return
    end
    local hovered = addon.current_hovered_button
    for _, info in pairs(addon.DEVICES) do
        local keys = addon[info.keys]
        if keys then
            local keep = addon[info.locked] == false and not addon.in_combat
            for i = 1, #keys do
                local button = keys[i]
                if not (keep and button == hovered) then
                    addon:SetKeyCaptureEnabled(button, false)
                end
            end
        end
    end
end

-- ---------------------------------------------------------------------------
-- Charge-cooldown update
-- ---------------------------------------------------------------------------

function addon:UpdateButtonChargeCooldown(button)
    local cd = button.charge_cooldown
    if not cd then return end

    if not keyui_settings.show_actionbar_mode or not keyui_settings.show_charge_cooldown then
        cd:Hide()
        return
    end

    if not button.icon:IsShown() or not button.active_slot then
        cd:Hide()
        return
    end

    local slot = button.active_slot

    -- Retail 12.0: charge timings are secret to tainted code in combat, but the opaque
    -- duration object may still be handed to the widget, so this keeps working.
    if cd.SetCooldownFromDurationObject and C_ActionBar and C_ActionBar.GetActionChargeDuration
        and addon.api_compat and addon.api_compat.cooldowns_may_be_secret then
        local duration_object
        if addon:CooldownInfoIsActive(C_ActionBar.GetActionCharges(slot)) then
            duration_object = C_ActionBar.GetActionChargeDuration(slot)
        end
        if duration_object then
            cd:SetCooldownFromDurationObject(duration_object)
            cd:Show()
        else
            cd:Hide()
        end
        return
    end

    local charges, maxCharges, chargeStart, chargeDuration, chargeModRate
    if C_ActionBar and C_ActionBar.GetActionCharges then
        local info = C_ActionBar.GetActionCharges(slot)
        if info then
            charges      = info.currentCharges
            maxCharges   = info.maxCharges
            chargeStart  = info.cooldownStartTime
            chargeDuration = info.cooldownDuration
            chargeModRate  = info.chargeModRate
        end
    elseif GetActionCharges then
        charges, maxCharges, chargeStart, chargeDuration, chargeModRate = GetActionCharges(slot)
    end

    -- Secret values raise on comparison; treat that as nothing to draw.
    local ok, recovering = pcall(is_recharging, charges, maxCharges, chargeStart, chargeDuration)

    if ok and recovering then
        cd:SetCooldown(chargeStart, chargeDuration, chargeModRate or 1.0)
        cd:Show()
    else
        cd:Hide()
    end
end

-- ---------------------------------------------------------------------------
-- Loss-of-Control cooldown update
-- ---------------------------------------------------------------------------

function addon:UpdateButtonLoCCooldown(button)
    local cd = button.loc_cooldown
    if not cd then return end

    if not keyui_settings.show_actionbar_mode or not keyui_settings.show_loc_cooldown then
        cd:Hide()
        return
    end

    if not button.icon:IsShown() or not button.active_slot then
        cd:Hide()
        return
    end

    local slot = button.active_slot

    -- Retail 12.0: same duration-object treatment as the base and charge cooldowns.
    if cd.SetCooldownFromDurationObject and C_ActionBar
        and C_ActionBar.GetActionLossOfControlCooldownInfo
        and C_ActionBar.GetActionLossOfControlCooldownDuration
        and addon.api_compat and addon.api_compat.cooldowns_may_be_secret then
        local duration_object
        if addon:CooldownInfoIsActive(C_ActionBar.GetActionLossOfControlCooldownInfo(slot)) then
            duration_object = C_ActionBar.GetActionLossOfControlCooldownDuration(slot)
        end
        if duration_object then
            cd:SetCooldownFromDurationObject(duration_object)
            cd:Show()
        else
            cd:Hide()
        end
        return
    end

    local locStart, locDuration
    if C_ActionBar and C_ActionBar.GetActionLossOfControlCooldownInfo then
        local info = C_ActionBar.GetActionLossOfControlCooldownInfo(slot)
        if info then
            locStart, locDuration = info.startTime, info.duration
        end
    elseif GetActionLossOfControlCooldown then
        locStart, locDuration = GetActionLossOfControlCooldown(slot)
    end

    -- Secret values raise on comparison; treat that as nothing to draw.
    local ok, active = pcall(is_running_cooldown, locStart, locDuration)

    if ok and active then
        cd:SetCooldown(locStart, locDuration)
        cd:Show()
    else
        cd:Hide()
    end
end

-- ---------------------------------------------------------------------------
-- Batch refresh helpers for charge & LoC cooldowns
-- ---------------------------------------------------------------------------

function addon:refresh_charge_cooldowns()
    if not keyui_settings.show_actionbar_mode then return end
    addon:ForEachKey("UpdateButtonChargeCooldown")
end

function addon:refresh_loc_cooldowns()
    if not keyui_settings.show_actionbar_mode then return end
    addon:ForEachKey("UpdateButtonLoCCooldown")
end

-- ---------------------------------------------------------------------------
-- Auto-attack / auto-shot flash
-- ---------------------------------------------------------------------------

local FLASH_CYCLE = 0.4   -- seconds per on/off half-cycle

-- Start or stop flashing on a single button.
function addon:UpdateButtonFlash(button)
    if not button.flash_texture then return end

    if not keyui_settings.show_actionbar_mode or not keyui_settings.show_attack_flash then
        button.flash_texture:Hide()
        button.flashing = false
        return
    end

    if not button.icon:IsShown() or not button.active_slot then
        button.flash_texture:Hide()
        button.flashing = false
        return
    end

    local shouldFlash = false
    if IsAttackAction and IsAttackAction(button.active_slot) and IsCurrentAction and IsCurrentAction(button.active_slot) then
        shouldFlash = true
    elseif IsAutoRepeatAction and IsAutoRepeatAction(button.active_slot) then
        shouldFlash = true
    end

    button.flashing = shouldFlash
    if shouldFlash then
        -- The ticker rests while no key flashes.
        if addon.open and addon.flash_frame then
            addon.flash_frame:Show()
        end
    else
        button.flash_texture:Hide()
    end
end

function addon:refresh_flash()
    addon:ForEachKey("UpdateButtonFlash")
end

-- OnUpdate ticker that toggles the flash texture at FLASH_CYCLE intervals.
-- Like the range poller, the frame stays hidden while KeyUI is closed so its handler is
-- not called every frame for nothing; addon:on_open_state_changed shows it again. It also
-- hides itself once it finds no key flashing, until addon:UpdateButtonFlash starts one.
do
    local flashTime = 0
    local flashOn   = false
    local function set_flash(button, on)
        if button.flashing and button.flash_texture then
            if on then
                button.flash_texture:Show()
            else
                button.flash_texture:Hide()
            end
            return true
        end
    end

    local flashFrame = CreateFrame("Frame")
    flashFrame:Hide()
    addon.flash_frame = flashFrame
    flashFrame:SetScript("OnUpdate", function(self, elapsed)
        if not addon.open then
            self:Hide()
            return
        end

        flashTime = flashTime + elapsed
        if flashTime < FLASH_CYCLE then return end
        flashTime = 0
        flashOn = not flashOn

        if addon:ForEachKey(set_flash, false, flashOn) == 0 then
            -- The next flash starts with the texture coming on.
            flashOn = false
            self:Hide()
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Equipped-item border update
-- ---------------------------------------------------------------------------

function addon:UpdateButtonEquipped(button)
    local tex = button.equipped_border
    if not tex then return end

    if not keyui_settings.show_actionbar_mode or not keyui_settings.show_equipped_border then
        tex:Hide()
        return
    end

    if not button.icon:IsShown() or not button.active_slot then
        tex:Hide()
        return
    end

    local equipped = false
    if C_ActionBar and C_ActionBar.IsEquippedAction then
        equipped = C_ActionBar.IsEquippedAction(button.active_slot)
    elseif IsEquippedAction then
        equipped = IsEquippedAction(button.active_slot)
    end

    if equipped then tex:Show() else tex:Hide() end
end

function addon:refresh_equipped()
    addon:ForEachKey("UpdateButtonEquipped")
end

-- ---------------------------------------------------------------------------
-- Proc-glow via Blizzard's ActionButtonSpellAlertTemplate (1:1 implementation).
-- Mirrors ActionButtonSpellAlertManager behaviour including the "downgrade" to
-- ProcAltGlow when One Button Assist is active and the spell is in the rotation.
-- ---------------------------------------------------------------------------

-- Returns true when assisted combat is active AND spellID is part of the rotation.
-- Mirrors AssistedCombatManager:ShouldDowngradeSpellAlertForButton for KeyUI buttons
-- (Blizzard skips non-.bar.isNormalBar buttons, so we implement this ourselves).
local function KeyUI_ShouldDowngradeAlert(spellID)
    if not C_ActionBar or not C_ActionBar.HasAssistedCombatActionButtons then return false end
    if not C_ActionBar.HasAssistedCombatActionButtons() then return false end
    if not C_AssistedCombat or not C_AssistedCombat.GetRotationSpells then return false end
    for _, sid in ipairs(C_AssistedCombat.GetRotationSpells()) do
        if sid == spellID then return true end
    end
    return false
end

-- ActionButtonSpellAlertTemplate is defined on all five supported clients (checked
-- against the interface dumps), so probe for it
-- instead of branching on the build. The globals this used to fall back to on
-- Classic Era, ActionButton_ShowOverlayGlow and ActionButton_HideOverlayGlow, are
-- defined in none of them -- that branch raised instead of drawing a glow.
local spell_alert_template_available
local function has_spell_alert_template()
    if spell_alert_template_available == nil then
        spell_alert_template_available =
            C_XMLUtil.GetTemplateInfo("ActionButtonSpellAlertTemplate") ~= nil
    end
    return spell_alert_template_available
end

-- The glow frames are built once per key and sized from its icon. The icon changes its
-- size with the key style, and a key from the pool comes back with the size of another
-- layout, so the size is set again whenever a glow is shown or kept.
local function fit_proc_glow(button)
    local iw, ih = button.icon:GetSize()
    if button.KeyUI_ProcAltGlow then
        button.KeyUI_ProcAltGlow:SetSize(iw * 1.1, ih * 1.1)
    end
    if button.SpellActivationAlert then
        button.SpellActivationAlert:SetSize(iw * 1.4, ih * 1.4)
    end
end

-- Show proc glow on button. useAltGlow=true → ProcAltGlow (the quiet ring),
-- useAltGlow=false → the full burst animation (OneButton atlas for assist buttons).
function addon:ShowButtonProcGlow(button, useAltGlow)
    if has_spell_alert_template() then
        if useAltGlow then
            -- Subtle golden ring (downgrade): use a dedicated KeyUI frame so we can size
            -- it to the icon exactly, without fighting useAtlasSize=true template internals.
            if not button.KeyUI_ProcAltGlow then
                local iw, ih = button.icon:GetSize()
                local g = CreateFrame("Frame", nil, button)
                g:SetFrameLevel(button:GetFrameLevel() + 5)
                g:SetPoint("CENTER", button.icon, "CENTER", 0, 0)
                g:SetSize(iw * 1.1, ih * 1.1)
                local tex = g:CreateTexture(nil, "OVERLAY")
                tex:SetAllPoints()
                -- ActionButtonSpellAlertTemplate declares this atlas for its own ProcAltGlow
                -- texture on every client, and has_spell_alert_template() already gated on
                -- that template existing.
                tex:SetAtlas("UI-HUD-RotationHelper-ProcAltGlow")
                button.KeyUI_ProcAltGlow = g
            end
            -- Hide full-burst if it was previously showing
            if button.SpellActivationAlert then button.SpellActivationAlert:Hide() end
            fit_proc_glow(button)
            button.KeyUI_ProcAltGlow:Show()
            button.proc_glow = "alt"
            return
        end
        -- Full burst animation (useAltGlow=false)
        if not button.SpellActivationAlert then
            -- Anchor to icon CENTER (not button CENTER) so the +4 Y offset on keyboard
            -- icons is respected; size from icon (not button) so it scales correctly.
            local iw, ih = button.icon:GetSize()
            local f = CreateFrame("Frame", nil, button, "ActionButtonSpellAlertTemplate")
            f:SetSize(iw * 1.4, ih * 1.4)
            f:SetPoint("CENTER", button.icon, "CENTER", 0, 0)
            button.SpellActivationAlert = f
        end
        -- Hide alt glow if it was previously showing
        if button.KeyUI_ProcAltGlow then button.KeyUI_ProcAltGlow:Hide() end
        fit_proc_glow(button)
        local alert = button.SpellActivationAlert
        -- Use OneButton atlas for assist buttons, standard flipbook for normal spell buttons
        local isAssist = C_ActionBar and C_ActionBar.IsAssistedCombatAction and
                         C_ActionBar.IsAssistedCombatAction(button.active_slot)
        if isAssist then
            alert.ProcStartFlipbook:SetAtlas("OneButton_ProcStart_Flipbook")
            alert.ProcLoopFlipbook:SetAtlas("OneButton_ProcLoop_Flipbook")
        else
            alert.ProcStartFlipbook:SetAtlas("UI-HUD-ActionBar-Proc-Start-Flipbook")
            alert.ProcLoopFlipbook:SetAtlas("UI-HUD-ActionBar-Proc-Loop-Flipbook")
        end
        alert.ProcAltGlow:Hide()
        alert.ProcStartFlipbook:SetAlpha(1)
        alert:Show()
        alert.ProcStartAnim:Play()
        button.proc_glow = "full"
    end
end

function addon:HideButtonProcGlow(button)
    button.proc_glow = nil
    if button.KeyUI_ProcAltGlow then button.KeyUI_ProcAltGlow:Hide() end
    if button.SpellActivationAlert then
        local alert = button.SpellActivationAlert
        alert.ProcStartAnim:Stop()
        alert.ProcAltGlow:Hide()
        alert:Hide()   -- OnHide Mixin stops ProcLoop
    end
end

-- Whether the slot the key shows has a proc right now, and whether it gets the subtle
-- ring instead of the burst. Follows ActionBarActionButtonMixin:UpdateSpellAlert.
local function wanted_proc_glow(button)
    local slot = button.active_slot
    if not slot or not button.icon:IsShown() or not (HasAction and HasAction(slot)) then
        return nil
    end
    if not (C_SpellActivationOverlay and C_SpellActivationOverlay.IsSpellOverlayed) then
        return nil
    end
    if C_ActionBar and C_ActionBar.IsAssistedCombatAction and C_ActionBar.IsAssistedCombatAction(slot) then
        -- GetActionInfo names no spell for this slot; any rotation spell with a proc counts.
        if C_AssistedCombat and C_AssistedCombat.GetRotationSpells then
            for _, spellID in ipairs(C_AssistedCombat.GetRotationSpells()) do
                if C_SpellActivationOverlay.IsSpellOverlayed(spellID) then
                    return "full"
                end
            end
        end
        return nil
    end
    local action_type, id = GetActionInfo(slot)
    if (action_type == "spell" or action_type == "macro") and id
        and C_SpellActivationOverlay.IsSpellOverlayed(id) then
        return KeyUI_ShouldDowngradeAlert(id) and "alt" or "full"
    end
    return nil
end

-- Brings the glow in line with the slot the key shows now. The GLOW_SHOW/GLOW_HIDE events
-- below only reach keys that show the spell when they fire, so a key that changes its slot
-- (modifier, page, form) needs this, or it keeps the glow of the slot it had before.
function addon:UpdateButtonProcGlow(button)
    local wanted
    if keyui_settings.show_actionbar_mode and keyui_settings.show_proc_glow then
        wanted = wanted_proc_glow(button)
    end
    -- Another action under the same kind of glow starts it afresh; a plain redraw does not.
    if wanted == button.proc_glow and button.proc_glow_slot == button.active_slot then
        if wanted then
            fit_proc_glow(button)
        end
        return
    end
    if wanted then
        addon:ShowButtonProcGlow(button, wanted == "alt")
    elseif button.proc_glow then
        addon:HideButtonProcGlow(button)
    end
    button.proc_glow_slot = button.active_slot
end

-- A proc on `spellID` came up: lights the key if it shows that spell.
local function show_proc_glow_for_spell(b, spellID, downgrade)
    if b.active_slot and HasAction and HasAction(b.active_slot) then
        -- Identify assist buttons first; they need a different trigger condition.
        local isAssist = C_ActionBar and C_ActionBar.IsAssistedCombatAction and
                         C_ActionBar.IsAssistedCombatAction(b.active_slot)
        if isAssist then
            -- downgrade=true means: assist is active AND spellID is in the rotation.
            -- The assist button IS showing that rotation spell → show full burst on it.
            -- (GetActionInfo on assist slots returns nil, so we can't match by spellID.)
            if downgrade then
                addon:ShowButtonProcGlow(b, false)  -- assist: always full burst
                b.proc_glow_slot = b.active_slot
            end
        else
            local atype, aid = GetActionInfo(b.active_slot)
            if (atype == "spell" or atype == "macro") and aid == spellID then
                addon:ShowButtonProcGlow(b, downgrade)
                b.proc_glow_slot = b.active_slot
            end
        end
    end
end

-- Called when SPELL_ACTIVATION_OVERLAY_GLOW_SHOW fires with a spellID.
function addon:HandleProcGlowShow(spellID)
    if not keyui_settings.show_actionbar_mode or not keyui_settings.show_proc_glow then return end
    addon:ForEachKey(show_proc_glow_for_spell, false, spellID, KeyUI_ShouldDowngradeAlert(spellID))
end

-- The proc on `spellID` is over: takes the glow off the key that shows that spell.
local function hide_proc_glow_for_spell(b, spellID)
    if b.active_slot then
        local isAssist = C_ActionBar and C_ActionBar.IsAssistedCombatAction and
                         C_ActionBar.IsAssistedCombatAction(b.active_slot)
        if isAssist then
            -- Mirror the show-logic: hide when downgrade=true (assist active + rotation spell)
            local downgrade = KeyUI_ShouldDowngradeAlert(spellID)
            if downgrade then
                addon:HideButtonProcGlow(b)
            end
        else
            local atype, aid = GetActionInfo(b.active_slot)
            if (atype == "spell" or atype == "macro") and aid == spellID then
                addon:HideButtonProcGlow(b)
            end
        end
    end
end

-- Called when SPELL_ACTIVATION_OVERLAY_GLOW_HIDE fires with a spellID.
function addon:HandleProcGlowHide(spellID)
    addon:ForEachKey(hide_proc_glow_for_spell, false, spellID)
end

-- ---------------------------------------------------------------------------
-- Pet auto-cast overlay
-- ---------------------------------------------------------------------------

function addon:UpdateButtonPetAutoCast(button)
    local overlay = button.autocast_overlay
    if not overlay then return end

    if not keyui_settings.show_actionbar_mode or not keyui_settings.show_pet_autocast then
        overlay:Hide()
        return
    end

    if not button.icon:IsShown() or not button.active_slot then
        overlay:Hide()
        return
    end

    local allowed, enabled = false, false
    if C_ActionBar and C_ActionBar.GetActionAutocast then
        allowed, enabled = C_ActionBar.GetActionAutocast(button.active_slot)
    elseif GetActionAutocast then
        allowed, enabled = GetActionAutocast(button.active_slot)
    end

    if allowed then
        overlay:Show()
        -- The rotating "ants" are a separate texture inside AutoCastOverlayTemplate and
        -- start hidden; showing the frame alone leaves autocast-on indistinguishable from
        -- autocast-off. AutoCastOverlayMixin:ShowAutoCastEnabled drives it and exists on
        -- all five clients. The AutoCastShine_AutoCastStart/Stop globals this used to call
        -- exist on none of them, so the shine never ran.
        if overlay.ShowAutoCastEnabled then
            overlay:ShowAutoCastEnabled(enabled and true or false)
        end
    else
        overlay:Hide()
    end
end

function addon:refresh_pet_autocast()
    addon:ForEachKey("UpdateButtonPetAutoCast")
end

-- ---------------------------------------------------------------------------
-- All of the above at once
-- ---------------------------------------------------------------------------

-- The overlays that follow events of their own rather than addon:set_key. They describe the
-- slot the key shows, so set_key calls this once it has settled which one that is.
function addon:UpdateButtonOverlays(button)
    addon:UpdateButtonChargeCooldown(button)
    addon:UpdateButtonLoCCooldown(button)
    addon:UpdateButtonFlash(button)
    addon:UpdateButtonEquipped(button)
    addon:UpdateButtonPetAutoCast(button)
    addon:UpdateButtonProcGlow(button)
end

-- For "Action Bar Mode": each update hides its overlay while the mode is off.
function addon:refresh_overlays()
    addon:ForEachKey("UpdateButtonOverlays")
end

-- ---------------------------------------------------------------------------
-- The key button
-- ---------------------------------------------------------------------------

-- The body of a mouse or controller key, which looks like an action button.
local function create_action_button_body(button)
    -- Add Background Texture
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Background\\actionbutton_bg")
    background:SetWidth(44)
    background:SetHeight(44)
    background:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.background = background

    -- Add Border Texture
    local border = button:CreateTexture(nil, "OVERLAY")
    addon:SetTexture(border, "UI-HUD-ActionBar-IconFrame",
        "Interface\\AddOns\\KeyUI\\Media\\Atlas\\CombatAssistantSingleButton",
        {0.707031, 0.886719, 0.248047, 0.291992})
    border:SetAllPoints()
    button.border = border
end

-- Where the keys of the devices differ. A keyboard key is a keycap (addon:CreateKeycap in
-- Frames/Keyboard.lua) whose icon sits above the centre and is sized by the layout; the
-- keys of mouse and controller are action buttons.
--   keycap                    a keycap instead of an action button
--   place_short_key           puts the key name (e.g. a-c-s-1) on the key
--   label_height, label_y     the binding name at the bottom of the key
--   icon_y, icon_inset        icon and highlight: raised by, cropped by on each side
--   highlight_size            side of the highlight where the layout does not set it
--   hover_slot                the field of the key whose action bar button looks pushed
--                             while the pointer is on the key: slot is what the binding
--                             names, active_slot is not set for an empty slot of a
--                             side bar or of a bar addon
--   capture_while_dragging    a key the pointer enters in edit mode takes key input even
--                             while another key is being dragged
-- The last two are differences the devices have always had, kept as they were.
local KEY_PARTS = {
    keyboard = {
        keycap = true,
        place_short_key = function(button)
            button.short_key:SetHeight(20)
            -- The width is calculated in addon:set_key.
            button.short_key:SetPoint("TOPRIGHT", button, "TOPRIGHT", -4, -6)
            button.short_key:SetJustifyH("RIGHT")
            button.short_key:SetJustifyV("TOP")
        end,
        label_height = 30, label_y = 12,
        icon_y = 4, icon_inset = 0.075,
        hover_slot = "slot",
        capture_while_dragging = true,
    },
    mouse = {
        place_short_key = function(button)
            button.short_key:SetHeight(20)
            -- The width is calculated in addon:set_key.
            button.short_key:SetPoint("TOP", button, "TOP", 0, -6)
            button.short_key:SetJustifyH("RIGHT")
            button.short_key:SetJustifyV("TOP")
        end,
        label_height = 25, label_y = 6,
        icon_y = 0, icon_inset = 0.05, highlight_size = 44,
        hover_slot = "active_slot",
    },
    controller = {
        place_short_key = function(button)
            button.short_key:SetScale(1.4)
        end,
        label_height = 25, label_y = 6,
        icon_y = 0, icon_inset = 0.05, highlight_size = 44,
        hover_slot = "active_slot",
    },
}

-- Builds key number `index` of a device. Called by the key pool (addon:AcquireKeyButton),
-- which keeps the button for good.
function addon:CreateKeyButton(device, index)
    local info = addon.DEVICES[device]
    local parts = KEY_PARTS[device]

    -- Secure action button: allows combat clicks and drag/drop on action slots.
    -- ActionButtonSpellFXTemplate adds spell cast/channel/empower animations (Mainline clients: Retail, Forever).
    local name = "KeyUIButton_" .. device .. "_" .. (index or 0)
    local templates = "SecureActionButtonTemplate"
    if addon.VERSION.isModern then
        templates = templates .. ", ActionButtonSpellFXTemplate"
    end
    if parts.keycap then
        templates = templates .. ", BackdropTemplate"
    end
    local button = CreateFrame("CheckButton", name, addon[info.frame], templates)

    -- Release-only clicks, and no action on right-click; see InitSecureClickAttributes.
    -- Drag registration so dragging picks up the action instead of casting the spell.
    addon:InitSecureClickAttributes(button)
    button:RegisterForDrag("LeftButton", "RightButton")
    button:EnableMouse(true)
    -- Keyboard, wheel and gamepad input only while hovered in edit mode; see
    -- SetKeyCaptureEnabled.
    button:SetMovable(true)
    -- A key dragged in edit mode stays on the screen.
    button:SetClampedToScreen(true)

    if parts.keycap then
        addon:CreateKeycap(button)
    else
        create_action_button_body(button)
    end

    -- Keybind text string of the button (e.g. a-c-s-1)
    button.short_key = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    button.short_key:SetTextColor(1, 1, 1)
    parts.place_short_key(button)
    button.short_key:Show()

    -- Font string to display the interface action text (toggled by function addon:create_action_labels)
    button.readable_binding = button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    button.readable_binding:SetFont(addon:GetCondensedFont(), addon:GetFontSize(0.75), "OUTLINE")
    addon:RegisterFontString(button.readable_binding, 0.75, true, "OUTLINE")
    button.readable_binding:SetTextColor(1, 1, 1)
    button.readable_binding:SetHeight(parts.label_height)
    -- The width is calculated in addon:create_action_labels.
    button.readable_binding:SetPoint("BOTTOM", button, "BOTTOM", 1, parts.label_y)
    button.readable_binding:SetJustifyV("BOTTOM")
    button.readable_binding:SetText("")

    -- Icon texture for the button. Its size is set when the layout is drawn.
    local inset = parts.icon_inset
    button.icon = button:CreateTexture(nil, "ARTWORK")
    button.icon:SetPoint("CENTER", button, "CENTER", 0, parts.icon_y)
    button.icon:SetTexCoord(inset, 1 - inset, inset, 1 - inset)

    -- Cooldown overlay
    button.cooldown = addon.CreateCooldownFrame(button)
    -- Stack / charge count
    button.count_text = addon.CreateCountText(button)
    -- Charge recharge cooldown (separate ring, no swipe)
    button.charge_cooldown = addon.CreateChargeCooldownFrame(button)
    -- Loss-of-Control cooldown (red swipe for stun/fear/etc.)
    button.loc_cooldown = addon.CreateLoCCooldownFrame(button)
    -- Auto-attack / auto-shot flash overlay
    button.flash_texture = addon.CreateFlashTexture(button)
    -- Equipped item border (green border when item is equipped)
    button.equipped_border = addon.CreateEquippedBorder(button)
    -- Pet auto-cast rotating dots overlay
    button.autocast_overlay = addon.CreateAutoCastOverlay(button, name)

    -- Highlight texture for the button.
    button.highlight = button:CreateTexture(nil, "ARTWORK")
    if parts.highlight_size then
        button.highlight:SetSize(parts.highlight_size, parts.highlight_size)
    end
    button.highlight:SetPoint("CENTER", button, "CENTER", 0, parts.icon_y)
    button.highlight:SetTexCoord(inset, 1 - inset, inset, 1 - inset)
    button.highlight:Hide()

    -- Keypress highlight border (brief glow when key is pressed)
    button.keypress_highlight = CreateFrame("Frame", nil, button, "BackdropTemplate")
    button.keypress_highlight:SetPoint("TOPLEFT", button, "TOPLEFT", -3, 3)
    button.keypress_highlight:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 3, -3)
    button.keypress_highlight:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 16 })
    button.keypress_highlight:SetBackdropBorderColor(1, 1, 1, 1)
    button.keypress_highlight:SetFrameLevel(button:GetFrameLevel() + 5)
    button.keypress_highlight:Hide()

    if parts.keycap then
        addon:ApplyKeyStyle(button)
    end

    -- Edit mode: hover a key and press a key, turn the wheel or press a gamepad button
    -- to rename it.
    addon:InstallKeyEditHandlers(button,
        function() return addon[info.locked] == false end,
        function() addon[info.edited] = true end)

    -- Define the mouse hover behavior to show tooltips.
    button:SetScript("OnEnter", function(self)
        addon.current_hovered_button = button -- save the current hovered button to re-trigger tooltip
        addon:button_mouse_over(button)

        -- Only in edit mode. This used to switch input on for every hover, in combat too
        -- (a blocked call on a secure button), and once an edit session had installed the
        -- handlers, a keypress over a locked key renamed it and was swallowed. Without
        -- the switch-on a key took input only until it was first left, so renaming by
        -- keypress failed on any key hovered before.
        addon:SetKeyCaptureEnabled(button, addon[info.locked] == false
            and (parts.capture_while_dragging or not addon.is_moving))

        addon:show_pushed_texture(self[parts.hover_slot])
    end)

    button:SetScript("OnLeave", function()
        addon.current_hovered_button = nil -- Clear the current hovered button
        GameTooltip:Hide()
        if addon.keyui_tooltip_frame then addon.keyui_tooltip_frame:Hide() end
        addon:SetKeyCaptureEnabled(button, false)

        if addon.current_pushed_button then
            addon.current_pushed_button:Hide()
            addon.current_pushed_button = nil -- Clear the current pushed button
        end
    end)

    -- Drag start: pick up action from slot (locked mode only, outside combat).
    button:SetScript("OnDragStart", function(self, mousebutton)
        if addon[info.locked] ~= false and mousebutton == "LeftButton" then
            addon:handle_action_drag(self)
        end
    end)

    -- Receive drag: place action into slot (locked mode only, outside combat).
    button:SetScript("OnReceiveDrag", function(self)
        if addon[info.locked] ~= false then
            addon:handle_action_drag(self)
        end
    end)

    -- Define behavior for mouse down actions (left-click).
    button:SetScript("OnMouseDown", function(self, mousebutton)
        if mousebutton == "LeftButton" then
            if addon[info.locked] == false then
                addon:handle_drag_or_size(self, mousebutton)
                addon[info.edited] = true
            end
            -- Locked: AnyUp fires UseAction on mouse release, and cursor-drops are
            -- handled natively by OnReceiveDrag (like Blizzard's ActionButton).
        elseif mousebutton ~= "RightButton" then
            -- Right-click opens the context menu on release, so it must not also rename
            -- the key the menu is about to act on.
            if addon[info.locked] == false then
                addon:handle_key_down(self, mousebutton)
                addon[info.edited] = true
            end
        end
    end)

    -- Define behavior for mouse up actions (left-click and right-click).
    button:SetScript("OnMouseUp", function(self, mousebutton)
        if mousebutton == "LeftButton" then
            if addon[info.locked] == false then
                addon:handle_release(self, mousebutton)
            end
        elseif mousebutton == "RightButton" then
            addon.current_clicked_key = self    -- save the current clicked key
            addon.current_slot = self.slot      -- save the current clicked slot
            MenuUtil.CreateContextMenu(self, addon.context_menu_generator)
        end
    end)

    return button
end

-- For Core/Overlays.lua.
addon.internal.is_running_cooldown = is_running_cooldown
