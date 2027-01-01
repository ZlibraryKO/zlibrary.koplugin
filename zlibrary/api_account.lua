-- The signed-in reader's lists and actions: downloaded, favourites, booklists, the download quota,
-- adding to and creating booklists, and adding/removing favourites and downloaded entries.
-- Part of the Api facade; see api_core.lua.

local Config = require("zlibrary.config")
local logger = require("zlibrary.log")
local json = require("json")
local T = require("zlibrary.gettext")
local Api = require("zlibrary.api_core")
local Shared = require("zlibrary.api_shared")
local _safeTrim = Shared._safeTrim
local _authedHeaders = Shared._authedHeaders
local _transformApiBookData = Shared._transformApiBookData
local _extractErrorFromJsonBody = Shared._extractErrorFromJsonBody

function Api.getDownloadedBooks(user_id, user_key, page, order)

    page = page or 1

    local url = Config.getDownloadedBooksUrl(page, order)
    if not url then
        logger.warn("Api.getDownloadedBooks - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getDownloadedBooksUrl(page, order)
        end,
    }

    if http_result.error then
        logger.warn("Api.getDownloadedBooks - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getDownloadedBooks - No response body")
        return { error = T("Failed to fetch downloaded books (no response body).") }
    end

    -- Get nil instead of functions for 'null' by using JSON.decode.simple
    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getDownloadedBooks - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse downloaded books response.") }
    end
     
    if not (data.success == 1 and data.books and type(data.pagination) == "table") then
        logger.warn("Api.getDownloadedBooks - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for downloaded books.") }
    end

    local pagination = data.pagination
    local has_more_results = type(data.books) == "table" and #data.books > 0 
    and pagination.total_pages and pagination.current 
    and page == pagination.current and pagination.current < pagination.total_pages

    local transformed_books = _transformApiBookData(data.books)
    return { has_more_results = has_more_results, books = transformed_books }
end

function Api.getFavoriteBooks(user_id, user_key, page, order)

    page = page or 1
    
    local url = Config.getFavoriteBooksUrl(page, order)
    if not url then
        logger.warn("Api.getFavoriteBooks - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getFavoriteBooksUrl(page, order)
        end,
    }
    
    if http_result.error then
        logger.warn("Api.getFavoriteBooks - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getFavoriteBooks - No response body")
        return { error = T("Failed to fetch favorite books (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getFavoriteBooks - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse favorite books response.") }
    end

    if not (data.success == 1 and data.books and data.pagination) then
        logger.warn("Api.getFavoriteBooks - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for favorite books.") }
    end
    
    local pagination = data.pagination
    local has_more_results = type(data.books) == "table" and #data.books > 0 
    and pagination.total_pages and pagination.current 
    and page == pagination.current and pagination.current < pagination.total_pages

    local transformed_books = _transformApiBookData(data.books)
    return { has_more_results = has_more_results, books = transformed_books }
end

function Api.getBooklists(user_id, user_key, book_id)
    local url = Config.getBooklistsUrl(book_id)
    if not url then
        logger.warn("Api.getBooklists - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = _authedHeaders(user_id, user_key),
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getBooklistsUrl(book_id)
        end,
    }

    -- Passed through unchanged: Api.isAuthenticationError matches "Please login" in it to re-login.
    if http_result.error then
        logger.warn("Api.getBooklists - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getBooklists - No response body")
        return { error = T("Failed to fetch booklists (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or type(data) ~= "table" then
        logger.warn("Api.getBooklists - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse booklists response.") }
    end

    if data.success ~= 1 or type(data.list) ~= "table" then
        logger.warn("Api.getBooklists - API error: ", http_result.body)
        return { error = _extractErrorFromJsonBody(http_result.body) or T("API returned an error for booklists.") }
    end

    local booklists = {}
    for _, entry in ipairs(data.list) do
        local id = type(entry) == "table" and tonumber(entry.id)
        if id then
            table.insert(booklists, {
                id = id,
                name = _safeTrim(entry.title, T("Untitled")),
                count = tonumber(entry.books_count),
                has_book = tonumber(entry.readlistBookId) ~= nil,
            })
        end
    end
    return { booklists = booklists }
end

function Api.getBooklistBooks(user_id, user_key, booklist_id, page, is_redir_callback)
    page = page or 1

    local url = Config.getBooklistBooksUrl(booklist_id, page)
    if not url then
        logger.warn("Api.getBooklistBooks - Base URL or booklist id missing")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)
    headers["Content-Length"] = "0"

    -- A function, not a URL: a 301/302/303 turns the POST into a GET (_applyRedirectMethod).
    local http_result = Api.makeHttpRequest{
        url = url,
        method = "POST",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = (not is_redir_callback) and function()
            return function() return Api.getBooklistBooks(user_id, user_key, booklist_id, page, true) end
        end,
    }

    if is_redir_callback then return http_result end
    if http_result.error then
        logger.warn("Api.getBooklistBooks - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getBooklistBooks - No response body")
        return { error = T("Failed to fetch booklist books (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or type(data) ~= "table" then
        logger.warn("Api.getBooklistBooks - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse booklist books response.") }
    end

    if data.success ~= 1 or type(data.books) ~= "table" then
        logger.warn("Api.getBooklistBooks - API error: ", http_result.body)
        return { error = _extractErrorFromJsonBody(http_result.body) or T("API returned an error for booklist books.") }
    end

    local books = {}
    for _, entry in ipairs(data.books) do
        if type(entry) == "table" and type(entry.book) == "table" then
            table.insert(books, entry.book)
        end
    end

    local has_more
    local pagination = data.pagination
    if type(pagination) == "table" and tonumber(pagination.total_pages) then
        has_more = (tonumber(pagination.current) or page) < tonumber(pagination.total_pages)
    else
        has_more = #data.books >= Config.BOOKLIST_PAGE_SIZE
    end

    return { books = _transformApiBookData(books), has_more_results = has_more }
end

local function _booklistWriteResult(caller, http_result)
    if http_result.error then
        logger.warn(caller .. " - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    local ok, data = pcall(json.decode, http_result.body or "", json.decode.simple)
    if ok and type(data) == "table" and data.success == 1 then
        return { success = true }
    end
    logger.warn(caller .. " - API error: ", http_result.body)
    return { error = _extractErrorFromJsonBody(http_result.body) or T("API returned an error, please try again") }
end

function Api.addToBooklist(user_id, user_key, booklist_id, book_id)
    local url = Config.getAddToBooklistUrl(booklist_id, book_id)
    if not url then
        logger.warn("Api.addToBooklist - Base URL, booklist id or book id missing")
        return { error = T("Z-library server URL not configured.") }
    end

    return _booklistWriteResult("Api.addToBooklist", Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = _authedHeaders(user_id, user_key),
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getAddToBooklistUrl(booklist_id, book_id)
        end,
    })
end

-- Creates a booklist holding the book. Without a `private` field the list is public, as on the website.
function Api.createBooklist(user_id, user_key, name, book_id, is_redir_callback)
    local url = Config.getCreateBooklistUrl()
    if not url then
        logger.warn("Api.createBooklist - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local body = json.encode({ title = name, description = "", bookId = tonumber(book_id) })
    local headers = _authedHeaders(user_id, user_key)
    headers["Content-Type"] = "text/plain;charset=UTF-8"
    headers["Content-Length"] = tostring(#body)

    -- A function, not a URL: a 301/302/303 turns the POST into a GET (_applyRedirectMethod).
    local http_result = Api.makeHttpRequest{
        url = url,
        method = "POST",
        headers = headers,
        body = body,
        timeout = Config.getPopularTimeout(),
        onRedirect = (not is_redir_callback) and function()
            return function() return Api.createBooklist(user_id, user_key, name, book_id, true) end
        end,
    }

    if is_redir_callback then return http_result end
    return _booklistWriteResult("Api.createBooklist", http_result)
end

-- Removes the book from the account's download history on the server. The list under My Books is that
-- history, so there is nothing local to delete here -- the entry may well have been downloaded on
-- another device. Same shape as unfavoriteBook: a GET that answers with success = 1.
function Api.deleteDownloadedBook(user_id, user_key, book_stub)
    local url = type(book_stub) == "table" and Config.getDeleteDownloadedUrl(book_stub.id) or nil
    if not url then
        logger.warn("Api.deleteDownloadedBook - Base URL not configured or book id missing")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getDeleteDownloadedUrl(book_stub.id)
        end,
    }

    if http_result.error then
        logger.warn("Api.deleteDownloadedBook - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.deleteDownloadedBook - No response body")
        return { error = T("Failed to remove the book from downloaded (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or type(data) ~= "table" then
        logger.warn("Api.deleteDownloadedBook - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse the remove from downloaded response.") }
    end

    if data.success ~= 1 then
        logger.warn("Api.deleteDownloadedBook - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for remove from downloaded.") }
    end

    return { success = true }
end

function Api.unfavoriteBook(user_id, user_key, book_stub)
    local url = Config.getUnFavoriteUrl(book_stub.id)
    if not url then
        logger.warn("Api.unfavoriteBook - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getUnFavoriteUrl(book_stub.id)
        end,
    }

    if http_result.error then
        logger.warn("Api.unfavoriteBook - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.unfavoriteBook - No response body")
        return { error = T("Failed to fetch unfavorite book (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.unfavoriteBook - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse unfavorite book response.") }
    end

    if data.success ~= 1 then
        logger.warn("Api.unfavoriteBook - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for unfavorite book.") }
    end

    return { success = true }
end

function Api.getDownloadQuotaStatus(user_id, user_key)
    local url = Config.getDownloadQuotaUrl()
    if not url then
        logger.warn("Api.getDownloadQuotaStatus - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = Config.getDownloadQuotaUrl,
    }

    if http_result.error then
        logger.warn("Api.getDownloadQuotaStatus - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getDownloadQuotaStatus - No response body")
        return { error = T("Failed to fetch download quota status (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getDownloadQuotaStatus - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse download quota status response.") }
    end

    if not (data.success == 1 and type(data.user) == "table" and data.user.downloads_today ~= nil )then
        logger.warn("Api.getDownloadQuotaStatus - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for download quota status.") }
    end

    return { quota_status = {today = data.user.downloads_today, limit = data.user.downloads_limit}}
end

-- How many pages getFavoriteBookIds reads before it stops: 20 pages of 30 is 600 favourites.
-- The bound is for the request count, not the memory -- this is a free service, and the ids are
-- refetched every half hour while the cache is in use. Past it, older favourites read as not
-- favourited, which is what every favourite past the 30th did before the list was paged.
local FAVORITE_IDS_MAX_PAGES = 20

-- The id of every saved book, for the favourite button. The cache this fills is taken as the
-- whole truth -- a book missing from it shows "Add To Favorites" -- so it has to be the whole
-- list: every page, and an error rather than a partial list when a later page fails. Returns
-- { books = { { id = ... }, ... } } with nothing but ids, since the result crosses a pipe from
-- the preloader's child and full book records for hundreds of favourites would be most of it.
function Api.getFavoriteBookIds(user_id, user_key)
    local headers = _authedHeaders(user_id, user_key)
    local ids = {}
    local page = 1

    while true do
        local url = Config.getFavoriteBookIdsUrl(page)
        if not url then
            logger.warn("Api.getFavoriteBookIds - Base URL not configured")
            return { error = T("Z-library server URL not configured.") }
        end

        local http_result = Api.makeHttpRequest{
            url = url,
            method = "GET",
            headers = headers,
            timeout = Config.getPopularTimeout(),
            onRedirect = function()
                return Config.getFavoriteBookIdsUrl(page)
            end,
        }

        if http_result.error then
            logger.warn("Api.getFavoriteBookIds - HTTP request error: ", http_result.error)
            return { error = http_result.error }
        end

        if not http_result.body then
            logger.warn("Api.getFavoriteBookIds - No response body")
            return { error = T("Failed to fetch favorite-book IDs (no response body).") }
        end

        local success, data = pcall(json.decode, http_result.body, json.decode.simple)
        if not success or not data then
            logger.warn("Api.getFavoriteBookIds - Failed to decode JSON: ", http_result.body)
            return { error = T("Failed to parse favorite-book IDs.") }
        end

        if not (data.success == 1 and type(data.books) == "table") then
            logger.warn("Api.getFavoriteBookIds - API error: ", http_result.body)
            return { error = data.message or T("API returned an error for favorite-book IDs.") }
        end

        for _, book in ipairs(data.books) do
            if type(book) == "table" and book.id ~= nil then
                ids[#ids + 1] = { id = book.id }
            end
        end

        -- The pagination block when there is one; otherwise a full page is the only hint that
        -- another may follow, the same fallback getBooklistBooks uses.
        local pagination = data.pagination
        local total_pages = type(pagination) == "table" and tonumber(pagination.total_pages)
        local more
        if total_pages then
            more = page < total_pages
        else
            more = #data.books >= Config.SEARCH_RESULTS_LIMIT
        end
        if not more or #data.books == 0 then break end
        if page >= FAVORITE_IDS_MAX_PAGES then
            logger.warn(string.format("Api.getFavoriteBookIds - stopped after %d pages; older favourites are not known",
                FAVORITE_IDS_MAX_PAGES))
            break
        end
        page = page + 1
    end

    return { books = ids }
end

function Api.favoriteBook(user_id, user_key, book_stub)
    local url = Config.getFavoriteUrl(book_stub.id)
    if not url then
        logger.warn("Api.favoriteBook - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getFavoriteUrl(book_stub.id)
        end,
    }

    if http_result.error then
        logger.warn("Api.favoriteBook - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.favoriteBook - No response body")
        return { error = T("Failed to fetch favorite book (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.favoriteBook - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse favorite book response.") }
    end

    if data.success ~= 1 then
        logger.warn("Api.favoriteBook - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for favorite book.") }
    end

    return { success = true }
end

return Api
