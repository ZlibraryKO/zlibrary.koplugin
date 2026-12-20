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
--     dies, and it led AutoSuspend into that same loop (koreader#14548).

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
    if PluginShare.keepalive then return end -- it already holds the system's timer off
    -- Also while charging, when the timer runs as well. AutoSuspend skips that case to stay out of
    -- the loop described above, not because the reset itself does harm.
    local ok, err = pcall(powerd.resetT1Timeout, powerd)
    if not ok then logger.warn("Zlibrary:StayAwake - could not reset the sleep timer: " .. tostring(err)) end
end

local _tick
_tick = function()
    UIManager:scheduleIn(TICK_SECONDS, _tick)
    -- The reader pressed the power button. KOReader keeps running for a while behind the sleep screen,
    -- where the Kindle refuses the reset.
    if Device.screen_saver_mode then return end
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
