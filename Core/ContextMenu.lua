local _, addon = ...

-- The spellbook cache and the right-click menu of a key (spells, macros, interface
-- bindings, Unbind).

local API_COMPAT = addon.api_compat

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
