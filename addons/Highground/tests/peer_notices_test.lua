-- Run from addons/Highground with luajit tests/peer_notices_test.lua.
local t = dofile("../../tools/harness.lua")("peer notices")
local make = dofile("tests/peers_roster_fixture.lua")

local function announce(s, name, version, context)
  local P = s.ns.Peers
  s:event("CHAT_MSG_ADDON", P.PREFIX, "1|" .. P.scope .. "|" .. version,
    context or "CHANNEL", name, "", 0, s.channelNumber, s.joined)
end

local function upgrades(P)
  local major, minor = P.VersionParts(P.Version())
  return major .. "." .. (minor + 1) .. ".0", (major + 1) .. ".0.0"
end

t.test("different realm-channel releases cannot confirm one another", function()
  local s = make("retail")
  s:tick(30)
  local P = s.ns.Peers
  local a, b = upgrades(P)
  announce(s, "One", a)
  announce(s, "Two", b)
  t.equal(P.latest, nil, "two different releases")
  assert(not P.notified, "no notice for a lone report")
  announce(s, "Three", a)
  t.equal(P.latest, a, "two reports of the same version")
  s:assertHealthy()
end)

t.test("a confirmed release is not a blank check for the next one", function()
  local s = make("cata")
  s:tick(30)
  local P = s.ns.Peers
  local a, b = upgrades(P)
  announce(s, "One", a)
  announce(s, "Two", a)
  local notices = #s.messages
  announce(s, "Three", b)
  s.now = s.now + 12
  announce(s, "THREE-Realm", b)
  t.equal(P.latest, a, "same character does not confirm itself")
  announce(s, "Four", b)
  t.equal(P.latest, b, "a second witness is required for every release")
  t.equal(#s.messages, notices, "still at most one notice")
  s:assertHealthy()
end)

t.test("expiry, version changes and disconnections each retire a witness", function()
  for _, reset in ipairs({ "time", "change", "disconnect", "optout", "disabled" }) do
    local s = make("retail")
    s:tick(30)
    local P = s.ns.Peers
    local a, b = upgrades(P)
    announce(s, "One", a)
    if reset == "time" then s.now = s.now + P.TTL
    elseif reset == "change" then s.now = s.now + 11; announce(s, "One", b)
    elseif reset == "disconnect" then s.joined = nil; s:tick(15); s:tick(400)
    else
      local setting = reset == "disabled" and "peerDiscovery" or "peerRealmDiscovery"
      P.SetPreference(setting, false); P.SetPreference(setting, true); s:tick(400)
    end
    assert(s.joined)
    announce(s, "Two", a)
    t.equal(P.latest, nil, reset .. " cannot confirm")
    announce(s, "Three", a)
    t.equal(P.latest, a, reset .. " still allows a fresh pair")
    s:assertHealthy()
  end
end)

t.test("a complete roster retires old witnesses but preserves new arrivals", function()
  for _, complete in ipairs({ false, true }) do
    local s = make("retail")
    s:tick(30)
    local P = s.ns.Peers
    local a, b = upgrades(P)
    announce(s, "Old", a)
    s:reply({ "Me-Realm" })
    s:tick(30)
    P.Roster.Request(true)
    announce(s, "Arriving", b)
    s:reply({ "Me-Realm" }, complete and 1 or 2)
    announce(s, "Two", a)
    if complete then t.equal(P.latest, nil, "older witness is gone")
    else t.equal(P.latest, a, "partial list cannot invalidate the witness") end
    announce(s, "Three", b)
    t.equal(P.latest, b, "matching arrival at the request boundary")
    s:assertHealthy()
  end
end)

t.test("realm opt-out drops channel-only data and restores guild evidence with its own age", function()
  local s = make("retail", { peerVersionNotices = false }, function(sim) sim.guild = "Watch" end)
  s:tick(30)
  local P = s.ns.Peers
  local a, b = upgrades(P)
  announce(s, "Guildmate", a, "GUILD")
  t.equal(P.latest, a, "guild release counts at once")
  s.now = s.now + 50
  announce(s, "Guildmate", b)
  announce(s, "Other", b)
  t.equal(P.latest, b, "newer realm report")
  t.equal(P.Summary().total, 3, "deduplicated total")
  s:command("users")
  local w = s.ns.Hub.users
  w.toggles.peerRealmDiscovery:Click()
  t.equal(P.latest, a, "only the independent version remains")
  local data = P.Summary()
  t.equal(data.total, 2, "channel-only user cleared")
  t.equal(data.versions[a], 1, "guild version restored")
  t.equal(data.versions[b], nil, "channel version removed")
  assert(not P.notified, "notices were muted")
  s.now = s.now + P.TTL - 50
  t.equal(P.Summary().total, 1, "channel presence did not renew a guild observation")
  w.toggles.peerDiscovery:Click()
  assert(not P.latest and not P.Summary().active.GUILD)
  t.equal(P.count, 0, "inactive discovery retains no peers")
  s:assertHealthy()
end)

t.test("Forever realmsets do not share confirmations or pending witnesses", function()
  local s = make("forever")
  s:tick(30)
  local P = s.ns.Peers
  local a, b = upgrades(P)
  announce(s, "One", a)
  announce(s, "Two", a)
  announce(s, "Three", b)
  assert(P.notified)
  local messages = #s.messages
  s.hardcore = true
  s:event("PLAYER_ENTERING_WORLD"); s:tick(30)
  assert(P.CHANNEL:find("Hardcore", 1, true))
  t.equal(P.latest, nil, "no cross-scope release")
  announce(s, "Four", b)
  t.equal(P.latest, nil, "old ruleset does not supply a witness")
  announce(s, "Five", b)
  t.equal(P.latest, b, "two current witnesses")
  t.equal(#s.messages, messages, "session notice limit survives scope changes")
  s:assertHealthy()
end)

t.test("bad saved timestamps cannot mute valid group updates indefinitely", function()
  local s = make("retail", { peerVersionNotice = 1e15 }, function(sim) sim.guild = "Watch" end)
  s:tick(30)
  local P = s.ns.Peers
  announce(s, "Friend", upgrades(P), "GUILD")
  assert(P.notified)
  t.equal(s.ns.Core.db.peerVersionNotice, s.env.time(), "future date repaired on notice")
  s:assertHealthy()
end)

t.test("removing any reporter leaves the other matching reports intact", function()
  local s = make("retail", { peerVersionNotices = false })
  s:tick(30)
  local P = s.ns.Peers
  local a, b = upgrades(P)
  for _, name in ipairs({ "First", "Second", "Third", "Fourth" }) do announce(s, name, a) end
  -- Change a middle entry, the newest one, then the oldest. Only Third
  -- continues reporting the first release. A new match should still count.
  s.now = s.now + 12
  announce(s, "Second", "?"); announce(s, "Fourth", b); announce(s, "First", "?")
  P.SetPreference("peerVersionNotices", true)
  announce(s, "Match", a)
  assert(P.notified, "still found the remaining witness")
  t.equal(P.latest, a, "lone second release cannot replace confirmed one")
  s.now = s.now + P.TTL
  P.Prune()
  t.equal(P.count, 0, "peer records retired")
  announce(s, "Last", b)
  t.equal(P.latest, a, "expired reports are not reused")
  s:assertHealthy()
end)

t.finish("Peer notices: " .. t.tests .. " tests, " .. t.checks .. " checks")
