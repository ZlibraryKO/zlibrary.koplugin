-- Searching: running a search and the paged results list, which loads more from the server as the
-- reader reaches its last page.
--
-- Part of the plugin class. main.lua used to hold all of it in one 1,579-line file; it now copies
-- the methods each part returns onto the class at load (see the end of main.lua). The methods are
-- written exactly as they were there -- `function Zlibrary:name(...)` on this local table -- so
-- `self` is the plugin instance as before. Diff with --color-moved against the commit before the
-- split to see where the code came from.

local UIManager = require("ui/uimanager")
local NetworkMgr = require("ui/network/manager")
local T = require("zlibrary.gettext")
local Config = require("zlibrary.config")
local Api = require("zlibrary.api")
local Ui = require("zlibrary.ui")
local AsyncHelper = require("zlibrary.async_helper")
local logger = require("zlibrary.log")
local Ota = require("zlibrary.ota")

local Zlibrary = {}

-- Whether a search refused with "Access denied" is worth one fresh sign-in. Since 2026-11-26 the
-- server answers a search that way when the session is missing or one it cannot use (it used to
-- ignore such a session and answer anyway), and also when it refuses searches altogether, as it
-- did for everyone from 2026-11-23. The answer does not say which, so: sign in again only when
-- there is a password to do it with (a session set in zlibrary_credentials.lua alone cannot be
-- renewed), and not for a session that was refused straight after a sign-in -- then it is the
-- server refusing, and signing in before every search would only earn "Too many logins".
local function _canSignInAgain()
    local credentials = Config.getCredentials()
    return credentials.username and credentials.username ~= ""
        and credentials.password and credentials.password ~= ""
end

local function _mayRenewSessionFor(plugin, user_session)
    if not _canSignInAgain() then return false end
    return not (user_session and user_session.user_key
        and user_session.user_key == plugin._search_refused_session_key)
end

-- For every answer to a request that runs a search -- performSearch, and Most popular with
-- language or format filters, which is a search too -- whether to sign in again and repeat it.
-- refused: the answer was "Access denied"; may_renew: this is the first try, not the repeat after
-- a sign-in. Keeps the guard above in one place: a session refused straight after its sign-in is
-- remembered, and forgotten again once a search is answered.
function Zlibrary:_signInAgainForSearch(refused, user_session, may_renew)
    if not refused then
        self._search_refused_session_key = nil
        return false
    end
    if may_renew and _mayRenewSessionFor(self, user_session) then return true end
    if not may_renew then
        -- Refused with the session a sign-in has just handed out: the server is refusing
        -- searches, not this session.
        self._search_refused_session_key = user_session and user_session.user_key
    end
    return false
end

function Zlibrary:performSearch(query)
    -- Before the network gate, like the account gate in _requestDispatcher: search needs an
    -- account since 2026-11-26, and asking needs no radio.
    if not Config.hasCredentials() then
        self:login(function(login_ok)
            if login_ok then
                self:performSearch(query)
            end
        end)
        return
    end

    if NetworkMgr:willRerunWhenOnline(function()
        logger.dbg("Zlibrary:network - network is up, re-running", "performSearch")
        self:performSearch(query)
    end) then
        logger.dbg("Zlibrary:network - waiting for the network before", "performSearch")
        return
    end

    -- At most one sign-in per search, and only for "Access denied" (see _mayRenewSessionFor and
    -- the refused result the task turns it into).
    -- Any other error goes to the retry dialog: a "Please login" in some other error text must
    -- not put a credentials dialog in the middle of a search. The session goes with every
    -- request: it is what the server checks, and it carries the account's website settings,
    -- such as hiding 18+ books.
    local function attemptSearch(may_renew_session)
        local user_session = Config.getUserSession()
        local loading_msg = Ui.showCancellableLoadingMessage(string.format(T("Searching for \"%s\"..."), query))

        local selected_languages = Config.getSearchLanguages()
        local selected_extensions = Config.getSearchExtensions()
        local selected_order = Config.getSearchOrder()
        local content_type = Config.getSearchContentType()
        local current_page_to_search = 1

        local task = function()
            local res = Api.search(query, user_session and user_session.user_id, user_session and user_session.user_key, selected_languages, selected_extensions, selected_order, current_page_to_search, content_type)
            -- AsyncHelper hands a result carrying .error to on_error as a bare string, which
            -- loses api_error. A refusal has to reach on_success whole to be told apart.
            if type(res) == "table" and res.api_error == "Access denied" then
                return { refused = true, refusal_text = res.error }
            end
            return res
        end

        local on_success
        on_success = function(api_result)
            if api_result.refused then
                if self:_signInAgainForSearch(true, user_session, may_renew_session) then
                    Ui.closeMessage(loading_msg)
                    logger.dbg("Zlibrary:performSearch - search refused, signing in again once")
                    self:login(function(login_ok)
                        if login_ok then
                            attemptSearch(false)
                        end
                    end)
                    return
                end
                -- Nothing to sign in with: the session is what stopped working, so say that rather
                -- than blame Z-library.
                local refusal_text = _canSignInAgain() and api_result.refusal_text or Api.searchSignInText()
                Ui.showSearchErrorDialog(refusal_text, query, user_session, selected_languages, selected_extensions, selected_order, current_page_to_search, loading_msg, on_success, function(final_err_msg)
                    -- Cancel callback - user already knows about the error
                end, content_type)
                return
            end

            if api_result.error then
                -- Use the retry dialog for timeouts and HTTP 400 errors
                Ui.showSearchErrorDialog(api_result.error, query, user_session, selected_languages, selected_extensions, selected_order, current_page_to_search, loading_msg, on_success, function(final_err_msg)
                    -- Cancel callback - user already knows about the error
                end, content_type)
                return
            end

            -- Answered, even if with nothing: a later refusal is worth a sign-in once more.
            self:_signInAgainForSearch(false)

            if not api_result.results or #api_result.results == 0 then
                Ui.closeMessage(loading_msg)
                Ui.showInfoMessage(string.format(T("No results found for \"%s\"."), query))
                return
            end

            Ui.closeMessage(loading_msg)
            logger.dbg(string.format("Zlibrary:performSearch - Fetch successful. Results: %d", #api_result.results))
            Config.addSearchHistory(query)
            self.current_search_query = query
            -- Kept with the results rather than read again for the next page: changing these in the
            -- search dialog and closing it would otherwise append articles to a list of books, or
            -- books in another language or order.
            self.current_search_content_type = content_type
            self.current_search_filters = {
                languages = selected_languages, extensions = selected_extensions, order = selected_order }
            self.current_search_api_page_loaded = current_page_to_search
            self.all_search_results_data = api_result.results
            self.has_more_api_results = true

            UIManager:nextTick(function()
                self:displaySearchResults(self.all_search_results_data, self.current_search_query)
            end)
        end

        local on_error_handler = function(err_msg)
            -- Use the retry dialog for timeouts and HTTP 400 errors
            Ui.showSearchErrorDialog(err_msg, query, user_session, selected_languages, selected_extensions, selected_order, current_page_to_search, loading_msg, on_success, function(final_err_msg)
                -- Cancel callback - user already knows about the error
            end, content_type)
        end

        AsyncHelper.runCancellable(task, on_success, on_error_handler, loading_msg)
    end

    attemptSearch(true)
end

function Zlibrary:displaySearchResults(initial_book_data_list, query_string)
    if not initial_book_data_list or #initial_book_data_list == 0 then
        logger.dbg("Zlibrary:displaySearchResults - No initial results to display.")
        return
    end

    local menu_items = {}
    logger.dbg(string.format("Zlibrary:displaySearchResults - Preparing menu items from %d initial results.", #initial_book_data_list))
    local opts = Config.getViewSettings()
    local  is_show_cover = opts.show_cover_search ~= false

    for i = 1, #initial_book_data_list do
        local book_menu_item_data = initial_book_data_list[i]
        menu_items[i] = Ui.createBookMenuItem(book_menu_item_data, self, is_show_cover)
    end

    if self.active_results_menu then
        UIManager:close(self.active_results_menu)
        self.active_results_menu = nil
    end

    local function on_goto_page_handler(menu_instance, new_page_number)
        menu_instance.prev_focused_path = nil
        menu_instance.page = new_page_number

        local is_last_page_of_current_items = (new_page_number == menu_instance.page_num)

        if is_last_page_of_current_items and self.has_more_api_results then
            logger.dbg(string.format("Zlibrary: Reached page %d (last page of current items). Attempting to load more from API.", new_page_number))

            local next_api_page_to_fetch = self.current_search_api_page_loaded + 1
            local loading_msg_more = Ui.showCancellableLoadingMessage(string.format(T("Loading more results (Page %s)..."), next_api_page_to_fetch))

            local user_session_more = Config.getUserSession()
            local filters = self.current_search_filters

            local task_load_more = function()
                return Api.search(self.current_search_query, user_session_more.user_id, user_session_more.user_key, filters.languages, filters.extensions, filters.order, next_api_page_to_fetch, self.current_search_content_type)
            end

            local on_success_load_more
            local on_error_load_more

            on_success_load_more = function(api_result_more)
                Ui.closeMessage(loading_msg_more)
                if api_result_more.error then
                    -- No sign-in here. The first page was answered with this same session moments
                    -- ago, so a refusal now is not a stale session, and performSearch already
                    -- carries the one guarded sign-in a search gets. An auth-retry copied here
                    -- once had no one-shot guard and could loop fetch -> login -> fetch. Any
                    -- error just surfaces.
                    Ui.showErrorMessage(Ui.colonConcat(T("Failed to load more results"), tostring(api_result_more.error)))
                    -- The fetch failed with the page counter already advanced; redraw what is
                    -- actually loaded so the display and the counter agree again.
                    menu_instance:updateItems(1, true)
                    return
                end

                local new_book_objects = api_result_more.results
                if new_book_objects and #new_book_objects > 0 then
                    logger.dbg(string.format("Zlibrary: Adding %d new book objects from API.", #new_book_objects))
                    self.current_search_api_page_loaded = next_api_page_to_fetch

                    local new_menu_items_to_add = {}
                    for _, book_api_data_transformed in ipairs(new_book_objects) do
                        table.insert(self.all_search_results_data, book_api_data_transformed)
                        table.insert(new_menu_items_to_add, Ui.createBookMenuItem(book_api_data_transformed, self, is_show_cover))
                    end
                    Ui.appendSearchResultsToMenu(menu_instance, new_menu_items_to_add)
                else
                    logger.dbg("Zlibrary: No more results from API or API returned empty.")
                    self.has_more_api_results = false
                    Ui.showInfoMessage(T("No more results found."))
                    menu_instance:updateItems(1, true)
                end
            end

            on_error_load_more = function(err_msg_more)
                Ui.closeMessage(loading_msg_more)
                -- No sign-in: see on_success_load_more.
                Ui.showErrorMessage(Ui.colonConcat(T("Failed to load more results"), tostring(err_msg_more)))
                -- Same as the error path above: redraw so the page counter matches the display.
                menu_instance:updateItems(1, true)
            end

            AsyncHelper.runCancellable(task_load_more, on_success_load_more, on_error_load_more, loading_msg_more, function()
                -- Same as the error path above: the page counter was already advanced, so
                -- redraw what is actually loaded to keep display and counter in agreement.
                menu_instance:updateItems(1, true)
            end)
        else
            if is_last_page_of_current_items and not self.has_more_api_results then
                logger.dbg("Zlibrary: Reached last page, and no more API results to load.")
            end
            menu_instance:updateItems(1, true)
        end
        return true
    end

    -- Seed the box with the query that produced this page: refining a search is far more common
    -- than starting an unrelated one, and an empty box throws that away.
    self.active_results_menu = Ui.createSearchResultsMenu(self.ui, query_string, menu_items, on_goto_page_handler, opts,
        function() Ui.showSearchDialog(self, query_string) end,
        -- Holding a row downloads it without opening the detail view. downloadBook resolves the
        -- link from the id and hash a search result already carries, and ends by confirming, so
        -- this hands straight over -- asking here as well produced two dialogs in a row.
        function(book) self:downloadBook(book) end,
        self.current_search_content_type)
    -- The network has just answered, so this is when a quiet update check costs nothing.
    Ota.maybeNotifyUpdate(self.plugin_path)
end

return Zlibrary
