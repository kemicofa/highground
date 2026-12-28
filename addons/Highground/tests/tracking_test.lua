-- Tracked enemies (world/Tracking.lua): the journal action and commands,
-- alerts from your own, shared and world sightings, the world channel's
-- watch requests and reports, list rows and map pins.
local t = dofile("../../tools/harness.lua")("tracked enemies")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local test = t.test
local function equal(actual, expected, why) t.equal(actual, expected, why or "values match") end

local HILLSBRAD, ARATHI = 1424, 1417
local CHANNEL = 7

local function setup(client, build)
  return new(client, nil, function(s, env)
    env.GetBuildInfo = function() return "x", "1", "Nov 18 2026", build end
    env.IsInGuild = function() return true end
    env.IsInGroup = function(category)
      if category ~= nil and category == env.LE_PARTY_CATEGORY_INSTANCE then return s.inBG end
      return s.grouped or s.inBG
    end
    s.mapID, s.mapName, s.area = HILLSBRAD, "Hillsbrad Foothills", "Tarren Mill"
    s.units.player.position = { x = 0.5, y = 0.4 }
    s.grouped = true
  end)
end

local function plate(sim, name, token)
  token = token or "nameplate1"
  sim.units[token] = { name = name, classID = 4, enemy = true, level = 60 }
  sim:event("NAME_PLATE_UNIT_ADDED", token)
  sim:advance(0.2)
end

local function said(sim, text)
  for i = #sim.messages, 1, -1 do
    if sim.messages[i]:find(text, 1, true) then return sim.messages[i] end
  end
end

local function sent(sim, start)
  local out = {}
  for _, m in ipairs(sim.sent) do
    if m.prefix == "HighgroundW" and m.channel == "CHANNEL" and m.message:sub(1, #start) == start then out[#out + 1] = m end
  end
  return out
end

-- The realm/faction channel, joined.
local function joinWorld(sim)
  sim.ns.Peers.ChannelID = function() return CHANNEL end
  sim.ns.Peers.CHANNEL = sim.ns.Peers.CHANNEL or "HighgroundUsersPvP"
  sim:command("nearby watch on")
end

local function world(sim, text, sender, name)
  sim:event("CHAT_MSG_ADDON", "HighgroundW", text, "CHANNEL", sender or "Scout-Realm", "", 0, CHANNEL,
    name or sim.ns.Peers.CHANNEL)
end

for _, case in ipairs({ { "cata", 40402 }, { "retail", 120100 }, { "retail", 16001 } }) do
  local client, build = unpack(case)

  test(build .. ": track from the journal and by command, with the list and limit", function()
    local sim = setup(client, build)
    local T, J = sim.ns.Tracking, sim.ns.EnemyJournal
    plate(sim, "Ganker")
    local w = J.Open()
    w:Refresh()
    local track
    for _, b in ipairs(w.actions) do if b.action.label == "Track" then track = b end end
    assert(track, "the journal has a Track action")
    w.entry = w.items[1]
    track.scripts.OnClick(track)
    assert(T.Get("Ganker-Realm"), "tracked from the journal")
    assert(w.items[1].summary:find("Tracked", 1, true), "the journal shows and finds tracked enemies")
    track.scripts.OnClick(track)
    equal(T.Get("Ganker-Realm"), nil, "Stop tracking")
    sim:command("nearby track ganker")
    assert(T.Get("Ganker-Realm"), "a typed name finds the saved enemy, ignoring case")
    assert(said(sim, "Tracking Ganker"))
    sim.units.target = { name = "Targeted", classID = 8, enemy = true, level = 60 }
    sim:command("nearby track target")
    assert(T.Get("Targeted-Realm") or T.Get("Targeted"), "your target")
    sim:command("nearby untrack Targeted")
    equal(#T.List(), 1)
    for i = 2, T.MAX do T.Set("Other" .. i .. "-Realm", true) end
    local ok, why = T.Set("OneTooMany-Realm", true)
    assert(not ok and why:find(tostring(T.MAX), 1, true), "at most twenty")
    assert(not sim.ns.NearbyHistory.All()["OneTooMany-Realm"], "a refused request creates no journal record")
    T.Set("NotTracked-Realm", false)
    assert(not sim.ns.NearbyHistory.All()["NotTracked-Realm"], "stopping an unknown name cannot cost a journal slot")
    sim:command("nearby tracked")
    assert(said(sim, "Tracked enemies: " .. T.MAX .. "/" .. T.MAX))
    sim:assertHealthy()
  end)

  test(build .. ": invalid targets, ambiguous names and case variants never choose another player", function()
    local sim = setup(client, build)
    local T, H = sim.ns.Tracking, sim.ns.NearbyHistory
    sim:command("nearby track target")
    sim.units.target = sim.units.player
    sim:command("nearby track target")
    sim.units.target = { name = "Vendor" }
    sim.env.UnitIsPlayer = function() return false end
    sim:command("nearby track target")
    sim:command("nearby track Me-Realm")
    sim:command("nearby track -Realm")
    sim:command("nearby track Bob;Someone")
    equal(next(H.All()), nil, "no placeholder, NPC, self or malformed name in the journal")
    assert(said(sim, sim.ns.Locale:Get("tracking.no_target")))
    H.Ensure("Twin-Realm"); H.Ensure("Twin-DistantRealm")
    sim:command("nearby track twin")
    assert(said(sim, sim.ns.Locale:Get("tracking.ambiguous")))
    equal(#T.List(), 0)
    sim:command("nearby track TWIN-distantrealm")
    equal(T.Get("Twin-DistantRealm"), H.All()["Twin-DistantRealm"])
    equal(T.Get("Twin-Realm"), nil)
    sim:command("nearby untrack twin")
    equal(#T.List(), 1, "an ambiguous removal also requires a choice")
    sim:command("nearby untrack twin-DistantRealm")
    sim:command("nearby track bitter plot-otherrealm")
    local h = T.Get("Bitter Plot-OtherRealm")
    H.Seen({ name = "Bitter Plot-OtherRealm", class = "MAGE" }, true)
    equal(h.times, 1)
    equal(H.Get("Bitter Plot-OtherRealm"), h)
    equal(#sim.ns.EnemyJournal.Entries(), 3, "one record even when a realm changes case")
    sim:command("nearby untrack Bitter Plot-OtherRealm")
    equal(#T.List(), 0)
    sim:assertHealthy()
  end)

  test(build .. ": the journal repairs damaged reports and preserves early tracking across scope resolution", function()
    local sim = setup(client, build)
    local T, H = sim.ns.Tracking, sim.ns.NearbyHistory
    local all = H.All()
    local h = { tracked = true, times = 2.5, killedMe = -1, last = math.huge, report = { at = "today" } }
    all["Known-Realm"] = h
    all["Bad-Realm"] = { tracked = "false", times = 0/0, report = { at = sim.now + 600 } }
    all["-"] = { tracked = true }
    T.Changed()
    sim:command("nearby tracked")
    equal(#T.List(), 1)
    equal(h.times + h.killedMe, 0); equal(h.last, nil); equal(h.report, nil)
    local w = sim.ns.EnemyJournal.Open()
    equal(#w.items, 2)
    equal(all["Bad-Realm"].report, nil)
    h.tracked = nil
    sim.ns.Scope.MERGE.enemyHistory(all, { ["Known-"] = { tracked = true, report = {
      at = sim.env.time(), zone = "Hillsbrad", area = {}, by = false }, times = 3 } })
    T.Changed()
    equal(T.Get("Known"), h); equal(h.report.area, nil); equal(h.times, 3)
    all.Known = { tracked = true }; T.Changed()
    sim:command("nearby untrack Known")
    equal(#T.List(), 0, "a legacy variant cannot keep the watch alive")
    sim:assertHealthy()
  end)

  test(build .. ": the journal filters tracked and bounty enemies and never deletes them", function()
    local sim = setup(client, build)
    local T, J, B, H = sim.ns.Tracking, sim.ns.EnemyJournal, sim.ns.Bounty, sim.ns.NearbyHistory
    local function click(button) button.scripts.OnClick(button) end
    local function keys(w)
      local out = {}
      for i, e in ipairs(w.items) do out[i] = e.key end
      table.sort(out)
      return table.concat(out, ",")
    end
    for i, name in ipairs({ "Ganker", "Wanted", "Plain" }) do plate(sim, name, "nameplate" .. i) end
    assert(T.Set("Ganker-Realm", true))
    assert(B.Add("Wanted-Realm", 100))
    sim:command("journal tracked")
    local w = J.win
    assert(w:IsVisible(), "/hg journal tracked opens the journal")
    equal(w.filter:GetValue(), "tracked"); equal(keys(w), "Ganker-Realm")
    sim:command("journal bounty"); equal(keys(w), "Wanted-Realm", "/hg journal bounty")
    click(w.filter.byKey.all); equal(keys(w), "Ganker-Realm,Plain-Realm,Wanted-Realm", "the All choice")
    click(w.filter.byKey.tracked); equal(keys(w), "Ganker-Realm", "the Tracked choice")
    click(w.routeBack); equal(w.filter:GetValue(), "all", "Back returns to the previous filter")
    click(w.routeForward); equal(w.filter:GetValue(), "tracked")
    local delete
    for _, b in ipairs(w.actions) do if b.action.label == "Delete entry" then delete = b end end
    click(delete)
    assert(H.All()["Ganker-Realm"], "a tracked enemy is never deleted")
    assert(w.status:GetText():find("Ganker is tracked", 1, true), "Delete says why: " .. w.status:GetText())
    click(w.filter.byKey.bounty); click(delete)
    assert(H.All()["Wanted-Realm"], "a bounty target is never deleted")
    assert(w.status:GetText():find("Wanted has a bounty", 1, true), "Delete says why: " .. w.status:GetText())
    assert(B.Add("Plain-Realm", 50)); sim:advance(1.1)
    equal(keys(w), "Plain-Realm,Wanted-Realm", "a new bounty joins the open filter within a second")
    assert(T.Set("Ganker-Realm", false))
    sim:command("journal tracked"); equal(#w.items, 0)
    assert(w.detail:GetText():find("No tracked enemies", 1, true), "an empty filter says how to fill it")
    sim:command("journal"); equal(w.filter:GetValue(), "all", "/hg journal shows everyone")
    sim:command("journal later"); assert(said(sim, "Usage: /hg journal [all|tracked|bounty]"))
    w:Hide()
    sim.ns.Options.OpenCommand(sim.ns.CommandCatalog.byId["nearby tracked"])
    assert(w:IsVisible() and w.filter:GetValue() == "tracked", "the tracked list's control opens the Tracked filter")
    sim:assertHealthy()
  end)

  test(build .. ": alerts say where a tracked enemy is, once per zone and gap, never when muted", function()
    local sim = setup(client, build)
    local T, H = sim.ns.Tracking, sim.ns.NearbyHistory
    sim:command("nearby track Bob")
    plate(sim, "Bob")
    assert(said(sim, "Tracked enemy near you: Bob · Hillsbrad Foothills (Tarren Mill)"), "your own sighting")
    local sounds = #sim.sounds
    assert(sounds > 0, "the tracked enemy cue plays")
    sim.units.nameplate1 = nil
    sim:event("NAME_PLATE_UNIT_REMOVED", "nameplate1")
    sim:advance(5)
    sim:event("CHAT_MSG_ADDON", "HighgroundW", "1:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,4000,4000,60,1,", "PARTY", "Ally-Realm")
    sim:advance(0.2)
    equal(#sim.sounds, sounds, "the same zone within two minutes stays quiet")
    sim:event("CHAT_MSG_ADDON", "HighgroundW", "1:" .. ARATHI .. ":Bob-Realm,ROGUE,60,4000,4000,60,0,", "GUILD", "Officer-Realm")
    sim:advance(0.2)
    assert(said(sim, "seen by Officer (guild)"), "another zone alerts again with who saw it")
    local h = T.Get("Bob-Realm")
    equal(h.report.by, "Officer-Realm"); equal(h.report.via, "guild")
    H.SetMuted(h, true)
    sim:advance(200)
    local count = #sim.messages
    sim:event("CHAT_MSG_ADDON", "HighgroundW", "1:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,4000,4000,60,0,", "PARTY", "Ally-Realm")
    sim:advance(0.2)
    equal(#sim.messages, count, "muted enemies stay quiet")
    sim:command("nearby tracking off")
    H.SetMuted(h, false)
    sim:advance(200)
    count = #sim.messages
    plate(sim, "Bob", "nameplate2")
    for i = count + 1, #sim.messages do
      assert(not sim.messages[i]:find("Tracked", 1, true), "the switch turns tracking alerts off")
    end
    sim:assertHealthy()
  end)

  test(build .. ": tracked shared sightings remain map-only and pinned apart", function()
    local sim = setup(client, build)
    local N, W = sim.ns.Nearby, sim.ns.WorldMap
    sim:command("nearby track Bob")
    sim:event("CHAT_MSG_ADDON", "HighgroundW", "1:" .. ARATHI .. ":Bob-Realm,ROGUE,60,2000,2000,60,0,;Other-Realm,MAGE,60,2000,2000,60,0,", "GUILD", "Officer-Realm")
    N.Update()
    local row
    for _, r in ipairs(N.rows) do if r:IsShown() and r.who == "Bob" then row = r end end
    equal(row, nil, "tracking does not bypass the personal encounter requirement")
    for _, r in ipairs(N.rows) do assert(not (r:IsShown() and r.who == "Other"), "untracked enemies of other zones stay off the list") end
    local pins = W.Pins(ARATHI)
    local tracked, others = nil, 0
    for _, p in ipairs(pins) do
      if p.sortKey == "tracked:Bob" then tracked = p elseif p.sortKey then others = others + 1 end
    end
    assert(tracked and tracked.mark and tracked.label == "Bob", "a marked, named pin")
    equal(others, 1, "not grouped with the enemy beside it")
    sim:assertHealthy()
  end)

  if client ~= "cata" then
    local function fill(sim)
      for i = 1, 20 do assert(sim.ns.Tracking.Set("Long Surname" .. i .. "-DistantRealm", true)) end
    end

    test(build .. ": watching sends the entire list, retrying just the refused page", function()
      local sim = setup(client, build)
      joinWorld(sim)
      sim:advance(2)
      local send, calls, refused, retried = sim.ns.Comms.Send, 0
      sim.ns.Comms.Send = function(prefix, text, ...)
        if text:sub(1, 3) == "1T:" then
          calls = calls + 1
          if calls == 2 then refused = text; return false end
          if calls == 3 then retried = text end
        end
        return send(prefix, text, ...)
      end
      fill(sim)
      sim:advance(2)
      equal(#sent(sim, "1T:"), 1, "a new watch after an empty list is sent promptly")
      sim:advance(19)
      local seen = {}
      for _, m in ipairs(sent(sim, "1T:")) do
        assert(#m.message <= 250)
        for name in m.message:sub(4):gmatch("[^;]+") do
          assert(not seen[name], "a sent page was repeated")
          seen[name] = true
        end
      end
      assert(refused and refused == retried, "a refused page is retried intact")
      for _, item in ipairs(sim.ns.Tracking.List()) do assert(seen[item.key], "missed " .. item.key) end
      equal(sim.ns.Tracking.stats.asked, calls - 1)
      sim:assertHealthy()
    end)

    test(build .. ": changes, opt-out and instances cancel unsent requests", function()
      local sim = setup(client, build)
      joinWorld(sim); fill(sim)
      sim:advance(1.5)
      local page = sent(sim, "1T:")[1]
      local remove = "Long Surname9-DistantRealm"
      assert(page and not page.message:find(remove, 1, true))
      assert(sim.ns.Tracking.Set(remove, false))
      sim:advance(6)
      sim:command("nearby watch off")
      local n = #sent(sim, "1T:")
      assert(n > 1, "a changed list is announced after seconds")
      sim:advance(20)
      equal(#sent(sim, "1T:"), n, "no remaining pages after opt-out")
      sim:command("nearby watch on"); sim:advance(1.5)
      equal(#sent(sim, "1T:"), n + 1, "re-enable starts a fresh request")
      sim:join(); sim:advance(15)
      equal(#sent(sim, "1T:"), n + 1)
      for _, m in ipairs(sent(sim, "1T:")) do assert(not m.message:find(remove, 1, true)) end
      sim:assertHealthy()
    end)

    test(build .. ": ignore invalid reports and preserve newer saved sightings", function()
      local sim = setup(client, build)
      local T = sim.ns.Tracking
      joinWorld(sim); sim:command("nearby track Bob")
      world(sim, "1T:bob-realm")
      for _, bad in ipairs({ "Bob-Realm,ROGUE,1234,5,6", "Bob-Realm,ROGUE,60,2,20",
        "Bob-Realm,ROGUE,60,-1,2", "Bob,ROGUE,60,1,1" }) do
        world(sim, "1R:" .. HILLSBRAD .. ":" .. bad .. ",0,Unknown")
      end
      equal(T.stats.heard, 0)
      sim.area = string.rep("é", 160)
      plate(sim, "Bob")
      local m = sent(sim, "1R:")[1].message
      assert(#m <= 250 and m:match("é$"), "reports keep whole characters")
      local h = T.Get("Bob")
      local latest = h.report
      sim.ns.Nearby.seen.Bob = nil
      world(sim, "1R:" .. ARATHI .. ":Bob-Realm,ROGUE,60,5,5,30,Old")
      equal(sim.ns.Nearby.seen.Bob, nil, "no stale pin after reload")
      equal(h.report, latest); equal(h.report.area, sim.area)
      sim:assertHealthy()
    end)

    test(build .. ": watching with everyone asks, answers and reads reports in the world channel only", function()
      local sim = setup(client, build)
      local T, N = sim.ns.Tracking, sim.ns.Nearby
      sim:command("nearby track Bob")
      sim:advance(2)
      assert(sim.ns.Core.O("nearbyTrackWorld"), "on by default")
      equal(#sent(sim, "1T:"), 0, "nothing tells others whom you track before the users channel is joined")
      joinWorld(sim)
      sim:advance(2)
      local asks = sent(sim, "1T:")
      equal(#asks, 1); equal(asks[1].message, "1T:Bob-Realm"); equal(asks[1].target, CHANNEL)
      -- Someone asks for Evil; you see Evil: one rough report.
      world(sim, "1T:Evil-Realm;Me-Realm")
      plate(sim, "Evil")
      local reports = sent(sim, "1R:")
      equal(#reports, 1)
      equal(reports[1].message, "1R:" .. HILLSBRAD .. ":Evil-Realm,ROGUE,60,10,8,0,Tarren Mill", "a grid cell and the sub-zone")
      plate(sim, "Evil", "nameplate2")
      equal(#sent(sim, "1R:"), 1, "one report a minute")
      -- A report of yours.
      world(sim, "1R:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,3,4,10,Southshore")
      sim:advance(0.2)
      assert(said(sim, "Tracked: Bob · around Hillsbrad Foothills (Southshore) · reported by Scout"))
      local e = N.seen.Bob
      equal(e.via, "world"); equal(e.x, 3.5 / 20); equal(e.y, 4.5 / 20)
      world(sim, "1R:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,8,7,30,Old location")
      equal(T.Get("Bob-Realm").report.area, "Southshore", "a delayed report cannot replace the newer tracked sighting")
      -- Another channel, your own messages and watch off: ignored.
      local count = #sim.messages
      world(sim, "1R:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,3,4,0,Elsewhere", "Scout-Realm", "Trade")
      world(sim, "1R:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,3,4,0,Elsewhere", "Me-Realm")
      sim:advance(200)
      equal(#sim.messages, count, "another channel and your own messages are ignored")
      sim:command("nearby watch off")
      count = #sim.messages
      world(sim, "1R:" .. HILLSBRAD .. ":Bob-Realm,ROGUE,60,3,4,0,Elsewhere")
      sim:advance(0.2)
      equal(#sim.messages, count, "nothing is read with watching off")
      equal(T.Get("Bob-Realm").report.area, "Southshore")
      sim:advance(700)
      equal(#sent(sim, "1T:"), 1, "no requests while watching is off")
      sim:assertHealthy()
    end)
  end
end

t.finish("Tracked enemies: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
