-- Run from addons/Highground with luajit tests/module_switches_test.lua.
local t = dofile("../../tools/harness.lua")("module switches")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local F = dofile("tests/modules/fixture.lua")

t.test("missing enable support must never dispatch the opposite change", function()
  for _, legacy in ipairs({ false, true }) do
    local s = new("retail", nil, F.configure({ nearby = true }, legacy))
    local api = legacy and s.env or s.env.C_AddOns
    api.EnableAddOn = nil
    local ok, problem = s.ns.Modules.SetEnabled("nearby", true)
    assert(not ok and problem, "report unavailable controls")
    t.equal(#s.moduleWrites, 0, "no native writes")
    s:assertHealthy()
  end
end)

t.finish("Module switches: " .. t.tests .. " tests")
