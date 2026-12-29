-- Run from addons/Highground with luajit tests/window_hooks_test.lua.
local t = dofile("../../tools/harness.lua")("window hooks")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("replacing or clearing a script drops earlier hooks for that script", function()
  local s, calls = new("forever", {}), {}
  local f = s.env.CreateFrame("Frame", nil, s.env.UIParent)
  local function record(name)
    return function() calls[#calls + 1] = name end
  end
  f:HookScript("OnHide", record("stale"))
  f:HookScript("OnShow", record("show"))
  f:SetScript("OnHide", record("hide"))
  f:HookScript("OnHide", record("after"))
  f:Hide(); f:Show()
  f:SetScript("OnHide", nil)
  f:Hide(); f:Show()
  t.equal(table.concat(calls, ","), "hide,after,show,show", "only current callbacks")
  s:assertHealthy()
end)

t.finish("Window hooks: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
