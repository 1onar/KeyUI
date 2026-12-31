local _, addon = ...

-- The performance overlay, /keyui report and the slash commands.

local internal = addon.internal
local HasAction = internal.HasAction
local frame_shown = internal.frame_shown
local open_events_registered = internal.open_events_registered

function addon:IsPerformanceDebugEnabled()
    return type(keyui_settings) == "table" and keyui_settings.performance_debug == true
end

function addon:ResetPerformanceStats()
    self.perf_stats = {
        refresh_layouts_calls = 0,
        refresh_layouts_total_ms = 0,
        refresh_keys_calls = 0,
        refresh_keys_total_ms = 0,
        events = {},
        pool_created = {
            keyboard = 0,
            mouse = 0,
            controller = 0,
        },
        pool_peak = {
            keyboard = 0,
            mouse = 0,
            controller = 0,
        },
        pool_last_active = {
            keyboard = 0,
            mouse = 0,
            controller = 0,
        },
    }
end

function addon:RecordPerformanceSample(sample_key, elapsed_ms)
    if not self:IsPerformanceDebugEnabled() then
        return
    end
    if type(elapsed_ms) ~= "number" or elapsed_ms < 0 then
        return
    end

    local stats = self.perf_stats
    if not stats then
        self:ResetPerformanceStats()
        stats = self.perf_stats
    end

    if sample_key == "refresh_layouts" then
        stats.refresh_layouts_calls = stats.refresh_layouts_calls + 1
        stats.refresh_layouts_total_ms = stats.refresh_layouts_total_ms + elapsed_ms
    elseif sample_key == "refresh_keys" then
        stats.refresh_keys_calls = stats.refresh_keys_calls + 1
        stats.refresh_keys_total_ms = stats.refresh_keys_total_ms + elapsed_ms
    end
end

function addon:RecordPerformanceEvent(event_name)
    if not self:IsPerformanceDebugEnabled() then
        return
    end
    if type(event_name) ~= "string" then
        return
    end

    local stats = self.perf_stats
    if not stats then
        self:ResetPerformanceStats()
        stats = self.perf_stats
    end

    stats.events[event_name] = (stats.events[event_name] or 0) + 1
end

function addon:UpdatePerformanceOverlayText()
    local frame = self.performance_overlay
    if not frame or not frame.text then
        return
    end

    local stats = self.perf_stats or {}
    local layout_calls = stats.refresh_layouts_calls or 0
    local key_calls = stats.refresh_keys_calls or 0
    local layout_avg = layout_calls > 0 and ((stats.refresh_layouts_total_ms or 0) / layout_calls) or 0
    local key_avg = key_calls > 0 and ((stats.refresh_keys_total_ms or 0) / key_calls) or 0

    local top_event_name = "-"
    local top_event_count = 0
    for event_name, count in pairs(stats.events or {}) do
        if count > top_event_count then
            top_event_name = event_name
            top_event_count = count
        end
    end

    local pools = self.key_button_pools or {}
    local keyboard_pool_size = type(pools.keyboard) == "table" and #pools.keyboard or 0
    local mouse_pool_size = type(pools.mouse) == "table" and #pools.mouse or 0
    local controller_pool_size = type(pools.controller) == "table" and #pools.controller or 0

    local pool_created = stats.pool_created or {}
    local pool_peak = stats.pool_peak or {}
    local pool_last_active = stats.pool_last_active or {}

    frame.text:SetText((
        "KeyUI Performance\n" ..
        "refresh_layouts: %d (avg %.2f ms)\n" ..
        "refresh_keys: %d (avg %.2f ms)\n" ..
        "top event: %s (%d)\n" ..
        "pool size k/m/c: %d/%d/%d\n" ..
        "pool created k/m/c: %d/%d/%d\n" ..
        "pool active k/m/c: %d/%d/%d\n" ..
        "pool peak k/m/c: %d/%d/%d"
    ):format(
        layout_calls, layout_avg, key_calls, key_avg, top_event_name, top_event_count,
        keyboard_pool_size, mouse_pool_size, controller_pool_size,
        pool_created.keyboard or 0, pool_created.mouse or 0, pool_created.controller or 0,
        pool_last_active.keyboard or 0, pool_last_active.mouse or 0, pool_last_active.controller or 0,
        pool_peak.keyboard or 0, pool_peak.mouse or 0, pool_peak.controller or 0
    ))
end

function addon:EnsurePerformanceOverlay()
    if self.performance_overlay then
        return self.performance_overlay
    end

    local existing_frame = _G["KeyUIPerformanceOverlay"]
    if existing_frame then
        self.performance_overlay = existing_frame
        return existing_frame
    end

    local frame = CreateFrame("Frame", "KeyUIPerformanceOverlay", UIParent, "BackdropTemplate")
    frame:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -16)
    frame:SetSize(340, 145)
    frame:SetFrameStrata("TOOLTIP")
    frame:SetBackdrop({
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface/Tooltips/UI-Tooltip-Border",
        edgeSize = 12,
        insets = { left = 2, right = 2, top = 2, bottom = 2 },
    })
    frame:SetBackdropColor(0, 0, 0, 0.75)

    local text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -8)
    text:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 8)
    text:SetJustifyH("LEFT")
    text:SetJustifyV("TOP")

    frame.text = text
    frame:Hide()
    self.performance_overlay = frame

    return frame
end

function addon:UpdatePerformanceOverlayVisibility()
    local enabled = self:IsPerformanceDebugEnabled() and self.open

    if enabled then
        local frame = self:EnsurePerformanceOverlay()
        frame:Show()
        if not self.performance_overlay_ticker and C_Timer and C_Timer.NewTicker then
            self.performance_overlay_ticker = C_Timer.NewTicker(1, function()
                addon:UpdatePerformanceOverlayText()
            end)
        end
        self:UpdatePerformanceOverlayText()
    else
        if self.performance_overlay then
            self.performance_overlay:Hide()
        end
        if self.performance_overlay_ticker then
            self.performance_overlay_ticker:Cancel()
            self.performance_overlay_ticker = nil
        end
    end
end

-- /keyui report ----------------------------------------------------------------
-- One copyable line describing what KeyUI sees right now, so that a tester's "the keys
-- are empty or wrong" comes with the facts: client, state, and per bound key its
-- binding, slot, whether the slot holds an action, whether the icon shows and which
-- slot a plain left-click uses. Single line on purpose: the popup's edit box is
-- single-line.

local MAX_REPORT_LENGTH = 20000

-- The slot a plain left-click would use, read the way the secure template reads it.
local function report_click_slot(button)
    if not SecureButton_GetModifiedAttribute then
        return "?"
    end
    if SecureButton_GetModifiedAttribute(button, "type", "LeftButton") ~= "action" then
        return "-"
    end
    return tostring(SecureButton_GetModifiedAttribute(button, "action", "LeftButton") or 1)
end

-- Who takes key input: "capture" counts the keys that do (each swallows keypresses), and
-- "keypress" tells whether the keypress-highlight frame listens (it passes them on).
local function report_key_input()
    local capture = 0
    for _, keys in ipairs({ addon.keys_keyboard, addon.keys_mouse, addon.keys_controller }) do
        for i = 1, #(keys or {}) do
            local button = keys[i]
            if button.IsKeyboardEnabled and button:IsKeyboardEnabled() then
                capture = capture + 1
            end
        end
    end
    local frame = addon.keypress_frame
    local keypress = frame and frame:IsShown() and frame:IsKeyboardEnabled() and "on" or "off"
    return ("capture=%d keypress=%s"):format(capture, keypress)
end

-- "mouseover" is the client's Mouseover Cast option; "routed" counts the keys bound to a
-- spell that KeyUI sends through its button so they follow it (MouseoverCast.lua).
local function report_mouseover_cast()
    local routed = 0
    for _ in pairs(addon.GetMouseoverCastOverrides and addon:GetMouseoverCastOverrides() or {}) do
        routed = routed + 1
    end
    local enabled = C_CVar.GetCVarBool("enableMouseoverCast") and "on" or "off"
    return ("mouseover=%s routed=%d%s"):format(enabled, routed,
        addon.mouseover_cast_pending and " pending" or "")
end

local function report_device(tag, keys, visible, current_layouts)
    local layout_name = type(current_layouts) == "table" and next(current_layouts) or nil
    local entries, unbound = {}, 0
    for i = 1, #keys do
        local button = keys[i]
        local binding = button.binding or ""
        local icon_shown = button.icon and button.icon:IsShown() and button.icon:GetTexture() ~= nil
        if binding == "" and not icon_shown then
            unbound = unbound + 1
        else
            local slot = button.active_slot or button.slot
            entries[#entries + 1] = ("%s=%s s%s H%s I%s C%s"):format(
                button.raw_key or "?", binding ~= "" and binding or "(clique/other)",
                tostring(slot or "-"),
                slot and (HasAction(slot) and "+" or "-") or ".",
                icon_shown and "+" or "-",
                report_click_slot(button))
        end
    end
    return ("%s[%s %s keys=%d unbound=%d]: %s"):format(tag, tostring(layout_name or "-"),
        visible and "shown" or "hidden", #keys, unbound, table.concat(entries, "; "))
end

function addon:BuildDiagnosticReport()
    local version = C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata("KeyUI", "Version") or "?"
    local game_version, game_build = GetBuildInfo()

    local integrations = {}
    for name, loaded in pairs(addon.loaded_integrations or {}) do
        if loaded then integrations[#integrations + 1] = name end
    end
    table.sort(integrations)

    local open_event_count = 0
    for _ in pairs(open_events_registered) do
        open_event_count = open_event_count + 1
    end

    local parts = {
        ("KeyUI %s on %s %s.%s"):format(tostring(version), addon.VERSION.string,
            tostring(game_version), tostring(game_build)),
        ("open=%s events=%d lockdown=%s mods=%s page=%s bonus=%s detect=%s per_layer=%s"):format(
            tostring(addon.open), open_event_count, tostring(InCombatLockdown()),
            addon.current_modifier_string ~= "" and addon.current_modifier_string or "-",
            tostring(addon.current_actionbar_page), tostring(addon.bonusbar_offset),
            tostring(keyui_settings.listen_to_modifier), tostring(addon:UsesPerLayerSecureAttributes())),
        report_key_input(),
        report_mouseover_cast(),
        "addons=" .. (#integrations > 0 and table.concat(integrations, ",") or "-"),
        report_device("kb", addon.keys_keyboard, addon.is_keyboard_visible == true,
            keyui_settings.layout_current_keyboard),
        report_device("mouse", addon.keys_mouse, addon.is_mouse_visible == true,
            keyui_settings.layout_current_mouse),
        report_device("pad", addon.keys_controller, addon.is_controller_visible == true,
            keyui_settings.layout_current_controller),
    }

    -- Only while suspended, so the report of an open or closed KeyUI reads as before.
    local suspension = addon.suspension
    if suspension then
        table.insert(parts, 3, ("suspended=%s held=%s edit=%s"):format(
            suspension.in_combat and "combat" or "-", tostring(suspension.held == true),
            tostring(addon:GetEditedDevice())))
    end

    local report = table.concat(parts, " | ")
    if #report > MAX_REPORT_LENGTH then
        report = report:sub(1, MAX_REPORT_LENGTH) .. " ...(cut)"
    end
    return report
end

StaticPopupDialogs["KEYUI_REPORT"] = {
    text = "KeyUI report: press Ctrl+A, then Ctrl+C, and send the text.",
    button1 = CLOSE,
    hasEditBox = true,
    -- Popups are pooled and keep the last dialog's letter limit (Blizzard's own use 24
    -- or 32), which would cut the report. 0 means no limit.
    maxLetters = 0,
    editBoxWidth = 350,
    preferredIndex = 3,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    OnShow = function(self)
        local editBox = self.editBox or self.EditBox or (self.GetEditBox and self:GetEditBox())
        if not editBox then
            return
        end
        if editBox.SetMaxLetters then
            editBox:SetMaxLetters(0)
        end
        editBox:SetText(addon:BuildDiagnosticReport())
        editBox:SetFocus()
        editBox:HighlightText()
    end,
    EditBoxOnEscapePressed = function(self)
        self:GetParent():Hide()
    end,
    EditBoxOnEnterPressed = function(self)
        self:ClearFocus()
    end,
}

-- /keyui controls: opens (or closes) the Controls window on the first shown device,
-- opening KeyUI first when it is closed.
function addon:ToggleControlsFromCommand()
    if not addon.open then
        -- Opening needs no combat lockdown; see the minimap button.
        if InCombatLockdown() then
            print("KeyUI: Cannot open while in combat.")
            return
        end
        -- Hidden and due back: load() brings KeyUI back as it was, the Controls window
        -- included if it was open. Toggling it on top of that would close it again, or
        -- discard a layout edit that is waiting for its answer.
        local resumed = addon.suspension ~= nil
        addon:load()
        if resumed then
            return
        end
    end

    -- By the frame on screen, not by the show_* setting: a device closed with its Close
    -- tab has no tab in the Controls window (update_tab_visibility).
    local devices = {
        { addon.keyboard_frame, "keyboard" },
        { addon.mouse_image, "mouse" },
        { addon.controller_frame, "controller" },
    }
    for _, device in ipairs(devices) do
        if frame_shown(device[1]) then
            addon:ToggleControlsFrame(device[1], device[2])
            return
        end
    end
    -- No device is shown: load() opened the device selection instead.
end

-- SlashCmdList["KeyUI"] - Registers a command to load the addon.
SLASH_KeyUI1 = "/kui"
SLASH_KeyUI2 = "/keyui"
local function print_keyui_command_help()
    print("KeyUI: /keyui")
    print("KeyUI: /keyui open")
    print("KeyUI: /keyui help")
    print("KeyUI: /keyui options")
    print("KeyUI: /keyui controls")
    print("KeyUI: /keyui perf [on|off|reset]")
    print("KeyUI: /keyui diag [limit]")
    print("KeyUI: /keyui diagreset")
    print("KeyUI: /keyui report")
end

-- /keyui, /keyui open, /keyui toggle. Hidden for a fight, KeyUI cannot be shown now; the
-- command asks for it back afterwards, also when the minimap button had called that off.
local function open_from_command()
    if addon.suspension and InCombatLockdown() then
        if addon.suspension.held then
            addon:SetSuspensionHeld(false)
        else
            print("KeyUI: Will reopen after combat.")
        end
        return
    end
    addon:load()
end

SlashCmdList["KeyUI"] = function(msg)
    local trimmed = type(msg) == "string" and msg:match("^%s*(.-)%s*$") or ""
    if trimmed == "" then
        open_from_command()
        return
    end

    local command, argument = trimmed:match("^(%S+)%s*(.-)%s*$")
    command = command and command:lower() or ""
    argument = argument or ""

    if command == "help" then
        print_keyui_command_help()
        return
    end

    if command == "open" or command == "toggle" then
        open_from_command()
        return
    end

    -- With the frame buttons hidden (frame_buttons = "hidden") these are the way to the
    -- Options panel and the Controls window.
    if command == "options" then
        addon:OpenSettings()
        return
    end

    if command == "controls" then
        addon:ToggleControlsFromCommand()
        return
    end

    if command == "perf" then
        local mode = argument:lower()
        if mode == "on" then
            keyui_settings.performance_debug = true
            addon:ResetPerformanceStats()
            addon:UpdatePerformanceOverlayVisibility()
            print("KeyUI: performance_debug enabled.")
        elseif mode == "off" then
            keyui_settings.performance_debug = false
            addon:UpdatePerformanceOverlayVisibility()
            print("KeyUI: performance_debug disabled.")
        elseif mode == "reset" then
            addon:ResetPerformanceStats()
            addon:UpdatePerformanceOverlayText()
            print("KeyUI: performance stats reset.")
        else
            keyui_settings.performance_debug = not keyui_settings.performance_debug
            addon:UpdatePerformanceOverlayVisibility()
            print(("KeyUI: performance_debug %s."):format(keyui_settings.performance_debug and "enabled" or "disabled"))
        end
        return
    end

    if command == "diag" then
        addon:PrintUnresolvedClickBindings(tonumber(argument) or 15)
        return
    end

    if command == "report" then
        StaticPopup_Show("KEYUI_REPORT")
        return
    end

    if command == "diagreset" then
        addon.unresolved_click_bindings = {}
        print("KeyUI: unresolved CLICK binding diagnostics cleared.")
        return
    end

    print(("KeyUI: Unknown command '%s'."):format(command))
    print_keyui_command_help()
end
