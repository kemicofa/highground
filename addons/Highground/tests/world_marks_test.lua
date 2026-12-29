-- Map marks (world/Marks.lua) and World PvP calls (world/Calls.lua).
local t = dofile("../../tools/harness.lua")("map marks and calls")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local test = t.test
local equal = t.equal

local HILLSBRAD, ARATHI, CONTINENT = 1424, 1417, 1415

local function setup(client, build, configure)
  return new(client, nil, function(s, env)
    env.GetBuildInfo = function() return "x", "1", "Nov 18 2026", build end
    env.IsInGuild = function() return true end
    env.IsInGroup = function(category)
      if category ~= nil and category == env.LE_PARTY_CATEGORY_INSTANCE then return s.inBG end
      return s.grouped or s.inBG
    end
    env.IsAltKeyDown = function() return true end
    s.mapID, s.mapName, s.area = HILLSBRAD, "Hillsbrad Foothills", "Tarren Mill"
    s.units.player.position = { x = 0.5, y = 0.4 }
    s.grouped = true
    if configure then configure(s, env) end
  end)
end

local function sent(sim, channel, start)
  local out = {}
  for _, m in ipairs(sim.sent) do
    if m.prefix == "HighgroundW" and m.channel == channel and m.message:sub(1, #start) == start then out[#out + 1] = m end
  end
  return out
end

local function said(sim, text, from)
  for i = (from or 0) + 1, #sim.messages do
    if sim.messages[i]:find(text, 1, true) then return sim.messages[i] end
  end
end

local function receive(sim, text, channel, sender)
  sim:event("CHAT_MSG_ADDON", "HighgroundW", text, channel or "GUILD", sender or "Officer-Realm")
  sim:advance(0.2)
end

local function pins(sim, mapID, kind)
  local out = {}
  for _, p in ipairs(sim.ns.WorldMarks.Pins(mapID)) do
    if not kind or p.sortKey:find(":" .. kind .. ":", 1, true) then out[#out + 1] = p end
  end
  return out
end

test("practice map actions never send marks or clear live ones", function()
  local sim = setup("forever", 16001)
  local marks = sim.ns.WorldMarks
  local original = assert(marks.Here("help"))
  local before = #sent(sim, "PARTY", "1M:")
  sim:command("nearby test")
  assert(marks.Choose(HILLSBRAD, 0.3, 0.7))
  local button = marks.chooser.buttons[2]
  button.scripts.OnClick(button)
  equal(#sent(sim, "PARTY", "1M:"), before, "practice is local")
  equal(#pins(sim, HILLSBRAD, "ganker"), 1, "practice mark is visible")
  sim:command("nearby mark clear")
  equal(#pins(sim, HILLSBRAD, "ganker"), 0, "practice mark cleared")
  sim:command("nearby test")
  equal(marks.own[original.id], original, "live mark restored")
  equal(#sent(sim, "PARTY", "1M:"), before, "no live cancellation")
  sim:assertHealthy()
end)

test("a sixth mark retires the oldest and a delayed second copy cannot revive it", function()
  local sim, peer = setup("forever", 16001), setup("forever", 16001)
  local M = sim.ns.WorldMarks
  local first = assert(M.Here("enemies"))
  for i = 1, 5 do assert(M.Place("help", HILLSBRAD, i / 10, 0.6)) end
  assert(not M.own[first.id], "oldest even for clicks in the same frame")
  local packets = sent(sim, "PARTY", "1M:")
  equal(#packets, 7, "six marks and one retirement")
  equal(packets[6].message, "1M:1424:" .. first.id .. ",X", "withdraw before announcing the next mark")
  for _, p in ipairs(packets) do receive(peer, p.message, "PARTY") end
  receive(peer, packets[1].message, "GUILD")
  equal(#pins(peer, HILLSBRAD, "enemies"), 0, "delayed guild copy")
  equal(#pins(peer, HILLSBRAD, "help"), 5, "same five marks on the other client")
  equal(peer.ns.WorldCalls.stats.mark, 6, "only new marks call")
  peer:assertHealthy()
  sim:assertHealthy()
end)

test("the local lifetime wins before alerts and a duplicate cannot renew a mark", function()
  local sim = setup("cata", 40402)
  local calls = sim.ns.WorldCalls
  for _, packet in ipairs({ "1M:1424:1,help,1,1,300,600,", "1M:1424:2,help,1,1,899,900,",
      "1M:1424:3,help,0,0,0,300,", "1M:1424:4,help,1,1,10,10," }) do
    receive(sim, packet)
  end
  equal(calls.stats.mark, 0, "no expired or invisible calls")
  local spot = "1M:1424:5,help,3000,3500,295,900,Test"
  receive(sim, spot)
  local pin = pins(sim, HILLSBRAD)[1]
  assert(pin and pin.marks[1].ttl == 300)
  local lines = {}
  sim:advance(1)
  pin.tooltip({ AddLine = function(_, text) lines[#lines + 1] = text end }, pin)
  assert(lines[2]:find("Test", 1, true) and lines[2]:find("3s", 1, true), lines[2])
  receive(sim, "1M:1417:5,X")
  equal(#pins(sim, HILLSBRAD), 1, "wrong map cannot clear this pin")
  receive(sim, spot, "PARTY")
  equal(calls.stats.mark, 1, "same sender, same mark, second channel")
  sim:advance(3.5)
  equal(#pins(sim, HILLSBRAD), 0, "elapsed despite the repeated message")
  sim:assertHealthy()
end)

test("retry only a throttled channel and withdraw accepted marks after lockdown", function()
  local sim = setup("retail", 120100)
  local api, marks = sim.env.C_ChatInfo, sim.ns.WorldMarks
  local send, failed = api.SendAddonMessage
  api.SendAddonMessage = function(prefix, message, channel, ...)
    if channel == "GUILD" and message:find("^1M:") and not failed then failed = true; return 3 end
    return send(prefix, message, channel, ...)
  end
  local mark = assert(marks.Here("help"))
  equal(#sent(sim, "PARTY", "1M:"), 1, "group accepted")
  equal(#sent(sim, "GUILD", "1M:"), 0, "guild throttled")
  sim:advance(7)
  equal(#sent(sim, "PARTY", "1M:"), 1, "do not duplicate the group send")
  equal(#sent(sim, "GUILD", "1M:"), 1, "guild retried")
  api.InChatMessagingLockdown = function() return true end
  sim:command("nearby mark clear")
  equal(next(marks.own), nil, "local removal during lockdown")
  sim:advance(2)
  local prefix = "1M:1424:" .. mark.id .. ",X"
  equal(#sent(sim, "GUILD", prefix), 0, "no transmission in lockdown")
  sim:command("nearby share guild off")
  api.InChatMessagingLockdown = function() return false end
  sim:advance(3)
  equal(#sent(sim, "PARTY", prefix), 1, "removal delivered when permitted")
  equal(#sent(sim, "GUILD", prefix), 0, "opt-out respected")
  sim:assertHealthy()
end)

test("pause repeats in instances and previews and do not expose an unsent position", function()
  local sim = setup("forever", 16001)
  local M = sim.ns.WorldMarks
  assert(M.Here("help"))
  sim.inBG = true; sim:event("PLAYER_ENTERING_WORLD")
  sim:advance(122)
  equal(#sent(sim, "GUILD", "1M:"), 1, "no broadcasts during instances")
  assert(not M.Choose(HILLSBRAD, 0.3, 0.2))
  sim.inBG = false; sim:event("PLAYER_ENTERING_WORLD")
  sim:command("nearby test")
  sim:advance(6)
  equal(#sent(sim, "GUILD", "1M:"), 1, "preview sends nothing")
  sim:command("nearby test")
  sim:advance(2)
  equal(#sent(sim, "GUILD", "1M:"), 2, "resume the live mark")
  sim:command("nearby mark clear")
  local api = sim.env.C_ChatInfo
  api.InChatMessagingLockdown = function() return true end
  assert(M.Here("ganker"))
  M.Clear()
  api.InChatMessagingLockdown = function() return false end
  sim:advance(5)
  equal(#sent(sim, "GUILD", "1M:"), 3, "never announce a discarded mark")
  sim:assertHealthy()
end)

test("coordinates, label boundaries and stale chooser clicks", function()
  local sim = setup("forever", 16001)
  local M = sim.ns.WorldMarks
  for _, bad in ipairs({ -1, 0 / 0, 1.1, "bad", false }) do
    assert(not M.Choose(HILLSBRAD, bad, 0.2))
    assert(not M.Place("help", HILLSBRAD, 0.2, bad))
  end
  assert(M.Place("ganker", HILLSBRAD, 0.00001, 0.99999, string.rep("细", 100)))
  local message = sent(sim, "PARTY", "1M:")[1].message
  assert(#message <= 250 and message:find("ganker,1,9999,", 1, true))
  local text = message:match("([^,]+)$")
  equal(text, string.rep("细", math.floor(#text / 3)), "complete UTF-8 characters")
  sim:command("nearby test")
  assert(M.Choose(HILLSBRAD, 0.4, 0.3))
  local f = M.chooser
  sim:command("nearby test")
  assert(not f:IsVisible())
  f.cancel.scripts.OnClick(f.cancel)
  f.buttons[2].scripts.OnClick(f.buttons[2])
  equal(#sent(sim, "PARTY", "1M:"), 1, "stale buttons cannot touch the live map")
  sim:assertHealthy()
end)

test("map clicks use the zone before the map client navigates to its parent", function()
  for _, mode in ipairs({ "native", "legacy", "registration failure" }) do
    local registrations = 0
    local sim = setup("forever", 16001, function(s, env)
      local map = env.WorldMapFrame
      local scroll = env.CreateFrame("Frame", nil, map)
      map.ScrollContainer = scroll
      function map:GetNormalizedCursorPosition() return self:GetMapID() == HILLSBRAD and 0.3 or 0.8, 0.6 end
      if mode ~= "legacy" then
        function map:AddCanvasClickHandler(handler)
          registrations = registrations + 1
          if mode ~= "native" then error("unavailable") end
          self.handler = handler
        end
      end
      scroll:SetScript("OnMouseUp", function(_, button)
        if not (map.handler and map.handler(map, button, map:GetNormalizedCursorPosition())) then
          map:SetMapID(CONTINENT)
        end
      end)
    end)
    local map, M = sim.env.WorldMapFrame, sim.ns.WorldMarks
    sim:event("ADDON_LOADED", "Blizzard_WorldMap")
    equal(registrations, mode == "legacy" and 0 or 1, "register just once")
    local function press(button, alt)
      sim.env.IsAltKeyDown = function() return alt end
      sim.env.OpenWorldMap(HILLSBRAD)
      sim:runScript(map.ScrollContainer, "OnMouseDown", button)
      sim:runScript(map.ScrollContainer, "OnMouseUp", button)
    end
    press("RightButton", false)
    press("LeftButton", true)
    assert(not M.chooser, "do not consume other clicks")
    press("RightButton", true)
    local f = M.chooser
    assert(f and f:IsVisible(), mode)
    equal(f.mapID, HILLSBRAD, "original map")
    equal(f.x, 0.3, "original position")
    equal(map:GetMapID(), mode == "native" and HILLSBRAD or CONTINENT, "default navigation")
    map:Hide()
    assert(not f:IsVisible())
    sim:command("nearby marks off")
    press("RightButton", true)
    assert(not f:IsVisible(), "disabled marks cannot take the click")
    sim:assertHealthy()
  end
end)

test("preview ownership follows all samples and restored marks survive the key binding", function()
  local sim = setup("retail", 120100)
  local M = sim.ns.WorldMarks
  local original = assert(M.Here("help"))
  for _, command in ipairs({ "test", "bounty test nearby", "nearby test" }) do
    sim:command(command)
    local before = #sent(sim, "GUILD", "1M:")
    sim.env.Highground_WorldMark()
    assert(sim.messages[#sim.messages]:find("PREVIEW", 1, true))
    sim:command("nearby mark ganker")
    equal(#pins(sim, HILLSBRAD, "ganker"), 1, command)
    assert(M.Choose(HILLSBRAD, 0.4, 0.8))
    local clear = M.chooser.cancel
    clear.scripts.OnClick(clear)
    equal(#pins(sim, HILLSBRAD, "ganker"), 0, "menu clears practice marks")
    sim:command("nearby mark ganker")
    sim:command("test stop")
    equal(#pins(sim, HILLSBRAD, "ganker"), 0, "practice stop")
    equal(M.own[original.id], original, "live data survives")
    equal(#sent(sim, "GUILD", "1M:"), before, "practice sends nothing")
  end
  sim:assertHealthy()
end)

test("persistent throttling leaves the other channel on its regular schedule", function()
  local sim = setup("forever", 16001)
  local api, marks = sim.env.C_ChatInfo, sim.ns.WorldMarks
  local send, attempts = api.SendAddonMessage, 0
  api.SendAddonMessage = function(prefix, message, channel, ...)
    if channel == "GUILD" and message:find("^1M:") then attempts = attempts + 1; return 3 end
    return send(prefix, message, channel, ...)
  end
  assert(marks.Here("ganker"))
  sim:advance(122)
  equal(#sent(sim, "PARTY", "1M:"), 2, "repeat still reaches later group members")
  assert(attempts > 1 and attempts <= 26, "only retry a refusal every five seconds")
  marks.Clear()
  api.SendAddonMessage = send
  sim:advance(10)
  equal(#sent(sim, "GUILD", "1M:"), 0, "no removal to an audience that heard nothing")
  sim:assertHealthy()
end)

test("duplicates leave open maps alone and blocked removals drain in bounded batches", function()
  local sim = setup("retail", 120100)
  local ns, api = sim.ns, sim.env.C_ChatInfo
  local M, refreshes = ns.WorldMarks, 0
  ns.MapPins.Refresh = function() refreshes = refreshes + 1 end
  for i = 1, 200 do M.Receive("1M:1424:5,enemies,2300,1600,1,600,", "GUILD", "Friend-Realm") end
  equal(refreshes, 1, "just the first packet repaints")
  local send = api.SendAddonMessage
  api.SendAddonMessage = function(prefix, message, ...)
    if message:find(",X$") then return 3 end
    return send(prefix, message, ...)
  end
  for i = 1, 3 * M.MAX_OWN do assert(M.Here("help")) end
  M.Clear()
  local first = #sent(sim, "PARTY", "1M:")
  api.SendAddonMessage = send
  sim.now = sim.now + 6
  M.Tick()
  equal(#sent(sim, "PARTY", "1M:") - first, M.MAX_OWN, "one batch per tick")
  for i = 1, 4 do sim.now = sim.now + 1; M.Tick() end
  equal(#sent(sim, "PARTY", "1M:") - first, 3 * M.MAX_OWN, "all live withdrawals served exactly once")
  sim:assertHealthy()
end)

for _, case in ipairs({ { "cata", 40402 }, { "retail", 120100 }, { "retail", 16001 } }) do
  local client, build = unpack(case)

  test(build .. ": marks at your position and on a zone map go to group and guild and expire", function()
    local sim = setup(client, build)
    local M = sim.ns.WorldMarks
    sim:command("nearby mark enemies")
    assert(said(sim, "Marked: Enemies here."))
    local party = sent(sim, "PARTY", "1M:")
    equal(#party, 1); equal(#sent(sim, "GUILD", "1M:"), 1)
    local id = party[1].message:match("^1M:1424:(%d+),enemies,5000,4000,0,600,Tarren Mill$")
    assert(id, party[1].message)
    equal(#pins(sim, HILLSBRAD, "enemies"), 1, "your mark is on the map")
    -- A zone map spot, through the chooser.
    assert(M.Choose(HILLSBRAD, 0.3, 0.7))
    local chooser = M.chooser
    assert(chooser:IsShown())
    chooser.buttons[3].scripts.OnClick(chooser.buttons[3])
    assert(not chooser:IsShown())
    local help = pins(sim, HILLSBRAD, "help")
    equal(#help, 1); equal(help[1].x, 0.3); equal(help[1].y, 0.7)
    -- Continent maps can't take marks.
    local info = sim.env.C_Map.GetMapInfo
    sim.env.C_Map.GetMapInfo = function(mapID) if mapID == CONTINENT then return { mapType = 2 } end return info(mapID) end
    local ok, why = M.Choose(CONTINENT, 0.5, 0.5)
    assert(not ok and why:find("zone map", 1, true))
    -- Sent again for latecomers, gone after their time.
    sim:advance(121)
    equal(#sent(sim, "PARTY", "1M:"), 4, "both marks sent again after two minutes")
    sim:advance(200)
    equal(#pins(sim, HILLSBRAD, "help"), 0, "help marks last five minutes")
    equal(#pins(sim, HILLSBRAD, "enemies"), 1)
    sim:command("nearby mark clear")
    assert(said(sim, "Map marks cleared: 1."))
    equal(#sent(sim, "PARTY", "1M:1424:" .. id .. ",X"), 1, "removal is shared")
    equal(#pins(sim, HILLSBRAD), 0)
    sim:assertHealthy()
  end)

  test(build .. ": received marks pin, call in your zone, merge and can be removed", function()
    local sim = setup(client, build)
    local start = #sim.messages
    receive(sim, "1M:1424:12,enemies,4700,4300,30,600,Southshore")
    assert(said(sim, "Enemies here · Hillsbrad Foothills (Southshore) · marked by Officer", start), "a call in your zone")
    receive(sim, "1M:1424:3,enemies,4710,4310,10,600,", "PARTY", "Ally-Realm")
    local p = pins(sim, HILLSBRAD, "enemies")
    equal(#p, 1, "close marks of one type share a pin")
    equal(p[1].label, "Enemies here ×2")
    start = #sim.messages
    receive(sim, "1M:1417:4,ganker,1000,1000,0,900,")
    assert(not said(sim, "Ganker ·", start), "another zone's mark is only pinned")
    equal(#pins(sim, ARATHI, "ganker"), 1)
    receive(sim, "1M:1424:12,X")
    equal(pins(sim, HILLSBRAD, "enemies")[1].label, "Enemies here", "the author removed theirs")
    for _, bad in ipairs({ "1M:1424:5,boss,1,1,0,600,", "1M:1424:6,help,20000,1,0,600,", "1M:1424:7,help,1,1,900,600,", "1M:x:8,help,1,1,0,600," }) do
      receive(sim, bad)
    end
    equal(#pins(sim, HILLSBRAD, "help"), 0, "invalid marks are ignored")
    receive(sim, "1M:1424:9,help,1,1,0,600,", "PARTY", "Me-Realm")
    equal(#pins(sim, HILLSBRAD, "help"), 0, "your own messages are ignored")
    sim:command("nearby marks off")
    equal(#pins(sim, HILLSBRAD), 0, "the switch hides marks")
    receive(sim, "1M:1424:10,help,4000,4000,0,300,")
    sim:command("nearby marks on")
    equal(#pins(sim, HILLSBRAD, "help"), 0, "and reads none")
    sim:assertHealthy()
  end)

  test(build .. ": map visibility does not lock the mark sharing preference", function()
    local sim = setup(client, build)
    local C, O, M = sim.ns.Core, sim.ns.Options, sim.ns.WorldMarks
    sim.ns.Hub.Open("nearby")
    local toggle
    for _, box in ipairs(O.featureBoxes) do if box.key == "nearbyMarks" then toggle = box end end
    assert(toggle and toggle:IsEnabled())
    sim:command("nearby map off")
    assert(toggle:IsEnabled(), "marks stay configurable when the map is hidden")
    sim:command("nearby mark enemies")
    equal(#sent(sim, "PARTY", "1M:"), 1, "the mark still reaches teammates")
    equal(#pins(sim, HILLSBRAD), 0, "map visibility still controls rendering")
    toggle.scripts.OnClick(toggle)
    equal(C.db.nearbyMarks, false, "the visible switch saves the setting")
    local mark = M.Here("help")
    equal(mark, nil, "disabled marks cannot be placed")
    sim:command("nearby marks on")
    assert(toggle:GetChecked(), "the command refreshes the same control")
    sim:command("nearby map on")
    equal(#pins(sim, HILLSBRAD), 1, "showing the map restores the retained mark")
    sim:assertHealthy()
  end)

  test(build .. ": known gankers and gathering enemy raids are World PvP calls", function()
    local sim = setup(client, build)
    local N, H = sim.ns.Nearby, sim.ns.NearbyHistory
    N.Note("Ganker-Realm", "ROGUE", 60)
    H.Get("Ganker-Realm").killedMe = 3
    sim:advance(400)
    local start = #sim.messages
    receive(sim, "1:1424:Ganker-Realm,ROGUE,60,4000,4000,60,0,", "PARTY", "Ally-Realm")
    assert(said(sim, "Known ganker: Ganker (your deaths to them: 3) · seen by Ally", start))
    start = #sim.messages
    receive(sim, "1:1424:Ganker-Realm,ROGUE,60,4100,4000,60,0,", "GUILD", "Officer-Realm")
    assert(not said(sim, "Known ganker", start), "five minutes between calls for one enemy")
    H.Get("Ganker-Realm").killedMe = 2
    sim:advance(400)
    start = #sim.messages
    receive(sim, "1:1424:Ganker-Realm,ROGUE,60,4000,4000,60,0,", "PARTY", "Ally-Realm")
    assert(not said(sim, "Known ganker", start), "below the setting")
    -- Eight enemies close together within a minute.
    local batch = {}
    for i = 1, 8 do batch[i] = string.format("Raider%d-Realm,WARRIOR,60,%d,%d,60,1,", i, 6000 + i * 20, 6000 + i * 15) end
    start = #sim.messages
    receive(sim, "1:1424:" .. table.concat(batch, ";", 1, 4), "RAID", "Ally-Realm")
    receive(sim, "1:1424:" .. table.concat(batch, ";", 5, 8), "RAID", "Other-Realm")
    sim:advance(6)
    assert(said(sim, "Enemy raid in Hillsbrad Foothills: enemies seen together: 8", start))
    start = #sim.messages
    sim:advance(30)
    assert(not said(sim, "Enemy raid", start), "one call per raid every five minutes")
    sim:command("nearby calls off")
    sim:advance(400)
    receive(sim, "1M:1424:2,help,4000,4000,0,300,")
    assert(not said(sim, "Help needed", start), "the switch silences calls")
    sim:assertHealthy()
  end)

  test(build .. ": the preview pins sample marks; the key binding marks your position", function()
    local sim = setup(client, build)
    sim.grouped = false
    sim:command("nearby test")
    local p = pins(sim, HILLSBRAD, "enemies")
    equal(#p, 1); equal(p[1].label, "Enemies here ×2")
    assert(math.abs(p[1].x - 0.52) < 0.01 and math.abs(p[1].y - 0.43) < 0.01, "around you: " .. p[1].x .. "," .. p[1].y)
    equal(#pins(sim, HILLSBRAD, "help"), 1)
    equal(#pins(sim, ARATHI), 0, "not on another zone's map")
    sim:command("nearby test")
    equal(#pins(sim, HILLSBRAD), 0)
    sim.env.Highground_WorldMark()
    equal(#pins(sim, HILLSBRAD, "enemies"), 1)
    assert(sim.env.BINDING_NAME_HIGHGROUND_WORLD_MARK, "the binding has a name")
    sim.inBG = true
    sim:event("PLAYER_ENTERING_WORLD")
    local start = #sim.messages
    sim:command("nearby mark help")
    assert(said(sim, "open world", start), "no marks inside instances")
    sim:assertHealthy()
  end)

  if client ~= "cata" then
    test(build .. ": marks reach everyone only with the opt-in", function()
      local sim = setup(client, build)
      sim.ns.Peers.ChannelID = function() return 7 end
      sim.ns.Peers.CHANNEL = sim.ns.Peers.CHANNEL or "HighgroundUsersPvP"
      sim:command("nearby mark ganker")
      equal(#sent(sim, "CHANNEL", "1M:"), 0, "off by default")
      sim:command("nearby marks world on")
      sim:command("nearby mark help")
      equal(#sent(sim, "CHANNEL", "1M:"), 1)
      sim:event("CHAT_MSG_ADDON", "HighgroundW", "1M:1424:2,enemies,4000,4000,0,600,", "CHANNEL", "Scout-Realm", "", 0, 7, sim.ns.Peers.CHANNEL)
      equal(#pins(sim, HILLSBRAD, "enemies"), 1, "everyone's marks with the opt-in")
      sim:event("CHAT_MSG_ADDON", "HighgroundW", "1M:1424:3,ganker,2000,2000,0,600,", "CHANNEL", "Scout-Realm", "", 0, 7, "Trade")
      equal(#pins(sim, HILLSBRAD, "ganker"), 1, "not from another channel (only yours)")
      sim:assertHealthy()
    end)
  end
end

t.finish("Map marks and calls: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
