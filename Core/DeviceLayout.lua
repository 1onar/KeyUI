local _, addon = ...

-- The layout a device shows: making one current, taking one by name or from the layout
-- menu, saving the keys on screen as one, and giving up an edit. `device` is "keyboard", "mouse" or "controller"; what
-- differs between them by name comes from addon.DEVICES.

local DEVICES = addon.DEVICES

-- Whether the layout of a device is being edited: unlocked, or changed and not saved yet.
function addon:IsEditingLayout(device)
    local info = DEVICES[device]
    return addon[info.locked] == false or addon[info.edited] == true
end

-- Makes `layout` the one the device shows, under `name`. The keys follow with the next
-- addon:refresh_layouts.
function addon:SetCurrentLayout(device, name, layout)
    local info = DEVICES[device]
    local current = keyui_settings[info.layout_current]
    wipe(current)
    current[name] = layout
    -- RenameLayout follows currentboard.
    keyui_settings[info.keybind].currentboard = name
    if device == "controller" then
        addon:SyncControllerSystem()
    end
end

-- Makes the layout called `layout_name` current: a built-in one, a custom one, or the
-- one the device shows already. For a device whose layout menu has not been built.
function addon:UseLayoutByName(device, layout_name)
    if not layout_name or layout_name == "" then
        return
    end
    local info = DEVICES[device]

    if addon:IsEditingLayout(device) then
        addon:DiscardLayoutChanges(device)
    end

    local layout = addon:ResolveLayoutByName(addon[info.defaults],
        keyui_settings[info.layout_edited], keyui_settings[info.layout_current], layout_name)
    if not layout then
        print("Error: " .. info.label .. " layout " .. layout_name .. " not found.")
        return
    end

    addon:SetCurrentLayout(device, layout_name, layout)
end

-- An entry of the layout menu: shows `layout` under `name`. Without `layout` the built-in
-- layout of that name.
function addon:SelectLayout(device, name, layout)
    if addon:IsEditingLayout(device) then
        addon:DiscardLayoutChanges(device)
    end
    addon:SetCurrentLayout(device, name, layout or addon[DEVICES[device].defaults][name])
    addon:refresh_layouts()
end

-- Saves the keys on screen as the custom layout `layout_name` and makes it current.
-- Returns true once saved, false for a refused name, "pending" while the player is asked
-- whether to replace another custom layout (`force` skips that question).
function addon:SaveDeviceLayout(device, layout_name, force)
    if not addon:HasKeysToSave(device) then
        return false
    end
    local name, pending = addon:CheckLayoutSaveName(device, layout_name, force)
    if not name then
        return pending or false
    end
    local info = DEVICES[device]

    print("KeyUI: Saved the new " .. device .. " layout '" .. name .. "'.")

    local layout = addon[info.capture_layout](addon)
    keyui_settings[info.layout_edited][name] = layout
    addon:SetCurrentLayout(device, name, layout)

    addon[info.edited] = false
    if addon[info.frame].edit_frame then
        addon[info.frame].edit_frame:Hide()
    end

    -- Refresh the keys and update the dropdown menu
    addon:refresh_layouts()

    if addon[info.selector] then
        addon[info.selector]:SetDefaultText(name)
    end
    return true
end

-- Gives up the edit of a device's layout: locks it again and puts the keys back where
-- the layout has them.
function addon:DiscardLayoutChanges(device)
    local info = DEVICES[device]
    -- Nothing moved while the device stayed locked and unedited, so the keys on screen
    -- already match the saved layout. Rebuilding them anyway made every close button run
    -- a full refresh_layouts right before hiding the frame.
    local needs_rebuild = addon:IsEditingLayout(device)

    if addon[info.edited] == true then
        print("KeyUI: Changes discarded.")
    end

    addon[info.locked] = true
    -- The key still under the pointer gets no OnLeave; stop it taking key input now.
    addon:ReleaseKeyCapture()

    addon[info.edited] = false
    if addon[info.frame].edit_frame then
        addon[info.frame].edit_frame:Hide()
    end

    -- With the edit gone the question about it has nothing left to ask.
    if not addon:GetEditedDevice() then
        addon:HideEditResumePrompt()
    end
    addon:HideLayoutEditDialogs()

    if needs_rebuild then
        addon:refresh_layouts()
    end
end
