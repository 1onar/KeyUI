local _, addon = ...

-- Use centralized version detection from VersionCompat.lua

function addon:create_mouse_image()
    local mouse_image = CreateFrame("Frame", "keyui_mouse_image", UIParent)
    addon.mouse_image = mouse_image

    -- Manage ESC key behavior based on the setting
    if keyui_settings.close_on_esc == true then
        tinsert(UISpecialFrames, "keyui_mouse_image")
    end

    mouse_image:SetWidth(260)
    mouse_image:SetHeight(382)
    mouse_image:Hide()

    addon:PlaceDeviceFrame("mouse")

    -- Enable dragging and movement (respects position lock; blocked in combat)
    mouse_image:SetScript("OnMouseDown", function(self)
        if not keyui_settings.position_locked and not InCombatLockdown() then
            addon:StartFrameDrag(self)
        end
    end)
    mouse_image:SetScript("OnMouseUp", function(self)
        -- A drag that combat interrupted was ended when the fight began.
        addon:StopFrameDrag(self)
    end)
    mouse_image:SetMovable(true)
    mouse_image:SetClampedToScreen(true)

    -- Set mouse texture
    mouse_image.Texture = mouse_image:CreateTexture()
    mouse_image.Texture:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Frame\\mouse.tga")
    mouse_image.Texture:SetPoint("CENTER", mouse_image, "CENTER", 0, 0)
    mouse_image.Texture:SetSize(390, 390)

    -- Create close button
    mouse_image.close_button = addon:CreateExitButton(mouse_image)
    mouse_image.close_button:SetPoint("TOPRIGHT", mouse_image, "TOPRIGHT", 0, 0)
    mouse_image.close_button:SetScript("OnClick", function(s)
        addon:DiscardLayoutChanges("mouse")
        if addon.controls_frame then
            addon.controls_frame:Hide()
        end
        addon:SafeHideFrame(mouse_image)
    end)

    -- Create edit mode glow border frame
    mouse_image.edit_frame = addon:CreateGlowFrame(mouse_image, {
        point = { "RIGHT", mouse_image, "RIGHT" },
        width = 500,
        height = mouse_image:GetHeight(),
    })


    -- Closing (discarding edits) and showing are handled by the hooks in
    -- addon:GetDeviceFrame and on_frame_hide (Core.lua).

    -- Create arrow-up button for toggle menu (left of close button)
    mouse_image.menu_button = addon:CreateArrowUpButton(mouse_image)
    mouse_image.menu_button:SetPoint("TOPRIGHT", mouse_image.close_button, "TOPLEFT", -2, 0)

    -- Open context menu above the button
    mouse_image.menu_button:SetScript("OnClick", function(self)
        addon:OpenFrameMenu(self, mouse_image, function(_, rootDescription)
            addon:BuildFrameMenu(rootDescription, "show_mouse_graphic", "Show or hide the mouse graphic")

            rootDescription:CreateDivider()

            rootDescription:CreateButton("Controls", function()
                addon:ToggleControlsFrame(mouse_image, "mouse")
            end)

            rootDescription:CreateButton("Options", function()
                addon:OpenSettings()
            end)
        end)
    end)

    -- Fade all tab buttons when mouse is not over the frame
    addon:SetupButtonFade(mouse_image)

    return mouse_image
end

function addon:create_mouse_frame()
    local mouse_frame = CreateFrame("Frame", "keyui_mouse_frame", addon.mouse_image)
    addon.mouse_frame = mouse_frame

    -- Manage ESC key behavior based on the setting
    if keyui_settings.close_on_esc == true then
        tinsert(UISpecialFrames, "keyui_mouse_frame")
    end

    mouse_frame:SetWidth(50)
    mouse_frame:SetHeight(50)
    mouse_frame:SetPoint("RIGHT", addon.mouse_image, "LEFT", 5, -25)
    mouse_frame:SetScale(1)
    mouse_frame:Hide()

    return mouse_frame
end

-- The keys on screen as the rows of a layout, for addon:SaveDeviceLayout.
function addon:capture_mouse_layout()
    local rows = {}

    for _, button in ipairs(addon.keys_mouse) do
        if button:IsVisible() then
            -- Save button properties: label, position, width, and height
            rows[#rows + 1] = {
                button.raw_key,                                                -- Button name
                floor(button:GetLeft() - addon.mouse_frame:GetLeft() + 0.5),   -- X position
                floor(button:GetTop() - addon.mouse_frame:GetTop() + 0.5),     -- Y position
                floor(button:GetWidth() + 0.5),                                -- Width
                floor(button:GetHeight() + 0.5)                                -- Height
            }
        end
    end

    return rows
end

function addon:generate_mouse_key_frames()
    local active_count = 0

    if addon.open == true and addon.mouse_frame then
        local layout_data = addon:GetCurrentLayout(keyui_settings.layout_current_mouse)

        for i = 1, layout_data and #layout_data or 0 do
            local button_data = layout_data[i]
            active_count = active_count + 1

            local button = addon:AcquireKeyButton("mouse", active_count)
            if not button then
                active_count = active_count - 1
                break
            end

            button:SetWidth(button_data[4] or 50)
            button:SetHeight(button_data[5] or 50)

            -- Set the mouse button's icon size
            local icon_width, icon_height = 44, 44
            button.icon:SetSize(icon_width, icon_height)

            -- If the button doesn't have an original icon size, set it
            if not button.original_icon_size then
                button.original_icon_size = { width = icon_width, height = icon_height }
            end

            addon.keys_mouse[active_count] = button
            button:ClearAllPoints()
            -- capture_mouse_layout stores the offset from the frame's left edge, so anchor
            -- from the left as well. TOPRIGHT only round-tripped while every button was
            -- exactly as wide as the frame.
            button:SetPoint("TOPLEFT", addon.mouse_frame, "TOPLEFT", button_data[2], button_data[3])
            button.raw_key = button_data[1]
            button:Show()
        end
    end

    -- Click-through is applied once by the caller (refresh_layouts), not once per device.
    addon:ReleaseUnusedKeyButtons("mouse", active_count, addon.keys_mouse)
end
