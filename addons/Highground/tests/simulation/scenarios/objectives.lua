local test, new, equal = ...

for _, case in ipairs({ { "cata", 65 }, { "retail", 60 }, { "retail", 30, true } }) do
  test(case[1] .. (case[3] and " Blitz" or " standard") .. " node assault reaches timer window and map", function()
    local sim = new(case[1])
    sim.blitz = case[3]
    sim:join()
    sim:poi(36) -- neutral
    sim:poi(37) -- Alliance assault
    local node = sim.ns.Timers.nodes.Stables
    equal(node.capEnd - sim.now, case[2], "client-specific capture duration")
    sim:advance(0.5)
    assert(sim.env.HighgroundBasesFrame:IsShown(), "capture window visible")
    local pin
    for _, item in ipairs(sim.env.WorldMapFrame.pins) do
      if item.x == 0.2 and item.item.tooltip then
        local lines = {}
        item.item.tooltip({ AddLine = function(_, line) lines[#lines + 1] = line end }, item.item)
        if table.concat(lines, " "):find("Stables", 1, true) then pin = item end
      end
    end
    assert(pin, "capture reaches actual map pin provider")
    sim:advance(case[2])
    sim:poi(38) -- Alliance owns the node
    equal(node.owner, "A", "ownership follows POI")
    equal(node.capEnd, nil, "capture clock clears")
    if case[3] then
      sim:advance(46)
      equal(node.owner, nil, "Blitz hold expires")
    end
  end)
end

test("flag chat drives carrier rows, macros, stack clock and match reset", function()
  local sim = new("cata")
  sim:enemy("Carrier")
  sim:join(1460, 489, "Warsong Gulch")
  sim:setCombat(true)
  sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Carrier!")
  sim:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "The Horde flag was picked up by Me!")
  sim:advance(0.5)
  equal(sim:entry("Carrier").carrier, true, "core identifies carrier")
  equal(sim.env.HighgroundFlagRow2.name.text, "Carrier", "flag window identifies carrier")
  assert(sim.env.HighgroundFlagRow2.attrs.macrotext1:find("@arena1,harm", 1, true), "combat-safe arena macro already exists")
  assert(not sim.env.HighgroundFlagRow2.attrs.macrotext1:find("[nocombat] Carrier-Realm", 1, true), "named fallback defers")
  equal(sim.ns.FlagStacks(), nil, "no premature stacks")
  sim:setCombat(false)
  assert(sim.env.HighgroundFlagRow2.attrs.macrotext1:find("[nocombat] Carrier-Realm", 1, true))
  sim:advance(181)
  equal(sim.ns.FlagStacks(), 1, "Cata first stack after three minutes")
  sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "Carrier captured the Alliance flag!")
  sim:advance(0.5)
  equal(sim.ns.FlagStacks(), nil, "capture resets assault clock")
  equal(sim:entry("Carrier").carrier, false, "core clears carrier")
  equal(sim.env.HighgroundFlagRow2.name.text, "No carrier seen", "window clears carrier")
  sim:leave()
  sim:join(1460, 489, "Warsong Gulch")
  equal(sim.ns.FlagStacks(), nil, "same-map rematch starts clean")
end)

-- Forever messages can name players by first name alone. A first name both
-- teams use names no one for sure; a unique one still finds its player.
test("WoW Forever first names shared across teams claim no one", function()
  local sim = new("forever", nil, function(s)
    s.regionalNames = true
    s.units.player.name, s.scores[1].name = "Me Myself", "Me Myself-Realm"
  end)
  equal(sim.ns.GAME, "forever", "Forever uses the two-part name rules")
  local C = sim.ns.Core
  sim.raid, sim.members = true, 2
  sim.units.raid1 = { name = "Ally Person", classID = 1 }
  sim:enemy("Ally Rival")
  sim:enemy("Solo Rival")
  sim:join()
  equal(C.IsMe("Me"), true, "your first name is you while no enemy shares it")
  equal(C.EnemyByChatName("Solo"), sim:entry("Solo Rival"), "a first name only one enemy has")
  equal(C.EnemyByChatName("Ally"), nil, "a teammate also called Ally: not the enemy for sure")
  sim:enemy("Me Rival")
  sim:advance(2.5)
  equal(C.IsMe("Me"), false, "an enemy also called Me: not you for sure")
  equal(C.IsMe("Me Myself"), true, "your full name is always you")
  equal(C.EnemyByChatName("Me Rival"), sim:entry("Me Rival"), "a full name finds the enemy")
  -- A rogue's sap call matches the carrier the way chat named them.
  C.me.class, C.currentBG = "ROGUE", { id = "warsong_gulch" }
  sim.ns.LastEnemyCarrier = function() return "Solo" end
  equal(C.SapReason(sim:entry("Solo Rival")), "FC", "the carrier by first name")
end)

for _, game in ipairs({ "cata", "retail", "forever" }) do
  for _, down in ipairs({ true, false }) do
    test(game .. " carrier actions on key " .. (down and "down" or "up") .. " follow a combat handoff", function()
      local sim = new(game)
      sim.useOnKeyDown, sim.regionalNames = down, game == "forever"
      sim.raid, sim.members = true, 2
      local buddy = { name = "Buddy", classID = 5 }
      sim.units.raid1 = buddy
      local firstName = game == "forever" and "First Runner" or "First"
      local first, second = sim:enemy(firstName), sim:enemy("Second", { classID = 1 })
      sim:join(1460, 489, "Warsong Gulch")
      local F = sim.ns.Flags
      local ours, theirs = F.frows[1], F.frows[2]
      sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by First!")
      sim:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "The Horde flag was picked up by Buddy!")
      sim:advance(0.5)
      equal(theirs.name.text, firstName, "full name from chat and scoreboard")
      sim:click(theirs)
      equal(sim.units.target, first, "out-of-combat name fallback")
      sim:click(ours, "RightButton")
      equal(sim.units.focus, buddy, "out-of-combat raid focus")
      sim.units.target = buddy
      local binding = theirs.attrs.macrotext1
      sim:setCombat(true)
      sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was dropped by First!")
      sim:advance(0.5)
      sim:click(theirs)
      equal(sim.units.target, buddy, "a locked name never selects a former carrier")
      sim.units.arena1, sim.units.arena4 = buddy, second
      sim:advance(0.5)
      equal(theirs.name.text, "Second", "new carrier replaces old name")
      equal(F.carriers.H.since, nil, "missed pickup has no invented start")
      equal(sim:entry("Second").carrier, true, "same player in rankings")
      equal(theirs.attrs.macrotext1, binding, "no protected writes during combat")
      sim:click(theirs, "RightButton")
      equal(sim.units.focus, second, "focus follows the enemy token")
      equal(sim.units.target, buddy, "focusing leaves target alone")
      sim:click(theirs)
      equal(sim.units.target, second, "target follows the same token")
      sim:click(ours)
      equal(sim.units.target, buddy, "friendly tokens only")
      sim.units.arena4 = first
      sim:advance(0.5)
      equal(theirs.name.text, firstName, "live token handoff with no chat")
      sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was dropped by Second!")
      sim:advance(0.5)
      equal(theirs.name.text, firstName, "late drop from previous holder cannot undo the handoff")
      equal(sim:entry("Second").carrier, false, "former carrier leaves the rankings")
      equal(sim.ns.Core.EnemyByChatName(F.LastEnemyCarrier()), sim:entry(firstName), "sap alert follows the handoff")
      sim:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was dropped by First!")
      sim:advance(1)
      equal(theirs.name.text, "Flag dropped", "stale token cannot undo a drop")
      equal(sim:entry(firstName).carrier, false, "stale token cannot restore carrier priority")
      sim:setCombat(false)
      sim:click(theirs)
      equal(sim.units.target, buddy, "retired arena slots stay inactive after combat")
      sim.units.arena4 = nil
      sim:click(theirs)
      equal(sim.units.target, buddy, "a drop retires the name after combat too")
      sim:leave()
      equal(F.LastEnemyCarrier(), nil, "no alert carried into the next match")
      sim:assertHealthy()
    end)
  end
end

test("flag carrier previews cannot act on a real objective unit", function()
  local s = new("retail")
  local enemy = s:enemy("Vexa")
  s.units.arena2 = enemy
  s:command("bg test")
  local row = s.ns.Flags.frows[2]
  assert(row:IsVisible())
  s:click(row); s:click(row, "RightButton")
  assert(not s.units.target and not s.units.focus, "sample clicks are inert")
  s:command("bg test stop")
  s:join(1460, 489, "Warsong Gulch")
  s:click(row)
  equal(s.units.target, enemy, "live buttons work after preview")
end)

test("carrier names, bars and actions never borrow another realm or the wrong side", function()
  local s = new("cata")
  local localOne = s:enemy("Twins")
  local guest = { name = "Twins", realm = "Other", enemy = true, classID = 5 }
  s.units.focus, s.units.target = localOne, { name = "Twins", realm = "Other" }
  s.scores[3] = { name = "Twins-Other", classToken = "PRIEST", faction = 0 }
  s:join(1460, 489, "Warsong Gulch")
  local F, row = s.ns.Flags, s.ns.Flags.frows[2]
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Twins!")
  s:advance(0.5)
  assert(not row.attrs.macrotext1:find("Twins", 1, true))
  equal(F.CarrierUnit("H", "Twins"), nil, "ambiguous short name")
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Alliance flag was picked up by Twins-Other!")
  s:advance(0.5)
  equal(row.name.text, "Twins-Other", "other realm shown")
  equal(F.CarrierUnit("H", "Twins-Other"), nil, "neither friendly target nor local namesake")
  s.units.target, s.units.mouseover = nil, guest
  equal(F.CarrierUnit("H", "Twins-Other"), "mouseover", "qualified match")
  s:click(row)
  equal(s.units.target, guest, "exact qualified target")
  s.scores[3] = nil
  s:event("UPDATE_BATTLEFIELD_SCORE"); s:advance(1)
  assert(not row.attrs.macrotext1:find("Twins", 1, true), "removed players are no longer targeted")
end)
