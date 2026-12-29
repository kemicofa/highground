-- Run from addons/Highground with luajit tests/battleground_observers_test.lua.
local t = dofile("../../tools/harness.lua")("battleground observers")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function team()
  local sim = new("cata")
  local _, plate = sim:enemy("Scout")
  sim.units[plate] = nil
  sim.members = 3
  sim.units.party1 = { name = "Buddy", realm = "East", position = { x = 0.21, y = 0.32 } }
  sim.units.party2 = { name = "Buddy", realm = "West", position = { x = 0.73, y = 0.84 } }
  sim:join(93, 529, "Arathi Basin")
  return sim, sim.ns.Intel
end

t.test("a qualified melee observer is located by realm even with a namesake in the party", function()
  local sim, I = team()
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Scout-Realm")
  local report = assert(I.intel["Scout-Realm"], "observed Scout")
  t.equal(report.x, 0.21, "East is the observer")
  t.equal(report.y, 0.32, "the West position belongs to another player")
  sim:assertHealthy()
end)

local function share(s, name, text)
  s:event("CHAT_MSG_ADDON", "HighgroundI", "3:93:" .. text, "INSTANCE_CHAT", name)
end

t.test("both directions require a unique observer and a matching realm", function()
  local sim, I = team()
  for _, name in ipairs({ "Buddy", "Buddy-Elsewhere" }) do
    sim:combatLog("SWING_MISSED", name, "Scout-Realm")
    sim:combatLog("SWING_DAMAGE", "Scout-Realm", name)
    t.equal(I.intel["Scout-Realm"], nil, "no pin for " .. name)
  end
  sim:combatLog("SWING_DAMAGE", "Scout-Realm", "Buddy-West")
  t.equal(I.intel["Scout-Realm"].by, "Buddy-West", "show the second realm")
  t.equal(I.intel["Scout-Realm"].x, 0.73, "the West position")
  sim:assertHealthy()
end)

t.test("an enemy sharing an ally's name cannot place the fight", function()
  local sim, I = team()
  sim.members, sim.units.party2 = 2, nil
  sim.ns.enemies["Buddy-South"] = { key = "Buddy-South", display = "Buddy-South", class = "MAGE" }
  sim.ns.MapRosterChanged()
  sim:event("GROUP_ROSTER_UPDATE")
  sim:combatLog("SWING_DAMAGE", "Buddy", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"], nil, "the source could be an enemy")
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Buddy")
  t.equal(I.intel["Buddy-South"], nil, "the target could be a teammate")
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Buddy-South")
  t.equal(I.intel["Buddy-South"].x, 0.21, "qualified names on both sides")
  sim:assertHealthy()
end)

t.test("combat in a freshly reordered group uses its new unit tokens immediately", function()
  local sim, I = team()
  I.RebuildAllies()
  sim.units.party1, sim.units.party2 = sim.units.party2, sim.units.party1
  sim:event("GROUP_ROSTER_UPDATE")
  sim:combatLog("SWING_DAMAGE", "Buddy-West", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].x, 0.73, "West now occupies the first slot")
  sim.units.party1.name = "Shadow"
  sim:event("UNIT_NAME_UPDATE", "party1")
  sim:combatLog("SWING_DAMAGE", "Buddy", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].x, 0.21, "Buddy is now unique")
  t.equal(I.intel["Scout-Realm"].by, "Buddy", "a unique name stays compact")
  sim:assertHealthy()
end)

t.test("a teammate's area and recently left base stay with that character", function()
  local sim, I = team()
  sim.units.party1.position, sim.units.party2.position = nil, nil
  share(sim, "Buddy-East", "@,Stables")
  share(sim, "Buddy-West", "@,Blacksmith")
  share(sim, "Buddy", "@,Lumber Mill")
  t.equal(I.AllyArea("Buddy"), nil, "ambiguous sender")
  t.equal(I.AllyArea("Buddy-East"), "Stables", "first area")
  t.equal(select(3, I.Locate(93, "party2", "Buddy")), "Blacksmith", "timers use the known unit")
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].area, "Stables", "first fight")
  sim:advance(2)
  share(sim, "Buddy-West", "@,Unknown road")
  sim:combatLog("SWING_DAMAGE", "Buddy-West", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].how, "unknown", "no borrowed anchor")
  share(sim, "Buddy-East", "@,Unknown road")
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].near, "Stables", "East's own recent anchor")
  sim:assertHealthy()
end)

t.test("shared sightings name the right realm and do not inherit local ownership", function()
  local sim, I = team()
  sim:combatLog("SWING_DAMAGE", "Me-Realm", "Scout-Realm")
  assert(I.mine["Scout-Realm"], "a local sighting")
  share(sim, "Buddy-East", "Scout-Realm,2300,6400,3,0,coords,")
  local it = assert(I.intel["Scout-Realm"])
  t.equal(it.by, "Buddy-East", "sender label")
  assert(I.Where("Scout-Realm"):find("Buddy-East", 1, true), "tooltip identifies East")
  t.equal(I.mine["Scout-Realm"], nil, "a remote position is never relayed as ours")
  I.Died("Scout-Realm", it.t + 1)
  t.equal(it.observerKey, nil, "death clears the previous observer")
  sim:assertHealthy()
end)

t.test("a teammate who shares the player's own name gets a separate report", function()
  local sim, I = team()
  sim.units.party1.name = "Me"
  sim:event("GROUP_ROSTER_UPDATE")
  sim:combatLog("SWING_DAMAGE", "Me-East", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].by, "Me-East", "distinct teammate")
  t.equal(I.mine["Scout-Realm"], nil, "another Me did the damage")
  share(sim, "Me-East", "@,Stables")
  share(sim, "Me-Realm", "@,Farm")
  sim.area = ""
  t.equal(select(3, I.Locate(93, "player", "Me")), nil, "no borrowed area")
  t.equal(I.AllyArea("Me-East"), "Stables", "teammate can still report")
  sim:assertHealthy()
end)

t.test("rings follow the exact character across slot changes and stop on departure", function()
  local sim, I = team()
  share(sim, "Buddy-East", "Scout-Realm,2100,3200,80,0,area,Stables")
  local function checkRings(first, second)
    sim:advance(0.5)
    for _, map in ipairs({ sim.env.WorldMapFrame, sim.env.BattlefieldMapFrame }) do
      local rim = assert(sim.ns.MapPins.Rings.frames[map])[2]
      t.equal(rim.alpha.party1 or 0, first, "first ring")
      t.equal(rim.alpha.party2 or 0, second, "second ring")
    end
  end
  checkRings(0.7, 0)
  sim.units.party1, sim.units.party2 = sim.units.party2, sim.units.party1
  sim:event("GROUP_ROSTER_UPDATE")
  checkRings(0, 0.7)
  sim.units.party2, sim.members = nil, 2
  sim:event("GROUP_ROSTER_UPDATE")
  checkRings(0, 0)
  assert(I.Where("Scout-Realm"):find("Buddy-East", 1, true), "do not relabel old reports as West")
  sim:assertHealthy()
end)

t.test("unreadable group members never inherit a departed observer's area", function()
  local sim, I = team()
  sim.units.party1.position = nil
  share(sim, "Buddy-East", "@,Stables")
  sim.units.party1.name = { secret = true }
  sim:event("UNIT_NAME_UPDATE", "party1")
  t.equal(select(3, I.Locate(93, "party1", "Buddy-East")), nil, "no stale identity")
  sim:combatLog("SWING_DAMAGE", "Buddy-East", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"], nil, "the current observer must be known")
  sim:assertHealthy()
end)

t.test("a duplicate raid token for the player never takes a second observer slot", function()
  local sim, I = team()
  sim.raid = true
  sim.units.raid1, sim.units.raid2, sim.units.raid3 = sim.units.player, sim.units.party1, sim.units.party2
  sim:event("GROUP_ROSTER_UPDATE")
  local reads, original = {}, sim.env.UnitName
  sim.env.UnitName = function(unit)
    reads[unit] = (reads[unit] or 0) + 1
    return original(unit)
  end
  I.Scan()
  t.equal(reads.raid1target, nil, "skip the duplicate player token")
  t.equal(reads.raid2target, 1, "first Buddy still contributes a target")
  t.equal(reads.raid3target, 1, "second Buddy still contributes a target")
  t.equal(I.AllyUnits()["Me"], "player", "self stays self")
  sim:combatLog("SWING_DAMAGE", "Me", "Scout")
  assert(I.mine["Scout-Realm"], "own direct fight is shared")
  sim:assertHealthy()
end)

t.test("Forever reports keep surnames, prefer the complete name and reject ambiguous first names", function()
  local sim = new("forever", nil, function(s)
    s.regionalNames = true
    s.units.player.name, s.scores[1].name = "Me Myself", "Me Myself-Realm"
  end)
  local _, plate = sim:enemy("Scout")
  sim.units[plate] = nil
  sim.members = 3
  sim.units.party1, sim.units.party2 = { name = "Pax River" }, { name = "Pax Hill" }
  sim:join(93, 529, "Arathi Basin")
  local I = sim.ns.Intel
  share(sim, "Pax", "@,Lumber Mill")
  share(sim, "Pax River", "@,Stables")
  share(sim, "Pax Hill", "@,Blacksmith")
  t.equal(I.AllyArea("Pax"), nil, "neither surname can be inferred")
  t.equal(I.AllyArea("Pax River"), "Stables", "full name")
  t.equal(I.AllyArea("Pax Hill"), "Blacksmith", "other surname")
  sim.units.party2.name = "Pax"
  sim:event("UNIT_NAME_UPDATE", "party2")
  share(sim, "Pax", "@,Farm")
  t.equal(I.AllyArea("Pax"), "Farm", "the complete name wins")
  t.equal(I.AllyArea("Pax River"), "Stables", "the other area is unchanged")
  sim.units.party2 = nil
  sim.members = 2
  sim:event("GROUP_ROSTER_UPDATE")
  t.equal(I.AllyArea("Pax"), "Stables", "a unique first name works")
  share(sim, "Me", "@,Mine")
  t.equal(I.AllyArea("Me Myself"), nil, "do not echo your own message")
  sim:assertHealthy()
end)

t.test("an ambiguous node report cannot place a namesake on the enemy team", function()
  local sim, I = team()
  sim.units.party1.name = "Scout"
  sim:event("GROUP_ROSTER_UPDATE")
  sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "Scout has assaulted the Stables!")
  t.equal(I.intel["Scout-Realm"], nil, "either player could have assaulted")
  sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "Scout-Realm has assaulted the Stables!")
  t.equal(I.intel["Scout-Realm"].how, "objective", "the realm disambiguates")
  sim:assertHealthy()
end)

t.test("spaced realm names resolve consistently for combat and group reports", function()
  local sim, I = team()
  sim.units.party1.realm = "Old East"
  sim:event("GROUP_ROSTER_UPDATE")
  sim:combatLog("SWING_DAMAGE", "Buddy-Old East", "Scout-Realm")
  t.equal(I.intel["Scout-Realm"].observerKey, "Buddy-OldEast", "canonical combat identity")
  share(sim, "Buddy-Old East", "@,Farm")
  t.equal(I.AllyArea("Buddy-OldEast"), "Farm", "the same identity in group chat")
  sim:assertHealthy()
end)

t.test("equally precise teammate targets cannot cancel a direct sighting in the same scan", function()
  local sim, I = team()
  local enemy = { name = "Scout", realm = "Realm", position = { x = 0.6, y = 0.48 } }
  sim.units.target, sim.units.party1target = enemy, enemy
  sim.ns.enemies["Scout-Realm"].unit = "target"
  I.Scan()
  local it = assert(I.intel["Scout-Realm"])
  t.equal(it.by, "Me", "your own sighting wins an exact tie")
  assert(I.mine["Scout-Realm"], "the direct report still goes to your group")
  sim.units.target, sim.ns.enemies["Scout-Realm"].unit = nil, nil
  sim.now = sim.now + 1
  I.Scan()
  t.equal(it.by, "Buddy-East", "a newer precise location still wins")
  t.equal(I.mine["Scout-Realm"], nil, "only share your own locations")
  sim:assertHealthy()
end)

t.finish("Battleground observers: " .. t.tests .. " tests")
