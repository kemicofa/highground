local t = dofile("../../tools/harness.lua")("reputation update feedback")
local F = dofile("tests/reputation/fixture.lua")
local runtime = dofile("../../tools/wowsim/battleground/runtime.lua")
local function new(name, addon, build)
  return F.new(name, { addon = addon, build = build, client = build == 40402 and "cata" or "retail",
    native = build ~= 40402 and F.native("Owner") or nil, guild = build == 40402 and "Test Guild" or nil,
    runtime = addon == "Highground" and runtime or nil, configure = function(s)
      s.native[42].members["Moderator-Realm"].presence = 3
      s.rank = name == "Owner" and 0 or 5
      s.guildRoster = { { "Owner-Realm", 0 }, { "Member-Realm", 5 } }
    end })
end
local function open(s, c)
  local W = F.W(s)
  W.Open(); W.UI.SetMode("overview", c.id); W.UI.Refresh()
  return W.UI.window
end
for _, addon in ipairs({ "Highground" }) do
  for _, build in ipairs({ 40402, 120100, 16001 }) do
    t.test(addon .. " " .. build .. ": verified reply completes one locked check", function()
      local owner, member = new("Owner", addon, build), new("Member", addon, build)
      local c = F.community(owner)
      local joined = F.join(owner, member, c)
      member:advance(6)
      local W, w = F.W(member), open(member, joined)
      F.click(member, w.sync)
      local a = assert(w.updateCheck.current)
      assert(a.request and not w.sync:IsEnabled() and w.sync.busyBar:IsVisible(), "request shows pending feedback")
      w.sync.scripts.OnClick(w.sync); W.UI.Refresh()
      t.equal(w.updateCheck.current, a, "duplicate click and view refresh preserve the attempt")
      F.pump({ owner, member }, 10)
      t.equal(w.updateCheck.state, "succeeded", "only a validated snapshot completes the check")
      assert(w.sync:IsEnabled() and not w.sync.busyBar:IsShown())
      assert(w.updateStatus:GetText():find("Updates received", 1, true))
      member:assertHealthy(); owner:assertHealthy()
    end)

    t.test(addon .. " " .. build .. ": a slow update stays pending while records arrive", function()
      local owner, member = new("Owner", addon, build), new("Member", addon, build)
      local c, mc = F.community(owner), F.community(member)
      local W, M, w = F.W(owner), F.W(member), open(member, mc)
      local target = F.target(owner, build == 16001 and "Enemy Bright" or nil)
      local record = { type = "op", value = assert(W.Decide(c, target, "ban", { toxic = true }, "Reason")) }
      F.click(member, w.sync)
      local attempt = assert(w.updateCheck.current)
      local function receive(kind, key, value)
        M.ReceiveSnapshot(mc, { request = attempt.request.id, transfer = "sample.slow", kind = kind,
          index = 1, [key] = value }, "Owner-Realm")
        M.UI.Refresh()
      end
      receive("begin", "count", 1)
      member:advance(18)
      receive("record", "record", record)
      member:advance(15)
      t.equal(w.updateCheck.current, attempt, "the deadline follows real progress")
      t.equal(w.sync:GetText(), "Receiving…")
      assert(w.updateStatus:GetText():find("1 / 1", 1, true))
      member:command("reputation status")
      assert(member.messages[#member.messages]:find("1 / 1", 1, true))
      assert(not w.sync:IsEnabled() and not mc.synced and not next(mc.operations))
      receive("end", "hash", M.Hash(member.ns.Codec.Pack(record)))
      t.equal(w.updateCheck.state, "succeeded", "completed on the same check")
      assert(w.sync:IsEnabled() and mc.synced and M.Count(mc.operations) == 1)
      member:assertHealthy(); owner:assertHealthy()
    end)

    t.test(addon .. " " .. build .. ": no reply, errors and participation changes release the control", function()
      local s = new("Member", addon, build)
      local W, c = F.W(s), F.community(s)
      local w = open(s, c)
      F.click(s, w.sync)
      local a = assert(w.updateCheck.current)
      assert(a.request, "native online moderator can be queried")
      W.ReceiveSnapshot(c, { transfer = "sample.1", request = a.request.id, kind = "begin", count = 2 }, "Owner-Realm")
      w.sync:RefreshBusy()
      t.equal(w.sync.label:GetText(), "Receiving…", "partial transfer is distinct from completion")
      assert(not w.sync.busyPulse.wanted and not w.sync:IsEnabled(), "measured progress keeps the control locked")
      w:Hide(); s:advance(31); open(s, c)
      t.equal(w.updateCheck.state, "failed", "reopening reconciles elapsed timeout")
      assert(w.sync:IsEnabled() and not w.sync.busyBar:IsShown())
      assert(w.updateStatus:GetText():find("No complete update", 1, true), "partial reply is never reported as success")
      F.click(s, w.sync); W.transportError = "Sharing is unavailable."; W.UI.Refresh()
      assert(w.sync:IsEnabled() and w.updateCheck.state == "failed", "transport failure restores retry")
      F.click(s, w.sync); F.click(s, w.disable)
      t.equal(w.updateCheck.state, "cancelled", "disabling participation cancels its check")
      assert(not w.sync:IsEnabled() and not w.sync.busyBar:IsShown(), "cancellation respects disabled participation")
      s:assertHealthy()
    end)
  end
end
t.test("the selected command and Overview check one group, bare sync checks every participant", function()
  local s = new("Member", "Highground", 16001)
  local W = F.W(s)
  local first = F.community(s)
  s.native[47] = F.native("Owner")[42]
  local second = assert(W.Follow("club:47"))
  local requests, reports, request, send = {}, {}, W.RequestSync, W.SendReports
  W.RequestSync = function(c, ...) requests[#requests + 1] = c.id; return request(c, ...) end
  W.SendReports = function(c, ...) reports[#reports + 1] = c.id; return send(c, ...) end
  s:command("reputation sync selcted")
  s:command("reputation sync selected extra")
  t.equal(#requests + #reports, 0, "typos never request or flush every group")
  s:command("reputation sync SELECTED")
  local w = W.UI.window
  assert(w and w:IsVisible() and W.UI.mode == "overview" and w.updateCheck.current)
  t.equal(requests[1], second.id)
  t.equal(reports[1], second.id)
  s:command("reputation sync selected")
  t.equal(#requests + #reports, 2, "repeat preserves the check")
  W.Disable(second)
  s:command("reputation sync selected")
  t.equal(#requests + #reports, 2, "disabled group does not fall back to another one")
  assert(not w.sync:IsEnabled() and not w.updateCheck.current)
  W.db.selected = nil
  s:command("reputation sync selected")
  t.equal(#requests + #reports, 2, "no selection")
  assert(W.Follow(second.id))
  W.UI.SetMode("overview", first.id)
  F.click(s, w.sync)
  t.equal(requests[2], first.id)
  t.equal(reports[2], first.id)
  s:command("reputation sync")
  assert(requests[3] ~= requests[4] and reports[3] ~= reports[4])
  t.equal(#requests + #reports, 8, "all participants")
  s:assertHealthy()
end)

t.test("Reputation help lists the owned catalog, including sync selected, without retired syntax", function()
  local s = new("Member", "Highground", 40402)
  local start = #s.messages
  s:command("reputation help")
  local text = table.concat(s.messages, "\n", start + 1)
  for _, row in ipairs(s.ns.Modules.byKey.reputation.commands) do
    assert(text:find("/hg " .. row.command, 1, true), row.id)
    for _, alias in ipairs(row.aliases or {}) do assert(text:find("/hg " .. alias, 1, true), alias) end
  end
  assert(not text:find("/hgrep") and not text:find("/hg bounty"))
  assert(text:find("[target||NAME]", 1, true), "literal pipe is quoted for chat")
  s:command("reputation typo")
  assert(not s.messages[#s.messages]:find("/hgrep") and s.messages[#s.messages]:find("/hg reputation help"))
  s:assertHealthy()
end)

t.test("large translated controls fit and keep the active check across a language change", function()
  local s = new("Member", "Highground", 16001)
  local W, c = F.W(s), F.community(s)
  s.ns.Core.SetFontScale(1.5)
  s.env.UIParent:SetSize(1280, 720)
  local w = open(s, c)
  local function check()
    for _, button in ipairs({ w.disable, w.openReports, w.sync, w.native }) do
      assert(button.label:GetUnboundedStringWidth() + 10 <= button:GetWidth(), button:GetText())
    end
  end
  assert(s.ns.Localization.SetPreference("deDE"))
  check()
  F.click(s, w.sync)
  local a = assert(w.updateCheck.current)
  W.ReceiveSnapshot(c, { transfer = "sample.2", request = a.request.id, kind = "begin", count = 100 }, "Owner-Realm")
  assert(s.ns.Localization.SetPreference("ruRU"))
  local L = s.ns.Locale
  check()
  t.equal(w.updateCheck.current, a)
  t.equal(w.native:GetText(), L:Get("reputation.overview.open_in_wow.e2fe00"))
  t.equal(w.updateStatus:GetText(), L:Format("reputation.overview.progress", { received = 0, total = 100 }))
  s:assertHealthy()
end)
t.finish("Reputation update feedback: " .. t.tests .. " scenarios")
