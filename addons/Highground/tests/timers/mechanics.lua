local support = ...
local equal = support.equal
local rules = support.rules
local scenario = support.scenario
local scenarios = support.scenarios
local twinPeaks = support.twinPeaks
local byID = support.byID
local gilneas = support.gilneas
local rowFor = support.rowFor

for _, config in ipairs({ { "retail:ab:standard", 60 }, { "cata:ab:standard", 65 },
  { "retail:ab:blitz", 30 }, { "cata:av:standard", 240 }, { "unknown:map:standard" } }) do
  local s = scenario(rules(config[2]))
  s.bg.rulesKey = config[1]
  s:pulse(0.25)
  s:scan(36)
  s:scan(37)
  equal(s.ns.Test.timers.nodes.Stables.capEnd, config[2] and s.now + config[2], config[1] .. " capture duration")
end

do
  local s = scenario()
  s:pulse(0.25)
  s:scan(39)
  equal(s.ns.Test.timers.nodes.Stables.capEnd, nil, "joining during assault preserves unknown capture start")
end

do
  local s = scenario()
  s:pulse(0.25)
  s:scan(38)
  local gy = s.ns.Test.timers.gys[1]
  gy.wave, gy.conf, gy.waveAt = s.now + 3, "exact", s.now
  local areaOnly = { team = "A", label = "Stables", wave = s.now + 3, conf = "exact" }
  s.ns.Test.timers.gys[#s.ns.Test.timers.gys + 1] = areaOnly
  s:scan(39)
  equal(s.ns.Test.timers.NextWave(gy, s.now), nil, "contested graveyard has no resurrection wave")
  equal(s.ns.Test.timers.NextWave(areaOnly, s.now), nil, "area-only sample at contested graveyard is also unavailable")
  equal(s.ns.Test.timers.GoodTimeToDie(s.now), nil, "contested graveyard cannot trigger death advice")
  s.now = s.now + 60
  s:scan(40)
  equal(gy.team, "H", "captured graveyard changes team")
  equal(gy.conf, "cap", "old owner exact evidence is discarded")
  equal(gy.wave, s.now, "new guide starts a fresh capture estimate")
  s:scan(36)
  equal(s.ns.Test.timers.nodes.Stables.owner, nil, "neutral POI clears ownership")
  equal(s.ns.Test.timers.NextWave(gy, s.now), nil, "neutral graveyard is unavailable")
end

do
  local config = rules(30)
  config.capture.holdSeconds, config.capture.resetSeconds = 45, 5
  local s = scenario(config)
  s:pulse(0.25)
  s:scan(36); s:scan(37)
  s.now = s.now + 30
  s:scan(38)
  local rows = s.ns.Test.objectiveRows(s.now)
  equal(rows[1].tag, "LOCK", "Blitz ownership phase is displayed")
  equal(rows[1].left, 45, "configured hold duration")
  s.now = s.now + 45
  rows = s.ns.Test.objectiveRows(s.now)
  equal(rows[1].tag, "RESET", "expired ownership enters reset phase")
  equal(rows[1].left, 5, "configured reset duration")
  equal(s.ns.Test.timers.nodes.Stables.owner, nil, "expired ownership stops scoring")
  s.pois[1].atlasName = "new-art"
  s:scan()
  equal(s.ns.Test.timers.nodes.Stables.owner, nil, "artwork cannot renew an expired hold")
  equal(s.ns.Test.objectiveRows(s.now)[1].tag, "RESET", "the reset still runs")
  equal(s.ns.Test.predict(s.now), nil, "unsupported Blitz future scoring is not predicted")
  s.now = s.now + 5
  equal(#s.ns.Test.objectiveRows(s.now), 0, "reset phase expires")
  s:scan(36); s:scan(37); s:scan(38)
  equal(s.ns.Test.objectiveRows(s.now)[1].tag, "LOCK", "a new assault starts another hold")
end

do
  local config = rules()
  config.resurrection.period = 20
  local s = scenario(config)
  equal(s.ns.Test.timers.NextWave({ wave = 105 }, 106), 125, "resurrection period is configured")
  config.resurrection = nil
  equal(s.ns.Test.timers.NextWave({ wave = 105 }, 106), nil, "unknown wave period is not invented")
end

do
  local s = scenario()
  s.pois = {}
  s:pulse(0.25)
  local expected = s.now + 10
  s.ns.ShareWave({ team = "A", x = 0.2, y = 0.3, label = "Stables", wave = expected })
  s:pulse(2)
  equal(#s.sent, 1, "wave is sent")
  s:event("CHAT_MSG_ADDON", "HighgroundT", s.sent[1], "INSTANCE_CHAT", "Friend")
  local gy = s.ns.Test.timers.gys[1]
  equal(s.ns.Test.timers.NextWave(gy, s.now), expected, "queue delay is subtracted before sending")
  equal(gy.conf, "shared", "network observation is not labeled locally exact")
  s.ns.ShareVote(0.2, 0.3, s.now - 8, s.now, "Stables")
  s.bg.rulesKey = "retail:test:blitz"
  s:pulse(2)
  equal(#s.sent, 1, "mode change discards outgoing observations")
  equal(#s.ns.Test.timers.gys, 0, "mode change resets wave state even on the same map")
  s.ns.Test.timers.gys[1] = { team = "A", wave = s.now + 10 }
  s.ns.MatchSerial = 2
  s:pulse(0.25)
  equal(#s.ns.Test.timers.gys, 0, "new match on the same map resets wave state")
end

do
  local s = scenario()
  s.pois = {}
  s:pulse(0.25)
  local wave = "3:93:W,A,2000,3000,100,|cffff0000Stables|r"
  s:event("CHAT_MSG_ADDON", "HighgroundT", wave, "WHISPER", "Stranger")
  equal(#s.ns.Test.timers.gys, 0, "a whispered wave is ignored")
  s:event("CHAT_MSG_ADDON", "HighgroundT", wave, "INSTANCE_CHAT", "Friend")
  local gy = s.ns.Test.timers.gys[1]
  equal(s.ns.Test.timers.NextWave(gy, s.now), s.now + 10, "the group's wave counts")
  equal(gy.label:find("|", 1, true), nil, "escape codes stripped from the shared area name")
end

do
  local s = scenario()
  s.pois = {}
  s:pulse(0.25)
  local expected = s.now + 30
  s.ns.ShareWave({ team = "A", x = 0.2, y = 0.3, label = "Stables", wave = expected })
  s.chatLockdown = true
  s:pulse(2)
  equal(#s.sent, 0, "nothing is sent during chat lockdown")
  s.chatLockdown, s.sendResult = nil, 3
  s:pulse(2)
  equal(#s.sent, 0, "a throttled wave is not sent")
  equal(s.ns.Timers.stats.sent, 0, "refused packets are not counted as sent")
  equal(s.ns.Timers.stats.unsent, 2, "lockdown and throttling are counted")
  assert(s.ns.TimersStatus():find("refused by the game 2", 1, true), "status reports refused messages")
  s.sendResult = nil
  s:pulse(2)
  equal(#s.sent, 1, "the kept wave goes out once sending is allowed")
  s:event("CHAT_MSG_ADDON", "HighgroundT", s.sent[1], "INSTANCE_CHAT", "Friend")
  equal(s.ns.Test.timers.NextWave(s.ns.Test.timers.gys[1], s.now), expected, "a late wave keeps its time")
  s:pulse(2)
  equal(#s.sent, 1, "a delivered wave is not sent again")
end

do
  local config = rules(60)
  config.scoring = { predict = true, bases = 5, noun = "base", seedRates = { [0] = 0, 1, 2, 3, 4, 5 } }
  local s = scenario(config)
  s.pois = {}
  s.scores = { "Bases: 3 Resources: 100/1500", "Bases: 2 Resources: 100/1500" }
  s:pulse(0.25)
  s.ns.Test.predict(s.now)
  local standard = s.ns.Timers.LearnedDB().rates[s.bg.rulesKey]
  assert(standard, "standard scoring cache created")
  standard[3] = 999
  s.bg.rulesKey = "retail:test:blitz"
  s:pulse(0.25)
  s.ns.Test.predict(s.now)
  equal(s.ns.Timers.LearnedDB().rates[s.bg.rulesKey][3], nil, "different mode never inherits learned standard rate")
  equal(s.ns.Timers.LearnedDB().rates[s.bg.name], nil, "legacy name-only scoring cache is unused")
end

do
  local config = rules()
  config.scoring = { predict = true, bases = 4, noun = "tower" }
  config.graveyards = { mode = "names", names = { "tower" } }
  local s = scenario(config)
  s.pois = {
    { name = "Tower", position = { x = 0.2, y = 0.3 }, textureIndex = 38 },
    { name = "Central flag", position = { x = 0.5, y = 0.5 }, textureIndex = 3 },
  }
  s.scores = { "100/1500", "100/1500" }
  s:pulse(0.25)
  s:scan()
  local scores = s.ns.Test.predict(s.now)
  equal(scores.n.A, 1, "central flag POI does not count as a resource base")
end

do
  local s = scenario()
  s.rules.objective = "flag"
  s:pulse(0.25)
  local rows = s.ns.Test.flags.rows()
  assert(rows[1].attrs.macrotext1:find("arena1,help", 1, true), "friendly macro exists before any pickup")
  assert(rows[2].attrs.macrotext2:find("arena4,harm", 1, true), "enemy focus macro covers all carrier tokens")
  s.combat = true
  s.units.arena1 = { name = "Carrier", enemy = true }
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Carrier!")
  s:pulse(0.25)
  equal(s.ns.Test.flags.carriers.H.name, "Carrier", "first pickup works during combat")
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was dropped by Carrier!")
  equal(s.ns.Test.flags.carriers.H.name, nil, "dropped flag has no carrier")
  equal(s.ns.LastEnemyCarrier(), "Carrier", "last enemy pickup outlives the drop")
  assert(rows[2].attrs.macrotext1:find("arena1,harm", 1, true), "combat pickup retains working arena macro")
  s.db.timers = false
  s:pulse(0.25)
  equal(s.env.HighgroundFlagsFrame:IsShown(), true, "disabling timers does not hide the secure flags window")
  s.combat = false
  s:event("PLAYER_REGEN_ENABLED")
  s.db.flags = false
  s:pulse(0.25)
  equal(s.env.ArenaEnemyFrames:IsShown(), true, "disabling flags restores Blizzard carrier display")
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Second!")
  equal(s.ns.LastEnemyCarrier(), "Second", "sap calls read pickups with the carrier panel off")
  s.db.sapCall = false
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Third!")
  equal(s.ns.LastEnemyCarrier(), "Second", "pickups are ignored with both features off")
end

do
  local s = scenario()
  s.rules.objective = "flag"
  s.units.arena1 = { name = "MidmatchCarrier", enemy = true }
  s:pulse(0.25)
  equal(s.ns.Test.flags.carriers.H.name, "MidmatchCarrier", "arena token restores carrier identity without chat")
  equal(s.env.ArenaEnemyFrames:IsShown(), false, "Blizzard display is hidden only after replacement exists")
  s.db.hideCarrierFrames = false
  s:pulse(0.25)
  equal(s.env.ArenaEnemyFrames:IsShown(), true, "Blizzard display kept when hiding is off")
  s.db.hideCarrierFrames = nil
  s:pulse(0.25)
  equal(s.env.ArenaEnemyFrames:IsShown(), false, "hiding resumes")
  s.active = false
  s:pulse(0.25)
  equal(s.env.ArenaEnemyFrames:IsShown(), true, "inactive addon restores Blizzard display")
  s.active = true
  s.rules.objective = "orb"
  s:pulse(0.25)
  equal(s.env.ArenaEnemyFrames:IsShown(), true, "unsupported carrier window leaves Blizzard display visible")
end

do
  local s = scenario()
  s.rules.objective = "flag"
  s.combat = true
  s:pulse(0.25)
  equal(s.ns.Test.flags.rows(), nil, "secure carrier controls wait for out-of-combat creation")
  equal(s.env.ArenaEnemyFrames:IsShown(), true, "missing replacement does not hide Blizzard display")
end

do
  local s = scenario()
  s.rules.objective = "flag"
  s.env.ArenaEnemyFrames.alpha = 0.4
  s:pulse(0.25)
  s.db.flags = false
  s:pulse(0.25)
  equal(s.env.ArenaEnemyFrames:GetAlpha(), 0.4, "carrier display restores its original alpha")
end

do
  local config = rules(60)
  config.capture.contestedAtlases = { ["capPts-refinery-assaulted-horde"] = "H" }
  config.graveyards = { mode = "names", names = { "refinery" }, exclude = { "flag" } }
  local s = scenario(config)
  s.pois = { { name = "Refinery", position = { x = 0.2, y = 0.3 }, atlasName = "owned", factionID = 469 } }
  s:pulse(0.25)
  s:scan()
  s.pois[1].atlasName, s.pois[1].factionID = "capPts-refinery-assaulted-horde", nil
  s:scan()
  equal(s.ns.Test.timers.nodes.Refinery.capEnd, s.now + 60, "configured contested atlases start capture timers")
  s.pois[1].atlasName = "unknown"
  s:scan()
  equal(s.ns.Test.timers.nodes.Refinery.owner, nil, "unknown atlas does not invent ownership")
  equal(s.ns.Test.HasGraveyard("Refinery flag"), false, "configured graveyard exclusions are respected")
  equal(s.ns.Test.HasGraveyard("Refinery"), true, "configured graveyard names are respected")
  config.graveyards.mode = "none"
  equal(s.ns.Test.HasGraveyard("Refinery"), false, "maps without node graveyards do not invent them")
end

do
  local s = scenario()
  s:pulse(0.25)
  s:scan(36); s:scan(39)
  local function markerCount()
    local count = 0
    for _, item in ipairs(s.mapLayer(s.map)) do
      if item.n or item.cap then count = count + 1 end
    end
    return count
  end
  equal(markerCount(), 1, "an assault is on the map")
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Horde has taken the Stables!")
  equal(markerCount(), 0, "a completed assault leaves the map immediately")
end

-- Cross-faction games draw contested icons and announce on the assaulter's
-- character faction. The assaulter's team (you play Alliance here) wins.
do
  local s = scenario()
  s.ns.EnemyKeyByName = function(name) return name == "Foe" and "Foe-Realm" or nil end
  s:pulse(0.25)
  s:scan(36)
  s:scan(37) -- Alliance-contested icon
  s:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "Foe has assaulted the stables!")
  equal(s.ns.Test.timers.nodes.Stables.assault, "H", "enemy assaulter's team overrides the icon's faction")
  s.now = s.now + 65
  s:scan(38) -- Alliance-owned icon, drawn by the assaulter's character faction
  equal(s.ns.Test.timers.nodes.Stables.owner, "H", "capture belongs to the assaulter's team")
end

do
  local s = scenario()
  s.units.party1 = { name = "Buddy" }
  s.env.GetNumGroupMembers = function() return 2 end
  s:pulse(0.25)
  s:scan(36)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Buddy claims the stables!")
  s:scan(39) -- Horde-contested icon after the announcement
  equal(s.ns.Test.timers.nodes.Stables.assault, "A", "teammate assault is yours whatever the icon says")
end

do
  local s = scenario()
  s:pulse(0.25)
  s:scan(36)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Stranger has assaulted the stables!")
  s:scan(39)
  equal(s.ns.Test.timers.nodes.Stables.assault, "H", "unknown assaulter keeps the icon's team")
end

do
  local s = scenario()
  s:pulse(0.25)
  local T = s.ns.Timers
  local function receive(msg)
    s:event("CHAT_MSG_ADDON", "HighgroundT", "3:93:" .. msg, "INSTANCE_CHAT", "Friend")
  end
  local before = #T.gys
  receive("W,H,10001,2000,53,Outside;W,H,1,1,34extra;W,H,0,0,-12,Early;W,H,1,2,99999,Huge")
  equal(#T.gys, before, "invalid timing, separators or coordinates never create a graveyard")
  receive("W,H,2000,3000,90,Stables")
  local g = T.gys[#T.gys]
  equal(g.wave, s.now + 9, "subsequent valid data works")
  receive("V,2000,3000,80,74,Stables;V,2000,3000,7,0,Stables")
  equal(g.votes, 1, "stale votes cannot reinforce a current observation")
end

do
  local s = scenario()
  s:pulse(0.25)
  local T = s.ns.Timers
  local g = { team = "A", x = 0.2, y = 0.3, label = "Stables", wave = s.now + 15 }
  s.ns.ShareWave(g)
  s.sendResult = 3
  T.Flush()
  equal(#T.outbox, 1, "first refusal is kept")
  g.wave = s.now + 19
  s.ns.ShareWave(g, true)
  equal(#T.outbox, 1, "latest revival replaces the refused countdown")
  s.sendResult = nil
  T.Flush()
  assert(s.sent[1]:find("W,A,2000,3000,190,Stables", 1, true))
  s.ns.ShareWave(g, true)
  T.ClearWave(g)
  T.Flush()
  equal(#s.sent, 1, "a lost graveyard cancels the queued wave")
  s.ns.ShareVote(0.2, 0.3, s.now - 4, s.now, "Stables")
  s.now = s.now + 31
  T.Flush()
  equal(#s.sent, 1, "a missed vote expires after a wave cycle")
  g.wave = s.now + 8
  g.label = string.rep("É", 200)
  s.ns.ShareWave(g, true)
  T.Flush()
  equal(s.sent[2], "3:93:W,A,2000,3000,80,", "position replaces the whole oversized label")
  s.ns.ShareWave(g, true)
  s.sendResult = 7
  T.Flush()
  equal(#T.outbox, 0, "a permanent refusal does not block future attempts")
  s.sendResult = nil
  s.ns.ShareWave(g, true)
  for i = 1, 40 do s.ns.ShareVote(0.2, 0.3, s.now - 4, s.now, "Vote" .. i) end
  equal(#T.outbox, 10, "large groups stay within the buffer")
  equal(T.outbox[1].g, g, "enemy votes cannot push out your own wave")
  T.Flush()
  equal(s.sent[3]:sub(1, 9), "3:93:W,A,", "own wave still sent first")
  s.db.intelShare = false
  s.ns.ShareVote(0.2, 0.3, s.now - 3, s.now, "Stables")
  s.ns.ShareWave(g, true)
  equal(#T.outbox, 0, "disabled sharing never queues observations")
end
