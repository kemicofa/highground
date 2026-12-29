local addon = "Highground"
local t = dofile("../../tools/harness.lua")("bounty replies")
local org = dofile("tests/bounties/public/organizations.lua")(addon)
local New, B, Post, Deliver, F = org.New, org.B, org.Post, org.Deliver, org.public
local test = t.test
local function equal(actual, expected, why) return t.equal(actual, expected, why or "value") end

test("Forever community sync excludes foreign and unresolved rulesets before whispering", function()
  local native = { [42] = { name = "Hunters", members = {
    ["Owner Bright-RP-PVP"] = { name = "Owner Bright", role = 1, presence = 1, guid = "Player-1-101" },
    ["Ally Bright-RP-PVP"] = { name = "Ally Bright", role = 4, presence = 1, guid = "Player-1-202" },
    ["Rex Gadgetz-PVP"] = { name = "Rex Gadgetz", role = 3, presence = 1, guid = "Player-2-303" },
    ["Unknown Person"] = { name = "Unknown Person", role = 3, presence = 1 },
  } } }
  local function new(name, guid)
    return New(name, { native = native, realm = "RP-PVP", build = 16001, configure = function(s, e)
      s.units.player.guid = guid
      e.Enum.GameRule = { HardcoreRuleset = 1, RPRuleset = 2, PvPRuleset = 3 }
      e.C_GameRules = { IsGameRuleActive = function(rule) return rule == 2 or rule == 3 end }
      s.sameServer = { ["Player-1-101"] = true, ["Player-1-202"] = true, ["Player-2-303"] = false }
      e.PlayerLocation = { CreateFromGUID = function(_, who) return { guid = who } end }
      e.C_PlayerInfo = { UnitIsSameServer = function(location) return s.sameServer[location.guid] end }
    end })
  end
  local owner, ally = new("Owner Bright", "Player-1-101"), new("Ally Bright", "Player-1-202")
  local b = Post(owner, "club:42", "Enemy Shade-RP-PVP")
  local packets = Deliver(owner, ally)
  assert(#packets > 0, "same-ruleset community synchronization still sends")
  for _, packet in ipairs(packets) do
    equal(packet.channel, "WHISPER")
    equal(packet.target, "Ally Bright", "never whisper foreign or unresolved community members")
  end
  equal(B(ally).Guild("club:42")["enemy shade-rp-pvp"].state, "approved", "same-ruleset recipient gets the bounty")
  local forged = B(owner).Public.Copy(b)
  forged.name, forged.by = "Foreign Target-RP-PVP", "Rex Gadgetz-RP-PVP"
  B(ally).Receive(B(owner).Encode(forged), forged.by, "club:42")
  equal(B(ally).Guild("club:42")["foreign target-rp-pvp"], nil, "foreign moderator cannot approve local data")
  B(owner).RequestSync("club:42")
  assert(#B(owner).Public.outbox > 0, "eligible recipient queued")
  owner.sameServer["Player-1-202"] = false
  equal(#F.flush(owner), 0, "queued whispers recheck the recipient's native server")
end)

test("a community refresh reaches the requester beyond a full queue without broadcasting", function()
  local s, hunter = New("Owner"), New("Hunter", { realm = "Other" })
  local b = B(s)
  Post(s, "club:42")
  F.flush(s) -- The requester missed this update.
  for n = 1, 150 do
    local name = "Ally" .. n .. "-Realm"
    s.native[42].members[name] = { name = name, memberId = name, role = 4, presence = 1 }
  end
  assert(B(hunter).RequestSync("club:42"))
  Deliver(hunter, s)
  b.Tick(s.now + 10)
  local packets = Deliver(s, hunter)
  local found = B(hunter).Guild("club:42")["enemy-realm"]
  assert(found and found.state == "approved", "requester received the entry")
  for _, packet in ipairs(packets) do
    equal(packet.channel, "WHISPER", "direct reply")
    equal(packet.target, "Hunter-Other", "only the requester hears the answer")
  end
end)

test("community refresh uses moderator authority and community exports grant no board access", function()
  local owner, hunter = New("Owner"), New("Hunter", { realm = "Other" })
  local b = Post(owner)
  F.flush(owner) -- Initial publication was missed while the hunter was offline.
  assert(B(hunter).RequestSync("club:42"))
  Deliver(hunter, owner)
  B(owner).Tick(owner.now + 10)
  Deliver(owner, hunter)
  equal(B(hunter).Guild("club:42")["enemy-realm"].state, "approved")
  local outsider = New("Outsider", { realm = "Elsewhere" })
  local chat = assert(B(outsider).Share.Decode(assert(B(owner).Share.Encode(b))))
  equal(chat.importAudience, "community", "chat links preserve the community audience label")
  equal(chat.organization, nil, "chat links grant no native organization membership")
  local code = assert(B(owner).Exchange.Encode(b, "community"))
  local packet = assert(B(outsider).Exchange.Decode(code))
  local imported = assert(B(outsider).Exchange.Import(packet))
  equal(imported.state, "personal", "offline import is a private draft")
  equal(next(B(outsider).Guild("club:42")), nil)
end)

local function Request(s, who, id, question)
  B(s).Receive(B(s).Scope.Wrap(question or "1:Q"), who or "Hunter-Other", id or "club:42")
end

local function Directed(packets, target)
  assert(#packets > 0, "a reply was delivered")
  for _, item in ipairs(packets) do
    equal(item.channel, "WHISPER", "community reply")
    equal(item.target, target or "Hunter-Other", "only the requester")
  end
end

test("one free slot carries each part of a community reply once, including a payment", function()
  local s, hunter = New("Owner"), New("Hunter", { realm = "Other" })
  local b, h = B(s), B(hunter)
  local entry = Post(s)
  entry.potID, entry.potAt = nil, nil -- older entry with an explicit expiry
  entry.expiresAt = b.Public.Now() + 7200
  entry.intel = { latest = { by = b.Me(), at = b.Public.Now(), zone = "Arathi", area = "Farm",
    mapID = 14, world = true, guid = "" } }
  b.Portraits.Save({ name = entry.name, guid = "", displayID = 123, class = "ROGUE", race = 1, sex = 2,
    at = b.Public.Now() })
  local c = assert(b.Ledger.Record(entry, h.Me()))
  assert(b.Ledger.Change(c, "approved"))
  assert(b.Ledger.Change(c, "paid"))
  F.flush(s)
  Request(s)
  local queue, keys = b.Public.outbox, {}
  for step = 1, 7 do
    for i = 1, 127 do queue[i] = {} end
    b.Tick(s.now + 10 + step)
    local item = queue[128]
    if item then
      assert(not keys[item.key], "do not requeue an earlier attachment while waiting")
      keys[item.key] = true
    end
    s.env.wipe(queue)
    if item then
      queue[1] = item
      Directed(Deliver(s, hunter))
      if step == 1 then
        local received = assert(h.Guild("club:42")["enemy-realm"])
        equal(received.expiresAt, entry.expiresAt, "absolute expiry sent first")
        assert(h.Ledger.Record(received, h.Me()))
      end
    end
  end
  equal(F.count(keys), 5, "expiry, legacy entry, sighting, portrait and settlement")
  local received = h.Guild("club:42")["enemy-realm"]
  equal(received.expiresAt, entry.expiresAt, "fallback preserves the lifetime")
  equal(received.intel.latest.zone, "Arathi", "sighting attachment")
  equal(h.Portraits.Record(entry.name).displayID, 123, "portrait attachment")
  equal(h.Ledger.All()[1].state, "paid", "missed receipt recovered")
end)

test("unrelated whispers do not suppress a reply and one window serves each requester once", function()
  local s, hunter, other = New("Owner"), New("Hunter", { realm = "Other" }), New("Member")
  local b = B(s)
  local entry = Post(s)
  Post(s, "club:43", "Other-Realm")
  F.flush(s)
  for _ = 1, 5 do Request(s); Request(s, "Member-Realm") end
  -- Another officer sent this snapshot to us, not to the two requesters.
  b.Receive(b.Scope.Wrap(b.Encode(entry)), "Moderator-Realm", "club:42")
  b.Tick(s.now + 10)
  local packets = Deliver(s, hunter, other)
  assert(#packets > 0)
  for _, item in ipairs(packets) do
    assert(item.target == "Hunter-Other" or item.target == "Member-Realm", "only the requesters")
  end
  for _, receiver in ipairs({ hunter, other }) do
    equal(B(receiver).Guild("club:42")["enemy-realm"].state, "approved")
    equal(next(B(receiver).Guild("club:43")), nil, "only the requested board")
  end
  b.Tick(s.now + 11)
  equal(#F.flush(s), 0, "no repeat after coalescing")
end)

test("pending entries follow live requester permissions without blocking approved ones", function()
  local owner, author = New("Owner"), New("Member")
  local b = B(owner)
  Post(author, "club:42", "Secret-Realm")
  Deliver(author, owner)
  Post(owner)
  F.flush(owner)
  for _, who in ipairs({ "Member-Realm", "Moderator-Realm", "Hunter-Other" }) do Request(owner, who) end
  b.Tick(owner.now + 10)
  local pending, approved = {}, {}
  for _, item in ipairs(b.Public.outbox) do
    local name = item.context.value.name
    local set = name:find("Secret%-Realm") and pending or approved
    set[item.route.target] = true
  end
  assert(pending["Member-Realm"] and pending["Moderator-Realm"], "author and moderator get the submission")
  equal(pending["Hunter-Other"], nil, "ordinary member cannot read submissions")
  equal(F.count(approved), 3, "approved records still reach all requesters")
  owner.native[42].members["Moderator-Realm"].role = 4
  owner.native[42].members["Hunter-Other"].presence = 3
  local moderator = New("Moderator")
  local packets = Deliver(owner, moderator)
  for _, packet in ipairs(packets) do assert(packet.target ~= "Hunter-Other") end
  local board = B(moderator).Guild("club:42")
  assert(board["enemy-realm"] and not board["secret-realm"], "sender rechecks the role at flush")
end)

test("realm hellos and stale funding do not republish community pledges", function()
  local owner = New("Owner")
  local member = New("Member", { saved = { bountyPublish = true, bountyReceive = true } })
  Post(owner)
  Post(owner, "club:43", "Other-Realm")
  Deliver(owner, member)
  local b, p = B(member), B(member).Public
  local pledge = assert(b.Pot.Add(b.Guild("club:42")["enemy-realm"], 75, true))
  assert(b.Pot.Add(b.Guild("club:43")["other-realm"], 120, true))
  local advertised = F.post(member, "Global-Realm", 300)
  F.flush(member)
  local revision = pledge.fundsRevision
  member.now = member.now + 121
  Request(member)
  b.Tick(member.now + 10)
  equal(#p.outbox, 1, "only the own contribution for this board")
  equal(p.outbox[1].context.organization, "club:42")
  equal(p.outbox[1].context.value.id, pledge.id)
  assert(pledge.fundsRevision > revision, "funding refreshed")
  Directed(F.flush(member))
  p.Broadcast("Hunter-Other")
  equal(#p.outbox, 1, "realm discovery only answers with global offers")
  assert(p.outbox[1].key:find(advertised.id, 1, true))
  equal(p.outbox[1].context.organization, nil, "separate realm audience")
  member:assertHealthy()
end)

test("malformed requests, lost membership, scope changes and old queued requests cannot release work", function()
  local s = New("Owner")
  local b = B(s)
  Post(s)
  F.flush(s)
  Request(s, nil, nil, "1:Q,extra")
  Request(s, nil, nil, "4:Q")
  Request(s, "Stranger-Other")
  b.Tick(s.now + 10)
  equal(#F.flush(s), 0, "no response to an invalid request")
  Request(s)
  local old = s.native[42].members["Hunter-Other"]
  s.native[42].members["Hunter-Other"] = nil
  b.Tick(s.now + 10)
  s.native[42].members["Hunter-Other"] = old
  b.Tick(s.now + 15)
  equal(#F.flush(s), 0, "leaving retires the request")
  Request(s)
  b.Emit("scope")
  b.Tick(s.now + 10)
  equal(#F.flush(s), 0, "scope clears pending replies")
  Request(s)
  b.Tick(s.now + 150)
  equal(#F.flush(s), 0, "expired work discarded")
end)

test("two requesters alternate when just one slot opens between full ticks", function()
  local s = New("Owner")
  local b = B(s)
  Post(s)
  F.flush(s)
  Request(s)
  Request(s, "Member-Realm")
  local queue, first = b.Public.outbox, nil
  for i = 1, 128 do queue[i] = {} end
  for step = 1, 4 do
    b.Tick(s.now + 8 + step)
    queue[128] = nil
    b.Tick(s.now + 8 + step)
    local target = assert(queue[128], "slot used").route.target
    if not first then first = target end
    equal(target, step % 2 == 1 and first or "Member-Realm", "members get alternating slots")
    queue[128] = {}
  end
  equal(first, "Hunter-Other", "first request heard first")
  s.env.wipe(queue)
  b.Tick(s.now + 15)
  equal(#queue, 0, "both finished")
end)

test("a refusal holds a bounded set of replies and drops duplicate requesters", function()
  local s = New("Owner")
  local b = B(s)
  Post(s)
  F.flush(s)
  for n = 1, 150 do
    local name = "Ally" .. n .. "-Realm"
    s.native[42].members[name] = { name = name, memberId = name, role = 4, presence = 1 }
  end
  for n = 1, 150 do
    local name = "Ally" .. n .. "-Realm"
    Request(s, name); Request(s, name)
  end
  local seen, biggest, q = {}, 0, b.Public.outbox
  s.chatLockdown = true
  b.Tick(s.now + 9)
  equal(#q, 0, "wait while locked")
  s.chatLockdown = false
  for i = 1, 24 do
    b.Tick(s.now + 10 + i)
    local current = {}
    for _, item in ipairs(q) do
      local target = item.route.target
      assert(not seen[target], "one reply per member")
      current[target] = true
    end
    biggest = math.max(biggest, F.count(current))
    for target in pairs(current) do seen[target] = true end
    s.env.wipe(q)
  end
  equal(F.count(seen), 128, "bounded pending requesters")
  equal(biggest, 8, "bounded reply work per tick")
  Request(s, "Ally150-Realm")
  b.Tick(s.now + 40)
  Directed(F.flush(s), "Ally150-Realm")
end)

test("a temporarily loading roster holds an answer until the recipient can be rechecked", function()
  local s = New("Owner")
  local b = B(s)
  Post(s)
  F.flush(s)
  Request(s)
  s.rosterLoading = true
  b.Tick(s.now + 10)
  equal(#F.flush(s), 0, "no unverified reply")
  s.rosterLoading = false
  b.Tick(s.now + 13)
  Directed(F.flush(s))
end)

test("a mismatched saved entry cannot redirect a refresh to a different board", function()
  local s = New("Owner")
  local b = B(s)
  local entry = Post(s)
  F.flush(s)
  entry.organization = "club:43"
  Request(s)
  b.Tick(s.now + 10)
  equal(#F.flush(s), 0, "a different club must never receive this row")
  entry.organization = "club:42"
  entry.state = "personal"
  Request(s)
  b.Tick(s.now + 10)
  equal(#F.flush(s), 0, "personal records are never sent")
end)

t.finish("Bounty replies: " .. t.tests .. " scenarios")
