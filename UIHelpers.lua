local _, addon = ...

-- Use centralized version detection from VersionCompat.lua
local USE_ATLAS = addon.VERSION.USE_ATLAS

-- Texture paths with Anniversary fallback
local GLOW_TEXTURE = USE_ATLAS and "Interface/TutorialFrame/UIFrameTutorialGlow"
    or "Interface\\AddOns\\KeyUI\\Media\\Atlas\\uiframetutorialglow"
local GLOW_TEXTURE_VERTICAL = USE_ATLAS and "Interface/TutorialFrame/UIFrameTutorialGlowVertical"
    or "Interface\\AddOns\\KeyUI\\Media\\Atlas\\uiframetutorialglowvertical"

-- Handles visual effects like manual glow borders for frames
-- Replaces the removed GlowBorderTemplate (thanks, Blizzard)
function addon:create_glow_border(frame)
    -- top left corner
    local topLeft = frame:CreateTexture(nil, "BORDER")
    topLeft:SetTexture(GLOW_TEXTURE)
    topLeft:SetSize(16, 16)
    topLeft:SetTexCoord(0.03125, 0.53125, 0.570312, 0.695312)
    topLeft:SetPoint("TOPLEFT", frame, "TOPLEFT", -8, 8)

    -- top right corner
    local topRight = frame:CreateTexture(nil, "BORDER")
    topRight:SetTexture(GLOW_TEXTURE)
    topRight:SetSize(16, 16)
    topRight:SetTexCoord(0.03125, 0.53125, 0.710938, 0.835938)
    topRight:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 7, 8)

    -- bottom left corner
    local bottomLeft = frame:CreateTexture(nil, "BORDER")
    bottomLeft:SetTexture(GLOW_TEXTURE)
    bottomLeft:SetSize(16, 16)
    bottomLeft:SetTexCoord(0.03125, 0.53125, 0.289062, 0.414062)
    bottomLeft:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", -8, -8)

    -- bottom right corner
    local bottomRight = frame:CreateTexture(nil, "BORDER")
    bottomRight:SetTexture(GLOW_TEXTURE)
    bottomRight:SetSize(16, 16)
    bottomRight:SetTexCoord(0.03125, 0.53125, 0.429688, 0.554688)
    bottomRight:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 8, -8)

    -- top edge
    local top = frame:CreateTexture(nil, "BORDER")
    top:SetTexture(GLOW_TEXTURE)
    top:SetSize(16, 16)
    top:SetPoint("TOPLEFT", topLeft, "TOPRIGHT")
    top:SetPoint("BOTTOMRIGHT", topRight, "BOTTOMLEFT")
    top:SetTexCoord(0, 0.5, 0.148438, 0.273438)

    -- bottom edge
    local bottom = frame:CreateTexture(nil, "BORDER")
    bottom:SetTexture(GLOW_TEXTURE)
    bottom:SetSize(16, 16)
    bottom:SetPoint("TOPLEFT", bottomLeft, "TOPRIGHT")
    bottom:SetPoint("BOTTOMRIGHT", bottomRight, "BOTTOMLEFT")
    bottom:SetTexCoord(0, 0.5, 0.0078125, 0.132812)

    -- left edge
    local left = frame:CreateTexture(nil, "BORDER")
    left:SetTexture(GLOW_TEXTURE_VERTICAL)
    left:SetPoint("TOPLEFT", topLeft, "BOTTOMLEFT")
    left:SetPoint("BOTTOMRIGHT", bottomLeft, "TOPRIGHT")
    left:SetTexCoord(0.015625, 0.265625, 0, 1)

    -- right edge
    local right = frame:CreateTexture(nil, "BORDER")
    right:SetTexture(GLOW_TEXTURE_VERTICAL)
    right:SetPoint("TOPLEFT", topRight, "BOTTOMLEFT", 1, 0)
    right:SetPoint("BOTTOMRIGHT", bottomRight, "TOPRIGHT", 1, 0)
    right:SetTexCoord(0.296875, 0.546875, 0, 1)
end

-- Convenience helper to create a glow frame with consistent defaults.
-- Returns the newly created frame so callers can show/hide or resize it.
function addon:CreateGlowFrame(parent, options)
    assert(parent, "CreateGlowFrame requires a parent frame")

    options = options or {}
    local frameParent = options.parent or parent
    local frame = CreateFrame(options.frameType or "Frame", options.name, frameParent, options.template)

    local frameLevelOffset = options.frameLevelOffset
    if frameLevelOffset == nil then
        frameLevelOffset = 1
    end

    frame:SetFrameLevel(options.frameLevel or (frameParent:GetFrameLevel() + frameLevelOffset))
    frame:SetFrameStrata(options.frameStrata or frameParent:GetFrameStrata())

    if options.point then
        frame:SetPoint(unpack(options.point))
    elseif parent then
        frame:SetPoint("CENTER", parent, "CENTER", options.offsetX or 0, options.offsetY or 0)
    end

    if options.matchParent then
        frame:SetAllPoints(parent)
    else
        local width = options.width or parent:GetWidth()
        local height = options.height or parent:GetHeight()
        if width and height then
            frame:SetSize(width, height)
        end
    end

    if options.alpha then
        frame:SetAlpha(options.alpha)
    end

    addon:create_glow_border(frame)

    if options.startHidden ~= false then
        frame:Hide()
    end

    return frame
end

-- Helper to set texture with Atlas fallback
function addon:SetTexture(textureObject, atlasName, filePath, texCoords)
    if USE_ATLAS then
        textureObject:SetAtlas(atlasName)
    else
        textureObject:SetTexture(filePath)
        if texCoords then
            textureObject:SetTexCoord(unpack(texCoords))
        end
    end
end

-- Button styling helper using dropdown textures
local BUTTON_TEXTURE = USE_ATLAS and "Interface/Buttons/Dropdown"
    or "Interface\\AddOns\\KeyUI\\Media\\Atlas\\dropdown"

local TEX_COORDS = {
    normal_left = { 0.03125, 0.53125, 0.470703, 0.560547 },
    normal_right = { 0.03125, 0.53125, 0.751953, 0.841797 },
    normal_middle = { 0, 0.5, 0.0957031, 0.185547 },
    hover_left = { 0.03125, 0.53125, 0.283203, 0.373047 },
    hover_right = { 0.03125, 0.53125, 0.376953, 0.466797 },
    hover_middle = { 0, 0.5, 0.00195312, 0.0917969 },
}

local function applyDisabledState(button)
    local disabled = not button:IsEnabled()
    local textColor = disabled and 0.192 or 1
    local textureColor = disabled and 0.4 or 1

    if button._styledText then
        button._styledText:SetTextColor(textColor, textColor, textColor)
    end

    if button._styledHighlightText then
        button._styledHighlightText:SetTextColor(textColor, textColor, textColor)
    end

    if button._styledNormalTextures then
        for _, tex in ipairs(button._styledNormalTextures) do
            tex:SetVertexColor(textureColor, textureColor, textureColor)
        end
    end

    if button._styledHoverTextures then
        for _, tex in ipairs(button._styledHoverTextures) do
            tex:SetVertexColor(textureColor, textureColor, textureColor)
        end
    end
end

local function createTexture(parent, layer, coords, height)
    local tex = parent:CreateTexture(nil, layer)
    tex:SetTexture(BUTTON_TEXTURE)
    tex:SetTexCoord(unpack(coords))
    tex:SetSize(16, height)
    return tex
end

function addon:CreateStyledButton(parent, options)
    options = options or {}
    local button = CreateFrame(options.frameType or "Button", options.name, parent, options.template)

    button:SetSize(options.width or 160, options.height or 30)

    if options.point then
        button:SetPoint(unpack(options.point))
    end

    local fontRatio = options.fontRatio or 1.0
    local font = options.font or addon:GetFont()
    local fontSize = options.fontSize or addon:GetFontSize(fontRatio)
    local textOffsetX = options.textOffsetX or 0
    local textOffsetY = options.textOffsetY or 0
    local textLayer = options.textLayer or "OVERLAY"
    local highlightLayer = options.highlightLayer or "HIGHLIGHT"

    local text = button:CreateFontString(nil, textLayer)
    text:SetFont(font, fontSize)
    text:SetPoint("CENTER", button, "CENTER", textOffsetX, textOffsetY)
    text:SetText(options.label or "")
    text:SetTextColor(1, 1, 1)
    button._styledText = text
    addon:RegisterFontString(text, fontRatio)

    local highlightText = button:CreateFontString(nil, highlightLayer)
    highlightText:SetFont(font, fontSize)
    highlightText:SetPoint("CENTER", button, "CENTER", textOffsetX, textOffsetY)
    highlightText:SetText(options.label or "")
    button._styledHighlightText = highlightText
    addon:RegisterFontString(highlightText, fontRatio)

    local textureHeight = options.textureHeight or 46

    local left = createTexture(button, "ARTWORK", TEX_COORDS.normal_left, textureHeight)
    left:SetPoint("LEFT", button, "LEFT")

    local right = createTexture(button, "ARTWORK", TEX_COORDS.normal_right, textureHeight)
    right:SetPoint("RIGHT", button, "RIGHT")

    local middle = createTexture(button, "ARTWORK", TEX_COORDS.normal_middle, textureHeight)
    middle:SetPoint("LEFT", left, "RIGHT")
    middle:SetPoint("RIGHT", right, "LEFT")

    local hoverLeft = createTexture(button, "HIGHLIGHT", TEX_COORDS.hover_left, textureHeight)
    hoverLeft:SetPoint("LEFT", button, "LEFT")

    local hoverRight = createTexture(button, "HIGHLIGHT", TEX_COORDS.hover_right, textureHeight)
    hoverRight:SetPoint("RIGHT", button, "RIGHT")

    local hoverMiddle = createTexture(button, "HIGHLIGHT", TEX_COORDS.hover_middle, textureHeight)
    hoverMiddle:SetPoint("LEFT", hoverLeft, "RIGHT")
    hoverMiddle:SetPoint("RIGHT", hoverRight, "LEFT")

    button._styledNormalTextures = { left, middle, right }
    button._styledHoverTextures = { hoverLeft, hoverMiddle, hoverRight }

    button:HookScript("OnEnable", applyDisabledState)
    button:HookScript("OnDisable", applyDisabledState)
    applyDisabledState(button)

    return button
end

-- Creates tab buttons with Anniversary compatibility
-- Matches Blizzard's PanelTabButtonTemplate structure
function addon:CreateTabButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(115, 32)

    -- Inactive state: Left piece (matches uiframe-tab-left)
    local left = button:CreateTexture(nil, "BACKGROUND")
    left:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    left:SetSize(35, 36)
    left:SetPoint("TOPLEFT", button, "TOPLEFT", -3, 0)
    left:SetTexCoord(0.015625, 0.5625, 0.816406, 0.957031)
    button.Left = left

    -- Inactive state: Right piece (matches uiframe-tab-right)
    local right = button:CreateTexture(nil, "BACKGROUND")
    right:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    right:SetSize(37, 36)
    right:SetPoint("TOPRIGHT", button, "TOPRIGHT", 7, 0)
    right:SetTexCoord(0.015625, 0.59375, 0.667969, 0.808594)
    button.Right = right

    -- Inactive state: Middle piece (matches _uiframe-tab-center)
    local middle = button:CreateTexture(nil, "BACKGROUND")
    middle:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    middle:SetHeight(36)
    middle:SetPoint("TOPLEFT", left, "TOPRIGHT")
    middle:SetPoint("TOPRIGHT", right, "TOPLEFT")
    middle:SetTexCoord(0, 0.015625, 0.175781, 0.316406)
    button.Middle = middle

    -- Active state: Left piece (matches uiframe-activetab-left)
    local leftActive = button:CreateTexture(nil, "BACKGROUND")
    leftActive:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    leftActive:SetSize(35, 42)
    leftActive:SetPoint("TOPLEFT", button, "TOPLEFT", -1, 0)
    leftActive:SetTexCoord(0.015625, 0.5625, 0.496094, 0.660156)
    leftActive:Hide()
    button.LeftActive = leftActive

    -- Active state: Right piece (matches uiframe-activetab-right)
    local rightActive = button:CreateTexture(nil, "BACKGROUND")
    rightActive:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    rightActive:SetSize(37, 42)
    rightActive:SetPoint("TOPRIGHT", button, "TOPRIGHT", 8, 0)
    rightActive:SetTexCoord(0.015625, 0.59375, 0.324219, 0.488281)
    rightActive:Hide()
    button.RightActive = rightActive

    -- Active state: Middle piece (matches _uiframe-activetab-center)
    local middleActive = button:CreateTexture(nil, "BACKGROUND")
    middleActive:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    middleActive:SetHeight(42)
    middleActive:SetPoint("TOPLEFT", leftActive, "TOPRIGHT")
    middleActive:SetPoint("TOPRIGHT", rightActive, "TOPLEFT")
    middleActive:SetTexCoord(0, 0.015625, 0.00390625, 0.167969)
    middleActive:Hide()
    button.MiddleActive = middleActive

    -- Highlight textures (hover state)
    local leftHighlight = button:CreateTexture(nil, "HIGHLIGHT")
    leftHighlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    leftHighlight:SetSize(35, 36)
    leftHighlight:SetPoint("TOPLEFT", left, "TOPLEFT")
    leftHighlight:SetTexCoord(0.015625, 0.5625, 0.816406, 0.957031)
    leftHighlight:SetBlendMode("ADD")
    leftHighlight:SetAlpha(0.4)
    button.LeftHighlight = leftHighlight

    local rightHighlight = button:CreateTexture(nil, "HIGHLIGHT")
    rightHighlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    rightHighlight:SetSize(37, 36)
    rightHighlight:SetPoint("TOPRIGHT", right, "TOPRIGHT")
    rightHighlight:SetTexCoord(0.015625, 0.59375, 0.667969, 0.808594)
    rightHighlight:SetBlendMode("ADD")
    rightHighlight:SetAlpha(0.4)
    button.RightHighlight = rightHighlight

    local middleHighlight = button:CreateTexture(nil, "HIGHLIGHT")
    middleHighlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    middleHighlight:SetHeight(36)
    middleHighlight:SetPoint("TOPLEFT", middle, "TOPLEFT")
    middleHighlight:SetPoint("TOPRIGHT", middle, "TOPRIGHT")
    middleHighlight:SetTexCoord(0, 0.015625, 0.175781, 0.316406)
    middleHighlight:SetBlendMode("ADD")
    middleHighlight:SetAlpha(0.4)
    button.MiddleHighlight = middleHighlight

    -- Text
    button:SetNormalFontObject("GameFontNormalSmall")
    button:SetHighlightFontObject("GameFontHighlightSmall")
    button:SetDisabledFontObject("GameFontDisableSmall")

    return button
end

-- Creates top tab buttons (for keyboard/controller frames) with Anniversary compatibility
-- Matches Blizzard's PanelTopTabButtonMixin behavior:
-- - Uses BOTTOMLEFT/BOTTOMRIGHT anchors (not TOPLEFT!)
-- - Vertically flipped texture coords (vMax, vMin instead of vMin, vMax)
-- - 75% height of normal tabs
function addon:CreateTopTabButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(115, 32)

    local TOP_TAB_HEIGHT_PERCENT = 0.75

    -- Inactive state: Left piece
    local left = button:CreateTexture(nil, "BACKGROUND")
    left:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    left:SetSize(35, 36 * TOP_TAB_HEIGHT_PERCENT)
    left:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -3, 0)
    left:SetTexCoord(0.015625, 0.5625, 0.957031, 0.816406)  -- V-flipped from CreateTabButton
    button.Left = left

    -- Inactive state: Right piece
    local right = button:CreateTexture(nil, "BACKGROUND")
    right:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    right:SetSize(37, 36 * TOP_TAB_HEIGHT_PERCENT)
    right:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 7, 0)
    right:SetTexCoord(0.015625, 0.59375, 0.808594, 0.667969)  -- V-flipped from CreateTabButton
    button.Right = right

    -- Inactive state: Middle piece
    local middle = button:CreateTexture(nil, "BACKGROUND")
    middle:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    middle:SetHeight(36 * TOP_TAB_HEIGHT_PERCENT)
    middle:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT")
    middle:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
    middle:SetTexCoord(0, 0.015625, 0.316406, 0.175781)  -- V-flipped from CreateTabButton
    button.Middle = middle

    -- Active state: Left piece
    local leftActive = button:CreateTexture(nil, "BACKGROUND")
    leftActive:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    leftActive:SetSize(35, 42 * TOP_TAB_HEIGHT_PERCENT)
    leftActive:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", -1, 0)
    leftActive:SetTexCoord(0.015625, 0.5625, 0.660156, 0.496094)  -- V-flipped from CreateTabButton
    leftActive:Hide()
    button.LeftActive = leftActive

    -- Active state: Right piece
    local rightActive = button:CreateTexture(nil, "BACKGROUND")
    rightActive:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    rightActive:SetSize(37, 42 * TOP_TAB_HEIGHT_PERCENT)
    rightActive:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 8, 0)
    rightActive:SetTexCoord(0.015625, 0.59375, 0.488281, 0.324219)  -- V-flipped from CreateTabButton
    rightActive:Hide()
    button.RightActive = rightActive

    -- Active state: Middle piece
    local middleActive = button:CreateTexture(nil, "BACKGROUND")
    middleActive:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    middleActive:SetHeight(42 * TOP_TAB_HEIGHT_PERCENT)
    middleActive:SetPoint("BOTTOMLEFT", leftActive, "BOTTOMRIGHT")
    middleActive:SetPoint("BOTTOMRIGHT", rightActive, "BOTTOMLEFT")
    middleActive:SetTexCoord(0, 0.015625, 0.167969, 0.00390625)  -- V-flipped from CreateTabButton
    middleActive:Hide()
    button.MiddleActive = middleActive

    -- Highlight textures
    local leftHighlight = button:CreateTexture(nil, "HIGHLIGHT")
    leftHighlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    leftHighlight:SetSize(35, 36 * TOP_TAB_HEIGHT_PERCENT)
    leftHighlight:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT")
    leftHighlight:SetTexCoord(0.015625, 0.5625, 0.957031, 0.816406)  -- V-flipped from CreateTabButton
    leftHighlight:SetBlendMode("ADD")
    leftHighlight:SetAlpha(0.4)
    button.LeftHighlight = leftHighlight

    local rightHighlight = button:CreateTexture(nil, "HIGHLIGHT")
    rightHighlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    rightHighlight:SetSize(37, 36 * TOP_TAB_HEIGHT_PERCENT)
    rightHighlight:SetPoint("BOTTOMRIGHT", right, "BOTTOMRIGHT")
    rightHighlight:SetTexCoord(0.015625, 0.59375, 0.808594, 0.667969)  -- V-flipped from CreateTabButton
    rightHighlight:SetBlendMode("ADD")
    rightHighlight:SetAlpha(0.4)
    button.RightHighlight = rightHighlight

    local middleHighlight = button:CreateTexture(nil, "HIGHLIGHT")
    middleHighlight:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\UIFrameTabs")
    middleHighlight:SetHeight(36 * TOP_TAB_HEIGHT_PERCENT)
    middleHighlight:SetPoint("BOTTOMLEFT", middle, "BOTTOMLEFT")
    middleHighlight:SetPoint("BOTTOMRIGHT", middle, "BOTTOMRIGHT")
    middleHighlight:SetTexCoord(0, 0.015625, 0.316406, 0.175781)  -- V-flipped from CreateTabButton
    middleHighlight:SetBlendMode("ADD")
    middleHighlight:SetAlpha(0.4)
    button.MiddleHighlight = middleHighlight

    -- Text
    button:SetNormalFontObject("GameFontNormalSmall")
    button:SetHighlightFontObject("GameFontHighlightSmall")
    button:SetDisabledFontObject("GameFontDisableSmall")

    return button
end

-- Creates close buttons using redbutton2x atlas (used by Controls frame)
-- Whether a tab button has the six textures of its two looks (Blizzard's tab templates
-- on Retail and Forever, addon:CreateTabButton and addon:CreateTopTabButton elsewhere).
local function has_tab_textures(button)
    return button
        and button.LeftActive and button.MiddleActive and button.RightActive
        and button.Left and button.Middle and button.Right
end

-- Gives a tab button the look of the selected tab (`active`) or of a resting one.
function addon:SetTabButtonActive(button, active)
    if not has_tab_textures(button) then
        return
    end

    button.LeftActive:SetShown(active)
    button.MiddleActive:SetShown(active)
    button.RightActive:SetShown(active)
    button.Left:SetShown(not active)
    button.Middle:SetShown(not active)
    button.Right:SetShown(not active)
    if active then
        -- The template's mouseover glow does not go with the lit tab.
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

-- The tabs on top of the keyboard and the controller frame: Close, Controls and Options,
-- from the right. They light up under the pointer; Controls stays lit while the Controls
-- window is open.
function addon:CreateDeviceTopTabs(frame, device)
    -- Reuse the named font on a rebuild so the font registry, keyed by object, keeps one
    -- entry for it however CreateFont treats a taken name.
    local font_name = device .. "_tab_custom_font"
    local custom_font = _G[font_name] or CreateFont(font_name)
    custom_font:SetFont(addon:GetFont(), addon:GetFontSize(0.75), "OUTLINE")
    addon:RegisterFontString(custom_font, 0.75, false, "OUTLINE")

    local level = frame:GetFrameLevel()

    local function create_tab(label, anchor, anchor_point, x, on_click)
        local button
        if USE_ATLAS then
            button = CreateFrame("Button", nil, frame, "PanelTopTabButtonTemplate")
        else
            button = addon:CreateTopTabButton(frame)
        end
        button:SetPoint("BOTTOMRIGHT", anchor, anchor_point, x, 0)
        button:SetFrameLevel(level - 1)

        button:SetText(label)
        button:SetNormalFontObject(custom_font)
        button:SetHighlightFontObject(custom_font)
        button:SetDisabledFontObject(custom_font)

        local text = button:GetFontString()
        text:ClearAllPoints()
        text:SetPoint("BOTTOM", button, "BOTTOM", 0, 4)
        text:SetTextColor(1, 1, 1) -- Set text color to white

        button:SetScript("OnClick", on_click)

        addon:SetTabButtonActive(button, false)
        button:SetScript("OnEnter", function()
            addon:SetTabButtonActive(button, true)
        end)
        button:SetScript("OnLeave", function()
            addon:SetTabButtonActive(button, false)
        end)
        return button
    end

    frame.close_button = create_tab("Close", frame, "TOPRIGHT", -8, function()
        addon:DiscardLayoutChanges(device)
        if addon.controls_frame then
            addon.controls_frame:Hide()
        end
        addon:SafeHideFrame(frame)
    end)

    frame.controls_button = create_tab("Controls", frame.close_button, "BOTTOMLEFT", -4, function()
        addon:ToggleControlsFrame(frame, device)
    end)
    frame.controls_button:SetScript("OnLeave", function()
        if addon.controls_frame and addon.controls_frame:IsVisible() then
            return
        end
        addon:SetTabButtonActive(frame.controls_button, false)
    end)

    frame.options_button = create_tab("Options", frame.controls_button, "BOTTOMLEFT", -4, function()
        addon:OpenSettings()
    end)
end

function addon:CreateCloseButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(24, 24)

    local texture_path = "Interface\\AddOns\\KeyUI\\Media\\Atlas\\redbutton2x"

    -- Normal state
    local normal = button:CreateTexture(nil, "ARTWORK")
    normal:SetTexture(texture_path)
    normal:SetTexCoord(0.152344, 0.292969, 0.0078125, 0.304688)
    normal:SetAllPoints()
    button:SetNormalTexture(normal)

    -- Pushed state
    local pushed = button:CreateTexture(nil, "ARTWORK")
    pushed:SetTexture(texture_path)
    pushed:SetTexCoord(0.152344, 0.292969, 0.632812, 0.929688)
    pushed:SetAllPoints()
    button:SetPushedTexture(pushed)

    -- Disabled state
    local disabled = button:CreateTexture(nil, "ARTWORK")
    disabled:SetTexture(texture_path)
    disabled:SetTexCoord(0.152344, 0.292969, 0.320312, 0.617188)
    disabled:SetAllPoints()
    button:SetDisabledTexture(disabled)

    -- Highlight state
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture(texture_path)
    highlight:SetTexCoord(0.449219, 0.589844, 0.0078125, 0.304688)
    highlight:SetBlendMode("ADD")
    highlight:SetAllPoints()
    button:SetHighlightTexture(highlight)

    return button
end

-- Creates exit button using 128redbutton atlas (matches ArrowDownButton style)
function addon:CreateExitButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(24, 24)

    local texture_path = "Interface\\AddOns\\KeyUI\\Media\\Atlas\\128redbutton"

    -- Normal state
    local normal = button:CreateTexture(nil, "ARTWORK")
    normal:SetTexture(texture_path)
    normal:SetTexCoord(0.509766, 0.759766, 0.508301, 0.570801)
    normal:SetAllPoints()
    button:SetNormalTexture(normal)

    -- Pushed state
    local pushed = button:CreateTexture(nil, "ARTWORK")
    pushed:SetTexture(texture_path)
    pushed:SetTexCoord(0.509766, 0.759766, 0.571777, 0.634277)
    pushed:SetAllPoints()
    button:SetPushedTexture(pushed)

    -- Disabled state
    local disabled = button:CreateTexture(nil, "ARTWORK")
    disabled:SetTexture(texture_path)
    disabled:SetTexCoord(0.00195312, 0.251953, 0.571777, 0.634277)
    disabled:SetAllPoints()
    button:SetDisabledTexture(disabled)

    -- Highlight state
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture(texture_path)
    highlight:SetTexCoord(0.255859, 0.505859, 0.571777, 0.634277)
    highlight:SetBlendMode("ADD")
    highlight:SetAllPoints()
    button:SetHighlightTexture(highlight)

    return button
end

function addon:CreateArrowUpButton(parent)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(22, 22)

    local texture_path = "Interface\\AddOns\\KeyUI\\Media\\Atlas\\128redbutton"

    -- Normal state
    local normal = button:CreateTexture(nil, "ARTWORK")
    normal:SetTexture(texture_path)
    normal:SetTexCoord(0.576172, 0.826172, 0.316895, 0.254395)
    normal:SetAllPoints()
    button:SetNormalTexture(normal)

    -- Pushed state
    local pushed = button:CreateTexture(nil, "ARTWORK")
    pushed:SetTexture(texture_path)
    pushed:SetTexCoord(0.00195312, 0.251953, 0.507324, 0.444824)
    pushed:SetAllPoints()
    button:SetPushedTexture(pushed)

    -- Disabled state
    local disabled = button:CreateTexture(nil, "ARTWORK")
    disabled:SetTexture(texture_path)
    disabled:SetTexCoord(0.576172, 0.826172, 0.380371, 0.317871)
    disabled:SetAllPoints()
    button:SetDisabledTexture(disabled)

    -- Highlight state
    local highlight = button:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetTexture(texture_path)
    highlight:SetTexCoord(0.576172, 0.826172, 0.443848, 0.381348)
    highlight:SetBlendMode("ADD")
    highlight:SetAllPoints()
    button:SetHighlightTexture(highlight)

    return button
end

-- A layout_current_* container is written as a single named layout. Picking that one
-- entry explicitly keeps an imported profile that somehow carries two from drawing both
-- on top of each other in whatever order pairs() happens to return.
-- It has to be next()'s entry: the layout selector, the open path and delete_layout all
-- take next() as the active layout, and drawing any other one would leave the screen
-- disagreeing with them.
function addon:GetCurrentLayout(container)
    if type(container) ~= "table" then
        return nil
    end

    local _, layout_data = next(container)
    if type(layout_data) == "table" then
        return layout_data
    end
    return nil
end

local function layouts_equal(a, b)
    if a == b then return true end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for key, value in pairs(a) do
        if not layouts_equal(value, b[key]) then return false end
    end
    for key in pairs(b) do
        if a[key] == nil then return false end
    end
    return true
end

-- Remembers where a device frame sits and how large it is drawn, for PlaceDeviceFrame.
function addon:SaveDevicePosition(device)
    local info = addon.DEVICES[device]
    local frame = addon[info.frame]
    if not frame then
        return
    end

    local x, y = frame:GetCenter()
    if not x or not y then
        return
    end

    local saved = keyui_settings[info.position] or {}
    keyui_settings[info.position] = saved
    saved.x = x
    saved.y = y
    saved.scale = frame:GetScale()
end

-- Whether a device has a key on screen that addon:SaveDeviceLayout would save (it saves
-- the visible keys). False, with a line in chat, when it has none: the device frame is closed,
-- or every key was removed. Saving then wrote a layout without keys and made it current.
function addon:HasKeysToSave(device)
    for _, button in ipairs(addon[addon.DEVICES[device].keys]) do
        if button:IsVisible() then
            return true
        end
    end
    print("KeyUI: This layout has no keys on screen, so there is nothing to save.")
    return false
end

-- Whether two layout tables hold the same keys (deep comparison).
function addon:LayoutsEqual(a, b)
    return layouts_equal(a, b)
end

-- The layout to open under `name` when only the name is known (addon:load before the layout
-- menu exists). Custom layouts saved before 4.4.0-beta4 may share a built-in layout's name.
-- layout_current_* holds a copy of whichever one was active (after /reload it is a table
-- of its own), so the custom layout wins when it matches that copy; otherwise the built-in
-- one does, which also picks up changes to a built-in layout in a new KeyUI version.
function addon:ResolveLayoutByName(defaults, edited, current, name)
    local custom = type(edited) == "table" and edited[name] or nil
    local saved = type(current) == "table" and current[name] or nil
    if custom and saved and layouts_equal(custom, saved) then
        return custom
    end
    return (type(defaults) == "table" and defaults[name]) or custom
end

-- Puts a device frame where its saved position says, or at its default place. For a new
-- frame and after a profile import; not in combat, the frames parent secure buttons.
-- The values are finite numbers or absent (NormalizeSettingTypes).
function addon:PlaceDeviceFrame(device)
    local info = addon.DEVICES[device]
    local frame = addon[info.frame]
    if not frame then
        return
    end

    local saved = keyui_settings[info.position] or {}
    keyui_settings[info.position] = saved
    frame:ClearAllPoints()
    if saved.x and saved.y then
        frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", saved.x, saved.y)
        frame:SetScale(saved.scale or 1)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", info.default_x, 0)
        frame:SetScale(1)
    end
end
