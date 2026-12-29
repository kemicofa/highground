local test, new, equal = ...

-- Team icons travel from the group leader to the group (core/TeamIconShare.lua);
-- automatic role icons fill in the rest on each client (core/TeamIconRules.lua).

local PREFIX = "HighgroundG"

-- Your party outside a match. leader names the leading token ("player" by
-- default). party1 is a warrior, party2 a priest, party3 a warrior.
local function party(sim, leader)
  leader = leader or "player"
  sim.members = 4
  local units = {
    party1 = { name = "Brann", classID = 1, guid = "Player-1-01" },
    party2 = { name = "Lunara", classID = 5, guid = "Player-1-02" },
    party3 = { name = "Axel", classID = 1, guid = "Player-1-03" },
  }
  for token, unit in pairs(units) do sim.units[token] = unit end
  sim.env.IsInGroup = function(kind) return kind ~= sim.env.LE_PARTY_CATEGORY_INSTANCE end
  sim.env.UnitIsGroupLeader = function(unit) return unit == leader end
  return units
end

local function sent(sim, prefix)
  local list = {}
  for _, m in ipairs(sim.sent) do if m.prefix == (prefix or PREFIX) then list[#list + 1] = m end end
  return list
end

local function from(sim, token, text, channel)
  sim:event("CHAT_MSG_ADDON", PREFIX, text, channel or "PARTY", sim.ns.Core.CanonUnit(token))
end

test("The leader sends every change to the party; members ask when they arrive", function()
  local sim = new("retail")
  local C = sim.ns.Core
  party(sim)
  local brann = C.CanonUnit("party1")
  C.SetTeamIcon("party1", "flag")
  C.SetTeamIcon("party2", "healer")
  sim:advance(0.5)
  local out = sent(sim)
  equal(#out, 1, "two edits in a row go out once")
  equal(out[1].channel, "PARTY", "on the party channel")
  assert(out[1].message:find("^1:2:1/1::"), "change 2, one part, no rule: " .. out[1].message)
  assert(out[1].message:find(brann .. ",flag,1", 1, true), "with the warrior's icon")
  C.SetTeamIcon("party3", "caller"); sim:advance(0.5)
  assert(sent(sim)[2].message:find("^1:3:1/1::"), "the next change, still with no rule")

  from(sim, "party2", "R"); from(sim, "party3", "R")
  sim:advance(6)
  equal(#sent(sim), 3, "requests in a burst are answered once")
  assert(sent(sim)[3].message:find("^1:3:"), "with the same change")

  sim.sendResult = 3 -- throttled
  C.SetTeamIcon("party3", "tank"); sim:advance(0.5)
  equal(#sent(sim), 3, "refused")
  sim.sendResult = nil; sim:advance(5.1)
  equal(#sent(sim), 4, "and sent again a little later")

  sim:join()
  sim:event("GROUP_ROSTER_UPDATE"); sim:advance(6)
  equal(#sent(sim), 4, "nothing is sent in a match")
  sim:assertHealthy()
end)

test("Members take the leader's icons and nobody else's", function()
  local sim = new("retail")
  local C = sim.ns.Core
  party(sim, "party1")
  local me, brann, lunara = C.CanonUnit("player"), C.CanonUnit("party1"), C.CanonUnit("party2")
  sim:event("GROUP_JOINED"); sim:advance(2.1)
  equal(sent(sim)[1].message, "R", "a new member asks the leader")

  from(sim, "party2", "1:9:1/1::" .. me .. ",tank,1")
  equal(next(C.TeamIconMarks()), nil, "a member who doesn't lead is ignored")
  from(sim, "party1", "1:9:1/1::" .. me .. ",tank,1", "INSTANCE_CHAT")
  equal(next(C.TeamIconMarks()), nil, "so is a battleground's instance chat")

  from(sim, "party1", "1:4:1/2::" .. me .. ",tank,1")
  equal(next(C.TeamIconMarks()), nil, "half a change waits")
  from(sim, "party1", "1:4:2/2::" .. lunara .. ",healer,2;" .. brann .. ",bogus,1")
  equal(C.TeamIconMarks()[me].icon, "tank", "both parts arrived")
  equal(C.TeamIconMarks()[lunara].color, 2, "with the leader's colours")
  equal(C.TeamIconMarks()[brann], nil, "unknown icons are skipped")
  equal(C.TeamIconLock(), "leader", "a member still can't change them")

  from(sim, "party1", "1:5:1/1:role:")
  equal(next(C.TeamIconMarks()), nil, "a later change replaces everything; an older leader's rule is ignored")
  from(sim, "party1", "1:6:1/1::" .. me .. ",flag,1")

  sim:join()
  sim:event("GROUP_LEFT", 2)
  equal(C.TeamIconMarks()[me].icon, "flag", "kept through a battleground")
  sim:assertHealthy()
end)

test("A raid's icons fit in several messages and arrive whole on a member's client", function()
  local leader = new("retail")
  local member = new("retail")
  local names = {}
  for i = 1, 30 do names[i] = "Teammate" .. string.char(64 + (i - 1) % 26 + 1) .. i end
  for _, sim in ipairs({ leader, member }) do
    sim.raid, sim.members = true, 31
    sim.env.IsInGroup = function(kind) return kind ~= sim.env.LE_PARTY_CATEGORY_INSTANCE end
    sim.env.IsInRaid = function() return true end
    sim.units.raid31 = sim.units.player
    for i, name in ipairs(names) do sim.units["raid" .. i] = { name = name, classID = 1 + i % 9, guid = "Player-1-" .. i } end
  end
  leader.env.UnitIsGroupLeader = function(unit) return unit == "player" or unit == "raid31" end
  -- The member's client sees the leader as raid1.
  member.units.player.name = "Zed"
  member.units.raid1 = { name = "Me", classID = 8, guid = "Player-1-99" }
  member.env.UnitIsGroupLeader = function(unit) return unit == "raid1" end
  for i = 1, 30 do leader.ns.Core.SetTeamIcon("raid" .. i, i % 2 == 0 and "squadA" or "squadB") end
  leader:advance(0.5)
  local out = sent(leader)
  assert(#out >= 2, "more than one message: " .. #out)
  for _, m in ipairs(out) do
    equal(m.channel, "RAID", "on the raid channel")
    member:event("CHAT_MSG_ADDON", PREFIX, m.message, m.channel, "Me")
  end
  local count, marks = 0, member.ns.Core.TeamIconMarks()
  for _ in pairs(marks) do count = count + 1 end
  equal(count, 30, "every icon arrives")
  member:assertHealthy()
end)

test("Automatic role icons: the role Highground knows, else the class; the leader's icons first", function()
  local sim = new("retail")
  local C, W = sim.ns.Core, sim.ns.TeamIcons
  local units = party(sim)
  local brann, axel, lunara = C.CanonUnit("party1"), C.CanonUnit("party3"), C.CanonUnit("party2")
  units.party2.role = "HEALER"
  units.party1.role = "TANK"
  sim:event("GROUP_ROSTER_UPDATE")
  local icons = C.TeamIconsResolved()
  equal(icons[brann].icon, "tank", "the tank role, on by default")
  assert(icons[brann].auto, "automatically")
  equal(icons[lunara].icon, "healer", "the healer role")
  equal(icons[axel].icon, "melee", "a warrior's damage specs are all melee")
  equal(icons[C.CanonUnit("player")].icon, "caster", "a mage casts")
  sim.units.party3 = { name = "Sylra", classID = 11, guid = "Player-1-05" }
  sim:event("GROUP_ROSTER_UPDATE")
  equal(C.TeamIconsResolved()[C.CanonUnit("party3")].icon, "DRUID", "a druid's damage specs are mixed: the class icon")

  -- A priest seen as Holy, then unmarked by hand: no longer a healer.
  units.party2.role = nil
  sim.ns.Scope.Saved("healerTags", "social")[lunara] = { healer = true, by = "inspect", spec = 257, t = 1 }
  C.TeamIconsChanged()
  equal(C.TeamIconsResolved()[lunara].icon, "healer", "Holy: the Healer icon")
  sim.ns.Scope.Saved("healerTags", "social")[lunara] = { healer = false, by = "hand", spec = 257, t = 2 }
  C.TeamIconsChanged()
  assert(C.TeamIconsResolved()[lunara].icon ~= "healer", "unmarked by hand: not the Healer icon")

  -- Each battleground size keeps its own switches.
  sim.env.HighgroundDB.teamIconAuto = false
  sim.ns.CharacterSettings.Changed()
  equal(C.TeamIconsResolved()[brann], nil, "another size's switches apply at once")
  sim.env.HighgroundDB.teamIconAuto = nil
  sim.ns.CharacterSettings.Changed()

  C.SetTeamIcon("party1", "flag")
  equal(C.TeamIconsResolved()[brann].icon, "flag", "the leader's icon beats the role")
  C.SetTeamIcon("party1", "none")
  equal(C.TeamIconsResolved()[brann], nil, "none hides even the automatic icon")
  sim:command("icon Brann clear")
  equal(C.TeamIconsResolved()[brann].icon, "tank", "clear gives back the role icon")
  assert(sim.messages[#sim.messages]:find("automatic team icon", 1, true), "and says so")

  sim:command("icons auto off")
  equal(C.TeamIconsResolved()[brann], nil, "/hg icons auto off: no automatic icons")
  sim:command("icons auto")
  assert(sim.messages[#sim.messages]:find("Automatic role icons: OFF", 1, true), "/hg icons auto tells the state")
  sim:command("icons auto bogus")
  assert(sim.messages[#sim.messages]:find("/hg icons auto on", 1, true), "an unknown value is explained")

  -- Dungeons and raids: Blizzard's raid frames show roles there already.
  equal(C.On("teamIconPvE"), false, "Automatic icons in dungeons and raids starts off")
  sim:command("icons auto on")
  local inInstance = sim.env.IsInInstance
  sim.env.IsInInstance = function() return true, "party" end
  sim:event("PLAYER_ENTERING_WORLD", false, false)
  equal(C.TeamIconsResolved()[lunara], nil, "so a dungeon shows no automatic icons")
  local sylra = C.CanonUnit("party3")
  C.MarkTeamIcon(C.TeamIconMarks(), sylra, "caller"); C.TeamIconsChanged()
  equal(C.TeamIconsResolved()[sylra].icon, "caller", "the leader's icons still show")
  sim:command("icons dungeons on")
  assert(sim.messages[#sim.messages]:lower():find("automatic icons in dungeons and raids: on", 1, true), "/hg icons dungeons on says so")
  assert(C.TeamIconsResolved()[lunara], "and brings them in")
  sim:command("icons dungeons off")
  sim:command("icons auto off")
  C.MarkTeamIcon(C.TeamIconMarks(), sylra, nil)
  sim.env.IsInInstance = inInstance
  sim:event("PLAYER_ENTERING_WORLD", false, false)

  sim.env.IsInGroup = function() return false end
  sim.members = 1
  sim:event("GROUP_ROSTER_UPDATE")
  equal(next(C.TeamIconsResolved()), nil, "alone, nobody gets an automatic icon")
  sim.env.IsInGroup = function(kind) return kind ~= sim.env.LE_PARTY_CATEGORY_INSTANCE end
  sim.members = 4
  sim:event("GROUP_ROSTER_UPDATE")

  sim:command("icons")
  local auto = W.win.auto
  equal(auto:GetChecked(), false, "the window shows your switch")
  assert(not W.win.everyone:IsEnabled(), "the whole team needs automatic icons")
  auto:Click()
  equal(C.On("teamIconAuto"), true, "and changes it")
  assert(W.win.everyone:IsEnabled(), "which enables the whole team")
  equal(W.win.dungeons:GetChecked(), false, "dungeons and raids starts off in the window too")
  W.win.dungeons:Click()
  equal(C.On("teamIconPvE"), true, "and the window turns it on")
  assert(W.win.list.rows[1].note:GetText():find("automatic", 1, true), "rows say which icons are automatic")
  W.Close()
  sim:assertHealthy()
end)

test("a refused delay cannot strand the leader's next icon update", function()
  local s = new("retail")
  party(s)
  s.env.C_Timer.After = function() return false end
  s.env.C_Timer.NewTimer = nil
  assert(s.ns.Core.SetTeamIcon("party1", "flag"))
  s:advance(0.5)
  equal(#sent(s), 1, "the current group gets the changed icon")
  s:assertHealthy()
end)
