-- After a download on the Close path, does _refreshFileManagerListing broadcast
-- BookMetadataChanged on the next tick so FileManager (whose onBookMetadataChanged
-- calls onRefresh) and external library plugins (such as Bookshelf) update immediately?

local PLUGIN = assert(arg[1], "usage: luajit filemanager_refresh_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local DOWNLOAD = PLUGIN .. "/zlibrary/download.lua"

do
    local rec = { ticks = 0, events = {} }
    local env = {
        UIManager = {
            nextTick = function(_, fn) rec.ticks = rec.ticks + 1; fn() end,
            broadcastEvent = function(_, ev) rec.events[#rec.events + 1] = ev end,
        },
        require = function(name)
            rec.required = name
            return {
                new = function(_, ev_name)
                    return { name = ev_name }
                end,
            }
        end,
    }
    local fn = support.extract_function(DOWNLOAD, "_refreshFileManagerListing", env)
    fn()
    r.check("the broadcast is deferred to the next tick", rec.ticks == 1,
            "nextTick called " .. rec.ticks .. " times")
    r.check("it requires ui/event", rec.required == "ui/event",
            "required " .. tostring(rec.required))
    r.check("it broadcasts BookMetadataChanged exactly once",
            #rec.events == 1 and rec.events[1].name == "BookMetadataChanged",
            "events=" .. tostring(#rec.events))
end

local function slurp(path)
    local fh = assert(io.open(path)); local s = fh:read("*a"); fh:close(); return s
end
local src = slurp(DOWNLOAD)
r.check("the download flow calls the refresh after a finished download",
        src:find("_refreshFileManagerListing()", 1, true) ~= nil,
        "download.lua never invokes the refresh")
r.check("does not call BookInfoManager:extractBookInfo in main process",
        src:find("extractBookInfo", 1, true) == nil,
        "extractBookInfo should not run in main process")
r.check("does not couple to Bookshelf internals",
        src:find("bookshelf", 1, true) == nil,
        "download.lua should not reference Bookshelf directly")

r.finish()
