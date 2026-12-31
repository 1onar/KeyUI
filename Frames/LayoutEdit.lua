local _, addon = ...

-- Editing a layout: the Edit Layout dialog, the dialog that asks for the name, and the
-- question about an edit that a fight interrupted.

-- Define the function to show the Name Input dialog
function addon:create_name_input_dialog()

    -- Create the name input dialog frame
    local name_input_frame = CreateFrame("Frame", "keyui_name_input_frame", UIParent, "BackdropTemplate")
    name_input_frame:SetSize(350, 170)
    name_input_frame:SetPoint("TOP", UIParent, "TOP", 0, -50)
    name_input_frame:SetFrameStrata("DIALOG")

    -- Not in UISpecialFrames: see addon:HideLayoutEditDialogs.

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
        if addon.DEVICES[addon.active_control_tab] then
            saved = addon:SaveDeviceLayout(addon.active_control_tab, layout_name)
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

    -- Not in UISpecialFrames: see addon:HideLayoutEditDialogs.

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
        if addon.DEVICES[addon.active_control_tab] then
            addon:DiscardLayoutChanges(addon.active_control_tab)
        end

        if addon.controls_frame then
            addon.controls_frame:Show()
            addon:show_controls_button_highlight()
        end
    end)

    addon.edit_layout_dialog = dialog_frame
end

-- The Edit Layout and the name dialog go when the edit they belong to is discarded (the
-- discard_*_changes of the devices call this), so neither is left without the other.
-- ESC used to hide the two on its own, with "Close on ESC" off as well: the device then
-- stayed unlocked with no dialog to save or cancel. They are no longer in
-- UISpecialFrames; ESC closes KeyUI as a whole or not at all, and closing discards.
function addon:HideLayoutEditDialogs()
    if addon:GetEditedDevice() then
        return
    end
    if addon.name_input_dialog then
        addon.name_input_dialog:Hide()
    end
    if addon.edit_layout_dialog then
        addon.edit_layout_dialog:Hide()
    end
end

-- ============================================================================
-- Edit resume prompt
-- ============================================================================
-- Shown when KeyUI comes back from a suspension (addon:ResumeNow in Core/Combat.lua) with a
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

    if addon[addon.DEVICES[device].locked] == false then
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
