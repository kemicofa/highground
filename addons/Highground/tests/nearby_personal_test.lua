-- Shared reports enrich maps without creating or refreshing personal encounters.
local t = dofile("../../tools/harness.lua")("nearby personal")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local MAP = 1424
local function setup(client, build)
  return new(client, nil, function(s, env)
    env.GetBuildInfo = function() return "x", "1", "Dec 3 2026", build end
    env.IsInGuild = function() return true end
    env.IsInGroup = function(category) return category == nil end
    s.mapID, s.mapName = MAP, "Hillsbrad Foothills"
    s.units.player.position = { x = 0.5, y = 0.4 }
  end)
end
local function hear(s, name, channel)
  s:event("CHAT_MSG_ADDON", "HighgroundW", "1:" .. MAP .. ":" .. name .. "-Realm,ROGUE,60,2000,2000,60,0,",
    channel or "PARTY", "Ally-Realm")
  s.ns.Nearby.Update()
end
local function plate(s, name)
  s.units.nameplate1 = { name = name, classID = 4, enemy = true, level = 60, realm = "" }
  s:event("NAME_PLATE_UNIT_ADDED", "nameplate1")
  s.ns.Nearby.Update()
end
local function leave(s)
  s.units.nameplate1 = nil
  s:event("NAME_PLATE_UNIT_REMOVED", "nameplate1")
end
local function row(s, name)
  for _, r in ipairs(s.ns.Nearby.rows or {}) do
    if r:IsShown() and r.who == name then return r end
  end
end
local function pinned(s, name)
  for _, p in ipairs(s.ns.WorldMap.Pins(MAP)) do
    if p.sortKey == "world:" .. name or p.sortKey == "tracked:" .. name then return true end
  end
end
for _, case in ipairs({ { "cata", 40402 }, { "retail", 120100 }, { "retail", 16001 } }) do
  local client, build = unpack(case)
  t.test(build .. ": a player who becomes hostile is listed before the one-second poll", function()
    local s = setup(client, build)
    local unit = { name = "Iron Hand", classID = 4, enemy = false, level = 60, realm = "Realm" }
    s.units.nameplate1 = unit
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate1")
    assert(not s.ns.Nearby.seen["Iron Hand-Realm"], "a friendly player stays off the list")
    unit.enemy = true
    s:event("UNIT_FACTION", "nameplate1")
    s:advance(0.15)
    assert(row(s, "Iron Hand-Realm"), "the faction change should resolve the sighting immediately")
    s:assertHealthy()
  end)

  t.test(build .. ": personal encounters survive shared updates but age independently", function()
    local s = setup(client, build)
    local N, C = s.ns.Nearby, s.ns.Core
    s:command("nearby fights off")
    C.db.nearbyFade, C.db.nearbyForget = 5, 30
    local refreshes, refresh = 0, N.Refresh
    N.Refresh = function() refreshes = refreshes + 1; refresh() end
    hear(s, "Enemy")
    t.equal(refreshes, 0, "a map report never requests a personal panel redraw")
    N.Refresh = refresh
    t.equal(row(s, "Enemy"), nil, "never met: no row")
    assert(pinned(s, "Enemy"), "shared report has a map pin")
    s:command("nearby")
    assert(table.concat(s.messages, "\n"):find("(0 remembered)", 1, true), "status also excludes shared-only reports")
    plate(s, "Enemy")
    local seenAt = N.seen.Enemy.personalLast
    assert(row(s, "Enemy"), "personal encounter admits the row")
    leave(s)
    s:advance(4)
    plate(s, "Second"); leave(s)
    s:advance(3)
    hear(s, "Enemy", "GUILD")
    assert(row(s, "Enemy"), "a newer shared report does not remove a personal encounter")
    t.equal(N.seen.Enemy.personalLast, seenAt, "shared report preserves personal time")
    t.equal(N.rows[1].who, "Second", "shared freshness cannot reorder personal sightings")
    t.equal(row(s, "Enemy"):GetAlpha(), 0.45, "the personal sighting stays faded")
    t.equal(row(s, "Enemy").age, math.floor(s.now - seenAt), "age is time since your own encounter")
    s:advance(24)
    hear(s, "Enemy")
    t.equal(row(s, "Enemy"), nil, "shared refresh cannot resurrect an expired personal encounter")
    assert(pinned(s, "Enemy"), "fresh shared report remains on the map")
    plate(s, "Enemy")
    assert(row(s, "Enemy"), "encountering the enemy again restores the row")
    s:assertHealthy()
  end)
  t.test(build .. ": tracked reports and combat arrivals still require personal encounters", function()
    local s = setup(client, build)
    local N = s.ns.Nearby
    s:command("nearby track Enemy")
    hear(s, "Enemy", "GUILD")
    t.equal(N.shownCount, 0, "tracked report alone has no row")
    assert(pinned(s, "Enemy"), "tracked map pin remains")
    s:setCombat(true)
    hear(s, "Remote")
    t.equal(#N.List(s.now), 0, "remote arrivals never enter the deferred combat list")
    plate(s, "Local")
    t.equal(#N.List(s.now), 1, "personal arrival enters the deferred list")
    assert(not row(s, "Local"), "secure rows wait until combat ends")
    s:setCombat(false)
    N.Update()
    assert(row(s, "Local") and not row(s, "Enemy") and not row(s, "Remote"))
    s:assertHealthy()
  end)
  t.test(build .. ": throttled local observations refresh personal memory", function()
    local s = setup(client, build)
    local N = s.ns.Nearby
    plate(s, "Local")
    s:advance(0.1)
    N.NoteUnit("nameplate1", true)
    t.equal(N.seen.Local.personalLast, s.now, "aura fast path refreshes personal time")
    s:advance(0.1)
    N.Note("Local", "ROGUE", 60, nil, nil, true)
    t.equal(N.seen.Local.personalLast, s.now, "combat-log burst fast path refreshes personal time")
    s.ns.Core.db.nearbyForget = 30
    leave(s)
    s:advance(29.9)
    t.equal(N.Note("Local", "ROGUE", 60), false, "still remembered since the throttled sighting")
    s:assertHealthy()
  end)
  t.test(build .. ": a remote update cannot replace the personal row or its location", function()
    local s = setup(client, build)
    local N, share = s.ns.Nearby, s.ns.WorldShare
    s.ns.Core.db.nearbyForget = 30
    plate(s, "Rival")
    N.Hid("Rival", 1856)
    s:advance(0.1)
    assert(share.Merge("Rival-Realm", "MAGE", 55, "Other", MAP, 0.1, 0.2, 20, s.now, "Ally-Realm", "group", "other"))
    N.Update()
    local personal = assert(N.List(s.now)[1], "the remote layer cannot hide a local encounter")
    t.equal(personal.level, 60, "the personal row keeps its own details")
    t.equal(personal.hidden.id, 1856, "a report cannot clear local stealth information")
    t.equal(N.seen.Rival.x, 0.1, "map still uses the newer report")
    t.equal(N.seen.Rival.by, "Ally-Realm", "map keeps attribution")
    s:advance(0.1)
    N.NoteUnit("nameplate1", true)
    t.equal(N.seen.Rival.x, 0.5, "a quick aura update never reuses remote coordinates as your own")
    t.equal(N.seen.Rival.by, nil, "local sighting restored")
    leave(s)
    s:advance(0.1)
    hear(s, "Rival")
    s:advance(0.1)
    N.Note("Rival", "ROGUE", 60, nil, nil, true)
    t.equal(N.seen.Rival.by, nil, "a combat burst restores a personal report too")
    s:assertHealthy()
  end)
  t.test(build .. ": preview excludes shared rows, keeps their pins and restores personal rows", function()
    local s = setup(client, build)
    plate(s, "Live"); leave(s)
    for pass = 1, 2 do
      local function toggle()
        if pass == 1 then s:command("nearby test"); return end
        s.ns.Hub.Open("nearby-previews")
        for _, button in ipairs(s.ns.Options.byKey["nearby-previews"].previews) do
          if button.cmd == "nearby test" then button:Click(); return end
        end
        error("Nearby preview control missing")
      end
      toggle()
      assert(not row(s, "Ironhide") and row(s, "Sneakypete"))
      assert(pinned(s, "Ironhide"), "shared-only sample remains on the map")
      assert(not s.ns.Nearby.seen.Ironhide, "sample does not enter live records")
      toggle()
      assert(row(s, "Live") and not row(s, "Sneakypete"), "stopping restores personal encounters")
    end
    s:assertHealthy()
  end)
end
t.test("Forever: a report on your new layer cannot move a personal encounter between layers", function()
  local s = setup("retail", 16001)
  plate(s, "Rival"); leave(s)
  s:advance(1)
  s:event("SHARD_TRANSFER")
  hear(s, "Rival")
  t.equal(row(s, "Rival"), nil, "your observation belongs to your previous layer")
  assert(pinned(s, "Rival"), "the group report is available separately")
  s:command("nearby layers all")
  local shown = assert(row(s, "Rival"))
  assert(shown.sub:GetText():find("other layer", 1, true), "the panel uses the personal layer")
  s:assertHealthy()
end)
t.finish("Nearby personal: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
