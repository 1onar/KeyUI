local _, addon = ...

-- Use centralized version detection from VersionCompat.lua
local USE_ATLAS = addon.VERSION.USE_ATLAS
local CONTROL_HEIGHT_COLLAPSED = (addon.UI_CONSTANTS and addon.UI_CONSTANTS.controls_height_collapsed) or 200
local CONTROL_HEIGHT_EXPANDED = (addon.UI_CONSTANTS and addon.UI_CONSTANTS.controls_height_expanded) or 400

-- Where the rows and columns of the window sit, from its top left corner.
local WINDOW_WIDTH = 500
local LABEL_X = WINDOW_WIDTH * (1 / 20)         -- "Layout", "Size"
local LEFT_COLUMN_X = WINDOW_WIDTH * (1 / 20) - 6
local SECOND_X = WINDOW_WIDTH * (1 / 4.5)       -- the layout menu, the slider
local RIGHT_COLUMN_X = WINDOW_WIDTH * (1 / 2)
local LAYOUT_Y = -40
local SIZE_Y = -110
local OPTION_ROW_Y = { -160, -195, -230, -265 }
local MODIFIER_ROW_Y = -315

-- Steps of the size slider
local SIZE_MIN, SIZE_MAX, SIZE_STEP = 0.5, 1.5, 0.01

-- The checkboxes of the expanded window, in the order they are made. Each stores its
-- setting; `changed` is what else a click does, given whether the box is ticked now.
-- Its widgets are controls_frame.<name>_cb and controls_frame.<name>_text.
local OPTION_CHECKBOXES = {
    {
        name = "empty_keys", label = "Empty Keys", x = LEFT_COLUMN_X, row = 1,
        setting = "show_empty_binds",
        tooltip = "Toggle highlighting of keys without keybinds",
        changed = function() addon:refresh_keys() end,
    },
    {
        name = "interface_keys", label = "Interface Binds", x = LEFT_COLUMN_X, row = 2,
        setting = "show_interface_binds",
        tooltip = "Toggle the display of interface action names for keys",
        changed = function() addon:refresh_keys() end,
    },
    {
        name = "highlight_buttons", label = "Hover Highlight", x = LEFT_COLUMN_X, row = 3,
        setting = "show_pushed_texture",
        tooltip = "Highlight action bar buttons when hovering over KeyUI buttons",
    },
    {
        name = "keypress_highlight", label = "Keypress Highlight", x = RIGHT_COLUMN_X, row = 3,
        setting = "show_keypress_highlight",
        tooltip = "Highlight keys on the keyboard visualization when pressed (disabled during combat)",
        changed = function(checked)
            if checked then
                if addon.open and not addon.in_combat then
                    addon:enable_keypress_input()
                end
            elseif addon.open then
                addon:disable_keypress_input()
            end
        end,
    },
    {
        name = "detect_modifier", label = "Detect Modifier", x = RIGHT_COLUMN_X, row = 1,
        setting = "listen_to_modifier",
        tooltip = "Enable or disable detection of Shift, Ctrl, and Alt for key bindings",
        -- Decides whether a click follows the held modifiers (per-layer secure
        -- attributes) or always uses the layer on screen; see SyncSecureAttributes.
        changed = function() addon:MarkSecureAttributesDirty() end,
    },
    {
        name = "dynamic_modifier", label = "Dynamic Modifier", x = RIGHT_COLUMN_X, row = 2,
        setting = "dynamic_modifier",
        tooltip = "Enable or disable dynamic display of modified keys based on current modifiers.",
        -- The captions carry the modifier prefix or not.
        changed = function() addon:refresh_keys() end,
    },
    {
        -- Single toggle for all live action bar overlays
        name = "actionbar_mode", label = "Action Bar Mode", x = LEFT_COLUMN_X, row = 4,
        setting = "show_actionbar_mode", unset_is_on = true,
        tooltip = "Mirror live action bar state on icons: cooldowns, usable state, stack counts, and range",
        changed = function(checked)
            if checked then
                addon:refresh_cooldowns()
                addon:refresh_usable()
                addon:refresh_counts()
            else
                addon:clear_all_cooldowns()
                addon:clear_all_usable()
                addon:clear_all_counts()
                addon:clear_all_range()
            end
            addon:refresh_overlays()
        end,
    },
}

-- Alt, Ctrl and Shift: the layer the keys show while nothing is held. `modifier` is the
-- key of addon.modif, `flag` the field of the addon that remembers the tick.
local MODIFIER_CHECKBOXES = {
    { name = "alt", label = "Alt", modifier = "ALT", flag = "alt_checkbox", tooltip = "Toggle Alt key modifier" },
    { name = "ctrl", label = "Ctrl", modifier = "CTRL", flag = "ctrl_checkbox", tooltip = "Toggle Ctrl key modifier" },
    { name = "shift", label = "Shift", modifier = "SHIFT", flag = "shift_checkbox", tooltip = "Toggle Shift key modifier" },
}

-- Fallback text for Classic versions that don't have these global strings
-- Inline texture format: |Tpath:height:width:xoffset:yoffset:texWidth:texHeight:left:right:top:bottom|t
-- EditModeUI.blp is 32x256, arrows are at pixel coords calculated from AtlasInfo
local ARROW_UP = "|TInterface\\AddOns\\KeyUI\\Media\\Atlas\\editmodeui:11:16:0:3:32:256:1:17:158:169|t"
local ARROW_DOWN = "|TInterface\\AddOns\\KeyUI\\Media\\Atlas\\editmodeui:11:16:0:-7:32:256:1:17:145:156|t"
local COLLAPSE_TEXT = HUD_EDIT_MODE_COLLAPSE_OPTIONS or ("Collapse options " .. ARROW_UP)
local EXPAND_TEXT = HUD_EDIT_MODE_EXPAND_OPTIONS or ("Expand options " .. ARROW_DOWN)

-- The frame of the device the window is on, if it has been built.
local function active_device_frame()
    local info = addon.DEVICES[addon.active_control_tab]
    return info and addon[info.frame]
end

-- A label of the window
local function create_text(controls_frame, template, text, size)
    local font_string = controls_frame:CreateFontString(nil, "OVERLAY", template)
    font_string:SetText(text)
    font_string:SetFont(addon:GetFont(), addon:GetFontSize(size))
    addon:RegisterFontString(font_string, size)
    return font_string
end

-- A checkbox with its tooltip and the label `text_gap` to its right, as
-- controls_frame.<name>_cb and controls_frame.<name>_text. The caller places the box.
local function create_checkbox(controls_frame, entry, text_gap)
    local checkbox = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame[entry.name .. "_cb"] = checkbox
    checkbox:SetSize(32, 36)
    checkbox:SetHitRectInsets(0, 0, 0, -10)

    checkbox.tooltipText = entry.tooltip
    checkbox:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(entry.tooltip)
        GameTooltip:Show()
    end)
    checkbox:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)

    local text = create_text(controls_frame, "GameFontHighlight", entry.label, 1.0)
    controls_frame[entry.name .. "_text"] = text
    text:SetPoint("LEFT", checkbox, "RIGHT", text_gap, 0)
    return checkbox
end

-- The window itself: size, place, dragging, ESC and backdrop.
local function build_window()
    local controls_frame = CreateFrame("Frame", "keyui_keyboard_control_frame", UIParent, "BackdropTemplate")
    addon.controls_frame = controls_frame

    if addon.keyboard_frame then
        local keyboard_level = addon.keyboard_frame:GetFrameLevel()
        controls_frame:SetFrameLevel(keyboard_level + 3)
    end

    -- Set the initial height based on expanded settings
    if keyui_settings.controls_expanded == true then
        controls_frame:SetHeight(CONTROL_HEIGHT_EXPANDED)
    else
        controls_frame:SetHeight(CONTROL_HEIGHT_COLLAPSED)
    end

    controls_frame:SetWidth(WINDOW_WIDTH)
    controls_frame:SetPoint("TOP", UIParent, "TOP", 0, -50)

    controls_frame:SetScript("OnMouseDown", function(self)
        if not keyui_settings.position_locked then
            self:StartMoving()
        end
    end)
    controls_frame:SetScript("OnMouseUp", function(self)
        if not keyui_settings.position_locked then
            self:StopMovingOrSizing()
        end
    end)
    controls_frame:SetMovable(true)
    controls_frame:SetClampedToScreen(true)

    -- Manage ESC key behavior based on the setting
    if keyui_settings.close_on_esc == true then
        tinsert(UISpecialFrames, "keyui_keyboard_control_frame")
    end

    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 }
    }

    controls_frame:SetBackdrop(backdropInfo)
    controls_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)

    -- The label of the layout row; the layout menu (Frames/LayoutSelector.lua) and the
    -- Edit Layout button follow it.
    controls_frame.layout_text = create_text(controls_frame, "GameFontNormal", "Layout", 1.25)
    controls_frame.layout_text:SetPoint("LEFT", controls_frame, "TOPLEFT", LABEL_X, LAYOUT_Y)
    controls_frame.layout_text:SetTextColor(1, 1, 1)

    return controls_frame
end

-- Puts the size slider and the number above it on the scale of the active device.
local function update_slider_value(controls_frame)
    local frame = active_device_frame()
    local scale_value = frame and frame:GetScale() or 1.0

    controls_frame.size_slider:SetValue(scale_value)
    controls_frame.size_value_text:SetText(string.format("%.2f", scale_value))
end

-- An arrow next to the size slider that moves it by `step`.
local function create_slider_arrow(controls_frame, width, height, atlas, tex_coords, step)
    local button = CreateFrame("Button", nil, controls_frame, "BackdropTemplate")
    button:SetSize(width, height)

    local texture = button:CreateTexture(nil, "BACKGROUND")
    addon:SetTexture(texture, atlas, "Interface\\AddOns\\KeyUI\\Media\\Atlas\\MinimalSliderBar", tex_coords)
    texture:SetAllPoints(button)

    button:SetScript("OnClick", function()
        local current_value = controls_frame.size_slider:GetValue()
        controls_frame.size_slider:SetValue(current_value + step)
    end)
    return button
end

-- The size row: label, slider with the number above it, and an arrow at each end. The
-- slider scales the frame of the active device.
local function build_size_row(controls_frame)
    controls_frame.size_label_text = create_text(controls_frame, "GameFontNormal", "Size", 1.25)
    controls_frame.size_label_text:SetPoint("LEFT", controls_frame, "TOPLEFT", LABEL_X, SIZE_Y)
    controls_frame.size_label_text:SetTextColor(1, 1, 1)

    local slider = CreateFrame("Slider", nil, controls_frame, "MinimalSliderTemplate")
    controls_frame.size_slider = slider
    slider:SetSize(326, 40)
    slider:SetPoint("LEFT", controls_frame, "TOPLEFT", SECOND_X + 16, SIZE_Y)
    slider:Show()
    slider:SetMinMaxValues(SIZE_MIN, SIZE_MAX)
    slider:SetValueStep(SIZE_STEP)

    controls_frame.size_value_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    controls_frame.size_value_text:SetFont(addon:GetFont(), addon:GetFontSize(0.875))
    addon:RegisterFontString(controls_frame.size_value_text, 0.875)
    controls_frame.size_value_text:SetPoint("BOTTOM", slider, "TOP", 0, -6)
    controls_frame.size_value_text:SetTextColor(1, 1, 1)

    update_slider_value(controls_frame)
    slider:SetScript("OnShow", function()
        update_slider_value(controls_frame)
    end)

    slider:SetScript("OnValueChanged", function(self, value)
        -- Round the value to the nearest multiple of the step size (0.01)
        local rounded_value = math.floor(value / SIZE_STEP + 0.5) * SIZE_STEP
        local frame = active_device_frame()

        -- The device frames parent secure buttons, so SetScale is refused in combat.
        -- Put the slider back on the current scale instead (SetValue to the same value
        -- does not call this handler again).
        if InCombatLockdown() then
            local current = frame and frame:GetScale()
            if current and math.abs(current - value) > SIZE_STEP / 2 then
                addon:IsBlockedByCombat()
                self:SetValue(current)
            end
            return
        end

        if frame then
            frame:SetScale(rounded_value)
        end

        -- Update the displayed text with the new value
        controls_frame.size_value_text:SetText(string.format("%.2f", rounded_value))

        -- Set the slider to the rounded value to ensure it matches the step size
        self:SetValue(rounded_value)
    end)

    controls_frame.back_button = create_slider_arrow(controls_frame, 11, 19, "Minimal_SliderBar_Button_Left",
        { 0.03125, 0.375, 0.320312, 0.46875 }, -0.05)
    controls_frame.back_button:SetPoint("RIGHT", slider, "LEFT", -4, 0)

    controls_frame.forward_button = create_slider_arrow(controls_frame, 9, 18, "Minimal_SliderBar_Button_Right",
        { 0.03125, 0.3125, 0.632812, 0.773438 }, 0.05)
    controls_frame.forward_button:SetPoint("LEFT", slider, "RIGHT", 4, 0)
end

-- The checkboxes of OPTION_CHECKBOXES, in two columns.
local function build_option_checkboxes(controls_frame)
    for _, entry in ipairs(OPTION_CHECKBOXES) do
        local checkbox = create_checkbox(controls_frame, entry, 10)
        checkbox:SetPoint("LEFT", controls_frame, "TOPLEFT", entry.x, OPTION_ROW_Y[entry.row])

        if entry.unset_is_on then
            checkbox:SetChecked(keyui_settings[entry.setting] ~= false)
        else
            checkbox:SetChecked(keyui_settings[entry.setting] and true or false)
        end

        checkbox:SetScript("OnClick", function(self)
            local checked = self:GetChecked() and true or false
            keyui_settings[entry.setting] = checked
            if entry.changed then
                entry.changed(checked)
            end
        end)
    end
end

-- Alt, Ctrl and Shift in a row below the options.
local function build_modifier_row(controls_frame)
    local previous
    for _, entry in ipairs(MODIFIER_CHECKBOXES) do
        local checkbox = create_checkbox(controls_frame, entry, 4)
        if previous then
            checkbox:SetPoint("CENTER", previous, "CENTER", 110, 0)
        else
            checkbox:SetPoint("CENTER", controls_frame, "TOP", -130, MODIFIER_ROW_Y)
        end
        previous = checkbox

        checkbox:SetScript("OnClick", function(self)
            local checked = self:GetChecked() and true or false
            addon.modif[entry.modifier] = checked
            addon[entry.flag] = checked

            -- Update the current modifier string and refresh keys based on the new state
            addon:update_modifier_string()
            addon:refresh_keys()
        end)
    end
end

-- Unticks Alt, Ctrl and Shift and puts the keys back on the layer without a modifier.
local function clear_modifier_checkboxes(controls_frame)
    for _, entry in ipairs(MODIFIER_CHECKBOXES) do
        addon.modif[entry.modifier] = false
        addon[entry.flag] = false
        local checkbox = controls_frame[entry.name .. "_cb"]
        if checkbox then
            checkbox:SetChecked(false)
        end
    end

    -- Every key reads its binding through current_modifier_string. Without this the
    -- keys stayed on the layer the checkboxes had pinned, with all three unticked.
    addon:update_modifier_string()
    addon:refresh_keys()
end

-- Shows or hides the checkboxes and their labels: they belong to the expanded window.
local function set_controls_visibility(controls_frame, visible)
    for _, list in ipairs({ OPTION_CHECKBOXES, MODIFIER_CHECKBOXES }) do
        for _, entry in ipairs(list) do
            controls_frame[entry.name .. "_cb"]:SetShown(visible)
            controls_frame[entry.name .. "_text"]:SetShown(visible)
        end
    end
end

-- The line at the bottom that expands and collapses the window, and the divider above it.
local function build_expander(controls_frame)
    local expander_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    controls_frame.expander_text = expander_text
    expander_text:SetText(keyui_settings.controls_expanded and COLLAPSE_TEXT or EXPAND_TEXT)
    expander_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(expander_text, 1.0)
    expander_text:SetTextColor(1, 1, 1)

    expander_text:SetScript("OnMouseDown", function()
        keyui_settings.controls_expanded = not keyui_settings.controls_expanded

        if keyui_settings.controls_expanded then
            expander_text:SetText(COLLAPSE_TEXT)
            controls_frame:SetHeight(CONTROL_HEIGHT_EXPANDED)
            set_controls_visibility(controls_frame, true)
        else
            expander_text:SetText(EXPAND_TEXT)
            controls_frame:SetHeight(CONTROL_HEIGHT_COLLAPSED)
            set_controls_visibility(controls_frame, false)
        end
        expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
    end)

    set_controls_visibility(controls_frame, keyui_settings.controls_expanded)

    controls_frame.divider_frame = controls_frame:CreateTexture(nil, "ARTWORK")
    controls_frame.divider_frame:SetTexture("Interface\\FriendsFrame\\UI-FriendsFrame-OnlineDivider")
    controls_frame.divider_frame:SetPoint("BOTTOM", expander_text, "TOP", 0, 0)
    controls_frame.divider_frame:SetSize(330, 16)

    expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
end

-- A third of the window for each tab, its caption centred in it.
local function adjust_button_width(button, frame_width)
    local button_width = (frame_width - 32) / 3
    button:SetWidth(button_width)

    local font_string = button:GetFontString()
    if font_string then
        font_string:SetWidth(button_width)
        font_string:SetJustifyH("CENTER")
    end
end

-- The device tabs below the window, as controls_frame.<device>_button.
local function build_tabs(controls_frame)
    -- Reuse the named font on a rebuild so the font registry, keyed by object, keeps one
    -- entry for it however CreateFont treats a taken name.
    local custom_font = _G["controls_tab_custom_font"] or CreateFont("controls_tab_custom_font")
    custom_font:SetFont(addon:GetFont(), addon:GetFontSize(1.0), "OUTLINE")
    addon:RegisterFontString(custom_font, 1.0, false, "OUTLINE")

    local previous
    for _, device in ipairs(addon.DEVICE_ORDER) do
        local button
        if USE_ATLAS then
            button = CreateFrame("Button", nil, controls_frame, "PanelTabButtonTemplate")
        else
            button = addon:CreateTabButton(controls_frame)
        end
        controls_frame[device .. "_button"] = button
        if previous then
            button:SetPoint("BOTTOMLEFT", previous, "BOTTOMRIGHT", 8, 0)
        else
            button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)
        end
        previous = button
    end

    -- Lights the tab of the active device and puts its layout menu in place.
    addon:update_tab_textures()

    for _, device in ipairs(addon.DEVICE_ORDER) do
        local button = controls_frame[device .. "_button"]
        -- Before the caption is set: a tab KeyUI builds itself has no font string yet,
        -- and gets its caption width when the tab is next shown.
        adjust_button_width(button, controls_frame:GetWidth())

        button:SetText(addon.DEVICES[device].label)
        button:SetNormalFontObject(custom_font)
        button:SetHighlightFontObject(custom_font)
        button:SetDisabledFontObject(custom_font)

        local text = button:GetFontString()
        text:ClearAllPoints()
        text:SetPoint("TOP", button, "TOP", 0, -6)
        text:SetTextColor(1, 1, 1)
        text:SetJustifyH("CENTER")

        button:SetScript("OnClick", function()
            addon.active_control_tab = device
            addon:update_tab_textures()
            update_slider_value(controls_frame)
        end)

        button:SetScript("OnShow", function()
            adjust_button_width(button, controls_frame:GetWidth())
        end)
    end
end

-- What showing and hiding the window does to a layout edit and to the Controls tabs of
-- the device frames.
local function wire_show_hide(controls_frame)
    controls_frame:SetScript("OnShow", function()
        addon:update_tab_visibility()

        -- Function to handle layout selection based on the active control tab
        addon:switch_layout_selector()

        if addon.name_input_dialog and addon.name_input_dialog:IsVisible() then
            addon.name_input_dialog:Hide()
        end

        if addon.edit_layout_dialog and addon.edit_layout_dialog:IsVisible() then
            addon.edit_layout_dialog:Hide()
        end

        -- The Controls window back on screen ends a layout edit, on whichever device it
        -- was going on: not only on the tab shown now. Opened from the mouse or the
        -- controller during a keyboard edit, the tab has just been switched, and the
        -- keyboard stayed unlocked with no dialog left to save or cancel it.
        addon:DiscardLayoutEdits()
    end)

    controls_frame:SetScript("OnHide", function()
        local frames = { addon.keyboard_frame, addon.mouse_image, addon.controller_frame }
        for _, frame in ipairs(frames) do
            if frame and frame.controls_button then
                local alpha = (frame._buttons_faded) and 0.15 or 0.5
                frame.controls_button:SetAlpha(alpha)
                addon:SetTabButtonActive(frame.controls_button, false)
            end
        end
    end)
end

-- The Edit Layout button at the end of the layout row.
local function build_edit_button(controls_frame)
    controls_frame.edit_layout_button = addon:CreateStyledButton(controls_frame, {
        width = 160,
        height = 30,
        label = "Edit Layout",
        textureHeight = 43,
        textOffsetY = -1,
    })
    controls_frame.edit_layout_button:SetPoint("LEFT", controls_frame.layout_text, "RIGHT", 230, 1)

    controls_frame.edit_layout_button:SetScript("OnClick", function()
        -- Edit mode moves keys and switches keyboard input on them; both are refused
        -- for secure buttons in combat.
        if addon:IsBlockedByCombat() then
            return
        end

        addon:BeginLayoutEdit(addon.active_control_tab)

        -- The keys are edited on the layer without a modifier.
        clear_modifier_checkboxes(addon.controls_frame)

        addon.controls_frame:Hide()
    end)
end

function addon:create_controls()
    local controls_frame = build_window()

    build_size_row(controls_frame)
    build_option_checkboxes(controls_frame)
    build_modifier_row(controls_frame)
    build_expander(controls_frame)

    controls_frame.close_button = addon:CreateCloseButton(controls_frame)
    controls_frame.close_button:SetPoint("TOPRIGHT", 0, 0)
    controls_frame.close_button:SetScript("OnClick", function()
        -- The edit dialogs live on this frame, so closing it ends any edit session.
        -- This used to discard keyboard edits only, leaving a mouse or controller layout
        -- in edit mode with nothing left on screen to save or discard it.
        addon:DiscardLayoutEdits()
        controls_frame:Hide()
    end)

    build_tabs(controls_frame)
    wire_show_hide(controls_frame)
    build_edit_button(controls_frame)

    return controls_frame
end

-- Helper function to toggle highlight of controls tab buttons, excluding the caller
function addon:show_controls_button_highlight(excluded_frame)
    local frames = {addon.keyboard_frame, addon.mouse_image, addon.controller_frame}

    for _, frame in ipairs(frames) do
        if frame and frame.controls_button and frame ~= excluded_frame then
            if not frame._buttons_faded then
                frame.controls_button:SetAlpha(1)
            end
            addon:SetTabButtonActive(frame.controls_button, true)
        end
    end
end

-- Helper function to toggle fade of controls tab buttons, excluding the caller
function addon:fade_controls_button_highlight(excluded_frame)
    local frames = {addon.keyboard_frame, addon.mouse_image, addon.controller_frame}

    for _, frame in ipairs(frames) do
        if frame and frame.controls_button and frame ~= excluded_frame then
            local alpha = frame._buttons_faded and 0.15 or 0.5
            frame.controls_button:SetAlpha(alpha)
            addon:SetTabButtonActive(frame.controls_button, false)
        end
    end
end

-- Opens the Controls window on `tab` ("keyboard", "mouse" or "controller"), or closes it
-- when it is already open. `frame` is the device frame that asked; the Controls buttons
-- of the other device frames take on the open/closed look.
function addon:ToggleControlsFrame(frame, tab)
    addon.active_control_tab = tab
    addon:update_tab_textures()

    if addon.controls_frame then
        if addon.controls_frame:IsVisible() then
            addon.controls_frame:Hide()
            addon:fade_controls_button_highlight(frame)
        else
            addon.controls_frame:Show()
            addon:show_controls_button_highlight(frame)
        end
    else
        -- Built on first use; get_controls_frame shows it.
        addon:get_controls_frame()
        addon:show_controls_button_highlight(frame)
    end

    addon:update_tab_visibility()
end

-- Function to update the textures based on the active control tab
function addon:update_tab_textures()
    if addon.controls_frame then
        -- Only the tab of the device the window is on is lit
        for _, device in ipairs(addon.DEVICE_ORDER) do
            addon:SetTabButtonActive(addon.controls_frame[device .. "_button"], addon.active_control_tab == device)
        end

        -- Function to handle layout selection based on the active control tab
        addon:switch_layout_selector()
    end
end

-- A device has a tab while its frame is on screen. Its show_* setting says nothing about
-- that (see on_frame_hide in Core.lua): a keyboard closed with its Close tab kept its tab,
-- and a layout edited and saved there was saved without a single key.
local function device_shown(frame_field)
    local frame = addon[frame_field]
    return frame ~= nil and frame:IsShown()
end

-- The tabs of the devices on screen, side by side from the left of the window.
function addon:update_tab_visibility()
    local controls_frame = addon.controls_frame

    for _, device in ipairs(addon.DEVICE_ORDER) do
        controls_frame[device .. "_button"]:Hide()
    end

    local previous_button = nil
    for _, device in ipairs(addon.DEVICE_ORDER) do
        if device_shown(addon.DEVICES[device].frame) then
            local button = controls_frame[device .. "_button"]
            button:ClearAllPoints() -- Reset previous points
            button:Show()
            if not previous_button then
                button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)
            else
                button:SetPoint("BOTTOMLEFT", previous_button, "BOTTOMRIGHT", 8, 0)
            end
            previous_button = button
        end
    end
end
