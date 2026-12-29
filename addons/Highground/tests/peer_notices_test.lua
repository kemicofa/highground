-- Run from addons/Highground with luajit tests/peer_notices_test.lua.
local t = dofile("../../tools/harness.lua")("peer notices")
local make = dofile("tests/peers_roster_fixture.lua")

local function announce(s, name, version, context)
  local P = s.ns.Peers
  s:event("CHAT_MSG_ADDON", P.PREFIX, "1|" .. P.scope .. "|" .. version,
    context or "CHANNEL", name, "", 0, s.channelNumber, s.joined)
end

t.test("different realm-channel releases cannot confirm one another", function()
  local s = make("retail")
  s:tick(30)
  local P = s.ns.Peers
  local major, minor = P.VersionParts(P.Version())
  local a, b = major .. "." .. (minor + 1) .. ".0", (major + 1) .. ".0.0"
  announce(s, "One", a)
  announce(s, "Two", b)
  t.equal(P.latest, nil, "two different releases")
  assert(not P.notified, "no notice for a lone report")
  announce(s, "Three", a)
  t.equal(P.latest, a, "two reports of the same version")
  s:assertHealthy()
end)

t.finish("Peer notices: " .. t.tests .. " tests, " .. t.checks .. " checks")
