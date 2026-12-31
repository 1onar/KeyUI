-- The menus: the arrow menu of each device frame, and the right-click menu of a key
-- (spells, macros, interface bindings, Unbind).
local T = ...
local H, addon, S = T.H, T.addon, T.S

S.macros.Burst = 135900
S.macros.Mount = 135901
S.macros.Trinket = 135902
S.macro_slots[1] = "Heal"       -- account macros
S.macro_slots[2] = "Mount"
S.macro_slots[121] = "Burst"    -- character macros
S.macro_slots[122] = "Trinket"
T.login(T.settings())
T.open()

local function frame_menu(button)
    wipe(H.menu_actions)
    wipe(H.menu_checked)
    button:Click()
end
local function pick(entry)
    if T.check(H.menu_actions[entry] ~= nil, "the menu has no entry '%s'", entry) then
        H.menu_actions[entry]()
        H.flush()
    end
end

T.case("keyboard arrow menu", function()
    local menu_button = addon.keyboard_frame.menu_button
    for _, toggle in ipairs({ { "Background", "show_keyboard_background" }, { "Fill Gaps", "fill_keyboard_gaps" },
        { "ESC", "close_on_esc" }, { "Lock", "position_locked" } }) do
        local entry, setting = toggle[1], toggle[2]
        frame_menu(menu_button)
        local before = keyui_settings[setting]
        T.check(H.menu_checked[entry] and H.menu_checked[entry]() == before, "%s: the tick does not show the setting", entry)
        pick(entry)
        T.check(keyui_settings[setting] == not before, "%s does not change %s", entry, setting)
        frame_menu(menu_button)
        T.check(H.menu_checked[entry]() == not before, "%s: the tick does not follow", entry)
        pick(entry)
        T.check(keyui_settings[setting] == before, "%s does not change %s back", entry, setting)
    end

    -- Ghost (click-through) needs Lock, and goes with it.
    frame_menu(menu_button)
    pick("Ghost")
    T.check(keyui_settings.click_through == false, "Ghost can be switched on without Lock")
    pick("Lock")
    pick("Ghost")
    T.check(keyui_settings.click_through == true and not T.key("keyboard", "Q"):IsMouseEnabled(),
        "Ghost with Lock: click_through %s, key takes the mouse: %s", tostring(keyui_settings.click_through),
        tostring(T.key("keyboard", "Q"):IsMouseEnabled()))
    pick("Lock")
    T.check(keyui_settings.click_through == false and keyui_settings.position_locked == false
        and T.key("keyboard", "Q"):IsMouseEnabled(), "unlocking leaves Ghost on")

    for _, option in ipairs(addon.COMBAT_MODE_OPTIONS) do
        frame_menu(menu_button)
        pick(option[2])
        T.check(keyui_settings.combat_mode == option[1], "Combat > %s: mode %s", option[2], tostring(keyui_settings.combat_mode))
        T.check(H.menu_checked[option[2]]() == true, "Combat > %s is not ticked", option[2])
    end
    for _, option in ipairs(addon.KEY_STYLE_OPTIONS) do
        frame_menu(menu_button)
        pick(option[2])
        T.check(keyui_settings.key_style == option[1] and T.key("keyboard", "Q").key_style == option[1],
            "Key Style > %s: style %s", option[2], tostring(keyui_settings.key_style))
    end
    for _, option in ipairs(addon.FRAME_BUTTON_MODE_OPTIONS) do
        frame_menu(menu_button)
        pick(option[2])
        T.check(keyui_settings.frame_buttons == option[1], "Buttons > %s: mode %s", option[2], tostring(keyui_settings.frame_buttons))
    end
    -- With the buttons hidden the menu is reached no more; the slash commands remain.
    addon:SetFrameButtonsMode("transparent")
    addon:SetKeyStyle("keycap")
    addon:SetCombatMode("close")
end)

T.case("the ESC entry", function()
    local function listed(name)
        for _, entry in ipairs(UISpecialFrames) do
            if entry == name then return true end
        end
        return false
    end
    T.check(listed("keyui_keyboard_frame"), "the keyboard is not closed by ESC by default")
    frame_menu(addon.keyboard_frame.menu_button)
    pick("ESC")
    T.check(not listed("keyui_keyboard_frame") and not listed("keyui_mouse_image")
        and not listed("keyui_controller_frame"), "ESC off leaves a frame in UISpecialFrames")
    H.press_escape()
    T.check(addon.open, "ESC closes KeyUI with the entry off")
    frame_menu(addon.keyboard_frame.menu_button)
    pick("ESC")
    H.press_escape()
    T.check(not addon.open, "ESC does not close KeyUI with the entry on")
    T.open()
end)

T.case("mouse and controller arrow menus", function()
    frame_menu(addon.mouse_image.menu_button)
    local graphic = keyui_settings.show_mouse_graphic
    pick("Background")
    T.check(keyui_settings.show_mouse_graphic == not graphic, "the mouse menu does not toggle the mouse graphic")
    pick("Background")
    T.check(H.menu_actions["Fill Gaps"] == nil and H.menu_actions["Keycap"] == nil,
        "the mouse menu offers keyboard entries")
    pick("Controls")
    T.check(addon.controls_frame and addon.controls_frame:IsShown() and addon.active_control_tab == "mouse",
        "Controls in the mouse menu does not open the Controls window on the Mouse tab")
    addon.controls_frame:Hide()
    H.opened_settings = nil
    pick("Options")
    T.check(H.opened_settings ~= nil, "Options in the mouse menu does not open the Options panel")

    frame_menu(addon.controller_frame.menu_button)
    local background = keyui_settings.show_controller_background
    pick("Background")
    T.check(keyui_settings.show_controller_background == not background,
        "the controller menu does not toggle its background")
    pick("Background")
end)

local function right_click(key)
    wipe(H.menu_actions)
    wipe(H.menu_texts)
    H.run_script(key, "OnMouseUp", "RightButton")
end

T.case("a key without a binding", function()
    local key = T.key("keyboard", "Y")
    right_click(key)
    T.check(H.menu_texts.Spells and H.menu_texts.Macro and H.menu_texts.Interface and H.menu_texts.Unbind,
        "the key menu lacks one of Spells, Macro, Interface, Unbind")
    T.check((H.menu_initializers or 0) > 0, "no entry of the key menu has an icon")
    for entry, icon in pairs({ Frostbolt = 135846, Fireball = 135812, Heal = 135907, Mount = 135901, Burst = 135900,
        Trinket = 135902 }) do
        T.check(H.menu_icons[entry] == icon, "%s has the icon %s in the menu, expected %d", entry,
            tostring(H.menu_icons[entry]), icon)
    end
    local mark = #H.printed
    pick("Frostbolt")
    T.check(S.bindings.Y == "Spell Frostbolt" and T.printed(mark, "Bound"), "Spells > Frostbolt binds %s", tostring(S.bindings.Y))
    T.check(key.binding == "Spell Frostbolt" and key.icon:GetTexture() == 135846, "the key does not show the spell")

    right_click(key)
    pick("Heal")
    T.check(S.bindings.Y == "Macro Heal", "General Macro > Heal binds %s", tostring(S.bindings.Y))
    right_click(key)
    pick("Burst")
    T.check(S.bindings.Y == "Macro Burst", "Player Macro > Burst binds %s", tostring(S.bindings.Y))
    T.check(key.icon:GetTexture() == 135900, "the key does not show the macro")

    right_click(key)
    pick("Move Forward")
    T.check(S.bindings.Y == "MOVEFORWARD", "Interface > Move Forward binds %s", tostring(S.bindings.Y))

    right_click(key)
    mark = #H.printed
    pick("Unbind")
    T.check(S.bindings.Y == nil and T.printed(mark, "Unbound key"), "Unbind leaves %s", tostring(S.bindings.Y))
    T.check(key.binding == "" or key.binding == nil, "the key still shows %s", tostring(key.binding))
end)

T.case("a key with Shift held", function()
    H.set_modifier("shift", true)
    H.flush()
    right_click(T.key("keyboard", "Y"))
    pick("Fireball")
    T.check(S.bindings["SHIFT-Y"] == "Spell Fireball" and S.bindings.Y == nil,
        "with Shift held the spell goes to Y=%s SHIFT-Y=%s", tostring(S.bindings.Y), tostring(S.bindings["SHIFT-Y"]))
    H.set_modifier("shift", false)
    H.flush()
end)

T.case("a key on an action slot", function()
    local key = T.key("keyboard", "1")
    right_click(key)
    pick("Frostbolt")
    T.check(S.actions[1] and S.actions[1].id == 116 and S.cursor == nil,
        "Spells > Frostbolt puts %s into slot 1", tostring(S.actions[1] and S.actions[1].id))
    T.check(S.bindings["1"] == "ACTIONBUTTON1", "the binding of the key changed to %s", tostring(S.bindings["1"]))
    T.check(key.icon:GetTexture() == 135846, "the key shows %s", tostring(key.icon:GetTexture()))

    right_click(key)
    pick("Burst")
    T.check(S.actions[1] and S.actions[1].kind == "macro" and S.actions[1].id == "Burst" and S.cursor == nil,
        "Player Macro > Burst puts %s into slot 1", tostring(S.actions[1] and S.actions[1].id))
    right_click(key)
    pick("Heal")
    T.check(S.actions[1] and S.actions[1].id == "Heal", "General Macro > Heal puts %s into slot 1",
        tostring(S.actions[1] and S.actions[1].id))
    -- Not the first macro of its list.
    for _, name in ipairs({ "Mount", "Trinket" }) do
        right_click(key)
        local mark = #H.printed
        pick(name)
        T.check(S.actions[1] and S.actions[1].id == name and S.cursor == nil and T.printed(mark, "Bound Macro"),
            "%s puts %s into slot 1", name, tostring(S.actions[1] and S.actions[1].id))
    end
end)

T.case("display-only keys", function()
    local left
    for _, button in ipairs(addon.keys_mouse) do
        if addon.display_only_keys[button.raw_key or ""] and button:IsShown() then left = button end
    end
    if not T.check(left ~= nil, "the mouse layout has no display-only key") then return end
    right_click(left)
    T.check(H.menu_texts["Display only"] and not H.menu_texts.Unbind and not H.menu_texts.Spells,
        "a display-only key offers bindings")
end)

T.case("in combat", function()
    keyui_settings.combat_mode = "stay"
    local key = T.key("keyboard", "Y")
    right_click(key)
    local to_key, unbind = H.menu_actions.Frostbolt, H.menu_actions.Unbind
    right_click(T.key("keyboard", "1"))
    local to_slot, macro_to_slot = H.menu_actions.Fireball, H.menu_actions.Heal
    local slot_before = S.actions[1]
    H.enter_combat()
    S.bindings.Y = "MOVEFORWARD"
    to_key()
    unbind()
    T.check(S.bindings.Y == "MOVEFORWARD", "a binding changed in combat: %s", tostring(S.bindings.Y))
    local mark = #H.printed
    to_slot()
    macro_to_slot()
    if H.modern then
        T.check(S.actions[1] == slot_before and T.printed(mark, "KeyUI"), "an action slot changed in combat on Retail")
    end
    H.leave_combat()
    S.bindings.Y = nil
end)
