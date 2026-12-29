-- Run from addons/Highground with luajit tests/battleground_forecast_test.lua.
local t = dofile("../../tools/harness.lua")("battleground forecast")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function basin(client)
  local sim = new(client or "cata", {}, function(s, env)
    s.widgets, s.bars = {}, {}
    env.C_UIWidgetManager = {
      GetIconAndTextWidgetVisualizationInfo = function(id) return s.widgets[id] end,
      GetDoubleStatusBarWidgetVisualizationInfo = function(id) return s.bars[id] end,
      GetTopCenterWidgetSetID = function() return 1 end,
      GetAllWidgetsBySetID = function() return s.top end,
    }
  end)
  sim:enemy("Foe")
  sim:join(93, 529, "Arathi Basin")
  return sim, sim.ns.Timers
end

local function pair(sim, a, h)
  sim.widgets[1893], sim.widgets[1894] = { text = a }, { text = h }
  sim:event("UPDATE_UI_WIDGET", { widgetID = 1893 })
end

t.test("a stale team limit cannot announce a winner during a scoreboard transition", function()
  local sim, T = basin()
  pair(sim, "Bases: 3  Resources: 900/1500", "Bases: 2  Resources: 1000/1600")
  t.equal(T.Forecast(sim.now), nil, "wait for the same finish line")
  pair(sim, "Bases: 3  Resources: 900/1500", "Bases: 2  Resources: 1000/1500")
  t.equal(T.Forecast(sim.now).winner, "A", "predict as soon as the scoreboard agrees")
end)

local function ordinary(sim, a)
  pair(sim, "Bases: 3  Resources: " .. (a or 900) .. "/1500", "Bases: 2  Resources: 1000/1500")
end

t.test("finished, hidden, inconsistent and malformed scores leave no result to share", function()
  local sim, T = basin()
  ordinary(sim)
  sim:advance(0.5)
  assert(T.foreWin:IsShown(), "opening prediction")
  for _, a in ipairs({ "3 1500/1500", "3 1520/1500", "3 0/0", "3 -2/1500", "3 4.5/1500",
    "3 100/1.5", "4 100/1500", "3 999/999999999999999999999", "3 100/1500/1500" }) do
    pair(sim, a, "2 1000/1500")
    sim:advance(0.3)
    assert(not T.foreWin:IsShown(), a)
  end
  for _, hidden in ipairs({ 0, { secret = true } }) do
    ordinary(sim)
    sim.widgets[1894].shownState = hidden
    t.equal(T.Forecast(sim.now), nil, "only one visible team")
  end
  ordinary(sim)
  sim:advance(0.4)
  assert(T.foreWin:IsShown(), "both teams readable again")
  sim:assertHealthy()
end)

t.test("grouped scores keep the thousands, the count and the live maximum", function()
  local sim, T = basin("forever")
  for _, sep in ipairs({ ",", ".", "'", " ", "\194\160", "\226\128\175" }) do
    pair(sim, "|TIcon:16|t Bases: 3  Resources: |cffffffff1" .. sep .. "210|r / 1" .. sep .. "600",
      "|A:icon:12:12|a Bases: 2  Resources: 940/1" .. sep .. "600")
    local sc = T.Scores(sim.now)
    t.equal(sc.A.s, 1210, "grouped score")
    t.equal(sc.H.s, 940, "ungrouped score")
    t.equal(sc.max, 1600, "grouped finish line")
    t.equal(sc.n.A, 3, "base count is separate")
  end
end)

t.test("a partial or hidden double bar cannot mask a valid alternative", function()
  local sim, T = basin("retail")
  local bar = { leftBarValue = 810, rightBarValue = 720, leftBarMax = 1500 }
  sim.bars[1671] = bar
  sim:event("UPDATE_UI_WIDGET", { widgetID = 1671 })
  t.equal(T.Scores(sim.now).A.s, 810, "missing right maximum uses the shared one")
  for _, v in ipairs({ false, -1, 1501, math.huge, 0/0, 1.5, "12", { secret = true } }) do
    bar.rightBarValue = v
    T.ScoresChanged()
    t.equal(T.Scores(sim.now), nil, "unusable bar value")
  end
  bar.rightBarValue = 720
  for _, v in ipairs({ 1600, { secret = true } }) do
    bar.rightBarMax = v
    T.ScoresChanged()
    t.equal(T.Scores(sim.now), nil, "unusable right maximum")
  end
  bar.rightBarMax, bar.shownState = 1500, 0
  sim.bars[2074] = { leftBarValue = 0, rightBarValue = 40, leftBarMax = 1600, rightBarMax = 1600 }
  T.ScoresChanged()
  t.equal(T.Scores(sim.now).A.s, 0, "the second visible bar is valid at zero")
end)

t.test("the fallback widget set ignores duplicates and unrelated or unreadable progress", function()
  local sim, T = basin("retail")
  sim.top = { true, { widgetID = "abc" }, { secret = true }, { widgetID = 5 }, { widgetID = 3 },
    { widgetID = 1 }, { widgetID = 2 }, { widgetID = 3 }, { widgetID = 4 } }
  sim.widgets[1], sim.widgets[2] = { text = "1/2" }, { text = "3/6" }
  sim.widgets[3], sim.widgets[4] = { text = "3 420/1500" }, { text = "2 540/1500" }
  sim.widgets[5] = { text = "0/2" }
  sim:event("UPDATE_ALL_UI_WIDGETS")
  local sc = T.Scores(sim.now)
  t.equal(sc.A.s, 420, "use the matching resources in ID order")
  t.equal(sc.H.s, 540, "ignore a duplicate ID")
  sim.widgets[4], sim.widgets[5] = nil, nil
  T.ScoresChanged()
  t.equal(T.Scores(sim.now), nil, "one team and unrelated progress")
end)

t.test("bad rates cannot spoil the other team's valid samples or other modes", function()
  local sim, T = basin()
  ordinary(sim)
  local db, key = T.LearnedDB(), T.RulesKey()
  db.rates = true
  t.equal(T.Forecast(sim.now).winner, "A", "seed survives broken container")
  db.rates[key], db.rates.other = "broken", { [2] = 77 }
  t.equal(T.Forecast(sim.now).winner, "A", "seed survives broken map")
  db.rates[key] = { [2] = 1.25, stray = "ignored", [90] = true }
  for _, v in ipairs({ true, "3", {}, 0, -4, 1e-20, 1e20, 0/0 }) do
    db.rates[key][3] = v
    t.equal(T.Forecast(sim.now).winner, "A", "damaged sample removed")
    t.equal(db.rates[key][3], nil, "invalid rate retired")
  end
  t.equal(db.rates[key][2], 1.25, "other count intact")
  t.equal(db.rates.other[2], 77, "other mode intact")
end)

t.test("missing scores, long pauses, a new limit and a new match split the learned interval", function()
  local sim, T = basin()
  local function tick(a, d, limit)
    pair(sim, "3 " .. a .. "/" .. limit, "2 400/" .. limit)
    return T.Scores(sim.now + d)
  end
  for _, reason in ipairs({ "missing", "delay", "limit", "match", "rollback" }) do
    T.LearnedDB().rates = {}
    local limit, stamp = 1500, 3
    tick(10, 0, limit); tick(20, 1, limit); tick(30, 2, limit)
    if reason == "missing" then
      sim.widgets = {}
      T.ScoresChanged()
      T.Scores(sim.now + 2.5)
    elseif reason == "delay" then stamp = 80
    elseif reason == "limit" then limit = 1600
    elseif reason == "match" then sim.ns.MatchSerial = (sim.ns.MatchSerial or 0) + 1
    else stamp = 0 end
    tick(40, stamp, limit)
    local rates = T.LearnedDB().rates[T.RulesKey()]
    t.equal(rates[3], nil, reason .. " breaks the uninterrupted observation")
    tick(50, stamp + 5, limit); tick(60, stamp + 10, limit); tick(70, stamp + 15, limit)
    t.equal(rates[3], 2, reason .. " allows new steady ticks to train")
  end
end)

local function node(T, id, owner, attacker, at)
  T.nodes[id] = { owner = owner, assault = attacker, hasGraveyard = true, capEnd = at }
end

t.test("captures cannot be counted twice or turn a neutral assault into a defense", function()
  local sim, T = basin()
  node(T, "Mine", "A")
  node(T, "Farm", "H")
  node(T, "Stables", "A", "H", sim.now + 5)
  node(T, "Mill", nil, "H", sim.now + 10)
  node(T, "Smith", "A")
  pair(sim, "3 900/1500", "1 1080/1500")
  local sc = T.Scores(sim.now)
  t.equal(sc.n.A, 2, "stale third base on the scoreboard is contested")
  local m = T.Forecast(sim.now)
  t.equal(m.winner, "H", "three scoring bases after both captures")
  t.equal(m.heldWinner, "A", "Stables defended, but the neutral capture lands")
  pair(sim, "2 900/1500", "1 1150/1500")
  m = T.Forecast(sim.now)
  t.equal(m.heldWinner, "H", "the neutral capture still wins against a defense")
  assert(m.heldLeft > m.left, "the defender delays the loss")
end)

t.test("the target must beat all remaining bases, even when some are still contested", function()
  local sim, T = basin()
  node(T, "Mine", "A")
  node(T, "Farm", "H")
  node(T, "Stables", nil, "A", sim.now + 2)
  node(T, "Mill", nil, "A", sim.now + 2)
  node(T, "Smith", nil, "A", sim.now + 5)
  pair(sim, "1 1000/1500", "1 1000/1500")
  local m = T.Forecast(sim.now)
  t.equal(m.needTeam, "H", "Horde trails after the captures")
  t.equal(m.need, 3, "two bases cannot beat three")
  t.equal(m.heldWinner, nil, "no defender yet")
end)

t.test("the panel, tooltip and sample chat use the same local base or tower objective", function()
  local sim = new("cata")
  local T, Locale = sim.ns.Timers, sim.ns.Localization
  sim:command("bg test")
  sim:advance(0.5)
  local b = T.foreWin.block
  t.equal(b.time:GetText(), "5:12", "three scoring bases")
  t.equal(b.heldTime:GetText(), "2:36", "defending doubles income")
  local m = b.data
  local function line(noun, count, text)
    m.noun, m.need = noun, count
    T.ShowForecast(m)
    assert(b.need:GetText():find(text, 1, true), b.need:GetText())
    b.scripts.OnEnter(b)
    local tip = table.concat(sim.env.GameTooltip.lines, " ")
    assert(tip:find(b.need:GetText(), 1, true), tip)
    b.scripts.OnLeave(b)
    sim.shift = true
    b:GetScript("PreClick")(b, "LeftButton", false)
    b:GetScript("PostClick")(b, "LeftButton", false)
    sim.shift = false
    assert(T.sampleShared:find(b.need:GetText(), 1, true), T.sampleShared)
    t.equal(#sim.chat, 0, "sample stays local")
  end
  line("base", 4, "4 bases")
  assert(Locale.SetPreference("deDE"))
  line("base", 4, "4 Basen")
  line("tower", 4, "4 Türme")
  line("tower", 1, "1 Turm")
  line("base", 1, "1 Basis")
  assert(Locale.SetPreference("enUS"))
  line("base", 1, "1 base")
  sim:command("bg test stop")
  assert(not T.foreWin:IsShown(), "forecast closed")
  sim:assertHealthy()
end)

t.test("stable forecasts do not rewrite labels and a changed winner refreshes the defense line", function()
  local sim, T = basin()
  local m = { winner = "A", left = 300, frac = 0.6, A = 900, H = 800, max = 1500,
    need = 3, needTeam = "H", noun = "base", heldWinner = "A", heldLeft = 250 }
  T.ShowForecast(m)
  local b, writes = T.foreWin.block, 0
  for _, label in ipairs({ b.winner, b.need, b.held, b.time, b.heldTime }) do
    local set = label.SetText
    label.SetText = function(self, text) writes = writes + 1; set(self, text) end
  end
  for i = 1, 60 do T.ShowForecast(m) end
  t.equal(writes, 0, "no repeated label writes")
  m.winner, m.need, m.needTeam = "H", nil, nil
  T.ShowForecast(m)
  t.equal(b.held:GetText(), "If defended: Alliance wins", "new winner against the same defense")
  t.equal(b.need:GetText(), "", "the old goal has gone")
  m.heldWinner, m.heldLeft = nil, nil
  T.ShowForecast(m)
  t.equal(b.heldTime:GetText(), "", "the old defense clock has gone")
end)

t.test("restarting timers on the same map does not reuse the previous score", function()
  local sim, T = basin()
  ordinary(sim)
  t.equal(T.Scores(sim.now).A.s, 900, "first reading")
  T.Reset(nil)
  sim.widgets[1893].text = "Bases: 3  Resources: 920/1500"
  T.Reset(93)
  t.equal(T.Scores(sim.now).A.s, 920, "fresh reading in the same second")
end)

t.finish("Battleground forecast: " .. t.tests .. " tests")
