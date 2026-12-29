-- Run from addons/Highground with luajit tests/command_forms_test.lua.
local t = dofile("../../tools/harness.lua")("command forms")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("open confirmation dialogs follow language changes", function()
  local s = new("retail")
  local ns = s.ns
  ns.Hub.Open("tools")
  local row = ns.CommandCatalog.byId.clearerr
  ns.Options.OpenCommand(row)
  local f = ns.Options.commandForm
  assert(ns.Localization.SetPreference("frFR"))
  t.equal(f.title:GetText(), ns.CommandCatalog.Label(row), "localized form title")
  t.equal(f.note:GetText(), ns.CommandCatalog.Description(row) .. "\n\n" .. row.confirm, "localized warning")
  t.equal(f.apply:GetText(), ns.Locale:Get("highground.tools.confirm.04a212"), "confirm button stays explicit")
  s:assertHealthy()
end)

t.finish("Command forms: " .. t.tests .. " tests, " .. t.checks .. " checks")
