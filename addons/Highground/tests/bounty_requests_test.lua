local t = dofile("../../tools/harness.lua")("bounty requests")
local F = dofile("tests/reputation/fixture.lua")

local function Make(client)
  local native = F.native("Owner")
  native[43] = F.native("Owner")[42]
  local s = F.new("Member", { native = native, guild = "Guild", client = client })
  local B = s.ns.Bounty
  s.env.wipe(B.queue)
  s.env.wipe(B.Public.outbox)
  return s, B, B.Public
end

local function Check(s, id)
  local queue = s.ns.Bounty.Public.outbox
  t.equal(#queue, 2, "one request per other member")
  for _, item in ipairs(queue) do
    t.equal(item.context.organization, id, "selected community")
    t.equal(item.route.channel, "WHISPER", "roster-addressed request")
    t.equal(item.context.value.name, "1:Q", "wire protocol stays compatible")
  end
  s.env.wipe(queue)
end

local function Open(s, owner)
  local key = owner and "bounties-commands" or "tools"
  s.ns.Hub.Open(key)
  for _, row in ipairs(s.ns.Options.byKey[key].commandRows) do
    if row.definition.id == "bounty sync" then
      F.click(s, row.button)
      return s.ns.Options.commandForm
    end
  end
  error("missing refresh command on " .. key)
end

t.test("command, both references and board refresh address the chosen roster", function()
  local s, B = Make()
  for _, text in ipairs({ "bounty sync", "bounty sync guild" }) do
    s:command(text)
    t.equal(#B.queue, 1, "guild remains the default")
    s.env.wipe(B.queue)
  end
  s:command("bounty sync CLUB:43")
  Check(s, "club:43")
  local C = s.ns.CommandCatalog
  local choices = C.Choices(C.byId["bounty sync"].fields[1])
  t.equal(#choices, 3, "guild and two communities")
  for i = 2, 3 do
    local id = choices[i].key
    assert(choices[i].label:find(id, 1, true), "identify communities with identical names")
    local form = Open(s, i == 2)
    t.equal(form.fields[1].select:GetValue(), "guild", "guild default")
    assert(form.fields[1].select:SetValue(id, true))
    F.click(s, form.apply)
    Check(s, id)
  end
  B.Board.Open()
  B.Navigation.GetRouter():Navigate({ name = "guild", state = { organization = "club:43" } })
  F.click(s, B.Board.win.sync)
  Check(s, "club:43")
  t.equal(#B.queue, 0, "no guild fallback")
  s:assertHealthy()
end)

t.test("invalid input and stale form choices cannot fall back to another board", function()
  local s, B, P = Make()
  local C = s.ns.CommandCatalog
  for _, text in ipairs({ "club", "guild raid", "club:42 other", "club:-1", "x" }) do
    s:command("bounty sync " .. text)
    assert(s.messages[#s.messages]:find(C.Usage("bounty sync"), 1, true), "show usage")
  end
  local form = Open(s, true)
  assert(form.fields[1].select:SetValue("club:43", true))
  s.native[43] = nil
  F.click(s, form.apply)
  s:command("bounty sync club:43")
  assert(s.messages[#s.messages]:find(s.ns.Locale:Get("bounties.sync.unknown"), 1, true))
  t.equal(#B.queue + #P.outbox, 0, "no unrelated sends")
  t.equal(#C.Choices(C.byId["bounty sync"].fields[1]), 2, "departed community removed")
end)

t.test("offline, loading and paused rosters do not enter a fake refresh window", function()
  local s, B, P = Make()
  B.Board.Open()
  B.Navigation.GetRouter():Navigate({ name = "guild", state = { organization = "club:42" } })
  local function Try(reason)
    F.click(s, B.Board.win.sync)
    t.equal(B.Board.message, s.ns.Locale:Get("bounties.sync." .. reason), "board feedback")
    t.equal(B.Board.refreshAttempt, nil, "failed refresh has no pending deadline")
    s:command("bounty sync club:42")
    assert(s.messages[#s.messages]:find(B.Board.message, 1, true), "command explains the same failure")
    t.equal(#P.outbox, 0, "no unavailable whispers")
  end
  s.rosterLoading = true
  Try("loading")
  s.rosterLoading, s.chatLocked = false, true
  Try("paused")
  s.chatLocked = false
  s.native[42].members["Owner-Realm"].presence = 2 -- mobile
  s.native[42].members["Moderator-Realm"].presence = 3 -- offline
  Try("offline")
  s.native[42].members["Owner-Realm"].presence = 5 -- busy in game
  s.native[42].members["Moderator-Realm"].presence = 4 -- away
  F.click(s, B.Board.win.sync)
  Check(s, "club:42")
  assert(B.Board.refreshAttempt, "a queued refresh shows progress")
end)

t.test("loading subscriptions and rosters retry without waiting for the two-minute poll", function()
  local s, B, P = Make()
  s.native[43], s.clubsLoading = nil, true
  local ok, reason = B.RequestSync("club:42")
  assert(not ok and reason == "loading")
  B.Organizations.Sync()
  s.clubsLoading, s.rosterLoading = false, true
  s.now = s.now + 5
  B.Organizations.Sync()
  t.equal(#P.outbox, 0, "roster is still loading")
  s.rosterLoading = false
  s:event("CLUB_MEMBERS_UPDATED", 42)
  Check(s, "club:42")
  s:event("CLUBS_LOADED")
  s:event("CLUB_MEMBERS_UPDATED", 42)
  t.equal(#P.outbox, 0, "duplicate events do not repeat delivered requests")
end)

t.test("queue pressure delays automatic requests with bounded retries", function()
  local s, B, P = Make()
  s.native[43] = nil
  local attempts, request = 0, B.RequestSync
  B.RequestSync = function(...) attempts = attempts + 1; return request(...) end
  for i = 1, 128 do P.outbox[i] = {} end
  B.Organizations.Sync()
  s.now = s.now + 4
  B.Organizations.Sync()
  t.equal(attempts, 1, "no spin while full")
  s.env.wipe(P.outbox)
  s.now = s.now + 1
  B.Organizations.Sync()
  Check(s, "club:42")
  s.chatLocked = true
  s.now = s.now + 120
  for _ = 1, 20 do B.Organizations.Sync(); s.now = s.now + 5 end
  t.equal(attempts, 6, "three short retries then the usual schedule")
  s:assertHealthy()
end)

t.finish("Bounty requests: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
