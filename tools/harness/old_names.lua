-- Not part of the addon. `check.sh diff <ref>` runs the working tree through the session
-- of <ref>, and a session from before 4.8 calls the functions each device had of its own.
-- check.sh loads this file after the addon for that run, so the old session still finds
-- them; each one only passes on to the function that replaced it.
local _, addon = ...

for _, device in ipairs(addon.DEVICE_ORDER) do
    addon["select_" .. device .. "_layout"] = function(self, name)
        return self:SelectLayout(device, name)
    end
    addon["select_custom_" .. device .. "_layout"] = function(self, name, layout)
        return self:SelectLayout(device, name, layout)
    end
    addon["discard_" .. device .. "_changes"] = function(self)
        return self:DiscardLayoutChanges(device)
    end
end
