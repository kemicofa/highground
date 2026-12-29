local _, ns = ...
local Core, Comms = ns.Core, ns.Comms

---------------------------------------------------------------------------
-- Capture sharing: other players' banner clicks may never reach the
-- client, so each Highground user announces their own capture to the team
-- (prefix HighgroundC, group channel):
--   1:S,secondsLeft*10,totalSeconds*10,base   (capture started)
--   1:E                                       (finished, failed or interrupted)
-- Received captures land in Core.logCaps, like teammate captures read from
-- the combat log: blue nameplate bar and a CAPPING row.
---------------------------------------------------------------------------
Core.CAP_PREFIX = "HighgroundC"
Core.CAP_SHARE_RETRY = 1

local sentStart, sentEnd, retry
local reading = {}

function Core.ResetCaptureShare()
  sentStart, sentEnd, retry = nil, nil, nil
end

-- Retry only transient refusals, and only the cast this attempt observed.
-- A stale callback must never end or announce a new cast in another match.
local function Send(text)
  local chan = ns.IsActive() and Core.db and Core.ShareOn() and Comms.CanSend() and Comms.GroupChannel()
  if not chan then return nil end
  if Comms.Blocked() then return false end
  local sent, result = Comms.Send(Core.CAP_PREFIX, text, chan)
  if sent then return true end
  if not Comms.Final(result) then return false end
end

local function Retry(start)
  if not (C_Timer and C_Timer.After) then return end
  local function Attempt()
    if retry ~= Attempt then return end
    retry = nil
    local c = Core.CaptureCastOf("player", reading)
    if start then
      if c and c.start == start then Core.ShareCaptureStart() end
    elseif not c and sentEnd and GetTime() < sentEnd then
      Core.ShareCaptureEnd()
    end
  end
  retry = Attempt
  C_Timer.After(Core.CAP_SHARE_RETRY, Attempt)
end

local function Place(s)
  -- A linked or colored landmark still has a useful plain display name.
  if s:find("|", 1, true) then
    s = s:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|H.-|h(.-)|h", "%1")
      :gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  end
  return (ns.Util.Clean(s):gsub("%c", ""))
end

function Core.ShareCaptureStart()
  if not (ns.IsActive() and Core.ShareOn()) then return end
  local c = Core.CaptureCastOf("player", reading)
  if not c or (c.start == sentStart and c.finish == sentEnd) then return end
  local total = math.floor((c.finish - c.start) * 10 + 0.5)
  local left = math.min(total, math.floor((c.finish - GetTime()) * 10 + 0.5))
  if left <= 0 then return end
  local node = ns.NodeForArea and ns.MyArea and ns.NodeForArea(ns.MyArea()) or ""
  local header = string.format("1:S,%d,%d,", left, total)
  local sent = Send(header .. ns.Text.ClipBytes(Place(node), 250 - #header))
  retry = nil
  if sent then
    sentStart, sentEnd = c.start, c.finish
  elseif sent == false and left > Core.CAP_SHARE_RETRY * 10 then
    Retry(c.start)
  end
end

function Core.ShareCaptureEnd()
  if not (sentEnd or retry) or Core.CaptureCastOf("player", reading) then return end
  retry = nil
  if sentEnd and Send("1:E") == false and GetTime() + Core.CAP_SHARE_RETRY < sentEnd then
    Retry()
  else
    Core.ResetCaptureShare()
  end
end

function Core.ReceiveCapture(text, sender)
  if not ns.IsActive() or not Core.plain(text) or type(text) ~= "string" or #text > 255 then return end
  local key = Core.CaptureKey(sender)
  if not key or Core.IsMe(key) or Core.enemies[key] then return end
  if text == "1:E" then
    Core.logCaps[key] = nil
    return
  end
  local left, total, node = text:match("^1:S,(%d+),(%d+),(.*)$")
  left, total = tonumber(left), tonumber(total)
  if not (left and total and left > 0 and left <= total and total <= Core.CAP_SHARE_MAX * 10) then return end
  local now, old = GetTime(), Core.logCaps[key]
  local start = now - (total - left) / 10
  -- A delayed retry for an older click must not overwrite a newer one.
  if old and old.shared and old.start > start + 0.2 then return end
  node = Place(node)
  Core.logCaps[key] = { start = start, finish = now + left / 10,
    node = node ~= "" and node or nil, shared = true }
end

local function OnStart(_, unit)
  if unit == "player" then Core.ShareCaptureStart() end
end

local function OnCast(_, unit)
  if unit ~= "player" then return end -- clients without RegisterUnitEvent
  Core.ShareCaptureEnd()
end

Core.capShareFrame = ns.Util.Events({
  UNIT_SPELLCAST_START = { unit = "player", fn = OnStart },
  UNIT_SPELLCAST_DELAYED = { unit = "player", fn = OnStart },
  UNIT_SPELLCAST_CHANNEL_START = { unit = "player", fn = OnStart },
  UNIT_SPELLCAST_CHANNEL_UPDATE = { unit = "player", fn = OnStart },
  UNIT_SPELLCAST_CHANNEL_STOP = { unit = "player", fn = OnCast },
  UNIT_SPELLCAST_STOP = { unit = "player", fn = OnCast },
  UNIT_SPELLCAST_FAILED = { unit = "player", fn = OnCast },
  UNIT_SPELLCAST_INTERRUPTED = { unit = "player", fn = OnCast },
  UNIT_SPELLCAST_SUCCEEDED = { unit = "player", fn = OnCast },
}, "capshare", "battlegrounds")

Comms.Listen(Core.CAP_PREFIX, function(text, channel, sender)
  if Comms.FromGroup(channel) then Core.ReceiveCapture(text, sender) end
end, "capshare", "battlegrounds")
