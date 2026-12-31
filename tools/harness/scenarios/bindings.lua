-- The kinds of binding a key can show besides action buttons, spells and macros: the pet
-- bar, forms, the bars of ElvUI, Bartender4 and Dominos, OPie rings, BindPad, Clique.
local T = ...
local H, addon, S = T.H, T.addon, T.S

for _, name in ipairs({ "ElvUI", "Bartender4", "Dominos", "OPie", "BindPad", "Clique" }) do
    S.addons[name] = true
end

local function action(texture) return { kind = "spell", id = texture, texture = texture } end
S.actions[3] = action(3003)
S.actions[6] = action(3006)
S.actions[14] = action(3014)
S.actions[26] = action(3026)

-- The buttons the bar addons bind keys to. The slot is found on the button or up its
-- parents: the "action" attribute, an action field, or Bartender's state fields.
local elv = CreateFrame("Button", "ElvUI_Bar1Button3", UIParent)
elv:SetAttribute("action", 3)
local elv_parent = CreateFrame("Frame", "HarnessElvBar2", UIParent)
elv_parent._state_type, elv_parent._state_action = "action", 14
CreateFrame("Button", "ElvUI_Bar2Button1", elv_parent)
local dominos = CreateFrame("Button", "DominosActionButton2", UIParent)
dominos.action = 2
CreateFrame("Button", "BT4StanceButton2", UIParent)

_G.BindPadCore = {
    AllSlotInfoIter = function()
        local slots = { { action = "CLICK BindPadMacro:Other", texture = 1 },
            { action = "CLICK BindPadMacro:Mount", texture = 4001 } }
        local index = 0
        return function()
            index = index + 1
            return slots[index]
        end
    end,
}
_G.CliqueDB3 = {
    profileKeys = { ["Tester - Harness"] = "Healer" },
    profiles = { Healer = { bindings = {
        { key = "G", type = "spell", spell = "Frostbolt", icon = 135846 },
        { key = "SHIFT-G", type = "target" },
        { key = "H", type = "macro", icon = 5001 },
        { key = "J", type = "menu" },
        { key = "K", type = "item", item = "Bandage" },
    } } },
}

S.pet_actions = {
    [1] = { name = "Bite", texture = 6001, spell_id = 17253 },
    [2] = { name = "PET_ACTION_FOLLOW", texture = "PET_FOLLOW_TEXTURE", is_token = true },
    [3] = { name = "PET_ACTION_WAIT", texture = "HarnessNoSuchGlobal", is_token = true },
}
_G.PET_FOLLOW_TEXTURE = 6002
S.forms = { [1] = { icon = 7001, active = false, castable = true, spell_id = 768 },
    [2] = { icon = 7002, active = true, castable = true, spell_id = 5487 } }

local BOUND = {
    A = "BONUSACTIONBUTTON1", S = "BONUSACTIONBUTTON2", D = "BONUSACTIONBUTTON3", F = "BONUSACTIONBUTTON4",
    F1 = "SHAPESHIFTBUTTON1", F2 = "CLICK BT4StanceButton2:LeftButton", F3 = "SHAPESHIFTBUTTON3",
    Y = "CLICK ElvUI_Bar1Button3:LeftButton", X = "ELVUIBAR2BUTTON1",
    C = "CLICK DominosActionButton6:HOTKEY", V = "CLICK DominosActionButton2Hotkey:HOTKEY",
    B = "CLICK ORL_RProxy7:ring", N = "CLICK BindPadMacro:Mount",
    M = "CLICK MultiBarRightActionButton2:HOTKEY", T = "CLICK BT4Button14:Keybind",
}
for key, binding in pairs(BOUND) do S.bindings[key] = binding end

T.login(T.settings())
T.open()

local function icon_of(button)
    return button.icon:IsShown() and button.icon:GetTexture() or nil
end
local function expect(raw, want)
    local button = T.key("keyboard", raw)
    if not T.check(button ~= nil, "no key %s in the layout", raw) then return end
    T.check(button.binding == BOUND[raw], "%s: binding %s, expected %s", raw, tostring(button.binding), tostring(BOUND[raw]))
    T.check(icon_of(button) == want.icon, "%s: icon %s, expected %s", raw, tostring(icon_of(button)), tostring(want.icon))
    if want.slot ~= nil then
        T.check((button.active_slot or button.slot) == (want.slot or nil), "%s: slot %s, expected %s", raw,
            tostring(button.active_slot or button.slot), tostring(want.slot))
        T.check(H.click_slot(button, "LeftButton") == want.slot, "%s: a click uses %s, expected %s", raw,
            tostring(H.click_slot(button, "LeftButton")), tostring(want.slot))
    end
    for _, field in ipairs({ "spellid", "pet_action_index", "icon_form" }) do
        if want[field] ~= nil then
            T.check(button[field] == (want[field] or nil), "%s: %s %s, expected %s", raw, field,
                tostring(button[field]), tostring(want[field]))
        end
    end
end

T.case("pet bar", function()
    expect("A", { icon = 6001, spellid = 17253, pet_action_index = false })
    expect("S", { icon = 6002, pet_action_index = 2, spellid = false })
    expect("D", { icon = "Interface\\Icons\\HarnessNoSuchGlobal", pet_action_index = 3 })
    expect("F", { icon = nil })
    S.pet_actions = nil
    addon:refresh_keys()
    H.flush()
    expect("A", { icon = nil, spellid = false, pet_action_index = false })
    expect("S", { icon = nil, pet_action_index = false })
end)

T.case("forms and stances", function()
    expect("F1", { icon = 7001, spellid = 768, icon_form = 1 })
    expect("F2", { icon = 7002, spellid = 5487, icon_form = 2 })
    expect("F3", { icon = nil })
    T.check(T.key("keyboard", "F2").is_active == true and T.key("keyboard", "F1").is_active == false,
        "the active form is not told from the others")
    S.forms[1].icon = 7009
    H.fire("UPDATE_SHAPESHIFT_FORMS")
    H.flush()
    expect("F1", { icon = 7009, icon_form = 1 })
end)

T.case("bar addons", function()
    expect("Y", { icon = 3003, slot = 3 })
    expect("X", { icon = 3014, slot = 14 })
    expect("C", { icon = 3006, slot = 6 })
    expect("V", { icon = 135846, slot = 2 })
    expect("T", { icon = 3014, slot = 14 })
    expect("M", { icon = 3026, slot = 26 })
    expect("B", { icon = "Interface\\AddOns\\OPie\\gfx\\opie_ring_icon.tga" })
    expect("N", { icon = 4001 })
end)

-- Blizzard's extra bars bound through a click, as Dominos does: 7 bars, 3 spellings.
T.case("multi bar click bindings", function()
    local bars = { MultiBarRight = 24, MultiBarLeft = 36, MultiBarBottomRight = 48, MultiBarBottomLeft = 60,
        MultiBar5 = 132, MultiBar6 = 144, MultiBar7 = 156 }
    for bar, offset in pairs(bars) do
        for _, form in ipairs({ "CLICK %sActionButton%dHotkey:HOTKEY", "CLICK %sActionButton%d:HOTKEY",
            "CLICK %sActionButton%d:LeftButton" }) do
            for _, index in ipairs({ 1, 12 }) do
                local binding = form:format(bar, index)
                local slot = addon:resolve_addon_slot(binding, true)
                T.check(slot == offset + index, "%s: slot %s, expected %d", binding, tostring(slot), offset + index)
            end
        end
    end
    -- Near misses: another click, an eighth bar, no number, text around the binding.
    for _, binding in ipairs({
        "CLICK MultiBarRightActionButton3Hotkey:LeftButton", "CLICK MultiBarRightActionButton3:RightButton",
        "CLICK MultiBar8ActionButton1:HOTKEY", "CLICK MultiBarRightActionButton:HOTKEY",
        "CLICK MultiBarRightActionButton3:HOTKEY2", "XCLICK MultiBarRightActionButton3:HOTKEY",
    }) do
        local slot = addon:resolve_addon_slot(binding, true)
        T.check(slot == nil, "%s: slot %s, expected none", binding, tostring(slot))
    end
    T.check(addon:resolve_addon_slot("CLICK SomethingElse:LeftButton", true) == nil, "an unknown button has a slot")
    T.check(addon:resolve_addon_slot("CLICK BT4StanceButton2:LeftButton", true) == nil, "a stance button has an action slot")
    T.check(addon:resolve_addon_slot(5, true) == nil, "a number has a slot")
end)

T.case("Clique", function()
    local g = T.key("keyboard", "G")
    T.check(icon_of(g) == 135846 and g.readable_binding:GetText() == "Frostbolt" and g.spellid == 116,
        "G: icon %s, label %s, spell %s", tostring(icon_of(g)), tostring(g.readable_binding:GetText()), tostring(g.spellid))
    T.check(T.key("keyboard", "H").readable_binding:GetText() == "Macro" and icon_of(T.key("keyboard", "H")) == 5001,
        "H: a Clique macro is not shown")
    T.check(T.key("keyboard", "J").readable_binding:GetText() == "Menu", "J: a Clique menu is not shown")
    T.check(T.key("keyboard", "K").readable_binding:GetText() == "Bandage", "K: a Clique item is not shown")
    H.set_modifier("shift", true)
    H.flush()
    T.check(g.readable_binding:GetText() == "Target" and icon_of(g) == nil and g.spellid == nil,
        "SHIFT-G: label %s, icon %s, spell %s", tostring(g.readable_binding:GetText()), tostring(icon_of(g)), tostring(g.spellid))
    H.set_modifier("shift", false)
    H.flush()
    T.check(g.readable_binding:GetText() == "Frostbolt" and icon_of(g) == 135846, "G after Shift: %s",
        tostring(g.readable_binding:GetText()))
    -- Clique changes its table in place.
    local clique_entry = _G.CliqueDB3.profiles.Healer.bindings[1]
    clique_entry.spell, clique_entry.icon = "Fireball", 135812
    addon:refresh_keys()
    H.flush()
    T.check(g.readable_binding:GetText() == "Fireball" and g.spellid == 133, "G after a change in Clique: %s",
        tostring(g.readable_binding:GetText()))
end)

-- An action dragged onto a key that is bound to another addon's button: that button and
-- its bar are told to redraw, as they do not hear about the change otherwise.
T.case("a drag onto a bar addon's key", function()
    local redrawn = {}
    local function recorder(name)
        return function(self) redrawn[#redrawn + 1] = name end
    end
    dominos.UpdateIcon, dominos.UpdateShown = recorder("button icon"), recorder("button shown")
    -- A hotkey proxy and its button, as Dominos names them; the proxy has no slot of its own.
    local proxy = CreateFrame("Button", "DominosActionButton2Hotkey", dominos)
    proxy.UpdateIcon = recorder("proxy icon")
    local broken = CreateFrame("Button", "DominosActionButton9", UIParent)
    broken.action = 2
    broken.UpdateIcon = function() error("a bar addon's redraw fails") end
    local for_slot = {}
    _G.Dominos = { ActionButtons = { ForActionSlot = function(_, slot, method) for_slot[#for_slot + 1] = slot .. " " .. method end } }

    local v = T.key("keyboard", "V")     -- CLICK DominosActionButton2Hotkey:HOTKEY, slot 2
    S.cursor = { kind = "spell", id = 133, texture = 135812 }
    H.run_script(v, "OnReceiveDrag")
    H.flush()
    T.check(S.actions[2] and S.actions[2].id == 133, "the drop does not reach slot 2")
    T.check(v.icon:GetTexture() == 135812, "the key shows %s after the drop", tostring(v.icon:GetTexture()))
    table.sort(redrawn)
    T.check(table.concat(redrawn, ", ") == "button icon, button shown, proxy icon",
        "redrawn: %s", table.concat(redrawn, ", "))
    T.check(table.concat(for_slot, ", ") == "2 UpdateShown, 2 UpdateIcon", "Dominos was told: %s", table.concat(for_slot, ", "))

    -- A button whose redraw raises does not stop the drop.
    S.bindings.V = "CLICK DominosActionButton9:HOTKEY"
    addon:refresh_keys()
    H.flush()
    H.run_script(v, "OnReceiveDrag")
    H.flush()
    T.check(S.actions[2] and S.actions[2].id == 116 and S.cursor and S.cursor.id == 133,
        "the second drop does not swap the actions")
    ClearCursor()

    -- Dominos without the function, and gone altogether.
    _G.Dominos = { ActionButtons = {} }
    addon:refresh_dominos_slot(2)
    _G.Dominos = nil
    addon:refresh_dominos_slot(2)
    addon:refresh_dominos_slot("no slot")
    addon:refresh_binding_frames_for_slot("CLICK DominosActionButton2:HOTKEY", "no slot")
    addon:refresh_binding_frames_for_slot("ACTIONBUTTON1", 2)
    addon:sync_dragged_action_slots(nil, { [2] = true })
    H.flush()
end)
