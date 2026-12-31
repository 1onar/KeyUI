local _, addon = ...

-- Use centralized version detection from VersionCompat.lua
local USE_ATLAS = addon.VERSION.USE_ATLAS
local CONTROL_HEIGHT_COLLAPSED = (addon.UI_CONSTANTS and addon.UI_CONSTANTS.controls_height_collapsed) or 200
local CONTROL_HEIGHT_EXPANDED = (addon.UI_CONSTANTS and addon.UI_CONSTANTS.controls_height_expanded) or 400

function addon:create_controls()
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

    controls_frame:SetWidth(500)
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

    local function SetCheckboxTooltip(checkbox, tooltipText)
        checkbox.tooltipText = tooltipText
        checkbox:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(tooltipText)
            GameTooltip:Show()
        end)
        checkbox:SetScript("OnLeave", function(self)
            GameTooltip:Hide()
        end)
    end

    local text_size = addon:GetFontSize(1.25)

    local first_setpoint = controls_frame:GetWidth() * (1 / 20)
    local first_setpoint_cb = controls_frame:GetWidth() * (1 / 20) - 6
    local second_setpoint = controls_frame:GetWidth() * (1 / 4.5)
    local half_setpoint = controls_frame:GetWidth() * (1 / 2)

    local layout_y    = -40
    local size_y      = -110
    local first_cb_y  = -160
    local second_cb_y = -195
    local third_cb_y  = -230
    local fourth_cb_y = -265  -- Action Bar Mode
    local fifth_cb_y  = -315  -- Modifier row (Alt/Ctrl/Shift)

    -- Create Text "Layout"
    controls_frame.layout_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    controls_frame.layout_text:SetText("Layout")
    controls_frame.layout_text:SetFont(addon:GetFont(), text_size)
    addon:RegisterFontString(controls_frame.layout_text, 1.25)
    controls_frame.layout_text:SetPoint("LEFT", controls_frame, "TOPLEFT", first_setpoint, layout_y)
    controls_frame.layout_text:SetTextColor(1, 1, 1)

    -- Create the "Size" label text
    controls_frame.size_label_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    controls_frame.size_label_text:SetFont(addon:GetFont(), text_size)
    addon:RegisterFontString(controls_frame.size_label_text, 1.25)
    controls_frame.size_label_text:SetPoint("LEFT", controls_frame, "TOPLEFT", first_setpoint, size_y)
    controls_frame.size_label_text:SetTextColor(1, 1, 1)
    controls_frame.size_label_text:SetText("Size")

    local minValue = 0.5  -- Minimum slider value
    local maxValue = 1.5  -- Maximum slider value
    local stepSize = 0.01  -- Minimum step size for slider value change

    -- Create the slider control
    controls_frame.size_slider = CreateFrame("Slider", nil, controls_frame, "MinimalSliderTemplate")
    controls_frame.size_slider:SetSize(326, 40)
    controls_frame.size_slider:SetPoint("LEFT", controls_frame, "TOPLEFT", second_setpoint + 16, size_y)  -- Position it to the right of the value text
    controls_frame.size_slider:Show()

    -- Set the min and max values for the slider
    controls_frame.size_slider:SetMinMaxValues(minValue, maxValue)
    controls_frame.size_slider:SetValueStep(stepSize)  -- Set the step size for the slider

    -- Create the text for the value
    controls_frame.size_value_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    controls_frame.size_value_text:SetFont(addon:GetFont(), addon:GetFontSize(0.875))
    addon:RegisterFontString(controls_frame.size_value_text, 0.875)
    controls_frame.size_value_text:SetPoint("BOTTOM", controls_frame.size_slider, "TOP", 0, -6)
    controls_frame.size_value_text:SetTextColor(1, 1, 1)

    -- Function to update the slider value and the text based on the active control tab
    local function update_slider_value()
        local scale_value = 1.0  -- Default scale value

        if addon.active_control_tab == "keyboard" and addon.keyboard_frame then
            scale_value = addon.keyboard_frame:GetScale()
        elseif addon.active_control_tab == "mouse" and addon.mouse_image then
            scale_value = addon.mouse_image:GetScale()
        elseif addon.active_control_tab == "controller" and addon.controller_frame then
            scale_value = addon.controller_frame:GetScale()
        end

        -- Update the slider's value
        controls_frame.size_slider:SetValue(scale_value)

        -- Update the displayed text for the value
        controls_frame.size_value_text:SetText(string.format("%.2f", scale_value))
    end

    -- Initialize the slider value based on the active control tab
    update_slider_value()

    -- Add an OnShow script to update the slider value when the frame is shown
    controls_frame.size_slider:SetScript("OnShow", function()
        update_slider_value()
    end)

    -- Set the slider value when it changes
    controls_frame.size_slider:SetScript("OnValueChanged", function(self, value)
        -- Round the value to the nearest multiple of the step size (0.01)
        local rounded_value = math.floor(value / stepSize + 0.5) * stepSize

        -- The device frames parent secure buttons, so SetScale is refused in combat.
        -- Put the slider back on the current scale instead (SetValue to the same value
        -- does not call this handler again).
        if InCombatLockdown() then
            local current = nil
            if addon.active_control_tab == "keyboard" and addon.keyboard_frame then
                current = addon.keyboard_frame:GetScale()
            elseif addon.active_control_tab == "mouse" and addon.mouse_image then
                current = addon.mouse_image:GetScale()
            elseif addon.active_control_tab == "controller" and addon.controller_frame then
                current = addon.controller_frame:GetScale()
            end
            if current and math.abs(current - value) > stepSize / 2 then
                addon:IsBlockedByCombat()
                self:SetValue(current)
            end
            return
        end

        -- Check the active control tab and apply the scale change to the appropriate frame
        if addon.active_control_tab == "keyboard" and addon.keyboard_frame then
            addon.keyboard_frame:SetScale(rounded_value)
        elseif addon.active_control_tab == "mouse" and addon.mouse_image then
            addon.mouse_image:SetScale(rounded_value)
        elseif addon.active_control_tab == "controller" and addon.controller_frame then
            addon.controller_frame:SetScale(rounded_value)
        end

        -- Update the displayed text with the new value
        controls_frame.size_value_text:SetText(string.format("%.2f", rounded_value))

        -- Set the slider to the rounded value to ensure it matches the step size
        self:SetValue(rounded_value)
    end)

    -- Create the 'Back' button (left arrow button)
    local back_button = CreateFrame("Button", nil, controls_frame, "BackdropTemplate")
    controls_frame.back_button = back_button
    back_button:SetSize(11, 19)
    back_button:SetPoint("RIGHT", controls_frame.size_slider, "LEFT", -4, 0)

    -- Set the texture for the 'Back' button using the Atlas
    local back_texture = back_button:CreateTexture(nil, "BACKGROUND")
    addon:SetTexture(back_texture, "Minimal_SliderBar_Button_Left",
        "Interface\\AddOns\\KeyUI\\Media\\Atlas\\MinimalSliderBar",
        {0.03125, 0.375, 0.320312, 0.46875})
    back_texture:SetAllPoints(back_button)

    -- Action for back button click
    back_button:SetScript("OnClick", function()
        local current_value = controls_frame.size_slider:GetValue()
        controls_frame.size_slider:SetValue(current_value - 0.05)  -- Adjust the step if needed
    end)

    -- Create the 'Forward' button (right arrow button)
    local forward_button = CreateFrame("Button", nil, controls_frame, "BackdropTemplate")
    controls_frame.forward_button = forward_button
    forward_button:SetSize(9, 18)
    forward_button:SetPoint("LEFT", controls_frame.size_slider, "RIGHT", 4, 0)

    -- Set the texture for the 'Forward' button using the Atlas
    local forward_texture = forward_button:CreateTexture(nil, "BACKGROUND")
    addon:SetTexture(forward_texture, "Minimal_SliderBar_Button_Right",
        "Interface\\AddOns\\KeyUI\\Media\\Atlas\\MinimalSliderBar",
        {0.03125, 0.3125, 0.632812, 0.773438})
    forward_texture:SetAllPoints(forward_button)

    -- Action for forward button click
    forward_button:SetScript("OnClick", function()
        local current_value = controls_frame.size_slider:GetValue()
        controls_frame.size_slider:SetValue(current_value + 0.05)  -- Adjust the step if needed
    end)

    -- Create the checkbox for toggling empty key bindings visibility
    controls_frame.empty_keys_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.empty_keys_cb:SetSize(32, 36)
    controls_frame.empty_keys_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.empty_keys_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", first_setpoint_cb, first_cb_y)

    -- Set the initial checkbox state based on the current setting for empty binds
    if keyui_settings.show_empty_binds then
        controls_frame.empty_keys_cb:SetChecked(true)
    else
        controls_frame.empty_keys_cb:SetChecked(false)
    end

    -- Set the OnClick script for the empty keys checkbox
    controls_frame.empty_keys_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.show_empty_binds = true
        else
            keyui_settings.show_empty_binds = false
        end

        addon:refresh_keys()
    end)

    -- Set the tooltip for the empty keys checkbox
    SetCheckboxTooltip(controls_frame.empty_keys_cb, "Toggle highlighting of keys without keybinds")

    -- Create the font string for the "empty_keys" label text and position it
    controls_frame.empty_keys_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.empty_keys_text:SetText("Empty Keys")
    controls_frame.empty_keys_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.empty_keys_text, 1.0)
    controls_frame.empty_keys_text:SetPoint("LEFT", controls_frame.empty_keys_cb, "RIGHT", 10, 0)

    -- Create the checkbox for toggling interface binds visibility
    controls_frame.interface_keys_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.interface_keys_cb:SetSize(32, 36)
    controls_frame.interface_keys_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.interface_keys_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", first_setpoint_cb, second_cb_y)

    -- Set the initial checkbox state based on the current setting for interface binds
    if keyui_settings.show_interface_binds then
        controls_frame.interface_keys_cb:SetChecked(true)
    else
        controls_frame.interface_keys_cb:SetChecked(false)
    end

    -- Set the OnClick script for the interface keys checkbox
    controls_frame.interface_keys_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.show_interface_binds = true
        else
            keyui_settings.show_interface_binds = false
        end

        addon:refresh_keys()
    end)

    -- Set the tooltip for the interface keys checkbox
    SetCheckboxTooltip(controls_frame.interface_keys_cb, "Toggle the display of interface action names for keys")

    -- Create the font string for the "interface_keys" label text and position it
    controls_frame.interface_keys_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.interface_keys_text:SetText("Interface Binds")
    controls_frame.interface_keys_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.interface_keys_text, 1.0)
    controls_frame.interface_keys_text:SetPoint("LEFT", controls_frame.interface_keys_cb, "RIGHT", 10, 0)

    -- Create the checkbox for toggling button highlight effect (show_pushed_texture)
    controls_frame.highlight_buttons_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.highlight_buttons_cb:SetSize(32, 36)
    controls_frame.highlight_buttons_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.highlight_buttons_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", first_setpoint_cb, third_cb_y)

    -- Set the initial checkbox state based on the current setting for show_pushed_texture
    if keyui_settings.show_pushed_texture then
        controls_frame.highlight_buttons_cb:SetChecked(true)
    else
        controls_frame.highlight_buttons_cb:SetChecked(false)
    end

    -- Set the OnClick script for the highlight buttons checkbox
    controls_frame.highlight_buttons_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.show_pushed_texture = true
        else
            keyui_settings.show_pushed_texture = false
        end
    end)

    -- Set the tooltip for the highlight buttons checkbox
    SetCheckboxTooltip(controls_frame.highlight_buttons_cb, "Highlight action bar buttons when hovering over KeyUI buttons")

    -- Create the font string for the "Hover Highlight" label text and position it
    controls_frame.highlight_buttons_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.highlight_buttons_text:SetText("Hover Highlight")
    controls_frame.highlight_buttons_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.highlight_buttons_text, 1.0)
    controls_frame.highlight_buttons_text:SetPoint("LEFT", controls_frame.highlight_buttons_cb, "RIGHT", 10, 0)

    -- Create the checkbox for toggling keypress highlight effect (show_keypress_highlight)
    controls_frame.keypress_highlight_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.keypress_highlight_cb:SetSize(32, 36)
    controls_frame.keypress_highlight_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.keypress_highlight_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", half_setpoint, third_cb_y)

    -- Set the initial checkbox state based on the current setting for show_keypress_highlight
    if keyui_settings.show_keypress_highlight then
        controls_frame.keypress_highlight_cb:SetChecked(true)
    else
        controls_frame.keypress_highlight_cb:SetChecked(false)
    end

    -- Set the OnClick script for the keypress highlight checkbox
    controls_frame.keypress_highlight_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.show_keypress_highlight = true
            if addon.open and not addon.in_combat then
                addon:enable_keypress_input()
            end
        else
            keyui_settings.show_keypress_highlight = false
            if addon.open then
                addon:disable_keypress_input()
            end
        end
    end)

    -- Set the tooltip for the keypress highlight checkbox
    SetCheckboxTooltip(controls_frame.keypress_highlight_cb, "Highlight keys on the keyboard visualization when pressed (disabled during combat)")

    -- Create the font string for the "Keypress Highlight" label text and position it
    controls_frame.keypress_highlight_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.keypress_highlight_text:SetText("Keypress Highlight")
    controls_frame.keypress_highlight_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.keypress_highlight_text, 1.0)
    controls_frame.keypress_highlight_text:SetPoint("LEFT", controls_frame.keypress_highlight_cb, "RIGHT", 10, 0)

    -- Create the checkbox for toggling modifier detection (detect_modifier)
    controls_frame.detect_modifier_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.detect_modifier_cb:SetSize(32, 36)
    controls_frame.detect_modifier_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.detect_modifier_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", half_setpoint, first_cb_y)

    -- Set the initial checkbox state based on the current setting for listen_to_modifier
    if keyui_settings.listen_to_modifier then
        controls_frame.detect_modifier_cb:SetChecked(true)
    else
        controls_frame.detect_modifier_cb:SetChecked(false)
    end

    -- Set the OnClick script for the detect modifier checkbox
    controls_frame.detect_modifier_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.listen_to_modifier = true
        else
            keyui_settings.listen_to_modifier = false
        end

        -- Decides whether a click follows the held modifiers (per-layer secure
        -- attributes) or always uses the layer on screen; see SyncSecureAttributes.
        addon:MarkSecureAttributesDirty()
    end)

    -- Set the tooltip for the detect modifier checkbox
    SetCheckboxTooltip(controls_frame.detect_modifier_cb, "Enable or disable detection of Shift, Ctrl, and Alt for key bindings")

    -- Create the font string for the "Detect Modifier" label text and position it
    controls_frame.detect_modifier_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.detect_modifier_text:SetText("Detect Modifier")
    controls_frame.detect_modifier_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.detect_modifier_text, 1.0)
    controls_frame.detect_modifier_text:SetPoint("LEFT", controls_frame.detect_modifier_cb, "RIGHT", 10, 0)

    -- Create the checkbox for toggling dynamic modifier display (dynamic_modifier)
    controls_frame.dynamic_modifier_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.dynamic_modifier_cb:SetSize(32, 36)
    controls_frame.dynamic_modifier_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.dynamic_modifier_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", half_setpoint, second_cb_y)

    -- Set the initial checkbox state based on the current setting for dynamic_modifier
    if keyui_settings.dynamic_modifier then
        controls_frame.dynamic_modifier_cb:SetChecked(true)
    else
        controls_frame.dynamic_modifier_cb:SetChecked(false)
    end

    -- Set the OnClick script for the dynamic modifier checkbox
    controls_frame.dynamic_modifier_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.dynamic_modifier = true
        else
            keyui_settings.dynamic_modifier = false
        end

        -- The captions carry the modifier prefix or not.
        addon:refresh_keys()
    end)

    -- Set the tooltip for the dynamic modifier checkbox
    SetCheckboxTooltip(controls_frame.dynamic_modifier_cb, "Enable or disable dynamic display of modified keys based on current modifiers.")

    -- Create the font string for the "Dynamic Modifier" label text and position it
    controls_frame.dynamic_modifier_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.dynamic_modifier_text:SetText("Dynamic Modifier")
    controls_frame.dynamic_modifier_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.dynamic_modifier_text, 1.0)
    controls_frame.dynamic_modifier_text:SetPoint("LEFT", controls_frame.dynamic_modifier_cb, "RIGHT", 10, 0)

    -- Action Bar Mode – single toggle for all live action bar overlays
    controls_frame.actionbar_mode_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.actionbar_mode_cb:SetSize(32, 36)
    controls_frame.actionbar_mode_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.actionbar_mode_cb:SetPoint("LEFT", controls_frame, "TOPLEFT", first_setpoint_cb, fourth_cb_y)
    controls_frame.actionbar_mode_cb:SetChecked(keyui_settings.show_actionbar_mode ~= false)
    controls_frame.actionbar_mode_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            keyui_settings.show_actionbar_mode = true
            addon:refresh_cooldowns()
            addon:refresh_usable()
            addon:refresh_counts()
        else
            keyui_settings.show_actionbar_mode = false
            addon:clear_all_cooldowns()
            addon:clear_all_usable()
            addon:clear_all_counts()
            addon:clear_all_range()
        end
        addon:refresh_overlays()
    end)
    SetCheckboxTooltip(controls_frame.actionbar_mode_cb,
        "Mirror live action bar state on icons: cooldowns, usable state, stack counts, and range")

    controls_frame.actionbar_mode_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.actionbar_mode_text:SetText("Action Bar Mode")
    controls_frame.actionbar_mode_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.actionbar_mode_text, 1.0)
    controls_frame.actionbar_mode_text:SetPoint("LEFT", controls_frame.actionbar_mode_cb, "RIGHT", 10, 0)

    -- Create a alt checkbox (centered in fifth row with Ctrl and Shift)
    controls_frame.alt_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.alt_cb:SetSize(32, 36)
    controls_frame.alt_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.alt_cb:SetPoint("CENTER", controls_frame, "TOP", -130, fifth_cb_y)

    -- Set the OnClick script for the checkbutton
    controls_frame.alt_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            -- Set ALT modifier and update checkbox state
            addon.modif.ALT = true
            addon.alt_checkbox = true
        else
            -- Disable ALT modifier and reset checkbox states
            addon.modif.ALT = false
            addon.alt_checkbox = false
        end

        -- Update the current modifier string and refresh keys based on the new state
        addon:update_modifier_string()
        addon:refresh_keys()

    end)

    SetCheckboxTooltip(controls_frame.alt_cb, "Toggle Alt key modifier")

    -- Create a font string for the text "Alt" and position it below the checkbutton
    controls_frame.alt_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.alt_text:SetText("Alt")
    controls_frame.alt_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.alt_text, 1.0)
    controls_frame.alt_text:SetPoint("LEFT", controls_frame.alt_cb, "RIGHT", 4, 0)

    -- Create a ctrl checkbox
    controls_frame.ctrl_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.ctrl_cb:SetSize(32, 36)
    controls_frame.ctrl_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.ctrl_cb:SetPoint("CENTER", controls_frame.alt_cb, "CENTER", 110, 0)

    -- Set the OnClick script for the checkbutton
    controls_frame.ctrl_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            -- Set CTRL modifier and update checkbox state
            addon.modif.CTRL = true
            addon.ctrl_checkbox = true
        else
            -- Disable CTRL modifier and reset checkbox state
            addon.modif.CTRL = false
            addon.ctrl_checkbox = false
        end

        -- Update the current modifier string and refresh keys based on the new state
        addon:update_modifier_string()
        addon:refresh_keys()
    end)

    SetCheckboxTooltip(controls_frame.ctrl_cb, "Toggle Ctrl key modifier")

    -- Create a font string for the text "Ctrl" and position it below the checkbutton
    controls_frame.ctrl_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.ctrl_text:SetText("Ctrl")
    controls_frame.ctrl_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.ctrl_text, 1.0)
    controls_frame.ctrl_text:SetPoint("LEFT", controls_frame.ctrl_cb, "RIGHT", 4, 0)

    -- Create a shift checkbox
    controls_frame.shift_cb = CreateFrame("CheckButton", nil, controls_frame, "UICheckButtonArtTemplate")
    controls_frame.shift_cb:SetSize(32, 36)
    controls_frame.shift_cb:SetHitRectInsets(0, 0, 0, -10)
    controls_frame.shift_cb:SetPoint("CENTER", controls_frame.ctrl_cb, "CENTER", 110, 0)

    -- Set the OnClick script for the checkbutton
    controls_frame.shift_cb:SetScript("OnClick", function(s)
        if s:GetChecked() then
            -- Set SHIFT modifier and update checkbox state
            addon.modif.SHIFT = true
            addon.shift_checkbox = true
        else
            -- Disable SHIFT modifier and reset checkbox state
            addon.modif.SHIFT = false
            addon.shift_checkbox = false
        end

        -- Update the current modifier string and refresh keys based on the new state
        addon:update_modifier_string()
        addon:refresh_keys()
    end)

    SetCheckboxTooltip(controls_frame.shift_cb, "Toggle Shift key modifier")

    -- Create a font string for the text "Shift" and position it below the checkbutton
    controls_frame.shift_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    controls_frame.shift_text:SetText("Shift")
    controls_frame.shift_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.shift_text, 1.0)
    controls_frame.shift_text:SetPoint("LEFT", controls_frame.shift_cb, "RIGHT", 4, 0)

    -- Helper function to set visibility of all control checkboxes
    local function set_controls_visibility(visible)
        local controls = {
            "empty_keys", "interface_keys", "highlight_buttons", "keypress_highlight",
            "detect_modifier", "dynamic_modifier",
            "actionbar_mode",
            "alt", "ctrl", "shift"
        }

        for _, name in ipairs(controls) do
            controls_frame[name .. "_cb"]:SetShown(visible)
            controls_frame[name .. "_text"]:SetShown(visible)
        end
    end

    -- Fallback text for Classic versions that don't have these global strings
    -- Inline texture format: |Tpath:height:width:xoffset:yoffset:texWidth:texHeight:left:right:top:bottom|t
    -- EditModeUI.blp is 32x256, arrows are at pixel coords calculated from AtlasInfo
    local ARROW_UP = "|TInterface\\AddOns\\KeyUI\\Media\\Atlas\\editmodeui:11:16:0:3:32:256:1:17:158:169|t"
    local ARROW_DOWN = "|TInterface\\AddOns\\KeyUI\\Media\\Atlas\\editmodeui:11:16:0:-7:32:256:1:17:145:156|t"
    local COLLAPSE_TEXT = HUD_EDIT_MODE_COLLAPSE_OPTIONS or ("Collapse options " .. ARROW_UP)
    local EXPAND_TEXT = HUD_EDIT_MODE_EXPAND_OPTIONS or ("Expand options " .. ARROW_DOWN)

    -- Function to toggle the controls_expanded value
    local function toggle_controls_expanded()
        keyui_settings.controls_expanded = not keyui_settings.controls_expanded

        -- Update the expander text and controls visibility based on the new state
        if keyui_settings.controls_expanded then
            controls_frame.expander_text:SetText(COLLAPSE_TEXT)
            controls_frame:SetHeight(CONTROL_HEIGHT_EXPANDED)
            set_controls_visibility(true)
        else
            controls_frame.expander_text:SetText(EXPAND_TEXT)
            controls_frame:SetHeight(CONTROL_HEIGHT_COLLAPSED)
            set_controls_visibility(false)
        end
        controls_frame.expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
    end

    -- Create Text "Expander"
    controls_frame.expander_text = controls_frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")

    -- Set the text based on controls_expanded value
    if keyui_settings.controls_expanded then
        controls_frame.expander_text:SetText(COLLAPSE_TEXT)
    else
        controls_frame.expander_text:SetText(EXPAND_TEXT)
    end

    controls_frame.expander_text:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
    addon:RegisterFontString(controls_frame.expander_text, 1.0)
    controls_frame.expander_text:SetTextColor(1, 1, 1)

    controls_frame.expander_text:SetScript("OnMouseDown", toggle_controls_expanded) -- Make expander text clickable to toggle state

    -- Set initial visibility of controls based on controls_expanded
    set_controls_visibility(keyui_settings.controls_expanded)

    -- Create Divider Frame
    controls_frame.divider_frame = controls_frame:CreateTexture(nil, "ARTWORK")
    controls_frame.divider_frame:SetTexture("Interface\\FriendsFrame\\UI-FriendsFrame-OnlineDivider")
    controls_frame.divider_frame:SetPoint("BOTTOM", controls_frame.expander_text, "TOP", 0, 0)
    controls_frame.divider_frame:SetSize(330, 16)

    controls_frame.expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)

    -- Create the "Close" button
    controls_frame.close_button = addon:CreateCloseButton(controls_frame)
    controls_frame.close_button:SetPoint("TOPRIGHT", 0, 0)
    controls_frame.close_button:SetScript("OnClick", function(s)
        -- The edit dialogs live on this frame, so closing it ends any edit session.
        -- This used to discard keyboard edits only, leaving a mouse or controller layout
        -- in edit mode with nothing left on screen to save or discard it.
        addon:DiscardLayoutEdits()
        controls_frame:Hide()
    end)

    -- Helper function to adjust button and text widths
    local function adjust_button_width(button, frame_width)
        local button_width = (frame_width - 32) / 3 -- Calculate 1/3 of the frame width
        button:SetWidth(button_width) -- Set the button width

        local font_string = button:GetFontString()
        if font_string then
            font_string:SetWidth(button_width) -- Adjust the text width with some padding
            font_string:SetJustifyH("CENTER") -- Ensure the text is centered
        end
    end

    -- Apply custom font to the tab buttons. Reuse the named font on a rebuild so the font
    -- registry, keyed by object, keeps one entry for it however CreateFont treats a taken name.
    local custom_font = _G["controls_tab_custom_font"] or CreateFont("controls_tab_custom_font")
    custom_font:SetFont(addon:GetFont(), addon:GetFontSize(1.0), "OUTLINE")
    addon:RegisterFontString(custom_font, 1.0, false, "OUTLINE")

    -- Create the keyboard tab button
    if USE_ATLAS then
        controls_frame.keyboard_button = CreateFrame("Button", nil, controls_frame, "PanelTabButtonTemplate")
    else
        controls_frame.keyboard_button = addon:CreateTabButton(controls_frame)
    end
    controls_frame.keyboard_button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)

    -- Create the mouse tab button
    if USE_ATLAS then
        controls_frame.mouse_button = CreateFrame("Button", nil, controls_frame, "PanelTabButtonTemplate")
    else
        controls_frame.mouse_button = addon:CreateTabButton(controls_frame)
    end
    controls_frame.mouse_button:SetPoint("BOTTOMLEFT", controls_frame.keyboard_button, "BOTTOMRIGHT", 8, 0)

    -- Create the controller tab button
    if USE_ATLAS then
        controls_frame.controller_button = CreateFrame("Button", nil, controls_frame, "PanelTabButtonTemplate")
    else
        controls_frame.controller_button = addon:CreateTabButton(controls_frame)
    end
    controls_frame.controller_button:SetPoint("BOTTOMLEFT", controls_frame.mouse_button, "BOTTOMRIGHT", 8, 0)

    -- Show active textures for the current tab
    addon:update_tab_textures()

    -- Now, adjust button widths after all buttons are created
    local frame_width = controls_frame:GetWidth()
    adjust_button_width(controls_frame.keyboard_button, frame_width)
    adjust_button_width(controls_frame.mouse_button, frame_width)
    adjust_button_width(controls_frame.controller_button, frame_width)

    -- Set button text and font for the keyboard tab button
    controls_frame.keyboard_button:SetText("Keyboard")
    controls_frame.keyboard_button:SetNormalFontObject(custom_font)
    controls_frame.keyboard_button:SetHighlightFontObject(custom_font)
    controls_frame.keyboard_button:SetDisabledFontObject(custom_font)

    -- Adjust text properties for the keyboard tab button
    local text = controls_frame.keyboard_button:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("TOP", controls_frame.keyboard_button, "TOP", 0, -6)
    text:SetTextColor(1, 1, 1) -- Set text color to white
    text:SetJustifyH("CENTER") -- Ensure text is centered

    -- Set OnClick behavior for keyboard tab button
    controls_frame.keyboard_button:SetScript("OnClick", function(s)
        addon.active_control_tab = "keyboard"  -- Set the active tab to "keyboard"
        addon:update_tab_textures()  -- Call the function to update the textures
        update_slider_value()   -- After switching, update the slider value
    end)

    -- Set OnShow behavior for keyboard tab button
    controls_frame.keyboard_button:SetScript("OnShow", function()
        adjust_button_width(controls_frame.keyboard_button, controls_frame:GetWidth())
    end)

    -- Set button text and font for the mouse tab button
    controls_frame.mouse_button:SetText("Mouse")
    controls_frame.mouse_button:SetNormalFontObject(custom_font)
    controls_frame.mouse_button:SetHighlightFontObject(custom_font)
    controls_frame.mouse_button:SetDisabledFontObject(custom_font)

    -- Adjust text properties for the mouse tab button
    text = controls_frame.mouse_button:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("TOP", controls_frame.mouse_button, "TOP", 0, -6)
    text:SetTextColor(1, 1, 1) -- Set text color to white
    text:SetJustifyH("CENTER") -- Ensure text is centered

    -- Set OnClick behavior for mouse tab button
    controls_frame.mouse_button:SetScript("OnClick", function(s)
        addon.active_control_tab = "mouse"  -- Set the active tab to "mouse"
        addon:update_tab_textures()  -- Call the function to update the textures
        update_slider_value()   -- After switching, update the slider value
    end)

    -- Set OnShow behavior for mouse tab button
    controls_frame.mouse_button:SetScript("OnShow", function()
        adjust_button_width(controls_frame.mouse_button, controls_frame:GetWidth())
    end)

    -- Set button text and font for the controller tab button
    controls_frame.controller_button:SetText("Controller")
    controls_frame.controller_button:SetNormalFontObject(custom_font)
    controls_frame.controller_button:SetHighlightFontObject(custom_font)
    controls_frame.controller_button:SetDisabledFontObject(custom_font)

    -- Adjust text properties for the controller tab button
    text = controls_frame.controller_button:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("TOP", controls_frame.controller_button, "TOP", 0, -6)
    text:SetTextColor(1, 1, 1) -- Set text color to white
    text:SetJustifyH("CENTER") -- Ensure text is centered

    -- Set OnClick behavior for controller tab button
    controls_frame.controller_button:SetScript("OnClick", function(s)
        addon.active_control_tab = "controller"  -- Set the active tab to "controller"
        addon:update_tab_textures()  -- Call the function to update the textures
        update_slider_value()   -- After switching, update the slider value
    end)

    -- Set OnShow behavior for controller tab button
    controls_frame.controller_button:SetScript("OnShow", function()
        adjust_button_width(controls_frame.controller_button, controls_frame:GetWidth())
    end)

    addon.controls_frame:SetScript("OnShow", function()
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

    addon.controls_frame:SetScript("OnHide", function()
        local frames = { addon.keyboard_frame, addon.mouse_image, addon.controller_frame }
        for _, frame in ipairs(frames) do
            if frame and frame.controls_button then
                local alpha = (frame._buttons_faded) and 0.15 or 0.5
                frame.controls_button:SetAlpha(alpha)
                addon:SetTabButtonActive(frame.controls_button, false)
            end
        end
    end)

    -- Create the "Edit Layout" button
    addon.controls_frame.edit_layout_button = addon:CreateStyledButton(addon.controls_frame, {
        width = 160,
        height = 30,
        label = "Edit Layout",
        textureHeight = 43,
        textOffsetY = -1,
    })
    addon.controls_frame.edit_layout_button:SetPoint("LEFT", controls_frame.layout_text, "RIGHT", 230, 1)

    -- Attach the OnClick handler to the "Edit Layout" button
    addon.controls_frame.edit_layout_button:SetScript("OnClick", function()
        -- Edit mode moves keys and switches keyboard input on them; both are refused
        -- for secure buttons in combat.
        if addon:IsBlockedByCombat() then
            return
        end

        if not addon.edit_layout_dialog then
            addon:create_edit_layout_dialog()
        else
            addon.edit_layout_dialog:Show()
        end

        if addon.active_control_tab == "keyboard" then
            addon.keyboard_locked = false

            if addon.keyboard_frame and addon.keyboard_frame.edit_frame then
                addon.keyboard_frame.edit_frame:Show()
            end

        elseif addon.active_control_tab == "mouse" then
            addon.mouse_locked = false

            if addon.mouse_image and addon.mouse_image.edit_frame then
                addon.mouse_image.edit_frame:Show()
            end

        elseif addon.active_control_tab == "controller" then
            addon.controller_locked = false

            if addon.controller_frame and addon.controller_frame.edit_frame then
                addon.controller_frame.edit_frame:Show()
            end
        end

        -- disable modifier
        addon.modif.ALT = false
        addon.modif.CTRL = false
        addon.modif.SHIFT = false

        -- reset checkbox states
        addon.alt_checkbox = false
        addon.ctrl_checkbox = false
        addon.shift_checkbox = false
        if addon.controls_frame.alt_cb then
            addon.controls_frame.alt_cb:SetChecked(false)
        end
        if addon.controls_frame.ctrl_cb then
            addon.controls_frame.ctrl_cb:SetChecked(false)
        end
        if addon.controls_frame.shift_cb then
            addon.controls_frame.shift_cb:SetChecked(false)
        end

        -- Every key reads its binding through current_modifier_string. Without this the
        -- keys stayed on the layer the checkboxes had pinned, with all three unticked.
        addon:update_modifier_string()
        addon:refresh_keys()

        addon.controls_frame:Hide()
    end)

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

-- Helper function to update tab visibility and positioning
function addon:update_tab_visibility()
    local controls_frame = addon.controls_frame

    -- Hide all tabs initially
    controls_frame.keyboard_button:Hide()
    controls_frame.mouse_button:Hide()
    controls_frame.controller_button:Hide()

    -- Position tracker for leftmost tab
    local previous_button = nil

    -- Show and position the Keyboard tab if enabled
    if device_shown("keyboard_frame") then
        controls_frame.keyboard_button:ClearAllPoints() -- Reset previous points
        controls_frame.keyboard_button:Show()
        if not previous_button then
            controls_frame.keyboard_button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)
        else
            controls_frame.keyboard_button:SetPoint("BOTTOMLEFT", previous_button, "BOTTOMRIGHT", 8, 0)
        end
        previous_button = controls_frame.keyboard_button
    end

    -- Show and position the Mouse tab if enabled
    if device_shown("mouse_image") then
        controls_frame.mouse_button:ClearAllPoints() -- Reset previous points
        controls_frame.mouse_button:Show()
        if not previous_button then
            controls_frame.mouse_button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)
        else
            controls_frame.mouse_button:SetPoint("BOTTOMLEFT", previous_button, "BOTTOMRIGHT", 8, 0)
        end
        previous_button = controls_frame.mouse_button
    end

    -- Show and position the Controller tab if enabled
    if device_shown("controller_frame") then
        controls_frame.controller_button:ClearAllPoints() -- Reset previous points
        controls_frame.controller_button:Show()
        if not previous_button then
            controls_frame.controller_button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)
        else
            controls_frame.controller_button:SetPoint("BOTTOMLEFT", previous_button, "BOTTOMRIGHT", 8, 0)
        end
    end
end
