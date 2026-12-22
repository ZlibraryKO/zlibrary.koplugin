-- Does what a discovery run finds end up where the reader can use it -- and only when they want it?
--
-- Two bugs, both between Discovery.run and the background tasks it starts:
--
--   * The fetched list of servers was written to the cache by the forked child. The parent has its own
--     copy of that cache in memory and never saw it, so "Refresh Dynamic Domains" added nothing until
--     KOReader restarted, and each run fetched the list again. With a list over five days old it was
--     worse: the parent then removed the expired entry, and with it the file the child had just written.
--   * Closing the "Set base URL" screen during a check still set one of the servers found so far. The
--     close handler forgot first_working_url, but not the list on_batch_end picks from.
--
-- Drives the real Discovery.run. A pushed task runs against a copy of the caches, as in a fork, and only
-- its return value comes back; clearTasks aborts the batch the way the real channel does.

local PLUGIN = assert(arg[1], "usage: luajit discovery_results_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local function copy(value)
    if type(value) ~= "table" then return value end
    local out = {}
    for k, v in pairs(value) do out[k] = copy(v) end
    return out
end

local function build(domains, fetch_result)
    local rig = { stores = { _domains_cache = { domains = domains } }, fetches = 0, base = "https://mine.example",
        fetch_result = fetch_result, errors = 0 }
    local channel = {}
    function channel:pushTask(task, callback, opts)
        if opts and opts.on_start then opts.on_start() end
        local parent = rig.stores
        rig.stores = copy(parent)
        local ok, res = pcall(task)
        rig.stores = parent
        callback(ok and res ~= false and res ~= nil, copy(res), 0)
    end
    function channel:executeBatch(params) rig.batch = params end
    function channel:clearTasks()
        local batch = rig.batch
        rig.batch = nil
        if batch then batch.on_batch_end(true, {}) end
    end

    local env = setmetatable({
        logger = { dbg = function() end, info = function() end, warn = function() end, err = function() end },
        NetworkMgr = { willRerunWhenOnline = function() return false end, isConnected = function() return true end },
        AsyncHelper = { createChannel = function() return channel end },
        Cache = { new = function(_, o)
            return {
                get = function(_, key) return (rig.stores[o.name] or {})[key] end,
                insert = function(_, key, value)
                    rig.stores[o.name] = rig.stores[o.name] or {}
                    rig.stores[o.name][key] = value
                    return true
                end,
            }
        end },
        Config = {
            getSeedUrls = function()
                rig.offered = copy(rig.stores._domains_cache.domains or {})
                return { { url = "https://one.example", src = "C" }, { url = "https://two.example", src = "C" } }
            end,
            getBaseUrl = function() return rig.base end,
            getCacheRealUrl = function() end,
            setAndValidateBaseUrl = function(url) rig.base = url return true end,
        },
        Api = {
            fetchDynamicDomains = function() rig.fetches = rig.fetches + 1 return copy(rig.fetch_result) end,
            isBlockedError = function() return false end,
        },
        Device = { hasClipboard = function() return false end },
        UIManager = {
            close = function() end,
            nextTick = function(_, fn) fn() end,
            isWidgetShown = function() return true end,
        },
        Ui = {
            showLoadingMessage = function() return {} end,
            showInfoMessage = function() end,
            showErrorMessage = function() rig.errors = rig.errors + 1 end,
            showUrlCheckProgress = function(_, items, on_close)
                rig.items, rig.close = items, on_close
                return { item_table = items, page = 1, updateItems = function() end,
                    getPageNumber = function() return 1 end, switchItemTable = function() end }
            end,
        },
        T = function(s) return s end,
        _pickFastestRandom = function(candidates) return candidates[1].url end,
    }, { __index = _G })

    local body = support.extract_block(PLUGIN .. "/zlibrary/discovery.lua",
        "(\nfunction Discovery%.run%(.-\n)end\n")
    local chunk = assert(loadstring("local Discovery = {}\n" .. body .. "end\nreturn Discovery", "=discovery_run"))
    setfenv(chunk, env)
    local Discovery = chunk()
    rig.plugin = {}
    function rig.plugin:autoDiscoverAndSetBaseUrl(...) return Discovery.run(self, ...) end
    return rig
end

local function press(rig, text)
    for _, item in ipairs(rig.items) do
        if item.text == text then item.callback() return end
    end
    error("no row " .. text)
end

local LIST = { success = true, domains = { domains = {
    { domain = "new1.example" }, { domain = "hidden.onion" }, { domain = "new2.example" } } } }

-- ---------------------------------------------------------------- the list reaches this process
local rig = build(nil, LIST)
rig.plugin:autoDiscoverAndSetBaseUrl(false)
r.check("a fetched list is there for the run that fetched it",
        table.concat(rig.offered, ",") == "new1.example,new2.example",
        "offered: " .. table.concat(rig.offered, ","))
rig.plugin:autoDiscoverAndSetBaseUrl(false)
r.check("and the next run does not fetch it again", rig.fetches == 1, rig.fetches .. " fetches")

rig = build({ "old.example" }, LIST)
rig.plugin:autoDiscoverAndSetBaseUrl(true)
r.check("a list that is still current is not fetched", rig.fetches == 0, rig.fetches .. " fetches")
press(rig, "Refresh Dynamic Domains")
r.check("Refresh Dynamic Domains fetches once and offers the new servers",
        rig.fetches == 1 and table.concat(rig.offered, ",") == "new1.example,new2.example",
        rig.fetches .. " fetches, offered: " .. table.concat(rig.offered, ","))
r.check("without an error message", rig.errors == 0, rig.errors .. " error(s)")

for _, case in ipairs({ { "a failed fetch", { success = false } },
        { "a list with nothing usable in it", { success = true, domains = { domains = { { domain = "x.onion" } } } } } }) do
    local label = case[1]
    rig = build({ "old.example" }, case[2])
    rig.plugin:autoDiscoverAndSetBaseUrl(true)
    press(rig, "Refresh Dynamic Domains")
    r.check(label .. " keeps the old list and says so",
            rig.errors == 1 and table.concat(rig.offered, ",") == "old.example",
            rig.errors .. " error(s), offered: " .. table.concat(rig.offered, ","))
end

-- ---------------------------------------------------------------- closing the screen changes nothing
local function answer(at, url)
    rig.batch.on_item_end(at, { url = url }, true, { success = true, elapsed = 50 })
end

rig = build({ "old.example" }, LIST)
rig.plugin:autoDiscoverAndSetBaseUrl(true)
press(rig, "Auto-discover base URL")
answer(1, "https://one.example")
rig.close()
r.check("closing the screen during a check keeps the reader's server", rig.base == "https://mine.example", rig.base)

-- The other side of it: a check that is left to finish still picks one.
rig = build({ "old.example" }, LIST)
rig.plugin:autoDiscoverAndSetBaseUrl(true)
press(rig, "Auto-discover base URL")
answer(1, "https://one.example")
rig.batch.on_batch_end(false, {})
r.check("a check that runs to the end sets a server that answered", rig.base == "https://one.example", rig.base)

r.finish()
