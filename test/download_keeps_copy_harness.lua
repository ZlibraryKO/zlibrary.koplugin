-- Does downloading a book leave the books already in the folder alone?
--
-- The file name is only title, author and format, and Z-library has many editions that share all three.
-- The second one was written over the first without a word. It now gets a name of its own, "Book (2).epub",
-- the way filing into a category folder already did, and the question before the download shows that name.
--
-- Drives the real Download.run on real files in a temporary folder. The transfer is a double that does
-- what Api.downloadBook does last: put the finished file at the path it was given.

local PLUGIN = assert(arg[1], "usage: luajit download_keeps_copy_harness.lua <plugin-root> <luasocket-src>")

package.path = PLUGIN .. "/?.lua;" .. package.path
local support = dofile(PLUGIN .. "/test/support.lua")
support.preload_koreader_stubs()
local r = support.reporter()

local DIR = os.tmpname()
os.remove(DIR)
assert(os.execute("mkdir -p '" .. DIR .. "'") == 0)

local function read(path)
    local file = io.open(path)
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end
local function write(path, text)
    local file = assert(io.open(path, "w"))
    file:write(text)
    file:close()
end
local function isDirectory(path) return os.execute("test -d '" .. path .. "'") == 0 end

local rig -- the state of one case
local function stub(name, module) package.preload[name] = function() return module end end
stub("libs/libkoreader-lfs", { attributes = function(path, what)
    if what == "mode" then return isDirectory(path) and "directory" or read(path) and "file" or nil end
    return read(path) and #read(path) or nil
end })
stub("util", {
    trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end,
    getSafeFilename = function(name) return name end,
    fileExists = function(path) return read(path) ~= nil end,
    directoryExists = isDirectory,
    makePath = function(path) os.execute("mkdir -p '" .. path .. "'") end,
    removeFile = os.remove,
    splitFileNameSuffix = function(name) return name:match("(.*)%.(.*)") end,
})
stub("device", { hasWifiToggle = function() return false end })
stub("ffi/util", {})
stub("ui/network/manager", { willRerunWhenOnline = function() return false end })
stub("apps/reader/readerui", { showReader = function(_, path) rig.opened = path end })
stub("ui/trapper", {
    wrap = function(_, fn) fn() end,
    dismissableRunInSubprocess = function(_, task) return true, task() end,
})
stub("ui/uimanager", { nextTick = function() end, scheduleIn = function() end, unschedule = function() end })
stub("zlibrary.async_helper", {})
stub("zlibrary.stay_awake", { start = function() end, stop = function() end })
stub("zlibrary.config", {
    hasCredentials = function() return true end,
    getDownloadDir = function() return DIR end,
    getUserSession = function() return {} end,
    disableSubprocessWrites = function() end,
    getTurnOffWifiAfterDownload = function() return false end,
    getAuthorFolders = function() return rig.author_folders end,
    getCategories = function() return {} end,
    sanitizeCategoryName = function(name) return name end,
})
stub("zlibrary.api", {
    getDownloadTempPath = function(path) return path .. ".downloading" end,
    discardDownloadTempFile = function(path) os.remove(path .. ".downloading") end,
    getDownloadLink = function() return { download_link = "https://z.example/f" } end,
    loggableUrl = function(url) return url end,
    isAuthenticationError = function() return false end,
    DOWNLOAD_LIMIT_HTML_TEXT = "limit",
    downloadBook = function(_, path)
        rig.tries = rig.tries + 1
        if rig.tries <= rig.failures then return { error = "Request timed out" } end
        write(path, rig.content)
        return { success = true }
    end,
})
stub("zlibrary.ui", {
    confirmDownload = function(name, ok) rig.asked = name ok() end,
    showBookDownloadProgress = function() return {} end,
    closeMessage = function() end, showErrorMessage = function() end, showInfoMessage = function() end,
    showRetryErrorDialog = function(_, _, retry) retry() end,
    confirmOpenBook = function(name, _, _, open) rig.finished = name open(false, rig.category) end,
})

local Download = require("zlibrary.download")
local plugin = {
    resetDownloadQuotaCache = function() end,
    dialog_manager = { closeAllDialogs = function() end },
}

-- files: what is in the folder before. Returns the state after downloading "Dune - Frank Herbert.epub".
local function download(files, options)
    os.execute("rm -rf '" .. DIR .. "' && mkdir -p '" .. DIR .. "'")
    for name, text in pairs(files) do
        local folder = name:match("^(.*)/")
        if folder then os.execute("mkdir -p '" .. DIR .. "/" .. folder .. "'") end
        write(DIR .. "/" .. name, text)
    end
    rig = { content = "new edition", tries = 0, failures = 0 }
    for key, value in pairs(options or {}) do rig[key] = value end
    Download.run(plugin, { id = 2, hash = "h", title = "Dune", author = "Frank Herbert", format = "epub" })
    return rig
end
local function at(name) return read(DIR .. "/" .. name) end

local FIRST, SECOND, THIRD = "Dune - Frank Herbert.epub", "Dune - Frank Herbert (2).epub", "Dune - Frank Herbert (3).epub"

local got = download({})
r.check("in an empty folder the name is as it always was", at(FIRST) == "new edition" and got.asked == FIRST, tostring(got.asked))

got = download({ [FIRST] = "my copy" })
r.check("a book that is there already stays as it is", at(FIRST) == "my copy", tostring(at(FIRST)))
r.check("the new one gets a name of its own", at(SECOND) == "new edition", tostring(at(SECOND)))
r.check("which the question before the download shows", got.asked == SECOND, tostring(got.asked))
r.check("and the message after it", got.finished == SECOND, tostring(got.finished))
r.check("and that one is opened, not the old one", got.opened == DIR .. "/" .. SECOND, tostring(got.opened))

download({ [FIRST] = "my copy", [SECOND] = "my other copy" })
r.check("a third copy goes beside both", at(FIRST) == "my copy" and at(SECOND) == "my other copy" and at(THIRD) == "new edition",
    tostring(at(THIRD)))

got = download({ [FIRST] = "my copy" }, { failures = 1 })
r.check("a retry keeps to the same name", got.tries == 2 and at(SECOND) == "new edition" and at(THIRD) == nil and at(FIRST) == "my copy",
    got.tries .. " tries")

-- Filed elsewhere, the number is only needed when that folder has the book as well.
download({ [FIRST] = "my copy" }, { author_folders = true })
r.check("in an author folder without the book it has the plain name",
    at("Frank Herbert/" .. FIRST) == "new edition" and at(FIRST) == "my copy" and at(SECOND) == nil,
    tostring(at("Frank Herbert/" .. FIRST)))
download({ [FIRST] = "my copy", ["Fiction/" .. FIRST] = "filed copy" }, { category = { name = "Fiction" } })
r.check("in a category folder that has it, both stay",
    at("Fiction/" .. FIRST) == "filed copy" and at("Fiction/" .. SECOND) == "new edition" and at(FIRST) == "my copy",
    tostring(at("Fiction/" .. SECOND)))

os.execute("rm -rf '" .. DIR .. "'")
r.finish()
