local _, addon = ...

-- Use centralized version detection from VersionCompat.lua
local USE_ATLAS = addon.VERSION.USE_ATLAS

-- Icon size of a key whose layout row gives none (a 60x60 key).
local DEFAULT_ICON_SIZE = { width = 50, height = 50 }

-- Key styles (issue #77). A keycap's background stops 4 px above the bottom, where the
-- keycap edge draws the key's raised front, and its icon sits 4 px above the centre. A
-- flat key's background covers the whole key, it has no edge, and its icon is centred
-- (set_key sizes it to fill the key).
local KEY_BACKGROUND = "Interface\\AddOns\\KeyUI\\Media\\Background\\darkgrey_bg"
local KEY_BACKDROPS = {
    keycap = { bgFile = KEY_BACKGROUND, tile = true, tileSize = 8,
        insets = { left = 3, right = 3, top = 0, bottom = 4 } },
    flat = { bgFile = KEY_BACKGROUND, tile = true, tileSize = 8,
        insets = { left = 0, right = 0, top = 0, bottom = 0 } },
}
local ICON_RAISE = { keycap = 4, flat = 0 }

function addon:GetKeyStyle()
    local style = keyui_settings.key_style
    if addon.KEY_STYLES[style] then
        return style
    end
    return "keycap"
end

-- Gives a keyboard key the current key style; mouse and controller keys keep their action
-- button look. The backdrop belongs to the secure key, so during a fight the key keeps
-- its style until FlushDeferredUiUpdates applies the new one.
function addon:ApplyKeyStyle(button)
    if not button.edge then
        return
    end
    local style = addon:GetKeyStyle()
    if button.key_style == style then
        return
    end
    if InCombatLockdown() then
        addon:MarkDeferredUiUpdate("key_style")
        return
    end
    button:SetBackdrop(KEY_BACKDROPS[style])
    button.edge:SetShown(style == "keycap")
    for _, region in ipairs({ button.icon, button.highlight }) do
        region:ClearAllPoints()
        region:SetPoint("CENTER", button, "CENTER", 0, ICON_RAISE[style])
    end
    button.key_style = style
end

function addon:create_keyboard_frame()
    local keyboard_frame = CreateFrame("Frame", "keyui_keyboard_frame", UIParent, "BackdropTemplate")
    addon.keyboard_frame = keyboard_frame

    -- Manage ESC key behavior based on the setting
    if keyui_settings.close_on_esc == true then
        tinsert(UISpecialFrames, "keyui_keyboard_frame")
    end

    -- Set initial size and hide frame
    keyboard_frame:SetHeight(382)
    keyboard_frame:SetWidth(940)
    keyboard_frame:Hide()

    -- Configure backdrop with background and border
    local backdropInfo = {
        bgFile = "Interface/Tooltips/UI-Tooltip-Background",
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\frame_edge",
        tile = true,
        tileSize = 8,
        edgeSize = 14,
        insets = { left = 2, right = 2, top = 2, bottom = 2 }
    }
    keyboard_frame:SetBackdrop(backdropInfo)
    keyboard_frame:SetBackdropColor(0.08, 0.08, 0.08, 1)

    addon:PlaceDeviceFrame("keyboard")

    -- Enable dragging and movement (respects position lock; blocked in combat)
    keyboard_frame:SetScript("OnMouseDown", function(self)
        if not keyui_settings.position_locked and not InCombatLockdown() then
            addon:StartFrameDrag(self)
        end
    end)
    keyboard_frame:SetScript("OnMouseUp", function(self)
        -- A drag that combat interrupted was ended when the fight began.
        addon:StopFrameDrag(self)
    end)
    keyboard_frame:SetMovable(true)
    keyboard_frame:SetClampedToScreen(true)

    -- Create edit mode glow border frame
    keyboard_frame.edit_frame = addon:CreateGlowFrame(keyboard_frame, {
        point = { "CENTER", keyboard_frame, "CENTER" },
        width = keyboard_frame:GetWidth(),
        height = keyboard_frame:GetHeight(),
    })

    -- Helper function to toggle visibility of tab button textures
    local function toggle_button_textures(button, showInactive)
        -- Check if button has texture properties (only in Retail or custom buttons)
        if not button.LeftActive then return end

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
            button.LeftHighlight:Hide()
            button.MiddleHighlight:Hide()
            button.RightHighlight:Hide()
        end
    end

    -- Apply custom font to the tab buttons. Reuse the named font on a rebuild so the font
    -- registry, keyed by object, keeps one entry for it however CreateFont treats a taken name.
    local custom_font = _G["keyboard_tab_custom_font"] or CreateFont("keyboard_tab_custom_font")
    custom_font:SetFont(addon:GetFont(), addon:GetFontSize(0.75), "OUTLINE")
    addon:RegisterFontString(custom_font, 0.75, false, "OUTLINE")

    -- Get Keyboard Frame Level
    local keyboard_level = addon.keyboard_frame:GetFrameLevel()

    -- Create the close tab button
    if USE_ATLAS then
        keyboard_frame.close_button = CreateFrame("Button", nil, keyboard_frame, "PanelTopTabButtonTemplate")
    else
        keyboard_frame.close_button = addon:CreateTopTabButton(keyboard_frame)
    end
    keyboard_frame.close_button:SetPoint("BOTTOMRIGHT", keyboard_frame, "TOPRIGHT", -8, 0)
    keyboard_frame.close_button:SetFrameLevel(keyboard_level - 1)

    keyboard_frame.close_button:SetText("Close")

    keyboard_frame.close_button:SetNormalFontObject(custom_font)
    keyboard_frame.close_button:SetHighlightFontObject(custom_font)
    keyboard_frame.close_button:SetDisabledFontObject(custom_font)

    local text = keyboard_frame.close_button:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("BOTTOM", keyboard_frame.close_button, "BOTTOM", 0, 4)
    text:SetTextColor(1, 1, 1) -- Set text color to white

    keyboard_frame.close_button:SetScript("OnClick", function(s)
        addon:DiscardLayoutChanges("keyboard")
        if addon.controls_frame then
            addon.controls_frame:Hide()
        end
        addon:SafeHideFrame(keyboard_frame)
    end)

    toggle_button_textures(keyboard_frame.close_button, true)

    keyboard_frame.close_button:SetScript("OnEnter", function()
        toggle_button_textures(keyboard_frame.close_button, false)
    end)

    keyboard_frame.close_button:SetScript("OnLeave", function()
        toggle_button_textures(keyboard_frame.close_button, true)
    end)

    -- Create the settings tab button
    if USE_ATLAS then
        keyboard_frame.controls_button = CreateFrame("Button", nil, keyboard_frame, "PanelTopTabButtonTemplate")
    else
        keyboard_frame.controls_button = addon:CreateTopTabButton(keyboard_frame)
    end
    keyboard_frame.controls_button:SetPoint("BOTTOMRIGHT", keyboard_frame.close_button, "BOTTOMLEFT", -4, 0)
    keyboard_frame.controls_button:SetFrameLevel(keyboard_level - 1)

    keyboard_frame.controls_button:SetText("Controls")

    keyboard_frame.controls_button:SetNormalFontObject(custom_font)
    keyboard_frame.controls_button:SetHighlightFontObject(custom_font)
    keyboard_frame.controls_button:SetDisabledFontObject(custom_font)

    text = keyboard_frame.controls_button:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("BOTTOM", keyboard_frame.controls_button, "BOTTOM", 0, 4)
    text:SetTextColor(1, 1, 1) -- Set text color to white

    keyboard_frame.controls_button:SetScript("OnClick", function()
        addon:ToggleControlsFrame(keyboard_frame, "keyboard")
    end)

    toggle_button_textures(keyboard_frame.controls_button, true)

    keyboard_frame.controls_button:SetScript("OnEnter", function()
        toggle_button_textures(keyboard_frame.controls_button, false)
    end)

    keyboard_frame.controls_button:SetScript("OnLeave", function()
        if addon.controls_frame and addon.controls_frame:IsVisible() then
            return
        end
        toggle_button_textures(keyboard_frame.controls_button, true)
    end)

    -- Create the options tab button
    if USE_ATLAS then
        keyboard_frame.options_button = CreateFrame("Button", nil, keyboard_frame, "PanelTopTabButtonTemplate")
    else
        keyboard_frame.options_button = addon:CreateTopTabButton(keyboard_frame)
    end
    keyboard_frame.options_button:SetPoint("BOTTOMRIGHT", keyboard_frame.controls_button, "BOTTOMLEFT", -4, 0)
    keyboard_frame.options_button:SetFrameLevel(keyboard_level - 1)

    -- Set button text
    keyboard_frame.options_button:SetText("Options")

    -- Apply custom font to the options button
    keyboard_frame.options_button:SetNormalFontObject(custom_font)
    keyboard_frame.options_button:SetHighlightFontObject(custom_font)
    keyboard_frame.options_button:SetDisabledFontObject(custom_font)

    text = keyboard_frame.options_button:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("BOTTOM", keyboard_frame.options_button, "BOTTOM", 0, 4)
    text:SetTextColor(1, 1, 1) -- Set text color to white

    -- Set OnClick behavior for options button
    keyboard_frame.options_button:SetScript("OnClick", function()
        addon:OpenSettings()
    end)

    toggle_button_textures(keyboard_frame.options_button, true)

    keyboard_frame.options_button:SetScript("OnEnter", function()
        toggle_button_textures(keyboard_frame.options_button, false)
    end)

    keyboard_frame.options_button:SetScript("OnLeave", function()
        toggle_button_textures(keyboard_frame.options_button, true)
    end)

    -- Closing (discarding edits) and showing are handled by the hooks in
    -- addon:GetDeviceFrame and on_frame_hide (Core.lua).

    -- Create toggle menu button (top-left)
    addon:CreateToggleMenuButton(keyboard_frame, "show_keyboard_background")

    -- Fade all tab buttons when mouse is not over the frame
    addon:SetupButtonFade(keyboard_frame)

    return keyboard_frame
end

-- The keys on screen as the rows of a layout, for addon:SaveDeviceLayout.
function addon:capture_keyboard_layout()
    local rows = {}

    -- First pass: Find minimum X and maximum Y (closest to 0) of visible buttons
    -- This allows us to normalize positions so deleted top/left rows don't leave empty space
    local min_x = nil
    local max_y = nil  -- Y is negative, so "max" means closest to 0

    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsVisible() then
            local x = button:GetLeft() - addon.keyboard_frame:GetLeft()
            local y = button:GetTop() - addon.keyboard_frame:GetTop()

            if min_x == nil or x < min_x then
                min_x = x
            end
            if max_y == nil or y > max_y then
                max_y = y
            end
        end
    end

    -- Default to standard layout padding (original layouts use X=6, Y=-6)
    local padding = 6
    min_x = min_x or padding
    max_y = max_y or -padding

    -- Calculate offset to normalize positions (shift everything so top-left starts at padding)
    local x_offset = min_x - padding
    local y_offset = max_y + padding  -- Y is negative, so we add to move up

    -- Second pass: Save button data with normalized positions
    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsVisible() then
            local x = floor(button:GetLeft() - addon.keyboard_frame:GetLeft() - x_offset + 0.5)
            local y = floor(button:GetTop() - addon.keyboard_frame:GetTop() - y_offset + 0.5)

            -- The key's own icon size, not the one on screen: a key bound to a movement
            -- command shows a 30x30 arrow, and saving that size shrank the icon of whatever
            -- the key was bound to later (issue #83).
            local icon_size = button.original_icon_size or DEFAULT_ICON_SIZE

            -- Save button properties: label, position, width, height, and icon sizes
            rows[#rows + 1] = {
                button.raw_key,                         -- Button name (column 1)
                x,                                      -- X position normalized (column 2)
                y,                                      -- Y position normalized (column 3)
                floor(button:GetWidth() + 0.5),         -- Width (column 4)
                floor(button:GetHeight() + 0.5),        -- Height (column 5)
                floor(icon_size.width + 0.5),           -- Icon Width (column 6)
                floor(icon_size.height + 0.5)           -- Icon Height (column 7)
            }
        end
    end

    return rows
end

-- Layouts saved before issue #83 was fixed can hold the 30x30 of a movement arrow as the
-- icon size of a full-size key. Such a key gets the icon a key of its size has by
-- default (side minus 10: 50 on a 60 key). The built-in layouts use 30x30 icons only on
-- 40x40 keys, which this leaves alone.
local function repair_icon_size(key_width, key_height, icon_width, icon_height)
    if icon_width and icon_height and icon_width <= 30 and icon_height <= 30
        and key_width >= 50 and key_height >= 50 then
        local side = math.min(key_width, key_height) - 10
        return side, side
    end
    return icon_width, icon_height
end

-- Updates the keyboard layout by creating, positioning, and resizing key frames based on the current configuration
function addon:generate_keyboard_key_frames()
    local active_count = 0

    if keyui_settings.layout_current_keyboard and addon.open and addon.keyboard_frame then
        -- Set temporary small size before calculating the dynamic size
        addon.keyboard_frame:SetWidth(100)
        addon.keyboard_frame:SetHeight(100)

        local layout_data = addon:GetCurrentLayout(keyui_settings.layout_current_keyboard)

        if layout_data and #layout_data > 0 then
            local max_horizontal_extent = 0
            local max_vertical_extent = 0

            -- Loop through each key in the layout and position it within the frame
            for i = 1, #layout_data do
                local button_data = layout_data[i]
                active_count = active_count + 1

                local button = addon:AcquireKeyButton("keyboard", active_count)
                if not button then
                    active_count = active_count - 1
                    break
                end

                local key_label, offset_x, offset_y, key_width, key_height, icon_width, icon_height =
                    button_data[1], button_data[2], button_data[3], button_data[4], button_data[5], button_data[6], button_data[7]

                if key_width and key_height then
                    button:SetWidth(key_width)
                    button:SetHeight(key_height)
                else
                    button:SetWidth(60)
                    button:SetHeight(60)
                end

                icon_width, icon_height = repair_icon_size(key_width or 60, key_height or 60,
                    icon_width, icon_height)
                if icon_width and icon_height then
                    button.icon:SetWidth(icon_width)
                    button.icon:SetHeight(icon_height)
                    button.original_icon_size = { width = icon_width, height = icon_height }
                else
                    button.icon:SetWidth(50)
                    button.icon:SetHeight(50)
                    button.original_icon_size = { width = 50, height = 50 }
                end

                addon.keys_keyboard[active_count] = button
                button:ClearAllPoints()
                button:SetPoint("TOPLEFT", addon.keyboard_frame, "TOPLEFT", offset_x, offset_y)
                button.raw_key = key_label
                button:Show()
                -- A key that was already shown gets no OnShow; sync its gap fill here.
                addon:UpdateGapFill(button)

                -- Track maximum extents for frame size calculation
                if offset_x + (key_width or 60) > max_horizontal_extent then
                    max_horizontal_extent = offset_x + (key_width or 60)
                end
                if offset_y - (key_height or 60) < max_vertical_extent then
                    max_vertical_extent = offset_y - (key_height or 60)
                end
            end

            -- Set frame size based on calculated extents (use abs for height due to negative offset_y)
            addon.keyboard_frame:SetWidth(max_horizontal_extent + 6)
            addon.keyboard_frame:SetHeight(math.abs(max_vertical_extent) + 6)

            addon.keyboard_frame.edit_frame:SetSize(addon.keyboard_frame:GetWidth(), addon.keyboard_frame:GetHeight())
        else
            -- Set fallback size if the layout is empty
            addon.keyboard_frame:SetWidth(940)
            addon.keyboard_frame:SetHeight(382)

            addon.keyboard_frame.edit_frame:SetSize(addon.keyboard_frame:GetWidth(), addon.keyboard_frame:GetHeight())
        end
    end

    -- Click-through is applied once by the caller (refresh_layouts), not once per device.
    addon:ReleaseUnusedKeyButtons("keyboard", active_count, addon.keys_keyboard)
end

-- The body of a keyboard key: backdrop, edge and gap fill. For addon:CreateKeyButton,
-- which creates the key with a BackdropTemplate and applies the key style at the end.
function addon:CreateKeycap(button)
    -- Create the backdrop for the background only (no edge); a keycap until
    -- ApplyKeyStyle gives the key the current style
    button:SetBackdrop(KEY_BACKDROPS.keycap)
    button.key_style = "keycap"

    -- Create a separate frame for the edge and apply only the edge (no background)
    button.edge = CreateFrame("Frame", nil, button, "BackdropTemplate")
    button.edge:SetAllPoints()
    local edgeBackdropInfo = {
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\keycap_edge",
        edgeSize = 30,
    }
    button.edge:SetBackdrop(edgeBackdropInfo)
    button.edge:SetFrameLevel(button:GetFrameLevel() + 1)  -- Set this higher than the background

    -- Gap fill ("Fill Gaps", issue #77): a dark plate a few pixels larger than the key,
    -- so the plates of neighbouring keys overlap and close the gaps between them while
    -- the frame background is off. It is a texture of the keyboard frame, which sits a
    -- level below its keys, so it always draws under the key's own backdrop (a texture
    -- of the key on the same layer would have no defined order against it). Anchored to
    -- the key, it follows drags and resizes; the hooks keep it in step with the key's
    -- shown state (pool release, Shift+click delete).
    local gap_fill = addon.keyboard_frame:CreateTexture(nil, "BACKGROUND")
    gap_fill:SetColorTexture(0.08, 0.08, 0.08, 1)
    gap_fill:SetPoint("TOPLEFT", button, "TOPLEFT", -addon.GAP_FILL_PADDING, addon.GAP_FILL_PADDING)
    gap_fill:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", addon.GAP_FILL_PADDING, -addon.GAP_FILL_PADDING)
    button.gap_fill = gap_fill
    button:HookScript("OnShow", function(self) addon:UpdateGapFill(self) end)
    button:HookScript("OnHide", function(self) addon:UpdateGapFill(self) end)
    addon:UpdateGapFill(button)
end
