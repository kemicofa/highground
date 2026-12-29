local t = dofile("../../tools/harness.lua")("chat adapters")
local function new()
  local env = setmetatable({}, { __index = _G })
  env._G = env
  local ns = {}
  for _, path in ipairs({ "libs/core/Util.lua", "libs/core/Text.lua", "libs/core/Events.lua", "libs/core/Chat.lua" }) do
    setfenv(assert(loadfile(path)), env)("Highground", ns)
  end
  return ns, env
end

for _, modern in ipairs({ false, true }) do
  t.test((modern and "modern" or "legacy") .. " APIs preserve drafts and reject overflow without sending", function()
    local ns, env = new()
    local text, editing, opened = "", false, 0
    local edit = { GetText = function() return text end, Insert = function(_, value) text = text .. value end }
    local function active() return editing and edit end
    local function open(value) text, editing, opened = value, true, opened + 1 end
    if modern then env.ChatFrameUtil = { GetActiveWindow = active, OpenChat = open }
    else env.ChatEdit_GetActiveWindow, env.ChatFrame_OpenChat = active, open end
    assert(ns.Chat.Draft("[TEST:first]"))
    t.equal(opened, 1, "new draft opened")
    assert(ns.Chat.Draft("[TEST:second]"))
    t.equal(text, "[TEST:first] [TEST:second]", "existing draft retained")
    text = ""
    assert(ns.Chat.Draft("empty"))
    t.equal(text, "empty", "no space prepended to an empty draft")
    text = string.rep("a", 250)
    assert(ns.Chat.Draft("1234"))
    local full = text
    local ok, reason = ns.Chat.Draft("x")
    t.equal(ok, nil, "overflow rejected")
    t.equal(reason, "full", "actionable overflow reason")
    t.equal(text, full, "full draft unmodified")
    t.equal(opened, 1, "existing drafts never replaced")
    editing = false
    ok, reason = ns.Chat.Draft(string.rep("a", 256))
    t.equal(ok, nil, "oversized new draft rejected")
    t.equal(reason, "full", "same limit without an active draft")
    t.equal(opened, 1, "oversized draft never opened")
    ok, reason = ns.Chat.Draft(string.rep("x", 250), "/raid ")
    t.equal(ok, nil, "the channel counts toward a new draft")
    t.equal(reason, "full", "the prefixed draft would overflow")
    t.equal(opened, 1, "overflow never opens a partial draft")
    assert(ns.Chat.Draft(string.rep("x", 249), "/raid "))
    t.equal(#text, 255, "a prefixed draft may fill the chat box exactly")
  end)
end

t.test("appending preserves a selected draft and respects byte and letter limits", function()
  local ns, env = new()
  local text, selected, cursor = "óne", true, 0
  local edit = {}
  env.ChatEdit_GetActiveWindow = function() return edit end
  function edit:GetText() return text end
  function edit:HighlightText(a, b) selected = a ~= b end
  function edit:SetCursorPosition(at) cursor = at end
  function edit:Insert(s)
    if selected then text = s else text = text:sub(1, cursor) .. s .. text:sub(cursor + 1) end
  end
  function edit:GetMaxBytes() return 7 end
  function edit:GetMaxLetters() return 5 end
  local ok, why = ns.Chat.Draft("界")
  t.equal(why, "full", "the byte limit counts the whole character")
  assert(not ok and selected and cursor == 0, "overflow does not move the cursor")
  ok, why = ns.Chat.Draft("AB")
  t.equal(why, "full", "the edit box has its own character limit")
  assert(not ok and selected and cursor == 0, "no selection changed")
  assert(ns.Chat.Draft("é"))
  t.equal(text, "óne é", "the link goes after the complete draft even with text selected")
  function edit:GetMaxBytes() return 0 end
  function edit:GetMaxLetters() return 0 end
  assert(ns.Chat.Draft("!!"))
  t.equal(text, "óne é !!", "zero limits use the chat budget")
end)

t.test("unreadable chats and rejected writes leave the draft alone", function()
  local ns, env = new()
  local open, writes = 0, 0
  local function blocked() error("declined") end
  local edit = { GetText = blocked, Insert = function() writes = writes + 1 end }
  env.ChatFrame_OpenChat = function() open = open + 1 end
  local function rejected()
    local ok, reason = ns.Chat.Draft("link")
    t.equal(ok, nil, "no success")
    t.equal(reason, "unavailable", "explain unavailable chat")
  end
  env.ChatEdit_GetActiveWindow = function() end
  env.CHAT_FOCUS_OVERRIDE = { SetText = function() writes = writes + 1 end }
  rejected()
  env.CHAT_FOCUS_OVERRIDE = nil
  env.ChatEdit_GetActiveWindow = blocked
  rejected()
  env.ChatEdit_GetActiveWindow = function() return edit end
  rejected()
  edit.GetText = function() return "protected" end
  env.issecretvalue = function(value) return value == "protected" end
  rejected()
  edit.GetText = function() return "draft" end
  edit.SetCursorPosition = blocked
  rejected()
  edit.SetCursorPosition, edit.Insert = nil, blocked
  rejected()
  edit.Insert = function() return false end
  rejected()
  t.equal(writes + open, 0, "no insertion into a hidden or unavailable draft")
  env.ChatEdit_GetActiveWindow, env.ChatFrame_OpenChat = nil, blocked
  rejected()
  env.ChatFrame_OpenChat = function() return false end
  rejected()
end)

t.test("a client silently shortening an insertion restores the original text", function()
  local ns, env = new()
  local text = "Keep this"
  local edit = {
    GetText = function() return text end,
    SetText = function(_, value) text = value end,
    Insert = function(_, add) text = text .. add:sub(1, 3) end,
  }
  env.ChatEdit_GetActiveWindow = function() return edit end
  local ok, why = ns.Chat.Draft("[TEST:123]")
  t.equal(ok, nil, "no success")
  t.equal(why, "full", "the caller can explain the overflow")
  t.equal(text, "Keep this", "partial link removed")
end)

t.test("missing chat APIs leave a share unavailable", function()
  local ns = new()
  local ok, reason = ns.Chat.Draft("token")
  t.equal(ok, nil, "unavailable")
  t.equal(reason, "unavailable", "caller can explain the failure")
end)

t.test("a match's chat lockdown leaves the chat box alone: Enter would send nothing", function()
  local ns, env = new()
  local opened = 0
  env.ChatFrameUtil = { GetActiveWindow = function() end, OpenChat = function() opened = opened + 1 end }
  env.C_ChatInfo = { InChatMessagingLockdown = function() return true end }
  local ok, reason = ns.Chat.Draft("[TEST:token]")
  t.equal(ok, nil, "refused")
  t.equal(reason, "locked", "caller can explain the match")
  t.equal(opened, 0, "no chat box opened")
end)

t.test("macro lines keep one line of plain text within the chat limit", function()
  local ns, env = new()
  t.equal(ns.Chat.Macro("/i ", "  Farm\n/cast X|cffff0000red|r  "), "/i Farm /cast X cffff0000red r", "line breaks and escape codes go")
  t.equal(ns.Chat.Macro(nil, "hello"), "/s hello", "say by default")
  t.equal(ns.Chat.Macro("/s ", " \t "), nil, "nothing to send")
  t.equal(ns.Chat.Macro("/s ", nil), nil, "no text")
  local long = ns.Chat.Macro("/raid ", string.rep("é", 200)) -- 255 bytes would end inside a character
  t.equal(#long, 254, "within the chat limit")
  t.equal(long:sub(-2), "é", "cut on a character boundary")
  for _, char in ipairs({ "é", "界", "🌍" }) do
    local fits = "/s " .. string.rep("a", 252 - #char) .. char
    t.equal(ns.Chat.Macro(nil, fits:sub(4) .. "x"), fits, "retain a complete character at byte 255")
    for remaining = 1, #char - 1 do
      local prefix = string.rep("a", 252 - remaining)
      t.equal(ns.Chat.Macro(nil, prefix .. char), "/s " .. prefix, "omit a partial character")
    end
  end
  env.issecretvalue = function(v) return v == "secret" end
  t.equal(ns.Chat.Macro("/s ", "secret"), nil, "secret text is never sent")
end)

t.test("link filters preserve unrelated text, secret values and all chat arguments", function()
  local ns, env = new()
  local secret, formatted = "[TEST:secret]", 0
  env.issecretvalue = function(value) return value == secret end
  local filter = ns.Chat.LinkFilter("%[TEST:([^%[%]]+)%]", function(payload)
    formatted = formatted + 1
    if payload == "valid" then return "|Haddon:Test:valid|h[Label]|h" end
  end)
  local function check(...)
    t.equal(select("#", ...), 5, "nil chat arguments preserved")
    local hide, text, sender, empty, tail = ...
    t.equal(hide, false, "chat remains visible")
    t.equal(text, "Before |Haddon:Test:valid|h[Label]|h [TEST:future] after", "only supported tokens linked")
    t.equal(sender, "Sender-Realm", "sender retained")
    t.equal(empty, nil, "nil retained")
    t.equal(tail, "tail", "trailing argument retained")
  end
  check(filter(nil, "CHAT_MSG_SAY", "Before [TEST:valid] [TEST:future] after", "Sender-Realm", nil, "tail"))
  t.equal(filter(nil, nil, secret), nil, "secret message untouched")
  t.equal(filter(nil, nil, {}), nil, "non-string message untouched")
  t.equal(formatted, 2, "invalid inputs never reach feature formatting")
end)

for _, modern in ipairs({ false, true }) do
  t.test((modern and "modern" or "legacy") .. " link hooks install once, retry missing APIs and respect standby", function()
    local ns, env = new()
    local filters, hooks, clicked = {}, {}, {}
    local function filter() end
    local function onLink(link) clicked[#clicked + 1] = link end
    t.equal(ns.Chat.InstallLinks(filter, onLink, "test link"), false, "no APIs yet")
    local function add(event, callback)
      filters[event] = filters[event] or {}
      table.insert(filters[event], callback)
    end
    if modern then env.ChatFrameUtil = { AddMessageEventFilter = add }
    else env.ChatFrame_AddMessageEventFilter = add end
    env.SetItemRef = function() end
    env.hooksecurefunc = function(name, callback)
      t.equal(name, "SetItemRef", "hooks existing link handling")
      hooks[#hooks + 1] = callback
    end
    ns.STANDBY = true
    t.equal(ns.Chat.InstallLinks(filter, onLink, "test link"), false, "standby is inert")
    t.equal(next(filters), nil, "standby adds no filters")
    ns.STANDBY = false
    assert(ns.Chat.InstallLinks(filter, onLink, "test link"))
    assert(ns.Chat.InstallLinks(filter, onLink, "test link"))
    local count = 0
    for _, list in pairs(filters) do
      count = count + 1
      t.equal(#list, 1, "one filter per channel")
      t.equal(list[1], filter, "feature filter preserved")
    end
    t.equal(count, 17, "every supported chat channel")
    t.equal(#hooks, 1, "one link hook")
    hooks[1]("addon:Test:valid")
    t.equal(clicked[1], "addon:Test:valid", "link forwarded")
    local function broken() error("bad link") end
    assert(ns.Chat.InstallLinks(function() end, broken, "broken link"))
    hooks[2]("addon:Broken")
    t.equal(ns.Util.GuardStats["broken link"].errors, 1, "feature failure is guarded")
  end)
end

t.finish("Chat adapters: " .. t.tests .. " tests, " .. t.failures .. " failures")
