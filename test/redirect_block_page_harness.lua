-- Does a redirect to a site that is not Z-library get the reader's sign-in?
--
-- It did. An internet provider that has to block a mirror redirects it to a page of its own, and that
-- looks exactly like a mirror that moved. The plugin sent the password or the session on to the page, and
-- took its address for the mirror's for ten minutes. Now the new address first has to answer as a
-- Z-library server, to a request without cookies or anything else of the reader's.
--
-- Signing in goes further. With a provider's DNS the blocked address itself already is the provider's, so
-- the password was gone before any redirect: the server has to answer the same check first.
--
-- Drives the real sign-in, search and details calls against scripted servers. redirect_follow_harness has
-- the rules for following a redirect once the address is trusted.

local USAGE = "usage: luajit redirect_block_page_harness.lua <plugin-root> <luasocket-src>"
local PLUGIN, LUASOCKET = assert(arg[1], USAGE), assert(arg[2], USAGE)

package.path = PLUGIN .. "/?.lua;" .. package.path
local support = dofile(PLUGIN .. "/test/support.lua")
support.preload_socket(LUASOCKET)
support.preload_koreader_stubs()
local r = support.reporter()

local OK = '{"success":1}'
package.preload["json"] = function()
    return { decode = setmetatable({ simple = {} }, { __call = function(_, text)
        if text == OK then return { success = 1, user = { id = 42, remix_userkey = "new" }, books = {}, book = { id = 1 } } end
        error("not json")
    end }) }
end

local pinned
package.preload["zlibrary.config"] = function()
    local Config = { SEARCH_RESULTS_LIMIT = 30, getUserAgent = function() return "test" end,
        getLoginTimeout = function() end, getSearchTimeout = function() end, getBookDetailsTimeout = function() end,
        setCacheRealUrl = function(_, real_url) pinned = real_url end,
        clearCacheRealUrlIfPinned = function() return false end, markMirrorBlocked = function() end }
    function Config.getBaseUrl() return pinned or "https://mirror.example" end
    function Config.getSearchUrl() return Config.getBaseUrl() .. "/eapi/book/search" end
    function Config.getBookDetailsUrl(id, hash) return Config.getBaseUrl() .. "/eapi/book/" .. id .. "/" .. hash end
    return Config
end

local servers, seen
package.preload["socket.http"] = function()
    return { request = function(params)
        local host, path = params.url:match("^https://([^/]+)(.*)$")
        seen[#seen + 1] = { host = host, path = path, cookie = params.headers and params.headers["Cookie"],
            body = params.source and params.source() or nil }
        local status, body, headers = servers[host](path)
        if status == nil then return nil, body end
        params.sink(body or "")
        return 1, status, headers or {}, "HTTP/1.1 " .. status
    end }
end
local function movedTo(address) return function(path) return 302, "", { location = address .. (address:find("/", 9, true) and "" or path) } end end
local function works() return 200, OK end

local Api = require("zlibrary.api")

local function run(hosts, call)
    servers, seen, pinned = hosts, {}, nil
    return call()
end
-- What of the reader's reached a host.
local function got(host)
    local found = {}
    for _, request in ipairs(seen) do
        if request.host == host then
            if request.cookie then found[#found + 1] = "cookie" end
            if request.body then found[#found + 1] = "body" end
        end
    end
    return table.concat(found, ",")
end
local function count(host)
    local n = 0
    for _, request in ipairs(seen) do if request.host == host then n = n + 1 end end
    return n
end

local CALLS = {
    { "sign-in", function() return Api.login("reader@example.com", "hunter2") end },
    { "search", function() return Api.search("dune", "1", "key", {}, {}, {}, 1, "book") end },
    { "book details", function() return Api.getBookDetails("1", "key", 7, "abc") end },
}

-- The block page: any path answers, also with status 200, but never as Z-library does.
for _, status in ipairs({ 404, 200 }) do
    for _, case in ipairs(CALLS) do
        local label = string.format("%s, block page with status %d", case[1], status)
        local result = run({
            ["mirror.example"] = movedTo("https://www.provider.example/blocked"),
            ["www.provider.example"] = function() return status, "<html>This site is blocked</html>" end,
        }, case[2])
        r.check(label .. ": gets nothing of the reader's", got("www.provider.example") == "", "got " .. got("www.provider.example"))
        if case[1] == "sign-in" then
            r.check(label .. ": nor does the blocked address itself", got("mirror.example") == "", "got " .. got("mirror.example"))
        end
        r.check(label .. ": is not taken for the mirror's new address", pinned == nil, tostring(pinned))
        r.check(label .. ": the reader is offered another server",
            tostring(result.error):find(Api.DNS_ERROR_TEXT, 1, true) == 1
                and tostring(result.error):find("mirror.example", 1, true) ~= nil, tostring(result.error))
        r.check(label .. ": and the mirror is not asked again", count("mirror.example") == 1, count("mirror.example") .. " requests")
    end
end

-- A mirror that did move.
for _, case in ipairs(CALLS) do
    local result = run({ ["mirror.example"] = movedTo("https://new.example"), ["new.example"] = works }, case[2])
    r.check(case[1] .. ", mirror moved: works at the new address", result.error == nil and got("new.example") ~= "",
        tostring(result.error))
    r.check(case[1] .. ", mirror moved: the address is remembered", pinned == "https://new.example", tostring(pinned))
    r.check(case[1] .. ", mirror moved: asked first, without anything of the reader's",
        seen[2].host == "new.example" and seen[2].path == "/eapi/info/ok" and not seen[2].cookie and not seen[2].body,
        seen[2].host .. seen[2].path)
    -- Signing in checks the mirror itself first, which is redirected as well.
    local expected = case[1] == "sign-in" and 5 or 3
    r.check(case[1] .. ", mirror moved: " .. expected .. " requests in all", #seen == expected, #seen .. " requests")
end

-- An address that does not answer at all is no Z-library server either.
local result = run({ ["mirror.example"] = movedTo("https://gone.example"),
    ["gone.example"] = function() return nil, "connection refused" end }, CALLS[2][2])
r.check("a new address that does not answer: not remembered, nothing sent",
    pinned == nil and got("gone.example") == "" and result.error ~= nil, tostring(pinned))

-- Behind a browser check: that has a message of its own.
result = run({ ["mirror.example"] = movedTo("https://walled.example"),
    ["walled.example"] = function() return 513, "<html>Verifying your browser</html>" end }, CALLS[1][2])
r.check("a new address behind a browser check: says so, and gets nothing",
    Api.isBlockedError(result.error) and got("walled.example") == "", tostring(result.error))

-- Signing in at an address that is not, or not now, a Z-library server.
for _, case in ipairs({
    { "a page of someone else's", function() return 404, "<html>This site is blocked</html>" end, Api.DNS_ERROR_TEXT },
    { "one that is out of order", function() return 503, "" end, "HTTP Error: 503" },
    { "one that does not answer", function() return nil, "timeout" end, "Request timed out" },
}) do
    result = run({ ["mirror.example"] = case[2] }, CALLS[1][2])
    r.check("sign-in at " .. case[1] .. ": the password stays here", got("mirror.example") == "", got("mirror.example"))
    r.check("sign-in at " .. case[1] .. ": says what is wrong, and not that the password is",
        tostring(result.error):find(case[3], 1, true) == 1 and not Api.isCredentialRejection(result.error), tostring(result.error))
end

-- A redirect within the mirror itself needs no check.
run({ ["mirror.example"] = function(path)
    if path == "/eapi/book/search" then return 307, "", { location = "/v2/search" } end
    return 200, OK
end }, CALLS[2][2])
r.check("a redirect on the same server: no extra request", #seen == 2, #seen .. " requests")

r.finish()
