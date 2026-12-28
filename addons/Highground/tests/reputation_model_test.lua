local t = dofile("../../tools/harness.lua")("reputation model")
local F = dofile("tests/reputation/fixture.lua")
local test, equal = t.test, t.equal

test("native opt-in, moderation and revocations survive reload and native role changes", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  local target = F.target(s)
  local ban = assert(W.Decide(c, target, "ban", { toxic = true }, "Reason"))
  assert(W.Match(target))
  local revoke = assert(W.Decide(c, target, "revoke", {}, "Corrected"))
  assert(not W.Match(target), "revoked approval is inactive")
  assert(W.MergeOperation(c, ban, W.Me()), "replayed record is idempotent")
  W.Changed(c)
  assert(not W.Match(target), "old approval cannot resurrect revocation")
  s.native[42].members[W.Me()].role = 4
  s:event("CLUB_SELF_MEMBER_ROLE_UPDATED", 42)
  equal(W.Decide(c, target, "ban", { toxic = true }, ""), nil, "demoted self cannot moderate")
  equal(c.operations[revoke.id].kind, "revoke", "historical decisions retained after demotion")
  s.native[42].members[W.Me()].role = 1
  local reinstated = assert(W.Decide(c, target, "ban", { toxic = true }, "New review"))
  equal(reinstated.clears[W.Me()], revoke.sequence, "explicit reinstatement acknowledges revocation")
  local again = F.new("Owner", { database = W.Copy(W.db), native = s.native })
  assert(F.W(again).Match(F.target(again)), "accepted history survives reload")
  W.Disable(c)
  assert(not W.Match(target), "feature opt-out immediately stops filtering")
  assert(s.ns.Organizations.IsMember(c.id), "opt-out does not leave WoW community")
end)

test("removed memberships stop cached filtering and incoming forged policies", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  assert(W.Decide(c, F.target(s), "ban", { toxic = true }, ""))
  assert(W.Match(F.target(s)), "cache primed")
  s.native[42].members[W.Me()] = nil
  assert(not W.Match(F.target(s)), "cached entry rechecks native membership")
  equal(W.Enable(c.id), nil, "cannot opt into organization after leaving")
  W.Handle({ kind = "policy", community = c.id, policy = { roles = { [W.Me()] = "owner" } } }, "Outsider-Realm")
  equal(W.CanModerate(c), false, "network policy cannot supply membership or authority")
end)

test("members propose, native moderators decide, account reports deduplicate", function()
  local s = F.new("Member", { native = F.native("Owner") })
  local W, c = F.W(s), F.community(s)
  equal(W.Decide(c, F.target(s), "ban", { toxic = true }, ""), nil, "member has no decision authority")
  local first = assert(W.Submit(c, F.target(s), { toxic = true }, "First note"))
  local second = assert(W.Submit(c, F.target(s), { scamming = true }, "Amended note"))
  equal(first.id, second.id, "one report identity")
  equal(second.revision, 2, "amendment revision")
  equal(W.Count(c.reports), 1, "one proposal per identity and target")
  assert(not W.Match(F.target(s)), "unapproved reports never filter")
  local fake = W.Copy(second); fake.id = W.NewID(); fake.by = "Outsider-Realm"
  equal(W.MergeReport(c, fake, fake.by), false, "nonmember report rejected")
end)

test("one character has one vote per player and a bounded share; reviewed reports expire", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  local function Report(account, name, by)
    return { id = W.NewID(), account = account, by = by or "Member-Realm", target = F.target(s, name),
      categories = { toxic = true }, note = "", revision = 1, at = W.Now() }
  end
  local first = Report("account1", "Enemy-Realm")
  assert(W.MergeReport(c, first, "Member-Realm"))
  local ok, why = W.MergeReport(c, Report("account2", "Enemy-Realm"), "Member-Realm")
  equal(ok, false, "an invented account ID adds no second vote")
  equal(why, "duplicate", "same reporter")
  for i = 2, W.REPORTS_PER_MEMBER do
    assert(W.MergeReport(c, Report("account1", "Enemy" .. string.char(96 + math.floor(i / 26), 97 + i % 26) .. "-Realm"), "Member-Realm"))
  end
  ok, why = W.MergeReport(c, Report("account3", "Last-Realm"), "Member-Realm")
  equal(why, "full", "one member cannot fill the store")
  local other = Report("account4", "Last-Realm", "Moderator-Realm")
  assert(W.MergeReport(c, other, "Moderator-Realm"), "other members still report")
  assert(W.Decide(c, F.target(s, "Enemy-Realm"), "ban", { toxic = true }, ""))
  s.now = s.now + (W.REPORT_DAYS - 1) * 86400
  W.nextSync = 0; s:advance(0.2)
  assert(c.reports[first.id], "a reviewed report is kept for REPORT_DAYS")
  s.now = s.now + 2 * 86400
  W.nextSync = 0; s:advance(0.2)
  equal(c.reports[first.id], nil, "then the reviewed report is dropped")
  assert(c.reports[other.id], "unreviewed reports stay")
  equal(W.Count(c.reports), W.REPORTS_PER_MEMBER, "only reviewed reports expire")
  s:assertHealthy()
end)

test("fresh installs only discover native moderators until enablement is confirmed", function()
  for _, args in ipairs({ {}, { build = 16001 }, { client = "cata" } }) do
    local s = F.new(args.build == 16001 and "Owner Bright" or "Owner", args)
    local W = F.W(s)
    s:advance(20)
    for _, item in ipairs(W.outbox) do
      equal(item.packet.kind, "presence_query", "discovery does not send reports or decisions")
      assert(s.ns.Organizations.CanModerate(item.packet.community, item.target), "only native moderators are probed")
    end
    equal(next(W.communities), nil, "unconfirmed discovery does not activate any organization")
    if args.client == "cata" then equal(#s.sent, 0, "no guild or native communities to discover") end
    equal(W.Create, nil, "no custom creation")
    equal(W.Join, nil, "no custom joins")
    equal(W.SetRole, nil, "no custom moderator registry")
    equal(W.Invite, nil, "no custom invitation protocol")
    W.Command(""); s:assertHealthy()
    equal(W.UI.mode, "organizations", "fresh workflow selects existing organizations")
  end
end)

test("a new report after retention needs a fresh review", function()
  local s = F.new("Owner")
  local W, c, target = F.W(s), F.community(s), F.target(s)
  local first = assert(W.Submit(c, target, { toxic = true }, "Earlier incident"))
  assert(W.Decide(c, target, "dismiss", {}, "Resolved"))
  s.now = s.now + (W.REPORT_DAYS + 1) * 86400
  W.PruneReports(c)
  equal(c.reports[first.id], nil, "the old reviewed report expired")
  local nextReport = assert(W.Submit(c, target, { scamming = true }, "New incident"))
  equal(W.FindCase(c, target).pending, 1, "an older decision cannot review a future report")
  assert(nextReport.revision > first.revision, "the review counter survives report cleanup")
  s:assertHealthy()
end)

test("successive decisions cover the remaining members and any amended reports", function()
  local s = F.new("Owner")
  local W, c, target = F.W(s), F.community(s), F.target(s)
  for i = 1, W.MAX_MEMBERS do
    local id = W.NewID()
    c.reports[id] = { id = id, account = string.format("account%020d", i),
      by = "Member" .. string.char(97 + math.floor(i / 676), 97 + math.floor(i / 26) % 26, 97 + i % 26) .. "-Realm",
      target = W.Copy(target), categories = { toxic = true }, note = "", revision = 100, at = W.Now() }
  end
  W.Changed(c)
  local first = assert(W.Decide(c, target, "dismiss", {}, "Reviewed"))
  local row = W.FindCase(c, target)
  assert(row.pending > 0 and row.pending < W.MAX_MEMBERS / 2)
  local amended = row.reports[next(first.reviewed)]
  amended.revision = amended.revision + 1
  W.Changed(c)
  local second = assert(W.Decide(c, target, "dismiss", {}, "Reviewed"))
  equal(W.FindCase(c, target).pending, 0, "a second review reaches the rest of the list")
  equal(second.reviewed[amended.account], amended.revision, "amendments also get priority")
  assert(#s.ns.Codec.Pack(second) <= W.MAX_RECORD)
  local again = F.new("Owner", { database = W.Copy(W.db), native = s.native })
  local A = F.W(again)
  equal(A.FindCase(A.Get(c.id), target).pending, 0, "both parts survive a reload")
  s:assertHealthy(); again:assertHealthy()
end)

test("a few hundred long but valid account IDs can exceed one record", function()
  local s = F.new("Owner")
  local W, c, target = F.W(s), F.community(s), F.target(s)
  local op = W.Copy(assert(W.Decide(c, target, "dismiss", {}, "Reviewed")))
  for i = 1, 400 do op.reviewed[string.format("%080d", i)] = 1 end
  assert(W.ValidOperation(c, op) and #s.ns.Codec.Pack(op) > W.MAX_RECORD)
  W.FitOperation(op, W.MAX_RECORD)
  assert(#s.ns.Codec.Pack(op) <= W.MAX_RECORD, "fit by encoded bytes regardless of report count")
  assert(W.Count(op.reviewed) > 0)
  s:assertHealthy()
end)

test("a reviewed proposal need not be resent after the delivery receipt was lost", function()
  local s = F.new("Member", { native = F.native("Owner") })
  local W, c, target = F.W(s), F.community(s), F.target(s)
  local r = assert(W.Submit(c, target, { toxic = true }, "Incident"))
  local author = "Owner-Realm"
  local op = { id = author .. ":1", by = author, sequence = 1, clock = 1, at = W.Now(), target = W.Copy(target),
    kind = "dismiss", categories = {}, note = "Handled", clears = {}, reviewed = { [r.account] = r.revision } }
  assert(W.MergeOperation(c, op, author))
  assert(W.db.pending[r.id], "no delivery receipt")
  s.now = s.now + (W.REPORT_DAYS + 1) * 86400
  W.PruneReports(c)
  equal(c.reports[r.id], nil, "old reviewed note expired")
  equal(W.db.pending[r.id], nil, "the old note is no longer waiting to be sent")
  local nextReport = assert(W.Submit(c, target, { scamming = true }, "New incident"))
  assert(W.db.pending[nextReport.id] and W.FindCase(c, target).pending == 1)
  s:assertHealthy()
end)

test("a member's fresh report reaches a reviewer whose cleanup runs later", function()
  local native = F.native("Owner")
  local owner, member = F.new("Owner", { native = native }), F.new("Member", { native = native })
  local W, M, c = F.W(owner), F.W(member), F.community(owner)
  local mc = F.join(owner, member, c)
  local target = F.target(member)
  local first = assert(M.Submit(mc, target, { toxic = true }, "Earlier incident"))
  F.pump({ owner, member }, 10)
  assert(c.reports[first.id] and not M.db.pending[first.id], "first report received")
  local decision = assert(W.Decide(c, target, "dismiss", {}, "Resolved"))
  F.pump({ owner, member }, 15)
  assert(mc.operations[decision.id], "member received the review")
  local elapsed = (W.REPORT_DAYS + 1) * 86400
  member.now, owner.now = member.now + elapsed, owner.now + elapsed
  M.PruneReports(mc)
  local fresh = assert(M.Submit(mc, target, { scamming = true }, "New incident"))
  assert(fresh.id ~= first.id and fresh.revision > first.revision)
  local early = W.Copy(fresh); early.at = first.at
  owner.now = owner.now - elapsed
  equal(W.MergeReport(c, early, M.Me()), false, "an unexpired report cannot be replaced by a new ID")
  owner.now = owner.now + elapsed
  local review = W.Copy(c); review.operations = {}
  equal(W.MergeReport(review, fresh, M.Me()), false, "old unreviewed report still protects one vote")
  assert(W.MergeReport(c, fresh, M.Me()), "new revision replaces the expired vote before local cleanup")
  equal(W.Count(c.reports), 1, "there is still only one vote")
  equal(W.FindCase(c, target).pending, 1, "new incident awaits review")
  equal(W.MergeReport(c, first, M.Me()), false, "replay of the retired vote is ignored")
  W.PruneReports(c)
  F.pump({ owner, member }, 160)
  equal(M.db.pending[fresh.id], nil, "normal retry obtained a moderator receipt")
  equal(W.FindCase(c, target).pending, 1, "a retry does not increase the count")
  assert(W.Decide(c, target, "dismiss", {}, "Investigated"))
  F.pump({ owner, member }, 100)
  equal(M.FindCase(mc, target).pending, 0, "a new decision reaches the member")
  owner:assertHealthy(); member:assertHealthy()
end)

test("two copies of the same revision cannot acknowledge different report notes", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  local report = assert(W.Submit(c, F.target(s), { toxic = true }, "Reviewed note"))
  local copy = W.ReportWire(report)
  assert(W.MergeReport(c, copy, W.Me()), "a matching retry can be acknowledged")
  copy.note = "Another note"
  equal(W.MergeReport(c, copy, W.Me()), false, "a conflicting revision was not received")
  copy.note, copy.categories.other = report.note, true
  equal(W.MergeReport(c, copy, W.Me()), false, "a category was added")
  copy.categories.toxic = nil
  equal(W.MergeReport(c, copy, W.Me()), false, "a category was swapped")
  equal(c.reports[report.id].note, "Reviewed note", "the first version is retained")
  s:assertHealthy()
end)

test("a damaged author counter cannot block the next decision after reload", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  local first = assert(W.Decide(c, F.target(s), "ban", { toxic = true }, "Reason"))
  c.sequences[W.Me()] = "old"
  local again = F.new("Owner", { database = W.Copy(W.db), native = s.native })
  local A = F.W(again)
  local nextOp = assert(A.Decide(A.Get(c.id), F.target(again), "revoke", {}, "Corrected"))
  equal(nextOp.sequence, first.sequence + 1, "resume from accepted history")
  assert(not A.Match(F.target(again)), "the new decision takes effect")
  again:assertHealthy()
end)

test("saved indexes recover valid history, approved corrections and queued revisions", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  local ban = assert(W.Decide(c, F.target(s), "ban", { toxic = true }, "Reason"))
  local cleared = assert(W.Decide(c, F.target(s), "revoke", {}, "Corrected"))
  local r = assert(W.Submit(c, F.target(s, "Other-Realm"), { scamming = true }, "Original"))
  c.operations.wrong, c.operations[cleared.id] = c.operations[cleared.id], nil
  c.reports.old, c.reports[r.id] = c.reports[r.id], nil
  c.operations[ban.id].bad = 0/0
  c.reports.old.target.extra = 0/0
  c.sequences[W.Me()] = math.huge
  c.floors = { [W.Me()] = cleared.sequence, bad = 0/0 }
  c.nextAuthority, c.lastSync = "gone", {}
  W.db.selected, W.db.settings.reply = {}, "no"
  W.db.pending.bad = { community = c.id, report = W.ReportWire(r) }
  W.db.pending[r.id] = W.Copy(W.db.pending.bad)
  W.db.pending[r.id].report.note = "Conflicting text"
  local again = F.new("Owner", { database = W.Copy(W.db), native = s.native })
  local A = F.W(again)
  local current = A.Get(c.id)
  assert(not A.Match(F.target(again)), "a displaced revocation remains effective")
  equal(A.Count(current.operations), 2, "both decisions retained")
  equal(A.Count(current.floors), 1, "only valid floors")
  equal(current.operations[cleared.id].note, "Corrected", "recovered correction")
  equal(current.reports[r.id].note, "Original", "preserved note")
  assert(not A.db.pending.bad and not A.db.pending[r.id], "a received report cannot be requeued by a stale copy")
  assert(not A.db.settings.reply and not current.lastSync)
  assert(A.Digest(current))
  A.StartSnapshot(current, "Moderator-Realm", "new", {})
  A.RequestSync(current, true); A.SendReports(current)
  local action = assert(A.Decide(current, F.target(again), "ban", { toxic = true }, "New review"))
  equal(action.sequence, cleared.sequence + 1, "no sequence reuse")
  equal(action.clears[A.Me()], cleared.sequence, "reinstatement refers to the revocation")
  again:assertHealthy()
end)

test("reset and exhausted counters keep account ownership and distinct report IDs", function()
  local s = F.new("Owner")
  local W, c = F.W(s), F.community(s)
  local r = assert(W.Submit(c, F.target(s), { toxic = true }, "Original"))
  local prefix, suffix = r.id:match("^(.+)%.(%d+)$")
  equal(prefix, W.db.id, "original ID series")
  W.db.sequence = "invalid"
  local again = F.new("Owner", { database = W.Copy(W.db), native = s.native })
  local A = F.W(again)
  assert(A.db.sequence >= tonumber(suffix), "reserve the stored report ID")
  local second = assert(A.Submit(A.Get(c.id), F.target(again, "Other-Realm"), { other = true }, "New"))
  assert(second.id ~= r.id)
  A.db.sequence = 1000000000
  local new = A.NewID()
  assert(A.ID(new) and new ~= r.id and A.db.sequence == 1, "wire format still fits")
  equal(A.db.id, W.db.id, "stable account")
  equal(A.OwnReport(A.Get(c.id), F.target(again)).note, "Original", "ownership retained")
  local long = string.rep("a", 80)
  local B = F.W(F.new("Owner", { database = { id = long } }))
  assert(B.ID(B.NewID()) and B.db.id == long, "a long legacy account ID remains usable")
  again:assertHealthy()
end)

test("pending recovery respects other scopes and never guesses between organizations", function()
  local s = F.new("Member", { native = F.native("Owner") })
  local W, c = F.W(s), F.community(s)
  local r = assert(W.Submit(c, F.target(s), { toxic = true }, "Member only"))
  W.db.pending[r.id] = nil
  local other = W.ReportWire(r)
  other.id, other.target.scope = W.db.id .. ".999", "DifferentScope"
  W.db.pending[other.id] = { community = c.id, report = other }
  W.LoadScope()
  equal(W.db.pending[r.id].community, c.id, "explicitly queued local report restored")
  assert(W.db.pending[other.id] and W.db.sequence >= 999, "another scope retains its ID")
  local second = W.Copy(c)
  second.id = "club:99"
  W.communities[second.id] = second
  W.LoadScope()
  equal(W.db.pending[r.id].community, c.id, "original recipient survives a conflicting copy")
  W.db.pending[r.id] = nil
  W.LoadScope()
  assert(not W.db.pending[r.id], "a duplicated proposal stays local until a recipient is clear")
  assert(W.Get(c.id).reports[r.id] and W.Get(second.id).reports[r.id], "both originals remain available")
  s:assertHealthy()
end)

t.finish("Reputation model: " .. t.tests .. " scenarios")
