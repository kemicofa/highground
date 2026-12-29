local t = dofile("../../tools/harness.lua")("live performance capture")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local function Sim()
  local s = new("cata", {}, function(sim, e)
    sim.heapKB, sim.cpuMS, sim.memoryUpdates = 10000, 0, 0
    e.collectgarbage = function(mode)
      assert(mode == "count", "a capture must never force collection or change collector settings")
      return sim.heapKB
    end
    e.debugprofilestop = function() return sim.cpuMS end
    e.GetFramerate = function() return sim.fps or 144 end
    e.UpdateAddOnMemoryUsage = function() sim.memoryUpdates = sim.memoryUpdates + 1 end
    e.GetAddOnMemoryUsage = function(name) assert(name == "Highground"); return sim.heapKB / 2 end
  end)
  return s
end

t.test("capture is dormant until requested, bounded, automatic and removed after completion", function()
  local s = Sim()
  local C, U, O = s.ns.Core, s.ns.Util, s.ns.Organizations
  local guard, guarded, member = U.Guard, U.RunGuarded, O.Member
  t.equal(C.db.lastPerformance, nil, "no report at startup")
  t.equal(s.memoryUpdates, 0, "no expensive native memory walk at startup")
  s:command("perf start")
  local r, wrapped = C.db.lastPerformance, U.Guard
  assert(r.running and wrapped ~= guard, "command starts instrumentation")
  s:command("perf start")
  t.equal(U.Guard, wrapped, "repeated start does not stack instrumentation")
  local ok, a, b, c = U.Guard("outer", function()
    s.heapKB, s.cpuMS = s.heapKB + 10, s.cpuMS + 2
    U.Guard("inner", function() s.heapKB, s.cpuMS = s.heapKB + 5, s.cpuMS + 1 end)
    return "first", nil, "third"
  end)
  assert(ok and a == "first" and b == nil and c == "third", "all return values and nil holes survive")
  t.equal(r.stages.outer.kb, 15, "outer allocation includes nested work once")
  t.equal(r.stages.outer.ms, 3, "outer time includes nested work once")
  t.equal(r.stages.inner, nil, "nested guards are not double-counted")
  O.Member("absent")
  t.equal(r.work.memberLookups, 1, "live lookup counts are captured")
  for i = 1, 200 do U.RunGuarded("stage " .. i, function() end) end
  assert(r.keys <= 64, "stage records are bounded")
  s.fps = 19
  s:advance(61)
  assert(not r.running and r.finished, "capture stops automatically")
  assert(r.elapsed >= 60 and r.elapsed <= 61, "duration is bounded")
  assert(#r.samples <= 8 and #r.samples >= 6, "only bounded periodic samples are kept")
  t.equal(r.fpsMin, 19, "FPS drop is captured")
  t.equal(r.addonStartKB, 5000, "native addon memory is separate from total Lua heap")
  t.equal(s.memoryUpdates, 2, "native memory walks occur only at start and finish")
  t.equal(U.Guard, guard, "event instrumentation is removed")
  t.equal(U.RunGuarded, guarded, "timer instrumentation is removed")
  t.equal(O.Member, member, "work counters are removed")
  local samples = #r.samples
  s:advance(10)
  t.equal(#r.samples, samples, "finished capture does no more sampling")
  s:command("perf")
  t.equal(s.memoryUpdates, 2, "reading the report does not walk native memory again")
  s:assertHealthy()
end)

t.test("early stop and replacement retain only one report and preserve later wrappers", function()
  local s = Sim()
  local C, U = s.ns.Core, s.ns.Util
  s:command("perf start")
  local first, measured = C.db.lastPerformance, U.Guard
  local outer = function(...) return measured(...) end
  U.Guard = outer
  s:advance(2)
  s:command("perf stop")
  t.equal(U.Guard, outer, "stopping does not overwrite a later wrapper")
  assert(U.Guard("after", function() return true end), "the retired wrapper still forwards safely")
  t.equal(first.stages.after, nil, "retired wrapper does no measurement")
  s:command("perf start")
  assert(C.db.lastPerformance ~= first, "new capture replaces the previous saved report")
  s:command("perf stop")
  assert(not C.db.lastPerformance.running)
  s:assertHealthy()
end)

t.test("missing measurement APIs leave normal callbacks untouched", function()
  local s = Sim()
  local U = s.ns.Util
  local guard = U.Guard
  s.env.collectgarbage = false
  s:command("perf start")
  t.equal(U.Guard, guard, "unsupported capture installs nothing")
  t.equal(s.ns.Core.db.lastPerformance, nil, "unsupported capture saves nothing")
  s:command("perf")
  s:command("perf stop")
  s:assertHealthy()
end)

t.test("capture separates Reputation work and records hidden UI without changing return values", function()
  local s = Sim()
  local C, W, U = s.ns.Core, s.ns.Reputation, s.ns.Util
  local f = W.Build()
  local parent = s.env.CreateFrame("Frame", nil, s.env.UIParent)
  f:SetParent(parent); f:Show(); parent:Hide()
  local refresh = W.UI.Refresh
  W.UI.Refresh = function()
    s.heapKB, s.cpuMS = s.heapKB + 7, s.cpuMS + 2
    return "first", nil, "third"
  end
  local original = W.UI.Refresh
  s:command("perf start")
  local r = C.db.lastPerformance
  t.equal(r.uiStart.reputation, "parent-hidden", "capture distinguishes hidden parents from closed windows")
  local ok, a, b, c = U.Guard("reputation sync", W.UI.Refresh)
  assert(ok and a == "first" and b == nil and c == "third", "detail wrapper preserves all results")
  t.equal(r.stages["reputation sync"].kb, 7, "outer total stays separate")
  t.equal(r.details["reputation UI"].kb, 7, "UI work is attributed inside the sync total")
  t.equal(r.details["reputation UI"].ms, 2, "detail time is measured")
  local count = 0; for _ in pairs(r.details) do count = count + 1 end
  assert(count <= 8, "fixed detail inventory is bounded")
  for i = 1, 40 do U.Guard("router:enter", function() end, { name = "route:" .. i }) end
  count = 0; for _ in pairs(r.routes) do count = count + 1 end
  assert(count <= 16 and r.routes.other > 0, "route labels are bounded with an overflow counter")
  s:command("perf stop")
  t.equal(W.UI.Refresh, original, "detail hook is restored")
  t.equal(r.uiEnd.reputation, "parent-hidden", "final UI state is recorded")
  W.UI.Refresh()
  t.equal(r.details["reputation UI"].calls, 1, "stopped details never accumulate")
  W.UI.Refresh = refresh
  s:assertHealthy()
end)

t.test("overlapping captures release both callbacks in either stop order", function()
  for _, order in ipairs({ "pgpg", "gpgp", "pggp", "gppg" }) do
    local s = Sim()
    local U = s.ns.Util
    local guard, guarded = U.Guard, U.RunGuarded
    s:join()
    for i = 1, 4 do
      local prefix = order:sub(i, i) == "p" and "perf " or "bg profiler "
      s:command(prefix .. (i <= 2 and "start" or "stop"))
    end
    t.equal(U.Guard, guard, order .. " restores event callbacks")
    t.equal(U.RunGuarded, guarded, order .. " restores timer callbacks")
    s:assertHealthy()
  end
end)

t.test("stopping one capture keeps the other working exactly once", function()
  for _, first in ipairs({ "perf", "bg profiler" }) do
    local s = Sim()
    local C, U, P = s.ns.Core, s.ns.Util, s.ns.Profiler
    local base = U.Guard
    local second = first == "perf" and "bg profiler" or "perf"
    s:join()
    s:command(first .. " start")
    s:command(second .. " start")
    local perf, bg = C.db.lastPerformance, P.Session()
    local function step()
      local ok, a, b, c = U.Guard("observed", function(n)
        U.RunGuarded("inner", function() end)
        s.cpuMS = s.cpuMS + n
        return 2, nil, 4
      end, 3)
      assert(ok and a == 2 and b == nil and c == 4)
    end
    step()
    t.equal(perf.stages.observed.ms, 3, "capture includes nested work once")
    t.equal(bg.stages.observed.ms, 3, "match records nested work once")
    assert(not perf.stages.inner and not bg.stages.inner)
    s:command(first .. " stop")
    step()
    t.equal(perf.stages.observed.calls, first == "perf" and 1 or 2, "performance count after first stop")
    t.equal(bg.stages.observed.calls, first == "perf" and 2 or 1, "match count after first stop")
    s:command(second .. " stop")
    t.equal(U.Guard, base, "baseline callbacks")
    s:assertHealthy()
  end
end)

t.test("automatic completion and zone exits do not leak an older observer", function()
  local s = Sim()
  local C, U, P = s.ns.Core, s.ns.Util, s.ns.Profiler
  local base, run, errors = U.Guard, U.RunGuarded, U.RecordError
  s:command("perf start")
  s:command("bg profiler start")
  s:join()
  s:advance(60)
  assert(P.Recording() and not C.db.lastPerformance.running)
  s:command("perf start")
  s:leave()
  assert(not P.Recording() and C.db.lastPerformance.running)
  s:command("perf stop")
  assert(U.Guard == base and U.RunGuarded == run and U.RecordError == errors)
  s:assertHealthy()
end)

t.test("old external references cannot measure a second recording", function()
  local s = Sim()
  local P, U = s.ns.Profiler, s.ns.Util
  s:join()
  s:command("bg profiler start")
  local retired = U.RecordError
  local external = function(...) return retired(...) end
  U.RecordError = external
  s:command("bg profiler stop")
  t.equal(U.RecordError, external, "leave a later hook alone")
  s:command("bg profiler start")
  local bad = setmetatable({}, { __tostring = function() error("unknown object") end })
  t.equal(P.Clean(bad), "?", "unprintable details do not interrupt a hook")
  U.RecordError("sample", "one")
  t.equal(#P.Session().errors, 1, "only the active observer sees the error")
  U.ClearErrors()
  s:command("bg profiler stop")
  t.equal(U.RecordError, external, "original external callback still present")
  s:assertHealthy()
end)

t.test("unavailable, rejected and broken timers leave the last recording and functions alone", function()
  local s = Sim()
  local C, U = s.ns.Core, s.ns.Util
  local guard, original = U.Guard, s.env.C_Timer.NewTicker
  local old = { heapStart = 123 }
  C.db.lastPerformance = old
  for _, broken in ipairs({ function() error("unavailable") end, function() end, function() return false end,
    function() return {} end }) do
    s.env.C_Timer.NewTicker = broken
    s:command("perf start")
    t.equal(C.db.lastPerformance, old, "last report preserved")
    assert(U.Guard == guard and not C.StopPerformance())
  end
  local tick
  s.env.C_Timer.NewTicker = function(_, fn, iterations)
    tick = fn
    assert(iterations == 60)
    return { Cancel = function() error("failed cancellation") end }
  end
  s:command("perf start")
  s:command("perf stop")
  assert(U.Guard == guard)
  s.env.C_Timer.NewTicker = original
  s:command("perf start")
  for i = 1, 60 do tick() end
  assert(C.db.lastPerformance.running, "old ticks cannot stop a later capture")
  s:command("perf stop")
  s:assertHealthy()
end)

t.test("missing mid-capture readings never suppress the measured callbacks", function()
  local s = Sim()
  local C, U = s.ns.Core, s.ns.Util
  local fail = false
  local function reading()
    if fail then error("unavailable") end
    return 1024
  end
  s.env.collectgarbage, s.env.debugprofilestop = reading, reading
  s.env.GetFramerate = function() return math.huge end
  s:join()
  s:command("perf start")
  s:command("bg profiler start")
  local r = C.db.lastPerformance
  fail = true
  local ran = 0
  local ok, result = U.Guard("missing", function() ran = ran + 1; return "called" end)
  assert(ok and result == "called" and ran == 1)
  t.equal(r.stages.missing.calls, 1, "count even without a reading")
  assert(r.partial and not s.ns.Profiler.Session().stages.missing)
  s:advance(1)
  s:command("perf stop")
  assert(not r.running and not r.heapEnd and r.fpsSamples == 0)
  s:command("perf")
  fail = false
  U.Guard("again", function() end)
  t.equal(s.ns.Profiler.Session().stages.again.calls, 1, "other recorder resumes measurements")
  s:command("bg profiler stop")
  s:assertHealthy()
end)

t.test("both recordings retain readable labels and bound overflow independently", function()
  local s = Sim()
  local C, U, P = s.ns.Core, s.ns.Util, s.ns.Profiler
  s:join()
  s:command("perf start")
  s:command("bg profiler start")
  local perf, bg = C.db.lastPerformance, P.Session()
  local prefix = string.rep("a", 79)
  local function marker() s.cpuMS = s.cpuMS + 1 end
  U.RunGuarded(prefix .. "界", marker)
  U.RunGuarded("other", marker)
  for i = 1, 200 do U.RunGuarded("stage " .. i, marker) end
  for _, report in ipairs({ perf, bg }) do
    local kept = 0
    for name in pairs(report.stages) do
      if name ~= "other" then kept = kept + 1 end
    end
    t.equal(kept, 63, "individual stage count")
    assert(report.stages.other.calls > 100, "overflow preserved")
    t.equal(report.stages[prefix].ms, 1, "no partial character in the label")
  end
  local bad = setmetatable({}, { __tostring = function() error("unknown stage") end })
  U.RecordError(bad, bad)
  assert(bg.errors[#bg.errors]:find("?: ?", 1, true), "unprintable details remain reportable")
  U.ClearErrors()
  s:command("perf stop")
  s:command("bg profiler stop")
  s:assertHealthy()
end)

t.test("clock loss cannot block guarded calls or leave hooks installed", function()
  local s = Sim()
  local U, C = s.ns.Util, s.ns.Core
  local original, clock, tick = U.Guard, s.env.GetTime
  s.env.C_Timer.NewTicker = function(_, fn)
    tick = fn
    return { Cancel = function() end }
  end
  s:command("perf start")
  s.env.debugprofilestop, s.env.GetTime = nil, function() error("clock lost") end
  local ok, value = U.Guard("still runs", function() return 7 end)
  assert(ok and value == 7)
  for _ = 1, 60 do tick() end
  s.env.GetTime = clock
  local r = C.db.lastPerformance
  assert(U.Guard == original and r.partial and not r.running)
  t.equal(r.elapsed, 60, "the native tick limit still applies")
  s:assertHealthy()
end)

t.test("reports tolerate interrupted or damaged saved data and preserve valid rows", function()
  local s = Sim()
  local C = s.ns.Core
  local commands = dofile("tests/support/commands.lua")
  for _, broken in ipairs({ false, true, 1, "damaged", {}, { heapStart = math.huge } }) do
    C.db.lastPerformance = broken
    assert(commands.has(commands.run(s, "perf"), "Use /hg perf start"))
  end
  C.db.lastPerformance = { running = true, heapStart = 123, heapEnd = 0 / 0, stages = {
    hidden = "bad", missing = { calls = 2 }, bad = { ms = 1, maxMS = 1, kb = math.huge, calls = 2 },
    ["alpha|n"] = { calls = 2, kb = 9, ms = 5, maxMS = 3 },
  }, elapsed = -1, addonStartKB = {}, fpsSamples = 2, fpsTotal = math.huge }
  local out = commands.run(s, "perf")
  assert(commands.has(out, "interrupted") and commands.has(out, "alpha|n: 9.0 KiB"))
  assert(not commands.has(out, "bad:") and not commands.has(out, "Sampled FPS"))
  s:assertHealthy()
end)

t.finish("Live performance capture: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
