local _, ns = ...
local Core, P, Codec = ns.Core, ns.Options.Profiles, ns.Codec
local Chat, Comms = ns.Chat, ns.Comms
local Share = { PREFIX = "HighgroundP", receiving = ns.Async.New(), sending = ns.Async.New() }
P.Chat = Share

-- A short chat token identifies an immutable export held by the sender.
-- Clicking requests it by whisper; only the requested sender/id can complete
-- it. Receipt adds it to the profile list under the sender's character name,
-- never applies settings.
local LINK, MAX, CHUNK, TTL, TIMEOUT = "addon:HighgroundP:", 32768, 200, 1800, 90
local cache, serial = {}, 0
local prune = ns.Util.Delay("profile expiry")
local replies = ns.Util.Delay("profile replies")
local deadline = ns.Util.Delay("profile timeout", true)

local function Name(name)
  if type(name) ~= "string" or Core.issecret(name) or #name > 96 or name:find("[%c|:%[%]%%]") then return end
  local short, realm = name:match("^([^-]+)%-(.+)$")
  if short and not short:find("%d") and not short:match("^%s") and not short:match("%s$")
    and not realm:find("%s") and Core.Canon(name) == name then return name end
end

function Share.Decode(payload)
  if type(payload) ~= "string" or Core.issecret(payload) or #payload > 249 then return end
  local source, id, label = payload:match("^1:([%w+/=]+):(%x+%-%x+):([%w+/=]+)$")
  if not source or #id > 32 then return end
  source, label = Codec.Decode64(source), Codec.Decode64(label)
  if not Name(source) or not label or #label > 40 or label:find("[%c|]") or not P.CleanName(label) then return end
  return { source = source, id = id, label = label }
end

local function Prune()
  local now, earliest = GetTime()
  for id, item in pairs(cache) do
    local expires = item.at + TTL
    if now >= expires then cache[id] = nil
    elseif not earliest or expires < earliest then earliest = expires end
  end
  -- Refreshing an existing link can extend its lifetime. One pending wake-up
  -- covers every export and reschedules against the earliest remaining one.
  if earliest and not prune.pending then prune.Start(earliest - now + 0.05, Prune) end
end

-- Put a link to this character's settings for addon in the chat box.
function Share.ToChat(addon)
  if not Comms.CanSend() then return false, ns.Locale:Get("highground.profilesharing.chat_sharing_is_unavailable_use_export_to.2cef83") end
  local source = Name(Core.CanonUnit("player"))
  if not source then return false, ns.Locale:Get("highground.profilesharing.your_character_name_is_not_available_yet.7536f7") end
  local text = ns.CharacterSettings.Export(addon or "battlegrounds")
  if not text then return false, ns.Locale:Get("highground.profilesharing.this_saved_profile_could_not_be_shared.7a864f") end
  local label = P.CleanName(ns.Locale:Format("profiles.share.link", { name = ns.CharacterSettings.Name(), addon = P.AddonLabel(addon or "battlegrounds") }))
  if not label or label:find("%c") then return false, ns.Locale:Get("highground.profilesharing.give_the_profile_a_name_without_line.1a98ba") end
  if #text > MAX then return false, ns.Locale:Get("highground.profilesharing.this_profile_is_too_large_for_chat.7bb31c") end
  Prune()
  local count, existing = 0, nil
  for id, item in pairs(cache) do
    count = count + 1
    if item.text == text then existing = id end
  end
  if count >= 8 and not existing then return false, ns.Locale:Get("highground.profilesharing.eight_profiles_are_already_shared_wait_for.27ac59") end
  serial = serial + 1
  local id = existing or string.format("%x-%x", time(), math.floor(GetTime() * 1000) + serial)
  local payload = table.concat({ "1", Codec.Encode64(source), id, Codec.Encode64(label) }, ":")
  if not Share.Decode(payload) then return false, ns.Locale:Get("highground.profilesharing.these_profile_details_are_too_long_for.8c88f6") end
  local ok, problem = Chat.Draft("[HGP:" .. payload .. "]")
  if not ok then
    return false, problem == "full" and ns.Locale:Get("highground.profilesharing.not_enough_room_in_chat_send_or.7f1b2d")
      or problem == "locked" and ns.Locale:Get("shared.chat.locked") or ns.Locale:Get("highground.profilesharing.chat_is_not_available.9a9d1b")
  end
  cache[id] = { text = text, at = GetTime() }
  if not prune.pending then Prune() end
  return true, ns.Locale:Get("highground.profilesharing.link_added_to_chat_press_enter_to.b98ca4")
end

local function Send(text, target)
  Share.protocolProblem = nil
  if ns.Protocols then
    local compatible, problem = ns.Protocols.Allows("profiles", target, 1)
    if not compatible then Share.protocolProblem = problem; return false end
  end
  return Comms.Send(Share.PREFIX, text, "WHISPER", target)
end

local function Finish(attempt, state, message)
  if not Share.receiving:Finish(attempt, state, message) then return false end
  deadline.Stop()
  attempt.timer = nil
  attempt.value.parts = nil
  return true
end

function Share.Cancel() Finish(Share.receiving.current, "cancelled") end

local function Fail(attempt, message)
  if Finish(attempt, "failed", message) then Share.Progress(message, true) end
end

local function Progress(item, requested)
  local percent = math.floor(item.received / item.count * 100)
  -- The start and final review have their own messages. Even the largest
  -- transfer needs at most four intermediate chat lines.
  if not requested and percent < (item.reported or 0) + 20 then return end
  item.reported = percent
  Share.Progress(ns.Locale:Format("highground.profilesharing.receiving_profile_value2.bbf037",
    { value2 = percent }))
end

function Share.OnLink(link)
  if type(link) ~= "string" or Core.issecret(link) or link:sub(1, #LINK) ~= LINK or not Core.db then return end
  local offer = Share.Decode(link:sub(#LINK + 1))
  if not offer then return end
  local current = Share.receiving.current
  local active = current and current.value
  -- A second click while chunks are arriving should show progress and keep
  -- the first parts. A stalled request can still be retried from the link.
  if active and active.id == offer.id and active.source == offer.source and active.lastPart then
    if GetTime() - active.lastPart < 2 then return Progress(active, true) end
    -- Retain verified chunks if a slow sender is still working. A restarted
    -- sender repeats them, and Receive checks that the bytes still agree.
    offer.parts, offer.received, offer.bytes = active.parts, active.received, active.bytes
    offer.count, offer.reported, offer.lastPart = active.count, active.reported, GetTime()
  end
  Share.Cancel()
  Share.Review(nil, offer.source, offer.label)
  local attempt = Share.receiving:Start(offer)
  Prune()
  if offer.source == Core.CanonUnit("player") then
    if cache[offer.id] then
      Finish(attempt, "succeeded")
      return Share.Review(cache[offer.id].text, offer.source, offer.label)
    end
    return Fail(attempt, ns.Locale:Get("highground.profilesharing.this_link_has_expired_share_the_profile.0ca2c5"))
  end
  if not offer.parts then offer.parts, offer.received, offer.bytes = {}, 0, 0 end
  if not Send("1:R:" .. offer.id, offer.source) then
    return Fail(attempt, Share.protocolProblem or ns.Locale:Get("highground.profilesharing.could_not_request_this_profile_try_the.a30b8c"))
  end
  local function Timeout()
    if not Share.receiving:IsCurrent(attempt) then return end
    Fail(attempt, ns.Locale:Get("highground.profilesharing.profile_unavailable_the_sender_must_be_online.5f237f"))
  end
  attempt.timer = deadline.Start(TIMEOUT, Timeout)
end

-- A small independent allowance for status whispers lets a second reader
-- hear "busy" even in the frame that started the active upload. Pace a
-- raid's worth of additional replies with a single timer only on overflow.
local answered, answers, resetAt = {}, 0, 0
local queue, waiting = {}, {}
local function ResetReplies()
  for who in pairs(answered) do answered[who] = nil end
  answers, resetAt = 0, GetTime() + 1
end
local function Answer(id, sender, status)
  answered[sender], answers = id, answers + 1
  Send("1:E:" .. id .. ":" .. status, sender)
end
local function DrainReplies()
  ResetReplies()
  while #queue > 0 and answers < 3 do
    local sender = table.remove(queue, 1)
    local reply = waiting[sender]
    waiting[sender] = nil
    if reply then Answer(reply.id, sender, reply.status) end
  end
  if #queue > 0 then replies.Start(1, DrainReplies) end
end
local function Reply(id, sender, status)
  if #queue == 0 and GetTime() >= resetAt then ResetReplies() end
  local reply = waiting[sender]
  if reply then reply.id, reply.status = id, status; return end
  if answered[sender] == id then return end
  if answers < 3 then return Answer(id, sender, status) end
  if #queue >= 40 then return end
  queue[#queue + 1], waiting[sender] = sender, { id = id, status = status }
  if #queue == 1 then replies.Start(math.max(0.05, resetAt - GetTime()), DrainReplies) end
end

-- Only one reader owns the stream. Its deadline also releases the slot
-- when the client accepts a ticker but never delivers another tick.
local upload, uploading
local uploadDeadline = ns.Util.Delay("profile upload expiry", true)
local function EndUpload(attempt, state)
  if not attempt or attempt ~= uploading then return end
  Share.sending:Finish(attempt, state)
  uploadDeadline.Stop()
  upload.Stop()
  uploading, attempt.value.text = nil, nil
end

local function SendPart()
  local attempt = uploading
  if not Share.sending:IsCurrent(attempt) then return EndUpload(attempt, "cancelled") end
  local item = attempt.value
  local chunk = item.text:sub((item.part - 1) * CHUNK + 1, item.part * CHUNK)
  local sent, result = Send(table.concat({ "1:D", item.id, item.part, item.count, chunk }, ":"), item.sender)
  if sent then
    item.part, item.failures = item.part + 1, 0
  elseif Share.protocolProblem or Comms.Final(result) then item.failures = 3
  else item.failures = item.failures + 1 end
  if item.part > item.count then EndUpload(attempt, "succeeded")
  elseif item.failures >= 3 then EndUpload(attempt, "failed") end
end

local function Respond(id, sender)
  Prune()
  local current = Share.sending.current
  if current and current.value.sender == sender and current.value.id == id then return end
  if not cache[id] then return Reply(id, sender, "expired") end
  if current then return Reply(id, sender, "busy") end
  waiting[sender] = nil -- A retry won the slot before its queued busy reply.
  local item = { text = cache[id].text, sender = sender, id = id, part = 1, failures = 0 }
  item.count = math.ceil(#item.text / CHUNK)
  if uploading then EndUpload(uploading, "cancelled") end
  upload = upload or ns.Util.Ticker(0.4, SendPart, "profile send")
  local attempt = Share.sending:Start(item)
  uploading = attempt
  uploadDeadline.Start(TIMEOUT, function() EndUpload(attempt, "failed") end)
  -- Below the normal addon-message budget. Reuse the fallback frame.
  upload.Start()
end

function Share.Receive(text, channel, sender)
  if Core.issecret(channel) or channel ~= "WHISPER" or type(text) ~= "string" or Core.issecret(text) or #text > 255 then return end
  sender = Name(Core.Canon(sender))
  if not sender then return end
  local request = text:match("^1:R:(%x+%-%x+)$")
  if request and #request <= 32 then return Respond(request, sender) end
  local attempt = Share.receiving.current
  if not attempt then return end
  local item = attempt.value
  if sender ~= item.source then return end
  local id, problem = text:match("^1:E:(%x+%-%x+):(%a+)$")
  if id == item.id then
    if problem == "expired" then Fail(attempt, ns.Locale:Get("highground.profilesharing.this_link_has_expired_ask_the_sender.b7e179"))
    elseif problem == "busy" then Fail(attempt, ns.Locale:Get("highground.profilesharing.the_sender_is_sharing_another_profile_try.c6db50")) end
    return
  end
  local part, count, chunk
  id, part, count, chunk = text:match("^1:D:(%x+%-%x+):(%d+):(%d+):([%w+/=]+)$")
  if id ~= item.id then return end
  part, count = tonumber(part), tonumber(count)
  if not part or not count or count < 1 or count > math.ceil(MAX / CHUNK) or part < 1 or part > count
    or #chunk > CHUNK or (part < count and #chunk ~= CHUNK) or item.count and item.count ~= count then
    return Fail(attempt, ns.Locale:Get("highground.profilesharing.the_shared_profile_was_incomplete_ask_for.6e6f5b"))
  end
  if item.parts[part] then
    if item.parts[part] ~= chunk then Fail(attempt, ns.Locale:Get("highground.profilesharing.the_shared_profile_changed_during_transfer_ask.e09f5d")) end
    return
  end
  item.count, item.parts[part] = count, chunk
  item.received, item.bytes = item.received + 1, item.bytes + #chunk
  if item.bytes > MAX then return Fail(attempt, ns.Locale:Get("highground.profilesharing.the_shared_profile_is_too_large_ask.c029e8")) end
  item.lastPart = GetTime()
  if item.received == count then
    local text = table.concat(item.parts)
    if Finish(attempt, "succeeded") then Share.Review(text, item.source, item.label) end
  else Progress(item) end
end

Share.Filter = Chat.LinkFilter("%[HGP:([^%[%]]+)%]", function(payload)
  local offer = Share.Decode(payload)
  if not offer then return nil end
  return ns.Theme.TipHex("accent") .. "|H" .. LINK .. payload .. "|h["
    .. ns.Locale:Format("profile.chat.label", { name = offer.label }) .. "]|h|r"
end)

local function Install()
  Chat.InstallLinks(Share.Filter, Share.OnLink, "profile link")
end
Comms.Listen(Share.PREFIX, Share.Receive, "profile sharing")
ns.Util.Events({ PLAYER_LOGIN = Install }, "profile links")

-- A received profile joins the list under the sender's character name;
-- nothing changes until it is copied. Without text the transfer has started.
function Share.Review(text, source, label)
  if not text then return Share.Progress(ns.Locale:Format("profiles.share.receiving", { name = label })) end
  local ok, message, _, addon = ns.CharacterSettings.Import(text, source and source:match("^([^-]+)") or label)
  Share.Progress(message, not ok)
  if ok and ns.Options.ShowProfiles then ns.Options.ShowProfiles(addon) end
end
function Share.Progress(message) ns.Util.Say(message) end
