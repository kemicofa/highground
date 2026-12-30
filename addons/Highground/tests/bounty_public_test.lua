local flow = dofile("../../tests/bounty_flow.lua")
local t = dofile("../../tools/harness.lua")("public bounties")
local F = dofile("tests/bounties/public/fixture.lua")
local test, equal, P = t.test, t.equal, F.P

test("funding scans each wallet board once regardless of offer count", function()
  local s = F.new("Alice")
  local p = P(s)
  local one, two = F.post(s, "One", 100), F.post(s, "Two", 200)
  local here = p.Data()
  local other = { offers = { [two.id] = two }, claims = {} }
  here.offers[two.id] = nil
  p.db.scopes["other"] = other
  F.post(s, "Three", 300)
  here.claims.a = { pledge = one.id, gold = 100, state = "approved" }
  one.state, one.killsAwarded = "claimed", 1
  other.claims.b = { pledge = two.id, gold = 200, state = "claimed" }
  other.claims.c = { pledge = one.id, gold = 100, state = "approved" } -- different board
  local passes, original = {}, s.env.pairs
  s.env.pairs = function(values)
    if values == here.claims or values == other.claims then passes[values] = (passes[values] or 0) + 1 end
    return original(values)
  end
  equal(p.Reserved(), 600 * 10000, "no cross-board claim or duplicate hold")
  p.CheckFunds(false)
  s.env.pairs = original
  equal(passes[here.claims], 2, "one scan per request for both local offers")
  equal(passes[other.claims], 2, "one scan per request for the other board")
  equal(p.Reserved(two.id), 400 * 10000, "an edited offer is excluded")
  s:assertHealthy()
end)

test("a full queue does not consume a contribution's first directed offer", function()
  local poster, contributor = F.new("Alice"), F.new("Bob")
  local root = F.post(poster)
  F.deliver(poster, contributor)
  local B, public = contributor.ns.Bounty, P(contributor)
  local original, calls, accept = public.Enqueue, 0, false
  public.Enqueue = function(kind, value, target, ...)
    if kind == "offer" and target == root.by then
      calls = calls + 1
      if not accept then return false end
    end
    return original(kind, value, target, ...)
  end
  contributor.ns.Presence.Clear()
  local p = assert(B.Pot.Add(public.Data().offers[root.id], 100, true))
  assert(calls > 0 and not public.Online(root.by), "the first queue was full and the poster is away")
  accept, calls = true, 0
  B.Pot.Queue(p)
  equal(calls, 1, "an accepted first send can still happen")
  B.Pot.Queue(p)
  equal(calls, 1, "further funding updates require presence")
  public.Heard(root.by)
  B.Pot.Queue(p)
  equal(calls, 2, "online recipients get the next update")
  F.deliver(contributor, poster)
  equal(P(poster).Data().offers[p.id].gold, 100, "the poster received the right contribution")
  poster:assertHealthy(); contributor:assertHealthy()
end)

test("sharing is explicitly off by default and opt-out leaves the channel", function()
  local s = F.new("Alice", { saved = {} })
  equal(s.joins, 0, "no channel before consent")
  equal(#s.sent, 0, "no messages before consent")
  equal(P(s).Post("Enemy", 100, "2h"), nil, "cannot publish without consent")
  s:slash("HIGHGROUND", "bounty shared receive on")
  equal(s.joins, 1, "receive opt-in joins")
  equal(P(s).Publishing(), false, "publishing is independent")
  s:slash("HIGHGROUND", "bounty shared receive off")
  equal(s.leaves, 1, "opt-out leaves")
  equal(#P(s).outbox, 0, "queued sends discarded")
end)

test("the shared channel moves after the player's channels", function()
  local s = F.new("Alice", { saved = {}, channels = { [2] = "General", [3] = "Trade", [5] = "Custom" } })
  s:slash("HIGHGROUND", "bounty shared receive on")
  s:advance(5)
  equal(s.channels[1], "General", "General moves up to /1")
  equal(s.channels[2], "Trade", "Trade follows")
  equal(s.channels[3], "Custom", "custom channels keep their order")
  equal(s.channels[5], P(s).CHANNEL, "shared channel is last")
  s.channels[4] = "LocalDefense"
  s:advance(2)
  equal(s.channels[5], P(s).CHANNEL, "a channel filling a gap leaves it last")
end)

test("channels joined after the shared one still come first", function()
  local s = F.new("Alice", { saved = {} })
  s:slash("HIGHGROUND", "bounty shared receive on")
  equal(s.channels[1], P(s).CHANNEL, "first join takes /1")
  s.channels[2], s.channels[3] = "General", "Trade"
  s:advance(3)
  equal(s.channels[1], "General", "General is /1")
  equal(s.channels[2], "Trade", "Trade is /2")
  equal(s.channels[3], P(s).CHANNEL, "shared channel is last")
end)

test("a channel swap the game ignores is retried slowly and then given up", function()
  local s = F.new("Alice", { saved = {}, channels = { [2] = "General" } })
  s.ignoreSwaps = true
  s:slash("HIGHGROUND", "bounty shared receive on")
  s:advance(5)
  equal(s.swaps, 1, "waits for the first swap")
  s:advance(600)
  equal(s.swaps, 20, "stops after 20 attempts")
end)

test("account identity survives reloads and alts without duplicating a target", function()
  local a = F.new("Alice")
  local offer = F.post(a)
  local alt = F.new("Alt", { network = P(a).Copy(P(a).db) })
  equal(P(alt).db.id, P(a).db.id, "persistent account-wide contributor")
  equal(P(alt).Post("Enemy", 800, "4h"), nil, "alt cannot add a second contribution or spend Alice's gold")
  local again = F.new("Alice", { network = P(a).Copy(P(a).db) })
  local updated = F.post(again, "Enemy", 800, "4h")
  equal(updated.id, offer.id, "updates retain pledge identity")
  equal(updated.revision, 2, "updates advance revision")
  equal(F.count(P(again).Data().offers), 1, "one contribution")
end)

test("different contributors stack; duplicate and reordered wire messages do not", function()
  local a, b, hunter = F.new("Alice"), F.new("Bob"), F.new("Hunter")
  F.post(a, "Iron Fist-Other", 500, "2h")
  F.post(b, "Iron Fist-Other", 1000, "1d")
  local packets = F.flush(a)
  local reverse = {}; for i = #packets, 1, -1 do reverse[#reverse + 1] = packets[i] end
  F.deliver(a, hunter, reverse); F.deliver(a, hunter, packets); F.deliver(b, hunter)
  equal(P(hunter).Find("Iron Fist-Other").gold, 1500, "summed once")
  equal(#P(hunter).Find("Iron Fist-Other").contributions, 2, "two contributors")
  equal(P(hunter).Find("Iron Hands-Other"), nil, "never matches only a first name")
  equal(P(hunter).Find("Iron Fist-Realm"), nil, "never merges realms")
  F.post(a, "Iron Fist-Other", 600, "3h"); F.deliver(a, hunter)
  F.deliver(a, hunter, packets)
  equal(P(hunter).Find("Iron Fist-Other").gold, 1600, "stale revision cannot revert an edit")
end)

test("each pledge expires independently and stale funds never count as available", function()
  local a, b, h = F.new("Alice"), F.new("Bob"), F.new("Hunter")
  F.post(a, nil, 500, "5m"); F.post(b, nil, 1000, "2h")
  F.deliver(a, h); F.deliver(b, h)
  h.now = h.now + 301
  equal(P(h).Find("Enemy").gold, 0, "offline funding has become unknown")
  equal(P(h).Find("Enemy").pledgedGold, 1000, "expired pledge excluded from total")
  equal(P(h).Funds(P(h).Find("Enemy").contributions[1]), "unknown", "unknown is not insufficient")
  b.now = h.now; P(b).CheckFunds(true); F.deliver(b, h)
  equal(P(h).Find("Enemy").gold, 1000, "fresh author heartbeat restores eligible contribution")
end)

test("one gold budget covers all pledges, pending claims and the expiry grace period", function()
  local a = F.new("Alice", { gold = 1000 })
  a.ns.Core.SetOption("bountyRequireGold", true)
  local first = F.post(a, "First", 800, "5m")
  equal(P(a).Post("Second", 800, "2h"), nil, "no double allocation")
  F.post(a, "Second", 200, "2h")
  a.money = 900 * 10000; a:event("PLAYER_MONEY")
  equal(P(a).Funds(first), "available", "oldest pledge retains priority")
  equal(P(a).Funds(P(a).Own("Second")), "insufficient", "newer pledge underfunded")
  assert(F.said(a, "Insufficient funds") > 0, "poster notified")
  a.money = 1000 * 10000; a:event("PLAYER_MONEY")
  equal(P(a).Funds(P(a).Own("Second")), "available", "funding recovery")
  a.now = a.now + 301
  equal(P(a).Available(), 0, "expired pledge reserved during claim window")
  a.now = a.now + P(a).CLAIM_WINDOW
  equal(P(a).Available(), 800 * 10000, "unused reservation released after claim window")
  a.money = nil
  equal(P(a).Post("Third", 1, "2h"), nil, "unreadable funds cannot publish")
end)

test("receivers see later funding shortfalls and exact threshold crossings alert once", function()
  local a, b, h = F.new("Alice"), F.new("Bob"), F.new("Hunter")
  h.ns.Core.SetOption("bountyMinGold", 1000)
  h:advance(13); a.now = h.now; b.now = h.now
  F.post(a, nil, 600); F.deliver(a, h); h:advance(1)
  equal(F.said(h, "Shared bounty:"), 0, "below threshold")
  F.post(b, nil, 400); F.deliver(b, h); h:advance(1)
  equal(F.said(h, "Shared bounty:"), 1, "combined threshold crossed")
  P(b).CheckFunds(true); F.deliver(b, h); h:advance(1)
  equal(F.said(h, "Shared bounty:"), 1, "heartbeat is not a new bounty")
  a.money = 0; a:event("PLAYER_MONEY"); F.deliver(a, h); h:advance(1)
  equal(P(h).Find("Enemy").gold, 400, "receiver total decreases")
  equal(P(h).Find("Enemy", true), nil, "sightings respect eligible total")
  a.money = 10000 * 10000; a:event("PLAYER_MONEY"); F.deliver(a, h); h:advance(1)
  equal(F.said(h, "Shared bounty:"), 1, "cooldown prevents funding-flap spam")
end)

test("author checks, malformed packets, scope and tombstones block forged or stale changes", function()
  local a, h, evil = F.new("Alice"), F.new("Hunter"), F.new("Mallory")
  local offer = F.post(a)
  local packets = F.flush(a); F.deliver(a, h, packets)
  local fake = P(a).Copy(offer); fake.gold = 9000; fake.revision = fake.revision + 1
  equal(P(h).Merge(fake, evil.ns.Bounty.Me()), false, "ID does not authorize another sender")
  P(evil).Enqueue("offer", fake); F.deliver(evil, h)
  equal(P(h).Find("Enemy").gold, 500, "wire also checks actual sender")
  P(h).ReceivePart("1:x:1:999999:malformed", "Alice-Realm")
  equal(F.count(P(h).incoming), 0, "oversized input not buffered")
  local elsewhere = F.new("Other", { realm = "OtherRealm" }); F.deliver(a, elsewhere, packets)
  equal(#P(elsewhere).All(), 0, "different realm scope")
  assert(P(a).Withdraw(offer)); F.deliver(a, h); F.deliver(a, h, packets)
  equal(P(h).Find("Enemy"), nil, "old snapshot cannot resurrect withdrawal")
  local h2 = F.new("OptedOut", { saved = {} }); F.deliver(a, h2, packets)
  equal(F.count(P(h2).Data().offers), 0, "opt-out ignores unsolicited packets")
end)

test("an offer copying this account's ID never counts as mine", function()
  local a, evil = F.new("Alice"), F.new("Mallory")
  a.ns.Core.SetOption("bountyRequireGold", true)
  local own = F.post(a)
  local fake = P(evil).Copy(F.post(evil, "Target-Realm", 900)); F.flush(evil)
  fake.contributor, fake.gold, fake.walletScope = P(a).db.id, 9000000, nil
  P(evil).Enqueue("offer", fake); F.deliver(evil, a)
  equal(P(a).Data().offers[fake.id], nil, "a stranger's offer with this account's ID is refused")
  P(a).Data().offers[fake.id] = fake -- as saved before this check
  equal(P(a).Mine(fake), false, "a saved copy is not mine")
  equal(P(a).Own("Target-Realm"), nil, "nor my offer on its target")
  equal(P(a).Reserved(), 500 * 10000, "nor counted against my gold")
  P(a).CheckFunds(true)
  equal(own.funds, "available", "my real offer stays funded")
  equal(F.post(a, "Target-Realm", 600).contributor, P(a).db.id, "I can still post on its target")
end)

test("one sender cannot fill the shared board", function()
  local a, evil, b = F.new("Alice"), F.new("Mallory"), F.new("Bob")
  P(a).MAX_SENDER = 3
  local posted = {}
  for i, name in ipairs({ "One-Realm", "Two-Realm", "Three-Realm", "Four-Realm" }) do
    posted[i] = F.post(evil, name, 100); F.deliver(evil, a); evil.now = evil.now + 10; a.now = evil.now
  end
  equal(F.count(P(a).Data().offers), 3, "a sender keeps at most their share")
  equal(P(a).Data().offers[posted[1].id], nil, "their oldest offer makes room")
  assert(P(a).Claim("Two-Realm"))
  F.post(evil, "Five-Realm", 100); F.deliver(evil, a)
  assert(P(a).Data().offers[posted[2].id], "an offer with an open claim is kept")
  equal(P(a).Data().offers[posted[3].id], nil, "the next oldest goes instead")
  F.post(b, "One-Realm", 100); F.deliver(b, a)
  assert(P(a).Own("One-Realm") == nil and P(a).Find("One-Realm"), "other senders are still accepted")
end)

for _, client in ipairs({ "cata", "retail" }) do
  test(client .. ": reducing a rejected 3000g draft to 2g clears its error and spends only 2g of the budget", function()
    local s = F.new("Alice", { client = client, gold = 200, saved = { bountyRequireGold = true } })
    local B, p = s.ns.Bounty, P(s)
    local w = B.Form.Open("Enemy-Other", "public")
    flow.click(w.action); w.gold:SetText("3000"); flow.click(w.expiryButtons["2h"]); w.note:SetText("Keep this note")
    flow.save(w)
    assert(w:IsShown() and w.error:GetText():find("3000g needed", 1, true), "error identifies the submitted amount")
    assert(w.error:GetText():find("200g available", 1, true), "error explains the current budget")
    equal(F.count(p.Data().offers), 0, "failed draft creates no pledge")
    equal(p.Available(), 200 * 10000, "failed amount does not reserve gold")
    equal(p.Publishing(), false, "failed draft does not enable publishing")
    w.gold:SetText("2")
    equal(w.error:GetText(), "", "editing clears the obsolete insufficient-gold warning")
    equal(w.note:GetText(), "Keep this note", "editing preserves the rest of the draft")
    equal(w.formMode, "public", "audience retained")
    flow.save(w)
    equal(p.Own("Enemy-Other").gold, 2, "current amount is published")
    equal(F.count(p.Data().offers), 1, "only one pledge is created")
    equal(p.Available(), 198 * 10000, "only the successful amount is committed")
    equal(w.error:GetText(), "", "successful save retains no old error")
    assert(not w:IsShown(), "successful form closes")
    s:assertHealthy()
  end)
end

test("retrying a corrected draft still checks current funds and other commitments", function()
  local s = F.new("Alice", { client = "cata", gold = 200 })
  s.ns.Core.SetOption("bountyRequireGold", true)
  F.post(s, "Existing", 199)
  local w = s.ns.Bounty.Form.Open("Enemy-Other", "public")
  w.gold:SetText("3000"); flow.save(w)
  w.gold:SetText("2")
  equal(w.error:GetText(), "", "editing clears the old result")
  flow.save(w)
  assert(w:IsShown() and w.error:GetText():find("2g needed; 1g available", 1, true), "retry checks the new amount against real commitments")
  equal(F.count(P(s).Data().offers), 1, "failed retry creates no pledge")
  s.money = 201 * 10000; s:event("PLAYER_MONEY")
  flow.save(w)
  equal(P(s).Own("Enemy-Other").gold, 2, "retry uses the latest carried gold")
  equal(P(s).Available(), 0, "existing pledge remains accounted for")
  s:assertHealthy()
end)

test("shared publishing is explicit, validates before opt-in, and keeps one target", function()
  local s = F.new("Alice", { saved = { bountyRequireGold = true } })
  local B = s.ns.Bounty
  local personal = assert(B.Add("Enemy-Other", 500, "flight master"))
  B.Board.Open()
  local row = B.Board.win.rows[1]
  row.details:Click("LeftButton")
  flow.click(flow.action(B.Details.win, "Change audience"))
  local w = B.Form.win
  equal(w.formMode, "public", "audience selected")
  equal(w.gold:GetText(), "500", "reward carried into draft")
  equal(w.note:GetText(), personal.note, "context retained")
  equal(P(s).Publishing(), false, "opening a draft never opts in")
  assert(w.action:IsEnabled(), "no disabled prerequisite")
  equal(w.action:GetText(), "Next: reward", "creation starts at the first step")
  w.gold:SetText("9999999"); flow.save(w)
  equal(P(s).Publishing(), false, "invalid draft does not opt in")
  assert(w.error:GetText():find("Insufficient", 1, true), "visible inline error")
  w.gold:SetText("500"); flow.click(w.expiryButtons["2h"]); flow.save(w)
  local pledge = assert(P(s).Own(personal.name))
  equal(P(s).Publishing(), true, "final action enables publishing")
  equal(P(s).Receiving(), false, "publishing is independent from receiving")
  equal(pledge.expiresAt - P(s).Now(), 7200, "chosen duration")
  equal(#B.BoardModel.Rows("mine"), 1, "publication replaces private draft")
  equal(B.BoardModel.Rows("mine")[1].visibility, "Shared", "audience visible")
  local prefs = B.Preferences.Open()
  prefs.receive:SetChecked(true)
  prefs.threshold:SetFocus(); prefs.threshold:SetText("800"); prefs.threshold:ClearFocus()
  equal(s.ns.Core.O("bountyMinGold"), 800, "alert minimum saved")
  P(s).OpenDetails("Enemy-Other")
  local facts = {}
  for _, row in ipairs(B.Details.win.cards[1].factRows) do facts[row.label.text] = row.value.text end
  equal(facts.FUNDS, "Reported available", "funding is a labelled row")
  assert(facts.EXPIRES:find(" left", 1, true), "expiry with time left: " .. facts.EXPIRES)
  assert(B.Details.win.terms.text:find("reported automatically", 1, true))
  assert(P(s).Post("Enemy-Other", 800, "4h", "flight master"))
  P(s).Fill(personal.name, personal)
  equal(w.gold:GetText(), "800", "current contribution takes priority over old draft")
  P(s).Fill("Another-Other")
  equal(w.gold:GetText(), "", "unrelated target does not inherit reward")
  equal(w.note:GetText(), "", "unrelated target does not inherit terms")
  s:assertHealthy()
end)

for _, client in ipairs({ "retail", "cata" }) do
  test(client .. ": discovery synchronizes online posters and failed sends are retried", function()
    local a, h = F.new("Alice", { client = client }), F.new("Hunter", { client = client })
    local p = F.post(a)
    if client == "cata" then
      assert(a.chat[1] and a.chat[1].channel == "CHANNEL", "dedicated chat discovery")
      a:event("CHAT_MSG_CHANNEL", h.chat[1].text, h.ns.Bounty.Me(), "", "", "", "", "", 1, P(a).CHANNEL)
      a:advance(11)
      for _, packet in ipairs(a.sent) do assert(packet.channel ~= "CHANNEL", "Classic data uses whispers") end
    else P(a).Peer(h.ns.Bounty.Me()); a:advance(11) end
    h.now = a.now
    F.deliver(a, h, a.sent); F.deliver(a, h)
    equal(P(h).Find("Enemy").gold, 500, "late join gets author snapshot")
    P(a).QueueOffer(p, h.ns.Bounty.Me()); a.sendResult = 3
    P(a).Flush(); assert(#P(a).outbox > 0, "throttled send retained")
    a.sendResult = 0; F.deliver(a, h)
    equal(P(h).Find("Enemy").gold, 500, "retry remains idempotent")
  end)
end

test("Classic listeners introduce themselves when a new poster joins", function()
  local h = F.new("Hunter", { client = "cata", saved = { bountyReceive = true } })
  local a = F.new("Alice", { client = "cata" })
  F.post(a)
  h:event("CHAT_MSG_CHANNEL", a.chat[1].text, a.ns.Bounty.Me(), "", "", "", "", "", 1, P(h).CHANNEL)
  h:advance(11); a.now = h.now
  F.deliver(h, a, h.sent); F.deliver(h, a)
  a:advance(11); h.now = a.now
  F.deliver(a, h, a.sent); F.deliver(a, h)
  equal(P(h).Find("Enemy").gold, 500, "new poster discovers existing receive-only listener")
end)

test("future saved-data versions are preserved and disable the shared service", function()
  local data = { version = 999, id = "future-account", scopes = { untouched = true } }
  local s = F.new("Alice", { network = data })
  equal(P(s).ready, false, "unsupported schema not used")
  equal(s.env.HighgroundBountyNetworkDB, data, "saved data preserved")
  equal(data.scopes.untouched, true, "no destructive downgrade")
  equal(P(s).Post("Enemy", 500, "2h"), nil, "publishing blocked until compatible version")
  assert(P(s).NetworkStatus():find("newer addon version", 1, true))
end)
t.finish("Public bounties: " .. t.tests .. " scenarios")
