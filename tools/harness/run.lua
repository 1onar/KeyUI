-- Loads one copy of KeyUI into the stand-in client (wow.lua) and plays a fixed session:
-- open, modifiers, paging, slot and binding changes, late icons, Alt+Z, combat, closing
-- and reopening. After every step it prints what each bound key shows and checks it
-- against an oracle: what the game state says the key should show and what a click on it
-- should use.
--
--   lua5.1 tools/harness/run.lua <addon dir> [dump|check]
--
-- dump   prints the per-step state, for diffing two versions (check.sh diff)
-- check  prints only problems: Lua errors, blocked actions, oracle mismatches.
--        Exit status 1 when there are any.
-- KEYUI_FLAVOR selects the client (retail, forever, mists, anniversary, classic_era).

local addon_dir = assert(arg[1], "usage: run.lua <addon dir> [dump|check]")
local mode = arg[2] or "check"
local harness_dir = arg[0]:match("^(.*)/[^/]+$") or "."

local H = dofile(harness_dir .. "/wow.lua")
-- check.sh cover: records the addon lines that run.
local cover_flush = os.getenv("KEYUI_COVER")
    and dofile(harness_dir .. "/cover.lua")(addon_dir, os.getenv("KEYUI_COVER"))
local out = {}
local function emit(line) out[#out + 1] = line end

-- Bartender4 loads before KeyUI (folders load alphabetically). Its button pages by
-- rewriting its "action" attribute from a state driver; no Blizzard event says so.
H.state.addons.Bartender4 = true
local bt4_button = CreateFrame("CheckButton", "BT4Button13", UIParent, "SecureActionButtonTemplate")
bt4_button:SetAttribute("action", 13)

---------------------------------------------------------------------------
-- Load the addon the way the client does
---------------------------------------------------------------------------

local addon = {}
local toc = assert(io.open(addon_dir .. "/KeyUI.toc"))
for line in toc:lines() do
    line = line:gsub("\r", ""):gsub("%s+$", "")
    if line ~= "" and not line:match("^#") and not line:match("%.xml$") then
        local path = addon_dir .. "/" .. line:gsub("\\", "/")
        local chunk = assert(loadfile(path))
        H.protected_call(chunk, "KeyUI", addon)
    end
end
toc:close()

-- `check.sh diff` runs this session on older trees too. Up to 4.7 each device had
-- functions of its own where there is one with a device argument now.
local function select_layout(device, name, layout)
    if addon.SelectLayout then
        addon:SelectLayout(device, name, layout)
    elseif layout then
        addon["select_custom_" .. device .. "_layout"](addon, name, layout)
    else
        addon["select_" .. device .. "_layout"](addon, name)
    end
end

local function save_layout(device, name)
    if addon.SaveDeviceLayout then
        return addon:SaveDeviceLayout(device, name)
    end
    return addon["save_" .. device .. "_layout"](addon, name)
end

local function discard_layout_changes(device)
    if addon.DiscardLayoutChanges then
        addon:DiscardLayoutChanges(device)
    else
        addon["discard_" .. device .. "_changes"](addon)
    end
end

local function pick(layouts, preferred)
    if layouts[preferred] then return preferred end
    local names = {}
    for name in pairs(layouts) do names[#names + 1] = name end
    table.sort(names)
    return names[1]
end
local kb = pick(addon.default_keyboard_layouts, "QWERTZ_100%")
local mouse = pick(addon.default_mouse_layouts, "Layout_4x3")
local pad = pick(addon.default_controller_layouts, "xbox")

-- SavedVariables arrive after the files ran and before ADDON_LOADED.
keyui_settings = {
    show_keyboard = true,
    show_mouse = true,
    show_controller = true,
    tutorial_completed = true,
    stay_open_in_combat = false,   -- the setting before the combat modes; migrated on load
    layout_current_keyboard = { [kb] = addon.default_keyboard_layouts[kb] },
    key_bind_settings_keyboard = { currentboard = kb },
    layout_current_mouse = { [mouse] = addon.default_mouse_layouts[mouse] },
    key_bind_settings_mouse = { currentboard = mouse },
    layout_current_controller = { [pad] = addon.default_controller_layouts[pad] },
    key_bind_settings_controller = { currentboard = pad },
}

---------------------------------------------------------------------------
-- Game state
---------------------------------------------------------------------------

local S = H.state
S.spells = {
    Fireball = { id = 133, texture = 135812 },
    Frostbolt = { id = 116, texture = 135846 },
    Blink = { id = 1953, texture = 135736 },
    ["Arcane Shot"] = { id = 3044, texture = nil },   -- icon not loaded yet
}
S.macros = { Heal = 135907 }
-- The interface bindings the right-click menu lists. Blizzard's categories name a global
-- string (BINDING_HEADER_MOVEMENT); an addon may name its category anything, here after
-- its own global frame, so _G[category] is a table (issue #86).
CreateFrame("Frame", "HarnessBindAddon", UIParent)
S.binding_list = {
    { "MOVEFORWARD", "BINDING_HEADER_MOVEMENT" },
    { "HARNESSBINDADDON_TOGGLE", "HarnessBindAddon" },
    { "HARNESSBINDADDON_OPTIONS", "ADDONS" },
}

local function spell_action(id, texture) return { kind = "spell", id = id, texture = texture } end
S.actions = {
    [1] = spell_action(133, 135812),
    [2] = spell_action(116, 135846),
    [3] = { kind = "item", id = 6948, texture = nil },  -- item whose icon arrives later
    [4] = spell_action(1953, 135736),
    -- 5 empty
    [6] = spell_action(2139, 135856),
    [13] = spell_action(1459, 135932),                 -- page 2 slot 1, Bartender BT4Button13
    [14] = spell_action(1460, 135933),
    [25] = spell_action(122, 135848),                  -- MULTIACTIONBAR3BUTTON1
    [61] = spell_action(118, 136071),                  -- MULTIACTIONBAR1BUTTON1
    [62] = spell_action(475, 136082),                  -- MULTIACTIONBAR1BUTTON2
    [73] = spell_action(1752, 132282),                 -- bonus bar 1 (stealth) slot 1
}
S.bindings = {
    ["1"] = "ACTIONBUTTON1", ["2"] = "ACTIONBUTTON2", ["3"] = "ACTIONBUTTON3",
    ["4"] = "ACTIONBUTTON4", ["5"] = "ACTIONBUTTON5", ["6"] = "ACTIONBUTTON6",
    ["SHIFT-1"] = "MULTIACTIONBAR1BUTTON1", ["SHIFT-2"] = "MULTIACTIONBAR3BUTTON1",
    ["CTRL-1"] = "MULTIACTIONBAR1BUTTON2", ["ALT-CTRL-1"] = "Spell Blink",
    ["Q"] = "Spell Fireball", ["E"] = "Macro Heal", ["R"] = "Spell Arcane Shot",
    ["W"] = "MOVEFORWARD", ["F"] = "CLICK BT4Button13:Keybind",
    ["F1"] = "ACTIONBUTTON2", ["SHIFT-F1"] = "MULTIACTIONBAR1BUTTON1",
    ["BUTTON3"] = "ACTIONBUTTON4", ["PADDUP"] = "ACTIONBUTTON1", ["PADLSHOULDER"] = "Spell Frostbolt",
}

---------------------------------------------------------------------------
-- Oracle
---------------------------------------------------------------------------

local MULTIBAR_OFFSETS = { [1] = 60, [2] = 48, [3] = 24, [4] = 36, [5] = 144, [6] = 156, [7] = 168 }

local function modifier_string()
    return (S.mods.alt and "ALT-" or "") .. (S.mods.ctrl and "CTRL-" or "") .. (S.mods.shift and "SHIFT-" or "")
end

-- Blizzard's ACTIONBUTTON paging (ActionButton.lua: page and bonus bar offset).
local function actionbutton_slot(n)
    if S.page == 1 and S.bonusbar >= 1 and S.bonusbar <= 4 then
        return n + (S.bonusbar + 5) * 12
    elseif S.page == 1 and S.bonusbar == 5 then
        return n + 10 * 12
    end
    return n + (S.page - 1) * 12
end

-- What the key bound to `binding` should show and what clicking it should use.
-- Returns texture (nil: no icon), click slot (nil: click does nothing) and whether the
-- oracle knows this kind of binding at all.
local function expect(binding)
    local n = binding:match("^ACTIONBUTTON(%d+)$")
    if n then
        local slot = actionbutton_slot(tonumber(n))
        local a = S.actions[slot]
        return a and a.texture, slot, true
    end
    local bar, b = binding:match("^MULTIACTIONBAR(%d+)BUTTON(%d+)$")
    if bar then
        local slot = MULTIBAR_OFFSETS[tonumber(bar)] + tonumber(b)
        local a = S.actions[slot]
        return a and a.texture, a and slot or nil, true
    end
    local bt4 = binding:match("^CLICK BT4Button(%d+):Keybind$")
    if bt4 then
        local frame = _G["BT4Button" .. bt4]
        local slot = frame and tonumber(frame:GetAttribute("action")) or tonumber(bt4)
        local a = S.actions[slot]
        return a and a.texture, (a and a.texture) and slot or nil, true
    end
    local spell = binding:match("^Spell (.+)$")
    if spell then
        local s = S.spells[spell]
        return s and s.texture, nil, true
    end
    local macro = binding:match("^Macro (.+)$")
    if macro then
        return S.macros[macro], nil, true
    end
    return nil, nil, false
end

local DEVICES = {
    { "kb", "keys_keyboard" },
    { "mouse", "keys_mouse" },
    { "pad", "keys_controller" },
}

local MODIFIER_KEYS = { LALT = true, RALT = true, LCTRL = true, RCTRL = true, LSHIFT = true, RSHIFT = true }

local problems = 0
local function problem(line)
    problems = problems + 1
    emit("PROBLEM " .. line)
end

-- check_clicks: false skips the click comparison (paging during combat is a documented
-- limitation: the click keeps the slot of the last out-of-combat sync).
local function inspect(step, opts)
    opts = opts or {}
    emit(("== %s  open=%s mods=%s page=%d bonus=%d lockdown=%s"):format(step, tostring(addon.open),
        modifier_string() == "" and "-" or modifier_string(), S.page, S.bonusbar, tostring(S.lockdown)))

    -- opts.layer: the layer the keys should show when a modifier checkbox pins one.
    local mods = opts.layer or modifier_string()
    for _, device in ipairs(DEVICES) do
        local tag, field = device[1], device[2]
        local keys = addon[field] or {}
        for i = 1, #keys do
            local button = keys[i]
            local raw = button.raw_key or ""
            local shown_icon = button.icon and button.icon:IsShown() and button.icon:GetTexture() or nil
            local left, right = H.click_slot(button, "LeftButton"), H.click_slot(button, "RightButton")
            local binding = button.binding or ""
            if binding ~= "" or shown_icon or left then
                emit(("  %s %-10s bind=%-26s slot=%-4s icon=%-8s text=%-8s click=%s/%s"):format(
                    tag, raw, binding, tostring(button.active_slot or button.slot),
                    tostring(shown_icon), tostring(button.short_key and button.short_key:GetText()),
                    tostring(left), tostring(right)))
            end

            -- Whatever is on screen has to be right, whether or not KeyUI thinks it is open.
            if opts.oracle ~= false and button:IsVisible() and raw ~= "" and not MODIFIER_KEYS[raw] then
                -- What the client reports with overrides checked, as KeyUI asks.
                -- KeyUI shows a key it routes for Mouseover Cast as the spell binding
                -- the route stands for (in a fight that can still be the old spell).
                local override = S.overrides[mods .. raw]
                local routed = override and override:match("^CLICK KeyUISpellCast:(.+)$")
                if routed then
                    override = "Spell " .. routed
                end
                local want_binding = override or S.bindings[mods .. raw] or ""
                local where = ("%s %s %s"):format(step, tag, mods .. raw)
                if binding ~= want_binding then
                    problem(("%s: binding %q, expected %q"):format(where, binding, want_binding))
                elseif want_binding ~= "" then
                    local want_tex, want_click, known = expect(want_binding)
                    if known then
                        if shown_icon ~= want_tex then
                            problem(("%s (%s): icon %s, expected %s"):format(where, want_binding,
                                tostring(shown_icon), tostring(want_tex)))
                        end
                        if opts.check_clicks ~= false and left ~= want_click then
                            problem(("%s (%s): left click uses %s, expected %s"):format(where, want_binding,
                                tostring(left), tostring(want_click)))
                        end
                    end
                end
                if opts.check_clicks ~= false and right ~= nil then
                    problem(("%s: right click uses slot %s, expected nothing"):format(where, tostring(right)))
                end
            end
        end
    end

    for i = 1, #H.errors do
        problem(step .. ": Lua error: " .. H.errors[i])
    end
    for i = 1, #H.blocked do
        problem(step .. ": ADDON_ACTION_BLOCKED " .. H.blocked[i])
    end
    wipe(H.errors)
    wipe(H.blocked)
end

-- A click on a check button that leaves it checked or unchecked as asked, whatever it was.
local function click_to(checkbox, checked)
    checkbox:SetChecked(not checked)
    checkbox:Click()
end

local function step(name, fn, opts)
    H.protected_call(fn)
    H.flush()
    inspect(name, opts)
end

-- A key that takes keyboard, wheel or gamepad input swallows it: nothing reaches the
-- game's bindings (beta4 report: "no input for the first 30 seconds while KeyUI is open").
-- Only the key hovered in edit mode may take input.
local LOCK_FIELDS = { keys_keyboard = "keyboard_locked", keys_mouse = "mouse_locked",
    keys_controller = "controller_locked" }
local function check_no_capture(where)
    local count, first = 0, nil
    for _, device in ipairs(DEVICES) do
        local field = device[2]
        for _, button in ipairs(addon[field] or {}) do
            local editing = addon[LOCK_FIELDS[field]] == false and button == addon.current_hovered_button
            if not editing and (button:IsKeyboardEnabled() or button:IsMouseWheelEnabled()
                or button:IsGamePadButtonEnabled()) then
                count = count + 1
                first = first or ("%s %s"):format(device[1], tostring(button.raw_key))
            end
        end
    end
    if count > 0 then
        problem(("%s: %d keys take key input and swallow it (first: %s)"):format(where, count, first))
    end
end

local function toggle_minimap()
    H.ldb.OnClick(nil, "LeftButton")
end

-- The device frames on screen, by name ("" when there are none).
local function shown_devices()
    local shown = {}
    for _, field in ipairs({ "keyboard_frame", "mouse_image", "mouse_frame", "controller_frame" }) do
        if addon[field] and addon[field]:IsShown() then shown[#shown + 1] = field end
    end
    return table.concat(shown, " ")
end

---------------------------------------------------------------------------
-- The session
---------------------------------------------------------------------------

step("01 login", function()
    H.addon_loaded()
    H.fire("PLAYER_LOGIN")
    H.fire("UPDATE_BINDINGS")
end, { oracle = false })

if H.search_tagged_buttons and #H.search_tagged_buttons > 0 then
    problem("settings: buttons with search tags taint the Options search (WoWUIBugs#873): "
        .. table.concat(H.search_tagged_buttons, ", "))
end

-- The saved variables above still carry stay_open_in_combat, as every install does
-- before its first login with combat modes.
if keyui_settings.combat_mode ~= "close" or keyui_settings.stay_open_in_combat ~= nil then
    problem(("01 login: stay_open_in_combat=false became combat_mode %s (old key: %s)"):format(
        tostring(keyui_settings.combat_mode), tostring(keyui_settings.stay_open_in_combat)))
end

step("02 open", function() SlashCmdList["KeyUI"]("") end)
check_no_capture("02 open")

-- Controller keys show their glyph where the client has the atlas, their name elsewhere;
-- never markup for an atlas the client does not know.
do
    local glyphs = 0
    for _, button in ipairs(addon.keys_controller or {}) do
        local text = button.short_key and button.short_key:GetText() or ""
        local atlas = text:match("^|A:([^:]+):")
        if atlas then
            glyphs = glyphs + 1
            if not C_Texture.GetAtlasInfo(atlas) then
                problem(("02 open: pad %s shows unknown atlas %s"):format(tostring(button.raw_key), atlas))
            end
        end
    end
    if H.modern and glyphs == 0 then
        problem("02 open: no controller key shows a glyph")
    end
end

step("03 hold shift", function() H.set_modifier("shift", true) end)
step("04 hold ctrl+shift", function() H.set_modifier("ctrl", true) end)
step("05 release shift", function() H.set_modifier("shift", false) end)
step("06 hold alt+ctrl", function() H.set_modifier("alt", true) end)
step("07 release all", function()
    H.set_modifier("alt", false)
    H.set_modifier("ctrl", false)
end)

step("08 page 2", function()
    S.page = 2
    H.fire("ACTIONBAR_PAGE_CHANGED")
end)
step("09 page 1", function()
    S.page = 1
    H.fire("ACTIONBAR_PAGE_CHANGED")
end)

step("10 stealth bonus bar", function()
    S.bonusbar = 1
    H.fire("UPDATE_BONUS_ACTIONBAR")
end)
step("11 bonus bar off", function()
    S.bonusbar = 0
    H.fire("UPDATE_BONUS_ACTIONBAR")
end)

step("12 slot 5 filled", function()
    S.actions[5] = spell_action(10, 135857)
    H.fire("ACTIONBAR_SLOT_CHANGED", 5)
end)

-- An icon that was not available when the key was drawn: item data and spell textures
-- can arrive after the first query. Nothing announces it to KeyUI directly; the frequent
-- state events have to pick it up.
step("13 late icons arrive", function()
    S.actions[3].texture = 133971
    S.spells["Arcane Shot"].texture = 132218
    H.fire("ACTIONBAR_UPDATE_STATE")
    H.fire("SPELL_UPDATE_ICON")
end)

step("13b Bartender pages its button", function()
    bt4_button:SetAttribute("action", 14)
    H.fire("ACTIONBAR_UPDATE_STATE")
end)
step("13c Bartender pages back", function()
    bt4_button:SetAttribute("action", 13)
    H.fire("ACTIONBAR_UPDATE_STATE")
end)

step("14 binding added", function()
    S.bindings["T"] = "ACTIONBUTTON6"
    H.fire("UPDATE_BINDINGS")
end)

-- A binding that changed without UPDATE_BINDINGS reaching KeyUI. The next full refresh
-- has to show it.
step("15 binding changed silently", function()
    S.bindings["G"] = "ACTIONBUTTON2"
    S.page = 1
    H.fire("ACTIONBAR_PAGE_CHANGED")
end)

-- Alt+Z (or a cinematic) hides UIParent and shows it again; KeyUI never closed.
step("16 UIParent hidden and shown", function()
    UIParent:Hide()
    H.flush()
    UIParent:Show()
end)
step("17 page 2 after Alt+Z", function()
    S.page = 2
    H.fire("ACTIONBAR_PAGE_CHANGED")
end)
step("18 page 1 after Alt+Z", function()
    S.page = 1
    H.fire("ACTIONBAR_PAGE_CHANGED")
end)

-- Make sure KeyUI is open whatever the Alt+Z steps left behind.
step("19 reopen", function()
    if not addon.open then SlashCmdList["KeyUI"]("") end
end)

step("20 combat, stay open", function()
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
end)
check_no_capture("20 combat, stay open")
step("21 shift in combat", function() H.set_modifier("shift", true) end)
step("22 ctrl+shift in combat", function() H.set_modifier("ctrl", true) end)
step("23 release in combat", function()
    H.set_modifier("ctrl", false)
    H.set_modifier("shift", false)
end)
-- The controls that move, scale or hide KeyUI's frames, and the menu entries that call
-- SetBinding, are all refused by the client in combat (issue #74). Using them during a
-- fight must not reach the client at all.
step("23b controls used in combat", function()
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.active_control_tab = "keyboard"
    H.run_script(controls.size_slider, "OnValueChanged", 1.25)
    H.run_script(addon.controller_frame, "OnMouseDown", "LeftButton")
    H.run_script(addon.controller_frame, "OnMouseUp", "LeftButton")
    local key
    for _, button in ipairs(addon.keys_keyboard) do
        if button.raw_key == "Q" then key = button end
    end
    addon:handle_drag_or_size(key, "LeftButton")
    addon:handle_release(key, "LeftButton")
    wipe(H.menu_actions)
    H.run_script(key, "OnMouseUp", "RightButton")
    if H.menu_actions.Unbind then H.menu_actions.Unbind() end
    controls:Hide()
end)
if (addon.keyboard_frame and addon.keyboard_frame:GetScale() or 1) ~= 1 then
    problem("23b controls used in combat: keyboard frame scaled in combat")
end

step("24 page 2 in combat", function()
    S.page = 2
    H.fire("ACTIONBAR_PAGE_CHANGED")
end, { check_clicks = false })
step("25 combat ends", function()
    H.leave_combat()
end)
step("26 page 1", function()
    S.page = 1
    H.fire("ACTIONBAR_PAGE_CHANGED")
end)

step("27 combat closes KeyUI", function()
    keyui_settings.combat_mode = "close"
    H.enter_combat()
    if addon.open or shown_devices() ~= "" then
        problem(("27 combat closes KeyUI: open=%s, on screen: %s"):format(
            tostring(addon.open), shown_devices()))
    end
    S.page = 2
    H.fire("ACTIONBAR_PAGE_CHANGED")
    S.actions[7] = spell_action(11, 135858)
    H.fire("ACTIONBAR_SLOT_CHANGED", 7)
    H.leave_combat()
end, { oracle = false })
step("28 reopened after combat", function()
    if not addon.open then SlashCmdList["KeyUI"]("") end
end)

step("29 closed by minimap", function() toggle_minimap() end, { oracle = false })
step("30 reopened after changes", function()
    S.page = 1
    H.fire("ACTIONBAR_PAGE_CHANGED")
    S.bindings["7"] = "ACTIONBUTTON7"
    H.fire("UPDATE_BINDINGS")
    H.set_modifier("shift", true)   -- pressed while KeyUI was closed
    toggle_minimap()
end)

-- The Controls window: built on first use, so nothing above ran its code.
step("30b controls window", function()
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.keyboard_frame.controls_button:Click()
    click_to(controls.empty_keys_cb, true)
    click_to(controls.empty_keys_cb, false)
    controls.close_button:Click()
end)

-- Right-click on a key: the assignment menu (spells, macros, interface bindings) is built.
step("30c right-click menu", function()
    H.menu_entries = 0
    wipe(H.menu_texts)
    local key
    for _, button in ipairs(addon.keys_keyboard) do
        if button.raw_key == "Q" then key = button end
    end
    H.run_script(key, "OnMouseUp", "RightButton")
end, { oracle = false })
-- Spells, Macro, Interface and Unbind, at least one spell tab, and under Interface one
-- entry per binding category and per binding.
local interface_entries = #S.binding_list
do
    local categories = {}
    for _, entry in ipairs(S.binding_list) do
        if not categories[entry[2]] then
            categories[entry[2]] = true
            interface_entries = interface_entries + 1
        end
    end
end
if (H.menu_entries or 0) < #(addon.spells_tab_order or {}) + 4 + interface_entries then
    problem(("30c right-click menu: only %d entries built"):format(H.menu_entries or 0))
end
-- A category shows its global string where it has one, and its own name otherwise.
for _, text in ipairs({ "Movement", "Move Forward", "AddOns", "HarnessBindAddon", "HARNESSBINDADDON_TOGGLE" }) do
    if not H.menu_texts[text] then
        problem(("30c right-click menu: no %q entry under Interface"):format(text))
    end
end

-- Issue #76: Forever and Classic list each rank of a spell under the same name. The
-- spell menu names the rank, and the rank picked is the one that ends up on the key:
-- picked up from its spellbook slot for an action bar key, bound as "Spell Name(Rank N)"
-- otherwise. A spell with a single rank keeps its plain "Spell Name" binding.
local function menu_entry(pattern)
    for text, fn in pairs(H.menu_actions) do
        if text:find(pattern) then return text, fn end
    end
end
local function keyboard_key(raw)
    for _, button in ipairs(addon.keys_keyboard) do
        if button.raw_key == raw then return button end
    end
end
step("30d spell ranks", function()
    local saved_bindings = {}
    for k, v in pairs(S.bindings) do saved_bindings[k] = v end
    S.spells.Fireball.rank = "Rank 2"
    S.spells["Fireball(Rank 1)"] = { name = "Fireball", rank = "Rank 1", id = 143, texture = 135812 }
    addon:load_spellbook()

    local low_slot
    for i, entry in ipairs(H.spell_list()) do
        if entry.key == "Fireball(Rank 1)" then low_slot = i end
    end

    -- Q holds no action slot: the menu binds the spell itself.
    wipe(H.menu_actions)
    H.run_script(keyboard_key("Q"), "OnMouseUp", "RightButton")
    local low_text, low_fn = menu_entry("^Fireball .*%(Rank 1%)")
    local high_text = menu_entry("^Fireball .*%(Rank 2%)")
    local _, frost_fn = menu_entry("^Frostbolt$")
    if not (low_text and high_text) then
        problem("30d spell ranks: the spell menu does not name both Fireball ranks")
    end
    local function bound_to(command)
        for _, action in pairs(S.bindings) do
            if action == command then return true end
        end
    end
    if low_fn then
        low_fn()
        if not bound_to("Spell Fireball(Rank 1)") then
            problem("30d spell ranks: Fireball Rank 1 not bound as 'Spell Fireball(Rank 1)'")
        end
    end
    if frost_fn then
        frost_fn()
        if not bound_to("Spell Frostbolt") then
            problem("30d spell ranks: single-rank Frostbolt not bound as 'Spell Frostbolt'")
        end
    else
        problem("30d spell ranks: no plain 'Frostbolt' entry in the spell menu")
    end

    -- Key 1 shows an action bar slot (Shift is still held from step 30: slot 61): the
    -- spell goes there from its spellbook slot.
    wipe(H.menu_actions)
    H.last_pickup = nil
    local bar_key = keyboard_key("1")
    if not bar_key.slot then problem("30d spell ranks: key 1 shows no action slot") end
    H.run_script(bar_key, "OnMouseUp", "RightButton")
    _, low_fn = menu_entry("^Fireball .*%(Rank 1%)")
    if low_fn then
        low_fn()
        if not (H.last_pickup and H.last_pickup.slot == low_slot) then
            problem(("30d spell ranks: Fireball Rank 1 picked up as %s, not from spellbook slot %s"):format(
                H.last_pickup and (H.last_pickup.slot and "slot " .. H.last_pickup.slot
                    or "spell " .. tostring(H.last_pickup.id)) or "nothing", tostring(low_slot)))
        end
    end

    S.spells["Fireball(Rank 1)"] = nil
    S.spells.Fireball.rank = nil
    wipe(S.bindings)
    for k, v in pairs(saved_bindings) do S.bindings[k] = v end
    addon:load_spellbook()
    H.fire("UPDATE_BINDINGS")
end, { oracle = false })

-- The report a tester sends: it must build, and mention every visible bound key.
step("31 /keyui report", function()
    H.last_popup_text = nil
    SlashCmdList["KeyUI"]("report")
end, { oracle = false })
if addon.BuildDiagnosticReport then
    local report = H.last_popup_text or ""
    -- Shift is still held from step 30, so key 1 shows and clicks its Shift layer.
    if not report:find("^KeyUI ") or not report:find("kb[", 1, true)
        or not report:find("1=MULTIACTIONBAR1BUTTON1 s61 H+ I+ C61", 1, true) then
        problem("31 /keyui report: unexpected report text: " .. report:sub(1, 200))
    end
    if not report:find(" capture=0 keypress=", 1, true) then
        problem("31 /keyui report: no 'capture=0 keypress=' in: " .. report:sub(1, 300))
    end
    if report:find("\n", 1, true) then
        problem("31 /keyui report: contains a line break; the popup edit box is single-line")
    end
    emit("  report: " .. report:sub(1, 400))
end

-- The profile string is far longer than the letter limit a pooled popup may still carry
-- from a Blizzard dialog (issue #72).
step("31b profile export", function()
    H.last_popup_text = nil
    StaticPopup1.EditBox:SetMaxLetters(24)   -- a Blizzard dialog used the popup since
    StaticPopup_Show("KEYUI_EXPORT_PROFILE")
end, { oracle = false })
if #(H.last_popup_text or "") <= 24 then
    problem(("31b profile export: string cut to %d letters"):format(#(H.last_popup_text or "")))
end

-- A custom layout whose name holds a "%": the delete confirmation formats its text.
step("31c delete a layout named with %", function()
    keyui_settings.layout_edited_keyboard["50% keys"] = { { "Q", 0, 0, 60, 60 } }
    addon.active_control_tab = "keyboard"
    addon:confirm_delete_layout("50% keys")
    if H.last_popup_info and H.last_popup_info.OnAccept then
        H.last_popup_info.OnAccept(StaticPopup1)
    end
end, { oracle = false })
if keyui_settings.layout_edited_keyboard["50% keys"] then
    problem("31c delete a layout named with %: layout still there")
end

-- Fill Gaps (issue #77): without the frame background every shown keyboard key has its
-- dark plate behind it, and a key that is not shown (Shift+click delete, pool release)
-- has none.
local function check_gap_fills(where, want_plates)
    local shown, plates, stray = 0, 0, 0
    for _, button in ipairs(addon.key_button_pools.keyboard) do
        local plate_shown = button.gap_fill and button.gap_fill:IsShown()
        if button:IsShown() then
            shown = shown + 1
            if plate_shown then plates = plates + 1 end
        elseif plate_shown then
            stray = stray + 1
        end
    end
    local want = want_plates and shown or 0
    if shown == 0 or plates ~= want or stray ~= 0 then
        problem(("%s: %d keys shown, %d with a gap fill (expected %d), %d gap fills on hidden keys")
            :format(where, shown, plates, want, stray))
    end
end

step("31d fill gaps", function()
    keyui_settings.show_keyboard_background = false
    keyui_settings.fill_keyboard_gaps = true
    addon:ApplyFrameBackgrounds()
end, { oracle = false })
check_gap_fills("31d fill gaps", true)
step("31e fill gaps, key deleted", function()
    addon.keys_keyboard[#addon.keys_keyboard]:Hide()
end, { oracle = false })
check_gap_fills("31e fill gaps, key deleted", true)
step("31f fill gaps, keys rebuilt", function() addon:refresh_layouts() end)
check_gap_fills("31f fill gaps, keys rebuilt", true)
step("31g background on again", function()
    keyui_settings.show_keyboard_background = true
    addon:ApplyFrameBackgrounds()
end, { oracle = false })
check_gap_fills("31g background on again", false)
keyui_settings.fill_keyboard_gaps = false

-- Frame Buttons (issue #77): the buttons on top of the device frames are faded
-- ("transparent"), shown only while the pointer is over their frame ("mouseover") or
-- never ("hidden").
local FRAME_BUTTONS = {
    keyboard_frame = { "close_button", "controls_button", "options_button", "menu_button" },
    mouse_image = { "close_button", "menu_button" },
    controller_frame = { "close_button", "controls_button", "options_button", "menu_button" },
}
local function check_frame_buttons(where, want_shown)
    for frame_name, names in pairs(FRAME_BUTTONS) do
        local frame = addon[frame_name]
        local want = want_shown == true or want_shown == frame_name
        for _, name in ipairs(names) do
            local button = frame and frame[name]
            if not button then
                problem(("%s: %s.%s missing"):format(where, frame_name, name))
            elseif button:IsShown() ~= want then
                problem(("%s: %s.%s %s"):format(where, frame_name, name, want and "hidden" or "shown"))
            end
        end
    end
end

step("31h frame buttons hidden", function()
    addon:SetFrameButtonsMode("hidden")
    addon.keyboard_frame._mouse_over = true
end, { oracle = false })
check_frame_buttons("31h frame buttons hidden", false)
step("31i frame buttons mouseover, pointer on the keyboard", function()
    addon:SetFrameButtonsMode("mouseover")
end, { oracle = false })
check_frame_buttons("31i frame buttons mouseover, pointer on the keyboard", "keyboard_frame")
-- The arrow menu opens above the frame: its button stays while the menu is open.
local open_menu = CreateFrame("Frame")
step("31j frame buttons mouseover, pointer in the menu", function()
    addon.keyboard_frame._open_menu = open_menu
    addon.keyboard_frame._mouse_over = false
end, { oracle = false })
check_frame_buttons("31j frame buttons mouseover, pointer in the menu", "keyboard_frame")
step("31k frame buttons mouseover, pointer away", function()
    open_menu:Hide()
end, { oracle = false })
check_frame_buttons("31k frame buttons mouseover, pointer away", false)
addon.keyboard_frame._open_menu = nil
step("31l frame buttons transparent", function()
    addon:SetFrameButtonsMode("transparent")
end, { oracle = false })
check_frame_buttons("31l frame buttons transparent", true)
if addon.keyboard_frame.close_button:GetAlpha() ~= 0.15 then
    problem(("31l frame buttons transparent: close button alpha %s, expected 0.15")
        :format(tostring(addon.keyboard_frame.close_button:GetAlpha())))
end

-- With the frame buttons hidden, /keyui controls and /keyui options lead to the Controls
-- window and the Options panel, in and out of combat.
step("31m /keyui controls", function()
    local controls = addon:get_controls_frame()
    controls:Hide()
    SlashCmdList["KeyUI"]("controls")
end, { oracle = false })
if not (addon.controls_frame and addon.controls_frame:IsShown()) then
    problem("31m /keyui controls: the Controls window did not open")
end
step("31n /keyui controls again", function() SlashCmdList["KeyUI"]("controls") end, { oracle = false })
if addon.controls_frame:IsShown() then
    problem("31n /keyui controls again: the Controls window did not close")
end
step("31o /keyui options", function() SlashCmdList["KeyUI"]("options") end, { oracle = false })
step("31p frame buttons and /keyui controls in combat", function()
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    addon:SetFrameButtonsMode("mouseover")
    SlashCmdList["KeyUI"]("controls")
    SlashCmdList["KeyUI"]("controls")
    SlashCmdList["KeyUI"]("options")
    addon:SetFrameButtonsMode("transparent")
    H.leave_combat()
    keyui_settings.combat_mode = "close"
end, { oracle = false })
check_frame_buttons("31p frame buttons and /keyui controls in combat", true)

-- Edit Layout clears the modifier checkboxes; the keys have to leave the pinned layer
-- with them, in edit mode and after Cancel (issue #73).
step("32 shift released", function() H.set_modifier("shift", false) end)
step("33 shift checkbox", function()
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.keyboard_frame.controls_button:Click()
    click_to(controls.shift_cb, true)
end, { layer = "SHIFT-" })
step("34 edit layout", function()
    addon.controls_frame.edit_layout_button:Click()
end, { check_clicks = false })
-- Edit mode: the hovered key takes key input (that is how a key is renamed) ...
step("34b hover a key in edit mode", function()
    local key
    for _, button in ipairs(addon.keys_keyboard) do
        if button.raw_key == "Q" then key = button end
    end
    H.run_script(key, "OnEnter")
end, { check_clicks = false, oracle = false })
if not (addon.current_hovered_button and addon.current_hovered_button:IsKeyboardEnabled()) then
    problem("34b hover a key in edit mode: the hovered key takes no key input")
end
check_no_capture("34b hover a key in edit mode")
-- ... and gives it up when the edit ends, although the pointer never left it.
step("35 edit cancelled", function()
    addon.edit_layout_dialog.cancel_button:Click()
    if addon.controls_frame then addon.controls_frame:Hide() end
end)
check_no_capture("35 edit cancelled")
if addon.current_hovered_button then
    H.run_script(addon.current_hovered_button, "OnLeave")
end

---------------------------------------------------------------------------
-- Saving layouts: Edit Layout, Save, enter a name, Save.
---------------------------------------------------------------------------

local DEVICE_SETTINGS = {
    keyboard = { edited = "layout_edited_keyboard", current = "layout_current_keyboard",
        bind = "key_bind_settings_keyboard", defaults = "default_keyboard_layouts" },
    mouse = { edited = "layout_edited_mouse", current = "layout_current_mouse",
        bind = "key_bind_settings_mouse", defaults = "default_mouse_layouts" },
    controller = { edited = "layout_edited_controller", current = "layout_current_controller",
        bind = "key_bind_settings_controller", defaults = "default_controller_layouts" },
}

local function save_layout_as(device, name)
    H.last_popup = nil
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.active_control_tab = device
    addon.controls_frame.edit_layout_button:Click()
    addon.edit_layout_dialog.save_button:Click()
    addon.name_input_dialog.input_box:SetText(name)
    addon.name_input_dialog.save_button:Click()
end

-- The name dialog is left open (refused name) or a popup asks: back out of the edit.
local function abandon_edit()
    if addon.name_input_dialog and addon.name_input_dialog:IsShown() then
        addon.name_input_dialog.cancel_button:Click()
    end
    if addon.edit_layout_dialog and addon.edit_layout_dialog:IsShown() then
        addon.edit_layout_dialog.cancel_button:Click()
    end
    if addon.controls_frame then addon.controls_frame:Hide() end
end

local SAVED_NAMES = { keyboard = "My Board", mouse = "My Mouse", controller = "My Pad" }

step("36 save a layout on each device", function()
    for _, device in ipairs({ "keyboard", "mouse", "controller" }) do
        save_layout_as(device, SAVED_NAMES[device])
    end
    if addon.controls_frame then addon.controls_frame:Hide() end
end)
for device, name in pairs(SAVED_NAMES) do
    local names = DEVICE_SETTINGS[device]
    if not keyui_settings[names.edited][name] then
        problem(("36 save: %s layout %q not saved"):format(device, name))
    end
    local board = keyui_settings[names.bind].currentboard
    if board ~= name then
        problem(("36 save: %s currentboard is %q, expected %q"):format(device, tostring(board), name))
    end
end

-- W is bound to MOVEFORWARD and shows a 30x30 arrow. Its saved row keeps the key's full
-- icon size, or the icon stays small once the key is renamed and rebound (issue #83).
do
    local arrow
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() and button.raw_key == "W" then
            arrow = math.floor(button.icon:GetWidth() + 0.5)
        end
    end
    if arrow ~= 30 then
        problem(("36 save: W shows a %s px icon, expected the 30 px movement arrow"):format(tostring(arrow)))
    end
    local row
    for _, saved in ipairs(keyui_settings.layout_edited_keyboard[SAVED_NAMES.keyboard] or {}) do
        if saved[1] == "W" then row = saved end
    end
    if not row then
        problem("36 save: the saved keyboard layout has no row for W")
    elseif row[6] ~= 50 or row[7] ~= 50 then
        problem(("36 save: W saved with a %sx%s icon, expected 50x50"):format(tostring(row[6]), tostring(row[7])))
    end
end

-- A custom layout under a built-in layout's name is hidden by the built-in one the next
-- time KeyUI opens; none of the ways to name a layout may produce one.
step("37 built-in layout names refused", function()
    save_layout_as("keyboard", kb)
    if not (addon.name_input_dialog and addon.name_input_dialog:IsShown()) then
        problem("37 built-in names: the name dialog closed after a refused name")
    end
    abandon_edit()
    addon:RenameLayout("mouse", SAVED_NAMES.mouse, mouse)
    addon:CopyLayout("keyboard", SAVED_NAMES.keyboard, kb)
    local payload = addon:SerializeLayoutPayload("controller", pad, addon.default_controller_layouts[pad])
    addon:ImportLayoutString("controller", payload)
end)
for device, default_name in pairs({ keyboard = kb, mouse = mouse, controller = pad }) do
    if keyui_settings[DEVICE_SETTINGS[device].edited][default_name] then
        problem(("37 built-in names: custom %s layout saved as %q"):format(device, default_name))
    end
end
if not keyui_settings.layout_edited_mouse[SAVED_NAMES.mouse] then
    problem("37 built-in names: refused rename lost the mouse layout")
end
if not keyui_settings.layout_edited_controller[pad .. " (2)"] then
    problem(("37 built-in names: import not stored as %q"):format(pad .. " (2)"))
end

-- Layouts saved before that was refused: a custom keyboard layout named like the active
-- built-in one. After /reload layout_current and layout_edited hold separate copies, and
-- the layout menu does not exist yet when KeyUI opens.
local legacy_custom = { { "Q", 6, -6, 60, 60, 50, 50 }, { "W", 68, -6, 60, 60, 50, 50 } }
step("38 reopen a custom layout named like a built-in one", function()
    toggle_minimap()   -- close
    keyui_settings.layout_edited_keyboard[kb] = legacy_custom
    keyui_settings.layout_current_keyboard = { [kb] = {
        { "Q", 6, -6, 60, 60, 50, 50 }, { "W", 68, -6, 60, 60, 50, 50 } } }
    keyui_settings.key_bind_settings_keyboard.currentboard = kb
    addon.keyboard_selector = nil
    toggle_minimap()   -- open, as after /reload
end)
do
    local shown = 0
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then shown = shown + 1 end
    end
    if shown ~= #legacy_custom then
        problem(("38 legacy custom layout: %d keyboard keys shown, expected %d"):format(shown, #legacy_custom))
    end
end
-- And a built-in layout picked by a player who also has such a custom one stays built-in.
step("38b reopen the built-in layout of that name", function()
    toggle_minimap()
    keyui_settings.layout_current_keyboard = { [kb] = addon.default_keyboard_layouts[kb] }
    addon.keyboard_selector = nil
    toggle_minimap()
end)
do
    local shown = 0
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then shown = shown + 1 end
    end
    if shown ~= #addon.default_keyboard_layouts[kb] then
        problem(("38b built-in layout: %d keyboard keys shown, expected %d"):format(shown,
            #addon.default_keyboard_layouts[kb]))
    end
    keyui_settings.layout_edited_keyboard[kb] = nil
end

-- Saving over another custom layout asks first; saving the layout being edited does not.
local function one_key_layout() return { { "Q", 6, -6, 60, 60, 50, 50 } } end
step("39 save over the layout being edited", function()
    select_layout("keyboard", SAVED_NAMES.keyboard, keyui_settings.layout_edited_keyboard[SAVED_NAMES.keyboard])
    save_layout_as("keyboard", SAVED_NAMES.keyboard)
    abandon_edit()
end)
if H.last_popup == "KEYUI_LAYOUT_OVERWRITE" then
    problem("39 save over the edited layout: asked to replace it")
end
step("39b save over another layout, replace", function()
    keyui_settings.layout_edited_keyboard.Other = one_key_layout()
    save_layout_as("keyboard", "Other")
    if H.last_popup ~= "KEYUI_LAYOUT_OVERWRITE" then
        problem("39b save over another layout: no confirmation")
    elseif #keyui_settings.layout_edited_keyboard.Other ~= 1 then
        problem("39b save over another layout: replaced before the confirmation")
    else
        H.last_popup_info.OnAccept(StaticPopup1, StaticPopup1.data)
        StaticPopup1:Hide()
    end
    abandon_edit()
end)
if #keyui_settings.layout_edited_keyboard.Other <= 1
    or keyui_settings.key_bind_settings_keyboard.currentboard ~= "Other" then
    problem("39b save over another layout: not replaced after confirming")
end
step("39c save over another layout, cancel", function()
    keyui_settings.layout_edited_keyboard.Third = one_key_layout()
    save_layout_as("keyboard", "Third")
    if H.last_popup == "KEYUI_LAYOUT_OVERWRITE" and H.last_popup_info.OnCancel then
        H.last_popup_info.OnCancel(StaticPopup1, StaticPopup1.data)
        StaticPopup1:Hide()
        if not (addon.name_input_dialog and addon.name_input_dialog:IsShown()) then
            problem("39c cancel: the name dialog did not come back")
        end
    end
    abandon_edit()
end)
if #keyui_settings.layout_edited_keyboard.Third ~= 1 then
    problem("39c save over another layout: replaced although cancelled")
end

-- A layout saved before that fix: Q (bound to a spell) carries an arrow's 30x30 on a
-- 60x60 key, LEFT a 30x30 icon on a 40x40 key as on the built-in thumbpads.
local function shown_icon_sizes()
    local sizes = {}
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then
            sizes[button.raw_key] = math.floor(button.icon:GetWidth() + 0.5)
        end
    end
    return sizes
end
step("39d reopen a layout saved with a shrunken icon", function()
    keyui_settings.layout_edited_keyboard.Shrunk = {
        { "Q", 6, -6, 60, 60, 30, 30 }, { "LEFT", 68, -6, 40, 40, 30, 30 } }
    select_layout("keyboard", "Shrunk", keyui_settings.layout_edited_keyboard.Shrunk)
end)
do
    local sizes = shown_icon_sizes()
    if sizes.Q ~= 50 then
        problem(("39d shrunken icon: Q shows a %s px icon, expected 50"):format(tostring(sizes.Q)))
    end
    if sizes.LEFT ~= 30 then
        problem(("39d shrunken icon: LEFT shows a %s px icon, expected its own 30"):format(tostring(sizes.LEFT)))
    end
end

---------------------------------------------------------------------------
-- Key style and opacity (issue #77): keycap keys with a raised edge, or flat keys whose
-- icon fills the key; the opacity of the keys on every device.
---------------------------------------------------------------------------

-- Expected icon side per key and style. W shows the movement arrow in both styles, LEFT
-- is a 40x40 key with a 30x30 icon as on the built-in thumbpads, Z is unbound.
local STYLE_ICONS = {
    keycap = { Q = 50, W = 30, SPACE = 50, LEFT = 30 },
    flat = { Q = 58, W = 30, SPACE = 58, LEFT = 38 },
}
local function check_key_style(where, style)
    local seen = 0
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then
            seen = seen + 1
            local key = tostring(button.raw_key)
            if button.key_style ~= style then
                problem(("%s: %s has key style %s, expected %s"):format(where, key, tostring(button.key_style), style))
            end
            if button.edge:IsShown() ~= (style == "keycap") then
                problem(("%s: %s keycap edge %s"):format(where, key, button.edge:IsShown() and "shown" or "hidden"))
            end
            local bottom = button._backdrop and button._backdrop.insets.bottom
            if bottom ~= (style == "keycap" and 4 or 0) then
                problem(("%s: %s background inset %s at the bottom"):format(where, key, tostring(bottom)))
            end
            local _, _, _, _, raise = button.icon:GetPoint()
            if raise ~= (style == "keycap" and 4 or 0) then
                problem(("%s: %s icon raised by %s px"):format(where, key, tostring(raise)))
            end
            local want = STYLE_ICONS[style][key]
            local side = math.floor(button.icon:GetWidth() + 0.5)
            if want and side ~= want then
                problem(("%s: %s icon %s px, expected %d"):format(where, key, tostring(side), want))
            end
            if key == "Z" then
                local width, height = button.highlight:GetSize()
                local want_side = style == "keycap" and 50 or 58
                if not button.highlight:IsShown() or width ~= want_side or height ~= want_side then
                    problem(("%s: unbound Z highlight %sx%s, expected %dx%d"):format(where,
                        tostring(width), tostring(height), want_side, want_side))
                end
            end
        end
    end
    if seen ~= 5 then
        problem(("%s: %d keyboard keys shown, expected 5"):format(where, seen))
    end
end
local function check_key_opacity(where, alpha)
    for _, device in ipairs(DEVICES) do
        for _, button in ipairs(addon[device[2]] or {}) do
            if button:IsShown() and button:GetAlpha() ~= alpha then
                problem(("%s: %s %s alpha %s, expected %s"):format(where, device[1],
                    tostring(button.raw_key), tostring(button:GetAlpha()), tostring(alpha)))
            end
        end
    end
end

step("40a key style keycap", function()
    keyui_settings.show_empty_binds = true
    keyui_settings.layout_edited_keyboard.Styles = {
        { "Q", 6, -6, 60, 60 }, { "W", 68, -6, 60, 60 }, { "SPACE", 130, -6, 180, 60 },
        { "LEFT", 6, -68, 40, 40, 30, 30 }, { "Z", 68, -68, 60, 60 } }
    select_layout("keyboard", "Styles", keyui_settings.layout_edited_keyboard.Styles)
end)
check_key_style("40a key style keycap", "keycap")
check_key_opacity("40a key style keycap", 1)
step("40b key style flat from the arrow menu", function()
    H.menu_actions = {}
    addon.keyboard_frame.menu_button:Click()
    if not H.menu_actions.Flat then
        problem("40b key style flat: the keyboard arrow menu has no Flat entry")
    else
        H.menu_actions.Flat()
    end
end)
check_key_style("40b key style flat from the arrow menu", "flat")
step("40c key style flat, keys rebuilt", function() addon:refresh_layouts() end)
check_key_style("40c key style flat, keys rebuilt", "flat")
step("40d key opacity", function() addon:SetKeyOpacity(0.5) end)
check_key_opacity("40d key opacity", 0.5)
-- A bigger layout brings in keys that were not shown when the opacity was set.
step("40e key opacity, built-in layout", function()
    select_layout("keyboard", kb, addon.default_keyboard_layouts[kb])
end)
check_key_opacity("40e key opacity, built-in layout", 0.5)
-- In a fight the opacity follows at once; the style waits, as it swaps the backdrop of
-- the secure keys, and nothing may raise ADDON_ACTION_BLOCKED.
step("40f key style and opacity in combat", function()
    select_layout("keyboard", "Styles", keyui_settings.layout_edited_keyboard.Styles)
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    addon:SetKeyStyle("keycap")
    addon:SetKeyOpacity(0.8)
    addon:refresh_keys()
end)
check_key_style("40f key style and opacity in combat", "flat")
check_key_opacity("40f key style and opacity in combat", 0.8)
step("40g combat ends", function()
    H.leave_combat()
    keyui_settings.combat_mode = "close"
end)
check_key_style("40g combat ends", "keycap")
check_key_opacity("40g combat ends", 0.8)
-- A profile string can carry anything: unknown styles and out-of-range or NaN opacities
-- fall back.
step("40h imported key style and opacity checked", function()
    local cases = {
        { { key_style = "round", key_opacity = 5 }, "keycap", 1 },
        { { key_style = "flat", key_opacity = 0.05 }, "flat", 0.2 },
        { { key_opacity = 0 / 0 }, "keycap", 1 },
    }
    for i, case in ipairs(cases) do
        local settings = case[1]
        addon:NormalizeSettingTypes(settings)
        if settings.key_style ~= case[2] or settings.key_opacity ~= case[3] then
            problem(("40h import case %d: key style %s, opacity %s; expected %s, %s"):format(i,
                tostring(settings.key_style), tostring(settings.key_opacity), case[2], tostring(case[3])))
        end
    end
    addon:SetKeyOpacity(1)
    keyui_settings.show_empty_binds = false
end, { oracle = false })

---------------------------------------------------------------------------
-- Mouseover Cast for keys bound straight to a spell (issue #76): while the option is on,
-- such a key is overridden to KeyUI's button, which casts on the unit under the pointer.
---------------------------------------------------------------------------

-- The macro text a press of `key` runs through its override, or nil.
local function pressed_macro(key)
    local frame_name, button = (S.overrides[key] or ""):match("^CLICK ([^:]+):(.+)$")
    local frame = frame_name and _G[frame_name]
    if not frame or SecureButton_GetModifiedAttribute(frame, "type", button) ~= "macro" then
        return nil
    end
    return SecureButton_GetModifiedAttribute(frame, "macrotext", button)
end
-- want: key -> macro text, or false for a key that keeps its plain binding.
local function check_mouseover(where, want)
    local keys = {}
    for key in pairs(want) do keys[#keys + 1] = key end
    table.sort(keys)
    for _, key in ipairs(keys) do
        local text = want[key] or nil
        local got = pressed_macro(key)
        if got ~= text then
            problem(("%s: %s runs %s, expected %s"):format(where, key, tostring(got), tostring(text)))
        end
        if not text and S.overrides[key] then
            problem(("%s: %s overridden to %s"):format(where, key, S.overrides[key]))
        end
    end
end
local function check_report(where, fragment)
    local report = addon:BuildDiagnosticReport()
    if not report:find(fragment, 1, true) then
        problem(("%s: /keyui report lacks %q"):format(where, fragment))
    end
end

step("41a mouseover cast on", function()
    S.spells.Fireball.rank = "Rank 2"
    S.spells.Fireball.harmful = true
    S.spells["Fireball(Rank 1)"] = { name = "Fireball", rank = "Rank 1", id = 143, texture = 135812,
        harmful = true }
    S.spells.Frostbolt.harmful = true
    S.spells["Flash Heal"] = { id = 2061, texture = 135907, helpful = true }
    S.bindings.F6 = "Spell Fireball(Rank 1)"
    S.bindings.F7 = "Spell Flash Heal"
    S.bindings.F8 = "Spell Blink"
    S.cvars.enableMouseoverCast = true
    H.fire("SPELLS_CHANGED")
    H.fire("CVAR_UPDATE", "enableMouseoverCast", "1")
end)
check_mouseover("41a mouseover cast on", {
    F6 = "/cast [@mouseover,harm][] Fireball(Rank 1)",
    F7 = "/cast [@mouseover,help][] Flash Heal",
    F8 = false,   -- Blink is neither helpful nor harmful
})
check_report("41a mouseover cast on", "mouseover=on routed=")
-- SecureActionButton_OnClick acts on the edge ActionButtonUseKeyDown asks for; a button
-- registered for one edge only would ignore the key with the other setting.
do
    local button = _G.KeyUISpellCast
    local clicks = button and table.concat(button._clicks or {}, ",") or "nothing (no button)"
    if clicks ~= "AnyDown,AnyUp" then
        problem(("41a mouseover cast on: KeyUISpellCast registered for %s, expected AnyDown,AnyUp")
            :format(clicks))
    end
end
-- Its own overrides fire UPDATE_BINDINGS; the pass that follows writes nothing.
step("41b bindings unchanged", function()
    H.override_writes = 0
    H.fire("UPDATE_BINDINGS")
end)
if H.override_writes ~= 0 then
    problem(("41b bindings unchanged: %d override writes, expected none"):format(H.override_writes))
end
step("41c mouseover modifier", function()
    S.modified_clicks.MOUSEOVERCAST = "SHIFT"
    H.fire("UPDATE_BINDINGS")
end)
check_mouseover("41c mouseover modifier", {
    F6 = "/cast [mod:shift,@mouseover,harm][] Fireball(Rank 1)",
    F7 = "/cast [mod:shift,@mouseover,help][] Flash Heal",
})
-- In a fight nothing protected is written; the overrides set keep working, and the
-- binding changed meanwhile is picked up when the fight ends.
step("41d binding changed in combat", function()
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    S.bindings.F6 = "Spell Frostbolt"
    H.fire("UPDATE_BINDINGS")
end)
check_mouseover("41d binding changed in combat", {
    F6 = "/cast [mod:shift,@mouseover,harm][] Fireball(Rank 1)",
})
check_report("41d binding changed in combat", " pending")
step("41e combat ends", function()
    H.leave_combat()
    keyui_settings.combat_mode = "close"
end)
check_mouseover("41e combat ends", {
    F6 = "/cast [mod:shift,@mouseover,harm][] Frostbolt",
    F7 = "/cast [mod:shift,@mouseover,help][] Flash Heal",
})
-- A spell learned while KeyUI is closed: Core keeps its spellbook cache then, so the
-- pass has to reload it to find the key already bound to the new spell.
step("41f spell learned while closed", function()
    if addon.open then toggle_minimap() end
    S.bindings.F9 = "Spell Arcane Missiles"
    H.fire("UPDATE_BINDINGS")
end, { oracle = false })
check_mouseover("41f spell learned while closed", { F9 = false })
step("41g spell learned", function()
    S.spells["Arcane Missiles"] = { id = 5143, texture = 136096, harmful = true }
    H.fire("SPELLS_CHANGED")
end, { oracle = false })
if addon.open then
    problem("41g spell learned: KeyUI is open, the step needs it closed")
end
check_mouseover("41g spell learned", {
    F9 = "/cast [mod:shift,@mouseover,harm][] Arcane Missiles",
})
step("41h reopen", function() if not addon.open then SlashCmdList["KeyUI"]("") end end)
step("41i mouseover cast off", function()
    S.cvars.enableMouseoverCast = false
    H.fire("CVAR_UPDATE", "enableMouseoverCast", "0")
end)
if next(S.overrides) then
    problem(("41i mouseover cast off: override left on %s"):format((next(S.overrides))))
end
check_report("41i mouseover cast off", "mouseover=off routed=0")
step("41j plain bindings again", function()
    S.bindings.F6, S.bindings.F7, S.bindings.F8, S.bindings.F9 = nil, nil, nil, nil
    S.spells["Fireball(Rank 1)"], S.spells["Flash Heal"], S.spells.Fireball.rank = nil, nil, nil
    S.spells["Arcane Missiles"] = nil
    H.fire("SPELLS_CHANGED")
    S.modified_clicks.MOUSEOVERCAST = nil
    H.fire("UPDATE_BINDINGS")
end)

---------------------------------------------------------------------------
-- Open and closed have to follow what is on screen.
---------------------------------------------------------------------------

-- The Options checkboxes write show_* and leave the frame where it is. Closing the other
-- devices then used to mark KeyUI closed with that frame still up: it heard no events,
-- and combat start did not hide it.
step("42a a device unticked in Options, the others closed", function()
    if not addon.open then toggle_minimap() end
    keyui_settings.show_mouse = false
    addon.keyboard_frame.close_button:Click()
    addon.controller_frame.close_button:Click()
end)
if not addon.open then
    problem("42a a device unticked in Options: KeyUI counts as closed with " .. shown_devices() .. " on screen")
end
step("42b combat closes what is left", function()
    H.enter_combat()
    if addon.open or shown_devices() ~= "" then
        problem(("42b combat closes what is left: open=%s, on screen: %s"):format(
            tostring(addon.open), shown_devices()))
    end
    H.leave_combat()
    keyui_settings.show_mouse = true
end, { oracle = false })
step("42c reopened", function()
    if not addon.open then toggle_minimap() end
end)

-- A device frame or a key (edit mode) that is being dragged when combat starts: the
-- client refuses StopMovingOrSizing once lockdown has begun, so releasing the button
-- during the fight used to be an ADDON_ACTION_BLOCKED, or left the frame on the pointer.
step("43 drags in progress when combat starts", function()
    local key
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then key = button break end
    end
    keyui_settings.combat_mode = "stay"
    addon:handle_drag_or_size(key, "LeftButton")
    H.run_script(addon.controller_frame, "OnMouseDown", "LeftButton")
    if not (key._moving and addon.controller_frame._moving) then
        problem("43 drags in progress: the drags did not start")
    end
    H.enter_combat()
    if key._moving or addon.controller_frame._moving then
        problem("43 drags in progress: still dragging after combat started")
    end
    addon:handle_release(key, "LeftButton")
    H.run_script(addon.controller_frame, "OnMouseUp", "LeftButton")
    H.leave_combat()
    keyui_settings.combat_mode = "close"
end)

---------------------------------------------------------------------------
-- Combat modes (issue #82): close, hide and reopen, stay open (addon:Suspend / addon:Resume)
---------------------------------------------------------------------------

local function printed_since(mark, text)
    for i = mark + 1, #H.printed do
        if H.printed[i]:find(text, 1, true) then return true end
    end
    return false
end

-- Suspended: off the screen and idle like a closed KeyUI, but due back.
local function check_suspended(where)
    if addon.open or shown_devices() ~= "" or not addon.suspension then
        problem(("%s: not suspended (open=%s, suspension=%s, on screen: %s)"):format(where,
            tostring(addon.open), tostring(addon.suspension ~= nil), shown_devices()))
    end
end

local function check_back(where, want_devices)
    if not addon.open or addon.suspension or shown_devices() ~= want_devices then
        problem(("%s: not back (open=%s, suspension=%s, on screen: %s, expected: %s)"):format(where,
            tostring(addon.open), tostring(addon.suspension ~= nil), shown_devices(), want_devices))
    end
end

local ALL_DEVICES = "keyboard_frame mouse_image mouse_frame controller_frame"

-- Hidden for a fight that is over, with the return still waiting for its delay.
local function suspend_until_delay()
    H.enter_combat()
    H.state.lockdown = false
    H.state.combat = false
    H.fire("PLAYER_REGEN_ENABLED")   -- the return is scheduled, not run: no H.flush yet
end

step("44 the old Stay-open setting becomes a combat mode", function()
    for _, case in ipairs({ { true, "stay" }, { false, "close" } }) do
        keyui_settings.combat_mode = nil
        keyui_settings.stay_open_in_combat = case[1]
        addon:InitializeSettings()
        if keyui_settings.combat_mode ~= case[2] or keyui_settings.stay_open_in_combat ~= nil then
            problem(("44 migration: stay_open_in_combat=%s gave combat_mode %s (old key: %s)"):format(
                tostring(case[1]), tostring(keyui_settings.combat_mode),
                tostring(keyui_settings.stay_open_in_combat)))
        end
    end
    keyui_settings.combat_mode = "nonsense"
    addon:InitializeSettings()
    if keyui_settings.combat_mode ~= "close" then
        problem("44 migration: an unknown combat_mode was kept: " .. tostring(keyui_settings.combat_mode))
    end
    -- A profile exported before the combat modes. The import normalises its settings
    -- before the migration sees them; the old key still has to win.
    local snapshot = addon:BuildProfileSnapshot()
    snapshot.settings.combat_mode = nil
    snapshot.settings.stay_open_in_combat = true
    local ok, err = addon:ImportProfileString(addon:SerializeProfile(snapshot))
    if not ok or keyui_settings.combat_mode ~= "stay" or keyui_settings.stay_open_in_combat ~= nil then
        problem(("44 migration: old profile imported as combat_mode %s (%s)"):format(
            tostring(keyui_settings.combat_mode), tostring(err)))
    end
    addon:SetCombatMode("nonsense")
    if keyui_settings.combat_mode ~= "stay" then
        problem("44 migration: SetCombatMode took an unknown mode")
    end
    -- The Combat submenu of the arrow menu sets the mode.
    wipe(H.menu_actions)
    addon.keyboard_frame.menu_button:Click()
    if H.menu_actions["Hide, then reopen"] then H.menu_actions["Hide, then reopen"]() end
    if keyui_settings.combat_mode ~= "hide" then
        problem("44 migration: the Combat submenu did not set the mode: " .. tostring(keyui_settings.combat_mode))
    end
end)

-- Hide, then reopen: gone for the fight, back by itself with what changed meanwhile.
do
    local mark
    step("45 hide mode, combat starts", function()
        if not addon.open then toggle_minimap() end
        mark = #H.printed
        H.enter_combat()
        check_suspended("45 hide mode, combat starts")
        S.page = 2
        H.fire("ACTIONBAR_PAGE_CHANGED")
        S.bindings["8"] = "ACTIONBUTTON8"
        H.fire("UPDATE_BINDINGS")
    end, { oracle = false })
    if printed_since(mark, "Changes discarded") or printed_since(mark, "Close will apply") then
        problem("45 hide mode: handled as a close")
    end
end
step("45b hide mode, combat ends", function()
    H.leave_combat()
end)
check_back("45b hide mode, combat ends", ALL_DEVICES)
check_no_capture("45b hide mode, combat ends")
step("45c page 1 again", function()
    S.page = 1
    H.fire("ACTIONBAR_PAGE_CHANGED")
    S.bindings["8"] = nil
    H.fire("UPDATE_BINDINGS")
end)

-- What comes back is what was up: a device closed with its Close button stays closed,
-- the Controls window, its tab and a pinned modifier layer return.
step("46 hide mode with the mouse closed and Controls open", function()
    addon.mouse_image.close_button:Click()
    addon:ToggleControlsFrame(addon.controller_frame, "controller")
    if not addon.controls_frame:IsShown() then
        addon:ToggleControlsFrame(addon.controller_frame, "controller")
    end
    click_to(addon.controls_frame.shift_cb, true)
    local mark = #H.printed
    H.enter_combat()
    check_suspended("46 hide mode with the mouse closed")
    if addon.controls_frame:IsShown() then
        problem("46 hide mode: the Controls window stayed up in combat")
    end
    H.leave_combat()
    if printed_since(mark, "KeyUI:") then
        problem("46 hide mode: hiding and coming back printed to chat")
    end
end, { layer = "SHIFT-" })
check_back("46 hide mode with the mouse closed", "keyboard_frame controller_frame")
if not (addon.controls_frame:IsShown() and addon.active_control_tab == "controller"
    and addon.controls_frame.shift_cb:GetChecked()) then
    problem(("46 hide mode: Controls not back as it was (shown=%s tab=%s shift=%s)"):format(
        tostring(addon.controls_frame:IsShown()), tostring(addon.active_control_tab),
        tostring(addon.controls_frame.shift_cb:GetChecked())))
end
step("46b everything open again, layer released", function()
    click_to(addon.controls_frame.shift_cb, false)
    addon.controls_frame:Hide()
    toggle_minimap()
    toggle_minimap()
end)
check_back("46b everything open again", ALL_DEVICES)

-- The minimap button during the fight: nothing can be shown or closed then, so it
-- decides whether KeyUI comes back. /keyui asks for it back.
step("47 minimap button while hidden for combat", function()
    local mark = #H.printed
    H.enter_combat()
    toggle_minimap()
    if not (addon.suspension and addon.suspension.held) or not printed_since(mark, "Will stay closed after combat") then
        problem("47 minimap button while hidden: the return was not called off")
    end
    H.leave_combat()
    if addon.open or addon.suspension or shown_devices() ~= "" then
        problem(("47 minimap button while hidden: open=%s suspension=%s on screen: %s"):format(
            tostring(addon.open), tostring(addon.suspension ~= nil), shown_devices()))
    end
    toggle_minimap()
end)
check_back("47 minimap button while hidden", ALL_DEVICES)
step("47b called off, then asked back with /keyui", function()
    local mark = #H.printed
    H.enter_combat()
    toggle_minimap()
    SlashCmdList["KeyUI"]("")
    if addon.suspension.held or not printed_since(mark, "Will reopen after combat") then
        problem("47b asked back: still held")
    end
    H.leave_combat()
end)
check_back("47b called off, then asked back", ALL_DEVICES)

-- Combat mode switched to Close during the fight: no return either.
step("47c mode set to Close while hidden", function()
    H.enter_combat()
    addon:SetCombatMode("close")
    H.leave_combat()
    if addon.open or addon.suspension then
        problem("47c mode set to Close while hidden: came back, or still suspended")
    end
    addon:SetCombatMode("hide")
    toggle_minimap()
end)
check_back("47c mode set to Close while hidden", ALL_DEVICES)

-- A second pull before the delay is over: the return is off until that fight ends.
step("48 second pull within the delay", function()
    suspend_until_delay()
    H.enter_combat()                 -- runs the timer of the first fight
    check_suspended("48 second pull within the delay")
    H.leave_combat()
end)
check_back("48 second pull within the delay", ALL_DEVICES)

-- A layout edit that combat interrupts is kept, and KeyUI asks before going on with it.
local function first_shown_key()
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then return button end
    end
end
local function shown_key_count()
    local shown = 0
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then shown = shown + 1 end
    end
    return shown
end
local function start_keyboard_edit()
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.active_control_tab = "keyboard"
    addon.controls_frame.edit_layout_button:Click()
    local key = first_shown_key()
    H.run_script(key, "OnEnter")
    key:Hide()                        -- Shift+click removes a key
    addon.keys_keyboard_edited = true
    return key
end

do
    local keys_before, removed
    step("49 combat during a layout edit", function()
        keys_before = shown_key_count()
        removed = start_keyboard_edit()
        local mark = #H.printed
        H.enter_combat()
        check_suspended("49 combat during a layout edit")
        if printed_since(mark, "Changes discarded") then
            problem("49 combat during a layout edit: the edit was discarded")
        end
        H.leave_combat()
    end, { oracle = false })
    check_back("49 combat during a layout edit", ALL_DEVICES)
    check_no_capture("49 combat during a layout edit")
    if not addon:IsEditResumePending() then
        problem("49 combat during a layout edit: no question about the edit")
    end
    if addon.keyboard_locked ~= false or addon.keys_keyboard_edited ~= true or removed:IsShown()
        or shown_key_count() ~= keys_before - 1 then
        problem(("49 combat during a layout edit: edit not kept (locked=%s edited=%s keys=%d of %d)"):format(
            tostring(addon.keyboard_locked), tostring(addon.keys_keyboard_edited), shown_key_count(), keys_before))
    end
    if addon.controls_frame:IsShown() or (addon.edit_layout_dialog and addon.edit_layout_dialog:IsShown()) then
        problem("49 combat during a layout edit: a dialog is up before the question is answered")
    end
    -- Until the answer the keys take no key input and cannot be dragged.
    step("49b hover and drag before the answer", function()
        local key = first_shown_key()
        H.run_script(key, "OnEnter")
        addon:handle_drag_or_size(key, "LeftButton")
        if key:IsKeyboardEnabled() or key._moving then
            problem("49b before the answer: a key takes key input or moves")
        end
        addon:handle_release(key, "LeftButton")
    end, { oracle = false })

    -- Another fight before the answer: asked again afterwards.
    step("49c combat again before the answer", function()
        H.enter_combat()
        if addon:IsEditResumePending() then
            problem("49c combat again: the question stayed up in combat")
        end
        H.leave_combat()
    end, { oracle = false })
    if not addon:IsEditResumePending() or shown_key_count() ~= keys_before - 1 then
        problem("49c combat again before the answer: edit or question lost")
    end

    step("49d Resume Editing", function()
        addon.edit_resume_prompt.resume_button:Click()
    end, { oracle = false })
    if addon:IsEditResumePending() or not addon.edit_layout_dialog:IsShown()
        or addon.keyboard_locked ~= false or shown_key_count() ~= keys_before - 1 then
        problem("49d Resume Editing: not back in the edit")
    end

    -- Save was clicked and a name typed when the next fight starts.
    step("49e combat with the name dialog open", function()
        addon.edit_layout_dialog.save_button:Click()
        addon.name_input_dialog.input_box:SetText("Half Typed")
        H.enter_combat()
        if addon.name_input_dialog:IsShown() then
            problem("49e combat with the name dialog open: it stayed up in combat")
        end
        H.leave_combat()
        if not addon:IsEditResumePending() then
            problem("49e combat with the name dialog open: no question")
        else
            addon.edit_resume_prompt.resume_button:Click()
        end
    end, { oracle = false })
    if not addon.name_input_dialog:IsShown() or addon.name_input_dialog.input_box:GetText() ~= "Half Typed" then
        problem(("49e name dialog: shown=%s text=%q"):format(tostring(addon.name_input_dialog:IsShown()),
            tostring(addon.name_input_dialog.input_box:GetText())))
    end

    step("49f Discard", function()
        H.enter_combat()
        H.leave_combat()
        local mark = #H.printed
        addon.edit_resume_prompt.discard_button:Click()
        if not printed_since(mark, "Changes discarded") then
            problem("49f Discard: nothing discarded")
        end
        addon.controls_frame:Hide()
    end)
    if addon:IsEditResumePending() or addon.keyboard_locked ~= true or addon.keys_keyboard_edited ~= false
        or shown_key_count() ~= keys_before then
        problem(("49f Discard: locked=%s edited=%s keys=%d of %d"):format(tostring(addon.keyboard_locked),
            tostring(addon.keys_keyboard_edited), shown_key_count(), keys_before))
    end
    check_no_capture("49f Discard")

    -- Called off with the minimap button during the fight: the edit is not thrown
    -- away with it. The next time KeyUI is opened it is back, with the question.
    step("49g edit, return called off, opened later", function()
        start_keyboard_edit()
        H.enter_combat()
        toggle_minimap()
        H.leave_combat()
        if addon.open or not addon.suspension then
            problem("49g called off with an edit: came back, or the edit was dropped")
        end
        toggle_minimap()
    end, { oracle = false })
    check_back("49g edit, return called off, opened later", ALL_DEVICES)
    if not addon:IsEditResumePending() or shown_key_count() ~= keys_before - 1 then
        problem("49g opened later: edit or question lost")
    end
    -- Closing KeyUI with the question unanswered (ESC, the minimap button) is no answer:
    -- the edit is kept, and the question is back when KeyUI is opened again.
    step("49h closed with the question up, opened again", function()
        local mark = #H.printed
        toggle_minimap()
        if addon.open or shown_devices() ~= "" or addon:IsEditResumePending() then
            problem("49h closed with the question up: not closed")
        end
        if printed_since(mark, "Changes discarded") or addon.keyboard_locked ~= false then
            problem("49h closed with the question up: the edit was discarded")
        end
        toggle_minimap()
    end, { oracle = false })
    check_back("49h closed with the question up, opened again", ALL_DEVICES)
    if not addon:IsEditResumePending() or shown_key_count() ~= keys_before - 1 then
        problem("49h opened again: edit or question lost")
    end
    -- An imported profile replaces the layouts the edit was made on.
    step("49i profile imported with the question up", function()
        local ok, err = addon:ImportProfileString(addon:SerializeProfile(addon:BuildProfileSnapshot()))
        if not ok then problem("49i profile import: " .. tostring(err)) end
    end)
    check_back("49i profile imported with the question up", ALL_DEVICES)
    if addon:IsEditResumePending() or addon.keyboard_locked ~= true or addon.keys_keyboard_edited ~= false
        or shown_key_count() ~= keys_before then
        problem(("49i profile imported: question or edit left (locked=%s edited=%s keys=%d of %d)"):format(
            tostring(addon.keyboard_locked), tostring(addon.keys_keyboard_edited), shown_key_count(), keys_before))
    end
end

-- Opened by hand before the delay is over: back at once.
step("50 opened by hand while suspended", function()
    suspend_until_delay()
    check_suspended("50 opened by hand while suspended")
    SlashCmdList["KeyUI"]("")
end)
check_back("50 opened by hand while suspended", ALL_DEVICES)

-- PLAYER_REGEN_DISABLED handled with lockdown already on: nothing can be hidden, and
-- nothing may be tried. KeyUI closes the way it always did then, after the fight.
step("51 hide mode, lockdown before the event", function()
    H.state.combat = true
    H.state.lockdown = true
    H.fire("PLAYER_REGEN_DISABLED")
    H.flush()
    if addon.suspension then
        problem("51 lockdown before the event: suspended without hiding")
    end
    H.leave_combat()
    if addon.open or shown_devices() ~= "" then
        problem("51 lockdown before the event: still up after the fight: " .. shown_devices())
    end
    keyui_settings.combat_mode = "close"
    toggle_minimap()
end, { oracle = false })
check_back("51 hide mode, lockdown before the event", ALL_DEVICES)

-- The Options entry sets what the menu sets.
step("52 combat mode in Options", function()
    Settings.SetValue("KEYUI_COMBAT_MODE", "hide")
    if keyui_settings.combat_mode ~= "hide" then
        problem("52 combat mode in Options: mode=" .. tostring(keyui_settings.combat_mode))
    end
end)

-- The mode switched to Close during the fight holds KeyUI back; switched to Hide again
-- before the fight is over, it comes back after all. The minimap button's hold stays.
step("53 mode to Close and back during the fight", function()
    H.enter_combat()
    Settings.SetValue("KEYUI_COMBAT_MODE", "close")
    Settings.SetValue("KEYUI_COMBAT_MODE", "hide")
    H.leave_combat()
end)
check_back("53 mode to Close and back during the fight", ALL_DEVICES)
step("53b minimap hold, then the mode switched", function()
    H.enter_combat()
    toggle_minimap()
    addon:SetCombatMode("stay")
    addon:SetCombatMode("hide")
    H.leave_combat()
    if addon.open or addon.suspension then
        problem("53b minimap hold: the mode switch took the hold off")
    end
    toggle_minimap()
end)
check_back("53b minimap hold, then the mode switched", ALL_DEVICES)
-- /keyui controls with KeyUI hidden and due back: back as it was, the Controls window
-- included, and not toggled shut on top of that.
step("54 /keyui controls while suspended", function()
    addon:ToggleControlsFrame(addon.keyboard_frame, "keyboard")
    if not addon.controls_frame:IsShown() then
        addon:ToggleControlsFrame(addon.keyboard_frame, "keyboard")
    end
    suspend_until_delay()
    SlashCmdList["KeyUI"]("controls")
    if not addon.controls_frame:IsShown() then
        problem("54 /keyui controls while suspended: the Controls window is closed")
    end
    addon.controls_frame:Hide()
end)
check_back("54 /keyui controls while suspended", ALL_DEVICES)

-- Edits on the other devices, and what happens to the question in odd corners.
local function start_edit(device)
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.active_control_tab = device
    addon.controls_frame.edit_layout_button:Click()
    local key
    for _, button in ipairs(addon["keys_" .. device]) do
        if button:IsShown() then key = button break end
    end
    H.run_script(key, "OnEnter")
    key:Hide()
    addon["keys_" .. device .. "_edited"] = true
    return key
end
local function no_edit_left(where)
    if addon:IsEditResumePending() or addon:GetEditedDevice() then
        problem(("%s: question up=%s, edit on %s"):format(where, tostring(addon:IsEditResumePending()),
            tostring(addon:GetEditedDevice())))
    end
end

for _, device in ipairs({ "mouse", "controller" }) do
    step("55 " .. device .. " edit through a fight, Discard", function()
        local key = start_edit(device)
        H.enter_combat()
        if key:IsKeyboardEnabled() then
            problem("55 " .. device .. " edit: a hidden key still takes key input")
        end
        H.leave_combat()
        if not addon:IsEditResumePending() or addon:GetEditedDevice() ~= device or key:IsShown() then
            problem("55 " .. device .. " edit: edit or question lost")
        else
            addon.edit_resume_prompt.discard_button:Click()
        end
        addon.controls_frame:Hide()
    end)
    no_edit_left("55 " .. device .. " edit through a fight, Discard")
    check_no_capture("55 " .. device .. " edit through a fight, Discard")
end

-- The edit gone some other way (another layout picked in Controls): the question goes too.
step("56 the edit discarded elsewhere with the question up", function()
    start_edit("keyboard")
    H.enter_combat()
    H.leave_combat()
    discard_layout_changes("keyboard")
end)
no_edit_left("56 the edit discarded elsewhere with the question up")

-- Held back with an edit, and a profile is imported: the edit goes with the layouts
-- it was made on, and KeyUI opens with the profile.
step("56b profile imported while held with an edit", function()
    start_edit("keyboard")
    H.enter_combat()
    toggle_minimap()
    H.leave_combat()
    if not (addon.suspension and addon.suspension.held and addon:GetEditedDevice()) then
        problem("56b profile imported while held: not held with the edit before the import")
    end
    local ok, err = addon:ImportProfileString(addon:SerializeProfile(addon:BuildProfileSnapshot()))
    if not ok then problem("56b profile import: " .. tostring(err)) end
end)
check_back("56b profile imported while held with an edit", ALL_DEVICES)
no_edit_left("56b profile imported while held with an edit")

-- Closed with the question up and opened again: the devices that were up, not the ones
-- the settings name. The mouse was closed with its Close button before the fight.
step("57 question up, closed, opened: the same devices", function()
    addon.mouse_image.close_button:Click()
    start_edit("keyboard")
    H.enter_combat()
    H.leave_combat()
    toggle_minimap()
    toggle_minimap()
end, { oracle = false })
check_back("57 question up, closed, opened", "keyboard_frame controller_frame")
if not addon:IsEditResumePending() then
    problem("57 question up, closed, opened: no question")
end

-- Mode Stay open with the question still up, next fight, minimap button: KeyUI counts as
-- closed at once while its frames wait for the end of the fight. The question must not
-- stay behind, and the edit is kept for the next time KeyUI is opened.
step("58 question up in a Stay-open fight, closed by minimap", function()
    addon:SetCombatMode("stay")
    H.enter_combat()
    if not (addon.open and addon:IsEditResumePending()) then
        problem("58 Stay-open fight: KeyUI or the question went away at combat start")
    end
    toggle_minimap()
    if addon:IsEditResumePending() then
        problem("58 Stay-open fight: the question stayed up over a closed KeyUI")
    end
    H.leave_combat()
    if addon.open or shown_devices() ~= "" or (addon.edit_layout_dialog and addon.edit_layout_dialog:IsShown())
        or addon.keyboard_locked ~= false then
        problem(("58 Stay-open fight: open=%s on screen: %s locked=%s"):format(tostring(addon.open),
            shown_devices(), tostring(addon.keyboard_locked)))
    end
    addon:SetCombatMode("hide")
    toggle_minimap()
    if not addon:IsEditResumePending() then
        problem("58 Stay-open fight: no question when opened again")
    else
        addon.edit_resume_prompt.discard_button:Click()
    end
    addon.controls_frame:Hide()
    toggle_minimap()
    toggle_minimap()
end)
check_back("58 question up in a Stay-open fight", ALL_DEVICES)
no_edit_left("58 question up in a Stay-open fight")

-- Edit Layout, Save and a name typed with no key touched: still something to come back to.
step("59 name dialog with an untouched layout", function()
    local controls = addon:get_controls_frame()
    controls:Show()
    addon.active_control_tab = "keyboard"
    addon.controls_frame.edit_layout_button:Click()
    addon.edit_layout_dialog.save_button:Click()
    addon.name_input_dialog.input_box:SetText("Untouched")
    H.enter_combat()
    H.leave_combat()
    if not addon:IsEditResumePending() then
        problem("59 name dialog with an untouched layout: no question")
    else
        addon.edit_resume_prompt.resume_button:Click()
    end
    if not addon.name_input_dialog:IsShown() or addon.name_input_dialog.input_box:GetText() ~= "Untouched" then
        problem("59 name dialog with an untouched layout: dialog or name lost")
    end
    abandon_edit()
end)
no_edit_left("59 name dialog with an untouched layout")

-- "Replace it?" is up when the fight starts: the popup goes with KeyUI and neither of its
-- buttons runs. The name dialog it was asked for comes back with the edit.
step("59b overwrite question up when combat starts", function()
    keyui_settings.layout_edited_keyboard.Fourth = one_key_layout()
    save_layout_as("keyboard", "Fourth")
    if not StaticPopup_Visible("KEYUI_LAYOUT_OVERWRITE") then
        problem("59b overwrite question: no confirmation")
    end
    H.enter_combat()
    if StaticPopup_Visible("KEYUI_LAYOUT_OVERWRITE") then
        problem("59b overwrite question: the popup stayed up in combat")
    end
    H.leave_combat()
    if #keyui_settings.layout_edited_keyboard.Fourth ~= 1 then
        problem("59b overwrite question: replaced without an answer")
    end
    if not addon:IsEditResumePending() then
        problem("59b overwrite question: no question about the edit")
    else
        addon.edit_resume_prompt.resume_button:Click()
    end
    if not addon.name_input_dialog:IsShown() or addon.name_input_dialog.input_box:GetText() ~= "Fourth" then
        problem("59b overwrite question: name dialog or name lost")
    end
    abandon_edit()
    keyui_settings.layout_edited_keyboard.Fourth = nil
end)
no_edit_left("59b overwrite question up when combat starts")

-- Mouseover Cast (issue #76) through a "Hide, then reopen" fight. Both act when a fight
-- starts and ends: a spell binding changed while KeyUI is hidden has to wait for the end
-- of the fight like any other, and KeyUI has to come back showing it.
--
-- phase is "hidden" (in the fight, binding just changed from Frostbolt to Fireball) or
-- "back" (the fight is over and the delay has run).
local function check_mouseover_through_hide(where, phase)
    if phase == "hidden" then
        -- Nothing protected is written in a fight: the override set before it stays, and
        -- the change waits.
        check_suspended(where)
        check_mouseover(where, { F6 = "/cast [@mouseover,harm][] Frostbolt" })
        check_report(where, " pending")
    else
        check_back(where, ALL_DEVICES)
        check_mouseover(where, { F6 = "/cast [@mouseover,harm][] Fireball" })
        if addon.mouseover_cast_pending then
            problem(where .. ": the binding change is still pending after the fight")
        end
    end
end

step("60 mouseover cast, binding changed while hidden", function()
    if not addon.open then SlashCmdList["KeyUI"]("") end
    S.bindings.F6 = "Spell Frostbolt"
    S.cvars.enableMouseoverCast = true
    H.fire("CVAR_UPDATE", "enableMouseoverCast", "1")
    H.flush()   -- the pass runs a frame later: F6 has its override before the fight
    keyui_settings.combat_mode = "hide"
    H.enter_combat()
    S.bindings.F6 = "Spell Fireball"
    H.fire("UPDATE_BINDINGS")
end)
check_mouseover_through_hide("60 mouseover cast, binding changed while hidden", "hidden")
step("60b combat ends", function() H.leave_combat() end)
check_mouseover_through_hide("60b combat ends", "back")
step("60c mouseover cast off again", function()
    S.cvars.enableMouseoverCast = false
    H.fire("CVAR_UPDATE", "enableMouseoverCast", "0")
    S.bindings.F6 = nil
    H.fire("UPDATE_BINDINGS")
    -- The mode stays "hide": the Full Reset step below needs it.
end)

-- The assignment menu acts on the layer it was opened on: Shift held for the right-click
-- and let go before the entry is picked. It used to read the layer at the pick.
step("60d menu picked after Shift was let go", function()
    if not addon.open then SlashCmdList["KeyUI"]("") end
    select_layout("keyboard", kb)   -- the steps above left a small one with no key 1
    H.set_modifier("shift", false)
    S.bindings["SHIFT-W"] = "Spell Blink"
    H.fire("UPDATE_BINDINGS")
    H.flush()
    local function pick_after_release(entry)
        H.set_modifier("shift", true)
        H.flush()
        wipe(H.menu_actions)
        H.run_script(keyboard_key("W"), "OnMouseUp", "RightButton")
        H.set_modifier("shift", false)
        H.flush()
        H.menu_actions[entry]()
    end
    pick_after_release("Unbind")
    if S.bindings["SHIFT-W"] or S.bindings.W ~= "MOVEFORWARD" then
        problem(("60d Unbind: W=%s SHIFT-W=%s"):format(tostring(S.bindings.W), tostring(S.bindings["SHIFT-W"])))
    end
    pick_after_release("Frostbolt")
    if S.bindings["SHIFT-W"] ~= "Spell Frostbolt" or S.bindings.W ~= "MOVEFORWARD" then
        problem(("60d Frostbolt: W=%s SHIFT-W=%s"):format(tostring(S.bindings.W), tostring(S.bindings["SHIFT-W"])))
    end
    S.bindings["SHIFT-W"] = nil
    H.fire("UPDATE_BINDINGS")
end)

-- Overlays belong to the slot a key shows. Key 1 shows slot 1 (spell 133), with Shift
-- slot 61 (spell 118).
local function overlay_state(key)
    local alert, ring = key.SpellActivationAlert, key.KeyUI_ProcAltGlow
    return (alert and alert:IsShown() or ring and ring:IsShown()) and true or false,
        key.equipped_border:IsShown() and true or false
end
local function check_overlays(where, want_glow, want_border)
    local glow, border = overlay_state(keyboard_key("1"))
    if glow ~= want_glow or border ~= want_border then
        problem(("%s: glow %s, equipped border %s; expected %s, %s"):format(where, tostring(glow),
            tostring(border), tostring(want_glow), tostring(want_border)))
    end
end
step("60e proc on key 1", function()
    S.procs[133] = true
    S.equipped[1] = true
    H.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 133)
    H.fire("UPDATE_INVENTORY_ALERTS")
end)
check_overlays("60e proc on key 1", true, true)
step("60f shift: the key shows another slot", function() H.set_modifier("shift", true) end)
check_overlays("60f shift", false, false)
step("60g shift let go, proc still up", function() H.set_modifier("shift", false) end)
check_overlays("60g shift let go", true, true)
step("60h proc ends while Shift is held", function()
    H.set_modifier("shift", true)
    H.flush()
    S.procs[133] = nil
    H.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 133)
    H.set_modifier("shift", false)
end)
check_overlays("60h proc ended", false, true)
step("60i opened with a proc up", function()
    toggle_minimap()
    S.procs[133] = true
    toggle_minimap()
end)
check_overlays("60i opened with a proc up", true, true)

-- Action Bar Mode takes every overlay with it and brings it back.
step("60j action bar mode off", function()
    local controls = addon:get_controls_frame()
    keyboard_key("1").charge_cooldown:Show()
    keyboard_key("1").loc_cooldown:Show()
    click_to(controls.actionbar_mode_cb, false)
end)
check_overlays("60j action bar mode off", false, false)
if keyboard_key("1").charge_cooldown:IsShown() or keyboard_key("1").loc_cooldown:IsShown() then
    problem("60j action bar mode off: charge or loss-of-control cooldown still shown")
end
step("60k action bar mode on", function()
    click_to(addon.controls_frame.actionbar_mode_cb, true)
end)
check_overlays("60k action bar mode on", true, true)

step("60l dynamic modifier", function()
    S.procs[133], S.equipped[1] = nil, nil
    H.set_modifier("shift", true)
    H.flush()
    local before = keyboard_key("1").short_key:GetText()
    local cb = addon.controls_frame.dynamic_modifier_cb
    click_to(cb, true)
    H.flush()
    if keyboard_key("1").short_key:GetText() == before then
        problem("60l dynamic modifier: the caption of key 1 did not change")
    end
    click_to(cb, false)
    H.set_modifier("shift", false)
end)

-- The picture and the glyphs follow the layout in use, however it came into use.
local function check_controller(where)
    local layout = addon:GetCurrentLayout(keyui_settings.layout_current_controller)
    local want = layout and layout.layout_type
    if addon.controller_system ~= want or addon.controller_image.shown_system ~= want then
        problem(("%s: controller family %s, picture %s; the layout is %s"):format(where,
            tostring(addon.controller_system), tostring(addon.controller_image.shown_system), tostring(want)))
    end
end
step("60m controller layout imported and copied", function()
    local ok, err = addon:ImportLayoutString("controller", addon:SerializeLayoutPayload("controller",
        "Harness DS5", addon.default_controller_layouts.ds5))
    if not ok then problem("60m import: " .. tostring(err)) end
    check_controller("60m imported ds5")
    keyui_settings.layout_edited_controller["Harness Deck"] = addon.default_controller_layouts.deck
    ok, err = addon:CopyLayout("controller", "Harness Deck", "Harness Deck Copy")
    if not ok then problem("60m copy: " .. tostring(err)) end
    check_controller("60m copied deck")
    select_layout("controller", "Harness Plain", { { "PAD1", 0, 0, 50, 50 } })
    check_controller("60m layout without a family")
end)

-- An imported profile brings its frame positions, minimap button and ESC setting along.
step("60n profile with another setup imported", function()
    addon:get_controls_frame():Show()
    local snapshot = addon:BuildProfileSnapshot()
    local settings = snapshot.settings
    settings.keyboard_position = { x = 111, y = 222, scale = 1.25 }
    settings.mouse_position = { x = "left", y = {}, scale = "big" }   -- a hand-edited string
    settings.minimap = { hide = false, minimapPos = 77 }
    settings.close_on_esc = false
    settings.show_empty_binds = true
    settings.key_style = "flat"
    settings.layout_current_controller = { ps = addon.default_controller_layouts.ds4 }
    settings.layout_edited_controller = { ps = addon.default_controller_layouts.ds4 }
    settings.key_bind_settings_controller = { currentboard = "ps" }
    local ok, err = addon:ImportProfileString(addon:SerializeProfile(snapshot))
    if not ok then problem("60n import: " .. tostring(err)) end
end)
do
    local saved, point = keyui_settings.keyboard_position, addon.keyboard_frame._point
    if saved.x ~= 111 or saved.y ~= 222 or saved.scale ~= 1.25 or point[4] ~= 111 or point[5] ~= 222
        or addon.keyboard_frame:GetScale() ~= 1.25 then
        problem(("60n import: keyboard saved at %s,%s x%s, shown at %s,%s x%s"):format(tostring(saved.x),
            tostring(saved.y), tostring(saved.scale), tostring(point[4]), tostring(point[5]),
            tostring(addon.keyboard_frame:GetScale())))
    end
    if keyui_settings.mouse_position.x ~= nil or addon.mouse_image:GetScale() ~= 1 then
        problem("60n import: a position that is no number was taken over")
    end
    if H.minimap_db ~= keyui_settings.minimap or keyui_settings.minimap.minimapPos ~= 77 then
        problem("60n import: the minimap button writes its position to a table nobody saves")
    end
    for _, name in ipairs(UISpecialFrames) do
        if name == "keyui_keyboard_frame" or name == "keyui_keyboard_control_frame" then
            problem("60n import: ESC still closes " .. name)
        end
    end
    if keyboard_key("1").key_style ~= "flat" then
        problem("60n import: key style " .. tostring(keyboard_key("1").key_style))
    end
    check_controller("60n import")
    if not addon:get_controls_frame().empty_keys_cb:GetChecked() then
        problem("60n import: the Controls window shows the old settings")
    end
    addon.controls_frame:Hide()
end
---------------------------------------------------------------------------
-- Layout rows are numbered 1..n without gaps
---------------------------------------------------------------------------
-- The key generators walk a layout with `#`, the validation used to walk it with ipairs:
-- rows 1, 2 and 4 passed as a two-row layout and then raised on the missing third row at
-- every refresh, with the layout already saved as the current one.

local function gap_layout()
    local rows = { { "Q", 6, -6, 60, 60, 50, 50 }, { "W", 70, -6, 60, 60, 50, 50 } }
    rows[4] = { "E", 134, -6, 60, 60, 50, 50 }
    return rows
end
local function shown_keyboard_keys()
    local names = {}
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsShown() then names[#names + 1] = tostring(button.raw_key) end
    end
    return table.concat(names, " ")
end

step("60p layout string with a gap refused", function()
    if not addon.open then SlashCmdList["KeyUI"]("") end
    -- A string somebody edited by hand: the third row renumbered to 4.
    local rows = gap_layout()
    rows[3], rows[4] = rows[4], nil
    local payload, renumbered = addon:SerializeLayoutPayload("keyboard", "Gap", rows)
        :gsub("n3;({n1;s1:E)", "n4;%1")
    if renumbered ~= 1 then
        problem("60p layout with a gap: the harness could not build the string")
    end
    local ok = addon:ImportLayoutString("keyboard", payload)
    if ok or keyui_settings.layout_edited_keyboard.Gap then
        problem("60p layout with a gap: imported")
    end
    rows = gap_layout()
    rows[2.5] = { "R", 198, -6, 60, 60, 50, 50 }
    if addon:ValidateLayoutData("keyboard", rows) then
        problem("60p layout with a gap: a row numbered 2.5 passed the validation")
    end
end)

-- Such a layout may sit in the saved variables already. Login closes the gaps, so nothing
-- is lost and the keys come up.
step("60q saved layout with a gap repaired at login", function()
    local before_name = next(keyui_settings.layout_current_keyboard)
    local before_layout = keyui_settings.layout_current_keyboard[before_name]
    keyui_settings.layout_edited_keyboard.Gappy = gap_layout()
    wipe(keyui_settings.layout_current_keyboard)
    keyui_settings.layout_current_keyboard.Gappy = gap_layout()
    addon:InitializeSettings()
    addon:refresh_layouts()
    if shown_keyboard_keys() ~= "Q W E" then
        problem("60q gap repaired: the keyboard shows '" .. shown_keyboard_keys() .. "', expected 'Q W E'")
    end
    if #keyui_settings.layout_edited_keyboard.Gappy ~= 3 or keyui_settings.layout_edited_keyboard.Gappy[4] then
        problem("60q gap repaired: the saved custom layout still has its gap")
    end
    if not addon:GetProfileExportString() then
        problem("60q gap repaired: the profile cannot be exported")
    end
    keyui_settings.layout_edited_keyboard.Gappy = nil
    select_layout("keyboard", before_name, before_layout)
end)

-- The Controls window opened from another device while a layout is being edited: the
-- edit ends, as it does when the window is opened from the edited device.
for _, case in ipairs({ { "keyboard", "mouse", "mouse_image" }, { "mouse", "keyboard", "keyboard_frame" } }) do
    local edited, other, other_frame = case[1], case[2], case[3]
    local name = ("60r %s edit, Controls opened from the %s"):format(edited, other)
    step(name, function()
        start_edit(edited)
        addon:ToggleControlsFrame(addon[other_frame], other)
        if not addon.controls_frame:IsShown() then
            problem(name .. ": the Controls window did not open")
        end
        if addon.edit_layout_dialog:IsShown() then
            problem(name .. ": the Edit Layout dialog is still up")
        end
        addon.controls_frame:Hide()
    end)
    no_edit_left(name)
    check_no_capture(name)
end

-- A device closed with its Close tab has no tab in the Controls window, and no layout can
-- be saved for it: the save takes the keys on screen, and there are none.
step("60s no layout saved for a closed device", function()
    addon.keyboard_frame.close_button:Click()
    addon:ToggleControlsFrame(addon.mouse_image, "mouse")
    local controls = addon.controls_frame
    if controls.keyboard_button:IsShown() or not controls.mouse_button:IsShown() then
        problem(("60s closed device: keyboard tab shown=%s, mouse tab shown=%s"):format(
            tostring(controls.keyboard_button:IsShown()), tostring(controls.mouse_button:IsShown())))
    end
    local current = next(keyui_settings.layout_current_keyboard)
    if save_layout("keyboard", "Empty Board") or keyui_settings.layout_edited_keyboard["Empty Board"]
        or next(keyui_settings.layout_current_keyboard) ~= current then
        problem("60s closed device: a keyboard layout without keys was saved")
    end
    keyui_settings.layout_edited_keyboard["Empty Board"] = nil
    controls:Hide()
    SlashCmdList["KeyUI"]("")
    if not addon.keyboard_frame:IsShown() then
        problem("60s closed device: /keyui did not bring the keyboard back")
    end
end)

-- Options -> Show Mouse: an open KeyUI hides and shows the device at once. In a fight it
-- waits for the end of it (the frame parents secure buttons).
local function shown_mouse_keys()
    local count = 0
    for _, button in ipairs(addon.keys_mouse) do
        if button:IsVisible() then count = count + 1 end
    end
    return count
end
step("60t a device unticked and ticked in Options", function()
    local keys_before = shown_mouse_keys()
    Settings.SetValue("KEYUI_SHOW_MOUSE", false)
    if addon.mouse_image:IsShown() or keyui_settings.show_mouse ~= false or not addon.open then
        problem(("60t Options: mouse unticked, shown=%s setting=%s open=%s"):format(
            tostring(addon.mouse_image:IsShown()), tostring(keyui_settings.show_mouse), tostring(addon.open)))
    end
    Settings.SetValue("KEYUI_SHOW_MOUSE", true)
    if not addon.mouse_image:IsShown() or shown_mouse_keys() ~= keys_before or keys_before == 0 then
        problem(("60t Options: mouse ticked, shown=%s keys=%d, before %d"):format(
            tostring(addon.mouse_image:IsShown()), shown_mouse_keys(), keys_before))
    end

    local combat_mode_before = keyui_settings.combat_mode
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    Settings.SetValue("KEYUI_SHOW_MOUSE", false)
    if not addon.mouse_image:IsShown() then
        problem("60t Options: the mouse was hidden in combat")
    end
    H.leave_combat()
    if addon.mouse_image:IsShown() then
        problem("60t Options: unticked in combat, still shown after it")
    end
    Settings.SetValue("KEYUI_SHOW_MOUSE", true)
    keyui_settings.combat_mode = combat_mode_before
end)
check_no_capture("60t a device unticked and ticked in Options")

-- The delete question names the device it was asked for: answered after a switch to
-- another tab, it must not delete that device's layout of the same name.
step("60u delete question answered on another tab", function()
    keyui_settings.layout_edited_keyboard.Twin = one_key_layout()
    keyui_settings.layout_edited_mouse.Twin = one_key_layout()
    addon:ToggleControlsFrame(addon.keyboard_frame, "keyboard")
    H.last_popup = nil
    addon:confirm_delete_layout("Twin", "keyboard")
    addon.controls_frame.mouse_button:Click()
    if H.last_popup ~= "KEYUI_LAYOUT_CONFIRM_DELETE" or addon.active_control_tab ~= "mouse" then
        problem(("60u delete question: popup=%s tab=%s"):format(
            tostring(H.last_popup), tostring(addon.active_control_tab)))
    else
        H.last_popup_info.OnAccept(StaticPopup1, StaticPopup1.data)
    end
    if keyui_settings.layout_edited_keyboard.Twin or not keyui_settings.layout_edited_mouse.Twin then
        problem(("60u delete question: keyboard layout left=%s, mouse layout left=%s"):format(
            tostring(keyui_settings.layout_edited_keyboard.Twin ~= nil),
            tostring(keyui_settings.layout_edited_mouse.Twin ~= nil)))
    end
    keyui_settings.layout_edited_keyboard.Twin = nil
    keyui_settings.layout_edited_mouse.Twin = nil
    addon.controls_frame:Hide()
end)

-- A profile import builds the Controls window anew, with empty modifier checkboxes: the
-- keys leave the layer a checkbox had pinned.
step("60v shift pinned for a profile import", function()
    addon.keyboard_frame.controls_button:Click()
    click_to(addon.controls_frame.shift_cb, true)
end, { layer = "SHIFT-" })
step("60v profile imported with shift pinned", function()
    local ok, err = addon:ImportProfileString(addon:SerializeProfile(addon:BuildProfileSnapshot()))
    if not ok then problem("60v profile import: " .. tostring(err)) end
    if addon.modif.SHIFT or addon.shift_checkbox or addon.current_modifier_string ~= "" then
        problem(("60v profile imported with shift pinned: modifier=%s pinned=%s layer='%s'"):format(
            tostring(addon.modif.SHIFT), tostring(addon.shift_checkbox), tostring(addon.current_modifier_string)))
    end
    if addon:get_controls_frame().shift_cb:GetChecked() then
        problem("60v profile imported with shift pinned: the new Controls window has Shift ticked")
    end
end)
check_no_capture("60v profile imported with shift pinned")

-- ESC during a layout edit. With "Close on ESC" off it leaves KeyUI alone, the edit and
-- its dialog included; with it on, KeyUI closes and the edit is discarded with its dialogs.
step("60w ESC during a layout edit, Close on ESC off", function()
    keyui_settings.close_on_esc = false
    addon:ApplyEscClose()
    start_edit("keyboard")
    H.press_escape()
    if addon:GetEditedDevice() and not addon.edit_layout_dialog:IsShown() then
        problem("60w ESC, Close on ESC off: the keyboard is still being edited and the Edit Layout dialog is gone")
    end
    addon.edit_layout_dialog.save_button:Click()
    H.press_escape()
    if not addon.name_input_dialog:IsShown() then
        problem("60w ESC, Close on ESC off: the name dialog is gone, the edit is not")
    end
    abandon_edit()
    if addon.edit_layout_dialog:IsShown() or addon.name_input_dialog:IsShown() then
        problem("60w ESC, Close on ESC off: a dialog is left after Cancel")
    end
end)
no_edit_left("60w ESC during a layout edit, Close on ESC off")
step("60w ESC during a layout edit, Close on ESC on", function()
    keyui_settings.close_on_esc = true
    addon:ApplyEscClose()
    start_edit("keyboard")
    H.press_escape()
    if addon.open or addon.edit_layout_dialog:IsShown() or addon:GetEditedDevice() then
        problem(("60w ESC, Close on ESC on: open=%s dialog=%s edit on %s"):format(tostring(addon.open),
            tostring(addon.edit_layout_dialog:IsShown()), tostring(addon:GetEditedDevice())))
    end
    SlashCmdList["KeyUI"]("")
    addon.keyboard_frame.controls_button:Click()
    addon.controls_frame.edit_layout_button:Click()
    addon.edit_layout_dialog.save_button:Click()
    H.press_escape()
    if addon.open or addon.name_input_dialog:IsShown() or addon:GetEditedDevice() then
        problem(("60w ESC at the name dialog, Close on ESC on: open=%s dialog=%s edit on %s"):format(
            tostring(addon.open), tostring(addon.name_input_dialog:IsShown()), tostring(addon:GetEditedDevice())))
    end
    SlashCmdList["KeyUI"]("")
    keyui_settings.close_on_esc = false
    addon:ApplyEscClose()
end)
check_no_capture("60w ESC during a layout edit")

-- The tutorial: a hint at the way to the Controls window, then one at its layout menu.
-- The mouse has no Controls tab, its Controls entry is in the arrow menu.
local function hint_at(hint, target)
    return hint ~= nil and hint:IsVisible() and select(2, hint:GetPoint()) == target
end
local function open_for_tutorial(keyboard, mouse_shown, controller)
    if addon.open then addon:hide_all_frames() end
    keyui_settings.show_keyboard, keyui_settings.show_mouse, keyui_settings.show_controller =
        keyboard, mouse_shown, controller
    keyui_settings.tutorial_completed = false
    addon.tutorial_frame1_created = false
    SlashCmdList["KeyUI"]("")
end
step("60x tutorial for a mouse-only user", function()
    open_for_tutorial(false, true, false)
    if not hint_at(addon.tutorial_frame1, addon.mouse_image.menu_button) then
        problem("60x tutorial, mouse only: no hint at the menu button of the mouse")
    end
    addon.mouse_image.menu_button:Click()
    if addon.tutorial_frame1 and addon.tutorial_frame1:IsVisible() then
        problem("60x tutorial, mouse only: the first hint stays after the click")
    end
    addon:ToggleControlsFrame(addon.mouse_image, "mouse")   -- the menu's Controls entry
    if not hint_at(addon.tutorial_frame2, addon.mouse_selector) then
        problem("60x tutorial, mouse only: no hint at the layout menu")
    end
    if addon.mouse_selector then addon.mouse_selector:Click() end
    if keyui_settings.tutorial_completed ~= true or (addon.tutorial_frame2 and addon.tutorial_frame2:IsVisible()) then
        problem("60x tutorial, mouse only: not completed by a click on the layout menu")
    end
    addon.controls_frame:Hide()
end)
step("60x tutorial with keyboard and mouse", function()
    open_for_tutorial(true, true, false)
    if not hint_at(addon.tutorial_frame1, addon.keyboard_frame.controls_button) then
        problem("60x tutorial: no hint at the Controls tab of the keyboard")
    end
    addon.keyboard_frame.controls_button:Click()
    if addon.tutorial_frame1:IsVisible() or not hint_at(addon.tutorial_frame2, addon.keyboard_selector) then
        problem("60x tutorial: Controls opened, the hint is not at the keyboard's layout menu")
    end
    addon.controls_frame.mouse_button:Click()
    if not hint_at(addon.tutorial_frame2, addon.mouse_selector) then
        problem("60x tutorial: the hint did not follow to the Mouse tab")
    end
    addon.mouse_selector:Click()
    if keyui_settings.tutorial_completed ~= true or addon.tutorial_frame2:IsVisible() then
        problem("60x tutorial: not completed by a click on the layout menu")
    end
    addon:hide_all_frames()
    keyui_settings.show_controller = true
    SlashCmdList["KeyUI"]("")
end)
check_no_capture("60x tutorial")

-- The proc glow is sized from the icon, and the icon changes its size with the key style.
local function glow_fits(key)
    local alert, ring = key.SpellActivationAlert, key.KeyUI_ProcAltGlow
    local glow, factor = alert, 1.4
    if ring and ring:IsShown() then glow, factor = ring, 1.1 end
    if not (glow and glow:IsShown()) then return false, "no glow" end
    return math.abs(glow:GetWidth() - key.icon:GetWidth() * factor) < 0.01,
        ("glow %s wide on an icon of %s"):format(tostring(glow:GetWidth()), tostring(key.icon:GetWidth()))
end
step("60y key style changed with a proc up", function()
    S.procs[133] = true
    H.fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 133)
    H.flush()
    local key = keyboard_key("1")
    local style, icon_before = keyui_settings.key_style, key.icon:GetWidth()
    local ok, what = glow_fits(key)
    if not ok then problem("60y proc glow before the key style changed: " .. what) end
    addon:SetKeyStyle(style == "flat" and "keycap" or "flat")
    H.flush()
    if key.icon:GetWidth() == icon_before then
        problem("60y proc glow: the icon kept its size with another key style")
    end
    ok, what = glow_fits(key)
    if not ok then problem("60y proc glow after the key style changed: " .. what) end
    addon:SetKeyStyle(style)
    S.procs[133] = nil
    H.fire("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 133)
    H.flush()
end)

-- Where this installation stands is no part of a profile.
step("60y2 profile without the tutorial and debug flags", function()
    local snapshot = addon:BuildProfileSnapshot()
    if snapshot.settings.tutorial_completed ~= nil or snapshot.settings.performance_debug ~= nil then
        problem("60y2 profile export: carries tutorial_completed or performance_debug")
    end
    -- A profile exported by an older version does carry them.
    snapshot.settings.tutorial_completed = false
    snapshot.settings.performance_debug = true
    keyui_settings.tutorial_completed, keyui_settings.performance_debug = true, false
    local ok, err = addon:ImportProfileString(addon:SerializeProfile(snapshot))
    if not ok then problem("60y2 profile import: " .. tostring(err)) end
    if keyui_settings.tutorial_completed ~= true or keyui_settings.performance_debug ~= false then
        problem(("60y2 profile import: tutorial_completed=%s performance_debug=%s taken from the profile"):format(
            tostring(keyui_settings.tutorial_completed), tostring(keyui_settings.performance_debug)))
    end
end)

-- Saved variables that are no table: KeyUI starts with its defaults.
step("60y3 saved variables that are no table", function()
    local saved = keyui_settings
    keyui_settings = "damaged"
    local ok, err = pcall(addon.InitializeSettings, addon)
    if not ok or type(keyui_settings) ~= "table" or keyui_settings.show_keyboard == nil
        or type(keyui_settings.layout_edited_keyboard) ~= "table" then
        problem("60y3 saved variables that are no table: " .. tostring(err or type(keyui_settings)))
    end
    keyui_settings = saved
end, { oracle = false })

-- The controller frame is as wide as the picture of the family needs, also after another
-- family was shown; its keys stay on the screen when dragged, like the others.
step("60y4 controller frame width per family", function()
    local before_name = next(keyui_settings.layout_current_controller)
    local before_layout = keyui_settings.layout_current_controller[before_name]
    for _, case in ipairs({ { "ds5", 920 }, { "xbox", 950 }, { "deck", 920 }, { "ds4", 950 } }) do
        select_layout("controller", "Width " .. case[1], addon.default_controller_layouts[case[1]])
        if addon.controller_frame:GetWidth() ~= case[2] then
            problem(("60y4 controller width: %s is %s wide, expected %d"):format(case[1],
                tostring(addon.controller_frame:GetWidth()), case[2]))
        end
    end
    local key = addon.keys_controller[1]
    if not (key and key:IsClampedToScreen()) then
        problem("60y4 controller keys can be dragged off the screen")
    end
    select_layout("controller", before_name, before_layout)
end)

-- The device tiles of the first-start window are back at their size after a hover.
local function tile_sizes(tile)
    local sizes = { ("%s x %s"):format(tostring(tile:GetWidth()), tostring(tile:GetHeight())) }
    for _, child in ipairs(tile._children) do
        if child:GetWidth() and child:GetWidth() > 0 then
            sizes[#sizes + 1] = ("border %s x %s"):format(tostring(child:GetWidth()), tostring(child:GetHeight()))
        end
    end
    return table.concat(sizes, ", ")
end
step("60y5 selection tiles after a hover", function()
    addon:hide_all_frames()
    local shown = { keyui_settings.show_keyboard, keyui_settings.show_mouse, keyui_settings.show_controller }
    keyui_settings.show_keyboard, keyui_settings.show_mouse, keyui_settings.show_controller = false, false, false
    SlashCmdList["KeyUI"]("")
    local selection, tiles = addon.selection_frame, 0
    if not (selection and selection:IsShown()) then
        problem("60y5 selection: no selection window with every device off")
    else
        for _, tile in ipairs(selection._children) do
            if tile:GetScript("OnEnter") and tile:GetScript("OnMouseDown") then
                tiles = tiles + 1
                local before = tile_sizes(tile)
                H.run_script(tile, "OnEnter")
                local hovered = tile_sizes(tile)
                H.run_script(tile, "OnLeave")
                local after = tile_sizes(tile)
                if hovered == before or not before:find("border 250 x 500", 1, true) then
                    problem(("60y5 selection tile %d: %s, hovered %s"):format(tiles, before, hovered))
                end
                if before ~= after then
                    problem(("60y5 selection tile %d: %s before the hover, %s after"):format(tiles, before, after))
                end
            end
        end
        if tiles ~= 3 then problem("60y5 selection: " .. tiles .. " device tiles found, expected 3") end
        selection:Hide()
    end
    keyui_settings.show_keyboard, keyui_settings.show_mouse, keyui_settings.show_controller =
        shown[1], shown[2], shown[3]
    SlashCmdList["KeyUI"]("")
end, { oracle = false })

-- A name that is refused leaves the rename and the copy popup up: the client keeps a
-- popup whose OnAccept returns true.
step("60y6 rename and copy with a refused name", function()
    keyui_settings.layout_edited_keyboard.Twin = one_key_layout()
    keyui_settings.layout_edited_keyboard.Taken = one_key_layout()
    local function accept(show, source, name)
        addon[show](addon, "keyboard", source)
        StaticPopup1.EditBox:SetText(name)
        return H.last_popup_info.OnAccept(StaticPopup1, StaticPopup1.data)
    end
    for _, show in ipairs({ "ShowLayoutRenamePopup", "ShowLayoutCopyPopup" }) do
        if accept(show, "Twin", "Taken") ~= true then
            problem("60y6 " .. show .. ": a name that is taken closes the popup")
        end
    end
    if accept("ShowLayoutCopyPopup", "Twin", "Twin 2") or not keyui_settings.layout_edited_keyboard["Twin 2"] then
        problem("60y6 copy: a good name is refused or leaves the popup up")
    end
    if accept("ShowLayoutRenamePopup", "Twin 2", "Twin 3") or not keyui_settings.layout_edited_keyboard["Twin 3"]
        or keyui_settings.layout_edited_keyboard["Twin 2"] then
        problem("60y6 rename: a good name is refused or leaves the popup up")
    end
    for _, name in ipairs({ "Twin", "Taken", "Twin 2", "Twin 3" }) do
        keyui_settings.layout_edited_keyboard[name] = nil
    end
    StaticPopup_Hide(H.last_popup)

    local mark = #H.printed
    SlashCmdList["KeyUI"]("help")
    if not printed_since(mark, "/keyui open") then
        problem("60y6 /keyui help does not name /keyui open")
    end
end)

step("60z hidden and saved again", function()
    H.fire("PLAYER_LOGOUT")
    keyui_settings.combat_mode = "hide"   -- for the Full Reset step
end)

-- Full Reset while KeyUI is held back with an edit: nothing of either is left, and the
-- combat mode is back at its default. Last, because it wipes the session.
step("61 Full Reset while held with an edit", function()
    start_edit("keyboard")
    H.enter_combat()
    toggle_minimap()
    H.leave_combat()
    if not (addon.suspension and addon.suspension.held) then
        problem("61 Full Reset: not held with the edit before the reset")
    end
    addon:ResetAddonSettings()
    if addon.suspension or addon.open or addon:GetEditedDevice() or addon:IsEditResumePending() then
        problem("61 Full Reset: suspension, edit or question left")
    end
    if keyui_settings.combat_mode ~= "close" then
        problem("61 Full Reset: mode=" .. tostring(keyui_settings.combat_mode))
    end
end, { oracle = false })

if mode == "dump" then
    io.write(table.concat(out, "\n"), "\n")
else
    for _, line in ipairs(out) do
        if line:match("^PROBLEM") then io.write(line, "\n") end
    end
end

if cover_flush then cover_flush() end
io.stderr:write(("harness: %s, %d problem(s)\n"):format(H.flavor, problems))
os.exit(problems > 0 and 1 or 0)
