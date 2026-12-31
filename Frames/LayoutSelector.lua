local _, addon = ...

-- The layout menu of each device in the Controls window, and deleting a custom layout.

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

-- Deletes the custom layout `name` of one device.
local function delete_custom_layout(device, name)
    local info = addon.DEVICES[device]
    local edited_table = keyui_settings[info.layout_edited]
    local current_table = keyui_settings[info.layout_current]
    if type(edited_table) ~= "table" or type(current_table) ~= "table" or edited_table[name] == nil then
        return
    end

    addon:DiscardLayoutChanges(device)

    -- Remove the selected layout
    edited_table[name] = nil
    print("KeyUI: Deleted the " .. device .. " layout '" .. name .. "'.")

    -- Check if the deleted layout is the currently active one
    if name == next(current_table) then
        wipe(current_table)

        local selector = addon[info.selector]
        if selector then
            selector:SetDefaultText("Select Layout")
            selector:Hide()
            selector:Show()
        end

        if device == "controller" then
            addon.controller_system = nil
            addon:update_controller_image()
        end
        addon:refresh_layouts()
    end
end

StaticPopupDialogs["KEYUI_LAYOUT_CONFIRM_DELETE"] = {
    -- The client formats this text (SetFormattedText), so the name goes in as an
    -- argument: a "%" in a layout name would otherwise raise.
    text = "Are you sure you want to delete the layout '%s'?",
    button1 = "Yes",
    button2 = "No",
    OnAccept = function(self, data)
        data = data or (self and self.data)
        if type(data) == "table" then
            delete_custom_layout(data.device, data.name)
        end
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3, -- Avoids conflicts with other popups
}

-- Asks before deleting a custom layout. The device is fixed when the question goes up:
-- read from the active tab only at "Yes", a switch of the tab in between deleted the
-- other device's layout of the same name.
function addon:confirm_delete_layout(name, device)
    device = device or addon.active_control_tab
    if device ~= "keyboard" and device ~= "mouse" and device ~= "controller" then
        return
    end
    StaticPopup_Show("KEYUI_LAYOUT_CONFIRM_DELETE", name, nil, { name = name, device = device })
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

    addon:UpdateTutorialLayoutHint()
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
                            addon:SelectLayout("keyboard", layout)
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
                    addon:SelectLayout("keyboard", value)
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
                    addon:SelectLayout("keyboard", layout_name, layout_data)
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
                        addon:confirm_delete_layout(layout_name, "keyboard")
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
        ["Layout_2x1"] = "2 Buttons",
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
                addon:SelectLayout("mouse", layout)  -- Select the layout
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
                    addon:SelectLayout("mouse", layout_name, layout_data)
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
                        addon:confirm_delete_layout(layout_name, "mouse")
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
                addon:SelectLayout("controller", layout)  -- Select the layout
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
                        addon:SelectLayout("controller", layout_name, layout_data)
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
                            addon:confirm_delete_layout(layout_name, "controller")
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
