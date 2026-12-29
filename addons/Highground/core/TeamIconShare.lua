local _, ns = ...
local Core, Comms = ns.Core, ns.Comms
local Read, Call = ns.Util.read, ns.Util.call

---------------------------------------------------------------------------
-- Team icons go from the group leader to the group (prefix HighgroundG,
-- the party or raid channel of your own group). Only the leader sends, and
-- only outside a match: the game drops addon messages there. Members keep
-- what they received, so icons set before a battleground stay in it.
--   1:REV:I/N:RULE:key,icon,color;...  part I of N of the leader's change
--                                     REV (RULE is always "": automatic
--                                     icons are each player's choice now;
--                                     a RULE from older leaders is ignored)
--   R                                 a member asks for them (joined, reloaded)
-- Once all parts of a change from the current leader arrived, they replace
-- the member's icons. Older versions ignore the prefix.
---------------------------------------------------------------------------
Core.TEAM_ICON_PREFIX = "HighgroundG"
Core.TEAM_ICON_SEND_DELAY = 0.3 -- seconds: edits in a row go out together
Core.TEAM_ICON_RESEND = 5 -- seconds between sends for requests and newcomers
Core.TEAM_ICON_RETRY = 5 -- seconds between attempts while the game refuses
Core.TEAM_ICON_MAX_PARTS = 20
-- Even two 96-byte keys with legacy DEATHKNIGHT marks fit together,
-- so 40 members need at most 20 parts including on older receivers.
local BODY = 224

local function Leader()
  return Read(UnitIsGroupLeader, "player", LE_PARTY_CATEGORY_HOME) == true
end

local function InMatch()
  local _, kind = Call(IsInInstance)
  return kind == "pvp" or kind == "arena"
end

-- Your own group's channel; nil outside a group.
local function Channel()
  if Read(IsInGroup, LE_PARTY_CATEGORY_HOME) ~= true then return end
  return Read(IsInRaid, LE_PARTY_CATEGORY_HOME) == true and "RAID" or "PARTY"
end

local function Key(name)
  local canon = ns.Network.Name(name)
  return canon and canon:lower()
end

-- The hand marks of current members, in message-sized parts.
local parts, list, keys = {}, {}, {}
local function Parts(marks)
  wipe(parts); wipe(list); wipe(keys)
  for key in pairs(Core.TeamIconMembers()) do
    if marks[key] and ns.Network.Name(key) then keys[#keys + 1] = key end
  end
  table.sort(keys)
  local len = 0
  for _, key in ipairs(keys) do
    local m = marks[key]
    if type(m) == "table" and Core.ValidTeamIcon(m.icon) then
      local token = key .. "," .. m.icon .. "," .. Core.TeamIconColorIndex(m.color)
      if len > 0 and len + #token + 1 > BODY then
        parts[#parts + 1] = table.concat(list, ";")
        wipe(list); len = 0
      end
      list[#list + 1], len = token, len + #token + 1
    end
  end
  parts[#parts + 1] = table.concat(list, ";")
end

-- One pending send or request. A leader edit can overtake a delayed
-- resend, and a successful send leaves no old retry behind.
local alarm, action, due
local sentAt, requestedAt = -math.huge, -math.huge
local part, revision, route
local function Stop()
  if alarm then alarm.Stop() end
  action, due = nil, nil
end

local function Fire()
  local run = action
  action, due = nil, nil
  run()
end

local function Schedule(delay, fn)
  local at = GetTime() + delay
  if action == fn and due <= at then return end
  alarm = alarm or ns.Util.Delay("team icon message", true)
  action, due = fn, at
  if alarm.Start(delay, Fire) == false then Stop() end
end

local function Available()
  return Core.db and not ns.STANDBY and Comms.CanSend() and not InMatch() and Channel()
end

-- Keep the unsent part when throttled halfway through a large raid.
-- A roster change or edit invalidates that snapshot.
local function SendNow()
  local channel = Available()
  if not channel or not Leader() then part = nil; return end
  if Comms.Blocked() then return Schedule(Core.TEAM_ICON_RETRY, SendNow) end
  local rev, marks = Core.TeamIconState()
  if not part or revision ~= rev or route ~= channel then
    Parts(marks)
    part, revision, route = 1, rev, channel
  end
  while part <= #parts do
    local text = string.format("1:%d:%d/%d::%s", rev, part, #parts, parts[part])
    local ok, result = Comms.Send(Core.TEAM_ICON_PREFIX, text, channel)
    if not ok then
      if Comms.Final(result) then part = nil; return end
      return Schedule(Core.TEAM_ICON_RETRY, SendNow)
    end
    part = part + 1
  end
  part, sentAt = nil, GetTime()
end

function Core.ShareTeamIcons()
  part = nil
  Schedule(Core.TEAM_ICON_SEND_DELAY, SendNow)
end

local function Resend()
  if not Leader() or InMatch() or action == SendNow then return end
  Schedule(math.max(Core.TEAM_ICON_SEND_DELAY, sentAt + Core.TEAM_ICON_RESEND - GetTime()), SendNow)
end

function Core.RequestTeamIcons()
  local channel = Available()
  if not channel or Leader() or GetTime() - requestedAt < Core.TEAM_ICON_RESEND then return end
  if Comms.Blocked() then return Schedule(Core.TEAM_ICON_RETRY, Core.RequestTeamIcons) end
  local ok, result = Comms.Send(Core.TEAM_ICON_PREFIX, "R", channel)
  if ok then requestedAt = GetTime()
  elseif not Comms.Final(result) then Schedule(Core.TEAM_ICON_RETRY, Core.RequestTeamIcons) end
end

local function Member(sender)
  local want = Key(sender)
  if not want then return end
  for key, unit in pairs(Core.TeamIconMembers()) do
    if Key(key) == want then return key, unit end
  end
end

local incoming, expiry
local lastFrom, lastRev
local function Discard()
  incoming = nil
  if expiry then expiry.Stop() end
end

local function Incomplete()
  Discard()
  Core.RequestTeamIcons()
end

-- Validate a whole update before replacing any visible marks. New icons
-- unknown to this version can coexist with the ones we understand.
local function Decode(snapshot)
  local marks, seen, now, count = {}, {}, time(), 0
  for k = 1, snapshot.n do
    local body = snapshot[k]
    if body == "" and snapshot.n == 1 then return marks end
    for token in (body .. ";"):gmatch("(.-);") do
      local key, icon, color = token:match("^([^,]+),(%w+),(%d+)$")
      key, color = key and ns.Network.Name(key), tonumber(color)
      if not key or seen[key:lower()] or not color or color < 1 or color > #Core.TEAM_ICON_COLORS then return end
      count = count + 1
      if count > 40 then return end
      seen[key:lower()] = true
      if Core.ValidTeamIcon(icon) then marks[key] = { icon = icon, color = color, t = now } end
    end
  end
  if next(marks) then return marks end
end

-- Compare positions on the revision counter, including a wrap back to 1.
local function Older(rev, previous)
  local range = Core.TEAM_ICON_MAX_REV + 1
  return (rev - previous) % range >= range / 2
end

function Core.ReceiveTeamIcons(text, channel, sender)
  if not Core.db or not ns.Util.plain(text) or type(text) ~= "string" or #text > 255 or InMatch()
    or (channel ~= "PARTY" and channel ~= "RAID") or channel ~= Channel() or Core.IsMe(sender) then return end
  local from, unit = Member(sender)
  if not from then return end
  if text == "R" then return Resend() end
  if Leader() or Read(UnitIsGroupLeader, unit, LE_PARTY_CATEGORY_HOME) ~= true then return end
  local rev, i, n, body = text:match("^1:(%d+):(%d+)/(%d+):%l*:(.*)$")
  rev, i, n = tonumber(rev), tonumber(i), tonumber(n)
  if not (rev and rev <= Core.TEAM_ICON_MAX_REV and i and n and i >= 1 and i <= n and n <= Core.TEAM_ICON_MAX_PARTS) then return end
  if lastFrom == from and Older(rev, lastRev) or incoming and incoming.from == from and Older(rev, incoming.rev) then return end
  if not incoming or incoming.from ~= from or incoming.rev ~= rev or incoming.n ~= n then
    Discard()
    incoming = { from = from, rev = rev, n = n, count = 0 }
  end
  if incoming[i] == body then return end
  if not incoming[i] then incoming.count = incoming.count + 1 end
  incoming[i] = body
  if incoming.count < n then
    expiry = expiry or ns.Util.Delay("incomplete team icons", true)
    expiry.Start(Core.TEAM_ICON_RETRY * 2, Incomplete)
    return
  end
  local marks = Decode(incoming)
  Discard()
  if not marks then return end
  if action == Core.RequestTeamIcons then Stop() end
  lastFrom, lastRev = from, rev
  Core.ReplaceTeamIcons(from, marks)
end

Comms.Listen(Core.TEAM_ICON_PREFIX, function(text, channel, sender)
  Core.ReceiveTeamIcons(text, ns.Util.value(channel), sender)
end, "team icons", "battlegrounds")

local roster = {}
local function Reset()
  Stop(); Discard()
  wipe(roster)
  part, lastFrom, lastRev = nil, nil, nil
  sentAt, requestedAt = -math.huge, -math.huge
end

local function Changed()
  Reset()
  if InMatch() then return end
  if Leader() then Resend() else Schedule(2, Core.RequestTeamIcons) end
end

-- A departure and a join can arrive in a single roster event.
local function Roster()
  if not Channel() then Reset(); return end
  if InMatch() or not Leader() then return end
  local current = Core.TeamIconMembers()
  local added
  for key in pairs(roster) do
    if not current[key] then roster[key], part = nil, nil end
  end
  for key in pairs(current) do
    if not roster[key] then roster[key], part, added = true, nil, true end
  end
  if added then Resend() end
end

ns.Scope.Listen(Reset)
ns.Util.Events({
  GROUP_ROSTER_UPDATE = Roster,
  GROUP_JOINED = Changed, PARTY_LEADER_CHANGED = Changed,
  GROUP_LEFT = function() if not Channel() then Reset() end end,
  PLAYER_ENTERING_WORLD = function()
    if not Channel() or InMatch() then Reset(); return end
    if Leader() then Resend() else Schedule(3, Core.RequestTeamIcons) end
  end,
}, "team icon sharing", "battlegrounds")
