-- Which servers get the reader's session when a book is downloaded?
--
-- Only the Z-library server itself. The books come from download servers with names of their own, and the
-- address the reader gets for one carries its own signature. The session went to those as well, and on to
-- wherever they redirected, such as the block page of a provider. A browser sends a cookie to neither.
--
-- Drives the real Api.downloadBook against scripted servers, saving to a temporary file.

local USAGE = "usage: luajit download_cookie_harness.lua <plugin-root> <luasocket-src>"
local PLUGIN, LUASOCKET = assert(arg[1], USAGE), assert(arg[2], USAGE)

package.path = PLUGIN .. "/?.lua;" .. package.path
local support = dofile(PLUGIN .. "/test/support.lua")
support.preload_socket(LUASOCKET)
support.preload_koreader_stubs()
local r = support.reporter()

local TARGET = os.tmpname()
local function read()
    local file = io.open(TARGET, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

package.preload["libs/libkoreader-lfs"] = function()
    return { attributes = function(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local size = file:seek("end")
        file:close()
        return size
    end }
end
package.preload["socketutil"] = function()
    return { set_timeout = function() end, reset_timeout = function() end, SINK_TIMEOUT_CODE = "sink timeout",
        table_sink = function(t) return function(chunk) if chunk then t[#t + 1] = chunk end return 1 end end,
        file_sink = function(file) return function(chunk) if chunk then file:write(chunk) end return 1 end end }
end
local real_url
package.preload["zlibrary.config"] = function()
    return { getUserAgent = function() return "test" end, getDownloadTimeout = function() end,
        getBaseUrl = function(is_original) return not is_original and real_url or "https://mirror.example" end,
        clearCacheRealUrlIfPinned = function() return false end, setCacheRealUrl = function() error("pinned") end,
        markMirrorBlocked = function() end }
end

local servers, seen
package.preload["socket.http"] = function()
    -- With redirect = true LuaSocket follows by itself, with the same headers and without the body.
    local function request(params, url)
        seen[#seen + 1] = { url = url, cookie = params.headers["Cookie"] }
        local answer = servers[url]
        if params.redirect and answer.to then return request(params, answer.to) end
        params.sink(answer.body or "moved")
        return 1, answer.status or 302, { location = answer.to, ["content-type"] = answer.type }, "HTTP/1.1"
    end
    return { request = function(params) return request(params, params.url) end }
end

local Api = require("zlibrary.api")
local function download(from, hosts, moved_to)
    os.remove(TARGET)
    servers, seen, real_url = hosts, {}, moved_to
    return Api.downloadBook(from, TARGET, "42", "key", "https://mirror.example/book/1")
end
local BOOK = { status = 200, body = "the book" }
local SESSION = "remix_userid=42; remix_userkey=key"

local result = download("https://dl.cdn.example/f?sig=1", { ["https://dl.cdn.example/f?sig=1"] = BOOK })
r.check("a download server gets the request without the session", result.success and seen[1].cookie == nil, tostring(seen[1].cookie))
r.check("and the book is saved", read() == "the book", tostring(read()))

result = download("https://mirror.example/dl/1", { ["https://mirror.example/dl/1"] = { to = "https://dl.cdn.example/f" },
    ["https://dl.cdn.example/f"] = BOOK })
r.check("the Z-library server does get it", seen[1].cookie == SESSION, tostring(seen[1].cookie))
r.check("the server it redirects to does not", #seen == 2 and seen[2].cookie == nil, tostring(seen[2] and seen[2].cookie))
r.check("the file holds the book, not what came with the redirect", result.success and read() == "the book", tostring(read()))

download("https://dl.mirror.example/1", { ["https://dl.mirror.example/1"] = BOOK })
r.check("a server under the same name does", seen[1].cookie == SESSION, tostring(seen[1].cookie))
download("https://notmirror.example/1", { ["https://notmirror.example/1"] = BOOK })
r.check("one whose name only ends the same does not", seen[1].cookie == nil, tostring(seen[1].cookie))
download("https://new.example/1", { ["https://new.example/1"] = BOOK }, "https://new.example")
r.check("the address the Z-library server moved to does", seen[1].cookie == SESSION, tostring(seen[1].cookie))

result = download("https://dl.cdn.example/f", { ["https://dl.cdn.example/f"] = { to = "https://www.provider.example/blocked" },
    ["https://www.provider.example/blocked"] = { status = 200, body = "<html>", type = "text/html" } })
r.check("a block page gets no session and is not saved as a book",
    #seen == 2 and not seen[1].cookie and not seen[2].cookie and not result.success and read() == nil, tostring(result.error))

result = download("https://dl.cdn.example/f", { ["https://dl.cdn.example/f"] = { to = "http://dl.cdn.example/f" } })
r.check("a redirect to plain http is not followed", #seen == 1 and not result.success and read() == nil, #seen .. " requests")

result = download("https://dl.cdn.example/f", { ["https://dl.cdn.example/f"] = { to = "https://dl.cdn.example/f" } })
r.check("a server that keeps redirecting is given up on", #seen <= 6 and not result.success and result.error ~= nil and read() == nil,
    #seen .. " requests")

os.remove(TARGET)
r.finish()
