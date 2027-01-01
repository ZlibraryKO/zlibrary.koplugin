local Device = require("device")
local Blitbuffer = require("ffi/blitbuffer")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Menu = require("zlibrary.menu")
local BookRow = require("zlibrary.book_row")
local IconButton = require("ui/widget/iconbutton")
local ButtonDialog = require("ui/widget/buttondialog")
local TitleBar = require("ui/widget/titlebar")
local ToggleSwitch = require("ui/widget/toggleswitch")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalGroup = require("ui/widget/verticalgroup")
local FrameContainer = require("ui/widget/container/framecontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local Screen = Device.screen
local T = require("zlibrary.gettext")
local Config = require("zlibrary.config")
local PreLoader = require("zlibrary.preloader").Preloader
local logger = require("zlibrary.log")

local SearchDialog = InputContainer:extend{
    title = T("Z-library search"),
    width = nil,
    height = nil,
    toggle_items = nil,
    def_position = nil,
    def_search_input = nil,
    on_search_callback = nil,
    on_select_book_callback = nil,
    on_similar_books_callback = nil,
    on_fetch_and_show = nil,
    current_page_loaded = nil,
    has_more_api_results = nil,
    show_cover = nil,
    list_per_page = nil,
    books = nil,
    _position = nil,
    _cache = nil,
    _fetch_generation = nil,
    _fetching_page = nil,
    _applying_page = nil,
}

function SearchDialog:init()
    self.width = Screen:getWidth()
    self.height = Screen:getHeight()
    self._position = self.def_position or 1
    self.books = self.books or {}
    self.build_focus_layout = not Device:isTouchDevice() and Device:hasDPad() and Device:useDPadAsActionKeys()

    if type(self.on_select_book_callback) ~= "function" then
        logger.warn("MultiSearchDialog on_select_book_callback is undefined")
        self.on_select_book_callback = function(book)
        end
    end

    if type(self.on_search_callback) ~= 'function' then
        logger.warn("MultiSearchDialog on_search_callback is undefined")
        self.on_search_callback = function(def_input)
        end
    end

    local toggle_text_list, toggle_values = {}, {}
    if not (type(self.toggle_items) == "table" and #self.toggle_items > 0) then
        error("MultiSearchDialog ToggleSwitch not configured")
    end
    for i, v in ipairs(self.toggle_items) do
        if type(v) == 'table' and v["text"] then
            table.insert(toggle_text_list, v["text"])
            table.insert(toggle_values, i)
        end
    end

    local toggle_items_count = #self.toggle_items
    self._position = math.max(1, math.min(self._position, toggle_items_count))

    local frame_padding = Size.padding.default
    local frame_bordersize = Size.border.thin
    local frame_inner_width = self.width - 2 * frame_padding - 2 * frame_bordersize
    local frame_inner_height = self.height - 2 * frame_padding - 2 * frame_bordersize

    local titlebar = TitleBar:new{
        title = self.title,
        with_bottom_line = true,
        left_icon = "appbar.search",
        left_icon_size_ratio = 0.9,
        right_icon_size_ratio = 0.9,
        left_icon_tap_callback = function()
            self.on_search_callback(self.def_search_input)
        end,
        close_callback = function()
            UIManager:close(self)
        end
    }

    local icon_size = Size.item.height_default + 2 * Size.padding.default + 2 * Size.border.thin
    local force_refresh_button = IconButton:new{
        icon = "cre.render.reload",
        height = icon_size,
        width = icon_size,
        padding_right = Size.padding.button,
        callback = function()
            self:forceFetchAndReloadMenu()
        end
    }

    local has_multiple_items = toggle_items_count ~= 1
    local filter_width = frame_inner_width - force_refresh_button.width - force_refresh_button.padding_right
    self.toggle_switch = ToggleSwitch:new{
        width = filter_width,
        font_size = 20,
        alternate = false,
        enabled = has_multiple_items,
        toggle = toggle_text_list,
        values = toggle_values,
        config = {
            onConfigChoose = function(_, _values, name, event, args, _position)
                local position = type(_position) == "number" and _position or tonumber(name)
                UIManager:nextTick(function()
                    self:ToggleSwitchCallBack(position)
                end)
            end
        }
    }
    self.toggle_switch:setPosition(self._position)

    -- A lone tab only repeats the title, so a blank span holds the refresh button at the right edge.
    local filter_group = HorizontalGroup:new{
        dimen = Geom:new{
            w = frame_inner_width
        },
        align = "center",
        has_multiple_items and self.toggle_switch or HorizontalSpan:new{ width = filter_width },
        force_refresh_button
    }

    self.compound_title_bar = VerticalGroup:new{
        align = "left",
        titlebar,
        filter_group,
        _titlebar = titlebar,
        _toggle = has_multiple_items and self.toggle_switch or nil,
        _refresh = force_refresh_button,
    }

    function self.compound_title_bar:getHeight() return self:getSize().h end
    function self.compound_title_bar:setTitle(...) end
    function self.compound_title_bar:setSubTitle(...) end
    function self.compound_title_bar:setLeftIcon(...) end

    local dialog = self 
    function self.compound_title_bar:generateVerticalLayout()
        local layout = {}
        if self._titlebar and self._titlebar.generateVerticalLayout then
            local tb_layout = self._titlebar:generateVerticalLayout()
            if tb_layout then
                for _, row in ipairs(tb_layout) do
                    table.insert(layout, row)
                end
            end
        end
        if dialog.build_focus_layout then
            table.insert(layout, self._toggle and { self._toggle, self._refresh } or { self._refresh })
        end
        return layout
    end

    self.menu_container = self:createMenuContainer(self.books, frame_inner_height)

    local frame = FrameContainer:new{
        width = self.width,
        height = self.height,
        background = Blitbuffer.COLOR_WHITE,
        bordersize = frame_bordersize,
        bordercolor = Blitbuffer.COLOR_BLACK,
        padding = frame_padding,
        self.menu_container
    }
    self[1] = frame

    self.menu_container.onMenuSelect = function(_, item)
        self:onMenuSelect(item)
    end
    self.menu_container.onMenuHold= function(_, item)
        self:onMenuHold(item)
    end
    self.menu_container.onGotoPage = function(menu_instance, page)
        self:onMenuGotoPage(menu_instance, page)
    end
    
    self:_releaseListKeys()
    self:_keepListKeysReleased()
    if self.build_focus_layout then
        self.toggle_switch:disableFocusManagement(self[1])
    end

    -- The shared instance, not a private one: clearPersonalCaches removes this account's keys
    -- through the same object, and a private copy would flush them back in afterwards.
    self._cache = Config.getMultiSearchCache()
end

-- The list is a Menu embedded in this window, and a Menu binds Back to closing itself. Events
-- reach children before their parent, so the list would take Back first and close (and free)
-- just itself, leaving this window on screen around freed rows: the next repaint crashed with
-- "attempt to index field '_bb' (a nil value)". That is any device with touch and a Back key,
-- Android's back button among them. Back belongs to this window (onKeyPress closes it whole).
function SearchDialog:_releaseListKeys()
    local key_events = self.menu_container.key_events
    if not key_events then return end -- nothing bound, nothing to release
    key_events.Close = nil
    if self.build_focus_layout then
        key_events.FocusRight = nil
        key_events.Right = nil
        -- Left steps back through the tabs (onKeyPress). The list would take it first, to move
        -- focus sideways in a one-column list, where it does nothing.
        key_events.FocusLeft = nil
    end
end

-- KOReader after 2026.07 rebinds a Menu's keys when a keyboard is plugged in (registerKeyEvents),
-- which would put Close back. Release them again each time. Older versions have no such method.
function SearchDialog:_keepListKeysReleased()
    local menu = self.menu_container
    if type(menu.registerKeyEvents) ~= "function" or rawget(menu, "registerKeyEvents") then return end
    local register = menu.registerKeyEvents
    menu.registerKeyEvents = function(m, ...)
        local result = register(m, ...)
        self:_releaseListKeys()
        return result
    end
end

function SearchDialog:onCloseWidget()
    -- Drop whatever the Preloader is still fetching for this screen, the same as the results
    -- Menu does: a warmer that returns after close would otherwise insert into the caches
    -- nobody is looking at anymore -- including the account that Clear credentials just removed.
    if PreLoader and PreLoader.channel then PreLoader.channel:clearTasks() end
end

function SearchDialog:onKeyPress(key)
    if type(key) ~= "table" then return false end
    local step = (key["Tab"] or (self.build_focus_layout and key["Right"])) and 1
        or (self.build_focus_layout and key["Left"]) and -1
    -- With one tab, a switch would only re-run it and drop the pages loaded so far.
    if step and #self.toggle_items > 1 then
        local position = (self._position - 1 + step) % #self.toggle_items + 1
        self.toggle_switch:togglePosition(position, true)
        UIManager:nextTick(function()
            self:ToggleSwitchCallBack(position)
        end)
        return true
    elseif key["Menu"] then
        self.on_search_callback(self.def_search_input)
        return true
    elseif key["Home"] then
        self:forceFetchAndReloadMenu()
        return true
    elseif key["Back"] then
        UIManager:close(self)
        return true
    end
    return InputContainer.onKeyPress(self, key)
end

-- A tab switch or a forced refresh starts a new fetch generation: a fetch that is still in
-- flight belongs to the list that was on screen before, and its response must not be applied
-- on top of this one. The pagination state goes with it -- a stale has_more_api_results
-- would let a page turn fire a fetch for a list that is not there yet.
function SearchDialog:_bumpFetchGeneration()
    self._fetch_generation = (self._fetch_generation or 0) + 1
    self._fetching_page = nil
    self._applying_page = nil
    self.current_page_loaded = nil
    self.has_more_api_results = nil
end

function SearchDialog:ToggleSwitchCallBack(_position)
    if not (type(_position) == 'number' and _position > 0) then
        logger.warn("MultiSearchDialog.ToggleSwitchCallBack invalid parameter")
        return
    end

    self:_bumpFetchGeneration()
    self._position = _position
    self:clearMenuItems()
  
    local cache_key, cache_expiry = self:getActiveItemCacheKey()
    if cache_key then
        local cache_books = self._cache:get(cache_key, cache_expiry)
        if cache_books then
            -- Without this a list opened from the cache could never load past what it holds.
            local pagination = cache_books._pagination
            if type(pagination) == "table" then
                self.current_page_loaded = pagination.page
                self.has_more_api_results = pagination.has_more
            end
            self:_reloadFromBookData(cache_books, true)
            return true
        end
    end

    self:_fetchAndProcessData()
end

-- A tab's `rows` describes rows that are not books: rows.to_menu_item(entry, index) builds each one,
-- and rows.show_cover = false turns covers off while the tab is active.
function SearchDialog:_activeRows()
    local item = self:getActiveItem()
    return item and item.rows
end

function SearchDialog:_activeShowCover()
    local rows = self:_activeRows()
    return self.show_cover and not (rows and rows.show_cover == false)
end

function SearchDialog:_getMenuItems(books)
    local menu_items = {}
    if type(books) ~= "table" then return menu_items end

    local rows = self:_activeRows()
    if rows then
        for i, entry in ipairs(books) do menu_items[i] = rows.to_menu_item(entry, i) end
        return menu_items
    end

    local current_toggle = self:getActiveItem()
    local mandatory_func = current_toggle and current_toggle.mandatory_func
    
    local title, author, book_row, mandatory_text
    local is_show_cover = self.show_cover
    for i, book in ipairs(books) do
        title = book.title or T("Untitled")
        author = book.author or T("Unknown Author")
        -- These lists are for browsing books, not comparing files: the title and author are what
        -- matter, and the author gets the whole line. The details are one tap away.
        book_row = BookRow.new(title, author, {})
        mandatory_text = mandatory_func and mandatory_func(book)

        table.insert(menu_items, {
            book_index = i,
            text = BookRow.text(book_row),
            book_row = book_row,
            mandatory = mandatory_text,
            book_id = book.id,
            hash = book.hash,
            cover = is_show_cover and book.cover or nil,
        })
    end
    return menu_items
end

function SearchDialog:_fetchAndProcessData(page, is_refresh)
    local current_toggle = self:getActiveItem()
    local item_callback = current_toggle and current_toggle.callback
    if type(item_callback) == "function" then
        -- Tag the fetch with the generation it belongs to; the response handlers check the
        -- tag (or, for callbacks that do not hand it back, the page still in flight) and
        -- drop whatever comes back for a list the user has since moved away from.
        local fetch_generation = self._fetch_generation
        self._fetching_page = page or 1
        UIManager:nextTick(function()
            item_callback(self, page, is_refresh, fetch_generation)
        end)
    end
end

-- The response handlers in main.lua call this when a fetch resolves. That can happen after
-- a tab switch or a forced refresh made the answer stale, so a response the list is no
-- longer waiting for is dropped here; internal callers (a cache hit, the initial list) go
-- through _reloadFromBookData instead.
function SearchDialog:reloadFromBookData(books, skip_cache, select_number, no_recalculate_dimen, fetch_generation)
    if self:_isStaleResponse(nil, fetch_generation) then
        logger.dbg("MultiSearchDialog.reloadFromBookData dropping a stale response")
        return
    end
    self._fetching_page = nil
    self._applying_page = nil
    self:_reloadFromBookData(books, skip_cache, select_number, no_recalculate_dimen)
end

function SearchDialog:_reloadFromBookData(books, skip_cache, select_number, no_recalculate_dimen)
    local old_height = self.menu_container.height
    self.menu_container = self:createMenuContainer(books, old_height)

    -- Every caller here puts up a different list (a tab, a refresh, a fetched page), so it starts
    -- on its first book. A nil would now keep the focused row of the list it replaced.
    self.menu_container:updateItems(select_number or 1, no_recalculate_dimen)

    if not skip_cache then
        local cache_key = self:getActiveItemCacheKey()
        if cache_key and type(self.books) == "table" then
            self.books._pagination = self.current_page_loaded
                and { page = self.current_page_loaded, has_more = self.has_more_api_results } or nil
            self._cache:insert(cache_key, self.books)
        end
    end
end

function SearchDialog:fetchAndShow()
    UIManager:show(self)
    if not (self.books and #self.books > 0) then
        self:ToggleSwitchCallBack(self._position)
    else
        self:_reloadFromBookData(self.books)
    end

    if type(self.on_fetch_and_show) == "function" then 
        self.on_fetch_and_show(self)
    end
    
    if not self.def_position then
        self.on_search_callback(self.def_search_input)
    end
end

function SearchDialog:createMenuContainer(books, height)
    self.books = books or self.books
    local menu_items = self:_getMenuItems(self.books)
    if not self.menu_container then
        self.menu_container = Menu:new{
            width = self.width - Screen:scaleBySize(6),
            height = height,
            item_table = menu_items,
            is_popout = false,
            no_title = false,
            custom_title_bar = self.compound_title_bar,
            show_captions = true,
            is_borderless = true,
            multilines_forced = true,
            multilines_show_more_text = false,
            show_parent = self,
            show_cover = self:_activeShowCover(),
            list_per_page = self.list_per_page,
        }
    else
        local show_cover = self:_activeShowCover()
        -- All tabs share this Menu; clearing these makes its next layout recompute them for the new mode.
        if self.menu_container.show_cover ~= show_cover then
            self.menu_container.show_cover = show_cover
            self.menu_container.state_w = nil
            self.menu_container.list_per_page = self.list_per_page
        end
        self.menu_container.item_table = menu_items
    end
    return self.menu_container
end

function SearchDialog:clearMenuItems()
    self.books = {}
    if self.menu_container then
        self.menu_container.item_table = {}
        Menu.updateItems(self.menu_container)
    end
end

function SearchDialog:forceFetchAndReloadMenu()
   local cache_key = self:getActiveItemCacheKey()
   if cache_key then
        self._cache:remove(cache_key)
   end
   self:_bumpFetchGeneration()
   self:clearMenuItems()
   self:_fetchAndProcessData(nil, true)
end

-- Sent after a book went into a booklist, with the cache keys of the lists it changed. Returns
-- nothing, so the event still reaches every other screen on the window stack.
function SearchDialog:onZlibraryBooklistsChanged(cache_keys)
    local cache_key = self:getActiveItemCacheKey()
    if cache_key and cache_keys[cache_key] then self:forceFetchAndReloadMenu() end
end

function SearchDialog:onMenuSelect(item)
    if item and item.callback then
        item.callback()
        return true
    end
    if not (item and item.book_index) then
        return true
    end
    local book = self.books[item.book_index]
    self.on_select_book_callback(book)
    return true
end

function SearchDialog:onMenuHold(item)
    if not (item and item.book_index) then
        return
    end
    local book = self.books[item.book_index]
    if type(book) ~= "table" or (not book.author and not book.title) then
        return
    end

    local dialog
    local buttons = {}
    if book.title then
        local button_text = string.format("%s: %s", T("Title"), book.title)
        table.insert(buttons, {{
            text = button_text,
            callback = function()
                UIManager:close(dialog)
                self.on_search_callback(tostring(book.title))
            end
        }})
    end
    if book.author then
        local button_text = string.format("%s: %s", T("Author"), book.author)
        table.insert(buttons, {{
            text = button_text,
            callback = function()
                UIManager:close(dialog)
                self.on_search_callback(tostring(book.author))
            end
        }})
    end
    if book.id and book.hash and type(self.on_similar_books_callback) == 'function' then
        table.insert(buttons, {{
            text = T("More Similar Books"),
            callback = function()
                UIManager:close(dialog)
                self.on_similar_books_callback(book)
            end
        }})
    end

    -- Downloading straight from the list, the same as holding a row in the search results. The
    -- id and hash are what downloadBook needs to resolve a link, and it confirms on its own, so
    -- nothing is asked here.
    if book.id and book.hash and type(self.on_download_book_callback) == 'function' then
        table.insert(buttons, {{
            text = T("Download book"),
            callback = function()
                UIManager:close(dialog)
                self.on_download_book_callback(book)
            end
        }})
    end

    -- A tab may offer an action that only makes sense on its own list, e.g. removing a book from the
    -- downloaded history. Read it off the active tab rather than test the position, so the tabs stay
    -- free to move.
    local active_item = self:getActiveItem()
    local book_action = type(active_item) == "table" and active_item.book_action or nil
    if book.id and type(book_action) == "table" and type(book_action.callback) == "function" then
        table.insert(buttons, {{
            text = book_action.text,
            callback = function()
                UIManager:close(dialog)
                book_action.callback(self, book)
            end
        }})
    end
    dialog = ButtonDialog:new{
        buttons = buttons,
        title = string.format("\u{f002} %s", T("Search")),
        title_align = "center"
    }
    UIManager:show(dialog)
end

-- Can be appended multiple times, then call _reloadFromBookData(nil, nil, 1)
function SearchDialog:extendBatchData(books)
    if not self.current_page_loaded or self.current_page_loaded == 1 then
        self.books = {}
    end
    if type(books) ~= "table" then return self.books end
    for _, book in ipairs(books) do
        table.insert(self.books, book)
    end
    return self.books
end

function SearchDialog:appendBatchDataAndReload(books, fetch_generation)
    -- setPaginationState runs first and vouches for the response by leaving its page in
    -- _applying_page; without that the rows belong to a fetch the list already moved on
    -- from, and appending them would mix tabs or duplicate rows.
    if fetch_generation ~= nil then
        if self:_isStaleResponse(nil, fetch_generation) then
            logger.dbg("MultiSearchDialog.appendBatchDataAndReload dropping a stale response")
            return
        end
    elseif not (self._applying_page and self._applying_page >= 2) then
        logger.dbg("MultiSearchDialog.appendBatchDataAndReload dropping a stale response")
        return
    end
    self._applying_page = nil
    self:extendBatchData(books)
    self:_reloadFromBookData(nil, nil, 1)
end

-- A response is stale when the list it would be applied to has moved on from the fetch that
-- produced it. Callbacks that hand back the generation they were issued with are checked
-- against the current one; the rest are checked against the fetch still in flight.
function SearchDialog:_isStaleResponse(current_page, fetch_generation)
    if fetch_generation ~= nil then
        return fetch_generation ~= self._fetch_generation
    end
    if not (self._fetching_page or self._applying_page) then return true end
    return current_page ~= nil and self._fetching_page ~= nil and current_page ~= self._fetching_page
end

function SearchDialog:setPaginationState(has_more_results, current_page, fetch_generation)
    -- A slow response can land after a tab switch or a refresh started another fetch; its
    -- pagination state describes pages the list on screen does not have.
    if self:_isStaleResponse(current_page, fetch_generation) then
        logger.dbg(string.format("MultiSearchDialog.setPaginationState dropping a stale response for page %s", tostring(current_page)))
        return
    end
    self._fetching_page = nil
    self._applying_page = current_page
    self.has_more_api_results = has_more_results
    self.current_page_loaded = current_page
end

function SearchDialog:onMenuGotoPage(menu_instance, new_page)
    Menu.onGotoPage(menu_instance, new_page)

    local is_last_page = new_page == menu_instance.page_num
    if not (is_last_page and self.has_more_api_results and self:_isEnablePagination()) then
        return true
    end
    -- The previous page turn's fetch is still on its way; firing again would fetch the same
    -- page twice and append its rows twice. The flag clears in setPaginationState, so after
    -- an unanswered fetch (e.g. an error the user did not retry) paginating again takes a
    -- refresh or a tab switch.
    if self._fetching_page then
        return true
    end

    logger.dbg(string.format("MultiSearchDialo.GotoPage gexecuting paginated fetch, current page %s", new_page))
    self:_fetchAndProcessData((self.current_page_loaded or 1) + 1)
    return true
end

function SearchDialog:getActiveItem()
    return self.toggle_items[self._position]
end

function SearchDialog:_isEnablePagination()
    local current_toggle = self:getActiveItem()
    if current_toggle then
        return current_toggle["enable_pagination"] == true
    end
end

function SearchDialog:getActiveItemCacheKey()
    local current_toggle = self:getActiveItem()
    if current_toggle then
        -- A function key is resolved on every lookup, for a list whose cache entry depends on a
        -- setting that can change while the dialog is open (most popular, by search language).
        local cache_key = current_toggle["cache_key"]
        if type(cache_key) == "function" then cache_key = cache_key() end
        return cache_key, current_toggle["cache_expiry"]
    end
end


return SearchDialog