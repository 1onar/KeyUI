-- The minimap button: what a click does in each state, and what its tooltip says about it.
local T = ...
local H, addon = T.H, T.addon

T.login(T.settings())

local function tooltip()
    local lines = {}
    H.ldb.OnTooltipShow({ AddLine = function(_, text) lines[#lines + 1] = text end })
    return table.concat(lines, "\n")
end
local function click(button)
    local mark = #H.printed
    H.ldb.OnClick(nil, button or "LeftButton")
    H.flush()
    return mark
end
local function says(text, part) return text:find(part, 1, true) ~= nil end

T.case("tooltip", function()
    local text = tooltip()
    T.check(says(text, "KeyUI") and says(text, "to toggle addon") and says(text, "to open options"),
        "the tooltip lacks the title or a click hint:\n%s", text)
    for _, option in ipairs(addon.COMBAT_MODE_OPTIONS) do
        addon:SetCombatMode(option[1])
        T.check(says(tooltip(), "When combat starts:|r |cFF00FF00" .. option[2]), "mode %s: the tooltip does not name %s",
            option[1], option[2])
    end
    T.check(not says(tooltip(), "Hidden for combat"), "the tooltip speaks of hiding with KeyUI closed")
    -- A tooltip that cannot take lines is left alone.
    H.ldb.OnTooltipShow(nil)
    H.ldb.OnTooltipShow({})
end)

T.case("clicks", function()
    addon:SetCombatMode("close")
    click()
    T.check(addon.open, "a left click does not open KeyUI")
    click()
    T.check(not addon.open, "a second left click does not close it")
    H.opened_settings = nil
    click("RightButton")
    T.check(H.opened_settings ~= nil, "a right click does not open the options")
    click("MiddleButton")
    T.check(not addon.open, "a middle click does something")
end)

T.case("in combat", function()
    H.enter_combat()
    local mark = click()
    T.check(not addon.open and T.printed(mark, "Cannot open while in combat"), "a left click in combat is not refused")
    H.opened_settings = nil
    mark = click("RightButton")
    T.check(H.opened_settings == nil and T.printed(mark, "Cannot open settings while in combat"),
        "a right click in combat opens the options")
    H.leave_combat()
end)

-- "Hide, then reopen": during the fight a left click decides whether KeyUI comes back, and
-- the tooltip says which it is.
T.case("hidden for combat", function()
    addon:SetCombatMode("hide")
    click()
    T.check(addon.open, "KeyUI does not open")
    H.enter_combat()
    local text = tooltip()
    T.check(addon.suspension ~= nil, "KeyUI is not hidden for the fight")
    T.check(says(text, "will reopen afterwards") and says(text, "to keep it closed"), "hidden, coming back:\n%s", text)
    click()
    text = tooltip()
    T.check(says(text, "will stay closed afterwards") and says(text, "to reopen after combat"), "hidden, held back:\n%s", text)
    click()
    T.check(says(tooltip(), "will reopen afterwards"), "a second click does not bring the return back")
    H.leave_combat()
    T.check(addon.open and not says(tooltip(), "Hidden for combat"), "after combat: open %s, tooltip:\n%s",
        tostring(addon.open), tooltip())
end)

T.case("without the options panel", function()
    local category = addon.settingsCategory
    addon.settingsCategory = nil
    local mark = click("RightButton")
    T.check(T.printed(mark, "Settings panel not available"), "a missing options panel is not reported")
    addon.settingsCategory = category
end)
