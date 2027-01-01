-- "Add To Booklist" in the book details, driven through the real flow (plugin_booklists.lua), the
-- real request dispatcher and the real chooser, with the network, the cache and the widgets faked.
--
-- What must hold: a write whose answer never came is not offered a Retry, which could create a
-- list twice, but is checked against the lists read back from the server. Whatever happened, the
-- cached lists are dropped, and the screens below hear about it once, when the chooser closes.

local PLUGIN = assert(arg[1], "usage: luajit add_to_booklist_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()
support.preload_koreader_stubs()

local noop = function() end
local BOOK = { id = 101, hash = "h", title = "Amerika" }

local server, sent, messages, loading, retries, dropped, events, menu, name_dialog, logins
local fail_next, cancel_next

local function request(name, fn)
    return function(_, _, ...)
        sent[#sent + 1] = name
        local failure = fail_next[name]
        fail_next[name] = nil
        if failure then
            if failure.arrives then fn(...) end
            return { error = failure.text }
        end
        return fn(...)
    end
end
local Api = {
    isAuthenticationError = function(text) return tostring(text):find("Please login", 1, true) ~= nil end,
    getBooklists = request("load", function(book_id)
        assert(book_id == BOOK.id, "the lists were not asked about this book")
        local lists = {}
        for i, l in ipairs(server) do lists[i] = { id = l.id, name = l.name, count = l.count, has_book = l.has_book } end
        return { booklists = lists }
    end),
    addToBooklist = request("add", function(list_id, book_id)
        assert(book_id == BOOK.id, "the wrong book was sent")
        for _, l in ipairs(server) do
            if l.id == list_id then l.has_book, l.count = true, l.count + 1 end
        end
        return { success = true }
    end),
    createBooklist = request("create", function(name, book_id)
        assert(book_id == BOOK.id, "the wrong book was sent")
        table.insert(server, 1, { id = 9, name = name, count = 1, has_book = true })
        return { success = true }
    end),
}

package.preload["zlibrary.api"] = function() return Api end
package.preload["zlibrary.booklist_cache_keys"] = function()
    return dofile(PLUGIN .. "/zlibrary/booklist_cache_keys.lua")
end
package.preload["zlibrary.log"] = function()
    return { dbg = noop, info = noop, warn = noop, err = noop }
end
package.preload["zlibrary.ota"] = function() return {} end
package.preload["zlibrary.config"] = function()
    return {
        hasCredentials = function() return true end,
        getUserSession = function() return { user_id = "1", user_key = "k" } end,
        getMultiSearchCache = function()
            return { remove = function(_, key) dropped[key] = true end }
        end,
    }
end
package.preload["zlibrary.async_helper"] = function()
    local function run(task, on_success, on_error, _, on_cancel)
        if cancel_next then
            cancel_next = false
            if on_cancel then on_cancel() end
            return
        end
        local result = task()
        if result.error then on_error(result.error) else on_success(result) end
    end
    return { run = run, runCancellable = run }
end
package.preload["ui/network/manager"] = function()
    return { willRerunWhenOnline = function() return false end }
end
package.preload["ui/uimanager"] = function()
    return { nextTick = function(_, f) f() end, show = noop, close = noop,
             broadcastEvent = function(_, event) events[#events + 1] = event end }
end
package.preload["ui/event"] = function()
    return { new = function(_, name, payload) return { name = name, payload = payload } end }
end
-- Enough of KOReader's case folding to prove the flow uses it: string.lower leaves "Č" alone.
package.preload["ffi/utf8proc"] = function()
    return { lowercase = function(s) return (s:lower():gsub("Č", "č")) end }
end
local util = require("util")
util.trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
util.fixUtf8 = function(s) return s end

package.preload["zlibrary.ui_shared"] = function()
    return { _showAndTrackDialog = noop, _closeAndUntrackDialog = noop }
end
package.preload["zlibrary.menu"] = function()
    return { new = function(_, spec)
        spec.page = 1
        spec.switchItemTable = function(self, title, items, itemnumber)
            self.item_table = items
            if itemnumber == nil then self.page = 1 end
            self.updates = (self.updates or 0) + 1
        end
        menu = spec
        return spec
    end }
end
package.preload["zlibrary.ui_core"] = function()
    local function message(text) messages[#messages + 1] = text end
    return {
        colonConcat = function(a, b) return a .. ": " .. b end,
        showInfoMessage = message,
        showErrorMessage = message,
        showLoadingMessage = function(text) loading[#loading + 1] = text return {} end,
        showCancellableLoadingMessage = function(text) loading[#loading + 1] = text return {} end,
        closeMessage = noop,
        showRetryErrorDialog = function(text) retries[#retries + 1] = text end,
        showNameDialog = function(_, _, on_accept, description)
            name_dialog = { open = true, description = description }
            name_dialog.accept = function(text) name_dialog.open = not on_accept(text) end
        end,
    }
end
package.preload["zlibrary.ui_booklists"] = function() return dofile(PLUGIN .. "/zlibrary/ui_booklists.lua") end
package.preload["zlibrary.ui"] = function() return require("zlibrary.ui_booklists") end

local Plugin = {}
for _, part in ipairs({ "plugin_requests", "plugin_booklists" }) do
    for name, method in pairs(dofile(PLUGIN .. "/zlibrary/" .. part .. ".lua")) do Plugin[name] = method end
end
function Plugin:login(done) logins = logins + 1 done(true) end

local function open(lists)
    server = lists or { { id = 1, name = "Čitanje", count = 3, has_book = false },
                        { id = 2, name = "Tech", count = 1, has_book = true } }
    sent, messages, loading, retries, dropped, events = {}, {}, {}, {}, {}, {}
    menu, name_dialog, logins, fail_next, cancel_next = nil, nil, 0, {}, false
    setmetatable({ ui = {} }, { __index = Plugin }):showAddToBooklist(BOOK)
end
local function row(name)
    for _, item in ipairs(menu.item_table) do if item.text == name then return item end end
end
local function log() return table.concat(sent, " ") end
local function said(text) return table.concat(messages, " | "):find(text, 1, true) ~= nil end

-- ---------------------------------------------------------------- the list
open()
r.check("the first row creates a booklist", menu.item_table[1].text == "New booklist…")
r.check("a list that holds the book is ticked", row("Tech").mandatory == "✓ 1", row("Tech").mandatory)
r.check("one that does not shows only its count", row("Čitanje").mandatory == "3", row("Čitanje").mandatory)
r.check("lists keep the server's order", menu.item_table[2].text == "Čitanje" and menu.item_table[3].text == "Tech")

row("Tech").callback()
r.check("a tap on a ticked list says so and sends nothing", said("already in \"Tech\"") and log() == "load", log())
menu.onClose()
r.check("closing without a change tells no one", #events == 0, #events .. " events")

open({})
r.check("a reader without booklists still gets the create row", #menu.item_table == 1)

open()
fail_next.load = { text = "Request timed out" }
setmetatable({ ui = {} }, { __index = Plugin }):showAddToBooklist(BOOK)
r.check("a failed first load keeps the usual Retry", #retries == 1, #retries .. " retries")

-- ---------------------------------------------------------------- adding
open()
menu.page = 2
row("Čitanje").callback()
r.check("a tap adds the book, then reads the lists back", log() == "load add load", log())
r.check("the list is ticked with its new count", row("Čitanje").mandatory == "✓ 4", row("Čitanje").mandatory)
r.check("the reader stays on their page", menu.page == 2, "page " .. menu.page)
r.check("nothing is reported as wrong", #messages == 0, table.concat(messages, " | "))
r.check("the cached lists and that list's books are dropped", dropped.booklists and dropped.booklist_1)
r.check("another list's books stay cached", not dropped.booklist_2)
r.check("the screens below hear nothing while the chooser is open", #events == 0)
menu.onClose()
r.check("and hear about it once it closes", #events == 1 and events[1].name == "ZlibraryBooklistsChanged"
        and events[1].payload.booklists and events[1].payload.booklist_1, #events .. " events")

-- ---------------------------------------------------------------- creating
open()
menu.item_table[1].callback()
r.check("the reader is told that a new list is public", (name_dialog.description or ""):find("are public", 1, true) ~= nil,
        tostring(name_dialog.description))
do
    local src = support.extract_block(support.ui_files(PLUGIN), "(\nfunction Ui%.showNameDialog%(.-\nend\n)")
    local shown
    local env = { Ui = {}, T = function(text) return text end, _showAndTrackDialog = noop,
        InputDialog = { new = function(_, spec) shown = spec spec.onShowKeyboard = noop return spec end } }
    setfenv(assert(loadstring(src)), env)()
    env.Ui.showNameDialog("New booklist", "", noop, "note")
    r.check("the name dialog shows the note it is given", shown.description == "note", tostring(shown.description))
    env.Ui.showNameDialog("New category", "", noop)
    r.check("and none for a category", shown.description == nil, tostring(shown.description))
end
name_dialog.accept("   ")
r.check("a blank name is refused and the dialog stays open", name_dialog.open and said("Please enter a name.") and log() == "load", log())
for _, typed in ipairs({ " čITANJE ", "ČITANJE" }) do
    messages = {}
    name_dialog.accept(typed)
    r.check("a name in use is refused whatever its case: " .. typed,
            name_dialog.open and said("already exists") and log() == "load", log())
end
name_dialog.accept("  Poezija ")
r.check("a new name creates the list and closes the dialog", not name_dialog.open and log() == "load create load", log())
r.check("without the spaces around it, already holding the book",
        row("Poezija") and row("Poezija").mandatory == "✓ 1", "no such row")
r.check("one request does both, so no separate add is sent", not log():find("add", 1, true))

-- ---------------------------------------------------------------- answers that never came
for _, case in ipairs({ { "add", function() row("Čitanje").callback() end, "Failed to add book to booklist" },
                        { "create", function() menu.item_table[1].callback() name_dialog.accept("Poezija") end,
                          "Failed to create booklist" } }) do
    local name, act, text = unpack(case)
    open()
    fail_next[name] = { text = "Request timed out", arrives = true }
    act()
    r.check(name .. ": a timeout offers no Retry", #retries == 0, #retries .. " retries")
    r.check(name .. ": if the server did it anyway, nothing is reported as failed", #messages == 0,
            table.concat(messages, " | "))
    r.check(name .. ": and it is sent once", select(2, log():gsub(name, "")) == 1, log())

    open()
    fail_next[name] = { text = "Request timed out" }
    act()
    r.check(name .. ": if the server did not, the failure is shown", said(text .. ": Request timed out"),
            table.concat(messages, " | "))
    r.check(name .. ": the cached lists are dropped all the same", dropped.booklists == true)

    open()
    fail_next[name] = { text = "Request timed out" }
    local real_load = Api.getBooklists
    Api.getBooklists = function() return { error = "Request timed out" } end
    act()
    Api.getBooklists = real_load
    r.check(name .. ": if the lists cannot be read either, it says it does not know",
            #messages == 1 and said("Could not confirm the change"), table.concat(messages, " | "))
    r.check(name .. ": and keeps the rows it had", row("Čitanje").mandatory == "3")
end

open()
local real_add = Api.addToBooklist
Api.addToBooklist = function(...) cancel_next = true return real_add(...) end
row("Čitanje").callback()
Api.addToBooklist = real_add
r.check("a cancelled reload after a confirmed add does not doubt the add",
        #messages == 1 and said("Failed to fetch booklists") and not said("Could not confirm"),
        table.concat(messages, " | "))

-- ---------------------------------------------------------------- an expired session
open()
fail_next.add = { text = "Access denied" }
fail_next.load = { text = "Please login" }
row("Čitanje").callback()
r.check("a write refused for an expired session signs in through the reload", logins == 1, logins .. " logins")
r.check("and says the add failed, so the reader taps again", said("Access denied"), table.concat(messages, " | "))
row("Čitanje").callback()
r.check("which then works", row("Čitanje").mandatory == "✓ 4", row("Čitanje").mandatory)

r.finish()
