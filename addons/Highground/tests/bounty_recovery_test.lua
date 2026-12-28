local t = dofile("../../tools/harness.lua")("bounty saved data")
local F = dofile("tests/bounties/public/fixture.lua")

t.test("a bad row on another board cannot interrupt login or erase a valid offer", function()
  local poster = F.new("Alice", { gold = 1000 })
  local original = F.post(poster, "Enemy", 500)
  local p = F.P(poster)
  local db = p.Copy(p.db)
  db.scopes["other"] = { offers = "damaged" }
  db.scopes[p.Scope()].claims.broken = 42
  local restored = F.new("Alice", { network = db, gold = 1000 })
  local board = F.P(restored)
  restored:advance(3)
  t.equal(board.Own("Enemy").id, original.id, "the healthy row remains usable")
  t.equal(board.Available(), 500 * 10000, "the healthy reservation is still counted")
  restored:command("bounty claims")
  restored:assertHealthy()
end)

t.finish("Bounty saved data: " .. t.tests .. " scenarios")
