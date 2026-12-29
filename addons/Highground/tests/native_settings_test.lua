-- Run from addons/Highground with luajit tests/native_settings_test.lua.
local t = dofile("../../tools/harness.lua")("native settings")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("a late Blizzard panel gets its profiles page back before opening", function()
  local sim = new("forever", {}, function(_, env)
    env.Settings = {
      RegisterCanvasLayoutCategory = function() return { GetID = function() return 7 end } end,
      RegisterCanvasLayoutSubcategory = function() return { GetID = function() return 8 end } end,
      RegisterAddOnCategory = function() end,
      OpenToCategory = function(id)
        t.equal(id, 7, "root category")
        env.SettingsPanel:Show()
      end,
    }
  end)
  local hub, options = sim.ns.Hub, sim.ns.Options
  local original = options.panel:GetParent()
  sim:command("config profiles")
  t.equal(options.panel:GetParent(), hub.content, "borrowed by Highground")
  sim.env.SettingsPanel = sim.env.CreateFrame("Frame", nil, sim.env.UIParent)
  sim.env.SettingsPanel:Hide()
  sim:command("config blizzard")
  assert(sim.env.SettingsPanel:IsShown(), "game settings opened")
  t.equal(options.panel:GetParent(), original, "returned to the game")
  assert(not hub.win:IsShown())
  sim:assertHealthy()
end)

t.finish("Native settings: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
