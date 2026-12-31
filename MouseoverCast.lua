local _, addon = ...

-- Mouseover Cast for keys bound straight to a spell (issue #76).
--
-- Blizzard applies the "Mouseover Cast" option only on its action buttons: their
-- checkmouseovercast attribute makes SecureButton_GetModifiedUnit pick the unit under the
-- pointer (Blizzard_FrameXML/SecureTemplates.lua, all five clients). A key bound to
-- "Spell <name>" -- what the spell menu writes for a key without an action button -- is
-- cast by the client itself and always takes the normal target.
--
-- While the option is on, each such key gets a session-only override binding to a
-- hidden secure button, KeyUISpellCast, clicked with the spell as its button name:
-- "CLICK KeyUISpellCast:Frost Shock(Rank 2)". For that button name the button runs the
-- macro text in "*macrotext-<spell>", e.g. "/cast [@mouseover,harm][] Frost Shock(Rank 2)",
-- with the mouseover modifier key and help/harm as the client's own check uses them.
-- The saved binding stays "Spell <name>": without KeyUI, or with the option off, the key
-- casts as before. Spells that are neither helpful nor harmful keep their plain binding.
-- KeyUI itself reads such a key as its "Spell <name>" binding (lookup_binding, Core/Bindings.lua).
--
-- Overrides and attributes are protected, so a change during a fight is applied when it
-- ends; the overrides already set keep working in combat. Each pass compares with what
-- is set and changes only the difference, so the UPDATE_BINDINGS its own overrides cause
-- ends in a pass that changes nothing.

local BUTTON_NAME = "KeyUISpellCast"
-- The spell menu writes "Spell <name>"; the client may report the command in capitals.
local COMMAND_PREFIXES = { "Spell ", "SPELL " }

local cast_button = CreateFrame("Button", BUTTON_NAME, UIParent, "SecureActionButtonTemplate")
cast_button:Hide()
-- Both edges: SecureActionButton_OnClick acts on the one the ActionButtonUseKeyDown
-- setting asks for, as on Blizzard's action buttons.
cast_button:RegisterForClicks("AnyDown", "AnyUp")

local active = {}        -- key -> spell string of the override set now
local macro_texts = {}   -- spell string -> macro text written to the button
local scheduled = false  -- a pass is queued for the next frame
local spellbook_stale = false

local function mouseover_cast_enabled()
    return C_CVar.GetCVarBool("enableMouseoverCast") == true
end

-- The macro text for a spell, or nil when the client's check would never pick the
-- mouseover for it (neither helpful nor harmful).
local function macro_text(spell, spell_id)
    local helpful = C_Spell.IsSpellHelpful(spell_id)
    local harmful = C_Spell.IsSpellHarmful(spell_id)
    if not helpful and not harmful then
        return nil
    end
    local condition = "@mouseover,"
    local modifier = GetModifiedClick("MOUSEOVERCAST")
    if modifier and modifier ~= "" and modifier ~= "NONE" then
        condition = "mod:" .. modifier:lower() .. "," .. condition
    end
    local clauses = ""
    if helpful then
        clauses = clauses .. "[" .. condition .. "help]"
    end
    if harmful then
        clauses = clauses .. "[" .. condition .. "harm]"
    end
    return "/cast " .. clauses .. "[] " .. spell
end

-- The spell strings a binding can name for a spellbook entry: the bare name and, with a
-- rank, "Name(Rank n)" as the spell menu writes it for lower ranks.
local function spell_strings(spell)
    local rank = spell.rank
    if (rank == nil or rank == "") and spell.id and C_Spell.GetSpellSubtext then
        rank = C_Spell.GetSpellSubtext(spell.id)
    end
    if rank and rank ~= "" then
        return spell.name, spell.name .. "(" .. rank .. ")"
    end
    return spell.name
end

-- key -> spell string, and spell string -> macro text, for every key bound to a spell
-- that should follow Mouseover Cast now.
local function wanted_overrides()
    local wanted, texts = {}, {}
    if not mouseover_cast_enabled() then
        return wanted, texts
    end
    if spellbook_stale or not addon.spells or next(addon.spells) == nil then
        addon:load_spellbook()
        spellbook_stale = false
    end
    for _, tab in pairs(addon.spells or {}) do
        for _, spell in ipairs(tab) do
            if spell.name and spell.id then
                for _, spell_string in ipairs({ spell_strings(spell) }) do
                    for _, prefix in ipairs(COMMAND_PREFIXES) do
                        for _, key in ipairs({ GetBindingKey(prefix .. spell_string) }) do
                            if not wanted[key] then
                                local text = texts[spell_string] or macro_text(spell_string, spell.id)
                                if text then
                                    wanted[key] = spell_string
                                    texts[spell_string] = text
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return wanted, texts
end

local function apply()
    scheduled = false
    if InCombatLockdown() then
        addon.mouseover_cast_pending = true
        return
    end
    addon.mouseover_cast_pending = false

    local wanted, texts = wanted_overrides()
    for spell_string, text in pairs(texts) do
        if macro_texts[spell_string] ~= text then
            cast_button:SetAttribute("*type-" .. spell_string, "macro")
            cast_button:SetAttribute("*macrotext-" .. spell_string, text)
            macro_texts[spell_string] = text
        end
    end
    for key, spell_string in pairs(active) do
        if wanted[key] ~= spell_string then
            SetOverrideBinding(cast_button, false, key, nil)
            active[key] = nil
        end
    end
    for key, spell_string in pairs(wanted) do
        if active[key] ~= spell_string then
            SetOverrideBindingClick(cast_button, false, key, BUTTON_NAME, spell_string)
            active[key] = spell_string
        end
    end
end

local function schedule()
    if scheduled then
        return
    end
    scheduled = true
    C_Timer.After(0, apply)
end

-- The keys KeyUI currently routes through the button (key -> spell string), for
-- /keyui report and the harness.
function addon:GetMouseoverCastOverrides()
    return active
end

local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "UPDATE_BINDINGS", "SPELLS_CHANGED",
    "CVAR_UPDATE", "PLAYER_REGEN_ENABLED" }) do
    addon.compat.register_event(events, event)
end
events:SetScript("OnEvent", function(_, event, name)
    if event == "CVAR_UPDATE" then
        -- The CVar's name, or the event name SetCVar was given (ENABLE_MOUSEOVER_CAST).
        if type(name) ~= "string" or not name:lower():find("mouseover") then
            return
        end
    elseif event == "SPELLS_CHANGED" then
        spellbook_stale = true
        if not mouseover_cast_enabled() and next(active) == nil then
            return
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        if not addon.mouseover_cast_pending then
            return
        end
    end
    schedule()
end)
