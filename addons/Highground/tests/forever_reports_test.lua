-- Run from addons/Highground with luajit tests/forever_reports_test.lua.
local t = dofile("../../tools/harness.lua")("Forever reports")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function match(configure)
  local s = new("forever", { callChannel = "y" }, function(sim, env)
    sim.rated, sim.blitz = false, false
    env.SLASH_INSTANCE_CHAT1, env.SLASH_YELL1 = "/instance", "/yell"
    if configure then configure(sim, env) end
  end)
  s:enemy("Enemy With Surname")
  s:join(1460, 489, "Warsong Gulch")
  s.chatLockdown = true
  s.env.ChatFrame_OpenChat("/w Friend incomplete")
  return s, s.ns.Timers
end

local function report(s, row, channel, line, shift)
  local before = #s.chat
  s.control = not shift
  s:click(row, "LeftButton", shift, true)
  s.control = false
  t.equal(#s.chat, before + 1, "one report per release")
  local msg = s.chat[#s.chat]
  t.equal(msg.channel, channel, "chat channel")
  t.equal(msg.text, line, "current timer")
  assert(msg.macro and not row.attrs.macrotext and not row.attrs["shift-macrotext1"], "one-shot macro")
  t.equal(s.chatDraft, "/w Friend incomplete", "existing whisper survives")
end

t.test("a live resurrection updates before each click and never leaks through combat", function()
  local s, T = match()
  local ends = s.now + 12
  s.env.GetAreaSpiritHealerTime = function()
    return s.units.player.ghost and math.max(0, math.floor(ends - s.now)) or nil
  end
  s.units.player.ghost = true
  s:event("PLAYER_DEAD")
  s:advance(1)
  local r = T.resWin.rows[1]
  assert(r:IsVisible() and r.data.kind == "YOU" and r.timeText ~= "--")
  assert(r.clicks.AnyUp and not r.clicks.AnyDown and r.attrs.useOnKeyDown == false)
  assert(r.attrs.type == "macro" and not r.attrs["shift-type1"])
  local function line() return "Alliance res at Alliance Base Graveyard in " .. r.timeText end
  local initial = line()
  report(s, r, "INSTANCE_CHAT", initial)
  t.equal(s.ns.Core.db.callChannel, "y", "Ctrl does not change the saved preference")
  s:advance(2)
  assert(line() ~= initial)
  report(s, r, "YELL", line(), true)
  s:command("call /i")
  report(s, r, "INSTANCE_CHAT", line(), true)
  s:command("timers")
  local status = s.messages[#s.messages - 1]
  assert(status:find("prepared for /instance", 1, true) and not status:find(r.data.place, 1, true))
  s:click(r)
  s.control = true
  s:click(r, "RightButton", true)
  s:click(r, "MiddleButton")
  t.equal(#s.chat, 3, "plain, right and middle clicks never reuse a report")
  s:setCombat(true)
  s:click(r)
  assert(not r.attrs.macrotext and #s.chat == 3)
  assert(s.messages[#s.messages]:find("out of combat only", 1, true))
  s:advance(1.5)
  s:setCombat(false)
  report(s, r, "INSTANCE_CHAT", line())
  s:leave()
  assert(not r:IsVisible() and not r.attrs.macrotext and not T.reportChannel)
  s:assertHealthy()
end)

local function forecast(T)
  T.ShowForecast({ winner = "A", left = 300, frac = 0.6, A = 900, H = 800, max = 1500 })
  return T.foreWin.block
end
local win = "Forecast: Alliance wins in 5:00"

t.test("Forever checks the battleground group at click time and labels the actual commands", function()
  local s, T = match(function(_, env)
    env.SLASH_INSTANCE_CHAT1, env.SLASH_INSTANCE_CHAT3 = "", "/instance"
    env.SLASH_RAID1, env.SLASH_PARTY1 = "/ra", "/party"
  end)
  local b = forecast(T)
  b:GetScript("OnEnter")(b)
  local tip = table.concat(s.env.GameTooltip.lines, "\n")
  assert(tip:find("Shift%-click.*[/]yell") and tip:find("Ctrl%-click.*[/]instance"))
  report(s, b, "INSTANCE_CHAT", win)
  local env, instance = s.env, true
  env.IsInGroup = function(category) return category ~= env.LE_PARTY_CATEGORY_INSTANCE or instance end
  s.raid = true
  report(s, b, "INSTANCE_CHAT", win)
  instance = false
  report(s, b, "RAID", win)
  report(s, b, "YELL", win, true)
  s:command("call i")
  s.raid = false
  report(s, b, "PARTY", win, true)
  local location = env.IsInInstance
  env.IsInInstance = function() return false, "pvp" end
  report(s, b, "INSTANCE_CHAT", win)
  env.IsInInstance = location
  t.equal(s.ns.Core.db.callChannel, "i", "fallback never rewrites the saved setting")
  instance = true
  report(s, b, "INSTANCE_CHAT", win, true)
  env.IsInGroup = function() error("unavailable") end
  s.raid = true
  report(s, b, "INSTANCE_CHAT", win)
  s:assertHealthy()
end)

t.test("a localized client command survives a different addon language and malformed aliases", function()
  local s, T = match(function(_, env)
    env.SLASH_INSTANCE_CHAT1, env.SLASH_INSTANCE_CHAT3 = "/say bad", "/instance\n/yell"
    env.SLASH_INSTANCE_CHAT2 = "/instanz"
  end)
  local b = forecast(T)
  s.shift, s.control = true, true
  b.scripts.PreClick(b, "LeftButton", false)
  t.equal(b.attrs.macrotext, "/instanz " .. win, "Ctrl wins and uses the client chat command")
  b.scripts.PostClick(b, "LeftButton", false)
  assert(not b.attrs.macrotext and T.reportChannel == "/instanz")
  s:assertHealthy()
end)

t.test("a reused capture row clears its action for untimed and preview data", function()
  local s, T = match()
  local _, obj = T.Windows()
  T.ShowRows(obj, { T.Tag({ color = "accent", team = "H", text = "Farm", place = "Farm", left = 38, total = 60 }, "CAP") })
  local row = obj.rows[1]
  report(s, row, "INSTANCE_CHAT", "Horde takes Farm in 38s")
  s.control = true
  T.ShowRows(obj, { T.Tag({ color = "accent", team = "A", text = "Farm", place = "Farm" }, "OURS") })
  s:click(row)
  assert(not row.attrs.macrotext and #s.chat == 1, "no countdown, no message")
  s:leave()
  s:command("bg test")
  for _, frame in ipairs({ T.foreWin.block, T.resWin.rows[1] }) do
    T.sampleShared = nil
    s:click(frame)
    assert(T.sampleShared and not frame.attrs.macrotext and #s.chat == 1 and not T.reportChannel)
  end
  s:command("bg test stop")
  assert(not T.previewing)
  t.equal(s.chatDraft, "/w Friend incomplete", "no preview draft")
  s:assertHealthy()
end)

t.test("a failed template creation cannot corrupt chat during lockdown", function()
  local s, T = match(function(_, env)
    local create = env.CreateFrame
    env.CreateFrame = function(kind, name, parent, template, ...)
      if template == "InsecureActionButtonTemplate" then error("template missing") end
      return create(kind, name, parent, template, ...)
    end
  end)
  local b = forecast(T)
  assert(not b.insecureAction)
  s.control = true
  b.scripts.PreClick(b, "LeftButton", false)
  b.scripts.PostClick(b, "LeftButton", false)
  assert(#s.chat == 0 and not b.attrs.macrotext)
  assert(s.messages[#s.messages]:find(s.ns.Locale:Get("shared.chat.locked"), 1, true))
  t.equal(s.chatDraft, "/w Friend incomplete", "no draft changes")
  s:assertHealthy()
end)

t.finish("Forever reports: " .. t.tests .. " tests, " .. t.failures .. " failures")
