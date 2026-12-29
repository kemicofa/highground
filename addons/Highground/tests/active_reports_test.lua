-- Run from addons/Highground with luajit tests/active_reports_test.lua.
local t = dofile("../../tools/harness.lua")("live reports")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function match(flag)
  local s = new("forever", { capSpells = { [21651] = { own = true, name = "Opening", secs = 7 } } },
    function(sim) sim.blitz, sim.rated = false, false end)
  s:enemy("Enemy")
  if flag then s:join(1460, 489, "Warsong Gulch") else s:join(1461, 529, "Arathi Basin") end
  s.control, s.chatLockdown = true, true
  s.env.ChatFrame_OpenChat("/w Friend incomplete")
  return s, s.ns.Timers, s.ns.Core
end

local function find(window, kind, place)
  for _, r in ipairs(window.rows) do
    if r:IsVisible() and r.data and (not kind or r.data.kind == kind)
      and (not place or r.data.place == place) then return r end
  end
  error("missing " .. (place or kind))
end

local function click(s, row, expected)
  local count = #s.chat
  s:click(row)
  t.equal(#s.chat - count, expected and 1 or 0, expected and "live report" or "stale report")
  if expected then
    local report = s.chat[#s.chat]
    t.equal(report.channel, "INSTANCE_CHAT", "group channel")
    assert(report.text:find(expected, 1, true), report.text)
  end
  t.equal(s.chatDraft, "/w Friend incomplete", "existing draft")
  assert(not row.attrs.macrotext)
  s:assertHealthy()
end

t.test("a newly contested graveyard cannot report the owner's previous wave", function()
  local s, T = match()
  s:poi(38)
  local g = T.NodeGY(T.nodes.Stables, "A")
  T.SetWave(g, s.now + 20, "exact")
  s:advance(0.5)
  local r = find(T.resWin, nil, "Stables")
  click(s, r, "Alliance res at Stables")
  s:poi(39)
  click(s, r)
end)

t.test("returning the flags makes the old countdown silent immediately", function()
  local s, T = match(true)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Enemy captured the Alliance flag!")
  s:advance(0.5)
  local r = find(T.objWin, "FLAG")
  click(s, r, "Flag respawns")
  s:event("CHAT_MSG_BG_SYSTEM_NEUTRAL", "The flags are now placed at their bases.")
  click(s, r)
end)

local function capture(s, castUnit, duration)
  local at = s.now
  s.env.UnitCastingInfo = function(token)
    if token == castUnit then
      return "Opening", nil, nil, at * 1000, (at + duration) * 1000, false, "cast", false, 21651
    end
  end
  s:event("UNIT_SPELLCAST_START", castUnit, "Cast-1", 21651)
  s:advance(0.75)
end

for _, unit in ipairs({ "player", "nameplate1" }) do
  t.test(unit .. " leaving a banner ends the report even before the next row update", function()
    local s, T = match()
    capture(s, unit, 7)
    local r = find(T.objWin, "CAPPING")
    click(s, r, "is capping")
    s.env.UnitCastingInfo = function() end
    s:event("UNIT_SPELLCAST_STOP", unit, "Cast-1", 21651)
    click(s, r)
  end)
end

t.test("no forecast after the end of a match or in the next match", function()
  for _, ending in ipairs({ "complete", "new", "disabled" }) do
    local s, T = match()
    T.ShowForecast({ winner = "A", left = 300, frac = 0.6, A = 900, H = 800, max = 1500 })
    local r = T.foreWin.block
    click(s, r, "Alliance wins in 5:00")
    if ending == "complete" then
      s.matchComplete = true
      s:event("PVP_MATCH_COMPLETE")
    elseif ending == "new" then
      s:event("PLAYER_ENTERING_WORLD")
    else
      s:command("timers off")
    end
    assert(not T.CanReport(T.foreWin), ending)
    if r:IsVisible() then
      click(s, r)
    else
      -- A settings change may hide the panel before the pending release.
      s:runScript(r, "PreClick", "LeftButton", false)
      assert(not r.attrs.macrotext)
      s:runScript(r, "PostClick", "LeftButton", false)
      t.equal(#s.chat, 1, "the only report came before " .. ending)
    end
    s:assertHealthy()
  end
end)

t.test("turning the panels back on during a flag reset restores the original deadline", function()
  local s, T = match(true)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Enemy captured the Alliance flag!")
  local deadline = assert(s.ns.flagRespawnAt)
  s:command("timers off"); s:advance(3)
  s:command("timers on"); s:advance(1)
  t.equal(s.ns.flagRespawnAt, deadline, "the current match owns its flag")
  click(s, find(T.objWin, "FLAG"), "Flag respawns in 7s")
  s:event("PLAYER_ENTERING_WORLD")
  s:advance(1)
  t.equal(s.ns.flagRespawnAt, nil, "cleared at the next match")
  s:assertHealthy()
end)

t.test("a corrected resurrection wave must be visible before it can be shared", function()
  local s, T = match()
  s:poi(38)
  local g = T.NodeGY(T.nodes.Stables, "A")
  T.SetWave(g, s.now + 20, "exact")
  s:advance(0.5)
  local r = find(T.resWin, nil, "Stables")
  click(s, r, "Alliance res at Stables in 20s")
  T.SetWave(g, s.now + 10, "exact")
  click(s, r)
  s:advance(1)
  click(s, find(T.resWin, nil, "Stables"), "Alliance res at Stables in 9s")
end)

t.test("reused nameplates and delayed casts do not confirm the previous attempt", function()
  for _, change in ipairs({ "occupant", "delay", "secret", "death" }) do
    local s, T = match()
    capture(s, "nameplate1", 7)
    local r = find(T.objWin, "CAPPING")
    click(s, r, "Enemy (Horde) is capping")
    local original = s.env.UnitCastingInfo
    if change == "occupant" then
      s.units.nameplate1 = { name = "Other", enemy = true }
    elseif change == "death" then
      s:entry("Enemy").dead = true
    else
      s.env.UnitCastingInfo = function(unit)
        local name, _, _, start, finish = original(unit)
        if name then
          local tEnd = change == "delay" and finish + 1000 or { secret = true }
          return name, nil, nil, start, tEnd, false, "cast", false, 21651
        end
      end
    end
    click(s, r)
    if change == "delay" then
      s:advance(0.5)
      click(s, find(T.objWin, "CAPPING"), "is capping")
    end
    s:assertHealthy()
  end
end)

t.test("estimated casts can be shared until a matching end with no visible unit", function()
  for _, name in ipairs({ "Buddy", "Enemy" }) do
    local s = new("cata", { capSpells = { [21651] = { own = true, name = "Opening", secs = 7 } } })
    s:enemy("Enemy"); s:join()
    local T = s.ns.Timers
    s:combatLog("SPELL_CAST_START", name .. "-Realm", "", 21651)
    s:advance(1)
    local r = find(T.objWin, "CAPPING")
    t.equal(r.timeText, "~6.0s", "log-only countdown")
    local line = T.ObjectiveChatText(r.data)
    assert(line and line:find(name, 1, true) and line:find("~6.0s", 1, true))
    s:combatLog("SPELL_INTERRUPT", "Someone", name .. "-Realm", 123)
    t.equal(T.ObjectiveChatText(r.data), nil, "interrupt ends the estimate")
    s:assertHealthy()
  end
end)

t.test("a teammate's reported cast needs no local unit but respects cancellation", function()
  local s = new("cata")
  s:join()
  local T = s.ns.Timers
  local function event(text) s:event("CHAT_MSG_ADDON", "HighgroundC", text, "PARTY", "Buddy-Realm") end
  event("1:S,65,70,Stables"); s:advance(0.5)
  local r = find(T.objWin, "CAPPING", "Stables")
  local line = T.ObjectiveChatText(r.data)
  assert(line and line:find("Buddy", 1, true) and line:find("Stables", 1, true))
  event("1:E")
  t.equal(T.ObjectiveChatText(r.data), nil, "teammate cancelled")
  s:assertHealthy()
end)

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " a late wave, team swap or time rounded to zero cannot be reported", function()
    local s = new(client, {})
    s:join(client == "forever" and 1461 or 93, 529, "Arathi Basin")
    local T = s.ns.Timers
    s:poi(38)
    local g = T.NodeGY(T.nodes.Stables, "A")
    T.SetWave(g, s.now + 11, "exact")
    s:advance(0.5)
    local r = find(T.resWin, nil, "Stables")
    assert(T.ResChatText(r.data))
    g.team = "H"
    t.equal(T.ResChatText(r.data), nil, "wrong team")
    g.team = "A"
    s.now = s.now + 0.1
    assert(T.ResChatText(r.data):find("in 10s", 1, true), "release reads the current time")
    s.now = s.now + 10
    t.equal(T.ResChatText(r.data), nil, "zero seconds")
    s.now = s.now + 1
    t.equal(T.ResChatText(r.data), nil, "the next wave has not been painted yet")
    s:assertHealthy()
  end)
end

local function tooltip(item)
  local lines = {}
  item.tooltip({ AddLine = function(_, line) lines[#lines + 1] = line end }, item)
  return table.concat(lines, " ")
end

local function pin(s, key, value)
  for _, frame in ipairs(s.env.WorldMapFrame.pins) do
    local item = frame.item
    if item and (value and item[key] == value or not value and (item.label or ""):find("^FLAG ")) then
      return item
    end
  end
  error("missing " .. key .. " pin")
end

t.test("a lingering map pin can be hovered immediately after the flags return", function()
  local s = match(true)
  s:event("CHAT_MSG_BG_SYSTEM_HORDE", "Enemy captured the Alliance flag!")
  s:advance(1)
  local flag = pin(s, "flag")
  assert(tooltip(flag):find("Flag respawns", 1, true))
  s:event("CHAT_MSG_BG_SYSTEM_NEUTRAL", "The flags are now placed at their bases.")
  t.equal(tooltip(flag), "", "no expired time")
  flag.pin:OnMouseEnter()
  assert(not s.env.GameTooltip:IsShown(), "no empty tooltip after a return")
  s:assertHealthy()
end)

t.test("losing a base retires its wave and a defense retires its capture pin", function()
  local s, T = match()
  s:poi(38)
  local g = T.NodeGY(T.nodes.Stables, "A")
  T.SetWave(g, s.now + 20, "exact")
  s:advance(1)
  local graveyard = pin(s, "g", g)
  assert(tooltip(graveyard):find("19s", 1, true))
  s:poi(39)
  assert(not tooltip(graveyard):find("19s", 1, true), "obsolete resurrection")
  s:advance(1)
  local n = T.nodes.Stables
  local base = pin(s, "n", n)
  assert(tooltip(base):find("Stables", 1, true))
  s:poi(38)
  t.equal(tooltip(base), "", "defense ends the base pin")
  s:assertHealthy()
end)

t.test("hold and reset rows stop sharing when the base changes state", function()
  local s, T = match()
  s:poi(38)
  local n = T.nodes.Stables
  local function line(kind)
    for _, row in ipairs(T.ObjectiveRows(s.now)) do
      if row.kind == kind then return row end
    end
    error("missing " .. kind .. " row")
  end
  n.holdEnd = s.now + 30
  local r = line("LOCK")
  assert(T.ObjectiveChatText(r):find("30s", 1, true))
  n.holdEnd, n.resetEnd, n.owner = nil, s.now + 5, nil
  t.equal(T.ObjectiveChatText(r), nil, "expired hold")
  r = line("RESET")
  assert(T.ObjectiveChatText(r):find("5s", 1, true))
  s:poi(39)
  t.equal(T.ObjectiveChatText(r), nil, "assault after reset")
  s:assertHealthy()
end)

t.finish("Live reports: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
