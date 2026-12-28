local flow = dofile("../../tests/bounty_flow.lua")
local test, newClient, equal = ...
-- Exercise the existing full-feature setup; fresh installs are covered by onboarding.
local function new(client, saved, configure) return newClient(client, saved or {}, configure) end
-- Personal and guild bounties: marking, approval, sync, the board form.
local B = dofile("tests/simulation/bounty.lua")(new)
local bountySounds, guildSent, plate, guildMessage = B.bountySounds, B.guildSent, B.plate, B.guildMessage
local lastMessage, shown, inGuild, boardRow, button = B.lastMessage, B.shown, B.inGuild, B.boardRow, B.button

for _, client in ipairs({ "cata", "retail" }) do
test(client .. " personal bounty on an open-world enemy: marked, announced once, kept private", function()
  local sim = inGuild(client)
  equal(#guildSent(sim, "^1:Q$"), 1, "asks the guild for its bounties on joining")
  sim:command("bounty add 500 Ganker; camps the flight master")
  sim:advance(1)
  equal(#guildSent(sim, "^1:A"), 0, "personal bounties stay private")

  plate(sim, 1, "Ganker")
  sim:advance(1)
  equal(bountySounds(sim), 1, "bounty sound")
  local poster = assert(sim.ns.Bounty.Poster.win)
  assert(poster:IsShown() and poster.name:GetText() == "Ganker", "wanted poster announcement")
  equal(poster.reward:GetText(), "500g", "poster reward")
  equal(poster.portrait.texture, "portrait:Ganker-Realm", "actual enemy portrait")
  local mark = sim.ns.Bounty.plateMarks[1]
  assert(shown(mark), "gold coin beside the nameplate")
  equal(mark.gold.text, "500g", "reward under the coin")
  equal(#guildSent(sim, "^1:S"), 0, "personal sightings not shared")

  local row = sim.env.HighgroundNearbyRow1
  assert(shown(row.wbBounty), "nearby row framed in gold")
  equal(row.attrs.macrotext2, "/targetexact Ganker-Realm\n/focus\n/targetlasttarget",
    "right-click focuses and returns to your target")
  equal(#sim.chat, 0, "group not told by default")

  sim:advance(30)
  equal(bountySounds(sim), 1, "no repeat while in sight")
  sim.units.nameplate1 = nil
  sim:advance(1)
  assert(not shown(mark), "coin leaves with the plate")
  sim:advance(130)
  plate(sim, 1, "Ganker")
  sim:advance(1)
  equal(bountySounds(sim), 2, "alerts again after two minutes unseen")

  sim:command("bounty remove Ganker")
  sim:advance(1)
  assert(not shown(sim.ns.Bounty.plateMarks[1]), "removed bounty unmarked")
end)
end

test("member submissions wait for an officer; only officers approve or remove others' bounties", function()
  local sim = inGuild("retail")
  local Bounty = sim.ns.Bounty
  sim:command("bounty add 300 Sneak-Other")
  sim:command("bounty submit Sneak-Other")
  sim:advance(1)
  assert(guildSent(sim, "^1:A,Sneak%-Other,300,Me%-Realm,%d+,P,,$")[1], "submitted as pending")
  equal(Bounty.Find("Sneak-Other").state, "pending", "your own submission still alerts you")

  guildMessage(sim, "1:A,Sneak-Other,300,Me-Realm,999,A,Rando-Realm,", "Rando-Realm")
  equal(Bounty.Find("Sneak-Other").state, "pending", "approval from a member ignored")
  guildMessage(sim, "1:A,Sneak-Other,300,Me-Realm,1000,A,Officer-Realm,", "Officer-Realm")
  equal(Bounty.Find("Sneak-Other").state, "approved", "officer approval accepted")
  assert(lastMessage(sim):find("Officer approved 300g on Sneak%-Other"), "approval reported")

  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm,1000,P,,", "Member-Realm")
  equal(Bounty.Entry("Thief-Other"), nil, "members don't see others' pending submissions")
  equal(Bounty.Find("Thief-Other"), nil, "nor get alerts for them")

  guildMessage(sim, "1:A,Sneak-Other,300,Me-Realm,1001,R,,", "Rando-Realm")
  assert(Bounty.Find("Sneak-Other"), "removal from a member ignored")
  guildMessage(sim, "1:A,Big-Other,900,Boss-Realm,1000,A,Boss-Realm,", "Boss-Realm")
  sim:command("bounty remove Big-Other")
  assert(lastMessage(sim):find("only Boss%-Realm or an officer can remove it"), "members can't remove others' bounties")
  guildMessage(sim, "1:A,Sneak-Other,300,Me-Realm,1002,R,,", "Officer-Realm")
  equal(Bounty.Find("Sneak-Other"), nil, "officer removal accepted")
  guildMessage(sim, "1:A,Sneak-Other,300,Me-Realm,1001,A,Officer-Realm,", "Officer-Realm")
  equal(Bounty.Find("Sneak-Other"), nil, "tombstone keeps an older copy out")

  sim.env.HighgroundDB.bountyDays = 1
  sim.now = sim.now + 2 * 86400
  Bounty.Expire()
  assert(Bounty.Guild()[Bounty.Key("Sneak-Other")], "tombstone outlives local retention while its original could still be replayed")
  sim.now = sim.now + 15 * 86400
  Bounty.Expire()
  equal(next(Bounty.Guild()), nil, "old guild entries expire")
end)

test("officers review submissions on the bounty board and answer sync requests", function()
  local sim = inGuild("retail", 1)
  local Bounty = sim.ns.Bounty
  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm,1000,P,,stole my kill", "Member-Realm")
  assert(lastMessage(sim):find("Member submitted 50g on Thief%-Other"), "officers told of submissions")
  equal(Bounty.Find("Thief-Other"), nil, "no alerts before approval")

  sim:command("bounty")
  local board = sim.env.HighgroundBountyFrame
  assert(shown(board), "/hg bounty opens the board")
  Bounty.Board.SetTab("guild")
  local row = boardRow(sim, "Thief-Other")
  equal(row.entry.state, "pending", "pending status")
  equal(row.primary:GetText(), "Approve", "officer approval is a direct action")
  row.primary.scripts.OnClick(row.primary)
  sim:advance(1)
  assert(guildSent(sim, "^1:A,Thief%-Other,50,Member%-Realm,%d+,A,Me%-Realm,stole my kill$")[1], "approval sent")
  equal(Bounty.Find("Thief-Other").state, "approved", "approved: alerts now")
  equal(boardRow(sim, "Thief-Other").entry.state, "approved", "board refreshed")

  sim:command("bounty add 200 Rogue-Other")
  sim:command("bounty submit Rogue-Other")
  equal(Bounty.Find("Rogue-Other").state, "approved", "an officer's own submission is approved at once")

  sim:advance(2)
  local before = #guildSent(sim, "^1:A")
  guildMessage(sim, "1:Q", "New-Realm")
  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm,1000,P,,stole my kill", "Member-Realm")
  sim:advance(8)
  local replies = guildSent(sim, "^1:A")
  equal(#replies - before, 2, "an older pending copy cannot suppress the approved entry")
  before = #replies
  guildMessage(sim, "1:Q", "New-Realm")
  guildMessage(sim, Bounty.Encode(Bounty.Guild()[Bounty.Key("Thief-Other")]), "Officer-Realm")
  sim:advance(8)
  replies = guildSent(sim, "^1:A")
  equal(#replies - before, 1, "one reply: entries already heard are not resent")
  assert(replies[#replies]:find("^1:A,Rogue%-Other,200,"), "unheard bounty sent")
end)

test("bounty commands run on a translated client", function()
  local sim = inGuild("retail", 1)
  local Bounty = sim.ns.Bounty
  assert(sim.ns.Localization.SetPreference("deDE"))
  local function state(name) local b = Bounty.Guild()[Bounty.Key(name)]; return b and b.state end
  sim:command("bounty add 200 Rogue-Other")
  sim:command("bounty submit Rogue-Other")
  equal(state("Rogue-Other"), "approved", "submit")
  local at = math.floor(sim.now)
  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm," .. at .. ",P,,", "Member-Realm")
  guildMessage(sim, "1:A,Sneak-Other,40,Member-Realm," .. at .. ",P,,", "Member-Realm")
  sim:command("bounty approve Thief-Other")
  equal(state("Thief-Other"), "approved", "approve")
  sim:command("bounty reject Sneak-Other")
  equal(state("Sneak-Other"), "removed", "reject")
  sim:command("bounty claim Thief-Other")
  assert(Bounty.Ledger.Find("Thief-Other"), "claim")
  sim:command("bounty remove Rogue-Other")
  equal(state("Rogue-Other"), "removed", "remove")
  sim:assertHealthy()
end)

test("guild entries and kill reports check posters, versions and clocks", function()
  local sim = inGuild("retail", 1)
  local Bounty, L = sim.ns.Bounty, sim.ns.Bounty.Ledger
  local function entry(name) return Bounty.Guild()[Bounty.Key(name)] end
  local now = math.floor(sim.now)
  sim:command("bounty add 100 Me")
  equal(Bounty.Personal()["me-realm"], nil, "no bounty on yourself")
  equal(Bounty.Submit("Me-Realm", { name = "Me-Realm", gold = 1, by = "Other-Realm", at = now }), nil, "nor submitted for you")

  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm," .. now .. ",A,Officer-Realm,", "Officer-Realm")
  guildMessage(sim, "1:A,Thief-Other,10,Rando-Realm," .. (now + 5) .. ",P,,", "Rando-Realm")
  equal(entry("Thief-Other").by, "Member-Realm", "a submission cannot replace another poster's approved bounty")
  equal(entry("Thief-Other").state, "approved", "which stays approved")
  guildMessage(sim, "1:A,Nobody-Other,10,," .. now .. ",A,Officer-Realm,", "Officer-Realm")
  equal(entry("Nobody-Other"), nil, "an entry without a poster is refused")
  guildMessage(sim, "1:A,Sneak-Other,10,Rando-Realm," .. (now + 7200) .. ",R,,", "Rando-Realm")
  equal(entry("Sneak-Other"), nil, "a removal dated hours ahead cannot hold the name")
  guildMessage(sim, "1:A,Sneak-Other,10,Rando-Realm," .. (now + 600) .. ",R,,", "Rando-Realm")
  equal(entry("Sneak-Other").state, "removed", "some clock skew is allowed")

  -- This computer's clock is 30 minutes slow; reports carry server time.
  sim.env.GetServerTime = function() return math.floor(sim.now) + 1800 end
  guildMessage(sim, "4:K,Thief-Other," .. Bounty.Public.Now() .. "," .. entry("Thief-Other").at, "Rando-Realm")
  local report = assert(L.All()[1], "a report stamped with server time is recorded")
  equal(report.claimant, "Rando-Realm", "for its hunter")

  guildMessage(sim, "1:A,Vandal-Other,40,Member-Realm," .. now .. ",A,Officer-Realm,", "Officer-Realm")
  local ok, why = Bounty.Claim("Vandal-Other", true, Bounty.Public.Now() - 600, nil, true)
  equal(ok, nil, "a kill ten minutes before the bounty was posted does not count")
  equal(why, "No eligible live reward to report.", "and says so")
  assert(Bounty.Claim("Vandal-Other", true, Bounty.Public.Now() - 60, nil, true), "a minute of clock skew is allowed")

  assert(L.Change(report, "approved")); assert(L.Change(report, "paid"))
  sim:advance(2)
  local before = #guildSent(sim, "^1:L,Thief%-Other,%d+,Rando%-Realm,paid,")
  guildMessage(sim, "1:Q", "Rando-Realm")
  sim:advance(8)
  equal(#guildSent(sim, "^1:L,Thief%-Other,%d+,Rando%-Realm,paid,") - before, 1,
    "a sync replays a manual report's payment to a hunter who missed it")

  guildMessage(sim, "1:A,Scout-Other,40,Member-Realm," .. now .. ",A,Officer-Realm,", "Officer-Realm")
  local declined = assert(L.Record(entry("Scout-Other"), "Rando-Realm"))
  assert(L.Change(declined, "rejected"))
  Bounty.Public.MAX_CLAIMS = #L.All()
  guildMessage(sim, "1:A,Raider-Other,40,Member-Realm," .. now .. ",A,Officer-Realm,", "Officer-Realm")
  assert(Bounty.Claim("Raider-Other", true, nil, nil, true), "a full ledger makes room")
  local function claims(name) local n = 0; for _, c in ipairs(L.All()) do if c.name == name then n = n + 1 end end; return n end
  equal(claims("Thief-Other"), 1, "a live reward still needs its paid kill")
  equal(L.Progress(entry("Thief-Other")), 1, "discarding history cannot reopen the reward")
  equal(claims("Scout-Other"), 0, "the oldest eligible settled claim leaves instead")
  equal(claims("Raider-Other"), 1, "for the new report")
  sim.now = sim.now + 120 * 86400
  Bounty.Public.Prune()
  equal(#L.All(), 0, "claims leave the ledger long after their bounty ended")
  sim:assertHealthy()
end)

test("officers are the ranks with the guild's officer permission", function()
  -- Rank orders count from 1 (guild master); rank 3 (order 4) is an officer rank, rank 1 is not.
  local officerOrders, loaded, clientOfficer = { [1] = true, [4] = true }, true, false
  local sim = inGuild("retail", 3, function(s)
    s.env.C_GuildInfo = {
      GuildControlGetRankFlags = function(order)
        if not loaded then return {} end
        return { true, [22] = officerOrders[order] or false }
      end,
      IsGuildOfficer = function() return clientOfficer end,
    }
  end)
  local Bounty = sim.ns.Bounty
  sim:command("bounty add 200 Rogue-Other")
  sim:command("bounty submit Rogue-Other")
  equal(Bounty.Find("Rogue-Other").state, "approved", "your officer rank approves your submission at once")

  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm,1000,A,Officer-Realm,", "Officer-Realm")
  equal(Bounty.Find("Thief-Other"), nil, "approval from a rank without the permission ignored")
  sim.roster[#sim.roster + 1] = { "Captain-Realm", 3 }
  sim:event("GUILD_ROSTER_UPDATE")
  guildMessage(sim, "1:A,Thief-Other,50,Member-Realm,1001,A,Captain-Realm,", "Captain-Realm")
  equal(Bounty.Find("Thief-Other").state, "approved", "approval from a rank with the permission accepted")

  loaded = false
  guildMessage(sim, "1:A,Vandal-Other,40,Member-Realm,1000,A,Officer-Realm,", "Officer-Realm")
  equal(Bounty.Find("Vandal-Other").state, "approved", "without rank data, the officer rank setting decides")
  equal(Bounty.IsOfficer(), false, "without rank data, your own status comes from the client")
  clientOfficer = true
  equal(Bounty.IsOfficer(), true, "client officer status used")
end)

test("board rows hide your realm and mark other realms", function()
  local sim = new("retail")
  local Bounty = sim.ns.Bounty
  sim:command("bounty add 100 Iron Fist")
  sim:command("bounty add 50 Sneak-Other")
  sim:command("bounty")
  local own, other = boardRow(sim, "Iron Fist"), boardRow(sim, "Sneak-Other")
  equal(own.name:GetText(), "Iron Fist", "your realm hidden")
  equal(other.name:GetText(), "Sneak-Other", "other realm identified on the wanted card")
  other.details.scripts.OnClick(other.details)
  equal(Bounty.Details.win.cards[1].name:GetText(), "Sneak-Other", "wanted card names the realm")
end)

test("board form adds and submits, including WoW Forever two-part names", function()
  local sim = inGuild("retail", nil, function(s)
    s.env.GetBuildInfo = function() return "1.60.1", "70532", "Oct 22 2026", 16001 end
  end)
  equal(sim.ns.GAME, "forever", "Forever client")
  local Bounty = sim.ns.Bounty
  Bounty.Board.Open()
  local form = Bounty.Form.Open(nil, "guild")
  form.name:SetText("Iron Fist"); form.gold:SetText("300"); form.note:SetText("tank")
  flow.save(form)
  local b = Bounty.Entry("Iron Fist")
  assert(b and b.name == "Iron Fist-Realm" and b.note == "tank" and b.state == "pending", "name keeps its space")
  equal(boardRow(sim, "Iron Fist").entry.state, "pending", "listed as pending")
  assert(boardRow(sim, "Iron Fist").details:IsShown(), "submitter opens the bounty to manage it")

  sim.units.target = { name = "Dark Moon", realm = "Other", enemy = true }
  form = Bounty.Form.Open(nil, "personal")
  form.target.scripts.OnClick(form.target)
  equal(form.name.text, "Dark Moon", "Use target hides Forever realm suffix")
  equal(Bounty.Form.Name(form), "Dark Moon-Other", "full target identity retained")
  form.gold:SetText("50"); flow.save(form)
  equal(Bounty.Entry("Dark Moon-Other").state, "personal", "private save stays private")
  boardRow(sim, "Dark Moon-Other").details:Click("LeftButton")
  flow.click(flow.action(Bounty.Details.win, "Change audience"))
  form.modes.guild:Click("LeftButton")
  equal(form.formMode, "guild", "guild destination opens a reviewable draft")
  equal(form.name:GetText(), "Dark Moon", "guild draft hides Forever realm suffix")
  equal(Bounty.Form.Name(form), "Dark Moon-Other", "guild draft keeps exact target internally")
  equal(form.gold:GetText(), "50", "guild draft carries reward")
  equal(Bounty.Entry("Dark Moon-Other").state, "personal", "reviewing does not submit")

  plate(sim, 1, "Iron Fist")
  sim:advance(1)
  equal(bountySounds(sim), 1, "full name matches")
  sim.units.nameplate1 = nil
  sim:advance(130)
  plate(sim, 2, "Iron Will")
  sim:advance(1)
  equal(bountySounds(sim), 1, "another player with the same first name does not match")
  equal(Bounty.Find("Iron Will"), nil, "nor has a bounty")
end)
