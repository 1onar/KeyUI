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

-- Function to save the keyboard's position and scale
function addon:save_keyboard_position()
    if not addon.keyboard_frame then
        return
    end

    local x, y = addon.keyboard_frame:GetCenter()
    if not x or not y then
        return
    end

    keyui_settings.keyboard_position = keyui_settings.keyboard_position or {}
    keyui_settings.keyboard_position.x = x
    keyui_settings.keyboard_position.y = y
    keyui_settings.keyboard_position.scale = addon.keyboard_frame:GetScale()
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

    -- Load the saved position if it exists
    local keyboard_position = keyui_settings.keyboard_position or {}
    keyui_settings.keyboard_position = keyboard_position
    if keyboard_position.x and keyboard_position.y then
        keyboard_frame:SetPoint(
            "CENTER",
            UIParent,
            "BOTTOMLEFT",
            keyboard_position.x,
            keyboard_position.y
        )
        keyboard_frame:SetScale(keyboard_position.scale or 1)
    else
        keyboard_frame:SetPoint("CENTER", UIParent, "CENTER", -300, 0)
        keyboard_frame:SetScale(1)
    end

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
        addon:discard_keyboard_changes()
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
    -- addon:get_keyboard_frame and on_frame_hide (Core.lua).

    -- Create toggle menu button (top-left)
    addon:CreateToggleMenuButton(keyboard_frame, "show_keyboard_background")

    -- Fade all tab buttons when mouse is not over the frame
    addon:SetupButtonFade(keyboard_frame)

    return keyboard_frame
end

-- Returns true once saved, false for a refused name, "pending" while the player is asked
-- whether to replace another custom layout (`force` skips that question).
function addon:save_keyboard_layout(layout_name, force)
    local name, pending = addon:CheckLayoutSaveName("keyboard", layout_name, force)
    if not name then
        return pending or false
    end

    print("KeyUI: Saved the new keyboard layout '" .. name .. "'.")

    -- Initialize a new table for the saved layout
    keyui_settings.layout_edited_keyboard[name] = {}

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
            keyui_settings.layout_edited_keyboard[name][#keyui_settings.layout_edited_keyboard[name] + 1] = {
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

    -- Clear the current layout and assign the new one
    wipe(keyui_settings.layout_current_keyboard)
    keyui_settings.layout_current_keyboard[name] = keyui_settings.layout_edited_keyboard[name]
    -- The same bookkeeping as selecting a layout; RenameLayout follows currentboard.
    keyui_settings.key_bind_settings_keyboard.currentboard = name

    -- Remove Keyboard edited flag
    addon.keys_keyboard_edited = false
    if addon.keyboard_frame.edit_frame then
        addon.keyboard_frame.edit_frame:Hide()
    end

    -- Refresh the keys and update the dropdown menu
    addon:refresh_layouts()

    if addon.keyboard_selector then
        addon.keyboard_selector:SetDefaultText(name)
    end
    return true
end

-- Discards any changes made to the keyboard layout and resets the Control UI state
function addon:discard_keyboard_changes()
    -- Nothing moved while the device stayed locked and unedited, so the keys on screen
    -- already match the saved layout. Rebuilding them anyway made every close button run
    -- a full refresh_layouts right before hiding the frame.
    local needs_rebuild = addon.keyboard_locked == false or addon.keys_keyboard_edited == true

    if addon.keys_keyboard_edited == true then
        -- Print message to the player
        print("KeyUI: Changes discarded.")
    end

    -- Remove Keyboard locked flag
    addon.keyboard_locked = true
    -- The key still under the pointer gets no OnLeave; stop it taking key input now.
    addon:ReleaseKeyCapture()

    -- Remove Keyboard edited flag
    addon.keys_keyboard_edited = false
    if addon.keyboard_frame.edit_frame then
        addon.keyboard_frame.edit_frame:Hide()
    end

    -- With the edit gone the question about it has nothing left to ask.
    if not addon:GetEditedDevice() then
        addon:HideEditResumePrompt()
    end

    if needs_rebuild then
        addon:refresh_layouts()
    end
end

-- Recalculates the keyboard frame size based on visible keys
-- Called after deleting a key to immediately adjust the background
function addon:recalculate_keyboard_frame_size()
    if not addon.keyboard_frame or not addon.keys_keyboard then return end

    local max_horizontal_extent = 0
    local max_vertical_extent = 0

    for _, button in ipairs(addon.keys_keyboard) do
        if button:IsVisible() then
            local left = button:GetLeft() - addon.keyboard_frame:GetLeft()
            local top = button:GetTop() - addon.keyboard_frame:GetTop()
            local width = button:GetWidth()
            local height = button:GetHeight()

            if left + width > max_horizontal_extent then
                max_horizontal_extent = left + width
            end
            if top - height < max_vertical_extent then
                max_vertical_extent = top - height
            end
        end
    end

    if max_horizontal_extent > 0 then
        addon.keyboard_frame:SetWidth(max_horizontal_extent + 6)
        addon.keyboard_frame:SetHeight(math.abs(max_vertical_extent) + 6)

        -- Also update the edit frame if it exists
        if addon.keyboard_frame.edit_frame then
            addon.keyboard_frame.edit_frame:SetSize(addon.keyboard_frame:GetWidth(), addon.keyboard_frame:GetHeight())
        end
    end
end

local modifier_keys = {
    LALT = true, RALT = true,
    LCTRL = true, RCTRL = true,
    LSHIFT = true, RSHIFT = true,
}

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
                button.is_modifier = modifier_keys[button.raw_key] or false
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

-- Create a new button to the main keyboard frame.
function addon:create_keyboard_buttons(index)

    -- Secure action button: allows combat clicks and drag/drop on action slots.
    -- ActionButtonSpellFXTemplate adds spell cast/channel/empower animations (Mainline clients: Retail, Forever).
    local name = "KeyUIButton_keyboard_" .. (index or 0)
    local templates = addon.VERSION.isModern
        and "SecureActionButtonTemplate, ActionButtonSpellFXTemplate, BackdropTemplate"
        or  "SecureActionButtonTemplate, BackdropTemplate"
    local keyboard_button = CreateFrame("CheckButton", name, addon.keyboard_frame, templates)

    -- Release-only clicks, and no action on right-click; see InitSecureClickAttributes.
    addon:InitSecureClickAttributes(keyboard_button)
    keyboard_button:RegisterForDrag("LeftButton", "RightButton")
    keyboard_button:EnableMouse(true)
    -- Keyboard, wheel and gamepad input only while hovered in edit mode; see
    -- SetKeyCaptureEnabled.
    keyboard_button:SetMovable(true)
    keyboard_button:SetClampedToScreen(true)

    -- Create the backdrop for the background only (no edge); a keycap until
    -- ApplyKeyStyle below gives the key the current style
    keyboard_button:SetBackdrop(KEY_BACKDROPS.keycap)
    keyboard_button.key_style = "keycap"

    -- Create a separate frame for the edge and apply only the edge (no background)
    keyboard_button.edge = CreateFrame("Frame", nil, keyboard_button, "BackdropTemplate")
    keyboard_button.edge:SetAllPoints()
    local edgeBackdropInfo = {
        edgeFile = "Interface\\AddOns\\KeyUI\\Media\\Edge\\keycap_edge",
        edgeSize = 30,
    }
    keyboard_button.edge:SetBackdrop(edgeBackdropInfo)
    keyboard_button.edge:SetFrameLevel(keyboard_button:GetFrameLevel() + 1)  -- Set this higher than the background

    -- Gap fill ("Fill Gaps", issue #77): a dark plate a few pixels larger than the key,
    -- so the plates of neighbouring keys overlap and close the gaps between them while
    -- the frame background is off. It is a texture of the keyboard frame, which sits a
    -- level below its keys, so it always draws under the key's own backdrop (a texture
    -- of the key on the same layer would have no defined order against it). Anchored to
    -- the key, it follows drags and resizes; the hooks keep it in step with the key's
    -- shown state (pool release, Shift+click delete).
    local gap_fill = addon.keyboard_frame:CreateTexture(nil, "BACKGROUND")
    gap_fill:SetColorTexture(0.08, 0.08, 0.08, 1)
    gap_fill:SetPoint("TOPLEFT", keyboard_button, "TOPLEFT", -addon.GAP_FILL_PADDING, addon.GAP_FILL_PADDING)
    gap_fill:SetPoint("BOTTOMRIGHT", keyboard_button, "BOTTOMRIGHT", addon.GAP_FILL_PADDING, -addon.GAP_FILL_PADDING)
    keyboard_button.gap_fill = gap_fill
    keyboard_button:HookScript("OnShow", function(self) addon:UpdateGapFill(self) end)
    keyboard_button:HookScript("OnHide", function(self) addon:UpdateGapFill(self) end)
    addon:UpdateGapFill(keyboard_button)

    -- Keyboard Keybind text string on the top right of the button (e.g. a-c-s-1)
    keyboard_button.short_key = keyboard_button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    keyboard_button.short_key:SetTextColor(1, 1, 1)
    keyboard_button.short_key:SetHeight(20)
    --keyboard_button.short_key:SetWidth(52)    -- will be calculated in addon:set_key
    keyboard_button.short_key:SetPoint("TOPRIGHT", keyboard_button, "TOPRIGHT", -4, -6)
    keyboard_button.short_key:SetJustifyH("RIGHT")
    keyboard_button.short_key:SetJustifyV("TOP")
    keyboard_button.short_key:Show()

    -- Font string to display the interface action text (toggled by function addon:create_action_labels)
    keyboard_button.readable_binding = keyboard_button:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    keyboard_button.readable_binding:SetFont(addon:GetCondensedFont(), addon:GetFontSize(0.75), "OUTLINE")
    addon:RegisterFontString(keyboard_button.readable_binding, 0.75, true, "OUTLINE")
    keyboard_button.readable_binding:SetTextColor(1, 1, 1)
    keyboard_button.readable_binding:SetHeight(30)
    --keyboard_button.readable_binding:SetWidth(56)     -- will be calculated in addon:create_action_labels
    keyboard_button.readable_binding:SetPoint("BOTTOM", keyboard_button, "BOTTOM", 1, 12)
    keyboard_button.readable_binding:SetJustifyV("BOTTOM")
    keyboard_button.readable_binding:SetText("")

    -- Icon texture for the button.
    keyboard_button.icon = keyboard_button:CreateTexture(nil, "ARTWORK")
    --keyboard_button.icon:SetSize(50, 50)  -- Default size, will be set in addon:generate_keyboard_key_frames
    keyboard_button.icon:SetPoint("CENTER", keyboard_button, "CENTER", 0, 4)
    keyboard_button.icon:SetTexCoord(0.075, 0.925, 0.075, 0.925)

    -- Cooldown overlay
    keyboard_button.cooldown = addon.CreateCooldownFrame(keyboard_button)
    -- Stack / charge count
    keyboard_button.count_text = addon.CreateCountText(keyboard_button)
    -- Charge recharge cooldown (separate ring, no swipe)
    keyboard_button.charge_cooldown = addon.CreateChargeCooldownFrame(keyboard_button)
    -- Loss-of-Control cooldown (red swipe for stun/fear/etc.)
    keyboard_button.loc_cooldown = addon.CreateLoCCooldownFrame(keyboard_button)
    -- Auto-attack / auto-shot flash overlay
    keyboard_button.flash_texture = addon.CreateFlashTexture(keyboard_button)
    -- Equipped item border (green border when item is equipped)
    keyboard_button.equipped_border = addon.CreateEquippedBorder(keyboard_button)
    -- Pet auto-cast rotating dots overlay
    keyboard_button.autocast_overlay = addon.CreateAutoCastOverlay(keyboard_button, name)

    -- Highlight texture for the button.
    keyboard_button.highlight = keyboard_button:CreateTexture(nil, "ARTWORK")
    keyboard_button.highlight:SetPoint("CENTER", keyboard_button, "CENTER", 0, 4)
    keyboard_button.highlight:SetTexCoord(0.075, 0.925, 0.075, 0.925)
    keyboard_button.highlight:Hide()

    -- Keypress highlight border (brief glow when key is pressed)
    keyboard_button.keypress_highlight = CreateFrame("Frame", nil, keyboard_button, "BackdropTemplate")
    keyboard_button.keypress_highlight:SetPoint("TOPLEFT", keyboard_button, "TOPLEFT", -3, 3)
    keyboard_button.keypress_highlight:SetPoint("BOTTOMRIGHT", keyboard_button, "BOTTOMRIGHT", 3, -3)
    keyboard_button.keypress_highlight:SetBackdrop({ edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 16 })
    keyboard_button.keypress_highlight:SetBackdropBorderColor(1, 1, 1, 1)
    keyboard_button.keypress_highlight:SetFrameLevel(keyboard_button:GetFrameLevel() + 5)
    keyboard_button.keypress_highlight:Hide()

    addon:ApplyKeyStyle(keyboard_button)

    -- Edit mode: hover a key and press a key, turn the wheel or press a gamepad button
    -- to rename it.
    addon:InstallKeyEditHandlers(keyboard_button,
        function() return addon.keyboard_locked == false end,
        function() addon.keys_keyboard_edited = true end)

    -- Define the mouse hover behavior to show tooltips.
    keyboard_button:SetScript("OnEnter", function(self)
        addon.current_hovered_button = keyboard_button -- save the current hovered button to re-trigger tooltip
        addon:button_mouse_over(keyboard_button)

        -- This switch-on was missing for keyboard keys: a key took input only until it
        -- was first left, so renaming by keypress failed on any key hovered before.
        addon:SetKeyCaptureEnabled(keyboard_button, addon.keyboard_locked == false)

        addon:show_pushed_texture(self.slot)
    end)

    keyboard_button:SetScript("OnLeave", function()
        addon.current_hovered_button = nil -- Clear the current hovered button
        GameTooltip:Hide()
        if addon.keyui_tooltip_frame then addon.keyui_tooltip_frame:Hide() end
        addon:SetKeyCaptureEnabled(keyboard_button, false)

        if addon.current_pushed_button then
            addon.current_pushed_button:Hide()
            addon.current_pushed_button = nil -- Clear the current pushed button
        end
    end)

    -- Drag start: pick up action from slot (locked mode only, outside combat).
    keyboard_button:SetScript("OnDragStart", function(self, mousebutton)
        if addon.keyboard_locked ~= false and mousebutton == "LeftButton" then
            addon:handle_action_drag(self)
        end
    end)

    -- Receive drag: place action into slot (locked mode only, outside combat).
    keyboard_button:SetScript("OnReceiveDrag", function(self)
        if addon.keyboard_locked ~= false then
            addon:handle_action_drag(self)
        end
    end)

    -- Define behavior for mouse down actions (left-click).
    keyboard_button:SetScript("OnMouseDown", function(self, mousebutton)
        if mousebutton == "LeftButton" then
            if addon.keyboard_locked == false then
                addon:handle_drag_or_size(self, mousebutton)
                addon.keys_keyboard_edited = true
            end
            -- Locked: AnyUp fires UseAction on mouse release, and cursor-drops are
            -- handled natively by OnReceiveDrag (like Blizzard's ActionButton).
        elseif mousebutton ~= "RightButton" then
            -- Right-click opens the context menu on release, so it must not also rename
            -- the key the menu is about to act on.
            if addon.keyboard_locked == false then
                addon:handle_key_down(self, mousebutton)
                addon.keys_keyboard_edited = true
            end
        end
    end)

    -- Define behavior for mouse up actions (left-click and right-click).
    keyboard_button:SetScript("OnMouseUp", function(self, mousebutton)
        if mousebutton == "LeftButton" then
            if addon.keyboard_locked == false then
                addon:handle_release(self, mousebutton)
            end
        elseif mousebutton == "RightButton" then
            addon.current_clicked_key = self    -- save the current clicked key
            addon.current_slot = self.slot      -- save the current clicked slot
            MenuUtil.CreateContextMenu(self, addon.context_menu_generator)
        end
    end)

    return keyboard_button
end

function addon:generate_keyboard_layout(layout_name)
    -- Validate layout_name
    if not layout_name or layout_name == "" then
        return
    end

    -- Discard Keyboard Editor Changes
    if addon.keyboard_locked == false or addon.keys_keyboard_edited == true then
        addon:discard_keyboard_changes()
    end

    -- Check whether the layout exists
    local layout = addon:ResolveLayoutByName(addon.default_keyboard_layouts,
        keyui_settings.layout_edited_keyboard, keyui_settings.layout_current_keyboard, layout_name)
    if not layout then
        print("Error: Layout " .. layout_name .. " not found.")
        return
    end

    -- Update settings
    wipe(keyui_settings.layout_current_keyboard)
    keyui_settings.layout_current_keyboard[layout_name] = layout
    keyui_settings.key_bind_settings_keyboard.currentboard = layout_name

    -- Reload layouts
    --addon:refresh_layouts()
end
