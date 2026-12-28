local test, newClient, equal = ...
-- Exercise the existing full-feature setup; fresh installs are covered by onboarding.
local function new(client, saved, configure) return newClient(client, saved or {}, configure) end

local function anchor(frame)
  local p = frame.points[#frame.points]
  return p and p[2]
end

test("each battleground window scales on its own, times the overall battleground scale", function()
  local sim = new("cata")
  sim:command("arena test")
  sim:enemy("Alpha")
  sim:join()
  sim:poi(36)
  sim:poi(37)
  sim:advance(1)
  assert(not sim.ns.Arena.preview, "entering a battleground retires the arena sample")
  local core, env, T = sim.ns.Core, sim.env, sim.ns.Timers
  T.ForecastWindow()
  sim.ns.Flags.BuildFlags()
  core.SetFeature("quickCalls", true)
  sim.ns.QuickCalls.Update()
  local own = { timersPoint = "timers", basesPoint = "bases", forecastPoint = "forecast", flagsPoint = "flags",
    quickCallsPoint = "quickCalls", arenaPoint = "arena", nearbyPoint = "nearby" }
  local sizes = { main = 1.1, timers = 0.8, bases = 1.2, forecast = 0.9, flags = 1.3, quickCalls = 0.7, arena = 1.5, nearby = 0.6 }
  for panel, v in pairs(sizes) do core.SetPanelScale(panel, v) end
  core.SetPanelScale("battlegrounds", 1.5)
  local master, seen = env.HighgroundDB.scale, {}
  local function near(a, b, why) assert(math.abs(a - b) < 1e-9, why .. ": expected " .. b .. ", got " .. a) end
  near(env.HighgroundFrame:GetScale(), master * 1.1 * 1.5, "main panel")
  for _, w in ipairs(T.windows) do
    local panel = assert(own[w.key], "unknown window " .. tostring(w.key))
    seen[panel] = true
    local overall = (panel == "arena" or panel == "nearby") and 1 or 1.5
    near(w:GetScale(), master * sizes[panel] * overall, panel)
  end
  for _, panel in ipairs({ "timers", "bases", "forecast", "flags", "quickCalls", "arena" }) do
    assert(seen[panel], panel .. " window checked")
  end
  core.SetPanelScale("battlegrounds", 1)
  near(env.HighgroundBasesFrame:GetScale(), master * 1.2, "overall back to 100%")
  sim:assertHealthy()
end)

test("compact layout slims the panels and docks battleground windows under the main panel", function()
  local sim = new("cata")
  sim:enemy("Alpha")
  sim:join()
  sim:poi(36)
  sim:poi(37) -- an assault opens the objectives window
  sim:advance(1)
  local core, env = sim.ns.Core, sim.env
  equal(core.rows[1]:GetHeight(), 36, "normal two-line rows")
  equal(env.HighgroundFrame:GetWidth(), 320, "normal width")
  assert(anchor(env.HighgroundBasesFrame) == env.UIParent, "windows placed on their own")

  sim:command("compact on")
  sim:advance(1)
  equal(env.HighgroundDB.compact, true, "saved")
  equal(core.rows[1]:GetHeight(), 25, "compact bars keep the name above the health track")
  equal(env.HighgroundFrame:GetWidth(), 250, "slim width")
  equal(env.HighgroundBasesFrame:GetWidth(), 250, "docked windows share the width")
  equal(core.head.footer:IsShown(), false, "no footer")
  equal(core.hero.detail:IsShown(), false, "one-line hero")
  local below = anchor(env.HighgroundBasesFrame)
  assert(below == env.HighgroundFrame or below == env.HighgroundTimersFrame, "objectives docked into the column")
  assert(anchor(env.HighgroundTimersFrame) == env.HighgroundFrame, "resurrection window hangs under the main panel")

  -- Dragging a docked window moves the column and saves the main position.
  env.HighgroundFrame.points = { { "TOPLEFT", env.UIParent, "TOPLEFT", 40, -60 } }
  env.HighgroundBasesFrame.scripts.OnDragStart(env.HighgroundBasesFrame)
  env.HighgroundBasesFrame.scripts.OnDragStop(env.HighgroundBasesFrame)
  equal(env.HighgroundCharDB.point[3], 40, "column position saved from the main panel")
  assert(anchor(env.HighgroundBasesFrame) ~= env.UIParent, "window stays docked after the drag")

  -- Toggling in combat waits for combat to end (protected panels).
  sim:setCombat(true)
  sim:command("compact off")
  sim:advance(1)
  equal(core.rows[1]:GetHeight(), 25, "unchanged during combat")
  sim:setCombat(false)
  sim:advance(1)
  equal(core.rows[1]:GetHeight(), 36, "normal rows after combat")
  equal(env.HighgroundFrame:GetWidth(), 320, "normal width after combat")
  assert(anchor(env.HighgroundBasesFrame) == env.UIParent, "windows undocked to their own spots")
end)

test("background opacity applies to every panel surface and is saved", function()
  local sim = new("cata")
  sim:join()
  local core = sim.ns.Core
  core.SetPanelTransparency(false)
  equal(core.surfaces[1]:GetAlpha(), 1, "stable reading surface by default")
  sim:command("opacity 20")
  equal(sim.env.HighgroundDB.bgAlpha, 0.2, "saved")
  for _, t in ipairs(core.surfaces) do
    equal(t:GetAlpha(), 0.2 * (t.wbSurfaceAlpha or 1), "surface preserves row state with the opacity setting")
  end
  sim:command("opacity 500")
  equal(sim.env.HighgroundDB.bgAlpha, 1, "clamped")
end)

test("compact Warsong Gulch docks the flag carriers under the main panel", function()
  local sim = new("cata")
  sim:enemy("Alpha")
  sim:command("compact on")
  sim:join(1460, 489, "Warsong Gulch")
  sim:advance(1)
  local env = sim.env
  assert(env.HighgroundFlagsFrame and env.HighgroundFlagsFrame:IsShown(), "flag window shown")
  assert(anchor(env.HighgroundFlagsFrame) == env.HighgroundFrame, "flags hang under the main panel")
  assert(anchor(env.HighgroundTimersFrame) == env.HighgroundFlagsFrame, "resurrection timers under the flags")
  equal(sim.ns.Flags.frows[1]:GetHeight(), 48, "compact carriers keep health separate from text")
end)

test("appearance settings restyle panels, rows and windows", function()
  local sim = new("cata")
  sim:command("arena test")
  sim:enemy("Alpha")
  sim:join()
  sim:advance(1)
  local core, env = sim.ns.Core, sim.env
  local row = core.rows[1]
  assert(env.HighgroundFrame.backdrop and env.HighgroundFrame.backdrop.edgeSize == 1, "framed by default")

  sim:command("lock")
  core.SetFrameless(true)
  equal(env.HighgroundFrame.backdrop, nil, "frameless drops the panel fill and border")
  equal(core.head.title:GetAlpha(), 0, "frameless hides the title bar")
  equal(core.head.footer:IsShown(), false, "frameless hides the footer")
  equal(env.HighgroundDB.style.frameless, true, "saved")
  core.SetFrameless(false)
  equal(core.head.title:GetAlpha(), 1, "title bar returns")

  core.SetBorderSize(3)
  equal(env.HighgroundFrame.backdrop.edgeSize, 3, "border size applies")
  core.SetBorderSize(0)
  equal(env.HighgroundFrame.backdrop.edgeFile, nil, "no border at zero")

  core.SetMetric("row", 40, false)
  core.SetMetric("width", 400, false)
  equal(row:GetHeight(), 40, "row height applies")
  equal(env.HighgroundFrame:GetWidth(), 400, "panel width applies")
  core.SetElement("rank", false)
  core.SetElement("icon", false)
  equal(row.rank:IsShown(), false, "rank number hidden")
  equal(row.icon:IsShown(), false, "icon hidden")
  equal(row.name.points[1][2], 9, "name moves left into the freed space")

  core.SetStyleChoice("bar", "blizzard")
  equal(row.hp.barTexture, "Interface\\TargetingFrame\\UI-StatusBar", "bar texture applies to rows")

  assert(not sim.ns.Arena.preview and not env.HighgroundArenaFrame:IsShown())
  core.SetPanelScale("arena", 1.5)
  equal(env.HighgroundArenaFrame:GetScale(), env.HighgroundDB.scale * 1.5, "arena panel scales on its own")
  equal(env.HighgroundFrame:GetScale(), env.HighgroundDB.scale, "main panel keeps the UI scale")
  equal(env.HighgroundArenaRow1.bar.barTexture, "Interface\\TargetingFrame\\UI-StatusBar", "arena bars follow the texture")

  -- In combat sizes wait; fonts and bars do not.
  sim:setCombat(true)
  core.SetMetric("row", 30, false)
  equal(row:GetHeight(), 40, "row height waits for combat to end")
  sim:setCombat(false)
  sim:advance(1)
  equal(row:GetHeight(), 36, "row height applies after combat with room for name and health")

  core.ResetStyle()
  equal(row:GetHeight(), 36, "reset restores the theme row height")
  equal(row.icon:IsShown(), true, "reset shows the icon again")
end)

test("arena and flag carrier rows show spec icons when the spec is known", function()
  local sim = new("cata")
  sim:command("arena test")
  local r = sim.env.HighgroundArenaRow1
  local core = sim.ns.Core
  local id = assert(core.specByName.ROGUE.Subtlety, "Subtlety known")
  equal(r.icon.texture, core.specInfo[id].icon, "preview rogue shows the Subtlety icon")
  assert(sim.env.HighgroundArenaRow3.icon.texture ~= nil, "every preview row has a spec icon")
end)

test("/hg bg test shows enemies at different health and mana", function()
  local sim = new("cata")
  sim:command("bg test")
  sim:advance(0.5)
  local core = sim.ns.Core
  local seen, low, oom, dead = {}, false, false, false
  for _, r in ipairs(core.rows) do
    local e = r.entry
    if e then
      seen[r.hp.value] = true
      if e.testHp and e.testHp > 0 and e.testHp <= sim.env.HighgroundDB.executePct then
        low = true
        equal(r.exec:GetAlpha(), 1, "execute outline on a low test enemy")
      end
      if e.manaPct then
        equal(r.mana:IsShown(), not e.dead, "mana bar on living mana users")
        equal(r.mana.value, e.manaPct, "mana bar shows the test value")
        oom = oom or e.manaPct < 0.05
      elseif not e.dead then
        equal(r.mana:IsShown(), false, "no mana bar without mana")
      end
      dead = dead or e.dead
    end
  end
  local values = 0
  for _ in pairs(seen) do values = values + 1 end
  assert(values >= 5, "test rows span several health values")
  assert(low and oom and dead, "test covers execute range, an empty healer and a dead enemy")
  core.SetElement("mana", false)
  sim:advance(0.5)
  for _, r in ipairs(core.rows) do equal(r.mana:IsShown(), false, "mana bar can be switched off") end
  sim:command("bg test")

  local retail = new("retail")
  retail:command("bg test")
  retail:advance(0.5)
  for _, r in ipairs(retail.ns.Core.rows) do
    equal(r.entry and r.entry.manaPct or nil, nil, "retail preview shows no enemy mana")
  end
end)

test("a seen enemy's mana fills the mana bar on Cata", function()
  local sim = new("cata")
  sim:enemy("Healer", { mana = 30000, maxMana = 100000 })
  sim:join()
  sim:advance(0.5)
  local r = sim.env.HighgroundRow1
  equal(r.mana:IsShown(), true, "mana bar shown")
  equal(r.mana.value, 0.3, "mana fraction")
end)

test("health is a bar under the name with a percentage; fill and thin line styles remain", function()
  local sim = new("cata")
  sim:command("bg test")
  sim:advance(0.5)
  local core = sim.ns.Core
  local low
  for _, r in ipairs(core.rows) do
    if r.entry and r.entry.testHp == 0.28 then low = r end
  end
  assert(low, "test enemy under the execute threshold")
  equal(core.HealthStyle(), "bar", "bar is the default health style")
  equal(low.hp:GetHeight(), core.Metric("healthBar", false), "bar thickness setting")
  assert(low.hp.bg:GetAlpha() > 0, "the bar sits on a visible track")
  equal(select(2, low.hpText:GetPoint(1)), low.hp, "percentage at the end of the bar")
  assert(low.hp:GetFrameLevel() < low.content:GetFrameLevel(), "the percentage draws over the bar")
  equal(low.hpText.text, "28%", "health percentage")
  equal(low.hpText:IsShown(), true, "percentage shown")
  local seen
  for _, r in ipairs(core.rows) do if r.entry and r.entry.hpSeen then seen = r end end
  assert(seen and seen.hp.value == 85 and seen.hpText.text == "85%", "a sample shows last seen health")
  sim:advance(core.O("healthMemory"))
  equal(seen.hpText:IsShown(), false, "then unknown health")
  core.SetMetric("healthBar", 14, false)
  equal(low.hp:GetHeight(), 14, "thickness applies at once out of combat")

  core.SetStyleChoice("healthStyle", "fill")
  local top
  for _, p in ipairs(low.hp.points) do if p[1] == "TOPLEFT" then top = p end end
  assert(top, "health spans the row's height")
  assert(low.hp:GetFrameLevel() < low.content:GetFrameLevel(), "texts and icons draw over the fill")
  assert(low.mana:GetHeight() >= 3, "mana is a readable bar")

  core.SetStyleChoice("barColor", "health")
  equal(core.BarColor({ r = 0, g = 0, b = 1 }, nil, 0.28).r, sim.ns.Theme.Rgb("danger")[1], "low health uses danger")
  equal(core.BarColor({ r = 0, g = 0, b = 1 }, nil, nil).b, 1, "unreadable health keeps the class color")

  core.SetStyleChoice("healthStyle", "line")
  for _, p in ipairs(low.hp.points) do assert(p[1] ~= "TOPLEFT", "line style is a bottom line") end
  equal(low.hp:GetHeight(), 3, "line keeps its height setting")
  core.SetElement("healthText", false)
  sim:advance(0.5)
  equal(low.hpText:IsShown(), false, "percentage can be hidden")
  sim:command("bg test")

  local retail = new("retail")
  retail:command("bg test")
  retail:advance(0.5)
  for _, r in ipairs(retail.ns.Core.rows) do
    if r.entry and not r.entry.dead then equal(r.hpText:IsShown(), true, "retail previews show the percentage too") end
  end
end)

test("the kill-target card can be hidden and the enemy list moves up", function()
  local sim = new("cata")
  sim.ns.Core.SetElement("hero", true)
  sim:enemy("Alpha")
  sim:join()
  sim:advance(1)
  local core = sim.ns.Core
  local top = core.rows[1].points[1][3]
  local height, card = sim.env.HighgroundFrame:GetHeight(), core.HERO_H
  equal(card, core.THEME.main.hero + core.Metric("healthBar", false) + 6, "Bar style: the card grows to fit its bar")
  core.SetElement("hero", false)
  equal(core.hero:IsShown(), false, "card hidden")
  equal(core.heroBtn:IsShown(), false, "its click button too")
  equal(core.rows[1].points[1][3], top + card, "rows move up by the card's height")
  equal(sim.env.HighgroundFrame:GetHeight(), height - card, "panel shrinks")
  equal(sim.env.HighgroundDB.style.hide.hero, true, "saved")
  sim:setCombat(true)
  core.SetElement("hero", true)
  equal(core.hero:IsShown(), false, "waits for combat to end")
  sim:setCombat(false)
  sim:advance(1)
  equal(core.hero:IsShown(), true, "card back after combat")
end)

test("/hg bg test enemies show cooldowns on hover, rows and the card", function()
  local sim = new("cata")
  sim:command("bg test")
  sim:advance(0.5)
  local core, tip = sim.ns.Core, sim.env.GameTooltip
  local withIcons, active = 0, false
  for _, r in ipairs(core.rows) do
    if r.entry and not r.entry.dead then
      r.scripts.OnEnter(r)
      local text = table.concat(tip.lines, "\n")
      if text:find("|T", 1, true) then withIcons = withIcons + 1 end
      active = active or text:find("ACTIVE", 1, true) ~= nil
    end
  end
  assert(withIcons >= 7, "most test enemies list cooldowns: " .. withIcons)
  assert(active, "one test enemy has a cooldown running")
  local trinkets = 0
  for _, r in ipairs(core.rows) do if r.entry and r.trinket:IsShown() then trinkets = trinkets + 1 end end
  assert(trinkets > 0, "rows show trinkets")
  sim:command("bg test")
end)

test("compact toggled in combat outside a battleground applies when combat ends", function()
  local sim = new("cata")
  sim:advance(1)
  sim:setCombat(true)
  sim:command("compact on")
  equal(sim.ns.Core.compact, false, "protected layout waits for combat to end")
  sim:setCombat(false)
  equal(sim.ns.Core.compact, true, "applied on leaving combat")
end)

test("long enemy names use the room of empty slots and stop before shown ones", function()
  local sim = new("retail", nil, function(s)
    s.env.GetBuildInfo = function() return "1.60.1", "1", "", 16001 end -- WoW Forever: first and last names
    dofile("../../tools/wowsim/geometry.lua")(s)
  end)
  sim:enemy("Bartholomew Thistlewood", { classID = 8, specIndex = 3 })
  sim:join()
  sim:advance(1.5)
  local C, r = sim.ns.Core, sim.ns.Core.rows[1]
  local e = r.entry
  C.SetElement("healthText", false) -- the percentage is a shown slot (checked below)
  local function right(f) local b = sim.bounds(f); return b[1] + b[3] end
  local function left(f) return sim.bounds(f)[1] end
  for _, compact in ipairs({ true, false }) do
    local mode = compact and "compact" or "normal"
    sim:command(compact and "compact on" or "compact off")
    e.cc, e.carrier = nil, nil
    C.Render()
    equal(r.name:GetText(), "Bartholomew Thistlewood", mode)
    assert(r.name:GetStringWidth() <= r.name:GetWidth(), mode .. ": the whole name fits beside empty slots")
    if compact then assert(right(r.name) <= left(r.dist), "compact: the name stops before the distance") end
    e.cc = true
    C.Render()
    assert(r.pip:IsShown() and right(r.name) <= left(r.pip), mode .. ": the name stops before a status chip")
    e.cc, e.carrier = nil, true
    C.Render()
    assert(r.spec:GetText() ~= "", mode .. ": a carrier fills the spec slot")
    if compact then assert(right(r.name) <= left(r.spec), "compact: the name stops before spec text") end
  end
  C.SetElement("healthText", true)
  sim:command("compact on")
  e.carrier = nil
  C.Render()
  assert(r.hpText:IsShown() and right(r.name) <= left(r.hpText), "compact: the name stops before the percentage")
end)
