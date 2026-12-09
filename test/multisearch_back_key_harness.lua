-- Does Back close the whole browse window, and never just the list inside it?
--
-- The Most popular / Recommended / My Books screen is a window (SearchDialog) with a KOReader
-- Menu embedded as its list. A Menu binds Back to closing itself, and events reach children
-- before their parent, so on a device with touch and a Back key (Android's back button among
-- them) Back closed and freed only the list. The window stayed on screen around freed rows and
-- the next repaint crashed: "attempt to index field '_bb' (a nil value)". Only key-only devices
-- had the binding removed. These checks pin the removal on every device, keep it across the
-- key rebinding newer KOReader does when a keyboard is plugged in, and check that Back then
-- reaches the window, which closes itself.

local PLUGIN = assert(arg[1], "usage: luajit multisearch_back_key_harness.lua <plugin-root> <luasocket-src>")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local SOURCE = PLUGIN .. "/zlibrary/multisearch_dialog.lua"

-- Compile the named SearchDialog methods into one table, against a stub environment.
local function load_methods(names, env)
    env = env or {}
    env.SearchDialog = env.SearchDialog or {}
    env.type, env.rawget = type, rawget
    for _, name in ipairs(names) do
        local block = support.extract_block(SOURCE,
            "(\nfunction SearchDialog:" .. name .. "%(.-\nend\n)")
        local chunk = assert(loadstring(block, "=" .. name))
        setfenv(chunk, env)
        chunk()
    end
    return env.SearchDialog
end

local KEY_METHODS = { "_releaseListKeys", "_keepListKeysReleased" }

-- What a KOReader Menu binds, as far as these checks care.
local function menu_keys()
    return {
        Close = { { "Back" } },
        FocusRight = { { "Right" } },
        Right = { { "Right" } },
        FocusLeft = { { "Left" } },
        NextPage = { { "RPgFwd" } },
    }
end

local function dialog(build_focus_layout, menu)
    local SD = load_methods(KEY_METHODS)
    local d = setmetatable({ build_focus_layout = build_focus_layout, menu_container = menu },
        { __index = SD })
    return d
end

-- ---------------------------------------------------------------- touch device with a Back key
local menu = { key_events = menu_keys() }
local d = dialog(false, menu)
d:_releaseListKeys()
r.check("touch: the list no longer closes itself on Back", menu.key_events.Close == nil)
r.check("touch: focus keys stay with the list", menu.key_events.FocusRight ~= nil
    and menu.key_events.Right ~= nil and menu.key_events.FocusLeft ~= nil)
r.check("touch: paging keys stay with the list", menu.key_events.NextPage ~= nil)

-- ---------------------------------------------------------------- key-only device
menu = { key_events = menu_keys() }
d = dialog(true, menu)
d:_releaseListKeys()
r.check("key-only: Close is released", menu.key_events.Close == nil)
r.check("key-only: Right/Left go to the tabs, not the list", menu.key_events.FocusRight == nil
    and menu.key_events.Right == nil and menu.key_events.FocusLeft == nil)
r.check("key-only: paging keys stay with the list", menu.key_events.NextPage ~= nil)

-- ---------------------------------------------------------------- keyboard hot-plug rebinding
-- Newer Menu: registerKeyEvents rebuilds the bindings, sometimes into a fresh table (on
-- disconnect it drops the whole set first).
local MenuClass = {}
MenuClass.__index = MenuClass
local registered = 0
function MenuClass:registerKeyEvents()
    registered = registered + 1
    self.key_events = menu_keys()
end

menu = setmetatable({ key_events = menu_keys() }, MenuClass)
d = dialog(false, menu)
d:_releaseListKeys()
d:_keepListKeysReleased()
menu:registerKeyEvents()
r.check("rebinding still runs KOReader's own registration", registered == 1,
    "registered " .. registered .. " times")
r.check("after a keyboard is plugged in, Close stays released", menu.key_events.Close == nil)
r.check("after a rebinding, the other keys are back", menu.key_events.NextPage ~= nil)

-- Running the hook twice must not wrap twice (each wrap would release again, harmless, but a
-- second wrap means init ran twice on one list, which this guards against compounding).
local wrapped = menu.registerKeyEvents
d:_keepListKeysReleased()
r.check("the rebinding hook is installed once", menu.registerKeyEvents == wrapped)

-- The class method is untouched: other Menus keep KOReader's behaviour.
r.check("other menus are not affected", MenuClass.registerKeyEvents ~= menu.registerKeyEvents
    and rawget(MenuClass, "registerKeyEvents") ~= nil)

-- KOReader 2026.07 and older have no registerKeyEvents: nothing to hook, nothing to break.
menu = { key_events = menu_keys() }
d = dialog(false, menu)
local ok, err = pcall(d._keepListKeysReleased, d)
r.check("older KOReader without registerKeyEvents is left alone", ok and menu.registerKeyEvents == nil,
    tostring(err))

-- A list with no key bindings at all (no keys on the device) is fine as it is.
menu = {}
d = dialog(false, menu)
ok, err = pcall(d._releaseListKeys, d)
r.check("a list without key bindings is left alone", ok, tostring(err))

-- ---------------------------------------------------------------- init wires both in
local init = support.extract_block(SOURCE, "(\nfunction SearchDialog:init%(.-\nend\n)")
local created = init:find("self.menu_container = self:createMenuContainer", 1, true)
local released = init:find("self:_releaseListKeys()", 1, true)
local kept = init:find("self:_keepListKeysReleased()", 1, true)
r.check("init releases the list's keys after creating the list",
    created and released and released > created,
    "createMenuContainer at " .. tostring(created) .. ", _releaseListKeys at " .. tostring(released))
r.check("init keeps them released across rebinding", kept and kept > created,
    "_keepListKeysReleased at " .. tostring(kept))

-- ---------------------------------------------------------------- Back reaches the window
local closed = nil
local SD = load_methods({ "onKeyPress" }, {
    UIManager = { close = function(_, w) closed = w end, nextTick = function() end },
    InputContainer = { onKeyPress = function() return false end },
})
local window = setmetatable({ build_focus_layout = false, toggle_items = { 1, 2 }, _position = 1 },
    { __index = SD })
local handled = window:onKeyPress({ Back = true })
r.check("Back closes the window itself", handled == true and closed == window,
    "handled=" .. tostring(handled) .. " closed the window: " .. tostring(closed == window))

r.finish()
