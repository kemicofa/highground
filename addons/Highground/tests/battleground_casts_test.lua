-- Run from addons/Highground with luajit tests/battleground_casts_test.lua.
local t = dofile("../../tools/harness.lua")("battleground casts")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("a malformed duration cannot turn an ordinary spell into a capture", function()
  local sim = new("cata", { capSpells = {
    [21651] = { own = true, name = "Opening", secs = 7 },
    [403] = { own = true, name = "Lightning Bolt", secs = "unknown" },
  } })
  local C = sim.ns.Core
  t.equal(C.CaptureSeconds(403), nil, "invalid cast discarded")
  t.equal(C.IsCaptureCast(403, "Lightning Bolt"), false, "combat spell stays a combat spell")
  t.equal(C.CaptureSeconds(21651), 7, "the other learned cast survives")
  sim:command("cap why")
  sim:assertHealthy()
end)

local function playing(client)
  local sim = new(client or "cata", { capSpells = { [21651] = { own = true, name = "Opening", secs = 7 } } })
  sim:enemy("Enemy")
  sim:join()
  return sim, sim.ns.Core
end

local function tell(sim, name, text)
  sim:event("CHAT_MSG_ADDON", "HighgroundC", text, "INSTANCE_CHAT", name)
end

local function sent(sim)
  local out = {}
  for _, p in ipairs(sim.sent) do if p.prefix == "HighgroundC" then out[#out + 1] = p.message end end
  return out
end

local function cast(sim, unit, start, finish, id)
  sim.env.UnitCastingInfo = function(token)
    if token == unit then return "Opening", nil, nil, start * 1000, finish * 1000, false, "cast", false, id or 21651 end
  end
end

t.test("sparse records survive malformed entries and broken recording settings never opt in", function()
  local sim = new("cata", { capSpells = false, capProbeOn = "false",
    capDiag = { true, [8000] = { who = "Buddy", t = "12:04" } },
    capLog = { { t = false, name = "Opening" }, [9000] = { who = "Buddy", sub = "SPELL_CAST_START", name = "Opening", t = "12:05" } },
    capProbe = { {}, [99999] = { t = "12:06", who = "Buddy", rows = { true, [9999] = "last" }, path = false } } })
  local C = sim.ns.Core
  t.equal(C.db.capProbeOn, nil, "recording needs a valid opt-in")
  t.equal(C.db.capLog[1].who, "Buddy", "event compacted")
  t.equal(C.db.capDiag[1].t, "12:04", "assault compacted")
  t.equal(C.db.capProbe[1].rows[1], "last", "probe details recovered")
  t.equal(#C.db.capProbe[1].path, 0, "invalid position history dropped")
  sim:command("cap why")
  sim:assertHealthy()
end)

t.test("two same-named teammates can capture independently on rows and nameplates", function()
  local sim, C = playing()
  sim.members = 3
  for i, realm in ipairs({ "East", "West" }) do
    local token = "nameplate" .. (i + 2)
    sim.units["party" .. i] = { name = "Buddy", realm = realm }
    sim.units[token] = sim.units["party" .. i]
    sim.plates[token] = sim.env.CreateFrame("Frame", nil, sim.env.UIParent)
  end
  tell(sim, "Buddy-East", "1:S,60,70,Mine")
  tell(sim, "Buddy-West", "1:S,40,70,Farm")
  tell(sim, "Buddy", "1:E")
  sim:advance(0.5)
  local rows = C.AllyCaptures()
  t.equal(#rows, 2, "both visible after ambiguous end")
  t.equal(rows[1].name .. " " .. rows[1].node, "Buddy-West Farm", "earlier capture")
  t.equal(rows[2].name .. " " .. rows[2].node, "Buddy-East Mine", "later capture")
  local plates = {}
  for _, b in ipairs(C.capPlates) do if b:IsShown() then plates[b.unit] = b.cap.node end end
  t.equal(plates.nameplate3, "Mine", "east plate")
  t.equal(plates.nameplate4, "Farm", "west plate")
  cast(sim, "party1", sim.now, sim.now + 3)
  sim:advance(0.5)
  rows = C.AllyCaptures()
  t.equal(#rows, 2, "a direct reading replaces only its own estimate")
  t.equal(rows[1].key, "Buddy-East", "direct reading has priority")
  tell(sim, "Buddy-West", "1:E")
  sim:advance(0.5)
  t.equal(#C.AllyCaptures(), 1, "other realm stopped")
  sim:leave()
  t.equal(#C.AllyCaptures(), 0, "no leftover direct capture after leaving")
  sim:assertHealthy()
end)

t.test("a delayed or malformed report cannot overwrite a more recent cast", function()
  local sim, C = playing()
  tell(sim, "Buddy-Realm", "1:S,65,70,Stables")
  for _, message in ipairs({ "1:E,replay", "1:S,0,70,No", "1:S,10,70,Old", "1:S,10,8,No",
    "1:S,0,0,No", "1:S,20,350,No", "1:S,60,65," .. string.rep("a", 250) }) do
    tell(sim, "Buddy-Realm", message)
    t.equal(C.AllyCaptures()[1].node, "Stables", "the current cast survives")
  end
  tell(sim, "Enemy-Realm", "1:S,60,60,Enemy")
  tell(sim, "Me-Realm", "1:S,60,60,Me")
  t.equal(#C.AllyCaptures(), 1, "no opponent or self on friendly shares")
  sim:combatLog("SPELL_CAST_START", "Buddy-Realm", "", 21651)
  t.equal(C.AllyCaptures()[1].node, "Stables", "a log estimate keeps the sender's details")
  sim:combatLog("SPELL_INTERRUPT", "Enemy-Realm", "Buddy-Realm", 1766)
  t.equal(#C.AllyCaptures(), 0, "interrupt stops the correct shared cast")
end)

t.test("probe clearing and fast rematches discard pending observations", function()
  local sim, C = playing()
  sim:command("cap probe")
  sim.units.party1 = { name = "Buddy" }
  sim.members = 2
  local function event(guid)
    sim:event("UNIT_SPELLCAST_START", "party1", guid, 21651)
  end
  event("Old")
  sim:command("cap clear")
  event("New")
  C.LearnCapture("Buddy")
  local saved = C.db.capProbe[1]
  assert(table.concat(saved.rows):find("New") and not table.concat(saved.rows):find("Old"))
  t.equal(C.CaptureSeconds(21651), 7, "clear keeps valid learned spells")
  event("PreLeave")
  sim:leave(); sim:join()
  C.LearnCapture("Buddy")
  assert(not table.concat(C.db.capProbe[1].rows):find("PreLeave"), "no prior match details")
  sim:assertHealthy()
end)

t.test("a long burst keeps the most recent probe evidence in chronological order", function()
  local sim, C = playing()
  sim:command("cap probe")
  sim.units.party1 = { name = "Buddy" }
  for i = 1, 2100 do sim:event("UNIT_SPELLCAST_START", "party1", "Cast-" .. i, 21651) end
  C.LearnCapture("Buddy")
  local saved = C.db.capProbe[1]
  t.equal(#saved.rows, C.PROBE_MAX_ROWS, "bounded output")
  assert(saved.rows[1]:find("Cast-1981 ", 1, true) and saved.rows[#saved.rows]:find("Cast-2100 ", 1, true))
  assert(saved.seen <= 2048, "recent events bounded during bursts")
  sim:advance(13)
  C.LearnCapture("Buddy")
  assert(not table.concat(C.db.capProbe[1].rows):find("Cast%-"), "expired evidence dropped")
end)

t.test("failed starts stop at a permanent refusal or the end of the match", function()
  for _, result in ipairs({ 3, 5 }) do
    local sim = playing()
    cast(sim, "player", sim.now, sim.now + 7)
    sim.sendResult = result
    sim:event("UNIT_SPELLCAST_START", "player", "Cast-1", 21651)
    sim.sendResult = nil
    if result == 3 then sim:leave(); sim:join() end
    sim:advance(1.5)
    t.equal(#sent(sim), 0, "no stale retry after " .. result)
    sim:assertHealthy()
  end
end)

t.test("a delayed cast replaces its end time and repeated updates stay quiet", function()
  local sim = playing()
  local start = sim.now
  cast(sim, "player", start, start + 7)
  sim.ns.NodeForArea = function() return string.rep("É", 180) end
  sim:event("UNIT_SPELLCAST_START", "player", "Cast-1", 21651)
  sim:event("UNIT_SPELLCAST_START", "player", "Cast-1", 21651)
  local first = sent(sim)
  t.equal(#first, 1, "duplicate start")
  assert(#first[1] <= 250 and first[1]:sub(-2) == "É", "base clipped at a whole character")
  sim:advance(1)
  cast(sim, "player", start, start + 8)
  sim:event("UNIT_SPELLCAST_DELAYED", "player", "Cast-1", 21651)
  sim:event("UNIT_SPELLCAST_DELAYED", "player", "Cast-1", 21651)
  local changes = sent(sim)
  t.equal(#changes, 2, "one changed estimate")
  assert(changes[2]:find("^1:S,70,80,"), changes[2])
  sim.env.UnitCastingInfo = function() end
  sim:event("UNIT_SPELLCAST_STOP", "player", "Cast-1", 21651)
  t.equal(sent(sim)[3], "1:E", "end delivered")
end)

t.test("a channel uses its own slot layout and failed or unreadable cast times stay unknown", function()
  local sim, C = playing()
  sim.env.UnitCastingInfo = function() error("unavailable") end
  sim.env.UnitChannelInfo = function()
    return "Opening", nil, nil, sim.now * 1000, (sim.now + 7) * 1000, false, false, 21651
  end
  local name, start, finish, id, _, channel = C.ReadUnitCast("player")
  assert(name == "Opening" and channel and finish - start == 7 and id == 21651)
  sim:event("UNIT_SPELLCAST_CHANNEL_START", "player", "Cast-1", 21651)
  t.equal(sent(sim)[1], "1:S,70,70,", "channel start")
  sim.env.UnitChannelInfo = function() end
  sim:event("UNIT_SPELLCAST_CHANNEL_STOP", "player", "Cast-1", 21651)
  t.equal(sent(sim)[2], "1:E", "channel end")
  for _, v in ipairs({ "bad", false, {}, { secret = true }, 0/0, math.huge, -42 }) do
    sim.env.UnitCastingInfo = function() return "Opening", nil, nil, 1, v, false, nil, false, 21651 end
    t.equal(C.CaptureCastOf("target"), nil, "invalid end time")
    sim.units.target = sim.units.nameplate1
    sim:command("cap why")
    sim:advance(0.3)
  end
  sim:assertHealthy()
end)

t.test("enemy progress follows a delay on the same click without a second alert", function()
  local sim, C = playing()
  local start = sim.now
  cast(sim, "nameplate1", start, start + 7)
  sim:advance(0.5)
  local enemy = sim:entry("Enemy")
  local c, sounds = C.Capping(enemy), #sim.sounds
  t.equal(c.finish, start + 7, "first end")
  cast(sim, "nameplate1", start, start + 9)
  sim:advance(0.5)
  t.equal(C.Capping(enemy), c, "same observed click")
  t.equal(c.finish, start + 9, "updated end")
  t.equal(#sim.sounds, sounds, "no extra alert")
  enemy.dead = true
  t.equal(C.Capping(enemy), nil, "dead players do not cap")
  sim:assertHealthy()
end)

t.test("friendly deaths, disabled recording and world fights cannot keep capture records alive", function()
  local sim, C = playing()
  tell(sim, "Buddy-Realm", "1:S,60,70,Mine")
  sim:combatLog("UNIT_DIED", nil, "Buddy-Realm")
  t.equal(#C.AllyCaptures(), 0, "death ends a shared cast")
  sim:command("cap probe")
  C.context = "world"
  C.CapProbeAssault("Buddy-Realm")
  t.equal(C.db.capProbe, nil, "no recording outside battlegrounds")
  local enemy = sim:entry("Enemy")
  enemy.cast = { spell = 21651, name = "Opening", start = sim.now, finish = sim.now + 7 }
  C.UpdateCapture(enemy, "nameplate1")
  t.equal(C.Capping(enemy), nil, "opening a chest in the world")
end)

t.test("the German preview shares the Gold Mine without parsing translated player names", function()
  local sim = new("cata", { locale = "deDE" })
  sim:command("bg test")
  sim:advance(0.5)
  local T = sim.ns.Timers
  local row = T.objWin.rows[3]
  sim.shift = true
  row:GetScript("PreClick")(row, "LeftButton", false)
  row:GetScript("PostClick")(row, "LeftButton", false)
  assert(T.sampleShared:find("Vexa") and T.sampleShared:find("Goldmine"), T.sampleShared)
  t.equal(#sim.chat, 0, "sample is local")
  sim:command("bg test stop")
  sim:assertHealthy()
end)
t.finish("Battleground casts: " .. t.tests .. " tests")
