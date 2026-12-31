local _, addon = ...

-- Initialize SavedVariables for KeyUI settings
keyui_settings = keyui_settings or {}
addon.SETTINGS_SCHEMA_VERSION = addon.SETTINGS_SCHEMA_VERSION or 1
addon.UI_CONSTANTS = addon.UI_CONSTANTS or {
    controls_height_collapsed = 200,
    controls_height_expanded = 400,
}

local function set_if_nil(setting, default)
    if keyui_settings[setting] == nil then
        keyui_settings[setting] = default
    end
end

-- Initialize general settings with default values if they are nil
function addon:InitializeGeneralSettings()
    -- Migrate old setting to new name
    if keyui_settings.prevent_esc_close ~= nil then
        keyui_settings.close_on_esc = not keyui_settings.prevent_esc_close
        keyui_settings.prevent_esc_close = nil
    end

    -- "Stay open in combat" became one of three combat modes. The old key decides
    -- whenever it is there, not only while combat_mode is unset: an imported profile has
    -- been through NormalizeSettingTypes by now, which gave it a combat_mode already.
    if keyui_settings.stay_open_in_combat ~= nil then
        keyui_settings.combat_mode = keyui_settings.stay_open_in_combat == true and "stay" or "close"
        keyui_settings.stay_open_in_combat = nil
    end

    set_if_nil("show_keyboard", false)
    set_if_nil("show_mouse", false)
    set_if_nil("show_controller", false)
    set_if_nil("show_keyboard_background", true)
    set_if_nil("fill_keyboard_gaps", false)
    set_if_nil("show_mouse_graphic", true)
    set_if_nil("show_controller_background", true)
    set_if_nil("combat_mode", "close")
    set_if_nil("show_pushed_texture", true)
    set_if_nil("close_on_esc", true)
    set_if_nil("keyboard_position", {})
    set_if_nil("mouse_position", {})
    set_if_nil("controller_position", {})
    set_if_nil("minimap", { hide = false })
    set_if_nil("show_empty_binds", false)
    set_if_nil("show_interface_binds", false)
    set_if_nil("tutorial_completed", false)
    set_if_nil("listen_to_modifier", true)
    set_if_nil("dynamic_modifier", false)
    set_if_nil("controls_expanded", false)
    set_if_nil("font_face", "Expressway")
    set_if_nil("font_base_size", 16)
    set_if_nil("show_keypress_highlight", true)
    set_if_nil("show_actionbar_mode", true)
    set_if_nil("show_charge_cooldown", true)
    set_if_nil("show_loc_cooldown", true)
    set_if_nil("show_attack_flash", true)
    set_if_nil("show_proc_glow", true)
    set_if_nil("show_equipped_border", true)
    set_if_nil("show_pet_autocast", true)
    set_if_nil("position_locked", false)
    set_if_nil("click_through", false)
    set_if_nil("frame_buttons", "transparent")
    set_if_nil("key_style", "keycap")
    set_if_nil("key_opacity", 1)
    set_if_nil("performance_debug", false)
    set_if_nil("schema_version", addon.SETTINGS_SCHEMA_VERSION)

    if self.NormalizeSettingTypes then
        local ok, err = self:NormalizeSettingTypes(keyui_settings)
        if not ok and err == "Settings schema is newer than this addon version." then
            -- Keep addon usable after downgrades by re-normalizing to current schema defaults.
            keyui_settings.schema_version = addon.SETTINGS_SCHEMA_VERSION
            ok, err = self:NormalizeSettingTypes(keyui_settings)
        end
        if not ok and type(err) == "string" then
            print("KeyUI: Settings normalization warning - " .. err)
        end
    end
end

-- Initialize key binding and layout settings
function addon:InitializeKeyBindSettings()
    keyui_settings.key_bind_settings_keyboard = keyui_settings.key_bind_settings_keyboard or {}
    keyui_settings.key_bind_settings_mouse = keyui_settings.key_bind_settings_mouse or {}
    keyui_settings.key_bind_settings_controller = keyui_settings.key_bind_settings_controller or {}
    keyui_settings.layout_current_keyboard = keyui_settings.layout_current_keyboard or {}
    keyui_settings.layout_current_mouse = keyui_settings.layout_current_mouse or {}
    keyui_settings.layout_current_controller = keyui_settings.layout_current_controller or {}
    keyui_settings.layout_edited_keyboard = keyui_settings.layout_edited_keyboard or {}
    keyui_settings.layout_edited_mouse = keyui_settings.layout_edited_mouse or {}
    keyui_settings.layout_edited_controller = keyui_settings.layout_edited_controller or {}

    -- A layout whose rows are not numbered 1..n would raise in the key generators.
    if self.RepairSavedLayouts then
        self:RepairSavedLayouts(keyui_settings)
    end
end

-- Initialize all settings
function addon:InitializeSettings()
    -- The saved variables load after this file ran. A file edited by hand or damaged can
    -- leave something else than a table here; start over then, every line below indexes it.
    if type(keyui_settings) ~= "table" then
        keyui_settings = {}
    end
    self:InitializeGeneralSettings()
    self:InitializeKeyBindSettings()
end

-- What the files of Core/ share with each other (helpers that are locals of one file and
-- needed in another). Not an interface: nothing outside KeyUI should read it.
addon.internal = {}

-- The three devices. Whatever differs between them only by a name is looked up here: the
-- fields of the addon table and the keys of keyui_settings that belong to a device.
--   label                 for messages ("Keyboard")
--   keys, frame, ...      fields of the addon table: the key buttons on screen, the frame
--                         that is shown and hidden, the edit state, the layout dropdown,
--                         the built-in layouts
--   show, layout_*, ...   keys of keyui_settings
--   default_x             where the frame sits until it is moved, from the screen centre
addon.DEVICE_ORDER = { "keyboard", "mouse", "controller" }
addon.DEVICES = {
    keyboard = {
        name = "keyboard", label = "Keyboard",
        keys = "keys_keyboard", frame = "keyboard_frame", visible = "is_keyboard_visible",
        locked = "keyboard_locked", edited = "keys_keyboard_edited",
        selector = "keyboard_selector", defaults = "default_keyboard_layouts",
        show = "show_keyboard", layout_current = "layout_current_keyboard",
        layout_edited = "layout_edited_keyboard", keybind = "key_bind_settings_keyboard",
        position = "keyboard_position", default_x = -300,
    },
    mouse = {
        name = "mouse", label = "Mouse",
        keys = "keys_mouse", frame = "mouse_image", visible = "is_mouse_visible",
        locked = "mouse_locked", edited = "keys_mouse_edited",
        selector = "mouse_selector", defaults = "default_mouse_layouts",
        show = "show_mouse", layout_current = "layout_current_mouse",
        layout_edited = "layout_edited_mouse", keybind = "key_bind_settings_mouse",
        position = "mouse_position", default_x = 450,
    },
    controller = {
        name = "controller", label = "Controller",
        keys = "keys_controller", frame = "controller_frame", visible = "is_controller_visible",
        locked = "controller_locked", edited = "keys_controller_edited",
        selector = "controller_selector", defaults = "default_controller_layouts",
        show = "show_controller", layout_current = "layout_current_controller",
        layout_edited = "layout_edited_controller", keybind = "key_bind_settings_controller",
        position = "controller_position", default_x = 0,
    },
}

-- Calls fn(button, ...) for every key of every device, keyboard first, and returns how
-- many calls returned a true value. fn may also be the name of a method of the addon,
-- called as addon:<name>(button, ...). With on_screen_only, a device whose frame is
-- closed is left out (its keys would be drawn for nothing).
function addon:ForEachKey(fn, on_screen_only, ...)
    local method = type(fn) == "string" and addon[fn] or nil
    local count = 0
    for _, device in ipairs(addon.DEVICE_ORDER) do
        local info = addon.DEVICES[device]
        if not on_screen_only or addon[info.visible] ~= false then
            local keys = addon[info.keys]
            for i = 1, #keys do
                local hit
                if method then
                    hit = method(addon, keys[i], ...)
                else
                    hit = fn(keys[i], ...)
                end
                if hit then
                    count = count + 1
                end
            end
        end
    end
    return count
end

-- Initialize global variables
addon.keys_keyboard = {}
addon.keys_mouse = {}
addon.keys_controller = {}

addon.keyboard_locked = true
addon.mouse_locked = true
addon.controller_locked = true

addon.keys_keyboard_edited = false
addon.keys_mouse_edited = false
addon.keys_controller_edited = false

addon.controller_system = nil

addon.open = false
addon.in_combat = false
-- Set while KeyUI is hidden and due to come back (addon:Suspend in Core/Combat.lua).
addon.suspension = nil
addon.retail_action_block_warned_this_combat = false

-- Numbers, not tables: addon:get_action_button_slot compares both against numbers
-- (`>= 2`, `== 5`), which raises "attempt to compare table with number". PLAYER_LOGIN
-- overwrites them with the real values; these are the neutral defaults it starts from.
addon.bonusbar_offset = 0
addon.current_actionbar_page = 1

addon.modif = addon.modif or { ALT = false, CTRL = false, SHIFT = false }
addon.current_modifier_string = ""
addon.short_modifier_string = ""
addon.alt_checkbox = false
addon.ctrl_checkbox = false
addon.shift_checkbox = false

addon.active_control_tab = ""

addon.tutorial_frame1_created = false
addon.tutorial_frame2_created = false

addon.deferred_ui_updates = addon.deferred_ui_updates or {
    refresh_layouts = false,
    apply_click_through = false,
}

-- Spellbook data (loaded on demand via load_spellbook)
addon.spells = {}

-- Font system
addon.FONT_OPTIONS = {
    ["Expressway"] = {
        regular = "Interface\\AddOns\\KeyUI\\Media\\Fonts\\Expressway Regular.TTF",
        condensed = "Interface\\AddOns\\KeyUI\\Media\\Fonts\\Expressway Condensed.TTF",
    },
    ["System Default"] = {
        regular = STANDARD_TEXT_FONT,
        condensed = STANDARD_TEXT_FONT,
    },
    ["Friz Quadrata"] = {
        regular = "Fonts\\FRIZQT__.TTF",
        condensed = "Fonts\\FRIZQT__.TTF",
    },
    ["Arial Narrow"] = {
        regular = "Fonts\\ARIALN.TTF",
        condensed = "Fonts\\ARIALN.TTF",
    },
    ["Morpheus"] = {
        regular = "Fonts\\MORPHEUS.TTF",
        condensed = "Fonts\\MORPHEUS.TTF",
    },
    ["Skurri"] = {
        regular = "Fonts\\SKURRI.TTF",
        condensed = "Fonts\\SKURRI.TTF",
    },
}

addon.FONT_OPTIONS_ORDER = { "Expressway", "System Default", "Friz Quadrata", "Arial Narrow", "Morpheus", "Skurri" }

function addon:GetFont()
    local entry = self.FONT_OPTIONS[keyui_settings.font_face]
    return entry and entry.regular or self.FONT_OPTIONS["Expressway"].regular
end

function addon:GetCondensedFont()
    local entry = self.FONT_OPTIONS[keyui_settings.font_face]
    return entry and entry.condensed or self.FONT_OPTIONS["Expressway"].condensed
end

function addon:GetFontSize(ratio)
    return math.floor((keyui_settings.font_base_size or 16) * ratio + 0.5)
end

-- Keyed by the font string itself, so re-registering one -- which the named CreateFont
-- objects do on every rebuild -- replaces its entry instead of adding a second.
addon._fontRegistry = {}

function addon:RegisterFontString(fontString, ratio, isCondensed, flags)
    self._fontRegistry[fontString] = {
        ratio = ratio,
        condensed = isCondensed or false,
        flags = flags,
    }
end

-- A settings reset discards whole frames. Drop their font strings with them, or the
-- registry holds the orphans forever and RefreshAllFonts keeps restyling them.
-- Takes a set of owners ({ [frame] = true }), so a reset walks the registry once per
-- batch rather than once per discarded key button.
function addon:ReleaseFontStrings(owners)
    if not owners or next(owners) == nil then return end

    for fontString in pairs(self._fontRegistry) do
        local node = fontString.GetParent and fontString:GetParent()
        while node do
            if owners[node] then
                self._fontRegistry[fontString] = nil
                break
            end
            node = node.GetParent and node:GetParent()
        end
    end
end

function addon:RefreshAllFonts()
    local regular, condensed = self:GetFont(), self:GetCondensedFont()
    for fontString, entry in pairs(self._fontRegistry) do
        local path = entry.condensed and condensed or regular
        local size = self:GetFontSize(entry.ratio)
        fontString:SetFont(path, size, entry.flags or "")
    end

    -- The key captions (short_key) are not in the registry: update_button_key_text picks
    -- their font per key, regular or condensed by text length. Redraw the keys so they
    -- follow -- once per frame, since the size slider calls this on every step.
    if self.open and not self.font_refresh_scheduled then
        self.font_refresh_scheduled = true
        C_Timer.After(0, function()
            addon.font_refresh_scheduled = false
            if addon.open then
                addon:refresh_keys()
            end
        end)
    end
end
