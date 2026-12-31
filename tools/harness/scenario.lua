-- Runs one scenario file (tools/harness/scenarios/*.lua) against a fresh copy of KeyUI in
-- the stand-in client (wow.lua). run.lua plays one long session whose steps build on each
-- other; a scenario starts from a login of its own, so it can be read, changed and added
-- without knowing what 140 steps before it left behind.
--
--   lua5.1 tools/harness/scenario.lua <addon dir> <scenario file>
--
-- The scenario file is a chunk that receives T:
--   T.H, T.addon, T.S        the stand-in, the addon table, the game state (H.state)
--   T.settings()             saved variables of an install with all three devices on
--   T.login(settings)        saved variables in place, ADDON_LOADED, PLAYER_LOGIN
--   T.open()                 /keyui
--   T.case(name, fn)         runs fn; Lua errors and blocked actions count against name
--   T.problem(text)          reports a problem (prefixed with the running case)
--   T.check(ok, text, ...)   problem(text:format(...)) unless ok
--   T.key(device, raw)       the key button of a device by its raw key name
--   T.printed(mark, text)    whether text was printed after mark (= #T.H.printed)
-- Prints PROBLEM lines; exit status 1 when there are any.
-- KEYUI_FLAVOR selects the client, as for run.lua.

local addon_dir = assert(arg[1], "usage: scenario.lua <addon dir> <scenario file>")
local scenario_path = assert(arg[2], "usage: scenario.lua <addon dir> <scenario file>")
local harness_dir = arg[0]:match("^(.*)/[^/]+$") or "."

local H = dofile(harness_dir .. "/wow.lua")
local cover_flush = os.getenv("KEYUI_COVER")
    and dofile(harness_dir .. "/cover.lua")(addon_dir, os.getenv("KEYUI_COVER"))

local addon = {}
local toc = assert(io.open(addon_dir .. "/KeyUI.toc"))
for line in toc:lines() do
    line = line:gsub("\r", ""):gsub("%s+$", "")
    if line ~= "" and not line:match("^#") and not line:match("%.xml$") then
        local chunk = assert(loadfile(addon_dir .. "/" .. line:gsub("\\", "/")))
        H.protected_call(chunk, "KeyUI", addon)
    end
end
toc:close()

local scenario_name = scenario_path:match("([^/]+)%.lua$") or scenario_path
local problems, current_case = 0, nil
local T = { H = H, addon = addon, S = H.state, addon_dir = addon_dir }

function T.problem(text)
    problems = problems + 1
    io.write(("PROBLEM %s%s: %s\n"):format(scenario_name, current_case and (" / " .. current_case) or "", text))
end

function T.check(ok, text, ...)
    if not ok then
        T.problem(select("#", ...) > 0 and text:format(...) or text)
    end
    return ok
end

local function collect_errors()
    for i = 1, #H.errors do T.problem("Lua error: " .. H.errors[i]) end
    for i = 1, #H.blocked do T.problem("ADDON_ACTION_BLOCKED " .. H.blocked[i]) end
    wipe(H.errors)
    wipe(H.blocked)
end

function T.case(name, fn)
    current_case = name
    H.protected_call(fn)
    H.flush()
    collect_errors()
    current_case = nil
end

local function first_name(layouts, preferred)
    if layouts[preferred] then return preferred end
    local names = {}
    for name in pairs(layouts) do names[#names + 1] = name end
    table.sort(names)
    return names[1]
end

function T.settings()
    local keyboard = first_name(addon.default_keyboard_layouts, "QWERTZ_100%")
    local mouse = first_name(addon.default_mouse_layouts, "Layout_4x3")
    local controller = first_name(addon.default_controller_layouts, "xbox")
    return {
        show_keyboard = true, show_mouse = true, show_controller = true,
        tutorial_completed = true,
        layout_current_keyboard = { [keyboard] = addon.default_keyboard_layouts[keyboard] },
        layout_current_mouse = { [mouse] = addon.default_mouse_layouts[mouse] },
        layout_current_controller = { [controller] = addon.default_controller_layouts[controller] },
    }
end

-- SavedVariables arrive after the files ran and before ADDON_LOADED. nil: a first start.
function T.login(settings)
    keyui_settings = settings
    H.addon_loaded()
    H.fire("PLAYER_LOGIN")
    H.fire("UPDATE_BINDINGS")
    H.flush()
    collect_errors()
end

function T.open()
    SlashCmdList["KeyUI"]("")
    H.flush()
end

function T.key(device, raw)
    for _, button in ipairs(addon["keys_" .. device] or {}) do
        if button.raw_key == raw and button:IsShown() then return button end
    end
    return nil
end

function T.printed(mark, text)
    for i = mark + 1, #H.printed do
        if H.printed[i]:find(text, 1, true) then return true end
    end
    return false
end

-- A small world every scenario starts in; a scenario changes T.S as it needs.
local S = H.state
S.spells = {
    Fireball = { id = 133, texture = 135812 },
    Frostbolt = { id = 116, texture = 135846 },
}
S.macros = { Heal = 135907 }
S.actions = {
    [1] = { kind = "spell", id = 133, texture = 135812 },
    [2] = { kind = "spell", id = 116, texture = 135846 },
}
S.bindings = {
    ["1"] = "ACTIONBUTTON1", ["2"] = "ACTIONBUTTON2", ["Q"] = "Spell Fireball", ["E"] = "Macro Heal",
    ["W"] = "MOVEFORWARD", ["BUTTON3"] = "ACTIONBUTTON2", ["PADDUP"] = "ACTIONBUTTON1",
}
S.binding_list = { { "MOVEFORWARD", "BINDING_HEADER_MOVEMENT" } }

local chunk = assert(loadfile(scenario_path))
H.protected_call(chunk, T)
collect_errors()

if cover_flush then cover_flush() end
io.stderr:write(("scenario %s: %s, %d problem(s)\n"):format(scenario_name, H.flavor, problems))
os.exit(problems > 0 and 1 or 0)
