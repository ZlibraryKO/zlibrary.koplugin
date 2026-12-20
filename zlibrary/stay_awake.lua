-- Keeps the device from going to sleep by itself while something long is running, such as a book
-- download. Sleep turns Wi-Fi off and breaks the transfer, and the reader cannot prevent it by
-- hand: any tap during a download cancels it. The power button still works.
--
-- Two timers can put a device to sleep:
--   * KOReader's own (the AutoSuspend plugin) counts from the last touch. It is told now and then
--     that there was one, with the hook KOReader itself runs for every touch.
--   * On a Kindle also the system's, which is reset every few minutes, as AutoSuspend does.
-- Both work again by themselves once this stops, also when KOReader dies.
--
-- Two other ways look simpler and are not safe on a Kindle:
--   * PluginShare.pause_auto_suspend: once AutoSuspend's timeout has passed while paused, its Kindle
--     timer reschedules itself in the past and KOReader freezes, for twice as long each time.
--   * The preventScreenSaver property, which the KeepAlive plugin sets: it stays on if KOReader
--     dies, and AutoSuspend resetting the system's timer while it is on crashes the Kindle
--     (koreader#14594).

local Device = require("device")
local PluginShare = require("pluginshare")
local UIManager = require("ui/uimanager")
local logger = require("zlibrary.log")

local StayAwake = {}

-- Half the shortest timeout AutoSuspend can be set to.
local TICK_SECONDS = 30
-- Every four minutes: AutoSuspend's own interval, below the shortest timeout a Kindle has.
local TICKS_PER_KINDLE_RESET = 8

-- A count, because downloads can overlap: the last one to finish lets the device sleep again.
local holders = 0
local ticks = 0

local function _resetKindleTimer()
    local powerd = Device:getPowerDevice()
    if not powerd or type(powerd.resetT1Timeout) ~= "function" then return end
    -- The two cases in which AutoSuspend leaves the timer alone, because a reset crashes the Kindle.
    if PluginShare.keepalive or (powerd:isCharging() and not powerd:isCharged()) then return end
    powerd:resetT1Timeout()
end

local _tick
_tick = function()
    UIManager:scheduleIn(TICK_SECONDS, _tick)
    UIManager.event_hook:execute("InputEvent")
    if Device:isKindle() and ticks % TICKS_PER_KINDLE_RESET == 0 then _resetKindleTimer() end
    ticks = ticks + 1
end

-- Every start() needs one stop(), also when the work fails.
function StayAwake.start()
    holders = holders + 1
    if holders > 1 then return end
    logger.dbg("Zlibrary:StayAwake - on")
    ticks = 0
    _tick()
end

function StayAwake.stop()
    if holders == 0 then return end
    holders = holders - 1
    if holders > 0 then return end
    logger.dbg("Zlibrary:StayAwake - off")
    UIManager:unschedule(_tick)
end

return StayAwake
