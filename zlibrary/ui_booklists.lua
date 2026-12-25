-- The list of booklists a book can be added to. Part of the Ui facade (ui.lua); see ui_core.lua.

local T = require("zlibrary.gettext")
local Menu = require("zlibrary.menu")
local Ui = require("zlibrary.ui_core")
local Shared = require("zlibrary.ui_shared")
local _showAndTrackDialog = Shared._showAndTrackDialog
local _closeAndUntrackDialog = Shared._closeAndUntrackDialog

-- Stays open after a pick, so a book can go into several lists. Returns a function that shows new
-- booklists in place, on the page the reader is on.
function Ui.showBooklistChooser(booklists, on_pick, on_new, on_close)
    local function build_items(lists)
        local items = { { text = T("New booklist…"), separator = true, callback = on_new } }
        for _, booklist in ipairs(lists) do
            local count = booklist.count and tostring(booklist.count) or ""
            items[#items + 1] = {
                text = booklist.name,
                mandatory = booklist.has_book and ("✓ " .. count) or count,
                callback = function() on_pick(booklist) end,
            }
        end
        return items
    end

    local menu
    menu = Menu:new{
        title = T("Add To Booklist"),
        item_table = build_items(booklists),
        is_popout = false,
        title_bar_fm_style = true,
        onClose = function()
            _closeAndUntrackDialog(menu)
            on_close()
        end,
    }
    _showAndTrackDialog(menu)

    return function(lists) menu:switchItemTable(nil, build_items(lists), -1) end
end

return Ui
