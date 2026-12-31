local _, addon = ...

-- Width of the controller frame, unless the picture of a controller family names its own.
addon.CONTROLLER_FRAME_WIDTH = 950

function addon:create_controller_frame()
    local controller_frame = CreateFrame("Frame", "keyui_controller_frame", UIParent, "BackdropTemplate")
    addon.controller_frame = controller_frame

    -- Manage ESC key behavior based on the setting
    if keyui_settings.close_on_esc == true then
        tinsert(UISpecialFrames, "keyui_controller_frame")
    end

    -- Set initial size and hide frame
    controller_frame:SetWidth(addon.CONTROLLER_FRAME_WIDTH)
    controller_frame:SetHeight(500)
    controller_frame:Hide()

    -- Configure backdrop with background and border
    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 2, right = 2, top = 2, bottom = 2 }
    }
    controller_frame:SetBackdrop(backdropInfo)
    controller_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)

    addon:PlaceDeviceFrame("controller")

    -- Enable dragging and movement (respects position lock)
    -- Not in combat: the frame parents secure buttons, as in Keyboard.lua and Mouse.lua.
    controller_frame:SetScript("OnMouseDown", function(self)
        if not keyui_settings.position_locked and not InCombatLockdown() then
            addon:StartFrameDrag(self)
        end
    end)
    controller_frame:SetScript("OnMouseUp", function(self)
        -- A drag that combat interrupted was ended when the fight began.
        addon:StopFrameDrag(self)
    end)
    controller_frame:SetMovable(true)
    controller_frame:SetClampedToScreen(true)

    -- Create edit mode glow border frame
    controller_frame.edit_frame = addon:CreateGlowFrame(controller_frame, {
        point = { "CENTER", controller_frame, "CENTER" },
        width = controller_frame:GetWidth(),
        height = controller_frame:GetHeight(),
    })

    -- Close, Controls and Options on top of the frame
    addon:CreateDeviceTopTabs(controller_frame, "controller")

    -- Closing (discarding edits) and showing are handled by the hooks in
    -- addon:GetDeviceFrame and on_frame_hide (Core.lua).

    -- Create toggle menu button (top-left)
    addon:CreateToggleMenuButton(controller_frame, "show_controller_background")

    -- Fade all tab buttons when mouse is not over the frame
    addon:SetupButtonFade(controller_frame)

    return controller_frame
end

-- Artwork per controller system: the controller body and its button lines, with anchors
-- relative to controller_frame, plus the frame size each one needs.
local CONTROLLER_ARTWORK = {
    xbox = {
        body  = { file = "xbox", point = { "BOTTOM", "BOTTOM", -1, 40 }, size = { 512, 512 } },
        lines = { file = "lines_xbox", offset = { -2, 0 }, size = { 1200, 600 } },
        height = 530,
    },
    ds4 = {
        body  = { file = "ds4", point = { "BOTTOM", "BOTTOM", -2, 0 }, size = { 512, 512 } },
        lines = { file = "lines_ds4", offset = { -2, 0 }, size = { 1200, 590 } },
        height = 516,
    },
    ds5 = {
        body  = { file = "ds5", point = { "BOTTOM", "BOTTOM", -3, 0 }, size = { 512, 512 } },
        lines = { file = "lines_ds5", offset = { -1, 0 }, size = { 1150, 590 } },
        height = 516,
        width = 920,
    },
    deck = {
        -- The deck has no line overlay yet (Media/Frame/Controller/lines_deck.blp is unused).
        body  = { file = "deck", point = { "CENTER", "CENTER", 0, 10 }, size = { 512, 512 } },
        height = 600,
        width = 920,
    },
}

local CONTROLLER_MEDIA = "Interface\\AddOns\\KeyUI\\Media\\Frame\\Controller\\"

-- Builds the controller artwork for addon.controller_system on a single, reused frame.
--
-- This used to create a new named frame on every call, and show_frames calls it on every
-- open: with no controller layout selected it returned nil, so the next open made yet
-- another one. WoW never frees frames, so each open leaked a frame (and, with ESC-close
-- on, another UISpecialFrames entry). Now there is one frame, its two textures are
-- re-pointed, and the frame is always returned.
function addon:create_controller_image()
    local controller_image = addon.controller_image
    if not controller_image then
        controller_image = CreateFrame("Frame", "keyui_controller_image", addon.controller_frame)
        controller_image.body = controller_image:CreateTexture(nil, "ARTWORK")
        controller_image.lines = controller_image:CreateTexture(nil, "OVERLAY")
        addon.controller_image = controller_image

        -- Add to UISpecialFrames to allow closing with ESC key if the setting permits
        if keyui_settings.close_on_esc == true then
            tinsert(UISpecialFrames, "keyui_controller_image")
        end
    end

    local artwork = CONTROLLER_ARTWORK[addon.controller_system]
    controller_image.shown_system = addon.controller_system

    local body, lines = controller_image.body, controller_image.lines
    body:Hide()
    lines:Hide()
    if not artwork then
        return controller_image
    end

    local frame = addon.controller_frame
    local point = artwork.body.point
    body:SetTexture(CONTROLLER_MEDIA .. artwork.body.file .. ".blp")
    body:ClearAllPoints()
    body:SetPoint(point[1], frame, point[2], point[3], point[4])
    body:SetSize(artwork.body.size[1], artwork.body.size[2])
    body:Show()

    if artwork.lines then
        lines:SetTexture(CONTROLLER_MEDIA .. artwork.lines.file .. ".blp")
        lines:ClearAllPoints()
        lines:SetPoint("CENTER", body, "CENTER", artwork.lines.offset[1], artwork.lines.offset[2])
        lines:SetSize(artwork.lines.size[1], artwork.lines.size[2])
        lines:Show()
    end

    frame:SetHeight(artwork.height)
    -- Every time: a picture without a width of its own (xbox, ds4) kept the 920 of a
    -- ds5 or deck layout shown before it.
    frame:SetWidth(artwork.width or addon.CONTROLLER_FRAME_WIDTH)
    frame.edit_frame:SetSize(frame:GetWidth(), frame:GetHeight())

    return controller_image
end

function addon:update_controller_image()
    -- Already showing this system: nothing to redo.
    local controller_image = addon.controller_image
    if controller_image and controller_image.shown_system == addon.controller_system then
        return
    end
    addon:create_controller_image()
end

-- Takes the controller family (picture and key glyphs) from the layout in use. Call
-- whenever layout_current_controller was replaced; nil for a layout that names none.
function addon:SyncControllerSystem()
    local layout = addon:GetCurrentLayout(keyui_settings.layout_current_controller)
    addon.controller_system = layout and layout.layout_type or nil
    -- Without the frame the picture is built when KeyUI opens.
    if addon.controller_frame then
        addon:update_controller_image()
    end
end

-- The keys on screen as the rows of a layout, for addon:SaveDeviceLayout. The layout
-- keeps the controller family it was made on.
function addon:capture_controller_layout()
    local rows = {}

    -- Get the center of the controller frame for relative X calculation
    local controller_center_x = addon.controller_frame:GetLeft() + (addon.controller_frame:GetWidth() / 2)
    local controller_bottom_y = addon.controller_frame:GetBottom()

    for _, button in ipairs(addon.keys_controller) do
        if button:IsVisible() then
            -- Save button properties: label, position, width, and height
            rows[#rows + 1] = {
                button.raw_key,                                                     -- Button name
                floor(button:GetCenter() - controller_center_x + 0.5),              -- X position relative to CENTER
                floor(button:GetBottom() - controller_bottom_y + 0.5),              -- Y position relative to BOTTOM
                floor(button:GetWidth() + 0.5),                                     -- Width
                floor(button:GetHeight() + 0.5)                                     -- Height
            }
        end
    end

    rows.layout_type = addon.controller_system or "generic"
    return rows
end

-- This function updates the controller layout by creating, positioning, and resizing button frames based on the current configuration.
function addon:generate_controller_key_frames()
    local active_count = 0

    if addon.open == true and addon.controller_frame then
        local layout_data = addon:GetCurrentLayout(keyui_settings.layout_current_controller)

        for i = 1, layout_data and #layout_data or 0 do
            local button_data = layout_data[i]
            active_count = active_count + 1

            local button = addon:AcquireKeyButton("controller", active_count)
            if not button then
                active_count = active_count - 1
                break
            end

            button:SetWidth(button_data[4] or 50)
            button:SetHeight(button_data[5] or 50)

            -- Set the controller button's icon size
            local icon_width, icon_height = 44, 44
            button.icon:SetSize(icon_width, icon_height)

            -- If the button doesn't have an original icon size, set it
            if not button.original_icon_size then
                button.original_icon_size = { width = icon_width, height = icon_height }
            end

            addon.keys_controller[active_count] = button
            button:ClearAllPoints()
            -- Set the button position relative to the controller frame
            button:SetPoint("BOTTOM", addon.controller_frame, "BOTTOM", button_data[2], button_data[3])
            button.raw_key = button_data[1]

            -- Determine the position of the short_key text based on the X-coordinate in button_data[2]
            button.short_key:ClearAllPoints()
            if button_data[2] < -200 then
                -- If the X-coordinate is negative, position the short_key to the left of the button
                button.short_key:SetPoint("LEFT", button, "RIGHT", 10, 0)
            elseif button_data[2] > 200 then
                -- If the X-coordinate is positive, position the short_key to the right of the button
                button.short_key:SetPoint("RIGHT", button, "LEFT", -10, 0)
            else
                if button_data[3] < 100 then
                    button.short_key:SetPoint("BOTTOM", button, "TOP", 0, 10)
                elseif button_data[3] > 100 then
                    button.short_key:SetPoint("TOP", button, "BOTTOM", 0, -10)
                else
                    button.short_key:SetPoint("BOTTOM", button, "TOP", 0, 10)
                end
            end

            button:Show()
        end
    end

    -- Click-through is applied once by the caller (refresh_layouts), not once per device.
    addon:ReleaseUnusedKeyButtons("controller", active_count, addon.keys_controller)
end
