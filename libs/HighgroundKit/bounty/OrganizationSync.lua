local _, ns = ...
local B, O = ns.Bounty, ns.Organizations
local A, P = B.Organizations, ns.Bounty.Public

function A.Allowed(id, who, online)
  local org = A.ValidID(id) and O.Get(id)
  if not org or org.kind ~= "community" or not O.IsMember(id) then return false end
  local member = O.Member(id, who)
  return member ~= nil and (not online or member.online)
end

-- Community messages use roster-addressed addon whispers. The envelope
-- carries the native ID and social scope, never the selected UI board.
function A.CanSend(kind, value, id, who)
  if not A.Allowed(id, who, true) then return false end
  if kind == "offer" then
    if value.organization ~= id or value.audience == "private" or value.audience == "guild" then return false end
    local entry = B.Guild(id)[B.Key(value.name)]
    if entry and entry.state == "pending" and who ~= entry.by and not O.CanModerate(id, who) then return false end
  end
  if kind == "guildentry" then
    local payload = type(value.payload) == "string" and B.Scope.Unwrap(value.payload)
    local name = payload and payload:match("^%d:[ASKIL],([^,]+)")
    local entry = name and B.Guild(id)[B.Key(name)]
    if entry and entry.state == "pending" and who ~= entry.by and not O.CanModerate(id, who) then return false end
    local by, state
    if payload then by, state = payload:match("^%d:A,[^,]+,%d+,([^,]*),%d+,([PAR]),") end
    if by then
      if state == "P" and who ~= by and not O.CanModerate(id, who) then return false end
      if by ~= B.Me() and not O.CanModerate(id) then return false end
    end
  end
  return true
end

function A.PacketSource(kind, value)
  local source
  if kind == "offer" then source = value
  elseif kind == "claim" then source = P.Data().offers[value.pledge]
  elseif kind == "query" then
    local claim = P.Data().claims[value.id]
    source = claim and P.Data().offers[claim.pledge]
  elseif kind == "decision" or kind == "potreport" then source = B.Pot.Source(value.contract)
  elseif kind == "sighting" or kind == "potroot" then source = B.Pot.Source(value.id) end
  return source
end

function A.PacketAllowed(kind, value, organization)
  if kind ~= "offer" and kind ~= "claim" and kind ~= "query" and kind ~= "decision" and kind ~= "potreport" then return true end
  local source = A.PacketSource(kind, value)
  if organization then return source ~= nil and source.organization == organization end
  return not source or B.Pot.Audience(source) ~= "community"
end

function A.Delivery(kind, value, target)
  local source = A.PacketSource(kind, value)
  local id = source and source.organization
  if id and (B.Pot.Audience(source) == "community" or A.Allowed(id, target)) then return id end
end

function A.Broadcast(kind, value, id, target)
  if not A.Allowed(id, B.Me()) then return false end
  local queued = false
  O.RequestRoster(id)
  if target then
    local member = O.Member(id, target)
    if not member or member.name ~= target or member.name == B.Me() or not member.online then return false end
    return P.Enqueue(kind, value, member.name, id)
  end
  for _, member in ipairs(O.Members(id)) do
    if member.name ~= B.Me() and member.online then
      -- Enqueue checks capacity before preparation, then live permissions.
      queued = P.Enqueue(kind, value, member.name, id) or queued
    end
  end
  return queued
end

-- Only sync questions are interchangeable. Stop when the available slots
-- run out and start the next round at the next native member. Updates to
-- offers can still replace queued revisions even when no new slots remain.
local cursors = {}
function A.Request(id, limit)
  local org = A.ValidID(id) and O.Get(id)
  if not org then
    local _, state = O.List()
    return false, state == "loading" and "loading" or "unknown"
  end
  if org.kind ~= "community" then return false, "unknown" end
  if not P.ready or not P.CanSend() then return false, "paused" end
  local free = P.FreeSlots()
  limit = math.min(limit or free, free)
  if limit < 1 then return false, "busy" end
  O.RequestRoster(id)
  if not O.IsMember(id) then return false, "loading" end
  local me, asked, sent, eligible = B.Me(), {}, 0, false
  local value = { name = "1:Q", payload = B.Scope.Wrap("1:Q") }
  local position, state = O.VisitOnline(id, cursors[id], function(name)
    if name == me or asked[name] then return end
    eligible = true
    if P.Enqueue("guildentry", value, name, id) then
      asked[name], sent = true, sent + 1
      if sent >= limit then return false end
    end
  end)
  if state ~= "ready" then return false, state end
  cursors[id] = position
  if sent > 0 then return true end
  return false, eligible and "paused" or "offline"
end

function A.Send(text, id, target)
  if not P.ready or not A.Allowed(id, B.Me()) then return false end
  local queued = A.Broadcast("guildentry", { name = text, payload = B.Scope.Wrap(text) }, id, target)
  if target then return queued end
  -- A valid local action can be saved while every other member is offline.
  return queued or A.Member(id)
end

-- Community requests arrive by whisper. Unlike a guild broadcast, a
-- response to one member cannot satisfy a different member's request.
local replies = {}
function A.ScheduleReply(id, target, due)
  for _, r in ipairs(replies) do
    if r.organization == id and r.target == target then return end
  end
  if #replies < 128 then
    replies[#replies + 1] = { organization = id, target = target, due = due, expires = due + 120, heard = {} }
  end
end

-- Limit native lookups per tick. Rotate partial replies behind other
-- members and preserve their position while the queue is full.
function A.ReplyTick(now, send)
  if #replies == 0 then return end
  for i = #replies, 1, -1 do
    if now >= replies[i].expires then table.remove(replies, i) end
  end
  if #replies == 0 or not P.ready or P.FreeSlots() == 0 or not P.CanSend() then return end
  local refreshed = false
  for _ = 1, math.min(8, #replies) do
    local r = table.remove(replies, 1)
    if now >= r.due then
      if A.Allowed(r.organization, r.target, true) then
        if not refreshed and not r.offers then P.CheckFunds(false, true); refreshed = true end
        r = send(now, r)
      else
        local org = O.Get(r.organization)
        if org and org.kind == "community" and C_Club.AreMembersReady
          and ns.Util.read(C_Club.AreMembersReady, org.clubId) ~= true then
          r.due = now + 2
        else
          r = nil
        end
      end
    end
    if r then replies[#replies + 1] = r end
    if P.FreeSlots() == 0 then break end
  end
end

function A.ReplyOffers(reply)
  reply.offers = reply.offers or {}
  for id, p in pairs(P.Data().offers) do
    if not reply.offers[id] and p.organization == reply.organization and P.CanManage(p) then
      if P.FreeSlots() == 0 then return false end
      -- A pending offer can be private to someone else. Skip a refused
      -- offer without holding up the permitted entries on this board.
      P.Enqueue("offer", p, reply.target, reply.organization)
      reply.offers[id] = true
    end
  end
  return true
end

-- Approval and contributions have independent senders/queues. Keep a bounded
-- untrusted snapshot until the approved original arrives, then validate again.
local pendingOffers, replaying = {}, false
function A.DeferOffer(text, p, sender, organization)
  if p.by ~= sender or p.organization ~= organization or not A.Allowed(organization, sender) then return end
  local count, now = 0, GetTime()
  for id, item in pairs(pendingOffers) do
    if now - item.at > 120 then pendingOffers[id] = nil else count = count + 1 end
  end
  local key = organization .. ":" .. sender .. ":" .. p.id
  local old = pendingOffers[key]
  if old and (old.revision > p.revision or old.revision == p.revision and old.fundsRevision >= p.fundsRevision)
    or not old and count >= 64 then return end
  pendingOffers[key] = { text = text, sender = sender, organization = organization, contract = p.contract.id,
    revision = p.revision, fundsRevision = p.fundsRevision, at = old and old.at or now }
end

local function ReplayOffers()
  if replaying then return end
  replaying = true
  for key, item in pairs(pendingOffers) do
    local root = B.Pot.Source(item.contract)
    if GetTime() - item.at > 120 or not A.Allowed(item.organization, item.sender) then pendingOffers[key] = nil
    elseif root and root.state ~= "pending" then
      pendingOffers[key] = nil
      P.Decode(item.text, item.sender, "WHISPER")
    end
  end
  replaying = false
end
B.Listen("changed", ReplayOffers)
B.Listen("publicChanged", ReplayOffers)

-- Each community is asked for its list every two minutes. Native club
-- events reset the schedule, so idle ticks skip the organization list.
local synced, retry, nextSync, nextExpiry, listRetries = {}, {}, 0, 0, 0
function A.Sync()
  if not P.ready or not ns.Core.db then return end
  ReplayOffers()
  local now = GetTime()
  if now < nextSync then return end
  local present, due = {}, 0
  nextSync = now + 120
  local list, state = A.Discover()
  if state == "loading" and listRetries < 3 then
    listRetries = listRetries + 1
    nextSync = now + 5 * listRetries
  else listRetries = 0 end
  for _, org in ipairs(list) do
    if org.kind == "community" then
      present[org.id] = true
      if now >= (synced[org.id] or 0) then due = due + 1 end
    end
  end
  if due > 0 and now >= nextExpiry then B.Expire(); nextExpiry = now + 120 end
  for _, org in ipairs(list) do
    local id = org.id
    if org.kind == "community" then
      if now >= (synced[id] or 0) then
        -- Divide the current budget across all due communities. A large
        -- first community must not take every slot on each round.
        local _, reason = B.RequestSync(id, math.ceil(P.FreeSlots() / due))
        due = due - 1
        local attempts = retry[id] and retry[id].attempts or 0
        if (reason == "loading" or reason == "busy" or reason == "paused") and attempts < 3 then
          retry[id] = { attempts = attempts + 1, loading = reason == "loading" }
          synced[id] = now + 5 * retry[id].attempts
        else
          synced[id], retry[id] = now + 120, nil
        end
      end
      nextSync = math.min(nextSync, synced[id])
    end
  end
  if state == "ready" then
    for id in pairs(synced) do if not present[id] then synced[id], retry[id] = nil, nil end end
    for id in pairs(cursors) do if not present[id] then cursors[id] = nil end end
  end
end

O.Listen(function(event, clubID)
  if not P.ready then return end
  local id = type(clubID) == "number" and not ns.Util.secret(clubID) and "club:" .. clubID
  if event == "CLUB_SELF_MEMBER_ROLE_UPDATED" or event == "CLUB_MEMBER_ROLE_UPDATED"
    or event == "CLUB_REMOVED" or event == "CLUB_MEMBER_REMOVED" then
    for i = #P.outbox, 1, -1 do
      local item = P.outbox[i]
      local organization = item.context and item.context.organization
      if organization and (not id or id == organization) then table.remove(P.outbox, i) end
    end
  end
  if event == "CLUB_REMOVED" then
    if id then synced[id], retry[id], cursors[id] = nil, nil, nil end
    for i = #replies, 1, -1 do
      if not id or replies[i].organization == id then table.remove(replies, i) end
    end
  end
  if id and event == "CLUB_MEMBERS_UPDATED" and retry[id] and retry[id].loading
    and ns.Util.read(C_Club.AreMembersReady, clubID) == true then synced[id] = nil end
  if event ~= "CLUB_MEMBER_PRESENCE_UPDATED" and event ~= "CLUB_MEMBER_UPDATED" and event ~= "GUILD_ROSTER_UPDATE" then nextSync = 0 end
  A.Sync()
  B.Emit("updated")
end)
B.Listen("scope", function()
  wipe(synced); wipe(pendingOffers); wipe(cursors); wipe(retry); wipe(replies)
  nextSync, nextExpiry, listRetries = 0, 0, 0
end)
ns.Util.Every(5, A.Sync, "bounty organizations", "bounties")
