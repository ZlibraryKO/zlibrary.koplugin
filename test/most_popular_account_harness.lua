-- Does Most popular with filters ask for an account, and sign in again once when refused?
--
-- With language or format filters, Most popular is a search (order=popular, empty query). Since
-- 2026-12-16 Z-library refuses a search that carries no session, even with the source header; a
-- stale session was refused already. Api.getMostPopularBooks then shows the unfiltered list
-- (filters_ignored) and marks it search_refused. Like performSearch, the tab must:
--
--   * with filters and no account, ask for one before fetching; without filters, fetch as before
--     (Z-library's own list needs no account);
--   * on a refused filtered list, sign in once and fetch again -- only with a password to sign in
--     with, and not for a session refused straight after a sign-in;
--   * show the unfiltered stand-in when the fresh session is refused too, or there is nothing to
--     sign in with;
--   * never sign in for an unfiltered list.
--
-- Drives the real Most popular toggle (plugin_browse.lua), the real _requestDispatcher and
-- _fetchBookList (plugin_requests.lua) and the real sign-in decision (plugin_search.lua), with a
-- scripted Api.getMostPopularBooks and a fake login.

local PLUGIN = assert(arg[1], "usage: luajit most_popular_account_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local CLASS = support.plugin_class_files(PLUGIN)
local SEARCH = PLUGIN .. "/zlibrary/plugin_search.lua"

local popular_block = support.extract_block(CLASS,
    "toggle_items = {{%s*(text = T%(\"Most popular\"%),.-end)}, {%s*text = T%(\"Recommended\"%)")
local helpers = support.extract_block(SEARCH,
    "(\nlocal function _canSignInAgain%(.-\nlocal function _mayRenewSessionFor%(.-\nend\n)")
local decide = support.extract_block(SEARCH, "(\nfunction Zlibrary:_signInAgainForSearch%(.-\nend\n)")
local dispatcher = support.extract_block(CLASS, "(\nfunction Zlibrary%:_requestDispatcher%(.-\nend\n)")
local fetch_list = support.extract_block(CLASS, "(\nfunction Zlibrary%:_fetchBookList%(.-\nend)")

local FILTERED = { books = { { id = "f1" } }, filtered = true, has_more_results = false }
local STAND_IN = { books = { { id = "u1" } }, filters_ignored = true, search_refused = true }
local UNFILTERED = { books = { { id = "u1" } } }

-- opts.account: "password" (email + password stored), "file" (session only) or "none".
-- opts.filters: whether search languages are set.
-- opts.answers: what each getMostPopularBooks call returns, in order (the last one repeats).
-- opts.login_ok: what the fake login reports; on success it hands out a fresh session key.
local function newRig(opts)
    local rig = {
        account = opts.account or "password",
        session_key = "stale",
        answers = opts.answers or { FILTERED },
        fetches = {},          -- the session key each fetch carried
        logins = 0,
        shown = {},            -- what each displayed list was: "filtered", "stand-in", "plain"
        errors = 0,
    }
    local env = {
        type = type, tostring = tostring, string = string, ipairs = ipairs, math = math,
        -- The dispatcher calls table.unpack, which plain Lua 5.1 does not have.
        table = setmetatable({ unpack = table.unpack or unpack }, { __index = table }),
        T = function(s) return s end,
    }
    env.logger = { dbg = function() end, info = function() end, warn = function() end, err = function() end }
    env.UIManager = { nextTick = function(_, fn) fn() end }
    env.NetworkMgr = { willRerunWhenOnline = function() return false end }
    env.Ota = { maybeNotifyUpdate = function() end }
    env.Config = {
        hasCredentials = function() return rig.account ~= "none" end,
        getCredentials = function()
            if rig.account == "password" then return { username = "reader@example.com", password = "hunter2" } end
            return {}
        end,
        getUserSession = function()
            if rig.account == "none" then return nil end
            return { user_id = "42", user_key = rig.session_key }
        end,
        getMostPopularCacheKey = function() return "popular" end,
        getSearchLanguages = function() return opts.filters and { "english" } or {} end,
        getSearchExtensions = function() return {} end,
    }
    env.Api = {
        isAuthenticationError = function() return false end,
        getMostPopularBooks = function(_, user_key)
            table.insert(rig.fetches, tostring(user_key))
            return rig.answers[math.min(#rig.fetches, #rig.answers)]
        end,
    }
    env.Ui = {
        showLoadingMessage = function() return {} end,
        showCancellableLoadingMessage = function() return {} end,
        closeMessage = function() end,
        showInfoMessage = function() end,
        showErrorMessage = function() rig.errors = rig.errors + 1 end,
        showRetryErrorDialog = function() rig.errors = rig.errors + 1 end,
        colonConcat = function(a, b) return tostring(a) .. ": " .. tostring(b) end,
    }
    -- The real routing: a result carrying .error goes to on_error as a bare string.
    env.AsyncHelper = { runCancellable = function(task, on_success, on_error)
        local res = task()
        if type(res) == "table" and res.error then on_error(tostring(res.error)) else on_success(res) end
    end }

    local chunk = assert(loadstring("local Zlibrary = {}\n" .. helpers .. decide .. dispatcher
        .. fetch_list .. "\nreturn Zlibrary", "=most_popular_plugin"))
    setfenv(chunk, env)
    local Z = chunk()
    Z.ui = {}
    Z.login = function(_, callback)
        rig.logins = rig.logins + 1
        -- A sign-in loop would recurse until the stack runs out; stop it so the counts fail
        -- a check instead.
        if opts.login_ok == false or rig.logins > 5 then callback(false); return end
        if rig.account == "none" then rig.account = "password" end
        rig.session_key = "fresh" .. rig.logins
        callback(true)
    end
    env.self = Z

    local toggle = assert(loadstring("return {" .. popular_block .. "}", "=most_popular_toggle"))
    setfenv(toggle, env)
    local item = toggle()
    local widget = {
        setPaginationState = function() end,
        reloadFromBookData = function(_, books, filters_ignored)
            local kind = filters_ignored and "stand-in" or (books[1].id == "f1" and "filtered" or "plain")
            table.insert(rig.shown, kind)
        end,
        appendBatchDataAndReload = function() end,
    }
    rig.open = function() item.callback(widget, 1, false) end
    rig.Z = Z
    return rig
end

local function describe(rig)
    return string.format("logins %d, fetches %s, shown %s, errors %d", rig.logins,
        table.concat(rig.fetches, ","), table.concat(rig.shown, ","), rig.errors)
end

-- ---------------------------------------------------------------- no account
do
    local rig = newRig({ account = "none", filters = true })
    rig.open()
    r.check("filtered Most popular with no account asks for one before fetching",
            rig.logins == 1 and rig.fetches[1] == "fresh1", describe(rig))
    r.check("and shows the filtered list once signed in", rig.shown[1] == "filtered", describe(rig))

    local dismissed = newRig({ account = "none", filters = true, login_ok = false })
    dismissed.open()
    r.check("closing the credentials dialog fetches nothing", #dismissed.fetches == 0
            and #dismissed.shown == 0 and dismissed.errors == 0, describe(dismissed))

    local plain = newRig({ account = "none", filters = false, answers = { UNFILTERED } })
    plain.open()
    r.check("without filters it needs no account: no sign-in, the list shows",
            plain.logins == 0 and plain.fetches[1] == "nil" and plain.shown[1] == "plain", describe(plain))
end

-- ---------------------------------------------------------------- a session that stopped working
do
    local rig = newRig({ filters = true, answers = { STAND_IN, FILTERED } })
    rig.open()
    r.check("a refused filtered list signs in again once and fetches again with the new session",
            rig.logins == 1 and #rig.fetches == 2 and rig.fetches[2] == "fresh1", describe(rig))
    r.check("and shows only the filtered list, not the stand-in first",
            #rig.shown == 1 and rig.shown[1] == "filtered", describe(rig))
end

-- ---------------------------------------------------------------- Z-library refusing the fresh session too
do
    local rig = newRig({ filters = true, answers = { STAND_IN } })
    rig.open()
    r.check("refused after the fresh sign-in: the unfiltered stand-in shows, without an error",
            rig.logins == 1 and #rig.fetches == 2 and #rig.shown == 1 and rig.shown[1] == "stand-in"
                and rig.errors == 0, describe(rig))
    rig.open()
    r.check("and the next open shows it again without another sign-in",
            rig.logins == 1 and #rig.fetches == 3 and rig.shown[2] == "stand-in", describe(rig))

    -- Answered again: the guard lifts, and a later refusal is worth its one sign-in.
    rig.answers = { FILTERED }
    rig.fetches = {}
    rig.open()
    rig.answers = { STAND_IN, FILTERED }
    rig.fetches = {}
    rig.open()
    r.check("after a filtered list is answered, a later refusal signs in again",
            rig.logins == 2 and rig.shown[#rig.shown] == "filtered", describe(rig))
end

-- ---------------------------------------------------------------- shared with search
do
    -- The guard is the one performSearch uses: a session refused right after its sign-in in
    -- Most popular is not signed in again for by a search either, and the other way round.
    local rig = newRig({ filters = true, answers = { STAND_IN } })
    rig.open()
    r.check("a refusal after the fresh sign-in is remembered on the plugin, where search reads it",
            rig.Z._search_refused_session_key == "fresh1", tostring(rig.Z._search_refused_session_key))
end

-- ---------------------------------------------------------------- nothing to sign in with
do
    local rig = newRig({ account = "file", filters = true, answers = { STAND_IN } })
    rig.open()
    r.check("a session set only in the credentials file is not renewed: the stand-in shows",
            rig.logins == 0 and #rig.fetches == 1 and rig.shown[1] == "stand-in", describe(rig))
end

-- ---------------------------------------------------------------- unfiltered lists
do
    local rig = newRig({ filters = false, answers = { UNFILTERED } })
    rig.Z._search_refused_session_key = "stale"
    rig.open()
    r.check("an unfiltered list signs in no one", rig.logins == 0 and rig.shown[1] == "plain", describe(rig))
    r.check("and, not being a search, leaves the search guard as it was",
            rig.Z._search_refused_session_key == "stale", tostring(rig.Z._search_refused_session_key))
end

r.finish()
