-- What is allowed to become a book on disk.
--
-- Api.downloadBook writes the body to <target>.downloading and renames it onto the target only
-- once the whole thing has arrived -- so a failure never destroys a copy the reader already has.
-- The rename was reached on any 200 that was not HTML, however, including a 200 with nothing in
-- it. These mirrors answer with empty bodies often enough (the same servers hand out 502s and
-- challenge pages), and a 0-byte file renamed into place is reported as a finished download,
-- offered to the reader, opens in nothing -- and replaces the book if they already owned it.
--
-- Drives the real Api.downloadBook with io and os stubbed, so nothing is written anywhere.

local PLUGIN = assert(arg[1], "usage: luajit download_integrity_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local TARGET = "/books/A Book.epub"
local TEMP = TARGET .. ".downloading"

local rig
local function reset(response)
    rig = {
        response = response,
        opened = {}, closed = 0, removed = {}, renamed = nil, rename_ok = true,
        -- What reached the disk: everything received, unless a test says otherwise.
        size = response.bytes_received,
    }
end

local env = {
    type = type, tostring = tostring, string = string, pcall = pcall,
    T = function(s) return s end,
    logger = { info = function() end, warn = function() end, err = function() end, dbg = function() end },
    Config = {
        getUserAgent = function() return "UA" end,
        getDownloadTimeout = function() return { 15, -1 } end,
    },
    socketutil = { file_sink = function(f) return f end, SINK_TIMEOUT_CODE = "sink timeout" },
    lfs = { attributes = function(path, what)
        -- Only a closed file has its final size.
        if path == TEMP and what == "size" and rig.closed > 0 then return rig.size end
    end },
    io = {
        open = function(path, mode)
            table.insert(rig.opened, { path = path, mode = mode })
            return { close = function() rig.closed = rig.closed + 1 end }
        end,
    },
    os = {
        remove = function(path) table.insert(rig.removed, path) return true end,
        rename = function(from, to)
            if not rig.rename_ok then return nil, "Read-only file system" end
            rig.renamed = { from = from, to = to }
            return true
        end,
    },
}
env.Api = {
    getDownloadTempPath = function(target) return target .. ".downloading" end,
    makeHttpRequest = function() return rig.response end,
}

-- The real one, not a copy: downloadBook builds its Cookie header with it, and a stand-in here
-- would stop telling the truth the moment the session format changed.
local sessionCookie = support.extract_function(PLUGIN .. "/zlibrary/api_shared.lua", "_sessionCookie",
    { string = string })
env._sessionCookieFor = function(_, user_id, user_key) return sessionCookie(user_id, user_key) end
env.MAX_REDIRECTS = 5
-- Only used to keep the signed query out of the log; log_redaction_harness checks what it does.
env._loggableUrl = function(url) return tostring(url) end

local block = support.extract_block(PLUGIN .. "/zlibrary/api_downloads.lua",
    "(\nlocal function _lostWhileSaving%(.-\nfunction Api%.downloadBook%(.-\nend\n)")
local chunk = assert(loadstring(block, "=downloadBook"))
setfenv(chunk, env)
chunk()
local downloadBook = env.Api.downloadBook

local function was_removed(path)
    for _, p in ipairs(rig.removed) do if p == path then return true end end
    return false
end
local function download()
    return downloadBook("https://cdn.example/book", TARGET, "1", "key", nil, nil)
end

-- ---------------------------------------------------------------- the bug
reset{ status_code = 200, headers = { ["content-type"] = "application/epub+zip" }, bytes_received = 0 }
local res = download()
r.check("a 200 that carried no bytes is not a download", res.success ~= true and res.error ~= nil,
        "an empty body was reported as a finished book")
r.check("and nothing is renamed onto the target", rig.renamed == nil,
        "a 0-byte file was moved onto the reader's copy")
r.check("and the temp file is cleaned up", was_removed(TEMP), "the .downloading file was left behind")

-- ---------------------------------------------------------------- a real book
reset{ status_code = 200, headers = { ["content-type"] = "application/epub+zip" }, bytes_received = 41231 }
res = download()
r.check("a body that arrived is renamed onto the target",
        res.success == true and rig.renamed ~= nil and rig.renamed.from == TEMP and rig.renamed.to == TARGET,
        "error = " .. tostring(res.error))
r.check("and the temp file is not deleted afterwards", not was_removed(TEMP),
        "the finished download was removed")

-- ---------------------------------------------------------------- failures that already worked
reset{ status_code = 200, headers = { ["content-type"] = "text/html; charset=utf-8" }, bytes_received = 5000 }
res = download()
r.check("an HTML page is still refused rather than saved as a book",
        res.success ~= true and rig.renamed == nil and was_removed(TEMP),
        "error = " .. tostring(res.error))

reset{ status_code = 402, headers = {}, bytes_received = 120 }
res = download()
r.check("a non-200 is still refused", res.success ~= true and rig.renamed == nil,
        "error = " .. tostring(res.error))

reset{ status_code = 200, headers = { ["content-type"] = "application/epub+zip" }, bytes_received = 41231 }
rig.rename_ok = false
res = download()
r.check("a rename that fails is reported, not silently swallowed",
        res.success ~= true and res.error ~= nil and was_removed(TEMP),
        "error = " .. tostring(res.error))

-- ---------------------------------------------------------------- a full disk
local function full_disk_result(res)
    return res.success ~= true and tostring(res.error):find("storage may be full", 1, true) ~= nil
        and rig.renamed == nil and was_removed(TEMP)
end
reset{ status_code = 200, headers = { ["content-type"] = "application/epub+zip" }, bytes_received = 409600 }
rig.size = 32768
res = download()
r.check("a book that did not fit is not a download, though every write claimed to work",
        full_disk_result(res), "error = " .. tostring(res.error) .. ", renamed = " .. tostring(rig.renamed ~= nil))

reset{ error = "Network connection error", transport_error = "No space left on device", bytes_received = 41060 }
rig.size = 40960
res = download()
r.check("a write that did report the full disk is not called a network error",
        full_disk_result(res), "error = " .. tostring(res.error))

reset{ error = "Request timed out", transport_error = "closed", bytes_received = 20000 }
res = download()
r.check("a transfer that broke off is still a network error", res.error == "Request timed out" and was_removed(TEMP),
        "error = " .. tostring(res.error))

reset{ error = "Request timed out", transport_error = "sink timeout", bytes_received = 20000 }
rig.size = 18000
res = download()
r.check("running out of total time is still a timeout, not a full disk", res.error == "Request timed out",
        "error = " .. tostring(res.error))

reset{ error = "Request timed out", transport_error = "timeout", bytes_received = 0 }
res = download()
r.check("so is a server that never answered", res.error == "Request timed out", "error = " .. tostring(res.error))

r.finish()
