-- Where the reader's booklists are kept in the multi-search cache.

local BooklistCacheKeys = {
    LISTS = "booklists",
    BOOKS_PREFIX = "booklist_",
}

function BooklistCacheKeys.books(booklist_id)
    return BooklistCacheKeys.BOOKS_PREFIX .. booklist_id
end

return BooklistCacheKeys
