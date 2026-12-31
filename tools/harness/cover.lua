-- Line coverage for `check.sh cover`.
--
-- As a module (dofile from run.lua and scenario.lua when KEYUI_COVER names a file):
--   local flush = dofile("cover.lua")(addon_dir, path)   -- start recording
--   flush()                                               -- append "<file>:<line>" lines
-- As a script:
--   lua5.1 cover.lua report <addon dir> <lines file> [file]
-- prints, per addon file of the TOC, how many of its lines with code ran; with [file],
-- the line ranges of that file that did not.

local function record(root, path)
    -- By function: asking for its source on every line made a run take minutes.
    local hit, by_function = {}, setmetatable({}, { __mode = "k" })
    local getinfo = debug.getinfo
    debug.sethook(function(_, line)
        local fn = getinfo(2, "f").func
        local lines = by_function[fn]
        if lines == nil then
            lines = false
            local source = getinfo(2, "S").source
            if source:sub(1, 1) == "@" and source:sub(2, #root + 1) == root
                and not source:find("/tools/", 1, true) then
                local file = source:sub(#root + 2):gsub("^[./]+", "")
                lines = hit[file] or {}
                hit[file] = lines
            end
            by_function[fn] = lines
        end
        if lines then lines[line] = true end
    end, "l")
    return function()
        debug.sethook()
        local out = assert(io.open(path, "a"))
        for file, lines in pairs(hit) do
            for line in pairs(lines) do out:write(file, ":", line, "\n") end
        end
        out:close()
    end
end

-- The lines of a file that hold code, from the compiler's listing.
local function code_lines(path)
    local lines = {}
    local listing = assert(io.popen("luac5.1 -l -l -p '" .. path .. "' 2>/dev/null"))
    for text in listing:lines() do
        local line = text:match("^%s+%d+%s+%[(%d+)%]")
        if line then lines[tonumber(line)] = true end
    end
    listing:close()
    return lines
end

local function report(root, lines_path, only)
    local hit = {}
    for text in io.lines(lines_path) do
        local file, line = text:match("^(.*):(%d+)$")
        hit[file] = hit[file] or {}
        hit[file][tonumber(line)] = true
    end
    local files = {}
    for text in io.lines(root .. "/KeyUI.toc") do
        text = text:gsub("\r", ""):gsub("%s+$", ""):gsub("\\", "/")
        if text:match("%.lua$") and not text:match("^#") and not text:match("^Libs/")
            and not text:match("^Layouts/") then
            files[#files + 1] = text
        end
    end
    local all_code, all_ran = 0, 0
    for _, file in ipairs(files) do
        local code, ran, missed = code_lines(root .. "/" .. file), hit[file] or {}, {}
        local total, covered = 0, 0
        for line in pairs(code) do
            total = total + 1
            if ran[line] then covered = covered + 1 else missed[#missed + 1] = line end
        end
        all_code, all_ran = all_code + total, all_ran + covered
        if not only then
            print(("%-26s %5d of %5d lines  %3d %%"):format(file, covered, total,
                total > 0 and math.floor(covered * 100 / total) or 100))
        elseif only == file then
            table.sort(missed)
            local ranges, first, last = {}, nil, nil
            for _, line in ipairs(missed) do
                if last and line <= last + 2 then
                    last = line
                else
                    if first then ranges[#ranges + 1] = first == last and tostring(first) or (first .. "-" .. last) end
                    first, last = line, line
                end
            end
            if first then ranges[#ranges + 1] = first == last and tostring(first) or (first .. "-" .. last) end
            print(file .. ", lines that did not run: " .. table.concat(ranges, " "))
        end
    end
    if not only then
        print(("%-26s %5d of %5d lines  %3d %%"):format("all", all_ran, all_code,
            math.floor(all_ran * 100 / all_code)))
    end
end

if arg and arg[1] == "report" then
    report(arg[2], arg[3], arg[4])
    return
end
return record
