local _, addon = ...

-- Whether Blizzard's pointer-arrow templates are available. They live in
-- Blizzard_TutorialTemplates, which only Retail and Forever ship and which is load-on-demand
-- there, so this can change during a session. The probe used to create a real frame on
-- UIParent with the template just to see whether that raised, and left it behind.
-- GetTemplateInfo returns nil for an unknown template in practice (ActionButton.lua relies
-- on that as well); the pcall only guards against it raising instead, and builds nothing.
local function has_template(template_name)
    local ok, info = pcall(C_XMLUtil.GetTemplateInfo, template_name)
    return ok and info ~= nil
end

local ATLAS = "Interface\\AddOns\\KeyUI\\Media\\Atlas\\newplayerexperienceparts"

-- The animated arrow of a hint. Retail and Forever have Blizzard's pointer templates; the
-- other clients get the same arrow built from the extracted textures.
local ARROWS = {
    Down = {
        template = "Tutorial_PointerDown",
        arrow = { 0.735352, 0.766602, 0.254883, 0.317383 }, -- NPE_ArrowDown
        glow = { 0.767578, 0.798828, 0.254883, 0.317383 },  -- NPE_ArrowDownGlow
        offset = { 0, -50 },
    },
    Left = {
        template = "Tutorial_PointerLeft",
        arrow = { 0.799805, 0.831055, 0.254883, 0.317383 }, -- NPE_ArrowLeft
        glow = { 0.832031, 0.863281, 0.254883, 0.317383 },  -- NPE_ArrowLeftGlow
        offset = { -50, 0 },
    },
}

-- Returns the arrow, not anchored yet, and whether it came from Blizzard's template.
local function create_arrow(parent, direction)
    local spec = ARROWS[direction]
    if has_template(spec.template) then
        local arrow = CreateFrame("Frame", nil, parent, spec.template)
        if arrow.Anim then
            arrow.Anim:Play()
        end
        return arrow, true
    end

    local arrow = CreateFrame("Frame", nil, parent)
    arrow:SetSize(64, 64)
    arrow:SetAlpha(0)

    local arrow_texture = arrow:CreateTexture(nil, "BACKGROUND")
    arrow_texture:SetTexture(ATLAS)
    arrow_texture:SetTexCoord(unpack(spec.arrow))
    arrow_texture:SetAllPoints()

    local glow_texture = arrow:CreateTexture(nil, "OVERLAY")
    glow_texture:SetTexture(ATLAS)
    glow_texture:SetTexCoord(unpack(spec.glow))
    glow_texture:SetAlpha(0.75)
    glow_texture:SetBlendMode("ADD")
    glow_texture:SetAllPoints()

    -- Animation: move towards the target while fading in and out, over and over.
    local group = arrow:CreateAnimationGroup()
    arrow.Anim = group

    local translation = group:CreateAnimation("Translation")
    translation:SetOffset(spec.offset[1], spec.offset[2])
    translation:SetDuration(1)
    translation:SetOrder(1)
    translation:SetSmoothing("OUT")

    local alpha_in = group:CreateAnimation("Alpha")
    alpha_in:SetFromAlpha(0)
    alpha_in:SetToAlpha(1)
    alpha_in:SetDuration(0.1)
    alpha_in:SetOrder(1)

    local alpha_out = group:CreateAnimation("Alpha")
    alpha_out:SetFromAlpha(1)
    alpha_out:SetToAlpha(0)
    alpha_out:SetDuration(0.9)
    alpha_out:SetStartDelay(0.1)
    alpha_out:SetOrder(1)
    alpha_out:SetSmoothing("IN")

    group:SetScript("OnFinished", function(self)
        self:Play()
    end)
    group:Play()

    return arrow, false
end

local function create_hint(parent, text)
    local hint = CreateFrame("Frame", nil, parent, "GlowBoxTemplate")
    hint:SetSize(200, 50)
    hint:SetFrameStrata("TOOLTIP")

    local label = hint:CreateFontString(nil, "ARTWORK", "GameFontWhite")
    label:SetPoint("CENTER", hint, "CENTER")
    label:SetText(text)
    return hint
end

-- The two hints, and the buttons whose OnClick carries a tutorial hook already (a hook
-- cannot be taken off again, and the buttons outlive a hint).
local first_hint, layout_hint
local hooked = {}

-- Where the first hint points: at the way to the Controls window. Keyboard and controller
-- have a Controls tab; on the mouse, Controls is an entry of its arrow menu. The mouse
-- used to be looked up under controls_button as well, which it does not have, so somebody
-- who shows the mouse only never saw the tutorial.
local FIRST_HINT_TARGETS = {
    { frame = "keyboard_frame", button = "controls_button", text = "Click here to begin!" },
    { frame = "mouse_image", button = "menu_button", text = "Click here, then Controls" },
    { frame = "controller_frame", button = "controls_button", text = "Click here to begin!" },
}

-- First hint: on the first device on screen. Called by addon:load until one was shown.
function addon:create_tutorial_frame1()
    local frame, button, text
    for _, target in ipairs(FIRST_HINT_TARGETS) do
        local candidate = addon[target.frame] and addon[target.frame][target.button]
        if candidate and candidate:IsVisible() then
            frame, button, text = addon[target.frame], candidate, target.text
            break
        end
    end
    if not button then
        return
    end

    -- One from before a Full Reset.
    if first_hint then
        first_hint:Hide()
    end
    first_hint = create_hint(frame, text)
    first_hint:SetPoint("BOTTOM", button, "CENTER", 0, 70)
    local arrow, from_template = create_arrow(first_hint, "Down")
    arrow:SetPoint("TOP", first_hint, "CENTER", 0, from_template and 0 or 23)
    addon.tutorial_frame1 = first_hint

    if not hooked[button] then
        hooked[button] = true
        button:HookScript("OnClick", function()
            if first_hint then
                first_hint:Hide()
            end
        end)
    end

    addon.tutorial_frame1_created = true
end

-- Second hint: next to the layout menu of the Controls window, for the tab that is shown.
-- Called whenever that menu is put in place (addon:switch_layout_selector); clicking the
-- menu completes the tutorial.
function addon:UpdateTutorialLayoutHint()
    if keyui_settings.tutorial_completed == true then
        if layout_hint then
            layout_hint:Hide()
        end
        return
    end

    local controls = addon.controls_frame
    local tab = addon.DEVICES[addon.active_control_tab]
    local selector = tab and addon[tab.selector]
    if not controls or not selector or not selector:IsVisible() then
        return
    end

    -- The Controls window is open, whichever way it was found.
    if first_hint then
        first_hint:Hide()
    end

    -- A profile import or a reset builds the Controls window anew.
    if not layout_hint or layout_hint:GetParent() ~= controls then
        if layout_hint then
            layout_hint:Hide()
        end
        layout_hint = create_hint(controls, "Click to select a layout")
        local arrow, from_template = create_arrow(layout_hint, "Left")
        if from_template then
            arrow:SetFrameStrata("TOOLTIP")
        end
        layout_hint.arrow = arrow
        addon.tutorial_frame2 = layout_hint
    end
    layout_hint:ClearAllPoints()
    layout_hint:SetPoint("LEFT", selector, "RIGHT", 70, 0)
    layout_hint.arrow:ClearAllPoints()
    layout_hint.arrow:SetPoint("LEFT", selector, "RIGHT", 30, 0)
    layout_hint:Show()

    if not hooked[selector] then
        hooked[selector] = true
        selector:HookScript("OnClick", function()
            if layout_hint and layout_hint:IsShown() then
                layout_hint:Hide()
                keyui_settings.tutorial_completed = true
            end
        end)
    end

    addon.tutorial_frame2_created = true
end
