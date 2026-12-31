-- Finds globals the addon reads or writes without their being known: a misspelled name, a
-- WoW global missing from tools/luacheck/wow_globals.lua, or a local that stayed behind
-- when code moved to another file (it compiles, and is nil when the line runs).
--
--   lua5.1 tools/globals-check.lua [repository root]
--
-- The same rule luacheck applies in CI ("accessing undefined variable"), from the same
-- lists: this reads .luacheckrc. It needs nothing but luac5.1, so it runs wherever the
-- harness runs (tools/harness/check.sh calls it). luacheck still does the rest: unused
-- variables, shadowing, deprecated names outside their fallbacks.

local root = arg[1] or "."

-- .luacheckrc is Lua; run it for its tables.
local config = setmetatable({ files = {} }, { __index = _G })
local rc = assert(loadfile(root .. "/.luacheckrc"))
setfenv(rc, config)
do
    local real_dofile = dofile
    config.dofile = function(path) return real_dofile(root .. "/" .. path) end
    rc()
end

local LUA51 = {
    "_G", "_VERSION", "arg", "assert", "collectgarbage", "dofile", "error", "gcinfo", "getfenv",
    "getmetatable", "ipairs", "load", "loadfile", "loadstring", "module", "newproxy", "next",
    "pairs", "pcall", "print", "rawequal", "rawget", "rawset", "require", "select", "setfenv",
    "setmetatable", "tonumber", "tostring", "type", "unpack", "xpcall",
    "coroutine", "debug", "io", "math", "os", "package", "string", "table",
}

local function set_of(...)
    local set = {}
    for i = 1, select("#", ...) do
        for _, name in ipairs((select(i, ...)) or {}) do set[name] = true end
    end
    return set
end

local function excluded(file)
    for _, prefix in ipairs(config.exclude_files or {}) do
        if file:sub(1, #prefix) == prefix then return true end
    end
    return false
end

-- Files not committed yet count too.
local listing = assert(io.popen("git -C '" .. root .. "' ls-files --cached --others --exclude-standard '*.lua'"))
local files = {}
for file in listing:lines() do
    if not excluded(file) then files[#files + 1] = file end
end
listing:close()

local found = 0
for _, file in ipairs(files) do
    local own = config.files[file] or {}
    local writable = set_of(config.globals, own.globals)
    local readable = set_of(LUA51, config.globals, config.read_globals, own.globals, own.read_globals)
    local seen = {}
    local code = assert(io.popen("luac5.1 -l -l -p '" .. root .. "/" .. file .. "'"))
    for text in code:lines() do
        local line, op, name = text:match("^%s+%d+%s+%[(%d+)%]%s+([GS]ETGLOBAL)%s+.-; (%S+)")
        if name then
            local ok = op == "GETGLOBAL" and readable[name] or writable[name]
            if not ok and not seen[op .. name] then
                seen[op .. name] = true
                found = found + 1
                print(("%s:%s: %s undefined global '%s'"):format(file, line,
                    op == "GETGLOBAL" and "reads" or "writes", name))
            end
        end
    end
    code:close()
end

io.stderr:write(("globals: %d files, %d undefined global(s)\n"):format(#files, found))
os.exit(found > 0 and 1 or 0)
