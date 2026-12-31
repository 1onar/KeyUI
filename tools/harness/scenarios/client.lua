-- Which client KeyUI takes itself to run on (VersionCompat.lua).
local T = ...
local H, addon = T.H, T.addon

T.login(T.settings())

-- addon.VERSION as VersionCompat.lua builds it on a client of that interface number and game.
local function detect(interface, project_id, camelot)
    local restore = H.set_client(interface, project_id, camelot)
    local probe = {}
    assert(loadfile(T.addon_dir .. "/VersionCompat.lua"))("KeyUI", probe)
    restore()
    return probe.VERSION
end

local function kind(version)
    return (version.isRetail and "retail" or "") .. (version.isForever and "forever" or "")
        .. (version.isClassic and "classic" or "") .. (version.isModern and " modern" or "")
        .. (version.USE_ATLAS and " atlas" or "")
end

T.case("the client of this run", function()
    local version = addon.VERSION
    local expected = ({ retail = "retail modern atlas", forever = "forever modern atlas" })[H.flavor] or "classic"
    T.check(kind(version) == expected, "%s is taken for '%s'", H.flavor, kind(version))
    local named = ({ retail = "Retail", forever = "Forever", mists = "MoP Classic", anniversary = "Anniversary",
        classic_era = "Classic Era" })[H.flavor]
    T.check(version.string == ("%s (Build %d)"):format(named, version.build), "the client is called %s", tostring(version.string))
    T.check(addon.compat.has_event("BINDINGS_LOADED") == (H.flavor ~= "mists" and H.flavor ~= "classic_era"),
        "BINDINGS_LOADED: %s", tostring(addon.compat.has_event("BINDINGS_LOADED")))
    T.check(addon.compat.has_event("PLAYER_LOGIN") == true, "an event without a rule is not taken to exist")
end)

T.case("Forever by its game, not only by its interface number", function()
    -- { what, interface, WOW_PROJECT_ID, WOW_PROJECT_CAMELOT, expected }
    for _, client in ipairs({
        { "Forever", 16001, 18, 18, "forever modern atlas" },
        { "Forever on a later interface number", 17000, 18, 18, "forever modern atlas" },
        { "Forever on an interface number of Anniversary", 20600, 18, 18, "forever modern atlas" },
        { "Forever without the constants", 16001, nil, nil, "forever modern atlas" },
        { "Forever with another project id", 16001, 1, nil, "forever modern atlas" },
        { "Retail", 120107, 1, nil, "retail modern atlas" },
        { "Classic Era", 11509, 2, nil, "classic" },
        { "Anniversary", 20506, 5, nil, "classic" },
        { "MoP Classic", 50504, 19, nil, "classic" },
        { "a client without a project id", 11509, nil, nil, "classic" },
    }) do
        local version = detect(client[2], client[3], client[4])
        T.check(kind(version) == client[5], "%s is taken for '%s'", client[1], kind(version))
    end
    local later = detect(20600, 18, 18)
    T.check(later.string == "Forever (Build 20600)" and not later.isVanilla and not later.isAnniversary and not later.isMoP,
        "Forever on an interface number of Anniversary is called %s, Anniversary %s", tostring(later.string),
        tostring(later.isAnniversary))
    T.check(select(4, GetBuildInfo()) == addon.VERSION.build, "the client of the run was not put back")
end)
