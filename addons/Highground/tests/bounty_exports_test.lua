-- Run from addons/Highground with luajit tests/bounty_exports_test.lua.
local t = dofile("../../tools/harness.lua")("bounty exports")
local F = dofile("tests/bounties/public/fixture.lua")

local function share(s, scope, name, organization)
  local b = s.ns.Bounty
  local row = assert(b.BoardModel.Find(scope, name, organization))
  local details = b.Details.Open(row)
  for _, button in ipairs(details.actions) do
    if button.action and button.action.label == s.ns.Locale:Get("highground.coachbounties.share_bounty.94e67c") then
      assert(button:IsVisible() and button:IsEnabled())
      button:Click()
      return b.Exchange.shareWin
    end
  end
  error("missing share action")
end

t.test("the shared board never substitutes your private reward for the same target", function()
  local function player(name) return F.new(name, { build = 16001 }) end
  local a, b, hunter = player("Alice"), player("Bob"), player("Hunter")
  assert(F.P(a).Post("Enemy", 100, "2h", "Shared note"))
  F.deliver(a, b)
  assert(b.ns.Bounty.Add("Enemy", 700, "Private note"))
  local w = share(b, "public", "Enemy")
  local packet = assert(hunter.ns.Bounty.Exchange.Decode(w.bountyURL))
  t.equal(packet.audience, "global", "audience from the selected board")
  t.equal(packet.bounty.note, "Shared note")
  t.equal(packet.bounty.gold, 100)
  assert(not w.post:find("Private note", 1, true))
  a:assertHealthy(); b:assertHealthy(); hunter:assertHealthy()
end)

t.finish("Bounty exports: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
