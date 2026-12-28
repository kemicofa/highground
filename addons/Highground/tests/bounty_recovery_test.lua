local t = dofile("../../tools/harness.lua")("bounty saved data")
local F = dofile("tests/bounties/public/fixture.lua")

t.test("a bad row on another board cannot interrupt login or erase a valid offer", function()
  local poster = F.new("Alice", { gold = 1000 })
  local original = F.post(poster, "Enemy", 500)
  local p = F.P(poster)
  local db = p.Copy(p.db)
  db.scopes["other"] = { offers = "damaged" }
  db.scopes["broken"] = 17
  db.scopes[p.Scope()].claims.broken = 42
  db.scopes[p.Scope()].decisions = "bad"
  db.scopes[p.Scope()].deliveries = { bad = { at = p.Now(), attempts = "broken" } }
  db.sequence = "lost"
  local restored = F.new("Alice", { network = db, gold = 1000 })
  local board = F.P(restored)
  restored:advance(3)
  t.equal(board.Own("Enemy").id, original.id, "the healthy row remains usable")
  t.equal(board.Available(), 500 * 10000, "the healthy reservation is still counted")
  t.equal(board.Data().bountyRecovery.claims.broken, 42, "original retained in its own scope")
  t.equal(board.Data().bountyRecovery.collections.decisions, "bad", "damaged decisions retained")
  t.equal(board.Data().bountyRecovery.deliveries.bad.attempts, "broken", "bad retry data removed from use")
  t.equal(board.db.scopes.other.bountyRecovery.collections.offers, "damaged", "pruning preserves saved recovery data")
  t.equal(board.db.bountyRecovery.scopes.broken, 17, "bad scope retained outside live boards")
  t.equal(F.said(restored, "unreadable bounty records"), 1, "one notice for all damaged rows")
  local nextOffer = F.post(restored, "Next", 100)
  assert(nextOffer.id ~= original.id and board.Data().offers[original.id], "a damaged counter cannot replace the first offer")
  restored:command("bounty claims")
  restored:assertHealthy()
  local again = F.new("Alice", { network = board.Copy(board.db), gold = 1000 })
  t.equal(F.P(again).Available(), 400 * 10000, "both original reservations survived")
  t.equal(F.said(again, "unreadable bounty records"), 0, "the same recovery never warns twice")
  again:assertHealthy()
end)

t.test("optional damage cannot erase an approved payment or the remaining history", function()
  local poster, hunter = F.new("Alice"), F.new("Hunter")
  local p = F.P(poster)
  local offer = F.post(poster, "Enemy", 500)
  F.deliver(poster, hunter)
  assert(F.P(hunter).Claim("Enemy"))
  F.deliver(hunter, poster)
  local claim = assert(F.claim(poster))
  assert(p.ChangeClaim(claim, "approved"))
  local db = p.Copy(p.db)
  local data = db.scopes[p.Scope()]
  data.claims[claim.id].evidence, data.claims[claim.id].cause = {}, "broken"
  data.offers[offer.id].history[2] = {}
  data.offers[offer.id].fundsRevision = "lost"
  data.offers[offer.id].killsRequired = "1"
  local restored = F.new("Alice", { network = db, gold = 1000 })
  local board, row = F.P(restored), assert(F.claim(restored))
  local saved = assert(board.Data().offers[offer.id])
  t.equal(row.state, "approved", "the approved row is still payable")
  t.equal(board.Available(), 500 * 10000, "the debt is reserved")
  t.equal(saved.killsRequired, 1, "the saved count is numeric again")
  t.equal(saved.history[1].gold, 500, "healthy snapshots are retained")
  t.equal(saved.history[2], nil, "only the damaged revision leaves")
  t.equal(board.Data().bountyRecovery.proof[claim.id].cause, "broken", "bad evidence is retained separately")
  t.equal(row.evidence, "manual report", "no killing blow is inferred")
  t.equal(row.cause, nil, "no invented cause")
  restored:command("bounty claims")
  restored.ns.Bounty.Ledger.win.actions[2]:Click()
  t.equal(row.state, "paid", "the owner can still mark the claim paid")
  restored:assertHealthy()
end)

t.test("sparse character and faction lists keep later rows and cannot hide other organizations", function()
  local a = F.new("Alice", { guild = "Watch", rank = 0 })
  local B, p = a.ns.Bounty, F.P(a)
  local personal = assert(B.Add("Enemy", 1))
  local one = assert(B.Ledger.Record(personal, "Alice-Realm"))
  local two = assert(B.Ledger.Record(assert(B.Add("Other", 2)), "Alice-Realm"))
  assert(B.Add("Guild", 200)); assert(B.Submit("Guild"))
  local list = B.Ledger.All()
  list[1], list[2], list[4], list[1000000] = 4, two, {}, one
  local kills = B.Kills.History()
  personal.seenAt, personal.seenZone = "damaged", {}
  kills[1] = "broken"
  kills[5] = { name = personal.name, killedAt = one.killedAt, hunter = B.Me(), evidence = "observed killing blow" }
  B.Personal().bad = { state = "personal", gold = "bad" }
  B.Guild().bad = false
  B.Scope.Saved("bountyGuild").other = "bad"
  B.Scope.Saved("bountyOrganizations")[a.ns.Scope.Social()] = "bad"
  B.Scope.Saved("bountyMatchesAt").bad = "bad"
  local saved = p.Copy(a.ns.Core.db)
  local restored = F.new("Alice", { guild = "Watch", rank = 0, saved = saved, network = p.Copy(p.db) })
  local board = restored.ns.Bounty
  local rows = board.Ledger.All()
  t.equal(#rows, 2, "the valid rows have no holes")
  t.equal(rows[1].id, two.id, "newest remains first")
  t.equal(rows[2].id, one.id, "the last valid report is preserved")
  assert(board.Kills.Confirmed(rows[2]), "a valid later kill is retained")
  t.equal(board.Personal().bad, nil, "bad personal row separated")
  local good = assert(board.Personal()[board.Key(personal.name)])
  t.equal(good.seenAt, nil, "a damaged sighting does not cost a bounty")
  t.equal(good.seenZone, nil, "unreadable zones stay out of the board")
  t.equal(restored.ns.Scope.Store("character").bountyRecovery.bountyPersonal.bad.gold, "bad", "personal recovery is local")
  t.equal(board.Guild()["guild-realm"].gold, 200, "valid guild entries survive")
  t.equal(board.Public.Reserved(), 200 * 10000, "only the guild pledge is reserved")
  restored:command("bounty"); restored:command("bounty claims")
  restored:assertHealthy()
end)

t.test("a Forever ruleset change repairs only the newly opened local lists", function()
  local opts = { build = 16001, ruleset = "Hardcore" }
  local hc = F.new("Alice", opts)
  local B = hc.ns.Bounty
  local hcRow = assert(B.Add("Private", 50))
  B.Personal().bad = 12
  B.Ledger.All()[1] = false
  local pve = F.new("Alice", { build = 16001, ruleset = "PvE", saved = B.Public.Copy(hc.ns.Core.db) })
  local board = pve.ns.Bounty
  t.equal(F.said(pve, "unreadable bounty records"), 0, "the unopened ruleset has no effect")
  t.equal(next(board.Personal()), nil, "private bounties do not cross rulesets")
  pve.ruleset = "Hardcore"
  pve:event("PLAYER_ENTERING_WORLD")
  t.equal(board.Personal().bad, nil, "the damaged record is separated on change")
  t.equal(board.Personal()[board.Key(hcRow.name)].gold, 50, "the original bounty is available")
  t.equal(F.said(pve, "unreadable bounty records"), 1, "one warning on the affected ruleset")
  pve:assertHealthy()
end)

t.test("unchanged scope ticks do no recovery work and counters cannot collide with other boards", function()
  local poster = F.new("Alice")
  local p = F.P(poster)
  local original = F.post(poster)
  local db = p.Copy(p.db)
  local another = p.Copy(original)
  another.id, another.by, another.history, another.contributor = "foreign.1", "Other-Realm", nil, "another.account"
  db.scopes[p.Scope()].offers[another.id] = another
  db.scopes["old"] = { offers = { [db.id .. ".17"] = 1 } }
  db.scoped = { character = { old = { bountySuggestions = { events = { { id = db.id .. ".2100" } } } } } }
  db.sequence = 0
  local restored = F.new("Alice", { network = db })
  local B, board = restored.ns.Bounty, F.P(restored)
  -- The login handshake also consumes IDs.
  assert(board.db.sequence >= 2100, "new keys follow saved suggestions across characters")
  local nextID = board.db.sequence + 1
  t.equal(board.NewID(), db.id .. "." .. nextID, "numbering continues from the recovered counter")
  t.equal(board.Data().offers[another.id].history, nil, "no empty history allocated for remote offers")
  local runs, originalLocal = 0, B.Recovery.Local
  B.Recovery.Local = function() runs = runs + 1; return originalLocal() end
  for _ = 1, 100 do B.Scope.Check() end
  t.equal(runs, 0, "an unchanged board never rescans")
  board.db.sequence = 1000000000
  local id = board.NewID()
  assert(board.ID(id) and id ~= original.id and board.CanManage(board.Data().offers[original.id]), "old identity remains usable")
  restored:assertHealthy()
end)

t.finish("Bounty saved data: " .. t.tests .. " scenarios")
