-- Count native work rather than asserting machine-dependent frame times.
jit.off()
local t = dofile("../../tools/harness.lua")("reputation performance")
local F = dofile("tests/reputation/fixture.lua")
local LargeRoster = dofile("tests/reputation/performance_fixture.lua")
dofile("../../tests/reputation_idle_ui.lua")()
dofile("../../tests/reputation_roster_idle.lua")()

for _, addon in ipairs({ "Highground" }) do
  for _, guild in ipairs({ false, true }) do
    t.test(addon .. (guild and " guild" or " community") .. " discovery stays bounded while UI is closed", function()
      local s, counts = LargeRoster(addon, guild)
      local W = F.W(s)
      s.now = s.now + 3
      local reads, lists, flags = counts()
      W.Tick()
      t.equal(W.Count(W.probes), guild and 0 or 20, "guild announcements get a grace period; communities discover native moderators")
      if guild then t.equal(#W.outbox, 0, "guild entry does not immediately whisper every officer") end
      t.equal(next(W.communities), nil, "no opt-in or UI activity needed to exercise the regression")
      local discovered, enumerated, permissions = counts()
      assert(discovered - reads < 2000, "initial discovery reads the roster once, not once per moderator")
      assert(enumerated - lists <= 2, "discovery enumerates a bounded number of rosters")
      assert(permissions - flags < 2500, "discovery reads guild permissions once per member")
      for _ = 1, 10 do s.now = s.now + 0.2; W.Tick() end
      local idleReads, idleLists, idleFlags = counts()
      assert(idleReads - discovered < 2000, "idle checks scale with queued recipients, not roster size times recipients")
      t.equal(idleLists, enumerated, "idle delivery checks do not enumerate or sort the roster")
      assert(idleFlags - permissions < 4000, "idle guild checks read only recipient permissions")
      collectgarbage("collect")
      collectgarbage("stop")
      local memory = collectgarbage("count")
      for _ = 1, 300 do s.now = s.now + 0.2; W.Tick() end
      local allocated = collectgarbage("count") - memory
      collectgarbage("restart")
      assert(allocated < 2048, "a full minute of discovery/retries stays below 2 MiB, got " .. allocated .. " KiB")
      idleReads, idleLists, idleFlags = counts()
      s:event(guild and "GUILD_ROSTER_UPDATE" or "CLUB_MEMBER_PRESENCE_UPDATED", 42, 2)
      local eventReads, eventLists, eventFlags = counts()
      assert(eventReads - idleReads < 6000, "native roster events do not cause recipient-by-roster scans")
      assert(eventLists - idleLists <= 2, "native events enumerate once even with bounty delivery enabled")
      assert(eventFlags - idleFlags < 4000, "guild events do not rebuild all members per queued message")
      s:assertHealthy()
    end)
  end
end

t.test("unanswered discovery releases the queue and causes no idle membership checks", function()
  local s, counts = LargeRoster("Highground")
  local W = F.W(s)
  s.now = s.now + 3; W.Tick()
  for _ = 1, 30 do s.now = s.now + 0.2; W.Tick() end
  t.equal(#W.outbox, 0, "best-effort discovery does not wait for transport acknowledgements")
  local before = counts()
  for _ = 1, 10 do s.now = s.now + 0.2; W.Tick() end
  t.equal(counts(), before, "waiting for acknowledgements performs no member reads")
  t.equal(#W.outbox, 0, "an absent addon cannot retain a retry job")
end)

for _, paused in ipairs({ false, true }) do
  t.test((paused and "paused" or "followed") .. " saved organizations do not trigger idle permission sweeps", function()
    local native = F.native("Owner")
    native[42].members["Owner-Realm"].presence = 3
    native[42].members["Moderator-Realm"].presence = 3
    native[43] = { name = "Second saved community", members = native[42].members }
    local s = F.new("Member", { native = native })
    local W, O = F.W(s), s.ns.Organizations
    for _, id in ipairs({ "club:42", "club:43" }) do
      local c = assert(W.Follow(id))
      if paused then W.Disable(c) end
    end
    s:advance(15) -- let the initial discovery and randomized login sync finish
    t.equal(W.Count(W.communities), 2, "saved memberships remain present")
    t.equal(#W.outbox, 0, "no outgoing packets")
    t.equal(W.Count(W.probes), 0, "no pending moderator discovery")
    local lists, members, list, member = 0, 0, O.List, O.Member
    O.List = function(...) lists = lists + 1; return list(...) end
    O.Member = function(...) members = members + 1; return member(...) end
    collectgarbage("collect")
    collectgarbage("stop")
    local memory = collectgarbage("count")
    for _ = 1, 300 do s.now = s.now + 0.2; W.Tick() end
    local allocated = collectgarbage("count") - memory
    collectgarbage("restart")
    t.equal(lists, 0, "idle transport does not rebuild organization descriptors")
    t.equal(members, 0, "idle transport does not re-read every saved membership")
    assert(allocated < 128, "idle saved memberships stay below 128 KiB/min, got " .. allocated .. " KiB")
    s:assertHealthy()
  end)
end

for _, addon in ipairs({ "Highground" }) do
  t.test(addon .. " ignores other units' guild updates without invalidating discovery", function()
    local s, counts = LargeRoster(addon)
    local W, events, requests = F.W(s), 0, 0
    s:advance(5)
    s.ns.Organizations.Listen(function() events = events + 1 end)
    s.env.GuildRoster = function() requests = requests + 1 end
    local reads, lists = counts()
    local queued, discovery, index = W.outbox[1], W.nextDiscovery, {}
    W.index = index
    for _ = 1, 100 do
      s:event("PLAYER_GUILD_UPDATE", "nameplate1")
      s:event("PLAYER_GUILD_UPDATE", "party1")
    end
    local afterReads, afterLists = counts()
    t.equal(afterReads, reads, "unrelated units cause no roster reads")
    t.equal(afterLists, lists, "unrelated units cause no roster enumeration")
    t.equal(events, 0, "feature listeners are not woken")
    t.equal(requests, 0, "unrelated units do not request our guild roster")
    t.equal(W.outbox[1], queued, "pending discovery is preserved")
    t.equal(W.nextDiscovery, discovery, "unrelated units cannot restart discovery")
    t.equal(W.index, index, "unrelated units do not invalidate blacklist data")
    s:event("PLAYER_GUILD_UPDATE", "player")
    t.equal(events, 1, "our own guild update still reaches the features")
    t.equal(#W.outbox, 0, "our own membership change still cancels transfers")
    s:assertHealthy()
  end)

  t.test(addon .. " presence bursts inspect the changed member without rebuilding rosters", function()
    local s, counts = LargeRoster(addon)
    local W = F.W(s)
    assert(W.Follow("club:42"))
    s:advance(5)
    local reads, lists = counts()
    local discovery, sync = W.nextDiscovery, W.nextSync
    for _ = 1, 50 do
      s:event("CLUB_MEMBER_PRESENCE_UPDATED", 42, 2)
      s:event("CLUB_MEMBER_PRESENCE_UPDATED", 42, 900)
    end
    local afterReads, afterLists = counts()
    assert(afterReads - reads <= 100, "one native member read per unchanged presence event")
    t.equal(afterLists, lists, "presence events never enumerate the roster")
    t.equal(W.nextDiscovery, discovery, "presence events do not reschedule full discovery")
    t.equal(W.nextSync, sync, "unchanged presence cannot force another subscribed roster scan")
    local name = "Player0002-Realm"
    local first = assert(W.probes["club:42:" .. name]).request
    s.native[42].members[name].presence = 3
    s:event("CLUB_MEMBER_PRESENCE_UPDATED", 42, 2)
    t.equal(W.probes["club:42:" .. name], nil, "offline status retires the probe")
    s.native[42].members[name].presence = 1
    s:event("CLUB_MEMBER_PRESENCE_UPDATED", 42, 2)
    assert(W.probes["club:42:" .. name].request ~= first, "returning moderator gets a fresh check immediately")
    s:assertHealthy()
  end)
end

t.test("community bounty broadcasts stop encoding when the transport is full", function()
  local s, counts = LargeRoster("Highground")
  local B, encoded = s.ns.Bounty, 0
  local P = B.Public
  local encode = P.Encode
  P.Encode = function(...) encoded = encoded + 1; return encode(...) end
  collectgarbage("collect")
  collectgarbage("stop")
  local memory, reads = collectgarbage("count"), counts()
  assert(B.RequestSync("club:42"))
  local allocated = collectgarbage("count") - memory
  collectgarbage("restart")
  t.equal(#P.outbox, 128, "existing transport capacity is unchanged")
  t.equal(encoded, 128, "only admissible recipients require encoding")
  assert(counts() - reads < 400, "recipient authorization stops once the queue is full")
  assert(allocated < 1024, "large community request stays below 1 MiB, got " .. allocated .. " KiB")
  local before, lists = counts()
  local ok, reason = B.RequestSync("club:42")
  assert(not ok and reason == "busy", "a full transport does not pretend a sync has started")
  local after, scans = counts()
  t.equal(after, before, "no member reads at capacity")
  t.equal(scans, lists, "no roster scans at capacity")
  s:assertHealthy()
end)

t.test("community sync addresses eligible members once each within the transport budget", function()
  local s = LargeRoster("Highground", false, 300)
  local B, reached = s.ns.Bounty, {}
  s.native[42].members["Player0002-Realm"].presence = 3
  assert(B.RequestSync("club:42"))
  t.equal(#B.Public.outbox, 128, "the first request fills one transport window")
  for _, item in ipairs(B.Public.outbox) do
    local name = item.route.target
    assert(name ~= B.Me() and name ~= "Player0002-Realm", "self and offline members are skipped")
    assert(not reached[name], "only one request per eligible recipient")
    reached[name] = true
  end
  s:assertHealthy()
end)

t.test("successive bounty syncs reach beyond the first transport window", function()
  local s = LargeRoster("Highground", false, 300)
  local B, reached, count = s.ns.Bounty, {}, 0
  for _ = 1, 3 do
    assert(B.RequestSync("club:42"))
    assert(#B.Public.outbox <= 128, "the message budget stays bounded")
    for _, item in ipairs(B.Public.outbox) do
      local name = item.route.target
      if not reached[name] then count, reached[name] = count + 1, true end
    end
    s.env.wipe(B.Public.outbox) -- the previous round drained
  end
  t.equal(count, 299, "every other online member gets a turn")
  s:assertHealthy()
end)

t.test("due communities share capacity and a roster change only clears its own queue", function()
  local s = LargeRoster("Highground")
  local B, asked = s.ns.Bounty, {}
  s.native[43] = { name = s.native[42].name, members = s.native[42].members }
  B.Organizations.Sync()
  for _, item in ipairs(B.Public.outbox) do
    local id = item.context.organization
    asked[id] = (asked[id] or 0) + 1
  end
  t.equal(asked["club:42"], 64, "first roster reserves space for the second")
  t.equal(asked["club:43"], 64, "same-name communities are distinct")
  s.native[42] = nil
  s:event("CLUB_REMOVED", 42)
  t.equal(#B.Public.outbox, 64, "unrelated requests survive a departure")
  for _, item in ipairs(B.Public.outbox) do t.equal(item.context.organization, "club:43", "live community") end
  s:assertHealthy()
end)

t.test("targeted community traffic checks a single known member and never reports an offline send", function()
  local s, counts = LargeRoster("Highground")
  local B, name = s.ns.Bounty, "Player0002-Realm"
  s.ns.Organizations.Members("club:42")
  local reads, lists = counts()
  assert(B.Send("1:Q", "club:42", name))
  local after, scans = counts()
  assert(after - reads < 5 and scans == lists, "a known address needs no full scan")
  t.equal(#B.Public.outbox, 1, "one named recipient")
  s.native[42].members[name].presence = 3
  assert(not B.Send("1:Q", "club:42", name), "offline send refused")
  B.Public.Flush()
  t.equal(#B.Public.outbox, 0, "offline recipient dropped before delivery")
  for _, packet in ipairs(s.sent) do assert(packet.target ~= name, "no offline whisper") end
  s:assertHealthy()
end)

t.test("indexed identities never retain native permissions, presence or removed members", function()
  local s, counts = LargeRoster("Highground")
  local O, members, name = s.ns.Organizations, s.native[42].members, "Player0002-Realm"
  O.Members("club:42")
  assert(O.CanModerate("club:42", name), "index resolves the current moderator")
  members[name].role = 4
  assert(not O.CanModerate("club:42", name), "demotion takes effect without waiting for an event")
  members[name].presence = 3
  assert(not O.Member("club:42", name).online, "online state is always read live")
  s.rosterLoading = true
  assert(not O.IsMember("club:42", name), "loading roster cannot authorize a cached identity")
  s.rosterLoading = false
  members[name] = nil
  assert(not O.IsMember("club:42", name), "removed member cannot use a cached identity")
  local _, lists = counts()
  t.equal(lists, 1, "checking known identities does not rescan the roster")
  s.env.C_Club.GetMemberInfo = function(_, id)
    return { name = "Replacement-Realm", memberId = id, role = 1, presence = 1 }
  end
  assert(not O.CanModerate("club:42", name), "reused native ID cannot authorize the previous name")
  s.env.C_Club.GetClubMembers = function() return { 1001 } end
  s.env.C_Club.GetMemberInfo = function(_, id)
    if id == 1001 then return { name = name, memberId = id, role = 3, presence = 1 } end
  end
  s:event("CLUB_MEMBERS_UPDATED", 42)
  assert(O.CanModerate("club:42", name), "roster changes discard stale IDs and resolve current members")
  s:assertHealthy()
end)

t.test("direct guild lookups still reject unavailable native rosters", function()
  local s = LargeRoster("Highground", true)
  local O = s.ns.Organizations
  local id = assert(O.Guild()).id
  assert(O.CanModerate(id, "Player0002-Realm"), "native officer resolves")
  s.env.GetGuildRosterInfo = nil
  assert(not O.CanModerate(id, "Player0002-Realm"), "missing native API cannot reuse previous rank data")
  s:assertHealthy()
end)

t.test("native roster activity cannot turn 90-second discovery into repeated roster requests", function()
  local requests = 0
  local s = F.new("Member", { configure = function(sim, e)
    e.C_Club.FocusMembers = function()
      requests = requests + 1
      e.C_Timer.After(0.1, function() sim:event("CLUB_MEMBERS_UPDATED", 42) end)
    end
    e.C_Timer.NewTicker(1, function() sim:event("CLUB_MEMBER_PRESENCE_UPDATED", 42, 2) end)
  end })
  s:advance(120)
  assert(requests >= 1 and requests <= 2, "roster responses must not retrigger requests every few seconds: " .. requests)
  s:assertHealthy()
end)

t.test("Forever rechecks native rulesets without rescanning a thousand-member community", function()
  local reads, lists, queries = 0, 0, 0
  local s = F.new("Member", { build = 16001, ruleset = "RP-PvP", configure = function(sim, e)
    local members, ids, byId = {}, {}, {}
    for i = 1, 1000 do
      local name = i == 1 and "Member-Realm" or string.format("Player%04d-Realm", i)
      local row = { name = name, guid = "Player-1-" .. i, role = 4, memberId = i, presence = 1 }
      members[name], ids[i], byId[i] = row, i, row
    end
    sim.native = { [42] = { name = "Large Forever community", members = members } }
    e.C_Club.GetClubMembers = function() lists = lists + 1; return ids end
    e.C_Club.GetMemberInfo = function(_, id) reads = reads + 1; return byId[id] end
    e.PlayerLocation = { CreateFromGUID = function(_, guid) return { guid = guid } end }
    e.C_PlayerInfo = { UnitIsSameServer = function(location)
      queries = queries + 1
      return location.guid ~= sim.foreignGUID
    end }
  end })
  local O = s.ns.Organizations
  t.equal(#O.Members("club:42"), 1000, "native ruleset checks retain eligible members")
  reads, lists, queries = 0, 0, 0
  for _ = 1, 100 do assert(O.IsMember("club:42", "Player0002-Realm")) end
  t.equal(reads, 100, "each authorization reads only the selected member")
  t.equal(queries, 100, "every authorization rechecks the live native server")
  t.equal(lists, 0, "known recipients never enumerate the community")
  s.foreignGUID = "Player-1-2"
  assert(not O.IsMember("club:42", "Player0002-Realm"), "eligibility changes apply without a roster event")
  t.equal(reads, 101, "revocation still reads only the selected member")
  t.equal(queries, 101, "revocation uses current native evidence")
  t.equal(lists, 0, "revocation does not rescan the community")
  s:assertHealthy()
end)

for _, guild in ipairs({ true, false }) do
  t.test((guild and "guild" or "community") .. " discovery has ten-minute traffic and retention budgets", function()
    local s = LargeRoster("Highground", guild)
    local W, frames, bytes, retained = F.W(s), 0, 0, nil
    for minute = 1, 10 do
      for _ = 1, 300 do s.now = s.now + 0.2; W.Tick() end
      for _, packet in ipairs(s.sent) do
        if packet.prefix == W.PREFIX then frames, bytes = frames + 1, bytes + #packet.message end
      end
      for i = #s.sent, 1, -1 do s.sent[i] = nil end
      collectgarbage("collect")
      if minute == 5 then retained = collectgarbage("count") end
    end
    assert(frames > 0, "automatic discovery remains active")
    assert(frames <= (guild and 100 or 50), "unanswered discovery frame budget: " .. frames)
    assert(bytes <= (guild and 11000 or 8000), "unanswered discovery payload budget: " .. bytes)
    assert(collectgarbage("count") - retained < 64, "steady retained state stays below 64 KiB growth across five more minutes")
    assert(W.Count(W.probes) <= 128 and #W.outbox <= 96, "discovery storage remains bounded")
    s:assertHealthy()
  end)
end

t.test("member sync skips the private report digest in both directions", function()
  local owner = F.new("Owner")
  local W, c = F.W(owner), F.community(owner)
  local target = F.target(owner)
  local r = assert(W.Submit(c, target, { toxic = true }, "Incident"))
  local copies, original = 0, W.ReportWire
  W.ReportWire = function(report) copies = copies + 1; return original(report) end
  W.StartSnapshot(c, "Member-Realm", W.NewID(), {})
  t.equal(copies, 0, "a member snapshot avoids copying private notes")
  local digest = W.Digest(c)
  copies = 0
  W.StartSnapshot(c, "Moderator-Realm", W.NewID(), {}, digest)
  t.equal(copies, 1, "moderator compares notes when a digest is supplied")
  W.StartSnapshot(c, "Moderator-Realm", W.NewID(), {})
  t.equal(copies, 2, "an initial moderator snapshot only copies the note once")
  local job = W.jobs[c.id .. ":Moderator-Realm"]
  t.equal(job.records[1].value.id, r.id, "snapshot includes the report")
  local member = F.new("Member", { native = owner.native })
  local M, mc = F.W(member), F.community(member)
  mc.synced, M.requests = true, {}
  M.Digest = function() error("members cannot request private reports") end
  assert(M.RequestPeer(mc, "Owner-Realm", true))
  owner:assertHealthy(); member:assertHealthy()
end)

t.finish("Reputation performance: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
