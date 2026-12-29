-- Run from addons/Highground with luajit tests/build_identity_test.lua.
local t = dofile("../../tools/harness.lua")("build identity")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function client(stage, kind, legacy, channel)
  return new(kind or "retail", {}, function(s, env)
    if channel then
      env.GetChannelName = function(name) return name == "HighgroundUsers" and 8 or 0 end
      env.SendChatMessage = function(text) if text:match("^Highground users ") then s.chatPresence = text end; return true end
    else s.guild = "Watch" end
    local read = env.C_AddOns.GetAddOnMetadata
    env.C_AddOns.GetAddOnMetadata = function(addon, field)
      if addon == "Highground" then
        if field == "Version" then return "3.7.0" end
        if field == "X-Release-Type" then
          if stage == "raises" then error("metadata unavailable") end
          return stage
        end
      end
      return read(addon, field)
    end
    if legacy then
      env.GetAddOnMetadata, env.C_AddOns.GetAddOnMetadata = env.C_AddOns.GetAddOnMetadata, nil
    end
    env.C_ChatInfo.SendAddonMessage = function(prefix, message, channel)
      if prefix == "HighgroundU" and channel == "GUILD" then s.presence = message end
      return true
    end
  end)
end

t.test("a numbered beta reports presence without announcing a stable update", function()
  local s = client("beta.2")
  local P = s.ns.Peers
  s.now = s.now + 30
  P.Tick()
  t.equal(s.presence, "1|" .. P.scope .. "|?", "presence without a release claim")
  t.equal(s.ns.Hub.Version(), "3.7.0-beta.2", "local build includes the stage")
  s:assertHealthy()
end)

t.test("release, alpha and beta labels agree across the hub, diagnostics and saved reports", function()
  for _, item in ipairs({
    { stage = nil, label = "3.7.0" },
    { stage = "Release", label = "3.7.0" },
    { stage = "alpha", label = "3.7.0-alpha", prerelease = true },
    { stage = "ALPHA.11", label = "3.7.0-alpha.11", prerelease = true },
    { stage = "beta", label = "3.7.0-beta", prerelease = true },
    { stage = "beta.2", label = "3.7.0-beta.2", prerelease = true },
  }) do
    local s = client(item.stage, "cata", true)
    local ns, expected = s.ns, item.label
    local P, db = ns.Peers, ns.Core.db
    s.now = s.now + 30
    P.Tick()
    t.equal(s.presence, "1|" .. P.scope .. "|" .. (item.prerelease and "?" or expected), "legacy outbound")
    t.equal(P.Version(), expected, "diagnostic build")
    t.equal(P.Summary().versions[expected], 1, "local version counted once")
    s:command("users")
    assert(ns.Hub.win.sub:GetText():find("V" .. expected, 1, true))
    assert(ns.Hub.users.version:GetText():find(expected, 1, true))
    assert(P.Diagnostics():find(expected, 1, true))
    ns.Util.RecordError("sample", "check")
    t.equal(db.errors["sample: check"].version, expected, "new error")
    ns.Util.ClearErrors()
    s:join()
    s:command("bg profiler start")
    t.equal(db.bgProfiles[1].addon, expected, "new recording")
    s:command("bg profiler stop")
    s:assertHealthy()
  end
end)

t.test("unreadable, malformed and restricted stages cannot advertise a release", function()
  for _, stage in ipairs({ "alpha.0", "beta.001", "beta.", "rc.1", "release|bad", "raises",
      false, 1, { secret = true }, string.rep("a", 100) }) do
    local s = client(stage)
    local P = s.ns.Peers
    s.now = s.now + 30
    P.Tick()
    t.equal(s.presence, "1|" .. P.scope .. "|?", "unknown version")
    t.equal(s.ns.Hub.Version(), "", "no invalid suffix in the hub")
    t.equal(P.Summary().versions["?"], 1, "local user still counted")
    s:assertHealthy()
  end
end)

t.test("classic channel fallback hides prerelease numbers too", function()
  local s = client("alpha.3", "cata", true, true)
  s.now = s.now + 30
  s.ns.Peers.Tick()
  t.equal(s.chatPresence, "Highground users 1|" .. s.ns.Peers.scope .. "|?", "legacy chat")
  s:assertHealthy()
end)

t.test("older beta peers cannot advertise the same base as an upgrade", function()
  local s = client("beta.2")
  local ns = s.ns
  local P = ns.Peers
  local function receive(sender, version)
    s:event("CHAT_MSG_ADDON", P.PREFIX, "1|" .. P.scope .. "|" .. version, "GUILD", sender)
  end
  receive("Same", "3.7.0")
  receive("Beta", "3.8.0-beta.1")
  receive("Unknown", "?")
  assert(not P.latest and not P.notified, "matching base and prerelease are not upgrades")
  receive("Later", "3.7.1")
  assert(P.notified)
  t.equal(P.latest, "3.7.1", "a later stable release still counts")
  s:command("users")
  local w = ns.Hub.users
  local lines = w.versions:GetText()
  assert(lines:find("3.7.0-beta.2: 1", 1, true))
  assert(lines:find("3.7.1: 1", 1, true))
  t.equal(P.Summary().total, 4, "one local user and three valid announcements")
  ns.Hub.UsersSample("members")
  t.equal(w.sample.data.versions["3.7.0-beta.2"], 1, "guide labels the installed prerelease")
  t.equal(w.sample.data.versions["?"], 2, "guide keeps unknown announcements separate")
  t.equal(w.sample.data.unconfirmed, 1, "guide also shows silent membership")
  ns.Hub.StopUsersSample()
  t.equal(w.versions:GetText(), lines, "live list restored")
  s:assertHealthy()
end)

t.test("visible user controls and the sample follow live language changes", function()
  local s = new("retail", {}, function(sim) dofile("../../tools/wowsim/geometry.lua")(sim) end)
  local ns = s.ns
  local h, P, L = ns.Hub, ns.Peers, ns.Locale
  ns.Core.SetFontScale(1.5)
  s:command("users")
  local w = h.users
  local requests = P.Roster.requests
  for _, language in ipairs({ "deDE", "ruRU", "enUS" }) do
    assert(ns.Localization.SetPreference(language))
    t.equal(w.rows.PARTY.label:GetText(), L:Get("battlegrounds.commands.party.60b18f"), "party")
    t.equal(w.toggles.peerVersionNotices.label:GetText(),
      L:Get("highground.users.notify_me_when_a_newer_release_is.98c128"), "version notice toggle")
    assert(w.version:GetText():find(L:Get("highground.users.no_newer_release_detected_this_is_not.b2b917"), 1, true))
    for _, button in ipairs({ w.refresh, w.diagnostics }) do
      assert(button:GetWidth() >= button.label:GetUnboundedStringWidth() + 20, "button label fits")
    end
  end
  h.UsersSample("members")
  w.refresh:Click()
  assert(ns.Localization.SetPreference("frFR"))
  assert(w.sampleRefresh and not w.refresh:IsEnabled(), "refresh still pending")
  t.equal(w.refresh.label:GetText(), L:Get("highground.users.refreshing.961411"), "busy text")
  s:advance(0.7)
  t.equal(w.refresh.label:GetText(), L:Get("highground.users.refresh_members.1b7daa"), "restored action")
  t.equal(w.sample.data.total, 3, "one departure after the refresh")
  h.StopUsersSample()
  t.equal(P.Roster.requests, requests, "language and sample never request a roster")
  s:assertHealthy()
end)

t.finish("Build identity: " .. t.tests .. " tests, " .. t.checks .. " checks")
