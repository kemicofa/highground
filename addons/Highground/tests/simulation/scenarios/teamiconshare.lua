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

for _, build in ipairs({ 40402, 120100, 16001 }) do
  local function group(leader)
    local s = new(build == 40402 and "cata" or "retail", {}, function(_, e)
      e.GetBuildInfo = function() return "x", "1", "Dec", build end
    end)
    party(s, leader)
    s:advance(8.5)
    s.env.wipe(s.sent)
    return s, s.ns.Core
  end

  test(build .. " a lost member request retries once the game accepts it", function()
    local s, C = group("party1")
    s.sendResult = 3
    s:event("GROUP_JOINED"); s:advance(2.1)
    equal(#sent(s), 0, "throttled")
    s.sendResult = nil; s:advance(C.TEAM_ICON_RETRY + 0.1)
    equal(#sent(s), 1, "one request after recovery")
    equal(sent(s)[1].message, "R", "asked the leader")
    s:advance(10); equal(#sent(s), 1, "no polling")
    s:assertHealthy()
  end)

  test(build .. " retries wait without native timers and stop after the latest edit", function()
    local s, C = group()
    s.env.C_Timer = nil
    local attempts, send = 0, s.env.C_ChatInfo.SendAddonMessage
    s.env.C_ChatInfo.SendAddonMessage = function(prefix, ...)
      if prefix == PREFIX then
        attempts = attempts + 1
        if attempts < 3 then return 3 end
      end
      return send(prefix, ...)
    end
    assert(C.SetTeamIcon("party1", "flag"))
    s:advance(0.5)
    equal(attempts, 1, "no synchronous retry loop")
    s:advance(5)
    equal(attempts, 2, "one delayed retry")
    assert(C.SetTeamIcon("party1", "scout")); s:advance(0.5)
    equal(#sent(s), 1, "a new edit supersedes the older retry")
    assert(sent(s)[1].message:find(",scout,", 1, true))
    s:advance(6); equal(attempts, 3, "the older retry was retired")
    s:assertHealthy()
  end)

  test(build .. " incomplete and superseded updates preserve the newest complete marks", function()
    local s, C = group("party1")
    local me = C.CanonUnit("player")
    local function send(header, icon) from(s, "party1", header .. me .. "," .. icon .. ",1") end
    send("1:4:1/1::", "flag")
    send("1:6:2/2::", "scout")
    send("1:5:1/1::", "caster")
    equal(C.TeamIconMarks()[me].icon, "flag", "an older packet cannot undo newer partial work")
    from(s, "party1", "1:6:1/2::" .. C.CanonUnit("party3") .. ",healer,3")
    equal(C.TeamIconMarks()[me].icon, "scout", "a newer update can arrive in reverse order")
    send("1:5:1/1::", "tank")
    equal(C.TeamIconMarks()[me].icon, "scout", "an old revision cannot roll back a completed update")
    from(s, "party1", "1:7:1/1::" .. me .. ",tank,0")
    from(s, "party1", "1:7:1/1::" .. me .. ",tank,99999")
    from(s, "party1", "1:7:1/1::garbage")
    from(s, "party1", "1:7:1/1::" .. me .. ",tank,2;" .. me .. ",flag,1")
    from(s, "party1", "1:99999999999999999999999999:1/1::")
    equal(C.TeamIconMarks()[me].icon, "scout", "malformed updates leave existing marks intact")
    from(s, "party1", "1:7:1/1::")
    equal(next(C.TeamIconMarks()), nil, "valid empty snapshot clears marks")
    s:assertHealthy()
  end)

  test(build .. " leadership and group changes invalidate partial updates and old requests", function()
    local s, C = group("party1")
    local me = C.CanonUnit("player")
    from(s, "party1", "1:20:1/1::" .. me .. ",scout,1")
    from(s, "party1", "1:21:1/2::" .. me .. ",healer,1")
    s.env.UnitIsGroupLeader = function(unit) return unit == "party2" end
    s:event("PARTY_LEADER_CHANGED")
    from(s, "party1", "1:21:2/2::" .. C.CanonUnit("party3") .. ",tank,1")
    equal(C.TeamIconMarks()[me].icon, "scout", "no stale changes")
    from(s, "party2", "1:1:1/1::" .. me .. ",defense,2")
    equal(C.TeamIconMarks()[me].icon, "defense", "new leader has their own revision counter")
    s:advance(6)
    equal(#sent(s), 0, "the new leader already sent the whole update")
    s:event("GROUP_JOINED")
    s.env.IsInGroup = function() return false end; s:event("GROUP_LEFT")
    s:advance(6)
    equal(#sent(s), 0, "no old request after leaving")
    from(s, "party2", "1:2:1/1::" .. me .. ",defense,1")
    equal(next(C.TeamIconMarks()), nil, "late group messages stay dropped")
    s:assertHealthy()
  end)

  test(build .. " an edit can overtake a delayed resend and final refusals stop", function()
    local s, C = group()
    assert(C.SetTeamIcon("party2", "healer")); s:advance(0.5)
    from(s, "party1", "R")
    assert(C.SetTeamIcon("party1", "tank")); s:advance(0.5)
    equal(#sent(s), 2, "a leader edit is not held for the five-second resend deadline")
    s:advance(6)
    equal(#sent(s), 2, "no redundant resend")
    s.sendResult = 2
    assert(C.SetTeamIcon("party1", "caller")); s:advance(0.5)
    s.sendResult = nil; s:advance(6)
    equal(#sent(s), 2, "permanent refusal does not cause a retry loop")
    s:assertHealthy()
  end)
end

test("a throttled raid resumes at the first unsent part", function()
  local s, m = new("retail"), new("retail")
  for _, sim in ipairs({ s, m }) do
    sim.members, sim.raid = 40, true
    sim.env.IsInGroup = function(kind) return kind ~= sim.env.LE_PARTY_CATEGORY_INSTANCE end
    for i = 1, 40 do
      sim.units["raid" .. i] = { name = "Teammate" .. i, guid = "Player-" .. i, classID = 5 }
    end
  end
  s.units.raid1, m.units.raid1 = s.units.player, s.units.player
  m.units.player, m.units.raid2 = m.units.raid2, s.units.raid2
  s.env.UnitIsGroupLeader = function(unit) return unit == "player" or unit == "raid1" end
  m.env.UnitIsGroupLeader = function(unit) return unit == "raid1" end
  local send, nextSend = s.env.C_ChatInfo.SendAddonMessage, 0
  s.env.C_ChatInfo.SendAddonMessage = function(prefix, text, channel, ...)
    if prefix == PREFIX then
      if s.now < nextSend then return 3 end
      nextSend = s.now + 4.9
      m:event("CHAT_MSG_ADDON", PREFIX, text, channel, s.ns.Core.CanonUnit("player"))
    end
    return send(prefix, text, channel, ...)
  end
  for i = 1, 40 do assert(s.ns.Core.SetTeamIcon("raid" .. i, "defense")) end
  for _ = 1, 8 do s:advance(5); m:advance(5) end
  local out = sent(s)
  local total = tonumber(out[1].message:match("/(%d+):"))
  equal(#out, total, "only unsent parts retried")
  for i, message in ipairs(out) do
    assert(#message.message <= 255 and message.message:find("^1:40:" .. i .. "/"))
  end
  local count = 0
  for _ in pairs(m.ns.Core.TeamIconMarks()) do count = count + 1 end
  equal(count, 40, "the entire raid arrives")
  s:assertHealthy(); m:assertHealthy()
end)

test("a missing fragment asks for a full replacement only after a quiet interval", function()
  local s = new("retail")
  party(s, "party1")
  s:advance(8); s.env.wipe(s.sent)
  from(s, "party1", "1:6:2/2::Me-Realm,scout,1")
  s:advance(10.2)
  equal(#sent(s), 1, "one repair request")
  from(s, "party1", "1:6:1/2::Brann-Realm,flag,2")
  equal(next(s.ns.Core.TeamIconMarks()), nil, "the expired part cannot complete the new transfer")
  from(s, "party1", "1:6:2/2::Me-Realm,healer,3"); s:advance(11)
  equal(s.ns.Core.TeamIconMarks()["Me-Realm"].icon, "healer", "fresh snapshot accepted")
  equal(#sent(s), 1, "complete update retires the retry")
  s:assertHealthy()
end)

test("the leader's revision can wrap without an old packet rolling it back", function()
  local s = new("retail")
  party(s, "party1")
  local C = s.ns.Core
  from(s, "party1", "1:2147483647:1/1::Me-Realm,flag,1")
  from(s, "party1", "1:1:1/1::Me-Realm,caller,1")
  from(s, "party1", "1:2147483647:1/1::Me-Realm,flag,1")
  equal(C.TeamIconMarks()["Me-Realm"].icon, "caller", "new cycle")
  s:assertHealthy()
end)
