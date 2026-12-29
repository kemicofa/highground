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

local function Click(button)
  assert(button:IsVisible() and button:IsEnabled(), "button is usable")
  button.scripts.OnClick(button, "LeftButton")
end

local function Packet(s)
  local B, C = s.ns.Bounty, s.ns.Codec
  local code = assert(B.Exchange.Encode(assert(B.Add("Enemy", 80)), "private"))
  local packet = assert(B.Exchange.Decode(code))
  local function rebuild()
    return "HGB3-PRIVATE:" .. C.Encode64(C.Pack(packet))
  end
  return packet, rebuild
end

local chat = "2:guild:Enemy-Realm:100:Poster-Realm:Old:2:fall"
for _, via in ipairs({ "paste", "chat" }) do
  t.test(via .. " keeps the poster from the first event and checks only the payer's gold", function()
    local s = F.new("Hunter", { gold = 0, guild = "Hunters", saved = { bountyRequireGold = true } })
    local B, added, published = s.ns.Bounty, nil, 0
    B.Listen("added", function(b) added = b.by end)
    B.Listen("potOriginal", function() published = published + 1 end)
    t.equal(B.Add("Enemy", 100), nil, "local reward still needs money")
    if via == "chat" then
      B.Share.ShowImport(chat)
      Click(B.Share.win.import)
    else
      local w = B.Exchange.OpenImport(Legacy(s, "community"))
      Click(w.actions.review)
      Click(w.actions.review)
    end
    local saved = assert(B.Entry("Enemy"), "hunter may import a reward")
    t.equal(added, "Poster-Realm", "import is never attributed to recipient")
    t.equal(published, 0, "no local update sent")
    t.equal(saved.by, "Poster-Realm", "original poster retained")
    t.equal(B.Submit("Enemy"), nil, "publishing as your own still checks funds")
    s:assertHealthy()
  end)

  t.test(via .. " refreshes a changed reward before replacement", function()
    local s = F.new("Hunter")
    local B = s.ns.Bounty
    local old = assert(B.Add("Enemy", 10, "Old"))
    local w, button
    if via == "chat" then
      B.Share.ShowImport(chat)
      w, button = B.Share.win, B.Share.win.import
      assert(w.details.text:find("2 kills", 1, true) and w.details.text:find("Fall damage", 1, true), "full terms")
    else
      w = B.Exchange.OpenImport(Legacy(s, "community"))
      button = w.actions.review
      Click(button)
    end
    old.gold, old.note = 75, "Local update"
    Click(button)
    t.equal(B.Entry("Enemy"), old, "an in-place change needs another confirmation")
    assert(w:IsShown() and (via == "chat" and w.notice.text or w:GetText()):find("Local update", 1, true))
    old.seenAt = 123
    Click(button)
    t.equal(B.Entry("Enemy").gold, 100, "sighting doesn't invalidate a fresh review")
    t.equal(B.Entry("Enemy").seenAt, 123, "sighting retained")
    s:assertHealthy()
  end)

  t.test(via .. " cannot transfer a live reward to the incoming poster", function()
    local s = F.new("Hunter")
    local B = s.ns.Bounty
    local old = assert(B.Add("Enemy", 10, "Old", { killsRequired = 2, killMethods = "fall" }))
    assert(B.Exchange.Link(old, "private"))
    local id = assert(old.potID)
    if via == "chat" then
      B.Share.ShowImport(chat)
      Click(B.Share.win.import)
    else
      local packet = assert(B.Exchange.Decode(Legacy(s, "community")))
      t.equal(B.Exchange.Import(packet, old), nil, "protected commitment")
    end
    t.equal(B.Entry("Enemy"), old, "original preserved")
    t.equal(B.Pot.Source(id).by, "Hunter-Realm", "poster unchanged")
    s:assertHealthy()
  end)
end

t.test("confirmation rechecks changed terms, audience and scope before any replacement", function()
  local s = F.new("Hunter")
  local B = s.ns.Bounty
  local packet = assert(B.Exchange.Decode(Legacy(s, "community")))
  local own = assert(B.Add("Enemy", 10))
  t.equal(B.Exchange.Import(packet), nil, "requires exact entry to replace")
  for _, key in ipairs({ "name", "by", "gold", "note" }) do
    local invalid = B.Public.Copy(packet)
    invalid.bounty[key] = nil
    t.equal(B.Exchange.Import(invalid, own), nil, key .. " required")
  end
  packet.audience = "unknown"
  t.equal(B.Exchange.Import(packet, own), nil, "invalid audience")
  packet.audience, packet.scope = "community", "a different world"
  t.equal(B.Exchange.Import(packet, own), nil, "scope changed")
  t.equal(B.Entry("Enemy"), own, "no writes")
end)

t.test("offline offers cannot disappear into unavailable storage", function()
  local a = F.new("Poster")
  local B = a.ns.Bounty
  local personal = assert(B.Exchange.Link(assert(B.Add("Rival", 25)), "private"))
  local public = F.post(a)
  local first = assert(B.Exchange.Link(public, "global"))
  assert(B.Pot.Add(public, 5, true))
  local later = assert(B.Exchange.Link(public, "global"))
  local s = F.new("Hunter", { saved = {}, network = { version = 4 } })
  B = s.ns.Bounty
  for _, link in ipairs({ first, later, personal }) do
    local saved, err = B.Exchange.Import(assert(B.Exchange.Decode(link)))
    t.equal(saved, nil, "cannot report a phantom save")
    t.equal(err, B.Public.loadError, "explain storage problem")
    t.equal(B.Public.Receiving(), false, "receiving stays off")
  end
  t.equal(B.Entry("Rival"), nil, "no partial personal write")
  s:assertHealthy()
end)

t.test("malformed pooled links do not drop parts, accept nameless authors or crash", function()
  local a = F.new("Poster")
  local B = a.ns.Bounty
  local packet, rebuild = Packet(a)
  local copy = B.Public.Copy(packet)
  for _, key in ipairs({ "extra", 0, 3, 41 }) do
    packet.contributions[key] = copy.bounty
    t.equal(B.Exchange.Decode(rebuild()), nil, "invalid index " .. key)
    packet.contributions[key] = nil
  end
  for _, field in ipairs({ "name", "by", "killsRequired", "killMethods" }) do
    local value
    if field == "killsRequired" then value = "2" elseif field == "killMethods" then value = false end
    packet.bounty[field], packet.contributions[1][field] = value, value
    t.equal(B.Exchange.Decode(rebuild()), nil, "invalid " .. field)
    packet.bounty[field], packet.contributions[1][field] = copy.bounty[field], copy.bounty[field]
  end
  assert(B.Exchange.Decode(rebuild()))
  a:assertHealthy()
end)

t.test("a snapshot update cannot move a personal pot, restart it or extend it", function()
  local a, h = F.new("Poster"), F.new("Hunter")
  local B = h.ns.Bounty
  local packet = Packet(a)
  assert(B.Exchange.Import(packet))
  local initial = B.Entry("Enemy")
  for key, value in pairs({ name = "Other-Realm", potAt = packet.bounty.potAt - 1,
    expiresAt = packet.bounty.expiresAt - 1 }) do
    local wrong = B.Public.Copy(packet)
    wrong.bounty[key], wrong.contributions[1][key] = value, value
    t.equal(B.Exchange.Import(wrong), nil, "immutable " .. key)
    t.equal(B.Entry("Enemy"), initial, "original kept")
    t.equal(B.Entry("Other"), nil, "cannot move to another target")
  end
  h:assertHealthy()
end)

t.test("shared offers and decisions require player names and numeric kill counts", function()
  local s = F.new("Poster")
  local B, P = s.ns.Bounty, F.P(s)
  local offer = F.post(s)
  local contract = B.Pot.Contract(offer)
  for _, key in ipairs({ "name", "by", "killsRequired" }) do
    local a, c = P.Copy(offer), P.Copy(contract)
    local bad = key == "killsRequired" and "2" or nil
    a[key], c[key] = bad, bad
    assert(not P.Valid(a) and not B.Pot.ValidContract(c), "invalid " .. key)
  end
  local spot = { at = P.Now(), zone = "Desolace", area = "", mapID = 0, world = true, guid = "" }
  t.equal(B.Sightings.Validate(spot), nil, "reporter required")
  local decision = { id = "test-decision", contract = offer.id, owner = B.Me(), name = offer.name,
    killedAt = P.Now(), claimedAt = P.Now(), at = P.Now(), state = "approved", evidence = "manual" }
  t.equal(B.Pot.ReceiveDecision(decision, B.Me()), false, "claimant required")
  s:assertHealthy()
end)

t.test("a pooled update keeps the imported offer's terms and progress", function()
  local s, h = F.new("Poster"), F.new("Hunter")
  local B, H = s.ns.Bounty, h.ns.Bounty
  local original = assert(B.Public.Post("Enemy", 100, "2h", "Same terms", false, { killsRequired = 2 }))
  original.killsAwarded, original.killsPaid = 1, 1
  local first = assert(H.Exchange.Decode(assert(B.Exchange.Link(original, "global"))))
  assert(H.Exchange.Import(first))
  local stored = H.Public.Data().offers[original.id]
  assert(B.Pot.Add(original, 50, true))
  local updated = assert(H.Exchange.Decode(assert(B.Exchange.Link(original, "global"))))
  for key, value in pairs({ note = "Different", createdAt = original.createdAt - 1, expiresAt = original.expiresAt - 1,
    guid = "Player-1-Different", killsPaid = 0, killsStarted = 1 }) do
    local wrong = H.Public.Copy(updated)
    wrong.bounty[key], wrong.contributions[1][key] = value, value
    t.equal(H.Exchange.Import(wrong), nil, "changed " .. key)
    t.equal(H.Public.Data().offers[original.id], stored, "no partial update")
  end
  assert(H.Exchange.Import(updated))
  t.equal(H.Public.Data().offers[original.id].gold, 150, "valid top-up")
  h:assertHealthy()
end)

t.test("a link containing only my own contributions does not enable receiving", function()
  local a = F.new("Poster", { saved = { bountyPublish = true } })
  local B = a.ns.Bounty
  local original = F.post(a)
  assert(B.Pot.Add(original, 5, true))
  local link = assert(B.Exchange.Link(original, "global"))
  t.equal(B.Exchange.Import(assert(B.Exchange.Decode(link))), nil, "nothing to import")
  t.equal(B.Public.Receiving(), false, "still opted out")
  a:assertHealthy()
end)

t.test("enlarged import controls fit and the last replacement line scrolls into view", function()
  local new = dofile("../../tools/wowsim/battleground/runtime.lua")
  for _, locale in ipairs({ "deDE", "frFR", "ruRU" }) do
    local s = new("forever", { locale = locale }, function(sim, e)
      e.GetLocale = function() return locale end
      dofile("../../tools/wowsim/geometry.lua")(sim)
    end)
    s.env.UIParent:SetSize(1024, 600)
    s.ns.Core.SetFontScale(1.5)
    local B = s.ns.Bounty
    local function Fit(button)
      assert(button:GetWidth() >= button.label:GetUnboundedStringWidth() + 10, locale .. " " .. button.text)
    end
    local old = assert(B.Add("Enemy", 10, string.rep("雪", 20), { killsRequired = 2, killMethods = "fall.drown" }))
    B.Share.ShowImport(chat)
    local w = B.Share.win
    Fit(w.cancel); Fit(w.import)
    w.scroll:Scroll(10000)
    local v, n = s.bounds(w.scroll.view), s.bounds(w.notice)
    assert(v[2] + v[4] + 1 >= n[2] + w.notice:GetStringHeight(), "replacement details visible")
    Click(w.cancel)
    s:command("bounty import " .. Legacy(s, "guild"))
    w = B.Exchange.importWin
    Fit(w.done); Fit(w.actions.review)
    Click(w.actions.review)
    Fit(w.actions.review)
    assert(w.reviewed and w:GetText():find("雪", 1, true))
    Click(w.done)
    assert(not w.baseline and not w.reviewed and B.Entry("Enemy") == old, "clean cancellation")
    s:assertHealthy()
  end
end)

t.finish("Bounty imports: " .. t.tests .. " tests")
