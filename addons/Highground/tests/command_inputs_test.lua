-- Run from addons/Highground with luajit tests/command_inputs_test.lua.
local t = dofile("../../tools/harness.lua")("command inputs")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local commands = dofile("tests/support/commands.lua")
local run, has, equal = commands.run, commands.has, t.equal

local function usage(sim, input, id)
  local text = run(sim, input)
  local syntax = sim.ns.CommandCatalog.byId[id][1]
  assert(has(text, syntax), input .. " needs " .. syntax .. " in " .. text)
end

local function unexpected()
  error("an invalid command should not reach this action")
end

for _, client in ipairs({ "forever", "cata", "retail" }) do
  t.test(client .. " matches full command words and keeps the most specific owner", function()
    local sim = new(client)
    local C = sim.ns.CommandCatalog
    for path, row in pairs(C.byCommand) do
      if path ~= "" then
        local input = "  " .. path:upper():gsub(" ", " \t ") .. "  Two Words-Realm "
        local owner, found = C.Resolve(input)
        equal(found, row, "command or alias " .. path)
        equal(owner, C.owners[path], "owner for " .. path)
      end
    end
    equal(C.Owner("nearby nonsense"), "nearby", "unknown mode still needs its module")
    equal(C.Row("weight resetAll"), C.byId.weight, "partial words do not select a destructive action")
    equal(C.Row(""), nil, "empty input has no subcommand")
    equal(C.Row("unknown"), nil, "unknown command")
    sim:assertHealthy()
  end)

  t.test(client .. " ignores extra input after switches, resets and previews", function()
    local sim = new(client)
    local ns, db = sim.ns, sim.ns.Core.db
    local point = { "TOPLEFT", 123, 32 }
    ns.Core.pos.point = point
    local live, compact, sound = ns.Core.O("liveSort"), ns.Core.IsCompact(), ns.Core.On("sound")
    local unrated, locked = ns.Core.SizeEnabled("unrated"), ns.PanelControls.Locked()
    ns.Util.ClearErrors, ns.CharacterSettings.TogglePreview = unexpected, unexpected
    for _, action in ipairs({ "clearerr", "lock", "unlock", "live", "sound", "compact", "reset", "go", "sniper test" }) do
      usage(sim, action .. " extra", action)
    end
    if ns.Caps.rated then usage(sim, "all off", "all") end
    usage(sim, "sizes preview extra", "sizes")
    equal(ns.Core.pos.point, point, "saved position")
    equal(ns.Core.O("liveSort"), live, "live sorting")
    equal(ns.Core.IsCompact(), compact, "layout")
    equal(ns.Core.On("sound"), sound, "sound")
    equal(ns.Core.SizeEnabled("unrated"), unrated, "participation")
    equal(ns.PanelControls.Locked(), locked, "lock")
    assert(not ns.Core.sniperTest.on, "no marker sample")
    if client == "cata" then
      local pressure = db.pressure
      run(sim, "pressure " .. (pressure and "off" or "on") .. " extra")
      run(sim, "pressure test extra")
      equal(db.pressure, pressure, "pressure setting")
      assert(not ns.PressurePreviewActive(), "no pressure sample")
    end
    sim:assertHealthy()
  end)

  t.test(client .. " mistaken commands never send messages, play alerts or write game settings", function()
    local sim = new(client)
    local ns = sim.ns
    ns.Options.Profiles.Chat.ToChat = unexpected
    ns.WorldMarks.Here, ns.WorldMarks.Clear = unexpected, unexpected
    ns.Nameplates.Set, ns.Alerts.Play = unexpected, unexpected
    local before = #sim.sent
    for _, input in ipairs({ "profile share general extra", "nearby mark help extra", "nearby mark clear extra",
      "nameplates friends on extra", "nameplates all off extra", "nameplates range 35 extra" }) do
      assert(has(run(sim, input), "/hg "), input .. " explains how to retry")
    end
    ns.Alerts.SetMode("critical")
    local sound = ns.Alerts.Sound("capture")
    run(sim, "alerts preset quiet maybe")
    run(sim, "alerts sound capture ping extra")
    equal(ns.Alerts.Preset(ns.Alerts.Settings()), "critical", "preset")
    equal(ns.Alerts.Sound("capture"), sound, "chosen sound")
    equal(#sim.sent, before, "no extra chat or addon messages")
    local auto = ns.Core.On("teamIconAuto")
    usage(sim, "icons auto" .. (auto and "off" or "on"), "icons")
    equal(ns.Core.On("teamIconAuto"), auto, "word boundary required")
    sim:assertHealthy()
  end)

  t.test(client .. " finite numbers only, including exponent overflow", function()
    local sim = new(client)
    local ns, db = sim.ns, sim.ns.Core.db
    ns.Nameplates.Set, ns.SetUIScale, ns.SetBgAlpha = unexpected, unexpected, unexpected
    ns.Core.SetRows, ns.Core.SetSniperNumber, ns.Core.SetTuning = unexpected, unexpected, unexpected
    for _, value in ipairs({ "NaN", "inf", "-inf", "1e9999", "-1e9999" }) do
      for _, id in ipairs({ "rows", "exec", "scale", "opacity", "nameplates range" }) do
        usage(sim, id .. " " .. value, id)
      end
      for _, action in ipairs({ "sniper x", "sniper y", "sniper size", "sniper padding", "weight range", "points killPer" }) do
        assert(has(run(sim, action .. " " .. value), "/hg "), action .. " rejects " .. value)
      end
      assert(not ns.CommandCatalog.Format(ns.CommandCatalog.byId["pressure count"], { value }), "form rejects " .. value)
    end
    equal(db.points.killPer, nil, "no invalid points")
    sim:assertHealthy()
  end)

  t.test(client .. " game settings report rejected changes and read back silent success", function()
    local sim = new(client)
    local ns, api = sim.ns, sim.env.C_CVar
    local refused = ns.Locale:Get("highground.nameplates.refused")
    ns.Hub.Open("battlegrounds-settings")
    local page = ns.Options.byKey["battlegrounds-settings"]
    local range, all = page.nameplateRange, page.nameplateToggles[1]
    local write = api.SetCVar
    local written = 0
    api.SetCVar = function() written = written + 1; return false end
    for _, text in ipairs({ "NaN", "1e9999", "-inf" }) do
      range.box:SetText(text)
      range.box.scripts.OnEnterPressed(range.box)
      equal(range.box:GetText(), "45", "restore the current range")
    end
    equal(written, 0, "no invalid numbers reach game settings")
    assert(has(run(sim, "nameplates friends on"), refused), "rejected command")
    all.scripts.OnClick(all)
    equal(all:GetChecked(), false, "refused switch reverts")
    assert(has(sim.messages[#sim.messages], refused), "rejected checkbox")
    range.plus.scripts.OnClick(range.plus)
    equal(range.box:GetText(), "45", "refused range reverts")
    assert(has(sim.messages[#sim.messages], refused), "rejected stepper")
    api.SetCVar = function(name, value) write(name, value) end
    run(sim, "nameplates all on")
    equal(all:GetChecked(), true, "some clients return no success flag")
    api.SetCVar = function() end
    assert(has(run(sim, "nameplates all off"), refused), "unchanged switch with no success flag")
    sim.cvars.nameplateMaxDistance = "inf"
    sim.cvars.nameplateShowAll = { secret = true }
    page.RefreshBehavior()
    equal(range.box:GetText(), "", "unreadable range")
    equal(all.enabled, false, "unreadable switch")
    sim:assertHealthy()
  end)
end

t.test("the scale box accepts one trailing percent sign and keeps the previous value on failure", function()
  local sim = new("cata")
  local ns, options = sim.ns, sim.ns.Options
  local original, box = options.Stepper
  options.Stepper = function(...)
    local frame = original(...)
    box = box or frame.box
    return frame
  end
  ns.Hub.Open("general")
  options.Stepper = original
  local function input(text)
    box:SetText(text)
    box.scripts.OnEnterPressed(box)
  end
  input("115% ")
  equal(ns.Core.db.scale, 1.15, "valid percent")
  for _, text in ipairs({ "1%20", "90%%", "1e9999", "NaN" }) do
    input(text)
    equal(ns.Core.db.scale, 1.15, "unchanged after " .. text)
    equal(box:GetText(), "115%", "restored input")
  end
  local alpha = ns.Core.BgAlpha()
  assert(not ns.SetBgAlpha(math.huge), "the opacity control also rejects infinity")
  equal(ns.Core.BgAlpha(), alpha, "opacity")
  sim:assertHealthy()
end)

t.test("command forms validate only once and stay open when a field is invalid", function()
  local sim = new("cata")
  local ns = sim.ns
  local options, catalog = ns.Options, ns.CommandCatalog
  ns.Hub.Open("battlegrounds-commands")
  local count, original = 0, catalog.Format
  catalog.Format = function(...)
    count = count + 1
    return original(...)
  end
  options.OpenCommand(catalog.byId["points-value"])
  local form = options.commandForm
  form.fields[1].select:SetValue("killPer", true)
  form.fields[2].input:SetText("NaN")
  form.apply.scripts.OnClick(form.apply)
  assert(form:IsShown() and form.status:GetText() ~= "", "invalid field stays editable")
  equal(count, 1, "one validation on failure")
  form.fields[2].input:SetText("7")
  form.apply.scripts.OnClick(form.apply)
  assert(not form:IsShown(), "a valid input closes the form")
  equal(count, 2, "one validation on acceptance")
  equal(ns.Core.db.points.killPer, 7, "the validated action ran")
  sim:assertHealthy()
end)

t.finish("Command inputs: " .. t.tests .. " tests")
