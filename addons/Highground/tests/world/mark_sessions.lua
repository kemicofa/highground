-- Interactive map marks and the messages exchanged across clients.
local t, setup, sent, receive, pins, HILLSBRAD, CONTINENT = ...
local test, equal = t.test, t.equal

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
