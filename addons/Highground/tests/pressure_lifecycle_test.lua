local t = dofile("../../tools/harness.lua")("teammate pressure")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function Watching(s)
  for _, frame in ipairs(s.frames) do
    if frame.events.UNIT_TARGET then return true end
  end
  return false
end

t.test("Cata watches enemy targets only while teammate shields are in use", function()
  local s = new("cata", { pressure = true })
  t.equal(Watching(s), false, "no target monitoring in the open world")
  s:join()
  t.equal(Watching(s), true, "tracking in a battleground")
  s:command("pressure off")
  t.equal(Watching(s), false, "switch releases hot events at once")
  s:command("pressure on")
  t.equal(Watching(s), true, "command restores tracking")
  s:leave()
  t.equal(Watching(s), false, "leaving retires the listener")
  s:assertHealthy()
end)

local function Ticking(s)
  for _, ticker in ipairs(s.ns.PvPEvents.tickers) do
    if ticker.stage == "pressure" then return ticker.handle.running end
  end
  return false
end

t.test("the settings switch stops samples and follows slash changes", function()
  local s = new("cata", { pressure = false })
  local ns = s.ns
  ns.Hub.Open("battlegrounds-settings")
  local switch
  for _, box in ipairs(ns.Options.featureBoxes) do
    if box.key == "pressure" then switch = box end
  end
  assert(switch and switch:IsVisible())
  s:command("pressure test")
  t.equal(ns.PressurePreviewActive(), true, "sample works even with live shields off")
  t.equal(Ticking(s), true, "sample follows the current target")
  t.equal(Watching(s), false, "sample needs no enemy events")
  switch:SetChecked(true)
  t.equal(ns.PressurePreviewActive(), false, "switch closes the sample")
  t.equal(Ticking(s), false, "no live scan in the open world")
  s:join()
  t.equal(Watching(s), true, "switch persists into the match")
  s:event("UNIT_TARGET", "nameplate1")
  s:event("UNIT_TARGET", "nameplate1")
  switch:SetChecked(false)
  t.equal(Watching(s), false, "switch stops the listener")
  t.equal(Ticking(s), false, "switch stops the ticker")
  s:advance(1)
  t.equal(Ticking(s), false, "no delayed restart")
  s:command("pressure on")
  t.equal(switch:GetChecked(), true, "command updates the real switch")
  t.equal(Ticking(s), true, "command starts the ticker")
  s:assertHealthy()
end)

t.test("stopping previews and changing zones retire sample work", function()
  local s = new("cata", { pressure = true })
  t.equal(Ticking(s), false, "world starts idle")
  s:command("pressure test")
  s:advance(0.5)
  t.equal(Ticking(s), true, "sample stays active")
  s:command("test stop")
  t.equal(Ticking(s), false, "stop all retires the standalone sample")
  s:command("test")
  t.equal(s.ns.PressurePreviewActive(), true, "included in all previews")
  s:command("test stop")
  t.equal(Ticking(s), false, "stopping the group also stops the sample")
  s:command("pressure test")
  s:joinArena()
  t.equal(s.ns.PressurePreviewActive(), false, "entering a match cancels the sample")
  t.equal(Watching(s), false, "no battleground shields in arenas")
  t.equal(Ticking(s), false, "no arena scan")
  s:leave()
  s:join()
  t.equal(Ticking(s), true, "entering a battleground starts real scans")
  s:leave()
  t.equal(Ticking(s), false, "leaving stops the scans")
  s:assertHealthy()
end)

t.test("victory and the final scoreboard stop work before leaving the map", function()
  local s = new("cata", { pressure = true })
  for _, event in ipairs({ "PVP_MATCH_COMPLETE", "UPDATE_BATTLEFIELD_SCORE" }) do
    s:join()
    t.equal(Ticking(s), true, "fresh match starts scans")
    t.equal(Watching(s), true, "fresh match starts listening")
    s:event("UNIT_TARGET", "nameplate1")
    s:event("UNIT_TARGET", "nameplate1")
    if event == "UPDATE_BATTLEFIELD_SCORE" then s.matchComplete = true end
    s:event(event)
    t.equal(Watching(s), false, "victory stops listening immediately")
    t.equal(Ticking(s), false, "victory stops scanning immediately")
    s:advance(60)
    t.equal(Ticking(s), false, "late work and the settings poll cannot restart scans")
  end
  s:assertHealthy()
end)

t.finish("Teammate pressure: " .. t.tests .. " tests")
