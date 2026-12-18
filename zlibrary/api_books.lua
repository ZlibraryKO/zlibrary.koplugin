-- Finding books: search, the recommended and most-popular lists, book details, similar books and
-- comments. Part of the Api facade; see api_core.lua.

local Config = require("zlibrary.config")
local util = require("util")
local logger = require("zlibrary.log")
local json = require("json")
local T = require("zlibrary.gettext")
local Api = require("zlibrary.api_core")
local Shared = require("zlibrary.api_shared")
local _usableCoverUrl = Shared._usableCoverUrl
local _sessionCookie = Shared._sessionCookie
local _authedHeaders = Shared._authedHeaders
local _transformApiBookData = Shared._transformApiBookData
local _extractErrorFromJsonBody = Shared._extractErrorFromJsonBody

-- Also checked by the menu at fetch time: a list saved to the multi-search cache before a rule here
-- existed still carries the URLs it rejects.
Api.usableCoverUrl = _usableCoverUrl

-- content_type "article" searches Z-library's articles instead of its books. Not in the app API's
-- documentation, but the search endpoint honours it (checked 2026-11-22): each result then carries
-- content_type "article", and opens and downloads through the same endpoints as a book. Anything
-- else sends no content type, so a book search is the request it always was.
-- What a reader sees instead of the server's bare "Access denied" (an HTTP 400). Z-library sent it
-- for every search from 2026-11-23; since 2026-11-26 it sends it only without a valid session.
-- performSearch asks for an account first and signs in again once on this answer, so the text
-- reaches a reader when a fresh session is refused too: Z-library has changed what it accepts, as
-- it did when it started asking for the source header, and the fix is likely a plugin update --
-- which is why the text points at Check for updates rather than saying the plugin is not at fault.
-- No promise that other features still work: true during the 2026-11 outage, not a given next
-- time. (performSearch replaces this when the session cannot be renewed: see Api.searchSignInText.)
local function _searchRefusedText()
    return T("Z-library refused the search. Z-library has changed something on its side; if a fix is out, Check for updates in Settings will find it.")
end

-- What a reader sees instead of the bare "HTTP Error: 429 (HTTP/1.1 429 Too Many Requests)". From
-- 2026-12-17 Z-library answered every search through the app API with a 429 and an empty body: on
-- every mirror, with or without a session, whatever the headers, and on the very first search from
-- an address. Its other endpoints kept working. So it is a limit on searches as a whole, not on
-- this reader -- it started the day after Anna's Archive went offline -- and the reader can only
-- wait. No sign-in for this one: a session changed nothing, and the empty body means the mirror is
-- not marked as blocked either.
local function _searchBusyText()
    return T("Z-library is limiting searches right now, probably because many people are searching. This is on Z-library's side, not your settings. Please try again later.")
end

-- For a refused search when there is no password to sign in again with (a session set only in
-- zlibrary_credentials.lua): then it is the sign-in that stopped working, not Z-library.
function Api.searchSignInText()
    return T("Z-library refused the search because your sign-in no longer works. Sign in again with Set credentials in Settings.")
end

function Api.search(query, user_id, user_key, languages, extensions, order, page, content_type, is_redir_callback)
    -- The query at dbg, not info: what someone searches for is theirs, and crash.log at the default level is
    -- what gets attached to bug reports. The page number is enough to follow a session there.
    logger.dbg(string.format("Zlibrary:Api.search - START - Page: %s", tostring(page)))
    logger.dbg(string.format("Zlibrary:Api.search - Query: %s", tostring(query)))
    local result = { results = nil, total_count = nil, error = nil }

    local search_url = Config.getSearchUrl()
    if not search_url then
        result.error = T("The Z-library server address (URL) is not set. Please configure it in the Z-library plugin settings.")
        logger.err(string.format("Zlibrary:Api.search - END (Configuration error) - Error: %s", result.error))
        return result
    end

    local page_num = page or 1
    local limit_num = Config.SEARCH_RESULTS_LIMIT

    local body_data_parts = {}
    table.insert(body_data_parts, "message=" .. util.urlEncode(query or ""))
    table.insert(body_data_parts, "page=" .. util.urlEncode(tostring(page_num)))
    table.insert(body_data_parts, "limit=" .. util.urlEncode(tostring(limit_num)))

    if languages and #languages > 0 then
        for i, lang in ipairs(languages) do
            table.insert(body_data_parts, string.format("languages[%d]=%s", i - 1, util.urlEncode(lang)))
        end
    end
    -- The format filter is for books. Articles are PDF (299 of 300 in a sample, 2026-11-22), so
    -- with "EPUB" selected an article search found next to nothing.
    if extensions and #extensions > 0 and content_type ~= "article" then
        for i, ext in ipairs(extensions) do
            table.insert(body_data_parts, string.format("extensions[%d]=%s", i - 1, util.urlEncode(ext)))
        end
    end
    if order and #order > 0 then
            table.insert(body_data_parts, "order=" .. util.urlEncode(order[1]))
    end
    if content_type == "article" then
        table.insert(body_data_parts, "content_type=article")
    end

    local body = table.concat(body_data_parts, "&")

    local headers = {
        ["User-Agent"] = Config.getUserAgent(),
        ["Accept"] = "application/json, text/javascript, */*; q=0.01",
        ["Content-Type"] = "application/x-www-form-urlencoded; charset=UTF-8",
        ["Content-Length"] = tostring(#body),
    }
    headers["Cookie"] = _sessionCookie(user_id, user_key)

    logger.dbg(string.format("Zlibrary:Api.search - Request URL: %s, Body: %s", search_url, body))

    local http_result = Api.makeHttpRequest{
        url = search_url,
        method = "POST",
        headers = headers,
        body = body,
        timeout = Config.getSearchTimeout(),
        -- Retry once if the server accepts the connection and then never answers; the user
        -- asked for this, and such a stall is transient. See makeHttpRequest.
        retry_on_stall = true,
        onRedirect = (not is_redir_callback) and function()
            return function(redir_res) return Api.search(query, user_id, user_key, languages, extensions, order, page, content_type, true) end
        end,
    }

    if is_redir_callback then return http_result end
    if http_result.error then
        result.error = http_result.error
        result.status_code = http_result.status_code
        -- The search refusal comes as a 400 with {"success":0,"error":"Access denied"}, so it
        -- lands here, not at the data.error check below.
        result.api_error = _extractErrorFromJsonBody(http_result.body)
        if result.api_error == "Access denied" then
            result.error = _searchRefusedText()
        elseif result.status_code == 429 then
            result.error = _searchBusyText()
        end
        logger.err(string.format("Zlibrary:Api.search - END (HTTP error) - Error: %s, Status: %s", result.error, tostring(result.status_code)))
        return result
    end

    if not http_result.body then
        result.error = T("No response received from server - please try again")
        logger.err(string.format("Zlibrary:Api.search - END (Empty body) - Error: %s", result.error))
        return result
    end

    -- See Api.login: the pcall catches the unparseable body json.decode raises on, and
    -- json.decode.simple keeps json null from decoding to a truthy function sentinel.
    local success, data = pcall(json.decode, http_result.body, json.decode.simple)

    if not success or type(data) ~= "table" then
        result.error = T("Invalid response format from server")
        logger.err(string.format("Zlibrary:Api.search - END (JSON error) - Error: %s, Body: %s", result.error, tostring(http_result.body)))
        return result
    end

    if data.error then
        -- data.error may be a string or an object; guard the index the way _extractErrorFromJsonBody does.
        local api_message = (type(data.error) == "table" and data.error.message) or data.error
        result.error = T("Search API error") .. ": " .. tostring(api_message)
        -- The server's own words, untranslated, for callers that react to a particular refusal.
        result.api_error = tostring(api_message)
        if result.api_error == "Access denied" then result.error = _searchRefusedText() end
        logger.warn(string.format("Zlibrary:Api.search - END (API error in response) - Error: %s", result.error))
        return result
    end

    local books_from_api = {}
    if data.books and type(data.books) == "table" then
        books_from_api = data.books
    elseif data.exactMatch and data.exactMatch.books and type(data.exactMatch.books) == "table" then
        books_from_api = data.exactMatch.books
    end

    local transformed_books = _transformApiBookData(books_from_api)
    result.results = transformed_books

    if data.pagination and data.pagination.total_items then
        result.total_count = tonumber(data.pagination.total_items)
    elseif data.exactBooksCount then -- Fallback for exact match count
        result.total_count = tonumber(data.exactBooksCount)
    elseif #transformed_books > 0 and not result.total_count then
        logger.warn("Zlibrary:Api.search - Total count not found in API response pagination or exactBooksCount.")
    end

    logger.dbg(string.format("Zlibrary:Api.search - END (Success) - Found %d results, Total reported: %s", #result.results, tostring(result.total_count)))
    return result
end

function Api.getRecommendedBooks(user_id, user_key)
    local url = Config.getRecommendedBooksUrl()
    if not url then
        logger.warn("Api.getRecommendedBooks - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)
    
    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getRecommendedTimeout(),
        retry_on_stall = true,
        onRedirect = Config.getRecommendedBooksUrl,
    }
    
    if http_result.error then
        logger.warn("Api.getRecommendedBooks - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getRecommendedBooks - No response body")
        return { error = T("Failed to fetch recommended books (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getRecommendedBooks - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse recommended books response.") }
    end

    if data.success ~= 1 or not data.books then
        logger.warn("Api.getRecommendedBooks - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for recommended books.") }
    end
    
    local transformed_books = _transformApiBookData(data.books)
    return { books = transformed_books }
end

-- `languages` and `extensions` are the reader's search-language and search-format selections.
-- The most-popular endpoint ignores both -- the list is the same mostly-English one whatever is
-- asked for, switch-language included -- so narrowing that list here leaves nothing for most
-- languages. The search endpoint does filter by language and format on the server, and with an
-- empty query and the "popular" order it answers with the most popular books matching them,
-- which is what this tab should show. `filtered` tells the caller that an empty result means
-- "nothing matches those languages and formats".
-- Z-library's own most-popular list: one fixed page, no language or format filter.
local function _fetchUnfilteredMostPopular(url, user_id, user_key)
    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        retry_on_stall = true,
        onRedirect = Config.getMostPopularBooksUrl,
    }

    if http_result.error then
        logger.warn("Api.getMostPopularBooks - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getMostPopularBooks - No response body")
        return { error = T("Failed to fetch most popular books (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getMostPopularBooks - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse most popular books response.") }
    end

    if data.success ~= 1 or not data.books then
        logger.warn("Api.getMostPopularBooks - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for most popular books.") }
    end

    local transformed_books = _transformApiBookData(data.books)
    return { books = transformed_books }
end

-- That list standing in for a filtered one that Z-library's search could not give. filters_ignored
-- keeps the tab from caching it under the reader's filters.
local function _unfilteredStandIn(url, user_id, user_key, reason)
    logger.warn(string.format("Api.getMostPopularBooks - filtered search %s, showing the unfiltered list", reason))
    local fallback = _fetchUnfilteredMostPopular(url, user_id, user_key)
    if fallback.books then fallback.filters_ignored = true end
    return fallback
end

-- On 2026-12-18 Z-library answered every search, whatever was asked, with success and no books. One
-- such answer looks just like filters that nothing matches, so ask for something that always has
-- books: the popular ones in English. No books there either means it is the search that is broken.
local function _searchFindsNothingAtAll(user_id, user_key)
    local res = Api.search("", user_id, user_key, { "english" }, nil, { "popular" }, 1)
    return res.error ~= nil or #(res.results or {}) == 0
end

function Api.getMostPopularBooks(user_id, user_key, languages, extensions, page)
    local url = Config.getMostPopularBooksUrl()
    if not url then
        logger.warn("Api.getMostPopularBooks - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local has_languages = type(languages) == "table" and #languages > 0
    local has_extensions = type(extensions) == "table" and #extensions > 0
    if has_languages or has_extensions then
        local page_num = page or 1
        local res = Api.search("", user_id, user_key, has_languages and languages or nil,
            has_extensions and extensions or nil, { "popular" }, page_num)
        if res.error then
            -- The server answers a search "Access denied" when it refuses searches (everyone,
            -- 2026-11-23 to 11-26) or the session is missing or unusable (since 2026-11-26),
            -- while its own most-popular list still works. The unfiltered list beats an error,
            -- so show it and say the filters were left out. Only for the first page: that list has no
            -- others, and a later page failing means the earlier ones are already on screen.
            -- search_refused lets the browse list sign in again once and ask for the filtered
            -- list again, as a search does; this list is what stays when that does not help.
            -- A 429 (Z-library limiting searches, since 2026-12-17) falls back the same way, but is
            -- not marked search_refused: a session changes nothing there, so no sign-in.
            local refused = res.api_error == "Access denied"
            local limited = not refused and res.status_code == 429
            if (refused or limited) and page_num == 1 then
                local fallback = _unfilteredStandIn(url, user_id, user_key,
                    refused and "refused" or "limited (429)")
                if fallback.books then fallback.search_refused = refused or nil end
                return fallback
            end
            return { error = res.error }
        end
        local books = res.results or {}
        if #books == 0 and page_num == 1 and _searchFindsNothingAtAll(user_id, user_key) then
            return _unfilteredStandIn(url, user_id, user_key, "finds nothing at all")
        end
        -- The search pages, 30 books at a time, up to the 500 the server reports as its total;
        -- fetching only the first page left the tab at 30. Without a total, a full page is the
        -- best sign there is another.
        local has_more
        if res.total_count then
            has_more = page_num * Config.SEARCH_RESULTS_LIMIT < res.total_count
        else
            has_more = #books >= Config.SEARCH_RESULTS_LIMIT
        end
        return { books = books, filtered = true, has_more_results = has_more }
    end

    return _fetchUnfilteredMostPopular(url, user_id, user_key)
end

function Api.getBookDetails(user_id, user_key, book_id, book_hash)
    local url = Config.getBookDetailsUrl(book_id, book_hash)
    if not url then
        logger.warn("Api.getBookDetails - URL could not be constructed. Base URL configured? Book ID/Hash provided?")
        return { error = T("Z-library server URL not configured or book identifiers missing.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getBookDetailsTimeout(),
        retry_on_stall = true,
        onRedirect = function()
            return Config.getBookDetailsUrl(book_id, book_hash)
        end,
    }

    if http_result.error then
        logger.warn("Api.getBookDetails - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getBookDetails - No response body")
        return { error = T("Failed to fetch book details (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getBookDetails - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse book details response.") }
    end

    if data.success ~= 1 or not data.book then
        logger.warn("Api.getBookDetails - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for book details.") }
    end

    local transformed_book = _transformApiBookData(data.book)
    if not transformed_book then
        logger.warn("Api.getBookDetails - Failed to transform book data: ", data.book.id)
        return { error = T("Failed to process book details.") }
    end

    return { book = transformed_book }
end

function Api.getSimilarBooks(user_id, user_key, book_id, book_hash)
    local url = Config.getSimilarBooksUrl(book_id, book_hash)
    if not url then
        logger.warn("Api.getSimilarBooks - Base URL not configured")
        return { error = T("Z-library server URL not configured.") }
    end

    local headers = _authedHeaders(user_id, user_key)

    local http_result = Api.makeHttpRequest{
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getPopularTimeout(),
        onRedirect = function()
            return Config.getSimilarBooksUrl(book_id, book_hash)
        end,
    }

    if http_result.error then
        logger.warn("Api.getSimilarBooks - HTTP request error: ", http_result.error)
        return { error = http_result.error }
    end

    if not http_result.body then
        logger.warn("Api.getSimilarBooks - No response body")
        return { error = T("Failed to fetch similar books (no response body).") }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getSimilarBooks - Failed to decode JSON: ", http_result.body)
        return { error = T("Failed to parse similar books response.") }
    end

    if data.success ~= 1 or not data.books then
        logger.warn("Api.getSimilarBooks - API error: ", http_result.body)
        return { error = data.message or T("API returned an error for similar books.") }
    end

    local transformed_books = _transformApiBookData(data.books)
    return { books = transformed_books }
end

function Api.getBookComments(user_id, user_key, book_id)
    if not book_id then
        logger.warn("Api.getBookComments - Missing book_id parameter")
        return {
            error = T("Book ID is required.")
        }
    end

    local url = Config.getBookCommentsUrl(book_id)
    if not url then
        logger.warn("Api.getBookComments - URL could not be constructed. Base URL configured? Book ID provided?")
        return {
            error = T("Z-library server URL not configured or book identifiers missing.")
        }
    end

    local headers = {
        ["User-Agent"] = Config.getUserAgent()
    }

    local http_result = Api.makeHttpRequest {
        url = url,
        method = "GET",
        headers = headers,
        timeout = Config.getBookCommentsTimeout(),
        retry_on_stall = true,
        onRedirect = function()
            return Config.getBookCommentsUrl(book_id)
        end
    }

    if http_result.error then
        logger.warn("Api.getBookComments - HTTP request error: ", http_result.error)
        return {
            error = http_result.error
        }
    end

    if not http_result.body then
        logger.warn("Api.getBookComments - No response body")
        return {
            error = T("Failed to fetch book comments (no response body).")
        }
    end

    local success, data = pcall(json.decode, http_result.body, json.decode.simple)
    if not success or not data then
        logger.warn("Api.getBookComments - Failed to decode JSON: ", http_result.body)
        return {
            error = T("Failed to parse book comments response.")
        }
    end

    if data.success ~= 1 then
        logger.warn("Api.getBookComments - API error: ", http_result.body)
        return {
            error = data.message or T("API returned an error for book comments.")
        }
    end
    
    return {
        comments = data.comments
    }
end

return Api
