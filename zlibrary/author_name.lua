-- An author's name without the copy of itself that Z-library often adds in brackets: "Harry Mulisch
-- [Mulisch, Harry]". It ends up in lists and file names otherwise.

local AuthorName = {}

local function _words(text)
    local set = {}
    for word in text:lower():gmatch("[%w\x80-\xFF]+") do set[word] = true end
    return set
end

-- Only a bracketed part that says nothing new goes: "Multatuli [Eduard Douwes Dekker]" stays, and so
-- does "J. Tolkien [Tolkien, John]". Anything but a string is returned as it is.
function AuthorName.clean(author)
    if type(author) ~= "string" then return author end
    local outside = _words((author:gsub("%b[]", " ")))
    if next(outside) == nil then return author end
    local cleaned = author:gsub("%s*(%b[])", function(part)
        for word in pairs(_words(part)) do
            if not outside[word] then return nil end
        end
        return ""
    end)
    return (cleaned:gsub("[%s;,]+$", ""))
end

return AuthorName
