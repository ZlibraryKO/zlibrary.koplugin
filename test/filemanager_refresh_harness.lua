-- After a download on the Close path, does _notifyLibraryAfterDownload broadcast
-- BookMetadataChanged on the next tick and repaint FileManager if it is open?

local PLUGIN = assert(arg[1], "usage: luajit filemanager_refresh_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local DOWNLOAD = PLUGIN .. "/zlibrary/download.lua"

local function build(instance)
    local rec = { ticks = 0, events = {}, dirtied = 0, required = {} }
    local fm = { instance = instance }
    local env = {
        UIManager = {
            nextTick = function(_, fn) rec.ticks = rec.ticks + 1; fn() end,
            broadcastEvent = function(_, ev) rec.events[#rec.events + 1] = ev end,
            setDirty = function(_, target, mode)
                rec.dirtied = rec.dirtied + 1
                rec.dirty_target = target
                rec.dirty_mode = mode
            end,
        },
        require = function(name)
            rec.required[#rec.required + 1] = name
            if name == "ui/event" then
                return {
                    new = function(_, ev_name)
                        return { name = ev_name }
                    end,
                }
            elseif name == "apps/filemanager/filemanager" then
                return fm
            end
            error("unexpected require: " .. tostring(name))
        end,
    }
    rec.fn = support.extract_function(DOWNLOAD, "_notifyLibraryAfterDownload", env)
    return rec
end

-- ---------------------------------------------------------------- FileManager open
do
    local instance = {}
    local rec = build(instance)
    rec.fn()
    r.check("the notification is deferred to the next tick", rec.ticks == 1,
            "nextTick called " .. rec.ticks .. " times")
    r.check("it broadcasts BookMetadataChanged exactly once",
            #rec.events == 1 and rec.events[1].name == "BookMetadataChanged",
            "events=" .. tostring(#rec.events))
    r.check("FileManager is marked dirty once with ui mode when open",
            rec.dirtied == 1 and rec.dirty_target == instance and rec.dirty_mode == "ui",
            "dirtied=" .. tostring(rec.dirtied) .. " mode=" .. tostring(rec.dirty_mode))
end

-- ---------------------------------------------------------------- FileManager not open (reading)
do
    local rec = build(nil)
    local ok, err = pcall(rec.fn)
    r.check("it does not crash when no FileManager is open", ok,
            "raised: " .. tostring(err))
    r.check("it still broadcasts BookMetadataChanged once",
            #rec.events == 1 and rec.events[1].name == "BookMetadataChanged",
            "events=" .. tostring(#rec.events))
    r.check("and it marks nothing dirty when FileManager is nil",
            rec.dirtied == 0,
            "setDirty called " .. tostring(rec.dirtied) .. " times")
end

-- ---------------------------------------------------------------- wiring
local function slurp(path)
    local fh = assert(io.open(path)); local s = fh:read("*a"); fh:close(); return s
end
local src = slurp(DOWNLOAD)
r.check("the download flow calls _notifyLibraryAfterDownload after a finished download",
        src:find("_notifyLibraryAfterDownload()", 1, true) ~= nil,
        "download.lua never invokes _notifyLibraryAfterDownload")
r.check("the repaint is guarded on FileManager.instance",
        src:find("FileManager.instance", 1, true) ~= nil,
        "the instance guard is missing -- a nil instance would crash")

r.finish()
