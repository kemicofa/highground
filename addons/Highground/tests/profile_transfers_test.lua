-- Run from addons/Highground with luajit tests/profile_transfers_test.lua.
local t = dofile("../../tools/harness.lua")("profile transfers")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function player(client, name)
  local packets = {}
  local sim = new(client, {}, function(s, env)
    s.units.player.name = name
    s.regionalNames = client == "forever"
    env.C_ChatInfo.SendAddonMessage = function(prefix, text, channel, target)
      if prefix == "HighgroundP" then
        packets[#packets + 1] = { text = text, target = target, channel = channel }
      end
    end
  end)
  sim.profilePackets = packets
  return sim, sim.ns.Options.Profiles.Chat
end

local function recipient(sim)
  if sim.regionalNames then return sim.units.player.name end
  return sim.ns.Core.CanonUnit("player")
end

local function deliver(from, to, i)
  local packet = assert(from.profilePackets[i])
  t.equal(packet.target, recipient(to), "whisper target")
  t.equal(packet.channel, "WHISPER", "private transport")
  to:event("CHAT_MSG_ADDON", "HighgroundP", packet.text, packet.channel, recipient(from))
end

local function draft(sim, addon)
  sim.env.ChatFrame_OpenChat("")
  sim:command("profile share " .. (addon or ""))
  return "addon:HighgroundP:" .. assert(sim.chatDraft:match("%[HGP:([^%]]+)%]"))
end

local function imports(sim, addon)
  local count, name = 0
  for _, item in ipairs(sim.ns.CharacterSettings.Profiles(addon or "battlegrounds")) do
    if item.kind == "import" then count, name = count + 1, item.name end
  end
  return count, name
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " repeat clicks keep the transfer and release its timer and data", function()
    local a, sender = player(client, client == "forever" and "Alice Dawn" or "Alice")
    local b, reader = player(client, client == "forever" and "Bob Dusk" or "Bob")
    a.ns.Core.SetFeature("sniper", false)
    local link = draft(a)
    b.env.SetItemRef(link)
    local active = reader.receiving.current
    local timer = assert(active.timer)
    deliver(b, a, 1)
    local sending = assert(sender.sending.current)
    a:advance(0.5)
    deliver(a, b, 1)
    t.equal(active.value.received, 1, "the first chunk arrived")
    local messages = #b.messages
    b.env.SetItemRef(link)
    t.equal(#b.messages, messages + 1, "clicking shows the current percentage")
    t.equal(reader.receiving.current, active, "the click keeps the existing request")
    t.equal(#b.profilePackets, 1, "no second whisper")
    a:advance(1.1)
    local before = #a.profilePackets
    deliver(b, a, 1)
    t.equal(#a.profilePackets, before, "a repeated request cannot send busy to the active reader")
    a:advance(70)
    for i = 2, #a.profilePackets do deliver(a, b, i) end
    t.equal(timer:IsCancelled(), true, "finished request releases deadline")
    t.equal(active.value.parts, nil, "chunks released")
    t.equal(sending.value.text, nil, "sender releases the finished payload")
    t.equal(reader.receiving.state, "succeeded", "received")
    local count, name = imports(b)
    t.equal(count, 1, "only one import")
    t.equal(name, a.units.player.name, "full character name")
    t.equal(b.ns.Core.db.sniper, true, "a download cannot apply itself")
    a:assertHealthy(); b:assertHealthy()
  end)
end

t.test("a slow transfer can retry the same link without losing its first chunks", function()
  local a = player("retail", "Alice")
  local b, reader = player("retail", "Bob")
  local link = draft(a)
  b.env.SetItemRef(link)
  local first = reader.receiving.current
  deliver(b, a, 1)
  a:advance(0.5)
  deliver(a, b, 1)
  b:advance(3)
  b.env.SetItemRef(link)
  t.equal(first.state, "cancelled", "the old deadline is retired")
  t.equal(first.value.parts, nil, "only the retry owns the first chunk")
  t.equal(reader.receiving.current.value.received, 1, "received progress retained")
  deliver(b, a, 2)
  a:advance(70)
  for i = 2, #a.profilePackets do deliver(a, b, i) end
  t.equal(imports(b), 1, "sender kept streaming without starting over")
  a:assertHealthy(); b:assertHealthy()
end)

t.test("one large transfer reports progress without flooding chat and cancels its deadline", function()
  local a = player("retail", "Alice")
  local b, reader = player("retail", "Bob")
  local link = draft(a)
  b.env.SetItemRef(link)
  local active = reader.receiving.current
  local timer = active.timer
  local id = active.value.id
  local messages = #b.messages
  for part = 1, 163 do
    reader.Receive("1:D:" .. id .. ":" .. part .. ":164:" .. string.rep("A", 200), "WHISPER", "Alice-Realm")
  end
  t.equal(#b.messages - messages, 4, "four intermediate updates instead of 163")
  reader.Receive("1:D:" .. id .. ":164:164:" .. string.rep("A", 169), "WHISPER", "Alice-Realm")
  t.equal(active.state, "failed", "a byte over the maximum is rejected")
  t.equal(timer:IsCancelled(), true, "failed deadline cancelled")
  t.equal(active.value.parts, nil, "large buffer released immediately")
  t.equal(imports(b), 0, "nothing imported")
  a:assertHealthy(); b:assertHealthy()
end)

t.test("replacing or cancelling an incomplete transfer releases its chunks and deadline", function()
  local a = player("retail", "Alice")
  local b, reader = player("retail", "Bob")
  b.env.SetItemRef(draft(a))
  local first = reader.receiving.current
  local timer = first.timer
  deliver(b, a, 1)
  a:advance(0.5)
  deliver(a, b, 1)
  b.env.SetItemRef(draft(a, "nearby"))
  t.equal(first.state, "cancelled", "different link replaces the original")
  t.equal(timer:IsCancelled(), true, "first deadline cancelled")
  t.equal(first.value.parts, nil, "old chunks are released")
  local last = reader.receiving.current
  local final = last.timer
  deliver(a, b, 1)
  t.equal(last.value.received, 0, "old data stays separate")
  reader.Cancel()
  t.equal(final:IsCancelled(), true, "cancel retires its own deadline")
  t.equal(last.value.parts, nil, "empty buffer also released")
  t.equal(imports(b), 0, "no partial import")
  a:assertHealthy(); b:assertHealthy()
end)

t.test("readers receive bounded replies and expired requests cannot block a valid one", function()
  local a, sender = player("forever", "Alice Dawn")
  local offer = sender.Decode(draft(a):match("HighgroundP:(.+)"))
  local request = "1:R:" .. offer.id
  sender.Receive("1:R:1-1", "WHISPER", "Old Link")
  sender.Receive(request, "WHISPER", "Bob Dusk")
  t.equal(sender.sending.state, "pending", "an expired link did not reserve the sender")
  for i = 1, 200 do
    sender.Receive(request, "WHISPER", "Cara Moon")
    sender.Receive(request, "WHISPER", "Other " .. string.char(65 + i % 26, 65 + math.floor(i / 26)))
  end
  t.equal(#a.profilePackets, 3, "bounded status replies")
  t.equal(a.profilePackets[1].text, "1:E:1-1:expired", "expired link")
  t.equal(a.profilePackets[2].text, "1:E:" .. offer.id .. ":busy", "concurrent reader")
  t.equal(a.profilePackets[2].target, "Cara Moon", "busy goes to the second reader")
  a:advance(16)
  local seen, count = {}, 0
  for _, packet in ipairs(a.profilePackets) do
    if packet.text:find(":busy", 1, true) then
      assert(not seen[packet.target], "repeated requests share one status reply")
      seen[packet.target], count = true, count + 1
    end
  end
  t.equal(count, 42, "two immediate busy replies and at most one raid of queued replies")
  a:assertHealthy()
end)

t.test("a delayed busy response cannot interrupt the next active reader", function()
  local a, sender = player("retail", "Alice")
  local request = "1:R:" .. sender.Decode(draft(a):match("HighgroundP:(.+)")).id
  sender.Receive(request, "WHISPER", "Bob-Realm")
  for _, name in ipairs({ "Amy", "Ben", "Cara", "Dean" }) do
    sender.Receive(request, "WHISPER", name .. "-Realm")
  end
  t.equal(#a.profilePackets, 3, "the fourth status waits")
  local send = a.env.C_ChatInfo.SendAddonMessage
  a.env.C_ChatInfo.SendAddonMessage = function() return 2 end
  a:advance(0.5)
  a.env.C_ChatInfo.SendAddonMessage = send
  sender.Receive(request, "WHISPER", "Dean-Realm")
  a:advance(2)
  assert(#a.profilePackets > 3, "the next download started")
  for i = 4, #a.profilePackets do
    local packet = a.profilePackets[i]
    t.equal(packet.target, "Dean-Realm", "new reader")
    assert(packet.text:match("^1:D:"), "only transfer data, no stale busy notice")
  end
  a:assertHealthy()
end)

t.test("a refused timeout still releases the receiver", function()
  local a = player("retail", "Alice")
  local b, reader = player("retail", "Bob")
  b.env.C_Timer.NewTimer = function() error("timer unavailable") end
  b.env.SetItemRef(draft(a))
  local current = assert(reader.receiving.current)
  b:advance(91)
  t.equal(current.state, "failed", "the request still reaches its deadline")
  t.equal(current.value.parts, nil, "the receiver releases any chunks")
  t.equal(reader.receiving.current, nil, "another request can start")
  b:assertHealthy()
end)

t.test("a client with only After discards stale deadlines and unreadable packets", function()
  local a = player("cata", "Alice")
  local b, reader = player("cata", "Bob")
  b.env.C_Timer.NewTimer = nil
  local link = draft(a)
  b.env.SetItemRef(link)
  local retired = reader.receiving.current
  reader.Cancel()
  b:advance(30)
  b.env.SetItemRef(link)
  local current = reader.receiving.current
  reader.Receive(nil, "WHISPER", "Alice-Realm")
  reader.Receive({}, "WHISPER", "Alice-Realm")
  reader.Receive("1:E:" .. current.value.id .. ":busy", { secret = true }, "Alice-Realm")
  reader.Receive("1:E:" .. current.value.id .. ":busy", "WHISPER", { secret = true })
  b:advance(61)
  t.equal(retired.state, "cancelled", "retired request stays cancelled")
  t.equal(reader.receiving.current, current, "the current request keeps its own deadline")
  b:advance(30)
  t.equal(current.state, "failed", "current deadline still works")
  t.equal(current.value.parts, nil, "timeout releases the buffer")
  a:assertHealthy(); b:assertHealthy()
end)

t.test("the cache shares one expiry timer and holds reissued links through their new deadline", function()
  local a, sender = player("cata", "Alice")
  local original, scheduled = a.env.C_Timer.After, 0
  a.env.C_Timer.After = function(delay, fn)
    if delay > 1700 then scheduled = scheduled + 1 end
    return original(delay, fn)
  end
  local first = draft(a)
  for _ = 1, 20 do t.equal(draft(a), first, "same frozen export") end
  a:advance(10)
  t.equal(draft(a), first, "renew the existing export")
  t.equal(scheduled, 1, "only one cache wake-up")
  a:advance(1791)
  sender.OnLink(first)
  t.equal(sender.receiving.state, "succeeded", "still available after the first deadline")
  a:advance(10)
  sender.OnLink(first)
  t.equal(sender.receiving.state, "failed", "expires after renewal")
  a:assertHealthy()
end)

t.test("a permanent native refusal ends the upload on its first attempt", function()
  local a, sender = player("retail", "Alice")
  local offer = sender.Decode(draft(a):match("HighgroundP:(.+)"))
  local calls = 0
  a.env.C_ChatInfo.SendAddonMessage = function(prefix)
    if prefix == "HighgroundP" then calls = calls + 1; return 2 end
  end
  sender.Receive("1:R:" .. offer.id, "WHISPER", "Bob-Realm")
  a:advance(2)
  t.equal(sender.sending.state, "failed", "refused")
  t.equal(calls, 1, "no retries after terminal results")
  a:assertHealthy()
end)

t.finish("Profile transfers: " .. t.tests .. " tests, " .. t.checks .. " checks")
