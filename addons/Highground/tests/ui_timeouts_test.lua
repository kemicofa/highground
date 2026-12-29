-- Run from addons/Highground with luajit tests/ui_timeouts_test.lua.
local t = dofile("../../tools/harness.lua")("timed controls")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("a refused timeout never leaves a destructive action armed", function()
  local s, deleted = new("retail", {}), 0
  local b = s.ns.Kit.ConfirmButton(s.env.UIParent, "Delete", {
    timeout = 5, onConfirm = function() deleted = deleted + 1 end,
  })
  s.env.C_Timer.After = function() return false end
  s.env.C_Timer.NewTimer = nil
  b:Click()
  assert(b:IsArmed(), "the first click asks for confirmation")
  s:advance(5.1)
  b:Click()
  t.equal(deleted, 0, "the late click must request fresh confirmation")
  assert(b:IsArmed())
  s:assertHealthy()
end)

t.finish("Timed controls: " .. t.tests .. " tests, " .. t.failures .. " failures")
