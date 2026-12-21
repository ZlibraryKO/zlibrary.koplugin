-- Does the list of Z-library servers only come from this project or from Z-library itself?
--
-- The list decides where discovery looks for a server, and the server it settles on is sent the
-- user's email and password. So whoever serves the list can collect them, and a proxy for GitHub is
-- somebody else: gh.xxooo.cf was among the sources from 2026-05 until its domain turned out to have
-- expired (2026-12-21), free for anyone to register and answer in its place.
--
-- Drives the real Api.fetchDynamicDomains through every source it has, with the request recorded
-- and failing. A new source has to be added to ALLOWED here, which is the moment to ask who runs it.

local PLUGIN = assert(arg[1], "usage: luajit server_list_sources_harness.lua <plugin-root> <luasocket-src>")
local LUASOCKET = assert(arg[2], "usage: luajit server_list_sources_harness.lua <plugin-root> <luasocket-src>")

package.path = PLUGIN .. "/?.lua;" .. package.path
local support = dofile(PLUGIN .. "/test/support.lua")
support.preload_socket(LUASOCKET)
support.preload_koreader_stubs()
local r = support.reporter()

local OPERATOR = "https://z-library.example/eapi/info/domains/singlelogin"
local operator_url
package.preload["zlibrary.config"] = function()
    return {
        getUserAgent = function() return "UA" end,
        getDynamicDomainsUrl = function() return operator_url end,
    }
end
package.preload["json"] = function() return { decode = { simple = {} } } end
package.preload["socket.http"] = function() return { request = function() error("no real requests") end } end

local Api = require("zlibrary.api")

-- Whole addresses, not hosts: raw.githubusercontent.com and jsDelivr serve anyone's repository.
local ALLOWED = {
    ["https://fastly.jsdelivr.net/gh/ZlibraryKO/zlibrary.koplugin@main/assets/domains.json"] = true,
    ["https://cdn.jsdelivr.net/gh/ZlibraryKO/zlibrary.koplugin@main/assets/domains.json"] = true,
    ["https://raw.githubusercontent.com/ZlibraryKO/zlibrary.koplugin/main/assets/domains.json"] = true,
    [OPERATOR] = true,
}

local asked
Api.makeHttpRequest = function(options)
    asked[#asked + 1] = tostring(options.url)
    return { error = "timeout" }
end

-- More calls than there can be sources, so that every one has its turn.
local function ask(url)
    operator_url, asked = url, {}
    for _ = 1, 20 do Api.fetchDynamicDomains() end
    local seen, unknown, count = {}, {}, 0
    for _, address in ipairs(asked) do
        if not seen[address] then
            seen[address] = true
            count = count + 1
            if not ALLOWED[address] then unknown[#unknown + 1] = address end
        end
    end
    return seen, unknown, count
end

local seen, unknown, count = ask(OPERATOR)
r.check("every source is this project's own file or Z-library itself", #unknown == 0, table.concat(unknown, ", "))
r.check("and all of them get a turn", count == 4 and seen[OPERATOR], count .. " sources")

seen, unknown, count = ask(nil)
r.check("without a server yet: only the project's own file, over three routes",
        #unknown == 0 and count == 3 and not seen[OPERATOR] and #asked == 20, count .. " sources, " .. table.concat(unknown, ", "))

r.finish()
