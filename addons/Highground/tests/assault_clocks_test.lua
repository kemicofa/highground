-- Run from addons/Highground with luajit tests/assault_clocks_test.lua.
local t = dofile("../../tools/harness.lua")("capture clocks")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function match(client)
  local s = new(client, {}, function(sim) sim.blitz = false end)
  s:enemy("Enemy")
  s:join(client == "forever" and 1461 or 93, 529, "Arathi Basin")
  return s, s.ns.Timers
end

local function announce(s)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Enemy has assaulted the Stables!")
  return s.now
end

for _, client in ipairs({ "forever", "cata", "retail" }) do
  t.test(client .. " a defense ends the previous announcement", function()
    local s, T = match(client)
    s:poi(38)
    local first = announce(s)
    s:advance(0.3); s:poi(39)
    local n = T.nodes.Stables
    t.close(n.capStart, first, "first icon uses its announcement")
    s:advance(2); s:poi(38)
    s:advance(5); s:poi(39)
    t.close(n.capStart, s.now, "a second assault starts fresh")
    s:assertHealthy()
  end)

  t.test(client .. " the first scan can use a witnessed assault", function()
    local s, T = match(client)
    local at = announce(s)
    s:advance(0.4); s:poi(39)
    t.close(T.nodes.Stables.capEnd, at + T.CapTime(), "chat established the start")
    s:assertHealthy()
  end)

  t.test(client .. " a metadata update cannot date an existing assault", function()
    local s, T = match(client)
    s:poi(39)
    local n = T.nodes.Stables
    t.equal(n.capEnd, nil, "joined during an assault")
    s:advance(1); s.pois[1].factionID = 1; s:event("AREA_POIS_UPDATED")
    t.equal(n.capEnd, nil, "same contested state")
    s:assertHealthy()
  end)

  t.test(client .. " captures arriving before the first timer update survive it", function()
    local s = new(client, {})
    s:enemy("Enemy")
    local T = s.ns.Timers
    s.inBG, s.mapID, s.instanceID, s.mapName, s.matchStart = true, 93, 529, "Arathi Basin", s.now
    s:event("PLAYER_ENTERING_WORLD"); s:event("UPDATE_BATTLEFIELD_SCORE")
    s:poi(38)
    local at = announce(s)
    s:poi(39); s:advance(1.5)
    t.close(T.nodes.Stables.capEnd, at + T.CapTime(), "first deadline")
    s:event("PLAYER_ENTERING_WORLD"); s:event("UPDATE_BATTLEFIELD_SCORE")
    s:advance(1.5)
    t.equal(T.nodes.Stables.capEnd, nil, "same map, different match")
    s:assertHealthy()
  end)

  t.test(client .. " a late announcement dates a first contested icon only once", function()
    local s, T = match(client)
    s:poi(39); s:advance(0.5)
    local n = T.nodes.Stables
    t.equal(n.capStart, nil, "no invented start")
    local at = announce(s)
    s:advance(1); announce(s)
    t.close(n.capEnd, at + T.CapTime(), "repeated event cannot extend the countdown")
    s:poi(38)
    t.equal(T.stats.caps, 1, "an unknown previous owner became known")
    s:poi(39); s:advance(0.5); s:poi(38)
    t.equal(T.stats.caps, 1, "a defense is not another capture")
    t.equal(n.capEnd, nil, "defense ends the countdown")
    s:assertHealthy()
  end)

  t.test(client .. " a pending announcement expires, ends or matches just one icon", function()
    local s, T = match(client)
    announce(s); s:advance(11); s:poi(37)
    local n = T.nodes.Stables
    t.equal(n.capStart, nil, "old chat cannot start a clock")
    t.equal(n.assault, "A", "old chat cannot override a team")
    s:poi(38); announce(s); s:advance(1)
    s:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "Me has defended the Stables!")
    s:advance(1); s:poi(37)
    t.close(n.capStart, s.now, "defense before the icon")
    t.equal(n.assault, "A", "defense discarded the old team")
    s:poi(36)
    local at = announce(s)
    s:advance(0.4); announce(s)
    s:advance(0.3); s:poi(37)
    t.equal(n.assault, "H", "the known player's side overrides the icon")
    t.close(n.capStart, at, "first announcement wins")
    s:advance(T.CapTime()); s:poi(38)
    t.equal(n.owner, "H", "captured by the real team")
    s.pois[1].atlasName = "new-art"; s:event("AREA_POIS_UPDATED")
    t.equal(n.owner, "H", "cosmetic changes keep the correction")
    s:assertHealthy()
  end)

  t.test(client .. " time and side can have different sources", function()
    local s, T = match(client)
    s:event("CHAT_MSG_BG_SYSTEM_NEUTRAL", "Unknown claims the Stables!")
    local at = s.now
    s:advance(0.4); s:poi(39)
    local n = T.nodes.Stables
    t.equal(n.assault, "H", "no team guess from chat channel")
    t.close(n.capStart, at, "observed start without a roster entry")
    s:assertHealthy()
  end)

  t.test(client .. " a defender can have the same icon color as a cross-faction attacker", function()
    local s, T = match(client)
    s:poi(38)
    announce(s); s:poi(37); s:advance(1)
    local n = T.nodes.Stables
    t.equal(n.assault, "H", "the attacker's actual team")
    local row = T.objWin.rows[1]
    assert(T.ObjectiveChatText(row.data))
    s:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "Me has defended the Stables!")
    t.equal(T.ObjectiveChatText(row.data), nil, "the defense precedes the next map update")
    t.equal(n.capEnd, nil, "no remaining time on the map or in the overview")
    s:poi(38)
    t.equal(n.owner, "A", "the old owner defended successfully")
    t.equal(T.stats.caps, 0, "no capture")
    assert(not n.assault and not n.capEnd)
    s:assertHealthy()
  end)

  t.test(client .. " an announced capture stops sharing before the ownership icon changes", function()
    local s, T = match(client)
    s:poi(36)
    local at = announce(s)
    s:poi(39); s:advance(T.CapTime() - 3)
    local row = T.objWin.rows[1]
    assert(T.ObjectiveChatText(row.data))
    s:event("CHAT_MSG_BG_SYSTEM_HORDE", "The Horde has taken the Stables!")
    local duration = s.now - at
    t.equal(T.ObjectiveChatText(row.data), nil, "capture ends the report")
    s:advance(0.7); s:poi(40)
    t.equal(T.nodes.Stables.owner, "H", "the map confirms the capture")
    local samples = T.LearnedDB().capLearned[T.RulesKey()]
    t.close(samples[1], duration, "the announcement still dates a full capture")
    s:assertHealthy()
  end)

  t.test(client .. " a new assault can arrive before the previous defense reaches the map", function()
    for _, showOwner in ipairs({ true, false }) do
      local s, T = match(client)
      s:poi(39); s:advance(1)
      s:event("CHAT_MSG_BG_SYSTEM_ALLIANCE", "Me has defended the Stables!")
      s:advance(2)
      local at = announce(s)
      s:advance(0.1)
      if showOwner then
        s:poi(38)
        t.equal(T.stats.caps, 0, "joining during a defense is not a capture")
      end
      s:poi(39)
      local n = T.nodes.Stables
      t.equal(n.resolution, nil, "the previous defense is over")
      t.close(n.capStart, at, "the second announcement belongs to the new assault")
      t.close(n.capEnd, at + T.CapTime(), "fresh deadline")
      s:assertHealthy()
    end
  end)

  t.test(client .. " an untimed preview row gives no report", function()
    local s = new(client, {})
    local T = s.ns.Timers
    s:command("bg test")
    local row = T.objWin.rows[4]
    assert(row:IsVisible() and row.data.kind == "CAP" and row.timeText == "--")
    local function share(frame)
      if frame.insecureAction then s:click(frame, "LeftButton", true)
      else s.shift = true; frame:Click(); s.shift = false end
    end
    share(row)
    assert(not T.sampleShared and not row.attrs.macrotext)
    share(T.objWin.rows[1])
    assert(T.sampleShared and #s.chat == 0 and not s.chatDraft)
    s:command("bg test stop")
    assert(not T.objWin:IsVisible())
    s:assertHealthy()
  end)
end

t.test("the recorded French announcement can precede its localized marker", function()
  local s = new("cata", {}, function(_, env)
    env.GetLocale = function() return "frFR" end
    env.C_Map.GetAreaInfo = function(id) if id == 3424 then return "Écurie" end end
  end)
  s:enemy("Porteur"); s:join()
  local T, at = s.ns.Timers, s.now
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Porteur a attaqué les écuries !")
  s:advance(0.3)
  s.pois[1] = { name = "Écurie", position = { x = 0.39, y = 0.31 }, textureIndex = 37 }
  s:event("AREA_POIS_UPDATED")
  local n = T.nodes["Écurie"]
  t.equal(n.assault, "H", "team identified before the icon arrived")
  t.close(n.capStart, at, "the named objective has the announcement time")
  s:assertHealthy()
end)

t.test("Forever cannot advertise an old assault while the panel catches up", function()
  local s, T = match("forever")
  s.chatLockdown, s.control = true, true
  s.env.ChatFrame_OpenChat("/w Friend draft")
  s:poi(38); s:poi(39); s:advance(0.5)
  local row = T.objWin.rows[1]
  assert(row.data.kind == "CAP" and row:IsVisible())
  s:click(row)
  assert(#s.chat == 1 and s.chat[1].channel == "INSTANCE_CHAT")
  s:poi(38)
  s:click(row)
  t.equal(#s.chat, 1, "the defense already ended the clock")
  s:poi(39)
  s:click(row)
  t.equal(#s.chat, 1, "a new assault must be displayed first")
  s:advance(0.5); s:click(row)
  t.equal(#s.chat, 2, "fresh clock")
  s:advance(T.CapTime() + 1); s:click(row)
  t.equal(#s.chat, 2, "an overdue countdown is silent")
  t.equal(s.chatDraft, "/w Friend draft", "private draft kept")
  assert(not row.attrs.macrotext)
  s:assertHealthy()
end)

t.finish("Capture clocks: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
