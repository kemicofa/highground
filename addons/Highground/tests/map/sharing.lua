local support = ...
local key = support.key
local check = support.check
local client = support.client
local tooltip = support.tooltip
local checkUnknown = support.checkUnknown

do
  local s, ns = client()
  local I, received, attempts = ns.Intel, {}, 0
  s.group = true
  s.tick()
  local tick
  ns.Comms.Send = function(_, packet)
    attempts = attempts + 1
    check(#packet <= 250, "the packet stays within budget")
    if attempts > 1 then return false end
    check(packet:find("@,Silverwing Hold", 1, true), "the first packet keeps the observer area under load")
    for who, x in packet:gmatch("(Seen%d+%-Realm),(%d+),") do
      check(tonumber(x) == tick * 625, "queued sightings send the latest coordinates")
      received[who] = true
    end
    return true
  end
  for pass = 1, 12 do
    tick, attempts, s.now = pass, 0, s.now + 2
    for i = 1, 40 do
      local name = "Seen" .. i .. "-Realm"
      ns.enemies[name] = { display = "Seen" .. i, class = "ROGUE" }
      I.Record(name, pass / 16, 0.4, 15, I.myName, s.now, "Lumber Mill", "nearby")
      I.mine[name] = true
    end
    I.Send()
    check(attempts == 2, "one accepted send and one refusal stop this batch")
  end
  for i = 1, 40 do check(received["Seen" .. i .. "-Realm"], "all 40 updates get a turn") end
  s.db.intelShare = false
  I.Send()
  check(not next(I.mine) and not next(I.retry), "opting out also drops pending priorities")
end

do
  local s, ns, enemy = client()
  s.tick()
  ns.Test.RecordSighting(key, 0.3, 0.4, 3, "Me", s.now, nil, "coords")
  s.receive("3:1460:" .. key .. ",D;" .. key .. ",A,40")
  local sight = ns.Test.intel[key]
  check(not sight.dead and sight.x == 0.3, "a delayed death cannot erase a newer live sighting")
  check(enemy.lastDeath == nil, "a stale death cannot vote in a new resurrection wave")
  s.now = s.now + 0.8
  ns.Test.RecordSighting(key, nil, nil, 0, "Me", s.now, nil, "unknown")
  s.receive("3:1460:" .. key .. ",D;" .. key .. ",A,4")
  check(not sight.dead and sight.x == 0.3, "a less precise new report still proves the enemy is alive")
  s.now = s.now + 1
  ns.Intel.mine[key] = true
  s.receive("3:1460:" .. key .. ",D;" .. key .. ",A,2")
  check(sight.dead and enemy.lastDeath == s.now - 0.2, "a newer death still counts")
  check(not ns.Intel.mine[key], "never resend a teammate's death as your own queued sighting")
  s.receive("3:1460:" .. key .. ",4000,4000,3,1,coords,")
  check(sight.dead, "an older sighting cannot bring the dead player back")
  s.now = s.now + 35
  s.receive("3:1460:" .. key .. ",D;" .. key .. ",A,5")
  s.receive("3:1460:" .. key .. ",4000,4000,3,2,coords,")
  check(sight.dead and enemy.lastDeath == s.now - 0.5, "a second death still counts when no one shared the revival")
  s.receive("3:1460:" .. key .. ",4000,4000,3,0,coords")
  check(sight.dead, "a truncated report does not count as a revival")
  s.receive("3:1460:" .. key .. ",4000,4000,3,0,coords,")
  check(not sight.dead and sight.x == 0.4, "a complete new sighting can bring the player back")
end

do
  local s, ns = client()
  s.receive("3:1460:@,Friendship;" .. key .. ",5500,7000,3,0,coords,")
  s.tick()
  local live = ns.Test.intel[key]
  check(live and live.x == 0.55 and ns.Intel.AllyArea("Ally") == "Friendship", "first scan keeps earlier reports")
  s.now = s.now + 0.25
  s.receive("3:1460:" .. key .. ",1000,2000,3,1,coords,")
  check(live.x == 0.55, "an older observation with the same radius cannot win")
  s.now = s.now + 120
  check(not ns.MapWhere(key) and #s.items() == 0, "the target and map agree after two minutes")
  s.receive("3:1460:" .. key .. ",1000,2000,3,120,coords,")
  check(live.x == 0.55, "expired reports are dropped before the timer callback")
  ns.Intel.Receive("3:1460:@,Bad", nil)
  ns.Intel.Receive("3:1460:@,Bad", "")
  ns.Intel.Receive(nil, "Ally")
  check(not ns.Intel.stats.lastError, "missing packet metadata cannot interrupt the receiver")
end

do
  local _, ns = client()
  check(ns.EnemyKeyByName("Enemy") == key, "first short lookup is unambiguous")
  ns.enemies["Enemy-Other"] = { display = "Enemy-Other" }
  check(not ns.EnemyKeyByName("Enemy"), "a namesake joining invalidates a prior short match")
  check(ns.EnemyKeyByName("Enemy-Other") == "Enemy-Other", "the supplied realm wins")
  check(not ns.EnemyKeyByName("Enemy-Elsewhere"), "an absent realm must never match by short name")
  ns.enemies[key] = nil
  check(ns.EnemyKeyByName("Enemy") == "Enemy-Other", "leaving resolves the ambiguity")
end

do
  local s, ns = client()
  local I = ns.Intel
  s.group, s.area = true, string.rep("É", 140)
  s.tick()
  I.Record(key, 0.2, 0.8, 3, "Me", s.now, s.area, "area")
  I.mine[key] = true
  I.Send()
  local first = s.messages[1] and s.messages[1].message
  check(#s.messages == 1 and #first <= 250 and first:find(key .. ",2000,8000,3,0,area,", 1, true),
    "oversized areas are omitted without truncating the enemy or its position")
  s.messages, s.area = {}, ""
  I.Died(key, s.now)
  I.mine[key] = true
  local send = ns.Comms.Send
  ns.Comms.Send = function() return false end
  I.Send()
  check(I.mine[key], "a refused death stays queued")
  ns.Comms.Send = send
  s.now = s.now + 61
  I.Send()
  check(not I.mine[key] and #s.messages == 0, "a queued death that can no longer carry an age never leaves as a fresh one")
  I.Record(key, 0.2, 0.8, 3, "Me", s.now, nil, "coords")
  I.mine[key] = true
  s.now = s.now + I.KEEP
  I.Send()
  check(not I.mine[key] and #s.messages == 0, "an expired queued sighting is dropped")
end

do
  local s, ns = client({ unit = "target" })
  s.positions, s.group = {}, true
  s.area = "Silverwing Hold"
  ns.enemies[key].yards = 5
  s.tick()
  s.now, s.area = s.now + 2, "Unknown road"
  local named
  ns.OnEnemySighted = function(_, x, y, _, _, area) named = x or y or area end
  s.tick()
  check(not named, "a recent-area guess cannot place a spirit guide")
  check(s.messages[1].message:find(",recent,Silverwing Hold", 1, true), "share the anchor the player just left")
end

do
  local s, ns = client()
  s.pois = { { name = "North Mine", position = { x = 0.2, y = 0.4 } },
    { name = "South Mine", position = { x = 0.6, y = 0.8 } } }
  check(not ns.AreaXY(s.mapID, "Mine"), "an ambiguous area cannot select the first partial match")
  s.pois[3] = { name = "Mine", position = { x = 0.1, y = 0.3 } }
  s.poiUpdated()
  check(ns.AreaXY(s.mapID, "Mine") == 0.1, "an exact area wins over earlier partial matches")
end

do
  local s, ns = client()
  local I = ns.Intel
  s.db.areasSeen = { [s.mapID] = { [s.area] = true, Other = 7, Old = 0/0 } }
  s.db.observedAnchors = { [s.mapID] = { ["silverwing hold"] = { 5, -1, 0/0 }, other = { 0.2, 0.4, 8 } } }
  check(ns.AreaXY(s.mapID, s.area) == 0.5, "invalid saved coordinates fall back to the configured point")
  s.tick()
  check(not I.stats.lastError and type(I.Status()) == "string", "malformed counts cannot stop the scan or status")
  check(s.db.areasSeen[s.mapID][s.area] == 1 and s.db.areasSeen[s.mapID].Other == 7, "keep unrelated healthy counts")
  I.LearnAnchor(s.mapID, s.area, 0.4, 0.3)
  local anchor = s.db.observedAnchors[s.mapID]["silverwing hold"]
  anchor[3] = "damaged"
  I.LearnAnchor(s.mapID, s.area, 0.6, 0.7)
  check(anchor[1] == 0.5 and anchor[2] == 0.5 and anchor[3] == 2, "keep usable samples when only the count is lost")
  check(ns.AreaXY(s.mapID, "Other") == 0.2, "recovery leaves healthy anchors alone")
end

do
  local s, ns = client()
  s.mapID, s.area, s.positions = 206, "Twin Peaks", {}
  s.bg = assert(ns.ResolveBattleground(206, 726, "cata", "standard"))
  s.tick()
  ns.Test.RecordSighting(key, 0.8, 0.8, 3, "Me", s.now, nil, "coords")
  s.now = 110
  s.receive("2:206:" .. key .. ",2000,7500,80,0,Twin Peaks")
  checkUnknown(s, ns, "legacy shared coordinates must not restore an old graveyard proxy")
  check(ns.Test.intel[key].area == "Twin Peaks", "legacy messages retain usable area context")
end

do
  local s, ns = client()
  s.mapID, s.area, s.positions = 206, "Twin Peaks", {}
  s.bg = assert(ns.ResolveBattleground(206, 726, "cata", "standard"))
  s.tick()
  local message = "3:206:" .. key .. ",2000,7500,80,0,area,|cffff0000Twin Peaks|r"
  s.receive(message, "WHISPER")
  check(ns.Test.intel[key] == nil, "a whispered sighting is ignored")
  s.receive(message)
  local sight = ns.Test.intel[key]
  check(sight and sight.by == "Ally", "the group's sighting counts")
  check(not sight.area:find("|", 1, true), "escape codes stripped from the shared area name")
end

do
  local s, _, e = client({ unit = "target" })
  s.group, e.yards = true, 5
  s.tick()
  s.tick()
  local message = s.messages[1] and s.messages[1].message
  check(message and message:match("^3:1460:"), "outbound sightings use the v3 protocol")
  check(message:find(key .. ",1000,1000,5,0,nearby,", 1, true), "outbound sharing preserves approximate source quality")
end

do
  local s, ns = client()
  s.mapID, s.area = 206, "Twin Peaks"
  s.bg = assert(ns.ResolveBattleground(206, 726, "cata", "standard"))
  s.flags = { { 0.41, 0.63, "Alliance" } }
  s.flagPickup("The Alliance flag was picked up by Enemy!")
  local x, y = ns.AreaXY(206, "Wildhammer Stronghold")
  check(x == 0.58 and y == 0.2, "picking up a dropped midfield flag must not relocate its home base")
  check(not (s.db.observedAnchors and s.db.observedAnchors[206]),
    "a remote flag pickup is not an observation of the player's current area")
end

do
  local s, ns = client()
  s.mapID = 206
  s.bg = assert(ns.ResolveBattleground(206, 726, "cata", "standard"))
  local old = { [206] = { ["wildhammer stronghold"] = { 0.1, 0.9, 5 } } }
  s.db.anchors = old
  local x, y = ns.AreaXY(206, "Wildhammer Stronghold")
  check(x == 0.58 and y == 0.2, "legacy anchors from unqualified pickups must not override configured bases")
  check(s.db.anchors == old and old[206]["wildhammer stronghold"][1] == 0.1,
    "legacy anchor data is preserved without being trusted as a current observation")
end

do
  local s, ns = client()
  s.mapID, s.area, s.positions = 206, "Wildhammer Stronghold", {}
  s.bg = assert(ns.ResolveBattleground(206, 726, "cata", "standard"))
  s.flagAura = 23333
  s.flags = { { 0.57, 0.21, "Horde" } }
  s.tick()
  local anchor = s.db.observedAnchors and s.db.observedAnchors[206]
    and s.db.observedAnchors[206]["wildhammer stronghold"]
  check(anchor and anchor[1] == 0.57 and anchor[2] == 0.21,
    "carrying a flag observes the player's named area through its exact position")
  local x, y = ns.AreaXY(206, "Wildhammer Stronghold")
  check(x == 0.57 and y == 0.21, "qualified observed anchors take precedence over rough defaults")
end
