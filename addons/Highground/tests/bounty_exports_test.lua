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

local function commandForm(s, key)
  s.ns.Hub.Open(key)
  for _, row in ipairs(s.ns.Options.byKey[key].commandRows) do
    if row.definition.id == "bounty export" then
      row.button:Click()
      return s.ns.Options.commandForm
    end
  end
  error("missing export command on " .. key)
end

local function verify(w, recipient, audience, gold, mode)
  local packet = assert(recipient.ns.Bounty.Exchange.Decode(w:GetText()))
  t.equal(w.audience, audience)
  t.equal(packet.audience, audience)
  t.equal(packet.bounty.gold, gold)
  t.equal(w.payloadMode, mode)
  t.equal(w.formats:GetValue(), mode)
  t.equal(w:GetText(), mode == "link" and w.bountyURL or mode == "post" and w.post or w.code)
  return packet
end

for _, client in ipairs({ "forever", "cata", "retail" }) do
  local function player(name)
    return F.new(name, { client = client, build = client == "forever" and 16001 or nil })
  end

  t.test(client .. " the shared board never substitutes a private reward for the same target", function()
    local a, b, hunter = player("Alice"), player("Bob"), player("Hunter")
    local public = assert(F.P(a).Post("Enemy", 100, "2h", "Shared note"))
    if not a.ns.Caps.addonChannel then F.P(a).QueueOffer(public, b.ns.Bounty.Me()) end
    F.deliver(a, b)
    local B = b.ns.Bounty
    local private = assert(B.Add("Enemy", 700, "Private note"))
    t.equal(B.BoardModel.Find("public", "Enemy").gold, 800, "the pot still includes both")
    t.equal(B.Exchange.Encode(private, "global"), nil)
    t.equal(B.Exchange.Encode(private, "guild"), nil)
    t.equal(B.Exchange.Encode(private, "community"), nil)
    t.equal(private.potID, nil, "invalid requests leave the private draft free to edit")
    local w = share(b, "public", "Enemy")
    local packet = verify(w, hunter, "global", 100, "link")
    t.equal(packet.bounty.note, "Shared note")
    assert(not w.post:find("Private note", 1, true))
    assert(w.actions.options:IsVisible() and not w.actions.chat:IsShown())
    t.equal(private.potID, nil)
    for _, key in ipairs({ "post", "code", "link" }) do
      w.formats.byKey[key]:Click()
      verify(w, hunter, "global", 100, key)
    end
    w:Hide()
    w = share(b, "mine", "Enemy")
    verify(w, hunter, "private", 700, "link")
    assert(w.actions.chat:IsVisible() and not w.actions.options:IsShown())
    assert(not w.post:find("Shared note", 1, true))
    w.actions.chat:Click()
    assert(b.chatDraft:find("Private note", 1, true))
    a:assertHealthy(); b:assertHealthy(); hunter:assertHealthy()
  end)

  t.test(client .. " both command pages and typed choices select the same visible offer", function()
    local s, hunter, owner = player("Reader"), player("Hunter"), player("Alice")
    local B = s.ns.Bounty
    local target = "Iron Post"
    local public = F.post(owner, target, 300)
    assert(F.P(s).Merge(F.P(owner).Copy(public), public.by))
    s:command("bounty export " .. target)
    local w = B.Exchange.shareWin
    verify(w, hunter, "global", 300, "link")
    w:Hide()
    assert(B.Add(target, 40))
    s.units.target = { name = target, realm = "Realm", enemy = true, guid = "Player-1-target" }
    for _, command in ipairs({ "bounty export " .. target, "bounty export target; private; link" }) do
      s:command(command)
      verify(w, hunter, "private", 40, "link")
      w:Hide()
    end
    s:command("bounty export Iron Post; Global; POST")
    verify(w, hunter, "global", 300, "post")
    w.actions.link:Click()
    verify(w, hunter, "global", 300, "link")
    w:Hide()
    s:command("bounty export Iron Post;code")
    verify(w, hunter, "private", 40, "code")
    w:Hide()
    for _, key in ipairs({ "bounties-commands", "tools" }) do
      local form = commandForm(s, key)
      t.equal(form.fields[1].input:GetText(), "target")
      t.equal(form.fields[2].select:GetValue(), "")
      t.equal(form.fields[3].select:GetValue(), "")
      form.fields[1].input:SetText(target)
      assert(form.fields[2].select:SetValue("; global"))
      assert(form.fields[3].select:SetValue("; code"))
      form.apply:Click()
      assert(w:IsVisible())
      verify(w, hunter, "global", 300, "code")
      w:Hide()
    end
    for _, suffix in ipairs({ ";;", ";unknown", ";global;guild", ";post;code", ";post;private", ";club:-1", ";" }) do
      s:command("bounty export Iron Post" .. suffix)
      assert(not w:IsShown() and s.messages[#s.messages]:find(s.ns.CommandCatalog.Usage("bounty export"), 1, true))
    end
    for _, audience in ipairs({ "guild", "club:42" }) do
      s:command("bounty export Iron Post; private")
      assert(w:IsVisible())
      s:command("bounty export Iron Post; " .. audience)
      assert(not w:IsShown() and w:GetText() == "", "never substitute another audience")
    end
    s:assertHealthy(); hunter:assertHealthy()
  end)
end

t.test("a guild listing and its shared pledge keep their respective channels", function()
  local s, hunter = F.new("Alice", { guild = "Watch", rank = 0 }), F.new("Hunter")
  local B = s.ns.Bounty
  local p = F.post(s, "Rival", 25)
  local listing = assert(B.Submit("Rival", p))
  t.equal(listing.publicID, p.id)
  local w = share(s, "guild", "Rival", "guild")
  verify(w, hunter, "guild", 25, "link")
  w.actions.chat:Click()
  assert(s.chatDraft:find("[HGB:2:guild:", 1, true))
  w:Hide()
  w = share(s, "public", "Rival")
  verify(w, hunter, "global", 25, "link")
  w:Hide()
  s:command("bounty export Rival; guild; post")
  verify(w, hunter, "guild", 25, "post")
  s.guild = nil
  s:event("PLAYER_GUILD_UPDATE", "player")
  assert(not w:IsShown() and w:GetText() == "")
  t.equal(B.Exchange.Encode(listing, "guild"), nil)
  s:command("bounty export Rival; global")
  verify(w, hunter, "global", 25, "link")
  s:assertHealthy()
end)

t.test("identically named communities stay separate even after a membership change", function()
  local org = dofile("tests/bounties/public/organizations.lua")("Highground")
  local a, b = org.New("Owner"), org.New("Hunter", { realm = "Other" })
  local reader = org.New("Member")
  local B, C = reader.ns.Bounty, reader.ns.CommandCatalog
  local first = org.Post(a, "club:42", "Enemy", 250)
  local second = F.P(a).Copy(first)
  second.organization, second.gold, second.by = "club:43", 50, "Moderator-Realm"
  assert(B.Merge(first, "club:42"))
  assert(B.Merge(second, "club:43"))
  local w = share(reader, "guild", "Enemy", "club:42")
  verify(w, b, "community", 250, "link")
  w:Hide()
  reader:command("bounty export Enemy; club:43; post")
  verify(w, b, "community", 50, "post")
  local choices = C.Choices(C.byId["bounty export"].fields[2])
  local labels = {}
  for _, choice in ipairs(choices) do labels[choice.key] = choice.label end
  assert(labels["; club:42"]:find("club:42", 1, true) and labels["; club:43"]:find("club:43", 1, true))
  reader.native[43] = nil
  w.actions.chat:Click()
  assert(not reader.chatDraft, "the chat action rechecks membership before the next refresh")
  w.actions.link:Click()
  assert(not w:IsShown() and w.bountyURL == nil)
  reader:command("bounty export Enemy; club:43")
  assert(not w:IsShown(), "never substitute the community with the same label")
  reader:command("bounty export Enemy; club:42; code")
  verify(w, b, "community", 250, "code")
  w:Hide()
  local form = commandForm(reader, "bounties-commands")
  assert(form.fields[2].select:SetValue("; club:42"))
  reader.native[42] = nil
  form.apply:Click()
  assert(form:IsVisible() and not w:IsShown())
  reader:assertHealthy()
end)

t.test("failed exports leave no frozen terms or reusable old selection", function()
  local s = F.new("Alice")
  local B = s.ns.Bounty
  local b = assert(B.Add("Enemy", 200, "First"))
  local limit = B.Exchange.POT_MAX
  B.Exchange.POT_MAX = 12
  t.equal(B.Exchange.Link(b, "private"), nil)
  t.equal(B.Exchange.Show(b, "private"), nil)
  t.equal(b.potID, nil)
  t.equal(b.expiresAt, nil)
  s.now = s.now + 1
  B.Exchange.POT_MAX = limit
  local edited = assert(B.Add("Enemy", 50, "Replacement"))
  t.equal(B.Exchange.Encode(b, "private"), nil, "old record refused")
  local w = assert(B.Exchange.Show(edited, "private"))
  assert(edited.potID)
  B.Exchange.POT_MAX = 12
  B.Exchange.RefreshShare()
  assert(not w:IsShown() and not w.bountyURL and w:GetText() == "")
  B.Exchange.POT_MAX = limit
  s:assertHealthy()
end)

t.test("updating the pot preserves the chosen format and another editor's focus", function()
  local s, h = F.new("Alice"), F.new("Hunter")
  local B = s.ns.Bounty
  local b = assert(B.Add("Enemy", 25))
  local w = assert(B.Exchange.Show(b, "private", "post"))
  local input = s.env.CreateFrame("EditBox", nil, s.env.UIParent)
  input:SetText("Another draft")
  input:SetFocus()
  local before = w.code
  assert(B.Pot.Add(b, 50, true))
  assert(w.code ~= before and w.post:find("75g", 1, true))
  verify(w, h, "private", 75, "post")
  assert(input:HasFocus() and input:GetText() == "Another draft")
  assert(s.ns.Localization.SetPreference("frFR"))
  verify(w, h, "private", 75, "post")
  t.equal(w.formats.byKey.post:GetText(), s.ns.Locale:Get("bounty.export.post"))
  assert(input:HasFocus())
  t.equal(w.status:GetText() or "", "", "changing language alone is not a reward update")
  w.box:SetText("Accidental edit")
  w.formats.byKey.post:Click()
  assert(w.box:HasFocus())
  verify(w, h, "private", 75, "post")
  w.formats.byKey.code:Click()
  assert(w.box:HasFocus())
  verify(w, h, "private", 75, "code")
  s:assertHealthy()
end)

t.test("expired, removed and opted-out records cannot be copied again", function()
  local s, owner = F.new("Bob"), F.new("Alice")
  local B = s.ns.Bounty
  local b = F.post(owner)
  assert(F.P(s).Merge(F.P(owner).Copy(b), b.by))
  local w = share(s, "public", "Enemy")
  s.ns.Core.SetOption("bountyReceive", false)
  w.formats.byKey.code:Click()
  assert(not w:IsShown() and w:GetText() == "")
  local original = assert(B.Add("Different", 25))
  assert(B.Exchange.Show(original, "private"))
  original.expiresAt = B.Public.Now()
  w.actions.link:Click()
  assert(not w:IsShown() and w:GetText() == "")
  original = assert(B.Add("Third", 25))
  assert(B.Exchange.Show(original, "private"))
  assert(B.Remove("Third", "personal"))
  assert(not B.Exchange.Encode(original, "private"))
  s:advance(1.2)
  assert(not w:IsShown() and w:GetText() == "")
  s:assertHealthy()
end)

t.test("the sharing practice window stays local in all four audiences", function()
  local s = F.new("Alice")
  local B, before = s.ns.Bounty, #s.sent
  s:command("bounty guide exchange")
  local actions = B.Preview.Actions("exchange")
  for _, audience in ipairs({ "global", "guild", "community", "private" }) do
    actions[1][2]()
    local w = B.Exchange.previewShareWin
    assert(w:IsVisible() and w.preview)
    t.equal(w.audience, audience)
    t.equal(w.actions.options:IsShown(), audience == "global")
    if audience ~= "global" then w.actions.chat:Click() end
    for _, key in ipairs({ "post", "code", "link" }) do
      w.formats.byKey[key]:Click()
      t.equal(w.formats:GetValue(), key)
      t.equal(B.Exchange.Decode(w:GetText()), nil, "sample cannot be imported as a real reward")
    end
    w:Hide()
    actions[3][2]()
  end
  s:command("bounty guide stop")
  assert(not B.Exchange.previewShareWin:IsShown() and not B.Exchange.shareWin)
  t.equal(#s.sent, before)
  assert(not s.chatDraft and not next(B.Personal()))
  s:assertHealthy()
end)

t.test("an expired offer does not reappear after visiting the Discord address", function()
  local s = F.new("Alice")
  local B = s.ns.Bounty
  local p = F.post(s, "Rival", 25, "5m")
  local w = assert(B.Exchange.Show(p, "global"))
  w.actions.options:Click()
  local destination = B.Exchange.destinationWin
  assert(destination:IsVisible() and not w:IsVisible())
  s.now = s.now + 301
  destination.done:Click()
  assert(not w:IsVisible() or w:GetText() == "", "no stale text on return")
  s:advance(1.2)
  assert(not w:IsShown())
  s:assertHealthy()
end)

t.test("unchanged exports skip packet rebuilding and still check the first expiry", function()
  local s, a, other = F.new("Alice"), F.new("Bob"), F.new("Chris")
  local B = s.ns.Bounty
  local mine, first = F.post(s, "Enemy", 25, "2h"), F.post(a, "Enemy", 50, "5m")
  assert(F.P(s).Merge(F.P(a).Copy(first), first.by))
  local w = assert(B.Exchange.Show(mine, "global"))
  t.equal(#verify(w, other, "global", 25, "link").contributions, 2)
  assert(w.hint:GetText():find("75g", 1, true), "title shows the total being exported")
  local find, calls = B.Pot.Find, 0
  B.Pot.Find = function(...) calls = calls + 1; return find(...) end
  s:advance(3)
  t.equal(calls, 0, "unchanged links do not build any pots on ticks")
  s.now = s.now + 300
  s:advance(1.2)
  -- The second client hasn't seen the owner's fresh wallet check.
  assert(mine.checkedAt > F.P(other).Now() + 30 and mine.funds == "available")
  local packet = verify(w, other, "global", 25, "link")
  assert(not packet.contributions and w.code:find("^HGB2%-GLOBAL:"))
  t.equal(packet.bounty.funds, "unknown")
  t.equal(packet.bounty.fundsRevision, 0)
  t.equal(packet.bounty.checkedAt, 0)
  assert(not w.post:find("75g", 1, true))
  w:Hide()
  local previous = calls
  B.Emit("updated")
  s:advance(2)
  t.equal(calls, previous, "no export work after dismissal")
  s:assertHealthy()
end)

t.test("a guild connection does not bypass shared board opt-out for a second contributor", function()
  local s, other, reader = F.new("Alice", { guild = "Watch" }), F.new("Bob", { guild = "Watch", rank = 0 }), F.new("Reader")
  local B, P = s.ns.Bounty, F.P(s)
  local mine, theirs = F.post(s, "Rival", 25), F.post(other, "Rival", 75)
  assert(other.ns.Bounty.Submit("Rival", theirs))
  assert(P.Merge(F.P(other).Copy(theirs), theirs.by))
  local w = assert(B.Exchange.Show(mine, "global"))
  t.equal(#verify(w, reader, "global", 25, "link").contributions, 2)
  s.ns.Core.SetOption("bountyReceive", false)
  assert(P.GuildOffer(P.Data().offers[theirs.id]))
  t.equal(#P.Find("Rival").contributions, 1)
  s:advance(1.2)
  assert(not verify(w, reader, "global", 25, "link").contributions, "share only the remaining visible pledge")
  s.ns.Core.SetOption("bountyReceive", true)
  w.formats.byKey.code:Click()
  t.equal(#verify(w, reader, "global", 25, "code").contributions, 2)
  s:assertHealthy()
end)

t.test("target lookup agrees with the full board without inspecting unrelated rewards", function()
  local s = F.new("Reader", { guild = "Watch", rank = 0 })
  local owner = F.new("Owner", { guild = "Watch" })
  local B, P = s.ns.Bounty, F.P(s)
  F.post(s, "One")
  assert(B.Add("Two", 60))
  local expired = assert(B.Add("Gone", 400))
  expired.expiresAt = P.Now()
  assert(owner.ns.Bounty.Add("Two", 50))
  local pending = assert(owner.ns.Bounty.Submit("Two"))
  assert(B.Merge(pending))
  assert(B.Add("Three", 55))
  assert(B.Submit("Three"))
  local all = B.Pot.All()
  t.equal(#all, 3)
  local function value(pot)
    local ids = {}
    for _, b in ipairs(pot.contributions) do ids[#ids + 1] = B.Pot.ID(b) end
    return table.concat({ pot.pledgedGold, pot.gold, pot.visibility, table.concat(ids, ",") }, " ")
  end
  for _, full in ipairs(all) do
    t.equal(value(assert(B.Pot.Find(full.name:lower()))), value(full))
  end
  local live, unrelated = B.Pot.Live, 0
  B.Pot.Live = function(b)
    if b and B.Key(b.name) ~= B.Key("Two") then unrelated = unrelated + 1 end
    return live(b)
  end
  t.equal(assert(B.Pot.Find("Two")).pledgedGold, 110)
  t.equal(unrelated, 0)
  t.equal(B.Pot.Find("Two-Other"), nil)
  t.equal(B.Pot.Find("Gone"), nil)
  t.equal(B.Pot.Find(nil), nil)
  s:assertHealthy()
end)

t.finish("Bounty exports: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
