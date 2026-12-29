local t = dofile("../../tools/harness.lua")("bounty imports")
local F = dofile("tests/bounties/public/fixture.lua")

-- Build the old wire format explicitly. The current exporter writes HGB3
-- for personal rewards, which cannot exercise the older confirmation path.
local function Legacy(s, audience)
  local B, C = s.ns.Bounty, s.ns.Codec
  local data = { version = 2, scope = audience == "community" and s.ns.Scope.Social() or B.Public.Scope(),
    audience = audience, bounty = { name = "Enemy-Realm", by = "Poster-Realm", gold = 100,
      note = "Old", killsRequired = 2, killMethods = "fall" } }
  return "HGB2-" .. audience:upper() .. ":" .. C.Encode64(C.Pack(data))
end

for _, audience in ipairs({ "private", "guild", "community" }) do
  t.test("confirm an older " .. audience .. " code as a personal bounty", function()
    local s = F.new("Hunter", { build = 16001 })
    local B = s.ns.Bounty
    local packet = assert(B.Exchange.Decode(Legacy(s, audience)))
    t.equal(B.Entry("Enemy"), nil, "review is read only")
    local saved = assert(B.Exchange.Import(packet))
    t.equal(B.Entry("Enemy"), saved, "saved")
    t.equal(saved.by, "Poster-Realm", "original poster")
    t.equal(saved.importAudience, audience, "original audience")
    t.equal(saved.state, "personal", "personal only")
    t.equal(saved.gold, 100, "reward")
    t.equal(saved.killsRequired, 2, "kills")
    t.equal(saved.killMethods, "fall", "finish")
    s:assertHealthy()
  end)
end

t.finish("Bounty imports: " .. t.tests .. " tests")
