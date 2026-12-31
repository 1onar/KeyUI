local _, addon = ...

-- Drawing a key: tooltip, icon, key name, label, and the refresh passes over all keys.

local internal = addon.internal
local HasAction = internal.HasAction
local GetActionTexture = internal.GetActionTexture
local get_perf_timestamp = internal.get_perf_timestamp
local specific_bindings = internal.specific_bindings
local binding_info = internal.binding_info
local parse_click_binding = internal.parse_click_binding
local live_binding_slot = internal.live_binding_slot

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
