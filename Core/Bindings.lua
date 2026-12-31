local _, addon = ...

-- From a binding to what a key shows: the pattern list, action slots (Blizzard's bars and
-- the bar addons), pet bar, forms, spells, macros, OPie, BindPad and Clique.

local internal = addon.internal
local API_COMPAT = addon.api_compat
local HasAction = internal.HasAction
local GetActionTexture = internal.GetActionTexture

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
-- Action slots without drawing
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
        -- No MENU global exists in any of the five clients' GlobalStrings, so this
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

-- For the other files of Core/; lookup_binding also for the secure attribute sync in
-- Frames/ActionButton.lua.
internal.invalidate_binding_caches = invalidate_binding_caches
internal.addon_pattern_registry = addon_pattern_registry
internal.refresh_loaded_integrations = refresh_loaded_integrations
internal.register_addon_patterns = register_addon_patterns
internal.initialize_keybind_patterns = initialize_keybind_patterns
internal.specific_bindings = specific_bindings
internal.binding_info = binding_info
internal.lookup_binding = lookup_binding
internal.parse_click_binding = parse_click_binding
internal.live_binding_slot = live_binding_slot
