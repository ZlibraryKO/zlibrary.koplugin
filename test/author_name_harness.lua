-- Is the author's name shown without its repeat in brackets, and left alone otherwise?
--
-- Z-library lists many books as "Harry Mulisch [Mulisch, Harry]", which went into lists and file
-- names. zlibrary/author_name.lua drops the bracketed part when it holds no word that is not
-- outside it as well.

local PLUGIN = assert(arg[1], "usage: luajit author_name_harness.lua <plugin-root> <luasocket-src>")
local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()
local clean = dofile(PLUGIN .. "/zlibrary/author_name.lua").clean

local function check(from, to)
    local got = clean(from)
    r.check(string.format("%s -> %s", tostring(from), tostring(to)), got == to, tostring(got))
end
check("Harry Mulisch [Mulisch, Harry]", "Harry Mulisch")
check("Frank Herbert [HERBERT, FRANK]", "Frank Herbert")
check("J. R. R. Tolkien [Tolkien, J.]", "J. R. R. Tolkien")
check("Coben, Harlan [Coben, Harlan]", "Coben, Harlan")
check("A. One [One, A.], B. Two [Two, B.]", "A. One, B. Two")
check("J.R.R. Tolkien;", "J.R.R. Tolkien")
check("Anne Carson", "Anne Carson")
check("Multatuli [Eduard Douwes Dekker]", "Multatuli [Eduard Douwes Dekker]")
check("J. Tolkien [Tolkien, John]", "J. Tolkien [Tolkien, John]")
check("[Mulisch, Harry]", "[Mulisch, Harry]")
check("Ren\u{E9} [Ren\u{E9}]", "Ren\u{E9}")
check("", "")
check(nil, nil)
r.finish()
