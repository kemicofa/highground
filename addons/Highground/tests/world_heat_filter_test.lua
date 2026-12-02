-- Nearby's enemy heatmap (world/Heat.lua) and its map pins
-- (battlegrounds/map/Pins.lua), against each client's real TOC.
local t = dofile("../../tools/harness.lua")("world heat filter")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local test = t.test
local function equal(actual, expected, why) t.equal(actual, expected, why or "values match") end

local HILLSBRAD, ARATHI, KINGDOMS = 1424, 1417, 1415

local function setup(client, build, saved)
  return new(client, saved, function(s, env)
    env.GetBuildInfo = function() return "x", "1", "Nov 18 2026", build end
    env.IsInGuild = function() return true end
    env.IsInGroup = function(category)
      if category ~= nil and category == env.LE_PARTY_CATEGORY_INSTANCE then return s.inBG end
      return s.grouped or s.inBG
    end
    s.mapID, s.mapName, s.area = HILLSBRAD, "Hillsbrad Foothills", "Tarren Mill"
    -- Yards across: Hillsbrad's squares stop at 100 yards (32 across).
    s.mapSizes = { [HILLSBRAD] = { 3200, 2133 }, [ARATHI] = { 3600, 2400 }, [KINGDOMS] = { 37650, 25100 } }
    s.units.player.position = { x = 0.5, y = 0.4 }
    s.grouped = true
  end)
end

-- A group member's sighting at x, y (0-1) of `map`, `age` seconds old.
local function group(sim, name, x, y, age, map)
  sim:event("CHAT_MSG_ADDON", "HighgroundW", string.format("1:%d:%s-Realm,MAGE,60,%d,%d,28,%d,",
    map or HILLSBRAD, name, x * 10000, y * 10000, age or 1), "PARTY", "Ally-Realm")
end

local function heat(sim, map)
  local out = {}
  sim.ns.WorldHeat.Refresh()
  for _, item in ipairs(sim.ns.WorldHeat.Pins(map or HILLSBRAD)) do
    if item.heat then out[#out + 1] = item end
  end
  table.sort(out, function(a, b) return a.sortKey < b.sortKey end)
  return out
end

local function near(actual, expected, why)
  assert(math.abs(actual - expected) < 0.001, (why or "close") .. ": expected " .. expected .. ", got " .. actual)
end

-- Fresh and upgraded installations filter presentation, not observation data.
for _, case in ipairs({ { "cata", 40402 }, { "retail", 120100 }, { "retail", 16001 } }) do
  local client, build = unpack(case)

  test(build .. ": default heat needs a kill by either side and expires with the last kill", function()
    local sim = setup(client, build)
    local H = sim.ns.WorldHeat
    assert(not sim.ns.Core.On("nearbyHeatAll"), "all activity is opt-in")
    group(sim, "Quiet", 0.2, 0.2)
    equal(#H.Pins(HILLSBRAD), 0, "sightings alone draw no heat or badges")
    assert(sim.ns.Nearby.seen.Quiet, "the observation remains available")
    assert(#sim.ns.WorldMap.Pins(HILLSBRAD) > 0, "ordinary sighting pins remain")
    H.Kill("Ally", "Enemy", HILLSBRAD, 0.5, 0.4, sim.now - H.WINDOW + 1, true)
    H.Kill("Enemy", "Ally", HILLSBRAD, 0.7, 0.7, sim.now - H.WINDOW + 1, false)
    local cells = heat(sim)
    equal(#cells, 2, "either side's kill shows a square, even without sightings")
    for _, c in ipairs(cells) do assert(c.ours + c.theirs > 0, "quiet square stays hidden") end
    -- Keep sightings fresh where the last kills are about to expire.
    H.Add("StillHere", HILLSBRAD, 0.5, 0.4, sim.now)
    sim:advance(11)
    equal(#H.Pins(HILLSBRAD), 0, "fresh sightings cannot keep an expired fight visible")
    sim:command("nearby heat all on")
    equal(#H.Pins(HILLSBRAD), 2, "both retained sightings return without new reports")
    sim:command("nearby heat all off")
    equal(#H.Pins(HILLSBRAD), 0, "filter changes bypass the build interval")
    sim:assertHealthy()
  end)

  test(build .. ": Show all activity UI and command agree across cached maps and reload", function()
    local sim = setup(client, build, { nearby = true, nearbyMap = true, nearbyHeat = true })
    local H, Core = sim.ns.WorldHeat, sim.ns.Core
    assert(not Core.On("nearbyHeatAll"), "an old saved setup gets the quieter default")
    sim.env.C_Map.GetMapRectOnMap = function(from, to)
      if from == HILLSBRAD and to == KINGDOMS then return 0.4, 0.5, 0.3, 0.4 end
    end
    group(sim, "Quiet", 0.2, 0.2)
    local world, zone = sim.env.WorldMapFrame.providers[1], sim.env.BattlefieldMapFrame.providers[1]
    local function pins(map, owner) return H.Pins(map, nil, nil, nil, nil, owner) end
    equal(#pins(HILLSBRAD, world), 0)
    equal(#pins(KINGDOMS, world), 0)
    equal(#pins(HILLSBRAD, zone), 0)
    local builds = H.stats.builds
    pins(HILLSBRAD, world); pins(KINGDOMS, world); pins(HILLSBRAD, zone)
    equal(H.stats.builds, builds, "unchanged empty results are cached too")
    sim:command("config nearby")
    local box
    for _, cb in ipairs(sim.ns.Options.featureBoxes) do if cb.key == "nearbyHeatAll" then box = cb end end
    assert(box and box:IsVisible() and box:IsEnabled(), "discoverable, usable control")
    equal(box.option.parent, "nearbyHeat")
    equal(box.label:GetText(), "Show all activity")
    assert(not box:GetChecked(), "UI reflects the new default")
    box:Click()
    assert(Core.On("nearbyHeatAll") and Core.db.nearbyHeatAll, "UI saves the same feature")
    equal(#pins(HILLSBRAD, world), 1)
    equal(#pins(KINGDOMS, world), 1)
    equal(#pins(HILLSBRAD, zone), 1, "both windows update immediately")
    sim:command("nearby heat all off")
    assert(not box:GetChecked(), "command updates the existing control")
    equal(#pins(HILLSBRAD, world) + #pins(KINGDOMS, world) + #pins(HILLSBRAD, zone), 0)
    sim:command("nearby heat all on")
    assert(box:GetChecked(), "command can restore all activity")
    sim:command("nearby heat off")
    equal(#pins(HILLSBRAD, world), 0, "all activity does not bypass the heat switch")
    assert(not box:IsEnabled(), "the parent disables the nested control")
    sim:command("nearby heat on")
    sim:command("nearby map off")
    equal(#pins(HILLSBRAD, world), 0, "all activity does not bypass the map switch")
    sim:command("nearby map on")
    sim.ns.Localization.SetPreference("frFR")
    equal(box.label:GetText(), "Afficher toute l’activité", "existing control follows locale changes")
    sim:event("PLAYER_LOGOUT")
    local reloaded = setup(client, build, Core.db)
    assert(reloaded.ns.Core.On("nearbyHeatAll"), "explicit preference survives reload")
    reloaded:command("nearby heat all off")
    reloaded:event("PLAYER_LOGOUT")
    local again = setup(client, build, reloaded.ns.Core.db)
    assert(not again.ns.Core.On("nearbyHeatAll"), "explicit false also survives reload")
    sim:assertHealthy(); reloaded:assertHealthy(); again:assertHealthy()
  end)

  test(build .. ": Nearby preview demonstrates both heat filters and restores live data", function()
    local sim = setup(client, build)
    sim.grouped = false
    local H = sim.ns.WorldHeat
    H.Add("RealQuiet", HILLSBRAD, 0.1, 0.1, sim.now)
    H.Kill("RealAlly", "RealEnemy", HILLSBRAD, 0.9, 0.9, sim.now, true)
    equal(#heat(sim), 1)
    local sent = #sim.sent
    for _ = 1, 2 do
      sim:command("nearby test")
      local fighting = heat(sim)
      assert(#fighting > 0, "sample fights remain visible by default")
      local filtered = #fighting
      for _, cell in ipairs(fighting) do assert(cell.ours + cell.theirs > 0, "no sighting-only samples") end
      sim:command("nearby heat all on")
      assert(#heat(sim) > filtered, "the same preview also demonstrates quiet sightings")
      sim:command("nearby heat all off")
      equal(#heat(sim), filtered, "returning to fights-only restores sample filtering")
      sim:command("nearby test")
      local real = heat(sim)
      equal(#real, 1, "stopping restores the live fight")
      near(real[1].x, 0.9); near(real[1].y, 0.9)
    end
    equal(#sim.sent, sent, "preview and filter controls send no sample reports")
    sim:command("nearby heat all on")
    equal(#heat(sim), 2, "preview never discards the hidden live sighting")
    sim:assertHealthy()
  end)
end

t.finish("World heat filter: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
