-- Is the next page of results from the same search as the first?
--
-- "Load more" read the languages, formats and order again from the settings. The search dialog, which
-- opens over the results, changes those at once, also when it is then closed without searching. So page
-- two could be in another language, or sorted another way, below the results that were there. The switch
-- between books and articles was kept with the results already; now all four are.
--
-- Drives the real performSearch and the list's page-turn handler, with a recorded Api.search.

local PLUGIN = assert(arg[1], "usage: luajit search_more_filters_harness.lua <plugin-root> <luasocket-src>")

package.path = PLUGIN .. "/?.lua;" .. package.path
local support = dofile(PLUGIN .. "/test/support.lua")
support.preload_koreader_stubs()
local r = support.reporter()

local settings, requests, turn_page = {}, {}, nil
local function noop() end
local function stub(name, module) package.preload[name] = function() return module end end
stub("ui/uimanager", { nextTick = function(_, fn) fn() end, close = noop })
stub("ui/network/manager", { willRerunWhenOnline = function() return false end })
stub("zlibrary.ota", { maybeNotifyUpdate = noop })
stub("zlibrary.async_helper", { runCancellable = function(task, on_success) on_success(task()) end })
stub("zlibrary.config", {
    hasCredentials = function() return true end,
    getUserSession = function() return { user_id = "1", user_key = "key" } end,
    getCredentials = function() return {} end,
    addSearchHistory = noop,
    getViewSettings = function() return {} end,
    getSearchLanguages = function() return settings.languages end,
    getSearchExtensions = function() return settings.extensions end,
    getSearchOrder = function() return settings.order end,
    getSearchContentType = function() return settings.content_type end,
})
stub("zlibrary.api", {
    search = function(query, _, _, languages, extensions, order, page, content_type)
        requests[#requests + 1] = string.format("%s|%s|%s|%s|%s|%d", query, table.concat(languages, ","),
            table.concat(extensions, ","), table.concat(order, ","), content_type, page)
        return { results = { { id = page, title = "Book " .. page } } }
    end,
})
stub("zlibrary.ui", {
    showCancellableLoadingMessage = function() return {} end,
    closeMessage = noop, showInfoMessage = noop, showErrorMessage = noop,
    createBookMenuItem = function(book) return { text = book.title } end,
    appendSearchResultsToMenu = noop,
    createSearchResultsMenu = function(_, _, _, on_goto_page)
        turn_page = on_goto_page
        return { page_num = 1, updateItems = noop }
    end,
})

local plugin = setmetatable({}, { __index = require("zlibrary.plugin_search") })
local function loadMore() turn_page({ page_num = 1, updateItems = noop }, 1) end
local function last() return requests[#requests] end

settings = { languages = { "dutch", "english" }, extensions = { "EPUB" }, order = { "year" }, content_type = "book" }
plugin:performSearch("dune")
r.check("the first page uses the settings", last() == "dune|dutch,english|EPUB|year|book|1", last())
loadMore()
r.check("the second page asks for the same", last() == "dune|dutch,english|EPUB|year|book|2", last())

settings = { languages = { "german" }, extensions = { "PDF" }, order = { "title" }, content_type = "article" }
loadMore()
r.check("also after the settings were changed without a new search", last() == "dune|dutch,english|EPUB|year|book|3", last())

plugin:performSearch("dune")
r.check("a new search uses the new ones", last() == "dune|german|PDF|title|article|1", last())
loadMore()
r.check("and so does its second page", last() == "dune|german|PDF|title|article|2", last())

-- From no filters to some: "none" has to be kept as well, not taken for "not known".
settings = { languages = {}, extensions = {}, order = {}, content_type = "book" }
plugin:performSearch("emma")
settings = { languages = { "german" }, extensions = { "PDF" }, order = { "title" }, content_type = "book" }
loadMore()
r.check("a search without filters stays without", last() == "emma||||book|2", last())

r.finish()
