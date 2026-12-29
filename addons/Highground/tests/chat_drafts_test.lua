-- Run from addons/Highground with luajit tests/chat_drafts_test.lua.
local t = dofile("../../tools/harness.lua")("chat drafts")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function submit(s, cmd)
  local input = "/hg " .. cmd
  s.env.ChatFrame_OpenChat(input)
  local edit = s.env.ChatEdit_GetActiveWindow()
  s:command(cmd)
  t.equal(s.chatDraft, input, "the submitted command is still intact")
  edit:SetText("")
  s.chatEditing = false
end

local function untouched(s)
  t.equal(#s.chat, 0, "the player chooses whether to send")
  s:assertHealthy()
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " profile links survive normal slash cleanup and absent timers", function()
    local s = new(client, {})
    submit(s, "profile share")
    s:advance(0.1)
    assert(s.chatDraft:find("^%[HGP:"), "link appears after cleanup")
    s.env.C_Timer = nil
    submit(s, "profile share general")
    s:advance(0.1)
    assert(s.chatDraft:find("^%[HGP:"), "fallback timer prepares the next one")
    untouched(s)
  end)

  t.test(client .. " only the latest pending draft may use the chat box", function()
    local s = new(client, {})
    s:command("bounty add 1 Rival")
    s:command("bounty add 2 Other")
    submit(s, "bounty share Rival")
    submit(s, "bounty share Other")
    s:advance(0.1)
    assert(s.chatDraft:find("Other", 1, true) and not s.chatDraft:find("Rival", 1, true))
    submit(s, "bounty share Other")
    submit(s, "profile share")
    s:advance(0.1)
    assert(s.chatDraft:find("^%[HGP:") and not s.chatDraft:find("HGB", 1, true))
    untouched(s)
  end)

  t.test(client .. " new text or a new chat must not acquire a queued link", function()
    local s = new(client, {})
    s:command("bounty add 20 Rival")
    for _, cmd in ipairs({ "bounty share Rival", "profile share" }) do
      submit(s, cmd)
      s.env.ChatFrame_OpenChat("/w Friend unrelated")
      s:advance(0.1)
      t.equal(s.chatDraft, "/w Friend unrelated", "the new conversation is untouched")
      assert(s.messages[#s.messages]:find("Chat changed", 1, true), "reason for cancellation")
    end
    untouched(s)
  end)

  t.test(client .. " switching the whisper recipient cancels the link even with the same text", function()
    local s = new(client, {})
    s.env.ChatFrame_OpenChat("Review")
    local edit = s.env.ChatEdit_GetActiveWindow()
    local recipient = "Friend"
    edit.GetChatType = function() return "WHISPER" end
    edit.GetTellTarget = function() return recipient end
    s:command("profile share")
    recipient = "Other"
    s:advance(0.1)
    t.equal(s.chatDraft, "Review", "no link for a different recipient")
    untouched(s)
  end)

  t.test(client .. " an immediate share supersedes the queued slash command", function()
    local s = new(client, {})
    s:command("bounty add 4 Rival")
    submit(s, "bounty share Rival")
    local w = s.ns.Options.Profiles.ShowExport("nearby")
    w.actions.chat:Click()
    local text = assert(s.chatDraft)
    assert(text:find("^%[HGP:"), "UI share prepares only the profile")
    s:advance(0.1)
    t.equal(s.chatDraft, text, "the older command is no longer pending")
    untouched(s)
  end)

  t.test(client .. " a queued link cannot silently change to another reward", function()
    local s = new(client, {})
    local B = s.ns.Bounty
    local b = assert(B.Add("Rival", 10))
    submit(s, "bounty share Rival")
    b.gold = 40
    s:advance(0.1)
    t.equal(s.chatDraft, "", "changed in place")
    assert(s.messages[#s.messages]:find("bounty changed", 1, true), "review the new terms")
    submit(s, "bounty share Rival")
    assert(B.Remove("Rival"))
    assert(B.Add("Rival", 40))
    s:advance(0.1)
    t.equal(s.chatDraft, "", "same name and terms but a new entry")
    submit(s, "bounty share Rival")
    B.Entry("Rival").expiresAt = B.Public.Now() - 1
    s:advance(0.1)
    t.equal(s.chatDraft, "", "expired")
    untouched(s)
  end)

  t.test(client .. " the command and visible sharing action reject expired offers", function()
    local s = new(client, {})
    local B = s.ns.Bounty
    local b = assert(B.Add("Rival", 15))
    local w = assert(B.Exchange.Show(b, "private"))
    assert(w.actions.chat:IsVisible(), "chat button ready")
    b.expiresAt = B.Public.Now() - 1
    w.actions.chat:Click()
    t.equal(s.chatDraft, nil, "click during the window refresh interval")
    submit(s, "bounty share Rival")
    s:advance(0.1)
    t.equal(s.chatDraft, "", "expired before the command")
    untouched(s)
  end)

  t.test(client .. " a chat lock or a disabled module cancels an outstanding request", function()
    local s = new(client, {})
    s:command("bounty add 30 Rival")
    submit(s, "bounty share Rival")
    s.env.C_ChatInfo.InChatMessagingLockdown = function() return true end
    s:advance(0.1)
    t.equal(s.chatDraft, "", "locked")
    s.env.C_ChatInfo.InChatMessagingLockdown = function() return false end
    submit(s, "bounty share Rival")
    local active = s.ns.Modules.Active
    s.ns.Modules.Active = function(key) return key ~= "bounties" and active(key) end
    s:advance(0.1)
    t.equal(s.chatDraft, "", "disabled")
    untouched(s)
  end)
end

t.finish("Chat drafts: " .. t.tests .. " tests, " .. t.failures .. " failures")
