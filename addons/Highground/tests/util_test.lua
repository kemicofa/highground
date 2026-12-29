-- Shared helpers (core/Util.lua, core/Events.lua) and codecs (core/Codec.lua) in a stub env.
local t = dofile("../../tools/harness.lua")()
local equal = t.equal

local printed, played, frames = {}, {}, {}
local env
env = setmetatable({
  print = function(line) printed[#printed + 1] = line end,
  date = function(fmt) return fmt == "%Y-%m-%d %H:%M:%S" and "2026-11-23 12:00:00" or "12:00:00" end,
  PlaySound = function(id, channel) played[#played + 1] = { id, channel } end,
  GetSubZoneText = function() return env and env.subzone end,
  GetZoneText = function() return env and env.zone end,
}, { __index = _G })
env.CreateFrame = function()
  local f = { scripts = {}, events = {}, shown = true }
  function f:SetScript(name, fn) self.scripts[name] = fn end
  function f:RegisterEvent(event)
    if event == "BOGUS_EVENT" then error("unknown event") end
    self.events[event] = true
  end
  function f:RegisterUnitEvent(event, a, b) self.events[event] = { a, b } end
  function f:Show() self.shown = true end
  function f:Hide() self.shown = false end
  frames[#frames + 1] = f
  return f
end

local ns = {}
setfenv(assert(loadfile("libs/core/Util.lua")), env)("Highground", ns)
setfenv(assert(loadfile("libs/core/Events.lua")), env)("Highground", ns)
setfenv(assert(loadfile("libs/core/Codec.lua")), env)("Highground", ns)
local Util, Codec = ns.Util, ns.Codec

-- Say and Prefix
equal(Util.Prefix(), "|cffff5533Highground|r", "default prefix")
equal(Util.Say("hello"), "|cffff5533Highground|r hello", "Say returns the line")
equal(printed[#printed], "|cffff5533Highground|r hello", "Say prints the line")
equal(Util.Say("placed", "bounty"), "|cffffd11aHighground bounty|r placed", "bounty prefix")
equal(Util.Say("broke", "error"), "|cffff5533Highground|r |cffff5555broke|r", "error colours the text")
equal(Util.Say(5, "nonsense"), "|cffff5533Highground|r 5", "unknown kind falls back")
ns.Theme = { Hex = function(token) return ({ brand = "112233", bounty = "ff445566", error = "#778899" })[token] end }
equal(Util.Prefix(), "|cff112233Highground|r", "theme colour (rrggbb)")
equal(Util.Prefix("bounty"), "|cff445566Highground bounty|r", "theme colour (aarrggbb)")
equal(Util.Say("x", "error"), "|cff112233Highground|r |cff778899x|r", "theme colour (#rrggbb)")
equal(Util.Say("x", "warning"), "|cff112233Highground|r |cffffaa33x|r", "missing token falls back")
ns.Theme = { Hex = function() error("broken theme") end }
equal(Util.Prefix(), "|cffff5533Highground|r", "failing theme falls back")
ns.Theme = nil

-- Guard
local db = {}
ns.Core = { db = db }
ns.Api = { AddOnVersion = function(name) return name == "Highground" and "3.2.1" or nil end }
local ok, a, b, c = Util.Guard("sum", function(x, y, z) return x + y, nil, z end, 1, 2, "z")
equal(ok, true, "Guard ok")
equal(a, 3, "Guard passes args and returns results")
equal(b, nil, "Guard keeps nil results")
equal(c, "z", "Guard keeps results after nil")
equal(db.errors, nil, "success records nothing")
for _ = 1, 3 do
  ok, a = Util.Guard("boom", function() error("bad thing", 0) end)
  equal(ok, false, "Guard reports failure")
end
equal(a:match("^[^\n]*"), "bad thing", "Guard returns the traceback")
local rec = db.errors["boom: bad thing"]
equal(rec and rec.count, 3, "repeats counted under one key")
equal(rec.first, "2026-11-23 12:00:00", "first date and time recorded")
equal(rec.version, "3.2.1", "host addon version recorded")
equal(rec.trace:match("^[^\n]*"), "bad thing", "trace stored")
equal(ns.Core.lastError, "boom: bad thing", "Core.lastError set")
equal(Util.GuardStats.boom.errors, 3, "stage stats count")
equal(Util.GuardStats.boom.lastError, "boom: bad thing", "stage stats keep first message")
Util.Guard("nil", function(v) error(v) end, nil)
equal(db.errors["nil: nil"].count, 1, "nil error value recorded")
ns.Core = nil
ok = Util.Guard("early", function() error("x", 0) end)
equal(ok, false, "Guard works before saved variables load")
equal(Util.GuardStats.early.errors, 1, "early failure counted")
ns.Core = { db = db }
-- Nested guards with nil gaps and failures keep each level's arguments.
local trail = {}
ok, a, b = Util.Guard("outer", function(x, gap, y)
  local innerOk = Util.Guard("inner", function(p, q) trail[#trail + 1] = tostring(p) .. tostring(q); error("inner", 0) end, "p", nil)
  local deepOk, deep = Util.Guard("inner", function(...) return select("#", ...) end, nil, nil, 3)
  trail[#trail + 1] = tostring(innerOk) .. ":" .. tostring(deep) .. ":" .. tostring(deepOk)
  return x .. tostring(gap) .. y, select("#", x, gap, y)
end, "x", nil, "y")
equal(ok, true, "outer guard survives an inner failure")
equal(a, "xnily", "outer arguments survive nested guards")
equal(b, 3, "nil gaps keep the argument count")
equal(trail[1], "pnil", "inner guard receives its own arguments")
equal(trail[2], "false:3:true", "nested results and counts are independent")
equal(db.errors["inner: inner"].count, 1, "inner failure recorded")
ok, a = Util.Guard("after", function(...) return select("#", ...) end, 1)
equal(a, 1, "released slots do not leak earlier arguments")
-- Guards on every event: no argument or result tables after warm-up.
local function Add(x, y) return x + y end
Util.Guard("warm", Add, 1, 2)
local compiling = jit and jit.status()
if compiling then jit.off() end -- trace compilation is counted as allocation
collectgarbage("collect"); collectgarbage("stop")
local before = collectgarbage("count")
for i = 1, 200 do Util.Guard("hot", Add, i, 1) end
local grown = collectgarbage("count") - before
collectgarbage("restart")
if compiling then jit.on() end
assert(grown < 1, "Guard allocates per call: " .. grown .. " KiB")
local ran = 0
ok, a = Util.RunGuarded("void", function() ran = ran + 1; return "ignored" end)
equal(ok, true, "RunGuarded reports success")
equal(a, nil, "RunGuarded discards callback results")
equal(ran, 1, "RunGuarded calls once")
equal(Util.RunGuarded("void", function() error("void failed", 0) end), false, "RunGuarded catches errors")
equal(db.errors["void: void failed"].count, 1, "RunGuarded records failures normally")

-- Damaged and growing error records stay usable and bounded
local errDb = { errors = "damaged", errorsDropped = "x" }
ns.Core = { db = errDb }
Util.RecordError("stage", "first")
equal(type(errDb.errors), "table", "damaged error table replaced")
errDb.errors["stage: first"] = { count = "x" }
Util.RecordError("stage", "first")
equal(errDb.errors["stage: first"].count, 1, "damaged record replaced")
for i = 1, 70 do Util.RecordError("flood", "message " .. i) end
local keys = 0
for _ in pairs(errDb.errors) do keys = keys + 1 end
equal(keys, 64, "at most 64 distinct messages saved")
equal(errDb.errorsDropped, 7, "later new messages are counted")
equal(ns.Core.lastError, "flood: message 70", "an unsaved new failure still raises the panel notice")
Util.RecordError("flood", "message 1")
equal(errDb.errors["flood: message 1"].count, 2, "saved messages keep counting when full")
equal(Util.GuardStats.flood.errors, 71, "session stats count every failure")
Util.ClearErrors()
equal(errDb.errors, nil, "clear empties the saved errors")
equal(errDb.errorsDropped, nil, "and the dropped count")
ns.Core = { db = db }

-- Unusable entries left by an older save cannot occupy all 64 slots.
local corrupt = { errors = {} }
for i = 1, 64 do corrupt.errors["invalid " .. i] = { count = 0 / 0 } end
ns.Core = { db = corrupt }
Util.RecordError("first", "new failure")
assert(corrupt.errors["first: new failure"], "damaged counts blocked the next real error")
equal(corrupt.errorsDropped, nil, "invalid entries do not count as dropped failures")
ns.Core = { db = db }

-- Events
local seen = {}
local f = Util.Events({
  PLAYER_LOGIN = function(event, arg) seen[#seen + 1] = event .. ":" .. tostring(arg) end,
  UNIT_HEALTH = { unit = "player", fn = function(_, unit) seen[#seen + 1] = unit end },
  UNIT_AURA = { unit = { "party1", "party2" }, fn = function() end },
  BOGUS_EVENT = function() end,
  ZONE_CHANGED = function() error("zone broke", 0) end,
}, "events")
equal(f.events.PLAYER_LOGIN, true, "plain event registered")
equal(f.events.UNIT_HEALTH[1], "player", "unit event registered")
equal(f.events.UNIT_AURA[2], "party2", "second unit registered")
equal(f.events.BOGUS_EVENT, nil, "unknown event skipped")
f.scripts.OnEvent(f, "PLAYER_LOGIN", 7)
f.scripts.OnEvent(f, "UNIT_HEALTH", "player")
f.scripts.OnEvent(f, "UNKNOWN")
equal(seen[1], "PLAYER_LOGIN:7", "handler gets event and args")
equal(seen[2], "player", "unit handler dispatched")
f.scripts.OnEvent(f, "ZONE_CHANGED")
equal(db.errors["events: zone broke"].count, 1, "handler errors guarded under name")
local g = Util.Events({ ZONE_CHANGED = function() error("again", 0) end })
g.scripts.OnEvent(g, "ZONE_CHANGED")
equal(db.errors["ZONE_CHANGED: again"].count, 1, "stage defaults to the event")

-- Every
local calls, last = 0, nil
local h = Util.Every(0.5, function(elapsed) calls, last = calls + 1, elapsed end, "tick")
local update = h.frame.scripts.OnUpdate
update(h.frame, 0.2)
update(h.frame, 0.2)
equal(calls, 0, "throttled below the interval")
update(h.frame, 0.2)
equal(calls, 1, "fires once the interval passes")
equal(math.floor(last * 10 + 0.5), 6, "receives accumulated time")
update(h.frame, 0.1)
equal(calls, 1, "accumulator resets")
h:Stop()
equal(h.frame.scripts.OnUpdate, nil, "Stop clears OnUpdate")
equal(h.frame.shown, false, "Stop hides the frame")
h:Start()
h.frame.scripts.OnUpdate(h.frame, 1)
equal(calls, 2, "Start resumes")
local bad = Util.Every(0, function() error("tick broke", 0) end, "ticker")
bad.frame.scripts.OnUpdate(bad.frame, 0.1)
equal(db.errors["ticker: tick broke"].count, 1, "Every is guarded")

-- Native timers don't own a per-frame handler. Restarts cancel the old
-- schedule, elapsed time includes stalls, and a late tick never catches up.
local now, timers = 0, {}
env.GetTime = function() return now end
env.C_Timer = { NewTicker = function(seconds, callback)
  local timer = { seconds = seconds, callback = callback }
  function timer:Cancel() self.cancelled = true end
  timers[#timers + 1] = timer
  return timer
end }
local before = #frames
calls = 0
local native = Util.Every(0.5, function(dt) calls, last = calls + 1, dt end)
equal(#frames, before, "native timers create no OnUpdate frame")
now = 2; native.timer.callback()
equal(calls, 1, "one callback after a stall")
equal(last, 2, "native callback receives actual elapsed time")
native.timer.callback()
equal(calls, 1, "no catch-up burst at the same timestamp")
local old = native.timer
native:Start()
equal(old.cancelled, true, "restart cancels the old schedule")
now = 2.5; native.timer.callback()
equal(calls, 2, "restart resets the elapsed interval")
now = 3 - 1e-12; native.timer.callback()
equal(last, 0.5, "timestamp roundoff cannot delay downstream accumulators")
old = native.timer; native:Stop()
equal(old.cancelled, true, "stop cancels native work")
equal(native.timer, nil, "stopped handle retains no timer")
now = 3.75; old.callback()
equal(calls, 3, "a queued tick cannot wake a stopped handle")
native:Start()
now = 4.25; old.callback()
equal(calls, 3, "a retired tick cannot consume the next interval")
native.timer.callback()
equal(calls, 4, "the current schedule owns the next interval")
native:Stop()
local broken = Util.Every(1, function() error("native broke", 0) end, "native")
now = 5.25; broken.timer.callback()
equal(db.errors["native: native broke"].count, 1, "native errors remain guarded")
ns.STANDBY = true
before = #timers
local standby = Util.Every(1, function() error("standby ran") end)
standby:Start()
equal(#timers, before, "standby never schedules a timer")
ns.STANDBY = nil

-- Rejected schedules fall back exactly once. A failed cancellation cannot
-- re-arm a queued callback or keep a retired handle's owner alive.
do
  local schedule, clock = env.C_Timer.NewTicker, env.GetTime
  local fired, leaked = 0, {}
  local function increment() fired = fired + 1 end
  local h = Util.Ticker(0.5, increment, "retry")
  local count, total = #frames, #timers
  equal(h.running, false, "lazy handle starts stopped")
  equal(#timers, total, "lazy constructor never calls the client")
  equal(#frames, count, "lazy constructor never allocates a frame")
  env.C_Timer.NewTicker = function(_, callback)
    leaked[#leaked + 1] = callback
    error("unavailable")
  end
  h.Start()
  local frame = h.frame
  local first = frame.scripts.OnUpdate
  equal(h.running, true, "using fallback")
  now = now + 1; leaked[1]()
  equal(fired, 0, "client throwing after registration cannot duplicate a tick")
  first(frame, 0.5 - 1e-12)
  equal(fired, 1, "frame fallback tolerates rounding")
  h.Stop()
  first(frame, 1)
  equal(fired, 1, "inactive frame callback ignored")
  for _, result in ipairs({ false, true, {}, { Cancel = 1 }, setmetatable({}, {
    __index = function() error("unavailable") end,
  }) }) do
    env.C_Timer.NewTicker = function(_, callback) leaked[#leaked + 1] = callback; return result end
    h.Start()
    equal(h.frame, frame, "unusable native handle reuses one fallback frame")
    equal(h.timer, nil, "unusable native handle discarded")
    first(frame, 1)
    frame.scripts.OnUpdate(frame, 0.25)
    equal(fired, 1, "restart forgets earlier elapsed time and callbacks")
  end
  frame.scripts.OnUpdate(frame, 2)
  equal(fired, 2, "one frame tick after a stall")
  equal(#frames, count + 1, "fallback frame reused")
  env.C_Timer.NewTicker = schedule
  env.GetTime = function() error("clock") end
  h.Start()
  equal(h.timer, nil, "unreadable clock uses the frame")
  env.GetTime = clock
  h.Start()
  equal(frame.shown, false, "recovered native schedule leaves the frame asleep")
  equal(frame.scripts.OnUpdate, nil, "no OnUpdate on a native schedule")
  for _, callback in ipairs(leaked) do now = now + 1; callback() end
  equal(fired, 2, "failed starts retain no work")
  now = 0; h.timer.callback()
  now = 0.2; h.timer.callback()
  equal(fired, 2, "clock rewind rebases the interval")
  env.GetTime = function() return math.huge end
  h.timer.callback()
  env.GetTime = clock
  now = 0.5; h.timer.callback()
  equal(fired, 3, "invalid samples cannot poison later intervals")
  h.Stop()
  local retired = setmetatable({}, { __mode = "v" })
  env.C_Timer.NewTicker = function(seconds, callback)
    local timer = schedule(seconds, callback)
    function timer:Cancel() error("failed cancellation") end
    return timer
  end
  h.Start()
  local stale = h.timer
  h.Stop()
  now = 1; stale.callback()
  equal(fired, 3, "cancellation errors cannot revive a timer")
  retired[1], retired[2] = h, increment
  h, first, increment = nil, nil, nil
  -- LuaJIT traces can hold the exact callback as a constant. Clear those
  -- test-runner references while keeping the native timer callbacks alive.
  if jit then jit.flush() end
  collectgarbage("collect")
  equal(retired[1], nil, "native callbacks release the stopped owner even when Cancel fails")
  equal(retired[2], nil, "retired timers drop the work itself")
  env.C_Timer.NewTicker = schedule
end

-- Text and game helpers
equal(Util.Clean("a,b;c:d|e f"), "abcde f", "Clean strips separators")
equal(Util.Clean(nil), "", "Clean of nil")
env.subzone, env.zone = "Valley of Strength", "Orgrimmar"
equal(Util.ZoneName(), "Valley of Strength", "subzone first")
env.subzone = ""
equal(Util.ZoneName(), "Orgrimmar", "zone fallback")
env.zone = nil
equal(Util.ZoneName(), "", "empty when unknown")
equal(Util.Gold(1234), "1234g", "Gold without grouping")
env.BreakUpLargeNumbers = function(n) return (tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")) end
equal(Util.Gold(1234567), "1,234,567g", "Gold with grouping")
Util.AlertSound()
equal(played[1][1], 8959, "fallback sound id")
equal(played[1][2], "Master", "Master channel")
env.SOUNDKIT = { RAID_WARNING = 42 }
Util.AlertSound()
equal(played[2][1], 42, "SOUNDKIT id")

-- Codec
for plain, coded in pairs({ [""] = "", f = "Zg==", fo = "Zm8=", foo = "Zm9v", foob = "Zm9vYg==",
  fooba = "Zm9vYmE=", foobar = "Zm9vYmFy", Man = "TWFu" }) do
  equal(Codec.Encode64(plain), coded, "RFC 4648 encode " .. plain)
  if plain ~= "" then equal(Codec.Decode64(coded), plain, "RFC 4648 decode " .. coded) end
end
local bytes = {}
for i = 0, 255 do bytes[#bytes + 1] = string.char(i) end
bytes = table.concat(bytes)
equal(Codec.Decode64(Codec.Encode64(bytes)), bytes, "all bytes round-trip")
equal(Codec.Decode64(" TW\nFu "), "Man", "whitespace ignored")
for _, invalid in ipairs({ "", "abc", "TW=u", "TW*u", "Zg==Zg==", "====", "A===" }) do
  equal(Codec.Decode64(invalid), nil, "invalid base64 " .. invalid)
end
equal(Codec.Decode64(nil), nil, "nil input")

-- ClearErrors
Util.ClearErrors()
equal(db.errors, nil, "ClearErrors clears saved errors")
equal(ns.Core.lastError, nil, "ClearErrors clears Core.lastError")
equal(next(Util.GuardStats), nil, "ClearErrors resets stage stats")

-- Clock: "m:ss" rounded down (cooldowns), or rounded with "42s" under a
-- minute and never negative (timers).
equal(Util.Clock(0), "0:00", "Clock zero")
equal(Util.Clock(59.9), "0:59", "Clock rounds down")
equal(Util.Clock(75), "1:15", "Clock minutes")
equal(Util.Clock(600), "10:00", "Clock ten minutes")
local ROUND = { round = true }
equal(Util.Clock(41.6, ROUND), "42s", "Clock round: nearest second")
equal(Util.Clock(41.4, ROUND), "41s", "Clock round: down")
equal(Util.Clock(-3, ROUND), "0s", "Clock round: never negative")
equal(Util.Clock(59.4, ROUND), "59s", "Clock round: under a minute")
equal(Util.Clock(59.5, ROUND), "1:00", "Clock round: a minute")
equal(Util.Clock(90.6, ROUND), "1:31", "Clock round: minutes")

t.finish("util tests passed: " .. t.checks .. " checks")
