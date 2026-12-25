-- Adding a book to one of the reader's booklists, or to a new one, from the book details.
--
-- Part of the plugin class: main.lua copies the methods returned here onto it.

local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local Utf8Proc = require("ffi/utf8proc")
local util = require("util")
local T = require("zlibrary.gettext")
local Config = require("zlibrary.config")
local Api = require("zlibrary.api")
local Ui = require("zlibrary.ui")
local BooklistCacheKeys = require("zlibrary.booklist_cache_keys")
local logger = require("zlibrary.log")

local Zlibrary = {}

local function _findByName(booklists, name)
    local wanted = Utf8Proc.lowercase(util.fixUtf8(name, "?"))
    for _, booklist in ipairs(booklists) do
        if Utf8Proc.lowercase(util.fixUtf8(booklist.name, "?")) == wanted then return booklist end
    end
end

local function _findById(booklists, id)
    for _, booklist in ipairs(booklists) do
        if booklist.id == id then return booklist end
    end
end

-- With book_id, each list in the answer also says whether it holds that book.
function Zlibrary:_requestBooklists(options, book_id)
    options.api_method = Api.getBooklists
    options.loading_text_key = T("Getting your booklists...")
    options.error_prefix_key = T("Failed to fetch booklists")
    options.operation_name = T("Booklists")
    options.requires_auth = true
    options.hasValidApiResult = function(api_result)
        local ok = type(api_result) == "table" and type(api_result.booklists) == "table"
        return ok, not ok and T("API returned an error, please try again")
    end
    self:_requestDispatcher(options, book_id)
end

function Zlibrary:showAddToBooklist(book)
    if not (type(book) == "table" and book.id) then
        logger.warn("Zlibrary.showAddToBooklist - parameter error")
        return
    end

    local booklists, update_chooser
    local is_open = false
    local changed_cache_keys = {}

    local function load_booklists(on_loaded, on_failure)
        self:_requestBooklists({
            log_context = "showAddToBooklist",
            resolve_result = function(_, api_result) on_loaded(api_result.booklists) end,
            on_failure = on_failure,
            on_cancel = on_failure,
            cancellable = true,
        }, book.id)
    end

    -- My Books and an open booklist may be on screen below, still showing the old rows.
    local function announce_changes()
        if not next(changed_cache_keys) then return end
        local cache_keys = changed_cache_keys
        changed_cache_keys = {}
        UIManager:nextTick(function()
            UIManager:broadcastEvent(Event:new("ZlibraryBooklistsChanged", cache_keys))
        end)
    end

    local function mark_changed(cache_key)
        Config.getMultiSearchCache():remove(cache_key)
        changed_cache_keys[cache_key] = true
    end

    -- Whether a write arrived is read back from the server: an answer that never came says nothing.
    local function finish_write(find_done, booklist_id, failure)
        mark_changed(BooklistCacheKeys.LISTS)
        if booklist_id then mark_changed(BooklistCacheKeys.books(booklist_id)) end
        if not is_open then announce_changes() end

        load_booklists(function(lists)
            booklists = lists
            if is_open then update_chooser(lists) end
            if failure and not find_done(lists) then Ui.showErrorMessage(failure) end
        end, function()
            Ui.showErrorMessage(failure
                and T("Could not confirm the change. Check your booklists before trying again.")
                or T("Failed to fetch booklists"))
        end)
    end

    local function add_to(booklist)
        if booklist.has_book then
            Ui.showInfoMessage(string.format(T("This book is already in \"%s\"."), booklist.name))
            return
        end
        local function find_done(lists)
            local found = _findById(lists, booklist.id)
            return found and found.has_book
        end
        self:_requestDispatcher({
            api_method = Api.addToBooklist,
            loading_text_key = T("Adding book to booklist…"),
            log_context = "addToBooklist",
            resolve_result = function() finish_write(find_done, booklist.id) end,
            on_failure = function(err_msg)
                finish_write(find_done, booklist.id,
                    Ui.colonConcat(T("Failed to add book to booklist"), tostring(err_msg)))
            end,
            requires_auth = true,
        }, booklist.id, book.id)
    end

    local function create(name)
        local function find_done(lists) return _findByName(lists, name) end
        self:_requestDispatcher({
            api_method = Api.createBooklist,
            loading_text_key = T("Creating booklist…"),
            log_context = "createBooklist",
            resolve_result = function() finish_write(find_done) end,
            on_failure = function(err_msg)
                finish_write(find_done, nil,
                    Ui.colonConcat(T("Failed to create booklist"), tostring(err_msg)))
            end,
            requires_auth = true,
        }, name, book.id)
    end

    local function ask_for_name()
        Ui.showNameDialog(T("New booklist"), "", function(text)
            local name = util.trim(text)
            if name == "" then
                Ui.showInfoMessage(T("Please enter a name."))
                return false
            end
            if _findByName(booklists, name) then
                Ui.showInfoMessage(T("A booklist with that name already exists."))
                return false
            end
            create(name)
            return true
        end, T("New booklists are public. You can make them private on the website."))
    end

    load_booklists(function(lists)
        booklists = lists
        is_open = true
        update_chooser = Ui.showBooklistChooser(lists, add_to, ask_for_name, function()
            is_open = false
            announce_changes()
        end)
    end)
end

return Zlibrary
