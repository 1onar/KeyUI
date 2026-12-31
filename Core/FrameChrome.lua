local _, addon = ...

-- The device frames around the keys: click-through, backgrounds, ESC, the buttons on top
-- and their fade, the arrow menu, key style, key opacity and the combat mode.

local internal = addon.internal
local is_in_combat_lockdown = internal.is_in_combat_lockdown

-- Apply click-through state to visualization frames and their child key buttons
function addon:ApplyClickThrough()
    if is_in_combat_lockdown() then
        addon:MarkDeferredUiUpdate("apply_click_through")
        return
    end

    local clickThrough = keyui_settings.click_through and keyui_settings.position_locked
    local enableMouse = not clickThrough

    -- Apply to keyboard frame and its key buttons
    if addon.keyboard_frame then
        addon.keyboard_frame:EnableMouse(enableMouse)
    end
    for _, button in ipairs(addon.keys_keyboard) do
        button:EnableMouse(enableMouse)
    end

    -- Apply to mouse image (main container) and its key buttons
    if addon.mouse_image then
        addon.mouse_image:EnableMouse(enableMouse)
    end
    for _, button in ipairs(addon.keys_mouse) do
        button:EnableMouse(enableMouse)
    end

    -- Apply to controller frame and its key buttons
    if addon.controller_frame then
        addon.controller_frame:EnableMouse(enableMouse)
    end
    for _, button in ipairs(addon.keys_controller) do
        button:EnableMouse(enableMouse)
    end

    -- Note: controls_frame is NOT affected - users must be able to interact with it
end

-- How far a keyboard key's gap fill reaches past each edge. Keys in the built-in layouts
-- sit 2 px apart, so 3 px closes every straight gap and leaves a thin dark rim outside.
addon.GAP_FILL_PADDING = 3

-- Show a keyboard key's gap fill while the key is shown, "Fill Gaps" is on and the frame
-- background is off (with the background on there is nothing to fill).
function addon:UpdateGapFill(button)
    if not button or not button.gap_fill then return end
    button.gap_fill:SetShown(button:IsShown()
        and keyui_settings.fill_keyboard_gaps == true
        and not keyui_settings.show_keyboard_background)
end

-- Apply frame background/graphic settings to each visualization frame
function addon:ApplyFrameBackgrounds()
    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 2, right = 2, top = 2, bottom = 2 }
    }

    if addon.keyboard_frame then
        if keyui_settings.show_keyboard_background then
            addon.keyboard_frame:SetBackdrop(backdropInfo)
            addon.keyboard_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)
        else
            addon.keyboard_frame:SetBackdrop(nil)
        end
    end
    for _, button in ipairs(addon.keys_keyboard) do
        addon:UpdateGapFill(button)
    end

    if addon.mouse_image and addon.mouse_image.Texture then
        if keyui_settings.show_mouse_graphic then
            addon.mouse_image.Texture:Show()
        else
            addon.mouse_image.Texture:Hide()
        end
    end

    if addon.controller_frame then
        if keyui_settings.show_controller_background then
            addon.controller_frame:SetBackdrop(backdropInfo)
            addon.controller_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)
        else
            addon.controller_frame:SetBackdrop(nil)
        end
    end
end

-- Apply ESC close behavior to all named frames
function addon:ApplyEscClose()
    local function set_esc_close_enabled(frame, enabled)
        if not frame then return end
        local frame_name = frame:GetName()
        if not frame_name then return end

        for i = #UISpecialFrames, 1, -1 do
            if UISpecialFrames[i] == frame_name then
                table.remove(UISpecialFrames, i)
            end
        end

        if enabled then
            tinsert(UISpecialFrames, frame_name)
        end
    end

    -- Blizzard's ESC handler (CloseSpecialWindows) calls Hide() on every frame listed in
    -- UISpecialFrames. KeyUI's frames parent SecureActionButtonTemplate buttons, so that
    -- Hide() is blocked during combat and surfaces as ADDON_ACTION_BLOCKED. Withdraw them
    -- for the duration of the fight and let PLAYER_REGEN_ENABLED put them back; frames are
    -- only ever created out of combat, so nothing re-registers behind this.
    --
    -- addon.in_combat, not only InCombatLockdown(): this runs from PLAYER_REGEN_DISABLED,
    -- and lockdown only begins once that event has been handled (Clique and Bartender4
    -- still write secure attributes in their handlers for it). Asking InCombatLockdown()
    -- there got false, so the frames stayed listed for the whole fight.
    local enabled = keyui_settings.close_on_esc and not (addon.in_combat or is_in_combat_lockdown())
    set_esc_close_enabled(addon.keyboard_frame, enabled)
    set_esc_close_enabled(addon.controls_frame, enabled)
    set_esc_close_enabled(addon.mouse_image, enabled)
    set_esc_close_enabled(addon.mouse_frame, enabled)
    set_esc_close_enabled(addon.controller_frame, enabled)
    -- The controller artwork registers itself at creation; without this the ESC toggle
    -- left it listed, and ESC hid the controller picture with ESC-close turned off.
    set_esc_close_enabled(addon.controller_image, enabled)
end

-- The buttons on top of a device frame, by field name. Frames lack the ones they don't have.
local FRAME_BUTTON_NAMES = {
    "close_button", "controls_button", "options_button",
    "menu_button",
}

local function get_frame_buttons_mode()
    local mode = keyui_settings.frame_buttons
    if addon.FRAME_BUTTON_MODES[mode] then
        return mode
    end
    return "transparent"
end

local function set_frame_buttons_shown(frame, shown)
    for _, name in ipairs(FRAME_BUTTON_NAMES) do
        local btn = frame[name]
        if btn then
            btn:SetShown(shown)
        end
    end
end

-- Applies keyui_settings.frame_buttons to every device frame built so far:
-- "transparent" shows the buttons (faded while the pointer is away), "mouseover" hides
-- them until the pointer is over the frame, "hidden" never shows them. The buttons are
-- plain (not secure), so this is allowed in combat.
function addon:ApplyFrameButtonsMode()
    local show = get_frame_buttons_mode() == "transparent"
    for _, frame in ipairs({ addon.keyboard_frame, addon.mouse_image, addon.controller_frame }) do
        if frame then
            set_frame_buttons_shown(frame, show)
            if frame._fade_out then
                frame._fade_out()
            end
        end
    end
end

-- Setup frame-level button fade: all tab buttons nearly disappear when mouse is not over the frame.
-- In "mouseover" mode they are hidden instead, and in "hidden" mode they never show.
function addon:SetupButtonFade(frame)
    local FADE_ALPHA = 0.15
    local button_names = FRAME_BUTTON_NAMES

    frame._buttons_faded = true

    local function is_any_hovered()
        if frame:IsMouseOver() then return true end
        -- The arrow menu opens above the frame; keep its button while the menu is open.
        if frame._open_menu and frame._open_menu:IsShown() then return true end
        for _, name in ipairs(button_names) do
            local btn = frame[name]
            if btn and btn:IsVisible() and btn:IsMouseOver() then return true end
        end
        return false
    end

    local function get_resting_alpha(name)
        if name == "menu_button" then return 1 end
        if name == "close_button" and frame == addon.mouse_image then return 1 end
        if name == "controls_button" and addon.controls_frame and addon.controls_frame:IsVisible() then return 1 end
        return 0.5
    end

    local function fade_in()
        frame._buttons_faded = false
        if get_frame_buttons_mode() == "mouseover" then
            set_frame_buttons_shown(frame, true)
        end
        for _, name in ipairs(button_names) do
            local btn = frame[name]
            if btn then
                if btn:IsMouseOver() then
                    btn:SetAlpha(1)
                else
                    btn:SetAlpha(get_resting_alpha(name))
                end
            end
        end
    end

    local function fade_out()
        frame._buttons_faded = true
        for _, name in ipairs(button_names) do
            local btn = frame[name]
            if btn then
                btn:SetAlpha(FADE_ALPHA)
            end
        end
        if get_frame_buttons_mode() ~= "transparent" then
            set_frame_buttons_shown(frame, false)
        end
    end
    frame._fade_out = fade_out

    local function schedule_fade()
        C_Timer.After(0.1, function()
            if not is_any_hovered() then
                fade_out()
            end
        end)
    end

    -- Set initial faded state and reset on every show
    set_frame_buttons_shown(frame, get_frame_buttons_mode() == "transparent")
    fade_out()

    if frame:GetScript("OnShow") then
        frame:HookScript("OnShow", function()
            fade_out()
        end)
    else
        frame:SetScript("OnShow", function()
            fade_out()
        end)
    end

    -- Hook button OnEnter/OnLeave for immediate fade_in when hovering a tab button
    for _, name in ipairs(button_names) do
        local btn = frame[name]
        if btn then
            local function on_enter(self)
                if frame._buttons_faded then
                    fade_in()
                else
                    self:SetAlpha(1)
                end
            end
            local function on_leave(self)
                if not frame._buttons_faded then
                    self:SetAlpha(get_resting_alpha(name))
                end
                schedule_fade()
            end
            if btn:GetScript("OnEnter") then
                btn:HookScript("OnEnter", on_enter)
            else
                btn:SetScript("OnEnter", on_enter)
            end
            if btn:GetScript("OnLeave") then
                btn:HookScript("OnLeave", on_leave)
            else
                btn:SetScript("OnLeave", on_leave)
            end
        end
    end

    -- Use OnUpdate polling to detect frame hover (OnEnter/OnLeave on the frame
    -- is unreliable because child key buttons intercept mouse events)
    local elapsed_acc = 0
    local function on_update(self, elapsed)
        elapsed_acc = elapsed_acc + elapsed
        if elapsed_acc < 0.1 then return end
        elapsed_acc = 0

        local hovered = is_any_hovered()
        if hovered and frame._buttons_faded then
            fade_in()
        elseif not hovered and not frame._buttons_faded then
            fade_out()
        end
    end

    if frame:GetScript("OnUpdate") then
        frame:HookScript("OnUpdate", on_update)
    else
        frame:SetScript("OnUpdate", on_update)
    end
end

-- The frame_buttons modes in menu order: value, label, description.
addon.FRAME_BUTTON_MODE_OPTIONS = {
    { "transparent", "Transparent", "Faded while the pointer is away from the frame" },
    { "mouseover", "Mouseover only", "Hidden until the pointer is over the frame" },
    { "hidden", "Hidden", "Never shown; use /keyui, /keyui options and /keyui controls" },
}

-- Sets how the buttons on top of the device frames show (see addon.FRAME_BUTTON_MODES).
function addon:SetFrameButtonsMode(mode)
    if not addon.FRAME_BUTTON_MODES[mode] then return end
    local previous = keyui_settings.frame_buttons
    keyui_settings.frame_buttons = mode
    addon:ApplyFrameButtonsMode()
    if mode == "hidden" and previous ~= "hidden" then
        print("KeyUI: Frame buttons hidden. /keyui options shows them again, /keyui controls opens the Controls window.")
    end
end

-- The key styles in menu order: value, label, description (issue #77).
addon.KEY_STYLE_OPTIONS = {
    { "keycap", "Keycap", "Keys drawn as keycaps, with a raised edge below the icon" },
    { "flat", "Flat", "Flat keys; the icon fills the key" },
}

-- Sets the look of the keyboard keys (see addon.KEY_STYLES).
function addon:SetKeyStyle(style)
    if not addon.KEY_STYLES[style] then return end
    keyui_settings.key_style = style
    addon:ApplyKeyStyleToAll()
end

-- Restyles the keyboard keys built so far and redraws them, as the icon size follows the
-- style. The style swaps the backdrop of the secure keys, so during a fight this waits
-- for FlushDeferredUiUpdates.
function addon:ApplyKeyStyleToAll()
    if is_in_combat_lockdown() then
        addon:MarkDeferredUiUpdate("key_style")
        return
    end
    for _, button in ipairs(addon.keys_keyboard or {}) do
        addon:ApplyKeyStyle(button)
    end
    if addon.open then
        addon:refresh_keys()
    end
end

-- Sets the opacity of the keys on all three devices (0.2 to 1). SetAlpha is not a
-- protected call, so this applies at once, also in combat.
function addon:SetKeyOpacity(value)
    value = tonumber(value)
    if not value or value ~= value then return end
    keyui_settings.key_opacity = math.min(1, math.max(0.2, value))
    addon:ApplyKeyOpacity()
end

function addon:ApplyKeyOpacity()
    local alpha = keyui_settings.key_opacity or 1
    for _, keys in ipairs({ addon.keys_keyboard, addon.keys_mouse, addon.keys_controller }) do
        for _, button in ipairs(keys or {}) do
            button:SetAlpha(alpha)
        end
    end
end

-- The combat modes as { value, label, description }, in menu order. The Combat submenu of
-- the arrow menus and the Options dropdown are both built from this list.
addon.COMBAT_MODE_OPTIONS = {
    { "close", "Close", "KeyUI closes when combat starts" },
    { "hide", "Hide, then reopen", "KeyUI hides when combat starts and comes back as it was after the fight" },
    { "stay", "Stay open", "KeyUI stays open during combat" },
}

function addon:GetCombatMode()
    local mode = keyui_settings.combat_mode
    return addon.COMBAT_MODES[mode] and mode or "close"
end

-- The one place the combat mode is changed from: the Combat submenu and Options.
function addon:SetCombatMode(mode)
    if not addon.COMBAT_MODES[mode] then
        return
    end
    keyui_settings.combat_mode = mode
    -- Switched to Close while hidden for a fight (or not back yet after it): no return.
    -- Switched away from Close again: that hold is off, one from the minimap button
    -- stays. Nothing can be shown before the fight ends, so Stay open waits until then.
    local suspension = addon.suspension
    if suspension and mode == "close" then
        addon:SetSuspensionHeld(true, true)
    elseif suspension and suspension.held_by_mode then
        addon:SetSuspensionHeld(false)
    end
end

-- Builds the entries of a device frame's arrow-up menu: Background (plus Fill Gaps on the
-- keyboard), ESC, Combat, Lock, Ghost, the Key Style submenu (keyboard only) and the
-- Buttons submenu.
-- bg_setting: the keyui_settings key of this frame's background toggle.
-- bg_description: the Background tooltip line.
function addon:BuildFrameMenu(rootDescription, bg_setting, bg_description)
    local function add_tooltip(description, title, line)
        description:SetTooltip(function(tooltip)
            GameTooltip_SetTitle(tooltip, title)
            GameTooltip_AddNormalLine(tooltip, line)
        end)
    end

    add_tooltip(rootDescription:CreateCheckbox("Background",
        function() return keyui_settings[bg_setting] end,
        function()
            keyui_settings[bg_setting] = not keyui_settings[bg_setting]
            addon:ApplyFrameBackgrounds()
        end), "Background", bg_description)

    if bg_setting == "show_keyboard_background" then
        add_tooltip(rootDescription:CreateCheckbox("Fill Gaps",
            function() return keyui_settings.fill_keyboard_gaps end,
            function()
                keyui_settings.fill_keyboard_gaps = not keyui_settings.fill_keyboard_gaps
                addon:ApplyFrameBackgrounds()
            end), "Fill Gaps", "Without the background, fill the gaps between neighbouring keys")
    end

    add_tooltip(rootDescription:CreateCheckbox("ESC",
        function() return keyui_settings.close_on_esc end,
        function()
            keyui_settings.close_on_esc = not keyui_settings.close_on_esc
            addon:ApplyEscClose()
        end), "ESC", "Close windows with the ESC key")

    local combat = rootDescription:CreateButton("Combat")
    add_tooltip(combat, "Combat", "What KeyUI does when combat starts while it is open")
    for _, option in ipairs(addon.COMBAT_MODE_OPTIONS) do
        local value, label, description = option[1], option[2], option[3]
        add_tooltip(combat:CreateRadio(label,
            function() return addon:GetCombatMode() == value end,
            function() addon:SetCombatMode(value) end,
            value), label, description)
    end

    add_tooltip(rootDescription:CreateCheckbox("Lock",
        function() return keyui_settings.position_locked end,
        function()
            keyui_settings.position_locked = not keyui_settings.position_locked
            -- Disable ghost mode when unlocking
            if not keyui_settings.position_locked then
                keyui_settings.click_through = false
                addon:ApplyClickThrough()
            end
        end), "Lock", "Lock frame positions to prevent accidental movement")

    add_tooltip(rootDescription:CreateCheckbox("Ghost",
        function() return keyui_settings.click_through end,
        function()
            if not keyui_settings.position_locked then return end
            keyui_settings.click_through = not keyui_settings.click_through
            addon:ApplyClickThrough()
        end), "Ghost", "Make visualization frames click-through (requires Lock)")

    if bg_setting == "show_keyboard_background" then
        local styles = rootDescription:CreateButton("Key Style")
        add_tooltip(styles, "Key Style", "How the keyboard keys are drawn")
        for _, option in ipairs(addon.KEY_STYLE_OPTIONS) do
            local value, label, description = option[1], option[2], option[3]
            add_tooltip(styles:CreateRadio(label,
                function() return addon:GetKeyStyle() == value end,
                function() addon:SetKeyStyle(value) end,
                value), label, description)
        end
    end

    local buttons = rootDescription:CreateButton("Buttons")
    add_tooltip(buttons, "Buttons", "How the buttons on top of the KeyUI windows show")
    for _, option in ipairs(addon.FRAME_BUTTON_MODE_OPTIONS) do
        local value, label, description = option[1], option[2], option[3]
        add_tooltip(buttons:CreateRadio(label,
            function() return keyui_settings.frame_buttons == value end,
            function() addon:SetFrameButtonsMode(value) end,
            value), label, description)
    end
end

-- Opens a device frame's menu above `button` (CreateContextMenu anchors it to the cursor).
-- The open menu is remembered on the frame: in "mouseover" mode the frame's buttons stay
-- while it is open, though the pointer has left the frame for the menu.
function addon:OpenFrameMenu(button, frame, generator)
    local menu = MenuUtil.CreateContextMenu(button, generator)
    if menu then
        menu:ClearAllPoints()
        menu:SetPoint("BOTTOMRIGHT", button, "TOPRIGHT", 0, 0)
    end
    frame._open_menu = menu
end

-- Creates the arrow-up menu button (left of the Options tab) of the keyboard and
-- controller frames.
function addon:CreateToggleMenuButton(frame, bg_setting)
    frame._bg_setting = bg_setting

    local menu_button = addon:CreateArrowUpButton(frame)
    menu_button:SetPoint("BOTTOMRIGHT", frame.options_button, "BOTTOMLEFT", -3, -2)
    frame.menu_button = menu_button

    menu_button:SetScript("OnClick", function(self)
        addon:OpenFrameMenu(self, frame, function(_, rootDescription)
            addon:BuildFrameMenu(rootDescription, bg_setting, "Show or hide the background")
        end)
    end)
end
