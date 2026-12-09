-- The countdown (audit 2026-12-08, M2/M4): it reads a game-common Timer, so a
-- late tick (a slow repaint) does not stretch the time and the reader's sleep
-- is not counted; each second repaints the timer frame alone
-- (ScreenBase:repaintPart), not the whole screen. Up to 1.2.7 it took one
-- second off per tick and marked the whole screen dirty.
local DIR = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])") or "./"

-- A stub that is a table, a function and a number all at once: any field is
-- another stub, a call returns its table argument (Class:extend{...}) or its
-- string argument (_("x")), arithmetic gives a stub.
local function makeStub()
    local cache = {}
    local mt = {}
    local s = setmetatable({}, mt)
    mt.__index = function(_, k)
        if cache[k] == nil then cache[k] = makeStub() end
        return cache[k]
    end
    mt.__call = function(_, a, b)
        if type(b) == "table" then return b end
        if type(a) == "string" then return a end
        if type(a) == "table" and a ~= s and getmetatable(a) ~= mt then return a end
        return makeStub()
    end
    local function self_() return s end
    mt.__add, mt.__sub, mt.__mul, mt.__div, mt.__unm = self_, self_, self_, self_, self_
    mt.__idiv, mt.__mod = self_, self_
    mt.__concat = function() return "" end
    mt.__lt = function() return false end
    mt.__le = function() return false end
    return s
end

describe("countdown", function()
    local saved = {}
    local Screen, Timer
    local now = 1000000        -- the fake os.time()
    local dirty                -- UIManager:setDirty calls

    local function stubSearcher(name)
        return function() return makeStub() end, name
    end

    setup(function()
        saved.path = package.path
        saved.time = os.time
        os.time = function() return now end
        saved.loaded = {}
        for k, v in pairs(package.loaded) do saved.loaded[k] = v end
        for k in pairs(saved.loaded) do
            if type(k) == "string" and k:sub(1, #DIR) == DIR then package.loaded[k] = nil end
        end
        for _i, k in ipairs({ "timer", "screen_base", "i18n", "menu_helper", "party",
                              "seen_history", "ffi/util", "ui/uimanager" }) do
            package.loaded[k] = nil
        end
        package.loaded["i18n"] = setmetatable({ lang = function() return "en" end },
            { __call = function(_, s) return s end })
        package.loaded["ffi/util"] = { template = function(s) return s end }
        package.loaded["screen_base"] = { extend = function(_, o) return o end }
        package.loaded["ui/uimanager"] = setmetatable({
            setDirty = function(_, w, f) dirty[#dirty + 1] = { w = w, f = f } end,
        }, { __index = function() return function() end end })
        package.path = DIR .. "common/?.lua;" .. DIR .. "?.lua;" .. package.path
        local searchers = package.searchers or package.loaders
        searchers[#searchers + 1] = stubSearcher
        Timer = require("timer")
        Screen = dofile(DIR .. "screen.lua")
    end)

    teardown(function()
        os.time = saved.time
        local searchers = package.searchers or package.loaders
        for i = #searchers, 1, -1 do
            if searchers[i] == stubSearcher then table.remove(searchers, i) end
        end
        for k in pairs(package.loaded) do
            if saved.loaded[k] == nil then package.loaded[k] = nil end
        end
        for k, v in pairs(saved.loaded) do package.loaded[k] = v end
        package.path = saved.path
    end)

    -- A screen with the real countdown methods; schedule() queues the tick,
    -- repaintPart() records what was repainted.
    local function newScreen(fields)
        local scr = setmetatable(fields or {}, { __index = Screen })
        scr.tasks, scr.repainted = {}, {}
        scr.schedule = function(self, _d, f) self.tasks[#self.tasks + 1] = f end
        scr.cancelScheduled = function(self) self.tasks = {} end
        scr.repaintPart = function(self, w) self.repainted[#self.repainted + 1] = w end
        return scr
    end

    -- Runs the pending tick after `secs` seconds went by.
    local function tick(scr, secs)
        now = now + secs
        local f = table.remove(scr.tasks)   -- the latest one
        assert.is_truthy(f, "a tick is scheduled")
        f()
    end

    local function textWidget(text)
        return { text = text, setText = function(w, t) w.text = t end }
    end

    before_each(function() dirty = {} end)

    local function open(secs)
        local frame = {}
        local scr = newScreen{
            game = { phase = "play", round = { time_left = secs } },
            timer_widget = textWidget("1:00"), timer_frame = frame,
            onStop = function(self, timed_out) self.stopped = timed_out end,
        }
        scr:_startCountdown()
        return scr, frame
    end

    it("counts the seconds gone by, not the ticks", function()
        local scr = open(60)
        tick(scr, 3)
        assert.are.equal(57, scr.game.round.time_left)
        assert.are.equal("0:57", scr.timer_widget.text)
    end)

    it("does not count the time the reader sleeps", function()
        local scr = open(60)
        tick(scr, 1)
        Timer.suspendAll()
        now = now + 3600
        Timer.resumeAll()
        tick(scr, 1)
        assert.are.equal(58, scr.game.round.time_left)
        assert.is_nil(scr.stopped)
    end)

    it("repaints the timer frame alone each second", function()
        local scr, frame = open(60)
        tick(scr, 1)
        assert.are.same({ frame }, scr.repainted)
        assert.are.equal(0, #dirty)
    end)

    it("ends the round when the time is up", function()
        local scr = open(5)
        tick(scr, 6)
        assert.is_true(scr.stopped)
    end)
end)
