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

t.finish("Live reports: " .. t.tests .. " scenarios, " .. t.failures .. " failures")
