-- Run from addons/Highground with luajit tests/macro_imports_test.lua.
local t = dofile("../../tools/harness.lua")("macro import")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function click(b)
  assert(b and b:IsVisible() and b.enabled ~= false, "action unavailable")
  b.scripts.OnClick(b)
end

local function review(sim, list, target)
  sim:command("macros import")
  local S = sim.ns.Macros.Share
  S.window.box:SetText(S.Encode(list))
  click(S.window.actions[target or "asExported"])
  return S, S.review
end

t.test("retry a partial import without trying to recreate a completed rename", function()
  local sim = new("forever")
  local M = sim.ns.Macros
  local S, r = review(sim, {
    { name = "Skip", body = "/sit" },
    { name = "First", body = "/stand" },
    { name = "Second", body = "/sit" },
  })
  click(r.actions[1])
  r:Select(2)
  click(r.actions[3])
  S.rename.box:SetText("Changed")
  click(S.rename.actions.save)
  local calls, save = {}, M.Save
  M.Save = function(name, ...)
    calls[name] = (calls[name] or 0) + 1
    if name == "Second" and calls[name] == 1 then return false, "client declined" end
    return save(name, ...)
  end
  click(r.actions[4])
  t.equal(#sim.macros, 1, "first attempt")
  assert(r:IsShown() and r.status.text:find("Second", 1, true))
  click(r.actions[4])
  t.equal(#sim.macros, 2, "retry completes the import")
  t.equal(calls.Changed, 1, "successful rename was not repeated")
  t.equal(calls.Second, 2, "retried the failure")
  t.equal(calls.Skip, nil, "skipped macro untouched")
  t.equal(#M.Backups.All(), 2, "one backup per successful save")
  assert(not r:IsShown())
  sim:assertHealthy()
end)

t.finish("Macro import: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
