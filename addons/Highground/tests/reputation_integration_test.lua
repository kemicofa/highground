local t = dofile("../../tools/harness.lua")("reputation integration")
local F = dofile("tests/reputation/fixture.lua")
local bg = dofile("../../tools/wowsim/battleground/runtime.lua")
local test, equal = t.test, t.equal

for _, case in ipairs({ { "retail", 120100, "Owner" }, { "retail", 16001, "Owner Bright" }, { "cata", 40402, "Owner" } }) do
  test(case[1] .. " " .. case[2] .. " reloaded addon opens the same independent feature and storage", function()
    local original = F.new(case[3], { client = case[1], build = case[2], guild = case[1] == "cata" and "Test Guild" or nil })
    local w = F.W(original)
    local c = F.community(original)
    local name = case[2] == 16001 and "Enemy Bright" or "Enemy-Realm"
    w.Decide(c, F.target(original, name), "ban", { scamming = true }, "Shared decision")
    local main = F.new(case[3], { client = case[1], build = case[2], guild = case[1] == "cata" and "Test Guild" or nil, addon = "Highground", runtime = bg, database = w.Copy(w.db) })
    local embedded = F.W(main)
    equal(embedded.db.id, w.db.id, "same account identity")
    assert(embedded.Match(F.target(main, name)), "blacklist persists through reload")
    main:command("reputation")
    equal(embedded.UI.window:GetParent(), main.env.UIParent, "workspace opens separately")
    assert(not main.ns.Hub.win or not main.ns.Hub.win:IsVisible(), "command does not open configuration")
    main:command("reputation status")
    assert(main.messages[#main.messages]:find(embedded.Status(embedded.Get()), 1, true), "embedded commands dispatched")
    main:assertHealthy()
    local back = F.new(case[3], { client = case[1], build = case[2], guild = case[1] == "cata" and "Test Guild" or nil, database = embedded.Copy(embedded.db) })
    assert(F.W(back).Match(F.target(back, name)), "another reload retains entries")
  end)
end

test("workspace adapts its row count when resized", function()
  local main = F.new("Owner", { addon = "Highground", runtime = bg, configure = function(s) dofile("../../tools/wowsim/geometry.lua")(s) end })
  local w = F.W(main)
  local c = F.community(main)
  for i = 1, 20 do w.Decide(c, F.target(main, "Enemy" .. string.char(64 + i) .. "-Realm"), "ban", { toxic = true }, "") end
  main:command("reputation")
  w.UI.window:SetHeight(570)
  w.UI.Refresh()
  local f = w.UI.window
  local row = f.rows[w.UI.pageSize]
  local _, ry, _, rh = unpack(main.bounds(row))
  local _, fy, _, fh = unpack(main.bounds(f))
  assert(ry + rh < fy + fh - 44, "last row stays above footer")
  assert(w.UI.pageSize < 7, "smaller height reduces visible rows")
end)

for _, addon in ipairs({ "Highground" }) do
  test(addon .. ": Forever synchronization delivers whispers and acknowledgements to full names", function()
    local native = F.native("Owner Bright")
    native[42].members["Member-Realm"] = nil
    native[42].members["Moderator-Realm"] = nil
    native[42].members["Member Bright-Realm"] = {
      name = "Member Bright-Realm", memberId = 10, role = 4, presence = 1 }
    local opts = { addon = addon, build = 16001, runtime = addon == "Highground" and bg or nil, native = native }
    local owner, member = F.new("Owner Bright", opts), F.new("Member Bright", opts)
    local W, M, c = F.W(owner), F.W(member), F.community(owner)
    assert(W.Decide(c, F.target(owner, "Enemy Bright-Realm"), "ban", { toxic = true }, "Public reason"))
    local followed = F.join(owner, member, c)
    assert(M.Match(F.target(member, "Enemy Bright-Realm")), "snapshot arrives over native Forever addresses")
    local report = assert(M.Submit(followed, F.target(member, "Other Bright-Realm"), { scamming = true }, "Private note"))
    F.pump({ owner, member }, 45)
    equal(c.reports[report.id].note, "Private note", "authorized moderator receives the report")
    equal(M.db.pending[report.id], nil, "acknowledgement retires the pending report")
    equal(c.reports[report.id].by, "Member Bright-Realm", "saved report keeps canonical identity")
    for _, source in ipairs({ owner, member }) do
      for _, packet in ipairs(source.sent) do
        if packet.channel == "WHISPER" then
          assert(packet.target == "Owner Bright" or packet.target == "Member Bright", "native address has no realm suffix")
        end
      end
      source:assertHealthy()
    end
  end)
end

for _, addon in ipairs({ "Highground" }) do
  test(addon .. ": reply settings save custom text and frequency and reset the message", function()
    local opts = { addon = addon, build = 16001, runtime = addon == "Highground" and bg or nil }
    local s = F.new("Owner Bright", opts)
    local W, c = F.W(s), F.community(s)
    if s.ns.Hub then s.ns.Options.OpenTool("reputation") else W.Open() end
    W.UI.SetMode("settings")
    local f = W.UI.window
    equal(f.replyInterval:GetValue(), 0, "every whisper selected on fresh installs")
    equal(f.replyText:GetText(), W.DEFAULT_REPLY, "default message is editable")
    f.replyText:SetText("Blocked by {organization} for {categories}.")
    f.replyInterval:SetValue(60)
    s:event("CLUB_MEMBER_PRESENCE_UPDATED", 42, 2)
    equal(f.replyText:GetText(), "Blocked by {organization} for {categories}.", "background updates preserve edits")
    assert(W.Decide(c, F.target(s, "Enemy Bright-Realm"), "ban", { scamming = true }, ""))
    s:event("CHAT_MSG_WHISPER", unpack(F.chat("Enemy Bright-Realm")))
    equal(s.chat[1].message, "[Highground Reputation] Blocked by Test community for Scamming.", "saved message is used")
    opts.database = W.Copy(W.db)
    local again = F.new("Owner Bright", opts)
    equal(F.W(again).ReplyInterval(), 60, "frequency persists through reload")
    equal(F.W(again).db.settings.replyText, W.db.settings.replyText, "message persists through reload")
    F.click(s, f.resetReply)
    equal(W.db.settings.replyText, "Blocked by {organization} for {categories}.", "the first click only asks for confirmation")
    equal(f.resetReply.label:GetText(), "Confirm reset", "the button says what a second click does")
    s:advance(6)
    equal(f.resetReply.label:GetText(), "Reset message", "an unconfirmed reset times out")
    F.click(s, f.resetReply)
    f.replyText:SetText("A newer message")
    assert(not f.resetReply:IsArmed(), "editing the message cancels the previous reset")
    F.click(s, f.resetReply)
    equal(W.db.settings.replyText, "A newer message", "the new text needs its own confirmation")
    F.click(s, f.resetReply)
    equal(f.replyText:GetText(), W.DEFAULT_REPLY, "reset restores the default message")
    equal(W.db.settings.replyText, nil, "reset clears the override")
    f.replyInterval:SetValue(0)
    s:event("CHAT_MSG_WHISPER", unpack(F.chat("Enemy Bright-Realm")))
    equal(#s.chat, 2, "every whisper immediately overrides the previous cooldown")
    f.toggles.reply:SetChecked(false)
    s:event("CHAT_MSG_WHISPER", unpack(F.chat("Enemy Bright-Realm")))
    equal(#s.chat, 2, "reply switch disables automatic messages")
    s:assertHealthy(); again:assertHealthy()
  end)
end

test("preference controls after a load error change nothing and raise no error", function()
  local saved = { version = 99, settings = { filter = true } }
  local s = F.new("Owner", { addon = "Highground", runtime = bg, database = saved })
  local W = F.W(s)
  assert(W.loadError and not W.ready, "newer saved data is not loaded")
  s.ns.Hub.Open("reputation-settings")
  local controls = s.ns.Options.byKey["reputation-settings"].preferences
  controls.toggles.filter.scripts.OnClick(controls.toggles.filter)
  controls.replyText:SetText("Changed")
  controls.replyText.scripts.OnTextChanged(controls.replyText)
  equal(saved.settings.filter, true, "saved data is untouched")
  s:assertHealthy()
end)

test("WoW Forever shares while the game reports outgoing messages restricted", function()
  local native = F.native("Owner Bright")
  native[42].members["Member-Realm"] = nil
  native[42].members["Moderator-Realm"] = nil
  native[42].members["Member Bright-Realm"] = { name = "Member Bright-Realm", memberId = 10, role = 4, presence = 1 }
  local owner = F.new("Owner Bright", { build = 16001, native = native })
  local member = F.new("Member Bright", { build = 16001, native = native })
  owner.addonLocked, member.addonLocked = true, true
  local W, M, c = F.W(owner), F.W(member), F.community(owner)
  assert(W.Decide(c, F.target(owner, "Enemy Bright-Realm"), "ban", { toxic = true }, "Public reason"))
  local mc = F.join(owner, member, c)
  assert(M.Match(F.target(member, "Enemy Bright-Realm")), "snapshot arrives despite the advisory flag")
  local r = assert(M.Submit(mc, F.target(member, "Other Bright-Realm"), { toxic = true }, "Advisory"))
  F.pump({ owner, member }, 45)
  assert(c.reports[r.id] and not M.db.pending[r.id], "report delivered and acknowledged")
  equal(M.Availability(mc.id).code, "ready", "the advisory flag does not show sharing as paused")
  member.chatLocked = true
  equal(M.Availability(mc.id).code, "restricted", "chat lockdown still pauses sharing")
  assert(M.Status(mc):find("paused by the game", 1, true))
end)

t.finish("Reputation integration: " .. t.tests .. " scenarios")
