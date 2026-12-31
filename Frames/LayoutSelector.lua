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
    if not addon.DEVICES[device] then
        return
    end
    StaticPopup_Show("KEYUI_LAYOUT_CONFIRM_DELETE", name, nil, { name = name, device = device })
end

-- Builds the layout menu of one device: the built-in layouts as Layouts/*.lua lists them,
-- the custom ones with what can be done to each, and Import Layout.
local function create_layout_selector(device)
    local info = addon.DEVICES[device]
    local selector = CreateFrame("DropdownButton", nil, addon.controls_frame, "WowStyle1DropdownTemplate")
    addon[info.selector] = selector

    selector:SetHeight(28)
    selector:SetWidth(190)

    local names = addon[info.layout_names]
    local function get_display_name(internal_name)
        return names[internal_name] or internal_name
    end

    -- An entry that puts a layout on screen; a custom one brings its rows along.
    local function add_layout(parent, layout_name, layout_data)
        local display_name = get_display_name(layout_name)
        return parent:CreateButton(display_name, function()
            addon:SelectLayout(device, layout_name, layout_data)
            selector:SetDefaultText(display_name)
        end)
    end

    -- The entries of a menu table from `first` on: a layout, or a submenu { title, entry, ... }.
    local function add_entries(parent, entries, first)
        for i = first, #entries do
            local entry = entries[i]
            if type(entry) == "table" then
                add_entries(parent:CreateButton(entry[1]), entry, 2)
            else
                add_layout(parent, entry)
            end
        end
    end

    local function add_custom_layout(parent, layout_name, layout_data)
        local layoutButton = add_layout(parent, layout_name, layout_data)

        layoutButton:DeactivateSubmenu()
        layoutButton:CreateButton("Copy Layout", function()
            addon:ShowLayoutCopyPopup(device, layout_name)
        end)

        layoutButton:CreateButton("Rename Layout", function()
            addon:ShowLayoutRenamePopup(device, layout_name)
        end)

        layoutButton:CreateButton("Export Layout", function()
            addon:ShowLayoutExportPopup(device, layout_name, layout_data)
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
                addon:confirm_delete_layout(layout_name, device)
                menu:Close()
            end)
        end)
    end

    local active_layout = next(keyui_settings[info.layout_current])
    selector:SetDefaultText(active_layout and get_display_name(active_layout) or "Select Layout")

    selector:SetupMenu(function(_, rootDescription)
        rootDescription:CreateTitle("Default Layouts")
        add_entries(rootDescription, addon[info.layout_menu], 1)

        rootDescription:CreateDivider()
        rootDescription:CreateTitle("Custom Layouts")

        local custom_layouts = keyui_settings[info.layout_edited]
        if type(custom_layouts) == "table" then
            for layout_name, layout_data in pairs(custom_layouts) do
                -- A controller layout names its family (layout_type). An import and
                -- the login give one to a layout without (addon:EnsureControllerFamily),
                -- so this only leaves out a table that came in another way.
                if device ~= "controller" or layout_data.layout_type then
                    add_custom_layout(rootDescription, layout_name, layout_data)
                end
            end
        end

        rootDescription:CreateDivider()
        rootDescription:CreateButton("Import Layout", function()
            addon:ShowLayoutImportPopup(device)
        end)
    end)

    return selector
end

-- Puts the layout menu of the device the Controls window is on in place, building it the
-- first time, and hides the other two.
function addon:switch_layout_selector()
    for _, device in ipairs(addon.DEVICE_ORDER) do
        local selector = addon[addon.DEVICES[device].selector]
        if selector then
            selector:Hide()
        end
    end

    local info = addon.DEVICES[addon.active_control_tab]
    if info then
        local selector = addon[info.selector] or create_layout_selector(info.name)
        selector:SetPoint("LEFT", addon.controls_frame, "TOPLEFT", addon.controls_frame:GetWidth() * (1 / 4.5), -40)
        selector:Show()
    end

    addon:UpdateTutorialLayoutHint()
end
