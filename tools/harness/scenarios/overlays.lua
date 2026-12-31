-- What a key shows about its action besides the icon: cooldown, charges, loss of control,
-- count, usable tint, range, attack flash, auto-cast, the Assisted Combat mark. On Retail
-- and Forever the timings are secret in combat; nothing may look into them then.
local T = ...
local H, addon, S = T.H, T.addon, T.S

local function action(id, texture) return { kind = "spell", id = id, texture = texture } end
S.actions[3] = action(3003, 3003)
S.actions[5] = { kind = "assistedcombat", texture = 5005, assisted = true }
S.bindings["3"], S.bindings["5"] = "ACTIONBUTTON3", "ACTIONBUTTON5"
S.bindings.A, S.bindings.S = "BONUSACTIONBUTTON1", "BONUSACTIONBUTTON2"
S.spells.Bite = { id = 17253, texture = 6001 }
S.pet_actions = {
    [1] = { name = "Bite", texture = 6001, spell_id = 17253 },
    [2] = { name = "PET_ACTION_FOLLOW", texture = "PET_FOLLOW_TEXTURE", is_token = true },
}
_G.PET_FOLLOW_TEXTURE = 6002

T.login(T.settings())
keyui_settings.combat_mode = "stay"
T.open()

local function key(raw) return T.key("keyboard", raw) end
local function update(event, ...)
    H.fire(event, ...)
    H.flush()
end
-- What a cooldown widget was given: nil, or its kind ("numbers" for SetCooldown, else the
-- kind of the duration object), start and duration.
local function drawn(cooldown)
    local value = cooldown and cooldown._cooldown
    if not value then return nil end
    local object = H.duration_objects[value]
    if object then return object.kind, object.start, object.duration end
    return "numbers", value[1], value[2]
end
local function expect_cooldown(what, cooldown, kind, start, duration)
    local got_kind, got_start, got_duration = drawn(cooldown)
    local want_kind = kind and (H.modern and kind or "numbers") or nil
    T.check(got_kind == want_kind and got_start == start and got_duration == duration,
        "%s: drawn %s %s %s, expected %s %s %s", what, tostring(got_kind), tostring(got_start),
        tostring(got_duration), tostring(want_kind), tostring(start), tostring(duration))
end

T.case("the cooldown of an action slot", function()
    local one = key("1")
    expect_cooldown("no cooldown", one.cooldown)
    S.actions[1].cooldown = { 100, 8 }
    update("SPELL_UPDATE_COOLDOWN")
    expect_cooldown("slot 1", one.cooldown, "cooldown", 100, 8)
    expect_cooldown("slot 2 beside it", key("2").cooldown)
    S.actions[1].cooldown = nil
    update("SPELL_UPDATE_COOLDOWN")
    expect_cooldown("slot 1 after the cooldown", one.cooldown)
end)

T.case("charges", function()
    local one = key("1")
    S.actions[1].charges = { 1, 2, 200, 20 }
    S.actions[1].count = "1"
    update("SPELL_UPDATE_CHARGES")
    -- No cooldown of its own: the swipe shows the charge coming back, the ring as well.
    expect_cooldown("the swipe", one.cooldown, "charge", 200, 20)
    expect_cooldown("the charge ring", one.charge_cooldown, "charge", 200, 20)
    T.check(one.charge_cooldown:IsShown(), "the charge ring is hidden while a charge recovers")
    T.check(one.count_text:GetText() == "1", "the count shows %s", tostring(one.count_text:GetText()))

    -- With a cooldown of its own the swipe shows that one.
    S.actions[1].cooldown = { 210, 1.5 }
    update("SPELL_UPDATE_COOLDOWN")
    expect_cooldown("the swipe with a cooldown", one.cooldown, "cooldown", 210, 1.5)
    S.actions[1].cooldown = nil

    S.actions[1].charges = { 2, 2, 0, 0 }
    S.actions[1].count = "2"
    update("SPELL_UPDATE_CHARGES")
    expect_cooldown("the swipe with all charges", one.cooldown)
    T.check(not one.charge_cooldown:IsShown(), "the charge ring stays with all charges back")
    T.check(one.count_text:GetText() == "2", "the count shows %s", tostring(one.count_text:GetText()))

    keyui_settings.show_charge_cooldown = false
    S.actions[1].charges = { 1, 2, 200, 20 }
    update("SPELL_UPDATE_CHARGES")
    T.check(not one.charge_cooldown:IsShown(), "the charge ring shows with its setting off")
    keyui_settings.show_charge_cooldown = true
    S.actions[1].charges, S.actions[1].count = nil, nil
    update("SPELL_UPDATE_CHARGES")
    T.check(one.count_text:GetText() == "", "the count stays at %s", tostring(one.count_text:GetText()))
end)

T.case("a key bound to a spell and the pet keys", function()
    local q, pet_spell, pet_mode = key("Q"), key("A"), key("S")
    S.spells.Fireball.cooldown = { 50, 6 }
    S.spells.Bite.cooldown = { 40, 3 }
    S.pet_actions[2].cooldown = { 30, 5 }
    update("SPELL_UPDATE_COOLDOWN")
    expect_cooldown("Spell Fireball", q.cooldown, "spell", 50, 6)
    -- A pet spell is read by its spell, a pet mode from the pet bar, which has no duration
    -- objects on any client.
    expect_cooldown("the pet spell", pet_spell.cooldown, "spell", 40, 3)
    local kind, start, duration = drawn(pet_mode.cooldown)
    T.check(kind == "numbers" and start == 30 and duration == 5, "the pet mode draws %s %s %s", tostring(kind),
        tostring(start), tostring(duration))
    S.spells.Fireball.cooldown, S.spells.Bite.cooldown, S.pet_actions[2].cooldown = nil, nil, nil
    update("PET_BAR_UPDATE_COOLDOWN")
    expect_cooldown("Spell Fireball afterwards", q.cooldown)
    expect_cooldown("the pet spell afterwards", pet_spell.cooldown)
    expect_cooldown("the pet mode afterwards", pet_mode.cooldown)
end)

T.case("loss of control", function()
    local one = key("1")
    S.actions[1].cooldown = { 100, 8 }
    S.actions[1].loc = { 300, 4, replaces = true }
    update("LOSS_OF_CONTROL_ADDED")
    expect_cooldown("the red swipe", one.loc_cooldown, "loc", 300, 4)
    T.check(one.loc_cooldown:IsShown(), "the loss-of-control swipe is hidden")
    if H.modern then
        expect_cooldown("the swipe under it", one.cooldown)
    end
    keyui_settings.show_loc_cooldown = false
    update("LOSS_OF_CONTROL_UPDATE")
    T.check(not one.loc_cooldown:IsShown(), "the loss-of-control swipe shows with its setting off")
    keyui_settings.show_loc_cooldown = true
    S.actions[1].loc, S.actions[1].cooldown = nil, nil
    update("LOSS_OF_CONTROL_UPDATE")
    T.check(not one.loc_cooldown:IsShown(), "the loss-of-control swipe outlives the effect")
    expect_cooldown("the swipe afterwards", one.cooldown)
end)

T.case("usable tint", function()
    local one = key("1")
    local function tint() return table.concat({ one.icon:GetVertexColor() }, " ", 1, 3) end
    T.check(tint() == "1 1 1", "a usable action is tinted %s", tint())
    S.actions[1].usable = false
    update("ACTIONBAR_UPDATE_USABLE")
    T.check(tint() == "0.4 0.4 0.4", "an unusable action is tinted %s", tint())
    S.actions[1].usable, S.actions[1].no_mana = nil, true
    update("ACTIONBAR_UPDATE_USABLE")
    T.check(tint() == "0.5 0.5 1", "an action without mana is tinted %s", tint())
    S.actions[1].no_mana = nil
    update("UPDATE_SHAPESHIFT_USABLE")
    T.check(tint() == "1 1 1", "the tint stays at %s", tint())
end)

T.case("range", function()
    local one = key("1")
    local function colour() return table.concat({ one.short_key:GetTextColor() }, " ", 1, 3) end
    S.actions[1].in_range = false
    H.frame(0.2)
    T.check(colour() == "1 0.2 0.2", "out of range the key name is %s", colour())
    -- No target: the colour stays as it is.
    S.actions[1].in_range = nil
    H.frame(0.2)
    T.check(colour() == "1 0.2 0.2", "without a target the key name turns %s", colour())
    S.actions[1].in_range = true
    H.frame(0.2)
    T.check(colour() == "1 1 1", "in range the key name is %s", colour())
    -- The poll stops with KeyUI closed.
    S.actions[1].in_range = false
    addon:hide_all_frames()
    H.frame(0.2)
    T.check(not addon.range_poll_frame:IsShown(), "the range poll runs with KeyUI closed")
    S.actions[1].in_range = nil
    T.open()
end)

T.case("attack flash", function()
    local one = key("1")
    S.actions[1].attack, S.actions[1].current = true, true
    update("PLAYER_ENTER_COMBAT")
    T.check(one.flashing == true, "the attack action does not flash")
    local seen = {}
    for _ = 1, 4 do
        H.frame(0.4)
        seen[one.flash_texture:IsShown()] = true
    end
    T.check(seen[true] and seen[false], "the flash does not blink")
    S.actions[1].current = nil
    update("PLAYER_LEAVE_COMBAT")
    T.check(one.flashing == false and not one.flash_texture:IsShown(), "the flash goes on after the attack")
    -- With no key flashing the ticker rests, and wakes when one starts again.
    H.frame(0.4)
    T.check(not addon.flash_frame:IsShown(), "the flash ticker runs with nothing to flash")
    S.actions[1].attack, S.actions[1].autorepeat = nil, true
    update("START_AUTOREPEAT_SPELL")
    T.check(one.flashing == true, "an auto-repeat action does not flash")
    T.check(addon.flash_frame:IsShown(), "the flash ticker sleeps through a flash")
    H.frame(0.4)
    T.check(one.flash_texture:IsShown(), "a flash does not start with its texture")
    H.frame(0.4)
    T.check(not one.flash_texture:IsShown() and addon.flash_frame:IsShown(), "a flash does not go off again")
    -- Closing and opening leaves it running for a key that still flashes.
    addon:hide_all_frames()
    H.frame(0.4)
    T.check(not addon.flash_frame:IsShown(), "the flash ticker runs with KeyUI closed")
    T.open()
    H.frame(0.4)
    H.frame(0.4)
    T.check(addon.flash_frame:IsShown() and one.flashing == true, "after reopening the flash is %s, its ticker %s",
        tostring(one.flashing), tostring(addon.flash_frame:IsShown()))
    keyui_settings.show_attack_flash = false
    update("ACTIONBAR_UPDATE_STATE")
    T.check(one.flashing == false, "the flash runs with its setting off")
    keyui_settings.show_attack_flash = true
    S.actions[1].autorepeat = nil
    update("STOP_AUTOREPEAT_SPELL")
    T.check(one.flashing == false, "the flash goes on after auto-repeat")
end)

T.case("auto-cast", function()
    local three = key("3")
    T.check(not three.autocast_overlay:IsShown(), "an action without auto-cast shows the overlay")
    S.actions[3].autocast = { true, true }
    update("PET_BAR_UPDATE")
    T.check(three.autocast_overlay:IsShown() and three.autocast_overlay._autocast == true,
        "auto-cast on: overlay shown %s, running %s", tostring(three.autocast_overlay:IsShown()),
        tostring(three.autocast_overlay._autocast))
    S.actions[3].autocast = { true, false }
    update("PET_BAR_UPDATE")
    T.check(three.autocast_overlay:IsShown() and three.autocast_overlay._autocast == false,
        "auto-cast allowed and off is not told from on")
    keyui_settings.show_pet_autocast = false
    update("PET_BAR_UPDATE")
    T.check(not three.autocast_overlay:IsShown(), "the overlay shows with its setting off")
    keyui_settings.show_pet_autocast = true
    S.actions[3].autocast = nil
    update("PET_BAR_UPDATE")
    T.check(not three.autocast_overlay:IsShown(), "the overlay outlives auto-cast")
end)

T.case("Action Bar Mode off", function()
    local one = key("1")
    S.actions[1].cooldown, S.actions[1].count, S.actions[1].usable = { 100, 8 }, "4", false
    S.actions[1].in_range = false
    update("SPELL_UPDATE_CHARGES")
    update("ACTIONBAR_UPDATE_USABLE")
    H.frame(0.2)
    T.check(drawn(one.cooldown) ~= nil and one.count_text:GetText() == "4", "the overlays are not there to begin with")
    local checkbox = addon:get_controls_frame().actionbar_mode_cb
    checkbox:Click()
    H.flush()
    T.check(drawn(one.cooldown) == nil and one.count_text:GetText() == "" and one.icon:GetVertexColor() == 1
        and select(2, one.short_key:GetTextColor()) == 1, "an overlay stays with Action Bar Mode off")
    update("SPELL_UPDATE_COOLDOWN")
    update("SPELL_UPDATE_CHARGES")
    update("ACTIONBAR_UPDATE_USABLE")
    H.frame(0.2)
    T.check(drawn(one.cooldown) == nil and one.count_text:GetText() == "" and one.icon:GetVertexColor() == 1
        and select(2, one.short_key:GetTextColor()) == 1, "an event brings an overlay back with Action Bar Mode off")
    checkbox:Click()
    H.flush()
    T.check(drawn(one.cooldown) ~= nil and one.count_text:GetText() == "4" and one.icon:GetVertexColor() ~= 1,
        "the overlays do not come back with Action Bar Mode")
    S.actions[1].cooldown, S.actions[1].count, S.actions[1].usable, S.actions[1].in_range = nil, nil, nil, nil
    addon:refresh_keys()
    H.flush()
end)

-- Retail and Forever: in combat the timings and the count are secret. They may be handed
-- to SetText and, as a duration object, to the cooldown; any look into them raises.
T.case("in combat", function()
    local one, q, pet = key("1"), key("Q"), key("S")
    H.enter_combat()
    S.actions[1].cooldown = { 100, 8 }
    S.actions[1].charges = { 1, 2, 200, 20 }
    S.actions[1].count = "1"
    S.actions[1].loc = { 300, 4 }
    S.spells.Fireball.cooldown = { 50, 6 }
    S.pet_actions[2].cooldown = { 30, 5 }
    update("SPELL_UPDATE_COOLDOWN")
    update("SPELL_UPDATE_CHARGES")
    addon:refresh_keys()
    H.flush()
    T.check(H.secrets_on() == H.modern, "secrets are %s on %s", tostring(H.secrets_on()), H.flavor)
    expect_cooldown("slot 1", one.cooldown, "cooldown", 100, 8)
    expect_cooldown("the charge ring", one.charge_cooldown, "charge", 200, 20)
    expect_cooldown("the red swipe", one.loc_cooldown, "loc", 300, 4)
    expect_cooldown("Spell Fireball", q.cooldown, "spell", 50, 6)
    T.check(drawn(pet.cooldown) == "numbers", "the pet mode draws %s", tostring(drawn(pet.cooldown)))
    local count = one.count_text:GetText()
    T.check(H.is_secret(count) == H.modern and H.reveal(count) == "1", "the count shows %s (secret: %s)",
        tostring(H.reveal(count)), tostring(H.is_secret(count)))

    -- The numeric readers, should anything reach them with secrets about: no data, no error.
    if H.modern then
        local start, duration = addon:GetButtonCooldownData(one)
        T.check(start == nil and duration == nil, "GetButtonCooldownData hands out secret timings")
    end

    S.actions[1].cooldown, S.actions[1].charges, S.actions[1].count, S.actions[1].loc = nil, nil, nil, nil
    S.spells.Fireball.cooldown, S.pet_actions[2].cooldown = nil, nil
    update("SPELL_UPDATE_COOLDOWN")
    update("SPELL_UPDATE_CHARGES")
    expect_cooldown("slot 1 afterwards", one.cooldown)
    T.check(not one.charge_cooldown:IsShown() and not one.loc_cooldown:IsShown(), "a ring outlives its cooldown in combat")
    T.check(H.reveal(one.count_text:GetText()) == "", "the count stays at %s", tostring(H.reveal(one.count_text:GetText())))
    H.leave_combat()
end)

T.case("the Assisted Combat mark", function()
    local five, one = key("5"), key("1")
    T.check(five.assisted_combat_clip and five.assisted_combat_clip:IsShown(), "the Assisted Combat key has no mark")
    T.check(one.assisted_combat_clip == nil, "an ordinary key has the mark")
    -- An atlas where the client has it, else a file and the part of it to draw.
    local overlay = five.assisted_combat_overlay
    local function look()
        return tostring(overlay:GetTexture()) .. " " .. table.concat(overlay._texcoord or {}, " ")
    end
    local resting = look()
    H.enter_combat()
    T.check(look() ~= resting, "the mark looks the same in combat (%s)", look())
    H.leave_combat()
    T.check(look() == resting, "the mark stays %s after combat", look())

    -- The action leaves the slot: the mark goes.
    local held = S.actions[5]
    S.actions[5] = action(3005, 3005)
    update("ACTIONBAR_SLOT_CHANGED", 5)
    T.check(not five.assisted_combat_clip:IsShown(), "the mark stays on an ordinary action")
    S.actions[5] = held
    update("ACTIONBAR_SLOT_CHANGED", 5)
    T.check(five.assisted_combat_clip:IsShown(), "the mark does not come back")
end)

-- A proc of a rotation spell: the Assisted Combat key gets the burst, the spell's own key
-- only the quiet ring (AssistedCombatManager:ShouldDowngradeSpellAlertForButton).
T.case("procs with Assisted Combat", function()
    local five, one, two = key("5"), key("1"), key("2")
    S.assisted = { available = true, spell = 133, rotation = { 133 } }
    S.procs[133] = true
    update("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 133)
    T.check(five.proc_glow == "full", "the Assisted Combat key glows %s", tostring(five.proc_glow))
    T.check(five.SpellActivationAlert and five.SpellActivationAlert.ProcStartFlipbook:GetAtlas() == "OneButton_ProcStart_Flipbook",
        "the Assisted Combat key does not use its own burst")
    T.check(one.proc_glow == "alt" and one.KeyUI_ProcAltGlow:IsShown(), "the key of the spell glows %s", tostring(one.proc_glow))
    T.check(two.proc_glow == nil, "a key of another spell glows")
    -- A redraw keeps both.
    addon:refresh_keys()
    H.flush()
    T.check(five.proc_glow == "full" and one.proc_glow == "alt", "a redraw changes the glows to %s and %s",
        tostring(five.proc_glow), tostring(one.proc_glow))
    S.procs[133] = nil
    update("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 133)
    T.check(five.proc_glow == nil and one.proc_glow == nil, "a glow outlives the proc")

    -- A spell outside the rotation: the burst on its own key, nothing on the Assisted Combat key.
    S.procs[116] = true
    update("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 116)
    T.check(two.proc_glow == "full" and five.proc_glow == nil, "outside the rotation: %s and %s",
        tostring(two.proc_glow), tostring(five.proc_glow))
    T.check(two.SpellActivationAlert.ProcStartFlipbook:GetAtlas() == "UI-HUD-ActionBar-Proc-Start-Flipbook",
        "an ordinary key uses the Assisted Combat burst")
    S.procs[116] = nil
    update("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 116)
    T.check(two.proc_glow == nil, "the glow outlives the proc")

    -- Two rotation spells with a proc: the Assisted Combat key glows until both are over.
    S.assisted.rotation = { 133, 116 }
    S.procs[133] = true
    update("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 133)
    S.procs[116] = true
    update("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 116)
    T.check(five.proc_glow == "full" and one.proc_glow == "alt" and two.proc_glow == "alt",
        "two rotation procs: %s, %s, %s", tostring(five.proc_glow), tostring(one.proc_glow), tostring(two.proc_glow))
    S.procs[133] = nil
    update("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 133)
    T.check(five.proc_glow == "full" and five.SpellActivationAlert:IsShown(),
        "the Assisted Combat key glows %s with one of two procs left", tostring(five.proc_glow))
    T.check(one.proc_glow == nil and two.proc_glow == "alt", "one of two procs over: %s, %s",
        tostring(one.proc_glow), tostring(two.proc_glow))
    S.procs[116] = nil
    update("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 116)
    T.check(five.proc_glow == nil and two.proc_glow == nil, "both procs over: %s, %s",
        tostring(five.proc_glow), tostring(two.proc_glow))
    S.assisted = nil

    -- The event counts for its spell, whatever IsSpellOverlayed says at that moment.
    update("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 116)
    T.check(two.proc_glow == "full", "a proc the client does not list yet: %s", tostring(two.proc_glow))
    S.procs[116] = true
    update("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 116)
    T.check(two.proc_glow == nil, "a proc the client still lists: %s", tostring(two.proc_glow))
    S.procs[116] = nil

    -- With Proc Glow off an event lights nothing.
    keyui_settings.show_proc_glow = false
    S.procs[116] = true
    update("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 116)
    T.check(two.proc_glow == nil, "Proc Glow off: %s", tostring(two.proc_glow))
    keyui_settings.show_proc_glow = true
    S.procs[116] = nil
    update("SPELL_ACTIVATION_OVERLAY_GLOW_HIDE", 116)
end)

T.case("Assisted Combat in the key menu", function()
    local function right_click(button)
        wipe(H.menu_actions)
        wipe(H.menu_texts)
        H.run_script(button, "OnMouseUp", "RightButton")
    end
    right_click(key("3"))
    T.check(H.menu_actions["Assisted Combat"] == nil, "the entry is offered without Assisted Combat")

    S.assisted = { available = true, spell = 133, rotation = { 133 } }
    right_click(key("3"))
    if not T.check(H.menu_actions["Assisted Combat"] ~= nil, "the key menu has no Assisted Combat entry") then return end
    local mark = #H.printed
    H.menu_actions["Assisted Combat"]()
    H.flush()
    T.check(S.actions[3] and S.actions[3].assisted == true and S.cursor == nil and T.printed(mark, "Bound"),
        "the entry does not put the action into slot 3")
    T.check(key("3").assisted_combat_clip and key("3").assisted_combat_clip:IsShown(), "key 3 does not get the mark")

    -- A key without an action slot cannot take it.
    right_click(key("Y"))
    mark = #H.printed
    H.menu_actions["Assisted Combat"]()
    T.check(S.bindings.Y == nil and T.printed(mark, "can only be bound to action bar slots"),
        "the entry does something for a key without a slot")

    -- Not in combat on Retail and Forever.
    right_click(key("2"))
    local to_slot = H.menu_actions["Assisted Combat"]
    local before = S.actions[2]
    H.enter_combat()
    mark = #H.printed
    to_slot()
    if H.modern then
        T.check(S.actions[2] == before and T.printed(mark, "KeyUI"), "the action slot changes in combat")
    end
    H.leave_combat()
    S.assisted = nil
end)
