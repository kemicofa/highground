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

t.finish("Teammate pressure: " .. t.tests .. " tests")
