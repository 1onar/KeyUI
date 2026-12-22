local _, addon = ...

-- Use centralized version detection from VersionCompat.lua
local USE_ATLAS = addon.VERSION.USE_ATLAS
local CONTROL_HEIGHT_COLLAPSED = (addon.UI_CONSTANTS and addon.UI_CONSTANTS.controls_height_collapsed) or 200
local CONTROL_HEIGHT_EXPANDED = (addon.UI_CONSTANTS and addon.UI_CONSTANTS.controls_height_expanded) or 400

local function SetUtilityButtonTooltip(button, text, optionalDescription)
    button.tooltipHeading = text
    button.tooltipBody = optionalDescription
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        if self.tooltipHeading then
            GameTooltip_SetTitle(GameTooltip, self.tooltipHeading)
        end
        if self.tooltipBody and self.tooltipBody ~= "" then
            GameTooltip_AddNormalLine(GameTooltip, self.tooltipBody, true)
        end
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
end

local function SetUtilityButtonClick(button, handler)
    button:SetScript("OnClick", handler)
end

local function has_tab_textures(button)
    return button
        and button.LeftActive and button.MiddleActive and button.RightActive
        and button.Left and button.Middle and button.Right
end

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

    -- Set the initial height based on expanded settings
    if keyui_settings.controls_expanded == true then
        controls_frame:SetHeight(CONTROL_HEIGHT_EXPANDED)
    else
        controls_frame:SetHeight(CONTROL_HEIGHT_COLLAPSED)
    end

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
            controls_frame.expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
        else
            controls_frame.expander_text:SetText(EXPAND_TEXT)
            controls_frame:SetHeight(CONTROL_HEIGHT_COLLAPSED)
            set_controls_visibility(false)
            controls_frame.expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
        end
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

    -- Set initial expander position based on controls_expanded
    if keyui_settings.controls_expanded then
        controls_frame.expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
    else
        controls_frame.expander_text:SetPoint("CENTER", controls_frame, "BOTTOM", 0, 30)
    end

    -- Create the "Close" button
    controls_frame.close_button = addon:CreateCloseButton(controls_frame)
    controls_frame.close_button:SetPoint("TOPRIGHT", 0, 0)
    controls_frame.close_button:SetScript("OnClick", function(s)
        -- The edit dialogs live on this frame, so closing it ends any edit session.
        -- This used to discard keyboard edits only, leaving a mouse or controller layout
        -- in edit mode with nothing left on screen to save or discard it.
        if addon.keyboard_locked == false or addon.keys_keyboard_edited == true then
            addon:discard_keyboard_changes()
        end
        if addon.mouse_locked == false or addon.keys_mouse_edited == true then
            addon:discard_mouse_changes()
        end
        if addon.controller_locked == false or addon.keys_controller_edited == true then
            addon:discard_controller_changes()
        end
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

    addon.controls_frame:SetScript("OnLoad", function()
        addon:update_tab_visibility()

        -- Function to handle layout selection based on the active control tab
        addon:switch_layout_selector()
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

        -- Call the discard changes function
        if addon.active_control_tab == "keyboard" and (addon.keys_keyboard_edited == true or addon.keyboard_locked == false) then
            addon:discard_keyboard_changes()
        elseif addon.active_control_tab == "mouse" and (addon.keys_mouse_edited == true or addon.mouse_locked == false) then
            addon:discard_mouse_changes()
        elseif addon.active_control_tab == "controller" and (addon.keys_controller_edited == true or addon.controller_locked == false) then
            addon:discard_controller_changes()
        end
    end)

    addon.controls_frame:SetScript("OnHide", function()
        local frames = { addon.keyboard_frame, addon.mouse_image, addon.controller_frame }
        for _, frame in ipairs(frames) do
            if frame and frame.controls_button then
                local alpha = (frame._buttons_faded) and 0.15 or 0.5
                frame.controls_button:SetAlpha(alpha)
                if has_tab_textures(frame.controls_button) then
                    frame.controls_button.LeftActive:Hide()
                    frame.controls_button.MiddleActive:Hide()
                    frame.controls_button.RightActive:Hide()
                    frame.controls_button.Left:Show()
                    frame.controls_button.Middle:Show()
                    frame.controls_button.Right:Show()
                end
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

-- Define the function to show the Name Input dialog
function addon:create_name_input_dialog()

    -- Create the name input dialog frame
    local name_input_frame = CreateFrame("Frame", "keyui_name_input_frame", UIParent, "BackdropTemplate")
    name_input_frame:SetSize(350, 170)
    name_input_frame:SetPoint("TOP", UIParent, "TOP", 0, -50)
    name_input_frame:SetFrameStrata("DIALOG")

    tinsert(UISpecialFrames, "keyui_name_input_frame")

    name_input_frame:SetScript("OnMouseDown", function(self) self:StartMoving() end)
    name_input_frame:SetScript("OnMouseUp", function(self) self:StopMovingOrSizing() end)
    name_input_frame:SetMovable(true)
    name_input_frame:SetClampedToScreen(true)

    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 }
    }

    name_input_frame:SetBackdrop(backdropInfo)
    name_input_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)

    -- Title text
    name_input_frame.title = name_input_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name_input_frame.title:SetPoint("TOP", name_input_frame, "TOP", 0, -10)
    name_input_frame.title:SetText("Save Layout")
    name_input_frame.title:SetFont(addon:GetFont(), addon:GetFontSize(1.375))
    addon:RegisterFontString(name_input_frame.title, 1.375)
    name_input_frame.title:SetTextColor(1, 1, 1)

    -- Instruction text
    name_input_frame.instruction = name_input_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    name_input_frame.instruction:SetPoint("TOP", name_input_frame.title, "BOTTOM", 0, -20)
    name_input_frame.instruction:SetWidth(name_input_frame:GetWidth() - 20)
    name_input_frame.instruction:SetFont(addon:GetFont(), addon:GetFontSize(0.875))
    addon:RegisterFontString(name_input_frame.instruction, 0.875)
    name_input_frame.instruction:SetTextColor(1, 1, 1)

    -- Function to dynamically update title and instructions
    local function update_input_content()
        -- Get the device name and format it (first letter uppercase, rest lowercase)
        local device_name = addon.active_control_tab:sub(1, 1):upper() .. addon.active_control_tab:sub(2):lower()

        -- Set instruction text
        local instructions = string.format("Enter a name to save the %s layout.", device_name)

        -- Update the instruction text
        name_input_frame.instruction:SetText(instructions)
    end

    -- Update content when the frame is shown
    name_input_frame:SetScript("OnShow", update_input_content)

    -- Update content immediately for the first load
    update_input_content()

    -- Input box
    name_input_frame.input_box = CreateFrame("EditBox", nil, name_input_frame, "InputBoxTemplate")
    name_input_frame.input_box:SetSize(240, 30)
    name_input_frame.input_box:SetScale(1.2)
    name_input_frame.input_box:SetPoint("TOP", name_input_frame.instruction, "BOTTOM", 3, 0)
    name_input_frame.input_box:SetAutoFocus(true)

    -- Set OnShow function to clear the input box
    name_input_frame:HookScript("OnShow", function()
        name_input_frame.input_box:SetText("")
    end)

    local button_width = name_input_frame:GetWidth() / 2 - 30

    -- Save Button
    name_input_frame.save_button = addon:CreateStyledButton(name_input_frame, {
        width = button_width,
        height = 30,
        label = "Save",
        textureHeight = 46,
        point = { "BOTTOMRIGHT", name_input_frame, "BOTTOM", -10, 20 },
    })

    name_input_frame.save_button:SetScript("OnClick", function()
        local layout_name = name_input_frame.input_box:GetText()

        local saved = false
        if addon.active_control_tab == "keyboard" then
            saved = addon:save_keyboard_layout(layout_name)
        elseif addon.active_control_tab == "mouse" then
            saved = addon:save_mouse_layout(layout_name)
        elseif addon.active_control_tab == "controller" then
            saved = addon:save_controller_layout(layout_name)
        end

        -- A refused name (empty, a built-in layout's) keeps the dialog open, so the edits
        -- can still be saved under another name or cancelled. Closing it here used to
        -- leave the device edited with neither on screen.
        if not saved then
            return
        end

        name_input_frame:Hide()

        -- KEYUI_LAYOUT_OVERWRITE decides now, and reopens what comes next.
        if saved == "pending" then
            return
        end

        if addon.controls_frame then
            addon.controls_frame:Show()
        end
    end)

    -- Cancel Button
    name_input_frame.cancel_button = addon:CreateStyledButton(name_input_frame, {
        width = button_width,
        height = 30,
        label = "Cancel",
        textureHeight = 46,
        point = { "BOTTOMLEFT", name_input_frame, "BOTTOM", 10, 20 },
    })

    name_input_frame.cancel_button:SetScript("OnClick", function()
        name_input_frame:Hide()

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
    end)

    addon.name_input_dialog = name_input_frame
end

-- Define the function to show the Edit Layout dialog
function addon:create_edit_layout_dialog()

    -- Create the dialog frame
    local dialog_frame = CreateFrame("Frame", "keyui_dialog_frame", UIParent, "BackdropTemplate")
    dialog_frame:SetSize(350, 170)
    dialog_frame:SetPoint("TOP", UIParent, "TOP", 0, -50)
    dialog_frame:SetFrameStrata("DIALOG")
    dialog_frame:SetPropagateKeyboardInput(true)

    tinsert(UISpecialFrames, "keyui_dialog_frame")

    dialog_frame:SetScript("OnMouseDown", function(self) self:StartMoving() end)
    dialog_frame:SetScript("OnMouseUp", function(self) self:StopMovingOrSizing() end)
    dialog_frame:SetMovable(true)
    dialog_frame:SetClampedToScreen(true)

    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 }
    }

    dialog_frame:SetBackdrop(backdropInfo)
    dialog_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)

    -- Title text
    dialog_frame.title = dialog_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    dialog_frame.title:SetPoint("TOP", dialog_frame, "TOP", 0, -10)
    dialog_frame.title:SetFont(addon:GetFont(), addon:GetFontSize(1.375))
    addon:RegisterFontString(dialog_frame.title, 1.375)
    dialog_frame.title:SetTextColor(1, 1, 1)

    -- Instruction text
    dialog_frame.instruction = dialog_frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    dialog_frame.instruction:SetPoint("TOP", dialog_frame.title, "BOTTOM", 0, -20)
    dialog_frame.instruction:SetWidth(dialog_frame:GetWidth() - 20)
    dialog_frame.instruction:SetFont(addon:GetFont(), addon:GetFontSize(0.875))
    addon:RegisterFontString(dialog_frame.instruction, 0.875)
    dialog_frame.instruction:SetTextColor(1, 1, 1)

    -- Function to update title and instructions dynamically
    local function update_dialog_content()
        local device_name = addon.active_control_tab:sub(1, 1):upper() .. addon.active_control_tab:sub(2)
        local instructions = ""

        -- Add instructions for all device types
        instructions = instructions ..
            "- Hover over a button and press a key to bind it.\n" ..
            "- Drag keys with the left mouse button.\n" ..
            "- Remove keys by holding Shift and left-clicking.\n"

        -- Update title and instruction text
        dialog_frame.title:SetText(string.format("Edit %s Layout", device_name))
        dialog_frame.instruction:SetText(instructions)

        -- Ensure the instruction text is left-aligned
        dialog_frame.instruction:SetJustifyH("LEFT")
        dialog_frame.instruction:SetJustifyV("TOP")
    end

    -- Update content on show
    dialog_frame:SetScript("OnShow", update_dialog_content)

    -- Update content immediately for the first load
    update_dialog_content()

    local button_width = dialog_frame:GetWidth() / 2 - 30

    -- Save button
    dialog_frame.save_button = addon:CreateStyledButton(dialog_frame, {
        width = button_width,
        height = 30,
        label = "Save",
        textureHeight = 46,
        point = { "BOTTOMRIGHT", dialog_frame, "BOTTOM", -10, 20 },
    })

    dialog_frame.save_button:SetScript("OnClick", function()
        -- Close the edit dialog and open the name input dialog
        dialog_frame:Hide()

        if not addon.name_input_dialog then
            addon:create_name_input_dialog()
        end

        addon.name_input_dialog:Show()

        if addon.active_control_tab == "keyboard" then
            addon.keyboard_locked = true
        elseif addon.active_control_tab == "mouse" then
            addon.mouse_locked = true
        elseif addon.active_control_tab == "controller" then
            addon.controller_locked = true
        end
        -- The key still under the pointer gets no OnLeave; stop it taking key input now.
        addon:ReleaseKeyCapture()

    end)

    -- Cancel button
    dialog_frame.cancel_button = addon:CreateStyledButton(dialog_frame, {
        width = button_width,
        height = 30,
        label = "Cancel",
        textureHeight = 46,
        point = { "BOTTOMLEFT", dialog_frame, "BOTTOM", 10, 20 },
    })

    dialog_frame.cancel_button:SetScript("OnClick", function()
        dialog_frame:Hide()

        -- Call the discard changes function
        if addon.active_control_tab == "keyboard" then
            addon:discard_keyboard_changes()
        elseif addon.active_control_tab == "mouse" then
            addon:discard_mouse_changes()
        elseif addon.active_control_tab == "controller" then
            addon:discard_controller_changes()
        end

        if addon.controls_frame then
            addon.controls_frame:Show()
            addon:show_controls_button_highlight()
        end
    end)

    addon.edit_layout_dialog = dialog_frame
end

-- ============================================================================
-- Edit resume prompt
-- ============================================================================
-- Shown when KeyUI comes back from a suspension (addon:ResumeNow in Core.lua) with a
-- layout edit still going on: the moved and removed keys are back on screen as the
-- player left them, and this asks whether to go on or to discard them.
--
-- KeyUI's own frame, not a StaticPopup: the client calls a StaticPopup's OnCancel for
-- ESC, for a timeout and when another popup takes its place, so "Discard" could happen
-- without a click. Here nothing is discarded unless the Discard button is clicked; the
-- frame is not in UISpecialFrames, and ESC leaves it alone.
--
-- While it is up the keys take no key input and cannot be dragged
-- (addon:IsEditResumePending), although their device is still unlocked.

function addon:IsEditResumePending()
    return addon.edit_resume_prompt ~= nil and addon.edit_resume_prompt:IsShown()
end

function addon:HideEditResumePrompt()
    if addon.edit_resume_prompt then
        addon.edit_resume_prompt:Hide()
    end
end

-- "Resume Editing": back to where the edit was -- the Edit Layout dialog while the device
-- is unlocked, the name dialog (with the name typed so far) once Save had been clicked.
local function resume_layout_edit()
    addon:HideEditResumePrompt()
    local device = addon:GetEditedDevice()
    -- Nothing to go back to with KeyUI closed: the dialogs work on the keys on screen.
    if not device or not addon.open then
        return
    end
    addon.active_control_tab = device

    if addon[device .. "_locked"] == false then
        if not addon.edit_layout_dialog then
            addon:create_edit_layout_dialog()
        end
        addon.edit_layout_dialog:Show()
    else
        if not addon.name_input_dialog then
            addon:create_name_input_dialog()
        end
        -- The dialog empties its input box whenever it is shown.
        local input_box = addon.name_input_dialog.input_box
        local name = input_box:GetText()
        addon.name_input_dialog:Show()
        input_box:SetText(name or "")
    end
end

-- "Discard": as Cancel in the Edit Layout dialog, for whichever device was being edited.
local function discard_layout_edit()
    addon:HideEditResumePrompt()
    addon:DiscardLayoutEdits()
    if addon.open and addon.controls_frame then
        addon.controls_frame:Show()
        addon:show_controls_button_highlight()
    end
end

-- `devices`: the device frames KeyUI comes back with ({ keyboard =, mouse =, controller = }),
-- remembered in case it is closed again before the question is answered.
function addon:ShowEditResumePrompt(devices)
    addon.edit_resume_devices = devices
    local prompt = addon.edit_resume_prompt
    if not prompt then
        prompt = CreateFrame("Frame", "keyui_edit_resume_frame", UIParent, "BackdropTemplate")
        prompt:SetSize(380, 150)
        prompt:SetPoint("TOP", UIParent, "TOP", 0, -50)
        prompt:SetFrameStrata("DIALOG")
        prompt:EnableMouse(true)
        prompt:SetScript("OnMouseDown", function(self) self:StartMoving() end)
        prompt:SetScript("OnMouseUp", function(self) self:StopMovingOrSizing() end)
        prompt:SetMovable(true)
        prompt:SetClampedToScreen(true)

        prompt:SetBackdrop({
            bgFile = "Interface/Tooltips/UI-Tooltip-Background",
            edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
            tile = true,
            tileSize = 8,
            edgeSize = 14,
            insets = { left = 4, right = 4, top = 4, bottom = 4 }
        })
        prompt:SetBackdropColor(0.08, 0.08, 0.08, 1)

        prompt.title = prompt:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        prompt.title:SetPoint("TOP", prompt, "TOP", 0, -10)
        prompt.title:SetFont(addon:GetFont(), addon:GetFontSize(1.375))
        addon:RegisterFontString(prompt.title, 1.375)
        prompt.title:SetTextColor(1, 1, 1)
        prompt.title:SetText("Layout Edit Interrupted")

        prompt.instruction = prompt:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        prompt.instruction:SetPoint("TOP", prompt.title, "BOTTOM", 0, -14)
        prompt.instruction:SetWidth(340)
        prompt.instruction:SetFont(addon:GetFont(), addon:GetFontSize(1.0))
        addon:RegisterFontString(prompt.instruction, 1.0)
        prompt.instruction:SetTextColor(1, 1, 1)
        prompt.instruction:SetText("KeyUI was hidden while you were editing a layout. Your changes are still here.")

        local button_width = prompt:GetWidth() / 2 - 30

        prompt.resume_button = addon:CreateStyledButton(prompt, {
            width = button_width,
            height = 30,
            label = "Resume Editing",
            textureHeight = 46,
            point = { "BOTTOMRIGHT", prompt, "BOTTOM", -10, 20 },
        })
        prompt.resume_button:SetScript("OnClick", resume_layout_edit)

        prompt.discard_button = addon:CreateStyledButton(prompt, {
            width = button_width,
            height = 30,
            label = "Discard",
            textureHeight = 46,
            point = { "BOTTOMLEFT", prompt, "BOTTOM", 10, 20 },
        })
        prompt.discard_button:SetScript("OnClick", discard_layout_edit)

        addon.edit_resume_prompt = prompt
    end
    prompt:Show()
end

-- Helper function to toggle visibility of tab button textures
function addon:toggle_control_tab_button(button, showInactive)
    if not has_tab_textures(button) then
        return
    end

    if showInactive then
        button.LeftActive:Hide()
        button.MiddleActive:Hide()
        button.RightActive:Hide()
        button.Left:Show()
        button.Middle:Show()
        button.Right:Show()
    else
        button.LeftActive:Show()
        button.MiddleActive:Show()
        button.RightActive:Show()
        button.Left:Hide()
        button.Middle:Hide()
        button.Right:Hide()
        if button.LeftHighlight then
            button.LeftHighlight:Hide()
        end
        if button.MiddleHighlight then
            button.MiddleHighlight:Hide()
        end
        if button.RightHighlight then
            button.RightHighlight:Hide()
        end
    end
end

-- Helper function to toggle highlight of controls tab buttons, excluding the caller
function addon:show_controls_button_highlight(excluded_frame)
    local frames = {addon.keyboard_frame, addon.mouse_image, addon.controller_frame}

    for _, frame in ipairs(frames) do
        if frame and frame.controls_button and frame ~= excluded_frame then
            if not frame._buttons_faded then
                frame.controls_button:SetAlpha(1)
            end
            if has_tab_textures(frame.controls_button) then
                frame.controls_button.LeftActive:Show()
                frame.controls_button.MiddleActive:Show()
                frame.controls_button.RightActive:Show()
                frame.controls_button.Left:Hide()
                frame.controls_button.Middle:Hide()
                frame.controls_button.Right:Hide()
            end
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
            if has_tab_textures(frame.controls_button) then
                frame.controls_button.LeftActive:Hide()
                frame.controls_button.MiddleActive:Hide()
                frame.controls_button.RightActive:Hide()
                frame.controls_button.Left:Show()
                frame.controls_button.Middle:Show()
                frame.controls_button.Right:Show()
            end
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
        -- Reset all buttons to inactive
        addon:toggle_control_tab_button(addon.controls_frame.keyboard_button, true)
        addon:toggle_control_tab_button(addon.controls_frame.mouse_button, true)
        addon:toggle_control_tab_button(addon.controls_frame.controller_button, true)

        -- Show active textures for the current tab
        if addon.active_control_tab == "keyboard" then
            addon:toggle_control_tab_button(addon.controls_frame.keyboard_button, false)
        elseif addon.active_control_tab == "mouse" then
            addon:toggle_control_tab_button(addon.controls_frame.mouse_button, false)
        elseif addon.active_control_tab == "controller" then
            addon:toggle_control_tab_button(addon.controls_frame.controller_button, false)
        end

        -- Function to handle layout selection based on the active control tab
        addon:switch_layout_selector()
    end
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
    if keyui_settings.show_keyboard == true then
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
    if keyui_settings.show_mouse == true then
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
    if keyui_settings.show_controller == true then
        controls_frame.controller_button:ClearAllPoints() -- Reset previous points
        controls_frame.controller_button:Show()
        if not previous_button then
            controls_frame.controller_button:SetPoint("TOPLEFT", controls_frame, "BOTTOMLEFT", 8, 0)
        else
            controls_frame.controller_button:SetPoint("BOTTOMLEFT", previous_button, "BOTTOMRIGHT", 8, 0)
        end
    end
end

-- Function to handle layout deletion based on the active control tab
function addon:confirm_delete_layout(name)
    StaticPopupDialogs["KEYUI_LAYOUT_CONFIRM_DELETE"] = {
        -- The client formats this text (SetFormattedText), so the name goes in as an
        -- argument: a "%" in a layout name would otherwise raise.
        text = "Are you sure you want to delete the layout '%s'?",
        button1 = "Yes",
        button2 = "No",
        OnAccept = function()
            local function delete_layout(layout_type, discard_function, edited_table, current_table, selector, update_function)
                discard_function()

                -- Remove the selected layout
                edited_table[name] = nil
                print("KeyUI: Deleted the " .. layout_type .. " layout '" .. name .. "'.")

                -- Check if the deleted layout is the currently active one
                local current_layout_name = next(current_table)
                if name == current_layout_name then
                    wipe(current_table)

                    if selector then
                        selector:SetDefaultText("Select Layout")
                        selector:Hide()
                        selector:Show()
                    end

                    if update_function then
                        update_function()
                    end
                end
            end

            -- Determine the active control tab and proceed with deletion
            if addon.active_control_tab == "keyboard" then
                delete_layout(
                    "keyboard",
                    addon.discard_keyboard_changes,
                    keyui_settings.layout_edited_keyboard,
                    keyui_settings.layout_current_keyboard,
                    addon.keyboard_selector,
                    addon.refresh_layouts
                )
            elseif addon.active_control_tab == "mouse" then
                delete_layout(
                    "mouse",
                    addon.discard_mouse_changes,
                    keyui_settings.layout_edited_mouse,
                    keyui_settings.layout_current_mouse,
                    addon.mouse_selector,
                    addon.refresh_layouts
                )
            elseif addon.active_control_tab == "controller" then
                delete_layout(
                    "controller",
                    addon.discard_controller_changes,
                    keyui_settings.layout_edited_controller,
                    keyui_settings.layout_current_controller,
                    addon.controller_selector,
                    function()
                        addon.controller_system = nil
                        addon:update_controller_image()
                        addon:refresh_layouts()
                    end
                )
            end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3, -- Avoids conflicts with other popups
    }
    StaticPopup_Show("KEYUI_LAYOUT_CONFIRM_DELETE", name)
end

-- Function to handle layout selection based on the active control tab
function addon:switch_layout_selector()
    -- Hide both the keyboard and mouse selectors before showing the correct one
    if addon.keyboard_selector then
        addon.keyboard_selector:Hide()
    end

    if addon.mouse_selector then
        addon.mouse_selector:Hide()
    end

    if addon.controller_selector then
        addon.controller_selector:Hide()
    end

    local second_Setpoint = addon.controls_frame:GetWidth() * (1 / 4.5)

    -- Check if the active control tab is "keyboard"
    if addon.active_control_tab == "keyboard" then
        -- Create the keyboard layout selector if it doesn't exist yet
        if not addon.keyboard_selector then
            addon:keyboard_layout_selector()  -- Call the function to create it
        end

        -- Set the position of the keyboard selector UI element
        addon.keyboard_selector:SetPoint("LEFT", addon.controls_frame, "TOPLEFT", second_Setpoint, -40)

        -- Show the keyboard layout selector
        addon.keyboard_selector:Show()

    -- Check if the active control tab is "mouse"
    elseif addon.active_control_tab == "mouse" then
        -- Create the mouse layout selector if it doesn't exist yet
        if not addon.mouse_selector then
            addon:mouse_layout_selector()  -- Call the function to create it
        end

        -- Set the position of the mouse selector UI element
        addon.mouse_selector:SetPoint("LEFT", addon.controls_frame, "TOPLEFT", second_Setpoint, -40)

        -- Show the mouse layout selector
        addon.mouse_selector:Show()

    -- Check if the active control tab is "controller"
    elseif addon.active_control_tab == "controller" then
        -- Create the controller layout selector if it doesn't exist yet
        if not addon.controller_selector then
            addon:controller_layout_selector()  -- Call the function to create it
        end

        -- Set the position of the controller selector UI element
        addon.controller_selector:SetPoint("LEFT", addon.controls_frame, "TOPLEFT", second_Setpoint, -40)

        -- Show the controller layout selector
        addon.controller_selector:Show()

    end
end

function addon:keyboard_layout_selector()
    -- Create the dropdown button frame
    local keyboard_selector = CreateFrame("DropdownButton", nil, addon.controls_frame, "WowStyle1DropdownTemplate")
    addon.keyboard_selector = keyboard_selector

    keyboard_selector:SetHeight(28)
    keyboard_selector:SetWidth(190)

    -- Order of keyboard layout categories
    local category_order = { "ISO", "ANSI", "DVORAK", "Razer", "Logitech", "Azeron", "ZSA", "MoErgo" }
    local board_categories = {
        ["ISO"] = {
            ["QWERTZ"] = { "QWERTZ_100%", "QWERTZ_96%", "QWERTZ_80%", "QWERTZ_75%", "QWERTZ_60%", "QWERTZ_1800", "QWERTZ_HALF", "QWERTZ_PRIMARY" },
            ["AZERTY"] = { "AZERTY_100%", "AZERTY_96%", "AZERTY_80%", "AZERTY_75%", "AZERTY_60%", "AZERTY_1800", "AZERTY_HALF", "AZERTY_PRIMARY" },
        },
        ["ANSI"] = {
            ["QWERTY"] = { "QWERTY_100%", "QWERTY_96%", "QWERTY_80%", "QWERTY_75%", "QWERTY_60%", "QWERTY_1800", "QWERTY_HALF", "QWERTY_PRIMARY" },
        },
        ["DVORAK"] = {
            ["Standard"] = { "DVORAK_100%", "DVORAK_PRIMARY" },
            ["Right Hand"] = { "DVORAK_RIGHT_100%", "DVORAK_RIGHT_PRIMARY" },
            ["Left Hand"] = { "DVORAK_LEFT_100%", "DVORAK_LEFT_PRIMARY" },
        },
        ["Razer"] = { "Tartarus_v1", "Tartarus_v2" },
        ["Logitech"] = { "G13" },
        ["Azeron"] = {
            ["Cyborg"] = {
                ["Left"]  = { "Cyborg_Left" },
                ["Right"] = { "Cyborg_Right" },
            },
            ["Cyborg II"] = {
                ["Left"]  = { "Cyborg_II_Left" },
                ["Right"] = { "Cyborg_II_Right" },
            },
            ["Keyzen"] = {
                ["Left"]  = { "Keyzen_Left" },
                ["Right"] = { "Keyzen_Right" },
            },
            ["Cyro"] = {
                ["Left"]  = { "Cyro_Left" },
                ["Right"] = { "Cyro_Right" },
            },
        },
        ["ZSA"] = { "Moonlander_MK_I" },
        ["MoErgo"] = { "Glove_80" },
    }

    -- Mapping table for user-friendly names
    local layout_display_names = {
        ["QWERTZ_100%"] = "QWERTZ 100%",
        ["QWERTZ_96%"] = "QWERTZ 96%",
        ["QWERTZ_80%"] = "QWERTZ 80%",
        ["QWERTZ_75%"] = "QWERTZ 75%",
        ["QWERTZ_60%"] = "QWERTZ 60%",
        ["QWERTZ_1800"] = "QWERTZ 1800",
        ["QWERTZ_HALF"] = "QWERTZ Half",
        ["QWERTZ_PRIMARY"] = "QWERTZ Primary",

        ["AZERTY_100%"] = "AZERTY 100%",
        ["AZERTY_96%"] = "AZERTY 96%",
        ["AZERTY_80%"] = "AZERTY 80%",
        ["AZERTY_75%"] = "AZERTY 75%",
        ["AZERTY_60%"] = "AZERTY 60%",
        ["AZERTY_1800"] = "AZERTY 1800",
        ["AZERTY_HALF"] = "AZERTY Half",
        ["AZERTY_PRIMARY"] = "AZERTY Primary",

        ["QWERTY_100%"] = "QWERTY 100%",
        ["QWERTY_96%"] = "QWERTY 96%",
        ["QWERTY_80%"] = "QWERTY 80%",
        ["QWERTY_75%"] = "QWERTY 75%",
        ["QWERTY_60%"] = "QWERTY 60%",
        ["QWERTY_1800"] = "QWERTY 1800",
        ["QWERTY_HALF"] = "QWERTY Half",
        ["QWERTY_PRIMARY"] = "QWERTY Primary",

        ["DVORAK_100%"] = "DVORAK 100%",
        ["DVORAK_PRIMARY"] = "DVORAK Primary",
        ["DVORAK_RIGHT_100%"] = "DVORAK 100%",
        ["DVORAK_RIGHT_PRIMARY"] = "DVORAK Primary",
        ["DVORAK_LEFT_100%"] = "DVORAK 100%",
        ["DVORAK_LEFT_PRIMARY"] = "DVORAK Primary",

        ["Tartarus_v1"] = "Tartarus v1",
        ["Tartarus_v2"] = "Tartarus v2",

        ["Cyborg_Left"] = "Cyborg (Left)",
        ["Cyborg_Right"] = "Cyborg (Right)",
        ["Cyborg_II_Left"] = "Cyborg II (Left)",
        ["Cyborg_II_Right"] = "Cyborg II (Right)",
        ["Keyzen_Left"] = "Keyzen (Left)",
        ["Keyzen_Right"] = "Keyzen (Right)",
        ["Cyro_Left"] = "Cyro (Left)",
        ["Cyro_Right"] = "Cyro (Right)",

        ["Moonlander_MK_I"] = "Moonlander Mark I",

        ["Glove_80"] = "Glove 80",

        ["G13"] = "G13",
    }

    -- Function to retrieve the user-friendly name
    local function get_display_name(internal_name)
        return layout_display_names[internal_name] or internal_name
    end

    -- Explicit order for Azeron
    local azeron_order = { "Cyborg", "Cyborg II", "Keyzen", "Cyro" }

    -- Recursive function to add layouts to dropdown
    local function add_layouts_to_dropdown(parentButton, layouts, parentCategory)
        local keys = {}
        for k in pairs(layouts) do table.insert(keys, k) end

        -- Special sorting for Azeron
        if parentCategory == "Azeron" then
            keys = azeron_order
        else
            table.sort(keys)  -- Alphabetical sort
        end

        for _, name in ipairs(keys) do
            local value = layouts[name]
            if type(value) == "table" then
                -- Check if it is a leaf level
                local isLeaf = true
                for _, v in pairs(value) do
                    if type(v) == "table" then
                        isLeaf = false
                        break
                    end
                end

                local submenu = parentButton:CreateButton(name)
                if isLeaf then
                    -- Leaf level: add layouts
                    for _, layout in ipairs(value) do
                        local display_name = get_display_name(layout)
                        submenu:CreateButton(display_name, function()
                            addon:select_keyboard_layout(layout)
                            keyboard_selector:SetDefaultText(display_name)
                        end)
                    end
                else
                    -- Deeper level -> recursive call
                    add_layouts_to_dropdown(submenu, value, nil)
                end
            else
                -- Single string -> create button directly
                local display_name = get_display_name(value)
                parentButton:CreateButton(display_name, function()
                    addon:select_keyboard_layout(value)
                    keyboard_selector:SetDefaultText(display_name)
                end)
            end
        end
    end

    local active_keyboard_board = next(keyui_settings.layout_current_keyboard)

    -- Check if active_keyboard_board contains a valid value and set the default text
    if active_keyboard_board then
        keyboard_selector:SetDefaultText(get_display_name(active_keyboard_board))
    else
        keyboard_selector:SetDefaultText("Select Layout")
    end

    -- Dropdown menu setup function with user-friendly names
    local function keyboard_layout_selector_initialize(dropdown, rootDescription)

        -- Create title
        rootDescription:CreateTitle("Default Layouts")

        -- Add standard layouts by category
        for _, category in ipairs(category_order) do
            local layouts = board_categories[category]

            if type(layouts) == "table" then
                -- Create the main category button
                local categoryButton = rootDescription:CreateButton(category)

                -- Add subfolders/layouts recursively
                add_layouts_to_dropdown(categoryButton, layouts, category)
            end
        end

        -- Create divider
        rootDescription:CreateDivider()

        -- Create title for custom layouts
        rootDescription:CreateTitle("Custom Layouts")

        -- Add custom layouts
        if type(keyui_settings.layout_edited_keyboard) == "table" then
            for name, layout in pairs(keyui_settings.layout_edited_keyboard) do
                local layout_name = name
                local layout_data = layout
                local display_name = get_display_name(layout_name)

                local layoutButton = rootDescription:CreateButton(display_name, function()
                    addon:select_custom_keyboard_layout(layout_name, layout_data)
                    keyboard_selector:SetDefaultText(display_name)
                end)

                layoutButton:DeactivateSubmenu()
                layoutButton:CreateButton("Copy Layout", function()
                    addon:ShowLayoutCopyPopup("keyboard", layout_name)
                end)

                layoutButton:CreateButton("Rename Layout", function()
                    addon:ShowLayoutRenamePopup("keyboard", layout_name)
                end)

                layoutButton:CreateButton("Export Layout", function()
                    addon:ShowLayoutExportPopup("keyboard", layout_name, layout_data)
                end)

                layoutButton:AddInitializer(function(button, description, menu)
                    local gearButton = MenuTemplates.AttachAutoHideGearButton(button)
                    SetUtilityButtonTooltip(gearButton, "Layout options", "Open submenu to copy or rename this layout.")
                    gearButton:SetPoint("RIGHT", button, "RIGHT", -4, 0)
                    SetUtilityButtonClick(gearButton, function()
                        description:ForceOpenSubmenu()
                    end)

                    local delete_button = MenuTemplates.AttachAutoHideCancelButton(button)
                    SetUtilityButtonTooltip(delete_button, "Delete layout", "Remove this custom layout.")
                    delete_button:SetPoint("RIGHT", gearButton, "LEFT", -4, 0)
                    SetUtilityButtonClick(delete_button, function()
                        addon:confirm_delete_layout(layout_name)
                        menu:Close()
                    end)
                end)
            end
        end

        rootDescription:CreateDivider()
        rootDescription:CreateButton("Import Layout", function()
            addon:ShowLayoutImportPopup("keyboard")
        end)
    end

    -- Initialize the dropdown menu
    keyboard_selector:SetupMenu(keyboard_layout_selector_initialize)

    return keyboard_selector
end

function addon:select_keyboard_layout(layout)
    -- Discard Keyboard Editor Changes
    if addon.keyboard_locked == false or addon.keys_keyboard_edited == true then
        addon:discard_keyboard_changes()
    end

    keyui_settings.key_bind_settings_keyboard.currentboard = layout
    wipe(keyui_settings.layout_current_keyboard)
    keyui_settings.layout_current_keyboard[layout] = addon.default_keyboard_layouts[layout]
    addon:refresh_layouts()
end

function addon:select_custom_keyboard_layout(name, layout)
    -- Logik zur Auswahl eines benutzerdefinierten Layouts
    if not addon.keyboard_locked or addon.keys_keyboard_edited then
        addon:discard_keyboard_changes()
    end
    -- Same bookkeeping as the default-layout selector; RenameLayout follows currentboard.
    keyui_settings.key_bind_settings_keyboard.currentboard = name
    wipe(keyui_settings.layout_current_keyboard)
    keyui_settings.layout_current_keyboard[name] = layout
    addon:refresh_layouts()
end

function addon:mouse_layout_selector()
    -- Create the dropdown button frame
    local mouse_selector = CreateFrame("DropdownButton", nil, addon.controls_frame, "WowStyle1DropdownTemplate")
    addon.mouse_selector = mouse_selector

    mouse_selector:SetHeight(28)
    mouse_selector:SetWidth(190)

    -- Order of layouts
    local category_order = { "Layout_2+4x3", "Layout_4x3", "Layout_3x3", "Layout_3x2", "Layout_1+2x2", "Layout_2x2", "Layout_2x1", "Layout_Circle" }

    -- Mapping table for user-friendly names
    local layout_display_names = {
        ["Layout_2+4x3"] = "14 Buttons",
        ["Layout_4x3"] = "12 Buttons",
        ["Layout_3x3"] = "9 Buttons",
        ["Layout_3x2"] = "6 Buttons",
        ["Layout_1+2x2"] = "5 Buttons",
        ["Layout_2x2"] = "4 Buttons",
        ["Layout_2x1"] = "3 Buttons",
        ["Layout_Circle"] = "Circle",
    }

    -- Function to get the user-friendly name
    local function get_display_name(internal_name)
        return layout_display_names[internal_name] or internal_name
    end

    local active_mouse_board = next(keyui_settings.layout_current_mouse)

    -- Check if active_mouse_board contains a valid value and set the default text
    if active_mouse_board then
        mouse_selector:SetDefaultText(get_display_name(active_mouse_board))
    else
        mouse_selector:SetDefaultText("Select Layout")
    end

    -- Dropdown menu setup function
    local function mouse_layout_selector_initialize(dropdown, rootDescription)

        -- Create title
        rootDescription:CreateTitle("Default Layouts")

        for _, layout in ipairs(category_order) do
            local display_name = get_display_name(layout)  -- Get user-friendly name
            rootDescription:CreateButton(display_name, function()
                addon:select_mouse_layout(layout)  -- Select the layout
                mouse_selector:SetDefaultText(display_name)
            end)
        end

        -- Create Divider
        rootDescription:CreateDivider()

        -- Create title
        rootDescription:CreateTitle("Custom Layouts")

        -- Add custom layouts
        if type(keyui_settings.layout_edited_mouse) == "table" then
            for name, layout in pairs(keyui_settings.layout_edited_mouse) do
                local layout_name = name
                local layout_data = layout
                local display_name = get_display_name(layout_name)

                local layoutButton = rootDescription:CreateButton(display_name, function()
                    addon:select_custom_mouse_layout(layout_name, layout_data)
                    mouse_selector:SetDefaultText(display_name)
                end)

                layoutButton:DeactivateSubmenu()
                layoutButton:CreateButton("Copy Layout", function()
                    addon:ShowLayoutCopyPopup("mouse", layout_name)
                end)

                layoutButton:CreateButton("Rename Layout", function()
                    addon:ShowLayoutRenamePopup("mouse", layout_name)
                end)

                layoutButton:CreateButton("Export Layout", function()
                    addon:ShowLayoutExportPopup("mouse", layout_name, layout_data)
                end)

                layoutButton:AddInitializer(function(button, description, menu)
                    local gearButton = MenuTemplates.AttachAutoHideGearButton(button)
                    SetUtilityButtonTooltip(gearButton, "Layout options", "Open submenu to copy or rename this layout.")
                    gearButton:SetPoint("RIGHT", button, "RIGHT", -4, 0)
                    SetUtilityButtonClick(gearButton, function()
                        description:ForceOpenSubmenu()
                    end)

                    local delete_button = MenuTemplates.AttachAutoHideCancelButton(button)
                    SetUtilityButtonTooltip(delete_button, "Delete layout", "Remove this custom layout.")
                    delete_button:SetPoint("RIGHT", gearButton, "LEFT", -4, 0)
                    SetUtilityButtonClick(delete_button, function()
                        addon:confirm_delete_layout(layout_name)
                        menu:Close()
                    end)
                end)
            end
        end

        rootDescription:CreateDivider()
        rootDescription:CreateButton("Import Layout", function()
            addon:ShowLayoutImportPopup("mouse")
        end)
    end

    -- Initialize the dropdown menu
    mouse_selector:SetupMenu(mouse_layout_selector_initialize)

    return mouse_selector
end

function addon:select_mouse_layout(layout)
    -- Discard mouse Editor Changes
    if addon.mouse_locked == false or addon.keys_mouse_edited == true then
        addon:discard_mouse_changes()
    end

    keyui_settings.key_bind_settings_mouse.currentboard = layout
    wipe(keyui_settings.layout_current_mouse)
    keyui_settings.layout_current_mouse[layout] = addon.default_mouse_layouts[layout]
    addon:refresh_layouts()
end

function addon:select_custom_mouse_layout(name, layout)
    -- Logik zur Auswahl eines benutzerdefinierten Layouts
    if not addon.mouse_locked or addon.keys_mouse_edited then
        addon:discard_mouse_changes()
    end
    -- Same bookkeeping as the default-layout selector; RenameLayout follows currentboard.
    keyui_settings.key_bind_settings_mouse.currentboard = name
    wipe(keyui_settings.layout_current_mouse)
    keyui_settings.layout_current_mouse[name] = layout
    addon:refresh_layouts()
end

function addon:controller_layout_selector()
    -- Create the dropdown button frame
    local controller_selector = CreateFrame("DropdownButton", nil, addon.controls_frame, "WowStyle1DropdownTemplate")
    addon.controller_selector = controller_selector

    controller_selector:SetHeight(28)
    controller_selector:SetWidth(190)

    -- Order of layouts (including the layout type "xbox")
    local category_order = { "xbox", "ds4", "ds5", "deck" }

    -- Mapping table for user-friendly names
    local layout_display_names = {
        ["xbox"] = "Xbox",
        ["ds4"] = "Playstation 4",
        ["ds5"] = "Playstation 5",
        ["deck"] = "Steam Deck",
    }

    -- Function to get the user-friendly name
    local function get_display_name(internal_name)
        return layout_display_names[internal_name] or internal_name
    end

    local active_controller_board = next(keyui_settings.layout_current_controller)

    -- Check if active_controller_board contains a valid value and set the default text
    if active_controller_board then
        controller_selector:SetDefaultText(get_display_name(active_controller_board))
    else
        controller_selector:SetDefaultText("Select Layout")
    end

    -- Dropdown menu setup function
    local function controller_layout_selector_initialize(dropdown, rootDescription)

        -- Create title
        rootDescription:CreateTitle("Default Layouts")

        for _, layout in ipairs(category_order) do
            local display_name = get_display_name(layout)  -- Get user-friendly name
            rootDescription:CreateButton(display_name, function()
                addon:select_controller_layout(layout)  -- Select the layout
                controller_selector:SetDefaultText(display_name)
            end)
        end

        -- Create Divider
        rootDescription:CreateDivider()

        -- Create title
        rootDescription:CreateTitle("Custom Layouts")

        -- Add custom layouts
        if type(keyui_settings.layout_edited_controller) == "table" then
            for name, layout in pairs(keyui_settings.layout_edited_controller) do
                if layout.layout_type then
                    local layout_name = name
                    local layout_data = layout
                    local display_name = get_display_name(layout_name)

                    local layoutButton = rootDescription:CreateButton(display_name, function()
                        addon:select_custom_controller_layout(layout_name, layout_data)
                        controller_selector:SetDefaultText(display_name)
                    end)

                    layoutButton:DeactivateSubmenu()
                    layoutButton:CreateButton("Copy Layout", function()
                        addon:ShowLayoutCopyPopup("controller", layout_name)
                    end)

                    layoutButton:CreateButton("Rename Layout", function()
                        addon:ShowLayoutRenamePopup("controller", layout_name)
                    end)

                    layoutButton:CreateButton("Export Layout", function()
                        addon:ShowLayoutExportPopup("controller", layout_name, layout_data)
                    end)

                    layoutButton:AddInitializer(function(button, description, menu)
                        local gearButton = MenuTemplates.AttachAutoHideGearButton(button)
                        SetUtilityButtonTooltip(gearButton, "Layout options", "Open submenu to copy or rename this layout.")
                        gearButton:SetPoint("RIGHT", button, "RIGHT", -4, 0)
                        SetUtilityButtonClick(gearButton, function()
                            description:ForceOpenSubmenu()
                        end)

                        local delete_button = MenuTemplates.AttachAutoHideCancelButton(button)
                        SetUtilityButtonTooltip(delete_button, "Delete layout", "Remove this custom layout.")
                        delete_button:SetPoint("RIGHT", gearButton, "LEFT", -4, 0)
                        SetUtilityButtonClick(delete_button, function()
                            addon:confirm_delete_layout(layout_name)
                            menu:Close()
                        end)
                    end)
                end
            end
        end

        rootDescription:CreateDivider()
        rootDescription:CreateButton("Import Layout", function()
            addon:ShowLayoutImportPopup("controller")
        end)
    end

    -- Initialize the dropdown menu
    controller_selector:SetupMenu(controller_layout_selector_initialize)

    return controller_selector
end

function addon:select_controller_layout(layout)
    -- Discard controller Editor Changes
    if addon.controller_locked == false or addon.keys_controller_edited == true then
        addon:discard_controller_changes()
    end

    -- Set the controller system type based on the layout's type if it exists
    if addon.default_controller_layouts[layout] and addon.default_controller_layouts[layout].layout_type then
        addon.controller_system = addon.default_controller_layouts[layout].layout_type
        addon:update_controller_image()
    else
        addon.controller_system = nil
    end

    keyui_settings.key_bind_settings_controller.currentboard = layout
    wipe(keyui_settings.layout_current_controller)
    keyui_settings.layout_current_controller[layout] = addon.default_controller_layouts[layout]
    addon:refresh_layouts()
end

function addon:select_custom_controller_layout(name, layout)
    -- Logik zur Auswahl eines benutzerdefinierten Layouts
    if not addon.controller_locked or addon.keys_controller_edited then
        addon:discard_controller_changes()
    end

    -- Set the controller system type based on the layout's type if it exists
    if layout.layout_type then
        addon.controller_system = layout.layout_type
        addon:update_controller_image()
    else
        addon.controller_system = nil
    end

    -- Same bookkeeping as the default-layout selector; RenameLayout follows currentboard.
    keyui_settings.key_bind_settings_controller.currentboard = name
    wipe(keyui_settings.layout_current_controller)
    keyui_settings.layout_current_controller[name] = layout
    addon:refresh_layouts()
end
