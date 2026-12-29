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

  t.test(build .. ": name, visibility and attackability can resolve after the first frame", function()
    local s = setup(client, build)
    local N, H = s.ns.Nearby, s.ns.NearbyHistory
    s:advance(1.12)
    s.env.UNKNOWNBEING = "Unknown Being"
    local unit = { name = s.env.UNKNOWNBEING, classID = 4, enemy = true }
    s.units.nameplate1 = unit
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate1")
    assert(not next(N.seen), "no encounter for a loading name")
    s:advance(0.03)
    unit.name = "Night Shade"
    s:event("UNIT_NAME_UPDATE", "nameplate1")
    assert(row(s, "Night Shade-Realm"), "resolved name draws on the first readable event")
    local seen, updates = H.Seen, 0
    H.Seen = function(...) updates = updates + 1; return seen(...) end
    for _ = 1, 30 do
      s:event("UNIT_NAME_UPDATE", "nameplate1")
      s:event("UNIT_FACTION", "nameplate1")
      s:event("UNIT_FLAGS", "nameplate1")
    end
    s:advance(0.11)
    t.equal(updates, 0, "an identity burst neither retries nor replays history")
    t.equal(H.Get("Night Shade-Realm").times, 1, "one personal encounter")
    local other = { name = "Dawn", classID = 4, enemy = false }
    s.units.nameplate2 = other
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate2")
    other.enemy = true
    s:event("UNIT_TARGETABLE_CHANGED", "nameplate2")
    assert(N.seen["Dawn-Realm"], "targetability change reveals a hostile player")
    local late = { name = "Dusk", classID = 4, enemy = true, visible = false }
    s.units.nameplate3 = late
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate3")
    assert(not N.seen["Dusk-Realm"], "invisible token is not an encounter")
    late.visible = true
    s:advance(0.11)
    assert(row(s, "Dusk-Realm"), "a silent visibility change reaches a row")
    s:assertHealthy()
  end)

  t.test(build .. ": stale or hidden plates cannot become encounters on a retry", function()
    local s = setup(client, build)
    s:advance(1.12)
    local N = s.ns.Nearby
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate1")
    s:event("NAME_PLATE_UNIT_REMOVED", "nameplate1")
    s.units.nameplate1 = { name = "Stale", classID = 4, enemy = true }
    s:event("UNIT_NAME_UPDATE", "nameplate1")
    s:event("UNIT_SPELLCAST_SUCCEEDED", "nameplate1", "Cast-1", 1784)
    s.units.nameplate2 = { name = { secret = true }, classID = 4, enemy = true }
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate2")
    s:advance(0.4)
    assert(not next(N.seen), "no leaked identity after removal or restricted reads")
    s.units.nameplate1 = { name = "Replacement", classID = 5, enemy = true }
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate1")
    assert(row(s, "Replacement-Realm") and not N.seen["Stale-Realm"], "recycled token starts clean")
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate3")
    s.units.nameplate3 = { name = "Paused", classID = 4, enemy = true }
    s:command("nearby off")
    s:advance(0.1)
    assert(not N.seen["Paused-Realm"], "disabled tracker cancels queued reads")
    s:command("nearby on")
    assert(N.seen["Paused-Realm"], "re-enable scans without waiting for another plate event")
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate4")
    s.units.nameplate4 = { name = "Instance", classID = 4, enemy = true }
    s:join()
    assert(not N.seen["Instance-Realm"], "no retry crosses into a match")
    s:assertHealthy()
  end)

  t.test(build .. ": resuming without a plate list finds a reused slot immediately", function()
    local s = setup(client, build)
    s:advance(1.12)
    plate(s, "Previous")
    leave(s)
    s:command("nearby off")
    s.env.C_NamePlate.GetNamePlates = nil
    s.units.nameplate1 = { name = "New Arrival", classID = 5, enemy = true }
    s:event("NAME_PLATE_UNIT_ADDED", "nameplate1")
    assert(not s.ns.Nearby.seen["New Arrival-Realm"], "off means no sightings")
    s:command("nearby on")
    assert(row(s, "New Arrival-Realm"), "resume must recover a missed add event")
    t.equal(s.ns.Nearby.Count(), 1, "the current occupant counts once")
    s:assertHealthy()
  end)

  t.test(build .. ": temporary player lookup failures retry, confirmed creatures stop", function()
    local s = setup(client, build)
    s:advance(1.12)
    local player, ready, checks = s.env.UnitIsPlayer, false, 0
    s.env.UnitIsPlayer = function(unit)
      if unit == "nameplate3" then checks = checks + 1; return false end
      if not ready and unit == "nameplate1" then return nil end
      if not ready and unit == "nameplate2" then error("unit still loading") end
      return player(unit)
    end
    for i, name in ipairs({ "One", "Two", "Wolf" }) do
      local token = "nameplate" .. i
      s.units[token] = { name = name, enemy = true, classID = 5 }
      s:event("NAME_PLATE_UNIT_ADDED", token)
    end
    local initial = checks
    s:advance(0.06)
    t.equal(checks, initial, "no creature retries")
    assert(not next(s.ns.Nearby.seen), "no guessed encounters")
    ready = true
    s:advance(0.11)
    assert(row(s, "One-Realm") and row(s, "Two-Realm"), "both recovered before the poll")
    t.equal(s.ns.Nearby.count, 2, "players only")
    s:assertHealthy()
  end)

  t.test(build .. ": the previous occupant cannot suppress a flag or cast sighting", function()
    local s = setup(client, build)
    s:advance(1.12)
    plate(s, "First")
    s.units.nameplate1 = { name = "Next", classID = 4, enemy = true }
    s:event("UNIT_FLAGS", "nameplate1")
    assert(s.ns.Nearby.seen["Next-Realm"], "flags belong to the current player")
    if client ~= "cata" then
      s.units.nameplate1 = { name = "Last", classID = 4, enemy = true }
      s:event("UNIT_SPELLCAST_SUCCEEDED", "nameplate1", "Cast-1", 133)
      assert(s.ns.Nearby.seen["Last-Realm"], "a fresh cast can resolve another occupant")
    end
    s:advance(0.11)
    t.equal(s.ns.Nearby.count, 1, "one active player")
    s:assertHealthy()
  end)

  t.test(build .. ": local short and full names share an encounter, foreign realms do not", function()
    local s = setup(client, build)
    local N, H = s.ns.Nearby, s.ns.NearbyHistory
    s:advance(1.12)
    plate(s, "First Last")
    s.units.target = { name = "First Last", realm = "Realm", classID = 4, enemy = true }
    s:event("PLAYER_TARGET_CHANGED")
    t.equal(#N.List(s.now), 1, "one row")
    t.equal(H.Get("First Last-Realm").times, 1, "one journal entry")
    s.units.focus = { name = "First Last", realm = "Other", classID = 4, enemy = true }
    s:event("PLAYER_FOCUS_CHANGED")
    t.equal(#N.List(s.now), 2, "distinct realm")
    t.equal(N.Count(), 2, "rows match unique players")
    s:assertHealthy()
  end)

  t.test(build .. ": the Nearby settings switch and command scan and stop immediately", function()
    local s = setup(client, build)
    local N, O = s.ns.Nearby, s.ns.Options
    s.ns.Hub.Open("nearby")
    local box
    for _, cb in ipairs(O.featureBoxes) do if cb.key == "nearby" then box = cb end end
    assert(box and box:IsVisible() and box:GetChecked(), "Nearby settings switch is visible")
    box:Click()
    assert(not N.events.events.UNIT_NAME_UPDATE and not box:GetChecked(), "settings stop listening immediately")
    s.units.target = { name = "First", classID = 5, enemy = true }
    s:command("nearby on")
    assert(box:GetChecked() and row(s, "First-Realm"), "command restores the switch and target row")
    s:command("nearby off")
    assert(not box:GetChecked() and not N.win:IsVisible(), "command hides the panel")
    s.units.target = { name = "Second", classID = 5, enemy = true }
    box:Click()
    assert(N.events.events.UNIT_NAME_UPDATE and row(s, "Second-Realm"), "settings scan the new target")
    s:assertHealthy()
  end)

  t.test(build .. ": world entry includes existing plates and personal soft targets", function()
    local s = setup(client, build)
    local N = s.ns.Nearby
    s:advance(1.12)
    s.units.nameplate53 = { name = "Far", classID = 4, enemy = true }
    s.env.C_NamePlate.GetNamePlates = function()
      return { setmetatable({}, { __index = function() error("unavailable") end }),
        { namePlateUnitToken = "nameplate53" }, { namePlateUnitToken = "nameplate54" } }
    end
    s:event("PLAYER_ENTERING_WORLD")
    assert(row(s, "Far-Realm"), "a plate above 40 was visible before login events")
    s.units.nameplate54 = { name = "Later", classID = 4, enemy = true }
    s:advance(0.11)
    assert(row(s, "Later-Realm"), "its neighbour was still loading at world entry")
    s.units.softenemy = s.units.nameplate53
    s:event("PLAYER_SOFT_ENEMY_CHANGED")
    t.equal(N.Count(), 2, "one player on two tokens counts once")
    s.units.softenemy = { name = "Facing", classID = 2, enemy = true }
    s:event("PLAYER_SOFT_ENEMY_CHANGED")
    s:advance(0.11)
    assert(row(s, "Facing-Realm") and N.count == 3, "visible soft enemy is a personal encounter")
    s.units.softenemy = nil
    s:event("PLAYER_SOFT_ENEMY_CHANGED")
    s:advance(0.11)
    t.equal(N.count, 2, "soft target release drops its live count")
    s:assertHealthy()
  end)

  t.test(build .. ": a cast can be the first personal sighting, even during lockdown", function()
    local s = setup(client, build)
    local N = s.ns.Nearby
    s:advance(1.12)
    s:setCombat(true)
    if client == "cata" then
      s.combatEvent = { s.now, "SPELL_DAMAGE", false, "Player-1", "Mage-Realm", 0x548, 0, "Player-2", "Me", 0x511, 0, 133 }
      s:event("COMBAT_LOG_EVENT_UNFILTERED")
    else
      s.units.nameplate1 = { name = "Mage", classID = 8, enemy = true }
      s:event("UNIT_SPELLCAST_SUCCEEDED", "nameplate1", "Cast-1", { secret = true })
    end
    assert(N.seen["Mage-Realm"], "first cast records a local encounter")
    t.equal(N.win.info.text, "+1 after combat", "pending sighting is visible at once")
    t.equal(N.shownCount, 0, "secure rows stay frozen")
    s:setCombat(false)
    assert(row(s, "Mage-Realm"), "row binds after combat")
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
