-- Shift-click sharing (timers/Objectives.lua, Forecast.lua, core/Calling.lua):
-- one chat line on the callout channel, sent as the player's own macro
-- (also during a match); clients without the share template draft it.
-- Run from addons/Highground: luajit tests/battleground_share_test.lua
local t = dofile("../../tools/harness.lua")("battleground sharing")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local equal = t.equal

-- Score widgets for the forecast, reporting changes like the game.
local function widgets(sim, env)
  local store = {}
  sim.widgetText = setmetatable({}, { __index = store, __newindex = function(_, id, value)
    store[id] = value
    sim:event("UPDATE_UI_WIDGET", { widgetID = id })
  end })
  env.C_UIWidgetManager = {
    GetIconAndTextWidgetVisualizationInfo = function(id)
      local text = sim.widgetText[id]
      return text and { text = text }
    end,
    GetTopCenterWidgetSetID = function() return 1 end,
    GetAllWidgetsBySetID = function() return {} end,
  }
end

-- A click where the client has no share template: the button's own
-- PreClick and PostClick, without a secure action.
local function shiftUp(sim, frame, button)
  sim.shift = true
  button = button or "LeftButton"
  frame:GetScript("PreClick")(frame, button, false)
  frame:GetScript("PostClick")(frame, button, false)
  sim.shift = false
end

local function last(sim)
  local line = sim.chat[#sim.chat]
  return line and (line.channel .. " " .. line.text .. (line.macro and "" or " (addon)"))
end

local function forever(_, env)
  env.GetBuildInfo = function() return "1.60.1", "1", "", 16001 end
  env.GetSubZoneText = function() return "Farm" end
  env.SLASH_INSTANCE_CHAT1, env.SLASH_YELL1 = "/instance", "/yell"
end

t.test("Forever reports a live wave even without template metadata", function()
  local sim = new("forever", { callChannel = "i" }, function(_, env)
    env.C_XMLUtil = nil -- template lookup is separate from creating the button
    env.SLASH_INSTANCE_CHAT1 = "/instance"
  end)
  sim:join()
  sim.chatLockdown = true
  local T = sim.ns.Timers
  local res = T.Windows()
  T.ShowRows(res, { T.Tag({ color = "accent", team = "A", text = "Stables", place = "Stables", left = 12, total = 30 }, "YOU") })
  local row = res.rows[1]
  assert(row.insecureAction, "a draft cannot reach battleground chat during chat lockdown")
  sim:click(row, "LeftButton", true, true)
  equal(last(sim), "INSTANCE_CHAT Alliance res at Stables in 12s", "one player report on release")
  equal(sim.chatDraft, nil, "no draft")
end)

t.test("Forever shares current countdowns and forecast on the chosen channel during a match", function()
  local sim = new("retail", {}, forever)
  sim:join()
  sim.chatLockdown = true
  sim.env.ChatFrame_OpenChat("/w Friend unfinished")
  local T = sim.ns.Timers
  local res, obj = T.Windows()
  T.ShowForecast({ winner = "A", left = 300, frac = 0.6, A = 900, H = 800, max = 1500 })
  sim:click(T.foreWin.block, "LeftButton", true)
  equal(last(sim), "INSTANCE_CHAT Forecast: Alliance wins in 5:00", "new Forever setup")
  assert(sim.clickActions[1].text:find("^/instance "), "uses the client slash command")
  sim:command("call /y")
  T.ShowRows(obj, { T.Tag({ color = "accent", team = "H", text = "Farm", place = "Farm", left = 38, total = 60 }, "CAP") })
  sim:click(obj.rows[1], "LeftButton", true)
  equal(last(sim), "YELL Horde takes Farm in 38s", "capture goes to Yell")
  sim:command("call /i")
  T.ShowRows(res, { T.Tag({ color = "accent", team = "A", text = "Stables", place = "Stables", left = 12, total = 30 }, "YOU") })
  sim:click(res.rows[1], "LeftButton", true)
  equal(last(sim), "INSTANCE_CHAT Alliance res at Stables in 12s", "resurrection goes to Instance")
  equal(#sim.chat, 3, "one message per gesture")
  equal(sim.chatDraft, "/w Friend unfinished", "keeps the existing draft")
  sim:assertHealthy()
end)

t.test("Forever channel changes arm kill calls and quick calls together before combat", function()
  local sim = new("retail", { quickCalls = true }, forever)
  sim:enemy("Caller")
  sim:join()
  sim:command("call /y")
  sim:setCombat(true) -- no refresh tick between the command and lockdown
  local help = sim.ns.QuickCalls.win.buttons[1].fire
  sim:click("HighgroundCallButton")
  sim:click(help, "LeftButton", true)
  equal(sim.chat[1].channel, "YELL", "kill call uses the selected channel")
  equal(sim.chat[2].channel, "YELL", "Shift-click uses the same channel")
  sim:command("call /i")
  sim:setCombat(false)
  sim:setCombat(true)
  sim:click("HighgroundCallButton")
  sim:click(help, "LeftButton", true)
  equal(sim.chat[3].channel, "INSTANCE_CHAT", "kill call catches up after combat")
  equal(sim.chat[4].channel, "INSTANCE_CHAT", "quick call catches up after combat")
  sim:assertHealthy()
end)

t.test("Forever quick calls use Instance unless Shift selects the shared channel", function()
  local sim = new("retail", { quickCalls = true, quickCallsDestinations = true, quickCallsRoutes = true, callChannel = "s" }, forever)
  sim:join()
  sim.chatLockdown = true
  local w = sim.ns.QuickCalls.win
  local help = w.buttons[1].fire
  sim:click(help, "LeftButton", true)
  equal(last(sim), "SAY Need help — Farm", "existing preference survives an upgrade")
  sim:command("call y")
  sim:click(help)
  equal(last(sim), "INSTANCE_CHAT Need help — Farm", "ordinary clicks always reach the battleground")
  sim:click(help, "LeftButton", true)
  equal(last(sim), "YELL Need help — Farm", "channel change arms even without a zone change")
  equal(w.status:GetText(), "Sent to /yell", "feedback names the destination")
  assert(w.destination:SetValue("Stables"))
  sim:setCombat(true)
  sim:command("call i")
  sim:click(w.destinationButtons[2].fire, "LeftButton", true)
  equal(last(sim), "YELL 2 enemies going to Stables", "the armed channel is frozen in combat")
  equal(w.status:GetText(), "Updates after combat", "pending change is visible")
  sim:setCombat(false)
  sim:click(w.destinationButtons[2].fire, "LeftButton", true)
  equal(last(sim), "INSTANCE_CHAT 2 enemies going to Stables", "rearmed on combat exit")
  sim:leave()
  equal(help.attrs["shift-macrotext1"], "", "leaving clears the Shift action")
  sim:join(1460, 489, "Warsong Gulch")
  sim:command("call y")
  sim:click(w.routeButtons[1].fire, "LeftButton", true)
  equal(last(sim), "YELL EFC going ramp", "routes share the channel")
  sim:leave()
  sim:command("bg test")
  sim:click(w.buttons[1].fire, "LeftButton", true)
  sim:click(sim.ns.Timers.foreWin.block, "LeftButton", true)
  equal(#sim.chat, 6, "previews never send")
  sim:command("bg test stop")
  assert(not w:IsShown() and not sim.ns.Timers.previewing)
  sim:assertHealthy()
end)

t.test("shift-click sends the forecast and timer rows on the callout channel, also during a match", function()
  local sim = new("retail", {}, widgets)
  sim:enemy("Foe")
  sim:join(93, 529, "Arathi Basin")
  local T, env = sim.ns.Timers, sim.env
  T.ShowForecast({ winner = "A", left = 300, frac = 0.6, A = 900, H = 1000, max = 1500, heldWinner = "H", heldLeft = 400 })
  local b = T.foreWin.block
  sim.chatLockdown = true
  sim:click(b, "LeftButton")
  sim:click(b, "RightButton", true)
  equal(#sim.chat, 0, "a plain click or a right shift-click sends nothing")
  sim:click(b, "LeftButton", true)
  equal(last(sim), "SAY Forecast: Alliance wins in 5:00 · If defended: Horde wins in 6:40",
    "the forecast on the default callout channel, sent by the game macro the addon can't be blocked from")
  equal(#sim.chat, 1, "once per click")
  equal(sim.chatDraft, nil, "the chat box is untouched")
  sim:command("call i")
  local res = T.Windows()
  T.ShowRows(res, {
    T.Tag({ color = "accent", team = "A", place = "Stables", text = "Stables", left = 12, total = 30 }, "YOU"),
    T.Tag({ color = "accent", team = "A", text = "Waiting for a graveyard timer" }, "RES"),
  })
  sim:click(res.rows[1], "LeftButton", true)
  equal(last(sim), "INSTANCE_CHAT Alliance res at Stables in 12s", "a timer row on the chosen channel")
  sim:click(res.rows[2], "LeftButton", true)
  equal(#sim.chat, 2, "nothing for the waiting placeholder")
  sim.combat = true
  T.ShowRows(res, { T.Tag({ color = "accent", team = "A", place = "Farm", text = "Farm", left = 20, total = 30 }, "YOU") })
  sim:click(res.rows[1], "LeftButton", true)
  equal(#sim.chat, 2, "in combat the game blocks the share")
  assert(sim.messages[#sim.messages]:find("out of combat only", 1, true), "and the player is told why")
  sim.combat = false
  sim:click(res.rows[1], "LeftButton", true)
  equal(last(sim), "INSTANCE_CHAT Alliance res at Farm in 20s", "the row moved in combat and shares its new line after")
  b:GetScript("OnEnter")(b)
  assert(table.concat(env.GameTooltip.lines, "\n"):find("Shift-click to share in chat", 1, true), "the tooltip says how")
end)

t.test("enemy rows and the call key binding send the kill call as a macro, kept through combat", function()
  local sim = new("retail", {})
  sim:enemy("Caller")
  sim:join()
  sim:advance(1)
  local Core = sim.ns.Core
  local row = Core.rows[1]
  sim.chatLockdown = true
  row.entry.burnedAt = sim.env.GetTime()
  sim:click(row, "LeftButton", true)
  equal(last(sim), "SAY {rt8} KILL Caller (MAGE1 MAGE) - defensive down, GO {rt8}", "shift-click sends the current call during a match")
  equal(sim.units.target, nil, "without targeting")
  sim:click("HighgroundCallButton", "LeftButton")
  equal(#sim.chat, 2, "the key binding's button sends the same call")
  sim:event("PLAYER_REGEN_DISABLED")
  sim.combat = true
  sim:click(row, "LeftButton", true)
  sim:click("HighgroundCallButton", "LeftButton")
  equal(last(sim), "SAY {rt8} KILL Caller (MAGE1 MAGE) {rt8}", "in combat the call armed as combat started, without the expiring part")
  equal(#sim.chat, 4, "both still send")
  sim.combat = false
end)

t.test("the first combat click works even when buttons lock before the event", function()
  local sim = new("retail", {})
  local C = sim.ns.Core
  C.SetElement("hero", true)
  sim:enemy("Fresh")
  sim:join()
  sim:command("call party")
  sim:setCombat(true)
  sim:click(C.rows[1], "LeftButton", true)
  sim:click(C.heroBtn, "LeftButton", true)
  sim:click("HighgroundCallButton")
  equal(#sim.chat, 3, "row, card and key were armed before combat")
  for _, line in ipairs(sim.chat) do
    equal(line.channel, "PARTY", "the channel change took effect before the next tick")
    assert(line.macro and line.text:find("KILL Fresh", 1, true))
  end
  sim:setCombat(false)
  C.callEntry.burnedAt = sim.env.GetTime()
  sim:click("HighgroundCallButton")
  assert(last(sim):find("defensive down", 1, true), "an immediate click includes the live cue")
  sim:setCombat(true)
  sim:click("HighgroundCallButton")
  equal(#sim.chat, 5, "each click sent once")
  assert(not last(sim):find("defensive down", 1, true), "the live cue never stays on the button")
end)

t.test("leaving a match retires calls, including a protected macro after combat", function()
  local sim = new("retail", {})
  sim:enemy("Caller")
  for _, combat in ipairs({ false, true }) do
    sim:join()
    sim:click("HighgroundCallButton")
    assert(last(sim):find("Caller", 1, true), "live calls work again on re-entry")
    local sent = #sim.chat
    if combat then sim:setCombat(true) end
    sim:leave()
    sim:command("call")
    equal(#sim.chat, sent, "no slash call after leaving")
    if combat then sim:setCombat(false) end
    equal(sim.env.HighgroundCallButton.attrs.macrotext, "", "the old macro is disarmed before another combat")
    sim:setCombat(true)
    sim:click("HighgroundCallButton")
    equal(#sim.chat, sent, "no old target in a later fight")
    sim:setCombat(false)
  end
end)

t.test("the call key binding's keys click the call button, changed out of combat only", function()
  local sim = new("retail", {})
  local env, keys, overrides = sim.env, { "F" }, {}
  env.GetBindingKey = function(action) if action == "HIGHGROUND_CALL" then return unpack(keys) end end
  env.ClearOverrideBindings = function() overrides = {} end
  env.SetOverrideBindingClick = function(owner, _, key, button, mouse)
    overrides[key] = owner == env[button] and button .. ":" .. mouse
  end
  sim:event("UPDATE_BINDINGS")
  equal(overrides.F, "HighgroundCallButton:LeftButton", "the bound key clicks the secure button")
  keys = { "G", "SHIFT-G" }
  sim.combat = true
  sim:event("UPDATE_BINDINGS")
  equal(overrides.G, nil, "not in combat")
  sim.combat = false
  sim:event("PLAYER_REGEN_ENABLED")
  equal(overrides.F, nil, "the old key is released after combat")
  equal(overrides["SHIFT-G"], "HighgroundCallButton:LeftButton", "and the new keys are taken")
end)

t.test("without the share template, shift-click drafts the line in the chat box", function()
  local sim = new("cata", {}, widgets)
  sim:enemy("Foe")
  sim:join(93, 529, "Arathi Basin")
  local T, env = sim.ns.Timers, sim.env
  sim.widgetText[1893], sim.widgetText[1894] = "Bases: 3  Resources: 900/1500", "Bases: 2  Resources: 1000/1500"
  sim:advance(0.5)
  local b = T.foreWin.block
  b:GetScript("PreClick")(b, "LeftButton", false); b:GetScript("PostClick")(b, "LeftButton", false)
  shiftUp(sim, b, "RightButton")
  equal(sim.chatDraft, nil, "a plain click or a right shift-click shares nothing")
  shiftUp(sim, b)
  equal(sim.chatDraft, "/s Forecast: Alliance wins in 6:00 · Horde needs 3 bases",
    "the forecast and the bases needed, on the default callout channel; not the score everyone sees")
  T.ShowForecast({ winner = "A", left = 300, frac = 0.6, A = 900, H = 1000, max = 1500, heldWinner = "H", heldLeft = 400 })
  shiftUp(sim, b)
  equal(sim.chatDraft, "/s Forecast: Alliance wins in 6:00 · Horde needs 3 bases"
    .. " Forecast: Alliance wins in 5:00 · If defended: Horde wins in 6:40",
    "an open draft keeps its text and channel; If defended joins the line")
  b:GetScript("OnEnter")(b)
  assert(table.concat(env.GameTooltip.lines, "\n"):find("Shift-click to share in chat", 1, true), "the tooltip says how")

  sim.chatEditing, sim.chatDraft = false, nil
  sim:command("call i")
  local res, obj = T.Windows()
  T.ShowRows(res, {
    T.Tag({ color = "accent", team = "A", place = "Stables", text = "Stables", left = 12, total = 30 }, "YOU"),
    T.Tag({ color = "accent", team = "H", text = "spot unknown", left = 23, total = 30, est = true }, "THEIRS"),
    T.Tag({ color = "accent", team = "A", text = "Farm", total = 30 }, "OURS"),
    T.Tag({ color = "accent", team = "A", text = "Waiting for a graveyard timer" }, "RES"),
  })
  local function share(w, i)
    sim.chatEditing, sim.chatDraft = false, nil
    shiftUp(sim, w.rows[i])
    return sim.chatDraft
  end
  equal(share(res, 1), "/i Alliance res at Stables in 12s", "your wave with team names, on the chosen channel")
  equal(share(res, 2), "/i Horde res in ~23s", "an unplaced, estimated wave")
  equal(share(res, 3), nil, "a graveyard without a timer")
  equal(share(res, 4), nil, "the waiting placeholder")
  res.rows[4].ShowTip(res.rows[4])
  assert(not table.concat(env.GameTooltip.lines, "\n"):find("Shift-click", 1, true), "no hint where nothing is shared")
  T.ShowRows(obj, {
    T.Tag({ color = "accent", team = "H", text = "Lumber Mill from Alliance", place = "Lumber Mill", left = 38, total = 60 }, "CAP"),
    T.Tag({ color = "accent", text = "Respawn", left = 8, total = 11 }, "FLAG"),
    T.Tag({ color = "accent", team = "H", text = "Vexa  Gold Mine", who = "Vexa", place = "Gold Mine", left = 3.2, time = "~3.2s" }, "CAPPING"),
    T.Tag({ color = "accent", team = "H", text = "Stables · 2 seen 4s ago", place = "Stables", time = "" }, "THEIRS"),
    T.Tag({ color = "accent", text = "Blacksmith", place = "Blacksmith", time = "" }, "NEUTRAL"),
    T.Tag({ color = "accent", text = "Reinforcements", detail = "Reinforcements (300/600)", time = "50%", frac = 0.5 }, "STATUS"),
    T.Tag({ color = "accent", place = "Farm", text = "Farm", left = 45, total = 60, est = true }, "RESET"),
  })
  equal(share(obj, 1), "/i Horde takes Lumber Mill in 38s", "a capture")
  equal(share(obj, 2), "/i Flag respawns in 8s", "the flag respawn")
  equal(share(obj, 3), "/i Vexa (Horde) is capping Gold Mine: ~3.2s", "an enemy clicking a banner")
  equal(share(obj, 4), nil, "base owners are on the map already")
  equal(share(obj, 5), nil, "so are neutral bases")
  equal(share(obj, 6), nil, "and the game's own status text")
  equal(share(obj, 7), "/i Farm resets in ~45s", "a reset")
  sim.chatEditing = false
  env.ChatFrame_OpenChat(string.rep("x", 240))
  shiftUp(sim, obj.rows[1])
  equal(sim.chatDraft, string.rep("x", 240), "a full draft is left alone")
  assert(sim.messages[#sim.messages]:find("Not enough room", 1, true), "and the player is told")
end)

t.test("the battleground preview prints a shared sample instead of sending", function()
  local sim = new("retail", {})
  local T = sim.ns.Timers
  sim:command("bg test")
  assert(T.previewing and T.foreWin:IsShown(), "preview shows the forecast")
  sim:click(T.foreWin.block, "LeftButton", true)
  sim:click(T.resWin.rows[1], "LeftButton", true)
  equal(#sim.chat, 0, "nothing is sent")
  equal(sim.chatDraft, nil, "nothing reaches the chat box")
  assert(sim.messages[#sim.messages]:find("Sample, not sent: Alliance res at Stables in 12s", 1, true),
    "the sample line is printed: " .. tostring(sim.messages[#sim.messages]))
  assert(T.sampleShared, "the guide can see it")
  sim:command("bg test stop")
end)

t.finish("Battleground sharing: " .. t.tests .. " tests")
