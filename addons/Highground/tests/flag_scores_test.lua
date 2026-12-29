-- Run from addons/Highground with luajit tests/flag_scores_test.lua.
local t = dofile("../../tools/harness.lua")("flag scores")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function match(client, score, twin)
  local left, right = twin and 5434 or 1891, twin and 5412 or 1892
  local s = new(client, {}, function(sim, env)
    sim.rated, sim.blitz = false, false
    env.C_UIWidgetManager.GetIconAndTextWidgetVisualizationInfo = function(id)
      if id == left then return score.A end
      if id == right then return score.H end
    end
    env.C_UIWidgetManager.GetDoubleStatusBarWidgetVisualizationInfo = function(id)
      if id == 2 then return score.bar end
    end
  end)
  s:enemy("Enemy")
  if twin then s:join(206, 726, "Twin Peaks") else s:join(1460, 489, "Warsong Gulch") end
  return s, s.ns.Timers
end

local function icon(points)
  return { state = 1, shownState = 1, text = points .. "/3" }
end

for _, client in ipairs({ "forever", "cata" }) do
  t.test(client .. " a witnessed score can time a flag reset without chat", function()
    local score = { A = icon(1), H = icon(0) }
    local s, T = match(client, score)
    t.equal(s.ns.flagRespawnAt, nil, "joining a match with points already scored")
    score.H = icon(1)
    s:event("UPDATE_UI_WIDGET", { widgetID = 1892 })
    local at = s.now
    t.close(s.ns.flagRespawnAt, at + T.FlagRespawnTime(), "first observed capture")
    s:advance(0.5)
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.close(s.ns.flagRespawnAt, at + T.FlagRespawnTime(), "same score does not extend the reset")
    s:assertHealthy()
  end)
end

local function classic(a, h)
  return { A = icon(a), H = icon(h) }
end

local function bar(a, h)
  return { leftBarValue = a, rightBarValue = h, leftBarMax = 3, shownState = 1 }
end

local function reset(s)
  s:event("CHAT_MSG_BG_SYSTEM_NEUTRAL", "The flags are now placed at their bases.")
end

local function chat(s)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Enemy captured the Alliance flag!")
end

t.test("score and chat in either order preserve the first deadline and learn one gap", function()
  for _, first in ipairs({ "score", "chat" }) do
    local score = classic(0, 0)
    local s, T = match("forever", score)
    local at = s.now
    local function point()
      score.H = icon(1)
      s:event("UPDATE_UI_WIDGET", { widgetID = 1892 })
    end
    local observed, learn = {}, T.LearnFlagRespawn
    T.LearnFlagRespawn = function(v) observed[#observed + 1] = v; learn(v) end
    if first == "score" then point() else chat(s) end
    s:advance(1.5)
    if first == "score" then chat(s) else point() end
    chat(s)
    t.close(s.ns.flagRespawnAt, at + 11, first .. " first")
    s:advance(11)
    reset(s)
    reset(s)
    t.equal(#observed, 1, "one sample")
    t.close(observed[1], 12.5, "earliest observation starts the sample")
    score.A = icon(1)
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.close(s.ns.flagRespawnAt, s.now + 11, "the next capture still works")
    s:assertHealthy()
  end
end)

t.test("a delayed score after a return does not retire the new carrier", function()
  local score = classic(0, 0)
  local s = match("forever", score)
  chat(s)
  s:advance(12)
  reset(s)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Enemy!")
  score.H = icon(1)
  s:event("UPDATE_ALL_UI_WIDGETS")
  t.equal(s.ns.flagRespawnAt, nil, "old point already announced")
  t.equal(s.ns.Flags.carriers.H.name, "Enemy", "new pickup")
  s:assertHealthy()
end)

t.test("a point retires stale tokens and resets the assault clock even with timers off", function()
  local score = classic(0, 0)
  local s, T = match("forever", score)
  local C, F = s.ns.Core, s.ns.Flags
  s.units.arena1 = s.units.nameplate1
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Enemy!")
  s:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "The Horde flag was picked up by Me!")
  s:advance(0.5)
  assert(C.obj.assaultStart and s:entry("Enemy").carrier and F.LastEnemyCarrier())
  C.SetFeature("timers", false)
  score.H = icon(1)
  s:event("UPDATE_UI_WIDGET", { widgetID = 1892 })
  local at = s.now
  C.SetFeature("timers", true)
  s:advance(1)
  t.equal(C.obj.assaultStart, nil, "assault clock")
  t.equal(next(F.carriers), nil, "no current carrier")
  t.equal(F.LastEnemyCarrier(), nil, "no stale sap call")
  t.equal(s:entry("Enemy").carrier, false, "retired arena token")
  t.close(s.ns.flagRespawnAt, at + T.FlagRespawnTime(), "timer on again")
  s:assertHealthy()
end)

t.test("a winning point ends the report before the match-complete event", function()
  for _, first in ipairs({ "score", "chat" }) do
    local score = classic(1, 2)
    local s = match("forever", score)
    if first == "chat" then chat(s) end
    score.H = icon(3)
    s:event("UPDATE_UI_WIDGET", { widgetID = 1892 })
    chat(s)
    t.equal(s.ns.flagRespawnAt, nil, "no reset for a win")
    t.equal(s.ns.Core.flagCapturedAt, nil, "no learning across the final score")
    s:event("PVP_MATCH_COMPLETE")
    s:leave()
    score.H = icon(0)
    s:join(1460, 489, "Warsong Gulch")
    t.equal(s.ns.flagRespawnAt, nil, "fresh baseline")
    score.H = icon(1)
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.equal(s.ns.flagRespawnAt, s.now + 11, "next match")
    s:assertHealthy()
  end
end)

t.test("only a witnessed single point counts after corrections and partial updates", function()
  local score = {}
  local s = match("forever", score)
  local hidden = { secret = true }
  for _, pair in ipairs({
    { icon(1), nil }, { icon(1), icon(0) }, { icon(0), icon(0) }, { icon(1), icon(1) },
    { icon(0), icon(0) }, { icon(0), icon(2) }, { icon(0), icon(0) },
    { hidden, icon(0) }, { icon(1), icon(0) },
    { { state = 0, text = "1/3" }, icon(0) }, { icon(2), icon(0) },
    { { state = 1, text = "2/4" }, icon(0) }, { icon(2), icon(1) },
    { icon(2), { state = hidden, text = "1/3" } }, { icon(2), icon(2) },
    { icon(1), icon(1) }, { icon(1), { state = 1, shownState = 0, text = "1/3" } },
    { icon(2), icon(1) }, { icon(2), { state = 1, text = hidden } },
    { icon(2), icon(2) }, { icon(1), icon(1) }, { icon(1), { state = 1, text = "1.5/3" } },
    { icon(1), icon(2) }, { icon(0), { state = 1, text = "0/0" } }, { icon(1), icon(1) },
  }) do
    score.A, score.H = pair[1], pair[2]
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.equal(s.ns.flagRespawnAt, nil, "baseline only")
  end
  score.H = { state = 2, text = "|Tfile:15:15|t |cffffffff2|r / 3" }
  s:event("UPDATE_ALL_UI_WIDGETS")
  t.equal(s.ns.flagRespawnAt, s.now + 11, "colored score with an icon")
  s:assertHealthy()
end)

t.test("unknown timings learn from one reset on Twin Peaks and retail Warsong", function()
  for _, client in ipairs({ "cata", "retail" }) do
    for _, twin in ipairs({ true, false }) do
      if twin or client == "retail" then
        local score = classic(0, 0)
        score.bar = bar(0, 0)
        local s, T = match(client, score, twin)
        t.equal(T.FlagRespawnTime(), nil, "no configured gap")
        score.H, score.bar = icon(1), bar(0, 1)
        s:event("UPDATE_UI_WIDGET", { widgetID = client == "cata" and 5412 or 2 })
        t.equal(s.ns.flagRespawnAt, nil, "no guessed countdown")
        t.equal(s.ns.Core.flagCapturedAt, s.now, "point recorded for learning")
        s:advance(12)
        reset(s)
        t.equal(T.FlagRespawnTime(), 12, "one real return")
        score.A, score.bar = icon(1), bar(1, 1)
        s:event("UPDATE_UI_WIDGET", { widgetID = client == "cata" and 5434 or 2 })
        t.equal(s.ns.flagRespawnAt, s.now + 12, "learned countdown")
        s:assertHealthy()
      end
    end
  end
end)

t.test("incomplete retail bars never bridge the missing observation", function()
  for _, field in ipairs({ "leftBarValue", "rightBarValue", "shownState", "leftBarMax", "rightBarMax" }) do
    local score = { bar = bar(0, 0) }
    local s, T = match("retail", score)
    T.LearnFlagRespawn(12)
    score.bar[field] = { secret = true }
    s:event("UPDATE_ALL_UI_WIDGETS")
    score.bar = bar(0, 1)
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.equal(s.ns.flagRespawnAt, nil, field)
    score.bar.rightBarMax = 4
    s:event("UPDATE_ALL_UI_WIDGETS")
    score.bar = bar(0, 2)
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.equal(s.ns.flagRespawnAt, nil, "inconsistent limits")
    s:assertHealthy()
  end
end)

t.test("unrelated widgets and non-flag maps do no flag reads", function()
  local score = classic(0, 0)
  local s, T = match("forever", score)
  local calls, read = 0, T.FlagScores
  T.FlagScores = function(ids) calls = calls + 1; return read(ids) end
  local info = { widgetID = 2 }
  for _ = 1, 1000 do s:event("UPDATE_UI_WIDGET", info) end
  s:event("UPDATE_UI_WIDGET", { secret = true })
  s:event("UPDATE_UI_WIDGET", { widgetID = { secret = true } })
  s:event("UPDATE_UI_WIDGET")
  s:advance(2)
  t.equal(calls, 0, "no unrelated reads or polling")
  s:event("UPDATE_ALL_UI_WIDGETS")
  t.equal(calls, 1, "one complete reading")
  s:event("PVP_MATCH_COMPLETE")
  s:event("UPDATE_ALL_UI_WIDGETS")
  s:leave()
  s:join(1461, 529, "Arathi Basin")
  s:event("UPDATE_UI_WIDGET", { widgetID = 1891 })
  s:event("UPDATE_ALL_UI_WIDGETS")
  t.equal(calls, 1, "only active flag games")
  s:assertHealthy()
end)

t.test("a Forever Ctrl-click shares the observed time once and preserves a draft", function()
  local score = classic(0, 0)
  local s, T = match("forever", score)
  s.chatLockdown, s.control = true, true
  s.env.ChatFrame_OpenChat("/w Friend incomplete")
  score.A = icon(1)
  s:event("UPDATE_UI_WIDGET", { widgetID = 1891 })
  s:advance(1)
  local row
  for _, r in ipairs(T.objWin.rows) do
    if r:IsVisible() and r.data and r.data.kind == "FLAG" then row = r end
  end
  assert(row, "missing flag timer row")
  s:click(row)
  t.equal(#s.chat, 1, "one report")
  t.equal(s.chat[1].channel, "INSTANCE_CHAT", "instance chat")
  t.equal(s.chat[1].text, "Flag respawns in 10s", "current value")
  reset(s)
  s:click(row)
  t.equal(#s.chat, 1, "no stale report")
  t.equal(s.chatDraft, "/w Friend incomplete", "existing draft")
  s:assertHealthy()
end)

t.test("a capture credited to the other team cannot be the delayed chat point", function()
  local score = classic(0, 0)
  local s = match("forever", score)
  chat(s)
  s:advance(12)
  reset(s)
  score.A = icon(1)
  s:event("UPDATE_UI_WIDGET", { widgetID = 1891 })
  t.equal(s.ns.flagRespawnAt, s.now + 11, "a different team scored")
  s:assertHealthy()
end)

t.test("an unavailable widget API never blocks announcements", function()
  for _, client in ipairs({ "forever", "cata" }) do
    local score = classic(0, 0)
    local s, T = match(client, score)
    local W = s.env.C_UIWidgetManager
    local read = W.GetIconAndTextWidgetVisualizationInfo
    W.GetIconAndTextWidgetVisualizationInfo = function() error("unavailable") end
    s:event("UPDATE_ALL_UI_WIDGETS")
    W.GetIconAndTextWidgetVisualizationInfo = nil
    s:event("UPDATE_ALL_UI_WIDGETS")
    s.env.C_UIWidgetManager = nil
    s:event("UPDATE_ALL_UI_WIDGETS")
    chat(s)
    local at = s.now + T.FlagRespawnTime()
    t.equal(s.ns.flagRespawnAt, at, "chat fallback")
    W.GetIconAndTextWidgetVisualizationInfo = read
    s.env.C_UIWidgetManager = W
    score.H = icon(1)
    s:advance(0.5)
    s:event("UPDATE_ALL_UI_WIDGETS")
    t.equal(s.ns.flagRespawnAt, at, "recovery keeps the current timer")
    s:assertHealthy()
  end
end)

t.test("a mid-match widget and a changed score limit do not count as a capture", function()
  local score = { bar = { leftBarValue = 0, rightBarValue = 0, leftBarMax = 0 } }
  local s, T = match("retail", score)
  T.LearnFlagRespawn(12)
  score.bar = bar(0, 1)
  s:event("UPDATE_UI_WIDGET", { widgetID = 2 })
  t.equal(s.ns.flagRespawnAt, nil, "first readable score")
  score.bar.rightBarValue, score.bar.leftBarMax = 2, 4
  s:event("UPDATE_UI_WIDGET", { widgetID = 2 })
  t.equal(s.ns.flagRespawnAt, nil, "changed maximum")
  score.bar.leftBarValue = 1
  s:event("UPDATE_UI_WIDGET", { widgetID = 2 })
  t.equal(s.ns.flagRespawnAt, s.now + 12, "single point with the same limit")
  s:assertHealthy()
end)

t.finish("Flag scores: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
