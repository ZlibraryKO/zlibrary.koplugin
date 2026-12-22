-- Does a search survive a mirror that moved, now that searches run in a forked child?
--
-- A redirect to another host is remembered in the runtime cache, and the request is built again from
-- there. A child may not write to that cache's file, and the guard for that dropped the write whole: the
-- child could not read back the address it had just stored. It asked the old server again, and followed
-- the second 301 or 302 by itself -- as a GET without the search in it. Nor did the parent ever hear of
-- the move, or of a remembered server that had stopped working.
--
-- redirect_follow_harness has the rules for one request and a Config that always remembers. This one runs
-- the real Config under the child's guard, and the handover to the parent (Config.adoptRealUrl).

local USAGE = "usage: luajit redirect_in_child_harness.lua <plugin-root> <luasocket-src>"
local PLUGIN, LUASOCKET = assert(arg[1], USAGE), assert(arg[2], USAGE)

package.path = PLUGIN .. "/?.lua;" .. package.path
local support = dofile(PLUGIN .. "/test/support.lua")
support.preload_socket(LUASOCKET)
support.preload_koreader_stubs()
local r = support.reporter()

package.preload["datastorage"] = function() return { getSettingsDir = function() return "/nonexistent-test-dir" end } end
local function make_settings()
    local s = { data = {} }
    function s:readSetting(key, default) if self.data[key] == nil then return default end return self.data[key] end
    function s:saveSetting(key, value) self.data[key] = value return self end
    function s:delSetting(key) self.data[key] = nil return self end
    function s:flush() return self end
    return s
end
package.preload["luasettings"] = function() return { open = make_settings } end
G_reader_settings = make_settings()
G_reader_settings.data.home_dir = "/home"

-- The runtime cache: `stored` is what the parent has, and every write to it is counted.
local stored, writes = {}, 0
package.preload["zlibrary.cache"] = function()
    return { new = function()
        return setmetatable({}, { __index = {
            get = function(_, k) return stored[k] end,
            insert = function(_, k, v) stored[k] = v writes = writes + 1 return true end,
            remove = function(_, k) stored[k] = nil writes = writes + 1 return true end,
            clear = function() stored = {} writes = writes + 1 return true end,
        } })
    end }
end

local server = {}
package.preload["socket.http"] = function()
    return { request = function(params)
        local body = params.source and params.source() or nil
        server.seen[#server.seen + 1] = { url = params.url, method = params.method, body = body }
        local host = params.url:match("^https://([^/]+)")
        local answer = server.hosts[host]
        if answer.moved_to then
            return 1, answer.status, { location = (params.url:gsub(host, answer.moved_to, 1)) }, "HTTP/1.1"
        end
        return 1, answer.status, {}, "HTTP/1.1 " .. answer.status
    end }
end

local Config = require("zlibrary.config")
local Api = require("zlibrary.api")
-- Every server here is a Z-library server; redirect_block_page_harness has the check for that.
Api.healthCheck = function() return { success = true } end

-- As a fork: the guard replaces methods on the cache object, so give the parent its own back after.
local function inChild(task)
    local cache = Config.getConfigRuntimeCache()
    local before, writes_before = Config.getRealUrlState(), writes
    Config.disableSubprocessWrites()
    task()
    local real_url = Config.getCacheRealUrl()
    for key in pairs(cache) do cache[key] = nil end
    return real_url, before, writes - writes_before
end

local function start(hosts, pinned)
    stored, writes = { api_real_url = pinned }, 0
    Config.saveSetting(Config.SETTINGS_BASE_URL_KEY, "https://old.example")
    server.hosts, server.seen = hosts, {}
end

local function search() Api.search("dune", "1", "key", {}, {}, {}, 1, "book") end

for _, status in ipairs({ 301, 302, 307 }) do
    start({ ["old.example"] = { status = status, moved_to = "new.example" }, ["new.example"] = { status = 200 } })
    local real_url, before, child_writes = inChild(search)
    local last = server.seen[#server.seen]
    r.check(status .. ": the search reaches the new server whole",
            last.url:find("^https://new%.example/") and last.method == "POST"
                and tostring(last.body):find("message=dune", 1, true) ~= nil,
            string.format("%s %s body=%s", last.method, last.url, tostring(last.body)))
    r.check(status .. ": in two requests", #server.seen == 2, #server.seen .. " requests")
    r.check(status .. ": the child writes nothing to the shared cache", child_writes == 0 and stored.api_real_url == nil,
            child_writes .. " write(s)")

    Config.adoptRealUrl(before, real_url)
    r.check(status .. ": the parent goes to the new server from then on",
            Config.getBaseUrl() == "https://new.example", tostring(Config.getBaseUrl()))
end

-- ---------------------------------------------------------------- a remembered server that went down
start({ ["new.example"] = { status = 502 } }, "https://new.example")
local real_url, before = inChild(search)
r.check("a remembered server that answers 502 is forgotten in the child", real_url == nil, tostring(real_url))
r.check("while the parent still has it", Config.getCacheRealUrl() == "https://new.example", "written from the child")
Config.adoptRealUrl(before, real_url)
r.check("until the child reports back", Config.getBaseUrl() == "https://old.example", tostring(Config.getBaseUrl()))

-- ---------------------------------------------------------------- when the parent has moved on
start({ ["old.example"] = { status = 301, moved_to = "new.example" }, ["new.example"] = { status = 200 } })
real_url, before = inChild(search)
Config.saveSetting(Config.SETTINGS_BASE_URL_KEY, "https://chosen.example")
Config.adoptRealUrl(before, real_url)
r.check("a server chosen meanwhile is not overruled", Config.getBaseUrl() == "https://chosen.example",
        tostring(Config.getBaseUrl()))

start({ ["new.example"] = { status = 200 } }, "https://new.example")
real_url, before = inChild(search)
writes = 0
Config.adoptRealUrl(before, real_url)
r.check("nothing changed, nothing written: that would make the ten minutes start again", writes == 0, writes .. " write(s)")

-- ---------------------------------------------------------------- the rest of the child's cache
stored = { a = 1, b = 2, c = 3 }
inChild(function()
    local cache = Config.getConfigRuntimeCache()
    cache:insert("a", 10)
    cache:remove("b")
    r.check("a child reads back what it stored and removed, and what it inherited",
            cache:get("a") == 10 and cache:get("b") == nil and cache:get("c") == 3,
            string.format("a=%s b=%s c=%s", tostring(cache:get("a")), tostring(cache:get("b")), tostring(cache:get("c"))))
    cache:clear()
    cache:insert("d", 4)
    r.check("also after clearing", cache:get("a") == nil and cache:get("c") == nil and cache:get("d") == 4, "")
end)
r.check("and the parent's is as it was", stored.a == 1 and stored.b == 2 and stored.c == 3 and stored.d == nil, "")

r.finish()
