-- Exercise the shared editor through its controls, including draft navigation,
-- the posting service's lifetime limits and the isolated command preview.
local t = dofile("../../tools/harness.lua")("bounty expiry")
local fixture = dofile("tests/bounties/public/fixture.lua")
local runtime = dofile("../../tools/wowsim/battleground/runtime.lua")
local click = dofile("../../tests/bounty_flow.lua").click
local DAY = 86400
local function new(build, saved)
  return fixture.new("Poster", { build = build, saved = saved or {}, client = build == 40402 and "cata" or "retail",
    runtime = function(client, db, configure)
      return runtime(client, db, function(s, env)
        configure(s, env)
        dofile("../../tools/wowsim/geometry.lua")(s)
      end)
    end })
end

local function reward(s, name)
  local w = s.ns.Bounty.Form.Open(name or "Enemy", "public")
  click(w.action)
  w.gold:SetText("50")
  return w
end

for _, build in ipairs({ 40402, 120100, 16001 }) do
  t.test(build .. ": mixed units survive presets, Back and settings and match a command in minutes", function()
    local s = new(build)
    local B, w = s.ns.Bounty, reward(s)
    assert(w.expiryButtons["24h"].selected and not w.days:IsVisible())
    click(w.expiryButtons.custom)
    assert(w.days:HasFocus() and w.hours:IsVisible() and w.minutes:IsVisible())
    w.days:SetText("20")
    click(w.action)
    t.equal(w.review.metrics[2].value:GetText(), "20 days", "no leftover hours from the default")
    assert(not w.days:HasFocus() and not B.Public.Publishing())
    click(w.previous)
    w.gold:SetFocus(); w.gold.scripts.OnTabPressed(w.gold)
    assert(w.days:HasFocus())
    w.days.scripts.OnEnterPressed(w.days)
    assert(w.hours:HasFocus())
    w.hours:SetText("1"); w.hours.scripts.OnTabPressed(w.hours)
    assert(w.minutes:HasFocus())
    w.minutes:SetText("15"); s.env.IsShiftKeyDown = function() return true end
    w.minutes.scripts.OnTabPressed(w.minutes)
    assert(w.hours:HasFocus())
    s.env.IsShiftKeyDown = function() return false end
    click(w.expiryButtons["3d"])
    assert(not w.hours:IsVisible() and not w.hours:HasFocus() and not w.expiryHint:IsVisible())
    click(w.action)
    t.equal(w.review.metrics[2].value:GetText(), "3 days", "preset ignores hidden fields")
    click(w.previous); click(w.goldDetails); click(B.GoldView.win.done)
    click(w.expiryButtons.custom)
    t.equal(w.days:GetText(), "20", "custom days survived")
    t.equal(w.hours:GetText(), "1", "custom hours survived")
    t.equal(w.minutes:GetText(), "15", "custom minutes survived")
    click(w.action)
    local total = 20 * DAY + 75 * 60
    t.equal(w.review.metrics[2].value:GetText(), "20 days, 1 hour and 15 minutes", "whole expiry reviewed")
    assert(not B.Public.Own("Enemy") and not B.Public.Publishing())
    click(w.action)
    local posted = assert(B.Public.Own("Enemy"))
    t.equal(posted.expiresAt - posted.createdAt, total, "review and actual deadline agree")
    s:command("bounty shared add 50 28875m Other")
    t.equal(B.Public.Own("Other").expiresAt, posted.expiresAt, "same duration through slash command")
    local fresh = reward(s, "Different")
    click(fresh.expiryButtons.custom)
    assert(fresh.days:GetText() == "" and fresh.hours:GetText() == "" and fresh.minutes:GetText() == "",
      "a new target never inherits a discarded draft")
    s:assertHealthy()
  end)

  t.test(build .. ": no fallback, truncation or hidden opt-in for malformed or out-of-range values", function()
    local s = new(build)
    local B, w = s.ns.Bounty, reward(s)
    click(w.expiryButtons.custom)
    local function invalid(field, text)
      field:SetText(text)
      click(w.action)
      assert(w.step == 2 and w.error:GetText() ~= "" and field:HasFocus(), "correct the invalid field: " .. text)
      assert(not B.Public.Publishing() and not next(B.Public.Data().offers))
      field:SetText("")
    end
    invalid(w.days, ""); invalid(w.minutes, "4"); invalid(w.hours, "1.5"); invalid(w.days, "-1")
    invalid(w.days, "20d"); invalid(w.days, "200"); invalid(w.minutes, "43201")
    w.days:SetText("30"); invalid(w.minutes, "1")
    click(w.action); t.equal(w.review.metrics[2].value:GetText(), "30 days", "upper bound accepted")
    click(w.previous); w.days:SetText(""); w.minutes:SetText("5"); click(w.action); click(w.action)
    t.equal(B.Public.Own("Enemy").expiresAt - B.Public.Now(), 300, "minimum accepted")
    s:assertHealthy()
  end)

  t.test(build .. ": custom defaults and edits expose the applicable deadline", function()
    local s = new(build, { bountyDurationHours = 36, bountyPublish = true })
    local B, w = s.ns.Bounty, reward(s)
    assert(w.expiryButtons.custom.selected and w.days:GetText() == "1" and w.hours:GetText() == "12")
    w.minutes:SetText("30"); click(w.action); click(w.action)
    local offer = B.Public.Own("Enemy")
    local deadline = offer.expiresAt
    s.now = s.now + 65
    w = reward(s)
    assert(w.days:GetText() == "1" and w.hours:GetText() == "12" and w.minutes:GetText() == "29")
    click(w.expiryButtons["2h"]); click(w.action)
    t.equal(w.review.metrics[2].value:GetText(), s.ns.Util.When(deadline), "an earlier requested expiry cannot shorten a pledge")
    click(w.action)
    t.equal(B.Public.Own("Enemy").expiresAt, deadline)
    w = reward(s)
    w.days:SetText("30"); w.hours:SetText(""); w.minutes:SetText("")
    click(w.action)
    local cap = offer.createdAt + 30 * DAY
    t.equal(w.review.metrics[2].value:GetText(), s.ns.Util.When(cap), "review respects the original creation date")
    click(w.action); t.equal(B.Public.Own("Enemy").expiresAt, cap)
    s:assertHealthy()
  end)
end

t.test("the create preview validates, saves and closes without affecting a live reward", function()
  local s = new(120100)
  local B, P = s.ns.Bounty, s.ns.Bounty.Public
  local original = assert(P.Post("Rival", 25, "2h", "", true))
  local expiry, sent = original.expiresAt, #s.sent
  s:command("bounty test create")
  local w = B.Form.previewWin
  click(w.modes.public); click(w.action); click(w.amounts[2]); click(w.expiryButtons.custom)
  click(w.action)
  assert(w.step == 2 and w.error:GetText() ~= "" and w.days:HasFocus())
  w.minutes:SetText("90"); click(w.action)
  t.equal(w.review.metrics[2].value:GetText(), "1 hour and 30 minutes")
  click(w.action)
  t.equal(B.Preview.state.draft.expiresAt - P.Now(), 5400)
  s:command("bounty test stop")
  assert(not w:IsVisible() and not w.minutes:HasFocus() and not B.Preview.state)
  t.equal(#s.sent, sent)
  t.equal(fixture.count(P.Data().offers), 1)
  t.equal(P.Own("Rival").expiresAt, expiry)
  s:assertHealthy()
end)

t.test("typing custom units does not rebuild the editor", function()
  local s = new(120100)
  local B, w = s.ns.Bounty, reward(s)
  click(w.expiryButtons.custom)
  local count, layouts, layout = #s.frames, 0, B.Form.Layout
  B.Form.Layout = function(...) layouts = layouts + 1; return layout(...) end
  for i = 1, 25 do
    w.days:SetText(tostring(i)); w.hours:SetText(tostring(i)); w.minutes:SetText(tostring(i))
  end
  t.equal(layouts, 0, "no relayout on a keystroke")
  t.equal(#s.frames, count, "no per-keystroke controls")
  click(w.expiryButtons["7d"])
  assert(layouts > 0 and not w.minutes:IsShown(), "changing mode still updates the form")
  s:assertHealthy()
end)

t.test("all catalogs relabel the open fields and review at enlarged text", function()
  local s = new(120100)
  s.ns.Core.SetFontScale(1.5)
  local w = reward(s)
  click(w.expiryButtons.custom); w.days:SetText("22"); w.hours:SetText("1"); w.minutes:SetText("5")
  for _, def in ipairs(s.ns.LocaleDefinitions) do
    s.ns.Localization.SetPreference(def.key)
    local L = s.ns.Locale
    t.equal(L:GetLocale(), def.key, "catalog loaded")
    local right = 0
    for _, key in ipairs({ "days", "hours", "minutes" }) do
      local field = w[key]
      local b, label = s.bounds(field), s.bounds(field.caption)
      t.equal(field.caption:GetText(), L:Get("bounty.expiry." .. key), "field follows language change")
      assert(b[1] >= right and label[3] < b[3] and label[2] + label[4] <= b[2], "separate labels and fields")
      right = b[1] + b[3]
    end
    for _, button in ipairs(w.expirySelect.buttons) do
      assert(button.label:GetUnboundedStringWidth() + 8 <= button:GetWidth(), "preset fits in " .. def.key)
    end
    click(w.expiryButtons["2h"]); click(w.expiryButtons.custom)
    local view, field, hint = s.bounds(w.fields.view), s.bounds(w.days.caption), s.bounds(w.expiryHint)
    assert(field[2] >= view[2] and hint[2] + hint[4] <= view[2] + view[4] + 0.01,
      "custom fields and range scroll into view in " .. def.key)
    click(w.action)
    local summary = w.review.metrics[2].value
    assert(not summary:GetText():find("bounty.", 1, true) and summary:GetText():find("22", 1, true))
    assert(summary:GetHeight() >= summary:GetStringHeight(), "all duration parts are visible")
    if def.key == "ruRU" then
      for _, part in ipairs({ "22 дня", "1 час", "5 минут" }) do assert(summary:GetText():find(part, 1, true)) end
    end
    click(w.previous)
  end
  s:assertHealthy()
end)
t.finish()
