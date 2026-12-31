-- The slash commands, the performance overlay and the CLICK diagnostics.
local T = ...
local H, addon, S = T.H, T.addon, T.S

-- A CLICK binding whose button does not exist: /keyui diag lists it.
S.bindings["F"] = "CLICK NoSuchHarnessButton:LeftButton"
T.login(T.settings())

local function slash(text)
    local mark = #H.printed
    SlashCmdList["KeyUI"](text)
    H.flush()
    return mark
end

T.case("/keyui help and an unknown command", function()
    local mark = slash("help")
    for _, command in ipairs({ "/keyui open", "/keyui toggle", "/keyui options", "/keyui controls", "/keyui perf",
        "/keyui diag", "/keyui diagreset", "/keyui report" }) do
        T.check(T.printed(mark, command), "help does not name %s", command)
    end
    mark = slash("  Bogus  ")
    T.check(T.printed(mark, "Unknown command 'bogus'") and T.printed(mark, "/keyui help"),
        "an unknown command is not answered with the help")
    T.check(not addon.open, "help opened KeyUI")
end)

T.case("/keyui, open, toggle", function()
    for _, command in ipairs({ "open", "toggle", "" }) do
        slash(command)
        T.check(addon.open and addon.keyboard_frame:IsShown(), "/keyui %s does not open KeyUI", command)
        addon:hide_all_frames()
        T.check(not addon.open, "KeyUI does not close")
    end

    -- toggle closes what is open; open and the bare command leave it open.
    slash("toggle")
    slash("open")
    slash("")
    T.check(addon.open and addon.keyboard_frame:IsShown(), "/keyui open closes an open KeyUI")
    slash("TOGGLE")
    H.flush()
    T.check(not addon.open and not addon.keyboard_frame:IsShown(), "/keyui toggle does not close KeyUI")

    -- In a fight it closes, but cannot open.
    slash("toggle")
    keyui_settings.combat_mode = "stay"
    H.enter_combat()
    T.check(addon.open, "KeyUI does not stay open in the fight")
    slash("toggle")
    H.flush()
    T.check(not addon.open, "/keyui toggle does not close KeyUI in a fight")
    local mark = slash("toggle")
    T.check(not addon.open and T.printed(mark, "Cannot open while in combat"), "/keyui toggle in a fight, closed: no word why")
    H.leave_combat()
    H.flush()
    T.check(not addon.keyboard_frame:IsShown(), "the keyboard is still on screen after the fight")
    slash("")
end)

T.case("/keyui controls and options", function()
    slash("controls")
    T.check(addon.controls_frame and addon.controls_frame:IsShown() and addon.active_control_tab == "keyboard",
        "/keyui controls does not open the Controls window on the keyboard tab")
    slash("controls")
    T.check(not addon.controls_frame:IsShown(), "/keyui controls does not close the Controls window")
    addon.keyboard_frame.close_button:Click()
    slash("controls")
    T.check(addon.controls_frame:IsShown() and addon.active_control_tab == "mouse",
        "/keyui controls with the keyboard closed: tab %s", tostring(addon.active_control_tab))
    addon.controls_frame:Hide()

    H.opened_settings = nil
    slash("options")
    T.check(H.opened_settings ~= nil, "/keyui options does not open the Options panel")
    H.enter_combat()
    local mark = slash("options")
    T.check(T.printed(mark, "Cannot open settings while in combat"), "/keyui options in combat is not refused")
    H.leave_combat()
end)

T.case("/keyui perf", function()
    slash("")
    local mark = slash("perf on")
    local overlay = addon.performance_overlay
    T.check(keyui_settings.performance_debug == true and overlay and overlay:IsShown()
        and T.printed(mark, "performance_debug enabled"), "perf on shows no overlay")
    H.fire("UPDATE_BINDINGS")
    H.fire("ACTIONBAR_SLOT_CHANGED", 1)
    H.flush()
    addon:refresh_keys()
    addon:UpdatePerformanceOverlayText()
    local text = overlay and overlay.text:GetText() or ""
    T.check(text:find("UPDATE_BINDINGS", 1, true) ~= nil or text:find("refresh", 1, true) ~= nil,
        "the overlay names neither an event nor a refresh: %s", text)
    slash("perf reset")
    slash("perf")
    T.check(keyui_settings.performance_debug == false and not overlay:IsShown(), "perf does not toggle the overlay off")
    slash("perf")
    T.check(keyui_settings.performance_debug == true and overlay:IsShown(), "perf does not toggle the overlay on")
    addon:hide_all_frames()
    T.check(not overlay:IsShown(), "the overlay stays with KeyUI closed")
    slash("")
    T.check(overlay:IsShown(), "the overlay does not come back with KeyUI")
    mark = slash("perf off")
    T.check(keyui_settings.performance_debug == false and not overlay:IsShown()
        and T.printed(mark, "performance_debug disabled"), "perf off leaves the overlay")
end)

T.case("/keyui diag", function()
    local mark = slash("diag")
    T.check(T.printed(mark, "NoSuchHarnessButton"), "diag does not list the CLICK binding without a button")
    mark = slash("diag 0")
    T.check(T.printed(mark, "NoSuchHarnessButton"), "diag 0 lists nothing")
    mark = slash("diagreset")
    T.check(T.printed(mark, "diagnostics cleared"), "diagreset says nothing")
    mark = slash("diag")
    T.check(T.printed(mark, "No unresolved CLICK bindings"), "diag after diagreset still lists bindings")
end)

T.case("/keyui report", function()
    slash("report")
    T.check(H.last_popup == "KEYUI_REPORT", "report shows popup %s", tostring(H.last_popup))
    local text = StaticPopup1.EditBox:GetText() or ""
    T.check(text:find("KeyUI", 1, true) ~= nil and #text > 100, "the report is empty: %s", text)
end)

T.case("/keyui while hidden for a fight", function()
    keyui_settings.combat_mode = "hide"
    H.enter_combat()
    T.check(addon.suspension ~= nil and not addon.open, "combat mode hide does not suspend KeyUI")
    local mark = slash("")
    T.check(T.printed(mark, "Will reopen after combat"), "/keyui in combat does not answer")
    H.ldb.OnClick(nil, "LeftButton")
    T.check(addon.suspension and addon.suspension.held, "the minimap button does not call the return off")
    slash("")
    T.check(addon.suspension and not addon.suspension.held, "/keyui does not ask KeyUI back")
    H.leave_combat()
    T.check(addon.open, "KeyUI is not back after the fight")
end)
