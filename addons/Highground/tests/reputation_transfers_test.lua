-- Run from addons/Highground with luajit tests/reputation_transfers_test.lua.
local t = dofile("../../tools/harness.lua")("reputation transfers")
local F = dofile("tests/reputation/fixture.lua")
local test, equal = t.test, t.equal
local function Name(i)
  return "Enemy" .. string.char(97 + math.floor(i / 26) % 26, 97 + i % 26) .. "-Realm"
end
local function pair()
  local native = F.native("Owner")
  local owner = F.new("Owner", { native = native })
  local member = F.new("Member", { native = native })
  return owner, member, F.community(owner), native
end

test("a repeated sync query continues the transfer already started", function()
  local owner, _, c = pair()
  local W, peer = F.W(owner), "Member-Realm"
  assert(W.Decide(c, F.target(owner), "ban", { toxic = true }, "Reason"))
  local packet = { kind = "query", community = c.id, request = "req.retry", heads = {} }
  W.Handle(packet, peer)
  W.PumpSnapshots()
  local key = c.id .. ":" .. peer
  local first = assert(W.jobs[key])
  equal(first.index, 1, "the receiver can already be waiting for this transfer")
  W.Handle(packet, peer)
  equal(W.jobs[key].id, first.id, "a lost acknowledgement must not change the transfer ID")
  equal(W.jobs[key].index, 1, "continue after the opening packet")
end)

test("losing only the query acknowledgement does not strand a large snapshot", function()
  local owner, member, c, native = pair()
  local W, M = F.W(owner), F.W(member)
  native[42].members["Moderator-Realm"].presence = 3
  for i = 1, 65 do assert(W.Decide(c, F.target(owner, Name(i)), "ban", { toxic = true }, "Reason " .. i)) end
  local mc = assert(M.Follow(c.id))
  local send, lost = W.SendRaw, 0
  W.SendRaw = function(text, ...)
    local ack = text:match("^1:A:(.+)$")
    if ack and lost == 0 then
      for _, item in ipairs(M.outbox) do
        if item.id == ack and item.packet.kind == "query" then lost = 1; return true end
      end
    end
    return send(text, ...)
  end
  F.pump({ owner, member }, 90)
  equal(lost, 1)
  equal(mc.synced, true)
  equal(M.Count(mc.operations), 65)
  equal(next(M.inbound), nil)
  member:assertHealthy(); owner:assertHealthy()
end)

test("histories from more than 100 past moderators still request and receive newer decisions", function()
  local owner, member, c, native = pair()
  local W, M = F.W(owner), F.W(member)
  native[42].members["Moderator-Realm"].presence = 3
  local mc = assert(M.Follow(c.id))
  mc.synced, mc.activated = true, true
  local latest = assert(W.Decide(c, F.target(owner), "ban", { toxic = true }, "New decision"))
  for i = 1, 105 do
    local old = W.Copy(latest)
    old.by, old.target, old.note = Name(i), F.target(owner, Name(i + 150)), "Historical decision"
    old.id = old.by .. ":1"
    assert(W.MergeOperation(c, old, W.Me(), true))
    assert(M.MergeOperation(mc, old, W.Me(), true))
  end
  equal(M.Count(M.Heads(mc)), 105, "full local history")
  local request = assert(M.RequestPeer(mc, W.Me(), true))
  local query
  for _, item in ipairs(M.outbox) do if item.packet.request == request.id then query = item.packet end end
  assert(query and M.Count(query.heads) == 100, "stay within the protocol limit")
  equal(M.Count(M.Heads(mc)), 105, "building a request does not trim local history")
  F.pump({ owner, member }, 35)
  equal(request.state, "complete")
  assert(mc.operations[latest.id])
  equal(M.Count(mc.operations), 106)
  owner:assertHealthy(); member:assertHealthy()
end)

test("a late duplicate cannot cancel a completed transfer's repair packets", function()
  local owner, _, c = pair()
  local W, peer = F.W(owner), "Member-Realm"
  assert(W.Decide(c, F.target(owner), "ban", { toxic = true }, "Reason"))
  local key = c.id .. ":" .. peer
  W.StartSnapshot(c, peer, "req.held", {})
  local job = assert(W.jobs[key])
  for _ = 1, 3 do W.PumpSnapshots() end
  assert(W.served[key] == job and not W.jobs[key])
  W.StartSnapshot(c, peer, "req.held", {})
  assert(W.served[key] == job and not W.jobs[key], "the receiver can request a lost record")
  owner.env.wipe(W.outbox) -- Original packets have left the transport.
  W.ResendSnapshot(c, { request = job.request, transfer = job.id, missing = { 1 } }, peer)
  assert(W.jobs[key] == job and job.queue[1] == 1)
  W.StartSnapshot(c, peer, "req.held", {})
  assert(W.jobs[key] == job and job.queue[1] == 1)
  W.StartSnapshot(c, peer, "req.fresh", {})
  assert(W.jobs[key].id ~= job.id, "a new request gets a fresh transfer")
  owner:assertHealthy()
end)

test("only missing packets already sent use the repair budget", function()
  local owner, _, c = pair()
  local W, peer = F.W(owner), "Member-Realm"
  for i = 1, 6 do assert(W.Decide(c, F.target(owner, Name(i)), "ban", { toxic = true }, "")) end
  owner.env.wipe(W.outbox) -- Only the snapshot uses the transport here.
  W.StartSnapshot(c, peer, "req.repair", {})
  local job = W.jobs[c.id .. ":" .. peer]
  local function ask(missing)
    W.ResendSnapshot(c, { request = job.request, transfer = job.id, missing = missing }, peer)
  end
  W.PumpSnapshots()
  for _ = 1, 4 do ask({ 1, 2, 3, 4, 5, 6, 7 }) end
  equal(#job.queue, 0, "a slow sender already has these records ahead of it")
  W.PumpSnapshots()
  equal(job.index, 2)
  ask({ 1 })
  equal(#job.queue, 0, "queued records have not left the transport yet")
  for _ = 1, W.outbox[1].count + 1 do W.Flush() end
  assert(W.outbox[1].sent and W.outbox[2].part == 2 and not W.outbox[2].sent)
  ask({ 1 })
  equal(#job.queue, 0, "the current record is still being sent")
  for _ = 2, W.outbox[2].count do W.Flush() end
  assert(W.outbox[2].sent)
  for _ = 1, 4 do ask({ 1, 1, 2 }) end
  equal(#job.queue, 1)
  equal(job.queue[1], 1)
  equal(job.resends, 1, "duplicates do not spend retries")
  for _ = 1, W.RESEND_LIMIT do
    W.PumpSnapshots()
    owner.env.wipe(W.outbox)
    ask({ 1 })
  end
  equal(#job.queue, 0, "repeated repairs stay bounded")
  equal(job.resends, W.RESEND_LIMIT)
  owner:assertHealthy()
end)

test("a busy sender refuses new work before copying a large private history", function()
  local owner, _, c = pair()
  local W = F.W(owner)
  assert(W.Decide(c, F.target(owner), "ban", { toxic = true }, "Reason"))
  assert(W.Submit(c, F.target(owner), { toxic = true }, "Proposal"))
  for i = 1, 8 do W.jobs["existing." .. i] = {} end
  W.AuthorAllowed = function() error("walked decisions despite full queue") end
  W.ReportWire = function() error("copied private notes despite full queue") end
  W.StartSnapshot(c, "Moderator-Realm", "req.full", {})
  equal(W.Count(W.jobs), 8)
  owner:assertHealthy()
end)

test("only matching progress or new unfinished chunks extend an update", function()
  local owner, member, c = pair()
  local W, M, peer = F.W(owner), F.W(member), "Owner-Realm"
  local mc = assert(M.Follow(c.id))
  local req = assert(M.RequestPeer(mc, peer, true))
  local function receive(kind, key, value)
    M.ReceiveSnapshot(mc, { request = req.id, transfer = "sample.receive", kind = kind,
      index = 1, [key] = value }, peer)
  end
  receive("begin", "count", -1)
  receive("record", "record", false)
  receive("end", "hash", "bad")
  equal(M.inbound[c.id], nil, "invalid replies cannot start a transfer")
  receive("begin", "count", 2)
  local incoming = assert(M.inbound[c.id])
  member.now = member.now + 1
  local record = { type = "op", value = W.Decide(c, F.target(owner), "ban", { toxic = true }, "Reason") }
  receive("record", "record", record)
  local first = member.now
  equal(M.SnapshotActivity(incoming), first)
  member.now = member.now + 8
  receive("begin", "count", 2)
  receive("record", "record", record)
  equal(M.SnapshotActivity(incoming), first, "matching duplicate packets are not progress")
  M.ReceiveWire("1:D:part:1:2:abc", "WHISPER", peer)
  equal(M.SnapshotActivity(incoming), member.now, "a long record can still be in flight")
  member.now = member.now + 9
  M.ReceiveWire("1:D:part:1:2:abc", "WHISPER", peer)
  equal(M.SnapshotActivity(incoming), first + 8, "one duplicate chunk cannot keep a session alive")
  M.ReceiveWire("1:D:part:2:2:def", "WHISPER", peer)
  equal(M.SnapshotActivity(incoming), first, "another completed packet is not an update")
  M.RequestMissing(mc, incoming, member.now)
  equal(incoming.asks, 1)
  receive("end", "hash", 10)
  receive("end", "hash", 11)
  equal(req.state, "failed", "conflicting end packets cannot complete a transfer")
  assert(not mc.synced and not next(mc.operations))
  owner:assertHealthy(); member:assertHealthy()
end)

t.finish("Reputation transfers: " .. t.tests .. " scenarios")
