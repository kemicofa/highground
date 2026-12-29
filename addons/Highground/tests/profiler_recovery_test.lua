-- Run from addons/Highground with luajit tests/profiler_recovery_test.lua.
local t = dofile("../../tools/harness.lua")("profiler recovery")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function match(client, data, now)
  return new(client, data, function(s)
    s.now = now or s.now
    s.inBG, s.instanceID, s.mapName = true, 489, "Warsong Gulch"
  end)
end

local function record()
  return { v = 1, started = 88, t0 = 88, map = { name = "Warsong Gulch", inst = 489 },
    rows = { "0.0 start command", "11.0 area Tunnel" } }
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " repairs nested counters and sparse recordings before callbacks resume", function()
    local session = record()
    local rows = { [2] = "0.0 start command", [5] = false, [1e9] = "11.0 area Tunnel", extra = {} }
    session.rows = rows
    session.errors = { [3] = 2, [10] = "first", [10000] = "second" }
    session.counts = { resume = "bad", chat = {}, area = 2, summary = math.huge, invalid = -1 }
    session.stages = {
      fault = 1, broken = { calls = 0, ms = "bad", maxMS = 1 },
      invalid = { calls = 9, ms = math.huge, maxMS = 1 },
      stable = { calls = 4, ms = 100, maxMS = 33 },
    }
    session.stageKeys, session.dropped = math.huge, 0 / 0
    local db = { bgProfilerOn = true, bgProfiles = { [4] = "invalid", [100] = session } }
    local s = match(client, db)
    local P, U = s.ns.Profiler, s.ns.Util
    t.equal(P.Session(), session, "same session resumes")
    t.equal(session.rows, rows, "row buffer reused")
    t.equal(rows[2], "11.0 area Tunnel", "sparse row kept")
    assert(rows[3]:match("^12%.0 resume "), "resume follows existing events")
    t.equal(session.counts.resume, 1, "bad counter replaced")
    t.equal(session.counts.invalid, nil, "negative counter removed")
    t.equal(session.dropped, 0, "finite dropped count")
    t.equal(session.errors[2], "second", "sparse errors keep order")
    t.equal(session.stages.stable.calls, 4, "valid stage preserved")
    assert(not session.stages.invalid and not session.stages.broken)
    U.Guard("fault", function() end)
    t.equal(session.stages.fault.calls, 1, "malformed timing replaced")
    P.Add("chat", "sample")
    t.equal(session.counts.chat, 1, "recording still accepts chat")
    t.equal(session.stageKeys, s.ns.Saved.Count(session.stages), "actual keys replace damaged count")
    s:command("bg profiler stop")
    assert(not P.Recording() and rows[#rows]:match(" end stopped$"), "stop still works")
    s:assertHealthy()
  end)
end

t.test("open recordings continue after the clock resets without moving backwards", function()
  local session = record()
  session.t0 = 48000
  session.rows[2] = "12.5 area Tunnel"
  local s = match("cata", { bgProfilerOn = true, bgProfiles = { session } })
  t.equal(s.ns.Profiler.Session(), session, "same match after restart")
  assert(session.rows[3]:match("^12%.5 resume "), "monotonic event time")
  s:advance(1)
  s:command("bg profiler stop")
  t.close(session.duration, 13.5, "elapsed after reset")
  t.equal(session.rows[#session.rows], "13.5 end stopped", "rounded final time")
  s:assertHealthy()
end)

t.test("old, future, incompatible and closed sessions cannot consume new events", function()
  for _, change in ipairs({
    function(s) s.started = 110 end,
    function(s) s.started = -1 end,
    function(s) s.started = 0 / 0 end,
    function(s) s.game = "retail" end,
    function(s) s.v = 8 end,
    function(s) s.map.inst = 529 end,
    function(s) s.map = false end,
    function(s) s.stop = "stopped" end,
    function(s) s.rows[3] = "11.0 end stopped" end,
  }) do
    local old = record()
    change(old)
    local stopped = old.stop or old.rows[3]
    local saved = { bgProfilerOn = true, bgProfiles = { old } }
    local sim = match("cata", saved)
    local fresh = sim.ns.Profiler.Session()
    assert(fresh and fresh ~= old and fresh.rows[1]:find(" start entered ", 1, true))
    t.equal(saved.bgProfiles[2], old, "old recording retained")
    assert(old.ended)
    t.equal(old.stop, stopped and "stopped" or "lost", "preserve stop reason")
    sim:assertHealthy()
  end
end)

t.test("sessions reaching the four hour limit expire even on the same map", function()
  local old = record()
  local sim = match("cata", { bgProfilerOn = true, bgProfiles = { old } }, old.started + 4 * 3600)
  t.equal(old.stop, "lost", "expired recording closed")
  assert(sim.ns.Profiler.Session() ~= old, "entering starts a separate recording")
  sim:assertHealthy()
end)

t.test("a delayed reload offer cannot interrupt the next recording", function()
  local sim = match("cata", {})
  local P = sim.ns.Profiler
  sim:command("bg profiler start")
  sim:setCombat(true)
  sim:command("bg profiler stop")
  local first = sim.ns.Core.db.bgProfiles[1]
  sim:command("bg profiler start")
  sim:setCombat(false)
  assert(P.Recording() and P.Session() ~= first and not P.win)
  sim:command("bg profiler stop")
  assert(P.win:IsShown())
  sim:command("bg profiler start")
  assert(P.Recording() and not P.win:IsShown())
  t.equal(first.stop, "stopped", "first recording retained")
  sim:assertHealthy()
end)

t.test("sparse histories preserve the newest usable sessions and the one reserved end", function()
  local s = new("retail")
  local P = s.ns.Profiler
  local a, b, c = record(), record(), record()
  P.MAX_ROWS, P.MAX_ERRORS, P.MAX_STAGES = 2, 1, 2
  a.rows[7], a.rows[9], a.rows[20] = "12.0 extra", "12.1 end stopped", "12.2 end left"
  a.errors = { [4] = "one", [7] = "two" }
  a.stages = { other = { calls = 1, ms = 1, maxMS = 1 } }
  for i = 1, 20 do a.stages["stage" .. i] = { calls = i, ms = 2, maxMS = 1 } end
  local list = { [2] = a, [10] = { t0 = math.huge, rows = {} }, [40] = b, [80] = c, [1e9] = record() }
  local db = { bgProfiles = list }
  for _ = 1, 2 do
    P.Repair(db)
    t.equal(#db.bgProfiles, 3, "session cap")
    t.equal(db.bgProfiles[2], b, "chronological session order")
    t.equal(db.bgProfiles[3], c, "last usable session")
    t.equal(#a.rows, 3, "one extra end only")
    t.equal(a.rows[3], "12.1 end stopped", "first terminal row")
    t.equal(#a.errors, 1, "error cap")
    t.equal(a.stageKeys, 2, "named stage cap")
    t.equal(s.ns.Saved.Count(a.stages), 3, "reserved overflow group")
    assert(a.stages.other)
  end
  s:assertHealthy()
end)

t.test("multibyte row text and stage names stay whole at byte limits", function()
  local s = match("forever", {})
  s:command("bg profiler start")
  local P = s.ns.Profiler
  local session = P.Session()
  local head = string.rep("a", P.MAX_TEXT - 1)
  t.equal(P.Clean(head .. "界"), head, "no split CJK text")
  t.equal(P.Clean(head:sub(2) .. "é"), head:sub(2) .. "é", "exact UTF-8 fit")
  local stage = string.rep("b", 79)
  s.ns.Util.Guard(stage .. "é", function() end)
  assert(session.stages[stage])
  s.ns.Util.RecordError(stage .. "é", head .. "世")
  assert(session.errors[1]:find(stage .. ": " .. head, 1, true))
  s.ns.Util.ClearErrors()
  s:assertHealthy()
end)

t.test("malformed aliases cannot clear the host settings or other recording fields", function()
  local s = new("retail")
  local db = { keep = true }
  db.bgProfiles = db
  s.ns.Profiler.Repair(db)
  assert(db.keep and not db.bgProfiles)
  local a = record()
  a.errors, a.map = a.rows, db
  db.bgProfiles = { db, { t0 = 123, rows = db }, a }
  s.ns.Profiler.Repair(db)
  assert(db.keep and #db.bgProfiles == 1 and #a.rows == 2 and a.errors ~= a.rows and a.map ~= db)
  s:assertHealthy()
end)

t.test("reload prompt sizes follow the recording, locale, font and combat status", function()
  local s = new("retail", {}, function(sim)
    dofile("../../tools/wowsim/geometry.lua")(sim)
  end)
  local ns = s.ns
  local function check()
    local w = ns.Profiler.win
    assert(w:IsVisible() and w.body:GetText():find("Warsong Gulch", 1, true))
    assert(w.title:GetHeight() >= w.title:GetStringHeight(), "title fits")
    assert(w.body:GetHeight() >= w.body:GetStringHeight(), "body fits")
    assert(w.status:GetHeight() >= w.status:GetStringHeight(), "status fits")
    assert(w:GetWidth() >= w.reload:GetWidth() + w.later:GetWidth() + 56, "button gap")
    for _, button in ipairs({ w.reload, w.later }) do
      assert(button:GetWidth() >= button.label:GetUnboundedStringWidth() + 20, "label fits")
    end
  end
  ns.Profiler.Offer(4001, "Warsong Gulch")
  local w = ns.Profiler.win
  check()
  ns.Core.SetFontScale(1.5)
  ns.Localization.SetPreference("frFR")
  check()
  s:setCombat(true)
  w.reload:Click()
  ns.Localization.SetPreference("ruRU")
  check()
  t.equal(w.status:GetText(), ns.Locale:Get("highground.modules.reload_after_combat.470c90"), "live status")
  s:setCombat(false)
  w.later:Click()
  ns.Profiler.Offer(5, "Warsong Gulch")
  ns.Localization.SetPreference("enUS")
  t.equal(w.status:GetText(), "", "old failure does not return")
  check()
  s:assertHealthy()
end)

t.finish("Profiler recovery: " .. t.tests .. " tests, " .. t.checks .. " checks")
