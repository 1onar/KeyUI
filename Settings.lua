local _, addon = ...

-- Register Settings category
local category, layout = Settings.RegisterVerticalLayoutCategory("KeyUI")
addon.settingsCategory = category

local function InitializeSettingsPanel()
    -- Minimap Button Setting
    local function GetMinimapValue()
        return not keyui_settings.minimap.hide
    end

    local function SetMinimapValue(value)
        keyui_settings.minimap.hide = not value
        local LibDBIcon = LibStub("LibDBIcon-1.0")
        if value then
            LibDBIcon:Show("KeyUI")
            print("KeyUI: Minimap button enabled")
        else
            LibDBIcon:Hide("KeyUI")
            print("KeyUI: Minimap button disabled")
        end
    end

    local minimapSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_MINIMAP_BUTTON",
        Settings.VarType.Boolean,
        "Minimap Button",
        Settings.Default.True,
        GetMinimapValue,
        SetMinimapValue
    )
    Settings.CreateCheckbox(category, minimapSetting, "Show or hide the minimap button")

    -- Show Keyboard / Mouse / Controller: which devices KeyUI opens with. Proxy settings,
    -- so that an open KeyUI shows or hides the device at once (addon:SetDeviceShown).
    -- Show Keyboard Setting
    local showKeyboardSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_SHOW_KEYBOARD",
        Settings.VarType.Boolean,
        "Show Keyboard",
        Settings.Default.False,
        function() return keyui_settings.show_keyboard == true end,
        function(value) addon:SetDeviceShown("keyboard", value) end
    )
    Settings.CreateCheckbox(category, showKeyboardSetting, "Show or hide the keyboard frame")

    -- Show Mouse Setting
    local showMouseSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_SHOW_MOUSE",
        Settings.VarType.Boolean,
        "Show Mouse",
        Settings.Default.False,
        function() return keyui_settings.show_mouse == true end,
        function(value) addon:SetDeviceShown("mouse", value) end
    )
    Settings.CreateCheckbox(category, showMouseSetting, "Show or hide the mouse frame")

    -- Show Controller Setting
    local showControllerSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_SHOW_CONTROLLER",
        Settings.VarType.Boolean,
        "Show Controller",
        Settings.Default.False,
        function() return keyui_settings.show_controller == true end,
        function(value) addon:SetDeviceShown("controller", value) end
    )
    Settings.CreateCheckbox(category, showControllerSetting, "Show or hide the controller frame")

    -- Frame Buttons Dropdown (issue #77). With "Hidden" this panel is the way back, opened
    -- by right-clicking the minimap button or with /keyui options.
    local function GetFrameButtonsOptions()
        local container = Settings.CreateControlTextContainer()
        for _, option in ipairs(addon.FRAME_BUTTON_MODE_OPTIONS) do
            container:Add(option[1], option[2])
        end
        return container:GetData()
    end

    local frameButtonsSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_FRAME_BUTTONS",
        Settings.VarType.String,
        "Frame Buttons",
        "transparent",
        function() return keyui_settings.frame_buttons end,
        function(value) addon:SetFrameButtonsMode(value) end
    )
    Settings.CreateDropdown(category, frameButtonsSetting, GetFrameButtonsOptions,
        "Options, Controls, Close and the arrow menu on top of the KeyUI windows: Transparent (faded while the pointer is away), Mouseover only (hidden until the pointer is over the window) or Hidden (use /keyui, /keyui options and /keyui controls)")

    -- Keys Header + Settings (issue #77)
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Keys"))

    local function GetKeyStyleOptions()
        local container = Settings.CreateControlTextContainer()
        for _, option in ipairs(addon.KEY_STYLE_OPTIONS) do
            container:Add(option[1], option[2])
        end
        return container:GetData()
    end

    local keyStyleSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_KEY_STYLE",
        Settings.VarType.String,
        "Key Style",
        "keycap",
        function() return addon:GetKeyStyle() end,
        function(value) addon:SetKeyStyle(value) end
    )
    Settings.CreateDropdown(category, keyStyleSetting, GetKeyStyleOptions,
        "How the keyboard keys are drawn: Keycap (a raised edge below the icon) or Flat (the icon fills the key)")

    -- Stored as 0.2 to 1, shown in percent
    local keyOpacitySetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_KEY_OPACITY",
        Settings.VarType.Number,
        "Key Opacity",
        100,
        function() return math.floor((keyui_settings.key_opacity or 1) * 100 + 0.5) end,
        function(value) addon:SetKeyOpacity(value / 100) end
    )

    local keyOpacityOptions = Settings.CreateSliderOptions(20, 100, 5)
    keyOpacityOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right,
        function(value) return ("%d%%"):format(value) end)
    Settings.CreateSlider(category, keyOpacitySetting, keyOpacityOptions,
        "Opacity of the keys on the keyboard, mouse and controller windows")

    -- Combat Header + Settings (issue #82)
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Combat"))

    -- Combat Mode Dropdown. The Combat submenu of the arrow menus sets the same value.
    local function GetCombatModeOptions()
        local container = Settings.CreateControlTextContainer()
        for _, option in ipairs(addon.COMBAT_MODE_OPTIONS) do
            container:Add(option[1], option[2])
        end
        return container:GetData()
    end

    local combatModeSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_COMBAT_MODE",
        Settings.VarType.String,
        "When Combat Starts",
        "close",
        function() return addon:GetCombatMode() end,
        function(value) addon:SetCombatMode(value) end
    )
    Settings.CreateDropdown(category, combatModeSetting, GetCombatModeOptions,
        "What an open KeyUI does when combat starts: Close, Hide, then reopen (KeyUI comes back as it was shortly after the fight, and asks before going on with a layout edit) or Stay open")

    -- Font Header + Settings
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Font"))

    -- Font Face Dropdown
    local function GetFontFace()
        return keyui_settings.font_face
    end

    local function SetFontFace(value)
        keyui_settings.font_face = value
        addon:RefreshAllFonts()
    end

    local function GetFontFaceOptions()
        local container = Settings.CreateControlTextContainer()
        for _, fontName in ipairs(addon.FONT_OPTIONS_ORDER) do
            container:Add(fontName, fontName)
        end
        return container:GetData()
    end

    local fontFaceSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_FONT_FACE",
        Settings.VarType.String,
        "Font",
        "Expressway",
        GetFontFace,
        SetFontFace
    )
    Settings.CreateDropdown(category, fontFaceSetting, GetFontFaceOptions, "Select the font used throughout KeyUI")

    -- Font Base Size Slider
    local function GetFontSize()
        return keyui_settings.font_base_size
    end

    local function SetFontSize(value)
        keyui_settings.font_base_size = value
        addon:RefreshAllFonts()
    end

    local fontSizeSetting = Settings.RegisterProxySetting(
        category,
        "KEYUI_FONT_SIZE",
        Settings.VarType.Number,
        "Font Size",
        16,
        GetFontSize,
        SetFontSize
    )

    local fontSizeOptions = Settings.CreateSliderOptions(10, 24, 1)
    fontSizeOptions:SetLabelFormatter(MinimalSliderWithSteppersMixin.Label.Right)
    Settings.CreateSlider(category, fontSizeSetting, fontSizeOptions, "Adjust the base font size for all KeyUI text")

    -- Profiles Header + Buttons
    layout:AddInitializer(CreateSettingsListSectionHeaderInitializer("Profiles"))

    -- The buttons below pass addSearchTags = false, so they stay out of the Options search.
    -- Search tags added from addon code taint the search, and its results then call the
    -- protected C_Discord.IsUserOAuthed for Blizzard's Discord row: ADDON_ACTION_FORBIDDEN
    -- blamed on KeyUI while typing in the search box (seen on Forever 1.60.1; Blizzard
    -- bug, https://github.com/Stanzilla/WoWUIBugs/issues/873). The argument must not be
    -- nil -- CreateSettingsButtonInitializer asserts on that, on all five clients.

    -- Export Profile Button
    local exportButton = CreateSettingsButtonInitializer(
        "Export Profile",
        "Export Profile",
        function()
            addon:ShowProfileExportPopup()
        end,
        "Copy your current KeyUI configuration as a sharable string",
        false
    )
    layout:AddInitializer(exportButton)

    -- Import Profile Button
    local importButton = CreateSettingsButtonInitializer(
        "Import Profile",
        "Import Profile",
        function()
            addon:ShowProfileImportPopup()
        end,
        "Paste a profile string to apply someone else's configuration",
        false
    )
    layout:AddInitializer(importButton)

    -- Reset Settings Button (with confirmation dialog)
    local resetButton = CreateSettingsButtonInitializer(
        "Full Reset",
        "Full Reset",
        function()
            StaticPopupDialogs["KEYUI_CONFIRM_RESET"] = {
                text = "Are you sure you want to reset ALL KeyUI data (settings, layouts, positions, keybinds) to default?",
                button1 = "Yes",
                button2 = "No",
                OnAccept = function()
                    addon:ResetAddonSettings()
                end,
                timeout = 0,
                whileDead = true,
                hideOnEscape = true,
                preferredIndex = 3,
            }
            StaticPopup_Show("KEYUI_CONFIRM_RESET")
        end,
        "Completely resets all KeyUI data: settings, custom layouts, frame positions, and keybind configurations",
        false
    )
    layout:AddInitializer(resetButton)

    -- Register category
    Settings.RegisterAddOnCategory(category)
end

addon.InitializeSettingsPanel = InitializeSettingsPanel
