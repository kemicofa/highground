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

t.finish("Battleground forecast: " .. t.tests .. " tests")
