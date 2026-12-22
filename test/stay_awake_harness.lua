-- Does the device stay awake for the length of a book download, and can it sleep again afterwards?
-- KOReader's auto-suspend is told there was a touch and, on a Kindle, the system's sleep timer is
-- reset now and then; both stop however the download ends.
--
-- A Kindle that fell asleep during a long download broke it, and the reader could not keep it
-- awake by hand, because any tap cancels a download (discussion #34).
--
-- Drives the real zlibrary/stay_awake.lua against KOReader's real AutoSuspend plugin and a copy of
-- UIManager's task loop on a simulated clock. A stub of AutoSuspend is not enough: the first version
-- of this paused it with PluginShare.pause_auto_suspend, passed every stubbed check, and froze
-- KOReader on a real Kindle. Also runs the real Download.run around a stubbed transfer.

local PLUGIN = assert(arg[1], "usage: luajit stay_awake_harness.lua <plugin-root> <luasocket-src> <koreader-dir>")
local KOREADER = assert(arg[3], "needs the KOReader directory, for its AutoSuspend plugin")

local support = dofile(PLUGIN .. "/test/support.lua")
local r = support.reporter()

local noop = function() end
local quiet = { dbg = noop, info = noop, warn = noop, err = noop }

local function first_existing(...)
    for _, path in ipairs({ ... }) do
        local f = io.open(path)
        if f then f:close() return path end
    end
    error("not found: " .. table.concat({ ... }, ", "))
end
local AUTOSUSPEND = first_existing(KOREADER .. "/plugins/autosuspend.koplugin/main.lua")

-- ---------------------------------------------------------------- the simulated device
local rig, share
local COST = 0.001     -- what running one task takes
local SPIN_LIMIT = 2000 -- tasks in one UI frame; no healthy frame comes near

local UIManager = { event_hook = { hooks = {} } }
function UIManager.event_hook:registerWidget(name, widget)
    self.hooks[#self.hooks + 1] = { name = name, fn = function() widget["on" .. name](widget) end }
end
function UIManager.event_hook:execute(name)
    for _, hook in ipairs(self.hooks) do if hook.name == name then hook.fn() end end
end
function UIManager:getElapsedTimeSinceBoot() return rig.frame end -- cached per frame, as in KOReader
function UIManager:scheduleIn(seconds, fn, ...)
    table.insert(rig.tasks, { at = rig.clock + seconds, fn = fn, args = { ... } })
end
function UIManager:unschedule(fn)
    for i = #rig.tasks, 1, -1 do
        if rig.tasks[i].fn == fn then table.remove(rig.tasks, i) end
    end
end
function UIManager:nextTick(fn) self:scheduleIn(0, fn) end
function UIManager:suspend() rig.slept_at = rig.slept_at or rig.clock end
UIManager.poweroff_action = noop
UIManager.preventStandby, UIManager.allowStandby = noop, noop

-- Let simulated time pass. Like UIManager:_checkTasks, a frame runs every task due at its start,
-- including ones scheduled meanwhile.
local function pass(seconds)
    local stop_at = rig.clock + seconds
    while not rig.frozen do
        local first
        for _, task in ipairs(rig.tasks) do
            if not first or task.at < first.at then first = task end
        end
        if not first or first.at > stop_at then break end
        rig.clock = math.max(rig.clock, first.at)
        rig.frame = rig.clock
        local ran = 0
        while true do
            local due
            for i, task in ipairs(rig.tasks) do
                if task.at <= rig.frame and (not due or task.at < rig.tasks[due].at) then due = i end
            end
            if not due then break end
            local task = table.remove(rig.tasks, due)
            task.fn(unpack(task.args))
            rig.clock = rig.clock + COST
            ran = ran + 1
            if ran > SPIN_LIMIT then rig.frozen = true break end
        end
    end
    rig.clock = math.max(rig.clock, stop_at)
    rig.frame = rig.clock
end

local function fresh(opts)
    opts = opts or {}
    rig = { clock = 1000, frame = 1000, tasks = {}, resets = {}, charging = opts.charging, charged = opts.charged }
    share = { keepalive = opts.keepalive }
    UIManager.event_hook.hooks = {}
    local powerd = {
        isCharging = function() return rig.charging end,
        isCharged = function() return rig.charged end,
        resetT1Timeout = function()
            if opts.reset_raises then error("simulated lipc failure") end
            table.insert(rig.resets, rig.clock)
        end,
    }
    if opts.old_koreader then powerd.resetT1Timeout = nil end
    package.loaded["device"] = {
        isKindle = function() return opts.kindle end,
        canSuspend = function() return true end,
        canStandby = function() return false end,
        canPowerOff = function() return false end,
        hasAuxBattery = function() return false end,
        hasWifiToggle = function() return false end,
        getPowerDevice = function() return powerd end,
    }
    package.loaded["pluginshare"] = share
    package.loaded["logger"] = quiet
    package.loaded["zlibrary.log"] = quiet
    package.loaded["ui/uimanager"] = UIManager
    if opts.suspend_after then
        package.loaded["optmath"] = {}
        package.loaded["datetime"] = {}
        package.loaded["gettext"] = function(s) return s end
        package.loaded["ffi/util"] = { template = noop }
        package.loaded["ui/network/manager"] = { getWifiState = function() return true end }
        package.loaded["ui/time"] = { to_number = function(t) return t end, format_time = tostring }
        package.loaded["ui/widget/container/widgetcontainer"] = {
            extend = function(_, class) class.__index = class return class end,
        }
        _G.G_reader_settings = { readSetting = function(_, key, default)
            if key == "auto_suspend_timeout_seconds" then return opts.suspend_after end
            return default
        end }
        local AutoSuspend = dofile(AUTOSUSPEND)
        setmetatable({}, AutoSuspend):init()
    end
    local StayAwake = assert(loadfile(PLUGIN .. "/zlibrary/stay_awake.lua"))()
    package.loaded["zlibrary.stay_awake"] = StayAwake
    return StayAwake
end

-- The longest the Kindle's own timer went without a reset between two moments.
local function longest_gap(from, to)
    local last, gap = from, 0
    for _, at in ipairs(rig.resets) do
        if at >= from and at <= to then gap = math.max(gap, at - last) last = at end
    end
    return math.max(gap, to - last)
end

-- ---------------------------------------------------------------- with the real AutoSuspend
fresh{ suspend_after = 300, kindle = true }
pass(400)
r.check("the simulation is right: untouched, KOReader sleeps after its timeout",
        rig.slept_at and rig.slept_at - 1000 < 310, "slept at " .. tostring(rig.slept_at))

-- What the first version did. Up to KOReader 2026.07 it freezes; koreader#16567 fixed that, but the
-- Kindle's own timer still runs out after ten minutes.
fresh{ suspend_after = 300, kindle = true }
share.pause_auto_suspend = true
pass(1800)
local gap = longest_gap(1000, rig.clock)
r.check("and it shows why pause_auto_suspend is not used: KOReader freezes, or the Kindle sleeps anyway",
        rig.frozen or gap > 600, "not frozen, gap = " .. gap)

for _, case in ipairs({
    { "Kindle, 5 minutes", { suspend_after = 300, kindle = true } },
    { "Kindle, 1 minute", { suspend_after = 60, kindle = true } },
    { "Kindle, 15 minutes", { suspend_after = 900, kindle = true } },
    { "Kindle, auto-suspend off", { suspend_after = -1, kindle = true } },
    { "Kindle, charging", { suspend_after = 300, kindle = true, charging = true } },
    { "Kobo, 5 minutes", { suspend_after = 300 } },
}) do
    local name, opts = case[1], case[2]
    local StayAwake = fresh(opts)
    pass(20)
    local from = rig.clock
    StayAwake.start()
    pass(3600)
    r.check(name .. ": awake through an hour's download", not rig.slept_at, "slept at " .. tostring(rig.slept_at))
    r.check(name .. ": and KOReader does not freeze", not rig.frozen)
    if opts.kindle then
        local gap = longest_gap(from, rig.clock)
        r.check(name .. ": the system's timer never gets to five minutes", gap < 300, "gap = " .. gap)
    else
        r.check(name .. ": no Kindle timer is touched", #rig.resets == 0)
    end
    StayAwake.stop()
    local ended = rig.clock
    if opts.charging then
        -- KOReader doesn't sleep by itself on the charger, only the Kindle does.
        pass(600)
        r.check(name .. ": and the system's timer runs out again afterwards", longest_gap(ended, rig.clock) == 600)
    elseif opts.suspend_after > 0 then
        pass(opts.suspend_after * 2 + 10)
        r.check(name .. ": and it sleeps again afterwards", rig.slept_at and rig.slept_at >= ended,
                "slept at " .. tostring(rig.slept_at))
    else
        r.check(name .. ": and nothing is left scheduled", #rig.tasks == 0, #rig.tasks .. " tasks")
    end
end

-- ---------------------------------------------------------------- counting
local StayAwake = fresh{}
StayAwake.start()
StayAwake.start()
StayAwake.stop()
r.check("the first of two to finish does not let the device sleep", #rig.tasks == 1)
StayAwake.stop()
r.check("the last one does", #rig.tasks == 0)
StayAwake.stop()
StayAwake.start()
r.check("a stop too many does not break the next start", #rig.tasks == 1)

-- ---------------------------------------------------------------- when not to reset a Kindle's timer
StayAwake = fresh{ kindle = true }
StayAwake.start()
package.loaded["device"].screen_saver_mode = true
local touches = 0
UIManager.event_hook.hooks = { { name = "InputEvent", fn = function() touches = touches + 1 end } }
pass(600)
r.check("nothing is reset behind the sleep screen, after the power button", #rig.resets == 1 and touches == 0,
        #rig.resets .. " resets, " .. touches .. " touches")
package.loaded["device"].screen_saver_mode = false
pass(300)
r.check("but it resumes once the reader is back", #rig.resets > 1 and touches > 0)

StayAwake = fresh{ kindle = true, reset_raises = true }
local survived = pcall(function() StayAwake.start() pass(600) end)
r.check("a reset that raises does not take KOReader down, and the rest goes on", survived and #rig.tasks == 1)

StayAwake = fresh{ kindle = true, keepalive = true }
StayAwake.start()
r.check("no reset while KeepAlive holds the timer already", #rig.resets == 0)

StayAwake = fresh{ kindle = true, old_koreader = true }
r.check("a KOReader without resetT1Timeout is no error", pcall(StayAwake.start))

-- ---------------------------------------------------------------- around a real download
-- transfer() stands in for the forked child: it sees what is set during the transfer, and returns
-- or raises what Trapper:dismissableRunInSubprocess would.
local function download(transfer)
    fresh{ kindle = true }
    local during
    local any = function() return setmetatable({}, { __index = function() return noop end }) end
    package.loaded["ui/trapper"] = {
        wrap = function(_, fn) fn() end,
        dismissableRunInSubprocess = function()
            during = #rig.resets == 1
            return transfer()
        end,
    }
    local Config = any()
    Config.hasCredentials = function() return true end
    Config.getDownloadDir = function() return "/books" end
    Config.getUserSession = function() return { user_id = "1", user_key = "k" } end
    package.loaded["zlibrary.config"] = Config
    local Api = any()
    Api.DOWNLOAD_LIMIT_HTML_TEXT = "limit"
    package.loaded["zlibrary.api"] = Api
    local Ui = any()
    Ui.confirmDownload = function(_, on_ok) on_ok() end
    package.loaded["zlibrary.ui"] = Ui
    package.loaded["zlibrary.async_helper"] = any()
    package.loaded["zlibrary.gettext"] = function(s) return s end
    package.loaded["ffi/util"] = any()
    package.loaded["apps/reader/readerui"] = any()
    package.loaded["ui/network/manager"] = any()
    package.loaded["libs/libkoreader-lfs"] = {
        attributes = function(_, what) return what == "mode" and "directory" or nil end,
    }
    package.loaded["util"] = {
        trim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end,
        getSafeFilename = function(s) return s end, fileExists = function() return false end,
    }
    local Download = assert(loadfile(PLUGIN .. "/zlibrary/download.lua"))()
    local ok, err = pcall(Download.run, { resetDownloadQuotaCache = noop },
        { id = "1", hash = "h", title = "T", author = "A", format = "epub" })
    r.check("the download flow itself ran", ok and during ~= nil, tostring(err))
    pass(1) -- the nextTicks the flow itself scheduled
    return during, #rig.tasks == 0
end

for _, case in ipairs({
    { "a finished download", function() return true, { success = true } end },
    { "a failed download", function() return true, { error = "HTTP Error: 500" } end },
    { "a cancelled download", function() return false end },
    { "a download that raises", function() error("boom") end },
}) do
    local during, released = download(case[2])
    r.check(case[1] .. ": the device stays awake meanwhile", during)
    r.check(case[1] .. ": it can sleep again afterwards", released, #rig.tasks .. " tasks left")
end

r.finish()
