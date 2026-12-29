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

t.test("open name fields keep player input and localize the label, not the command", function()
  local s = new("retail")
  local ns = s.ns
  ns.Hub.Open("tools")
  local sent = {}
  s.env.SlashCmdList.HIGHGROUND = function(message) sent[#sent + 1] = message end
  for i, id in ipairs({ "bounty remove", "nearby track", "reputation report" }) do
    ns.Options.OpenCommand(ns.CommandCatalog.byId[id])
    local f = ns.Options.commandForm
    local field = f.fields[1]
    t.equal(field.input:GetText(), "target", "literal default")
    field.input:SetFocus()
    field.input:SetText("Éclair-Area 52")
    assert(ns.Localization.SetPreference(i == 2 and "esES" or "deDE"))
    t.equal(field.label:GetText(), ns.Locale:Get("bounties.commands.player_name_or_target.6b1bab"), "field label")
    t.equal(field.input:GetText(), "Éclair-Area 52", "authored text")
    assert(field.input:HasFocus() and field.input.focusLine:IsShown(), "draft still focused")
    t.equal(#sent, i - 1, "no automatic dispatch")
    f.apply:Click()
    t.equal(sent[i], id .. " Éclair-Area 52", "exact command")
    assert(not field.input:HasFocus() and not field.input.focusLine:IsShown(), "focus released")
    f.apply:Click()
    t.equal(#sent, i, "hidden apply ignored")
  end
  s:assertHealthy()
end)

t.test("validation and dynamic labels follow language while keys stay put", function()
  local s = new("cata")
  local ns = s.ns
  ns.Hub.Open("battlegrounds-commands")
  local row = ns.CommandCatalog.byId["points-value"]
  ns.Options.OpenCommand(row)
  local f = ns.Options.commandForm
  local sel, box = f.fields[1].select, f.fields[2].input
  assert(sel:SetValue("killPer"))
  box:SetText("NaN")
  f.apply:Click()
  local english = f.status:GetText()
  assert(english ~= "" and ns.Localization.SetPreference("frFR"))
  local _, problem = ns.CommandCatalog.Format(row, { "killPer", "NaN" })
  t.equal(f.status:GetText(), problem, "translated validation")
  assert(problem ~= english)
  t.equal(sel:GetValue(), "killPer", "key")
  t.equal(box:GetText(), "NaN", "invalid draft")
  box:SetText("17")
  t.equal(f.status:GetText(), "", "edit clears stale error")
  f.cancel:Click()
  f.apply:Click()
  assert(ns.Core.db.points.killPer ~= 17, "cancel stays cancelled")
  ns.Options.OpenCommand(ns.CommandCatalog.byId["nearby mark"])
  assert(sel:SetValue("help"))
  assert(ns.Localization.SetPreference("ruRU"))
  t.equal(sel:GetValue(), "help", "marker retained")
  t.equal(sel:GetText(), ns.Locale:Get("marks.type.help"), "refreshed selection")
  t.equal(#f.fields, 2, "one reused pair of controls")
  assert(not box:IsShown(), "unused field is hidden")
  s:assertHealthy()
end)

t.test("disappearing choices cannot dispatch a fallback or stale hidden input", function()
  local s = new("forever")
  local ns = s.ns
  ns.Hub.Open("tools")
  ns.Options.OpenCommand(ns.CommandCatalog.byId["nearby track"])
  local f = ns.Options.commandForm
  f.fields[1].input:SetText("help")
  f.cancel:Click()
  local row = ns.CommandCatalog.byId["nearby mark"]
  local choices = { "help", "enemies" }
  row.fields[1].choices = function() return choices end
  local sent
  s.env.SlashCmdList.HIGHGROUND = function(message) sent = message end
  ns.Options.OpenCommand(row)
  local select = f.fields[1].select
  t.equal(select:GetValue(), "help", "initial key")
  choices = { "enemies" }
  f.apply:Click()
  assert(f:IsVisible() and not sent)
  t.equal(select:GetValue(), nil, "no replacement")
  t.equal(select:GetText(), f.status:GetText(), "prompt instead of stale option")
  choices = { "help", "enemies" }
  f.apply:Click()
  assert(f:IsVisible() and not sent, "hidden text must not become a choice")
  assert(select:SetValue("enemies"))
  choices = nil
  f.apply:Click()
  assert(not select:IsEnabled() and not f.apply:IsEnabled(), "empty provider")
  assert(f:IsVisible() and not sent)
  choices = { "ganker" }
  assert(ns.Localization.SetPreference("frFR"))
  assert(select:IsEnabled() and f.apply:IsEnabled())
  t.equal(select:GetValue(), nil, "explicit choice still required")
  assert(select:SetValue("ganker"))
  f.apply:Click()
  t.equal(sent, "nearby mark ganker", "only selected replacement runs")
  s:assertHealthy()
end)

t.test("disabled owners cannot run from a stale dialog or refresh their choices", function()
  local s = new("retail")
  local ns = s.ns
  ns.Hub.Open("tools")
  local row = ns.CommandCatalog.byId["nearby mark"]
  ns.Options.OpenCommand(row)
  local f = ns.Options.commandForm
  local called = 0
  row.fields[1].choices = function() called = called + 1; return { "help" } end
  s.env.SlashCmdList.HIGHGROUND = function() error("disabled owner dispatched") end
  ns.Modules.byKey.nearby.active = false
  f.apply:Click()
  assert(not f:IsShown())
  t.equal(called, 0, "inactive field not evaluated")
  assert(ns.Localization.SetPreference("deDE"))
  t.equal(called, 0, "hidden form not rebuilt")
  s:assertHealthy()
end)

t.test("reused headers grow and shrink with localized text and font scale", function()
  local s = new("retail", {}, function(sim) dofile("../../tools/wowsim/geometry.lua")(sim) end)
  local ns = s.ns
  ns.Hub.Open("tools")
  ns.Core.SetFontScale(1.5)
  assert(ns.Localization.SetPreference("esES"))
  ns.Options.OpenCommand(ns.CommandCatalog.byId["weight reset"])
  local f = ns.Options.commandForm
  local tall = f.head:GetHeight()
  assert(tall >= f.title:GetStringHeight() and f.title:GetHeight() >= f.title:GetStringHeight(), "title fits")
  assert(ns.Localization.SetPreference("ruRU"))
  assert(f.apply:GetWidth() >= f.apply.label:GetUnboundedStringWidth() + 20, "confirmation button fits")
  assert(f:GetHeight() <= 600, "dialog fits")
  ns.Core.SetFontScale(1)
  assert(ns.Localization.SetPreference("enUS"))
  f.cancel:Click()
  ns.Options.OpenCommand(ns.CommandCatalog.byId["icon"])
  assert(f.head:GetHeight() < tall, "shorter header after reuse")
  s:assertHealthy()
end)

t.finish("Command forms: " .. t.tests .. " tests, " .. t.checks .. " checks")
