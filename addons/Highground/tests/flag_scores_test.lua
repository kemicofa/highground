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

t.finish("Flag scores: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
