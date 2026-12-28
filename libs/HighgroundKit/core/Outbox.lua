local _, ns = ...

-- Keyed directed sends that retry only while the recipient seems online
-- (ns.Presence). A key names one message to one recipient. It backs off
-- exponentially (base seconds, doubling, at most cap), sends at most
-- `attempts` times per online session of the recipient, stops at its
-- expiry, and stops for good once Delivered (the recipient acknowledged it).
-- Records live in a table the feature supplies, usually its SavedVariables,
-- and are forgotten after `keep` seconds untouched, but never before the
-- message's expiry, so an acknowledgement outlives its retries (at most
-- `max` kept).
local Outbox = {}
Outbox.__index = Outbox
ns.Outbox = Outbox
local DEFAULTS = { base = 120, cap = 3600, attempts = 8, keep = 7 * 86400, max = 2000 }

-- options: records() returns the record table (default: in memory),
-- now() the clock for expiry/records (default time()), ready() whether
-- records are available (default true), plus any DEFAULTS field.
function Outbox.New(options)
  options = options or {}
  local memory = {}
  local self = setmetatable({
    records = options.records or function() return memory end,
    now = options.now or time,
    ready = options.ready or function() return true end,
  }, Outbox)
  for key, value in pairs(DEFAULTS) do self[key] = options[key] or value end
  return self
end

local function Number(n)
  return type(n) == "number" and n >= 0 and n < math.huge
end

-- A saved counter can be unreadable even though the receipt is intact.
-- Repair only that field and keep valid backoff and expiry information.
local function Read(records, key)
  local d = records[key]
  if type(d) ~= "table" then return end
  if not Number(d.attempts) or d.attempts ~= math.floor(d.attempts) then d.attempts = 0 end
  if not Number(d.nextAt) then d.nextAt = 0 end
  if d.expires ~= nil and not Number(d.expires) then d.expires = nil end
  if d.done ~= nil and d.done ~= true then d.done = nil end
  return d
end

-- send() queues the message and returns whether it was accepted. expires
-- (on the now() clock, optional) ends retries. force sends at once without
-- presence or backoff (a user action) and still counts as an attempt;
-- "first" does so only if this key was never attempted. Returns whether sent.
function Outbox:Send(key, who, expires, send, force)
  if not self.ready() then return false end
  local now = self.now()
  if expires ~= nil and (not Number(expires) or now > expires) then return false end
  local records = self.records()
  local d = Read(records, key)
  if d and d.done then d.at = now; return false end
  local name, session = ns.Presence.Recipient(who)
  if not name then return false end
  if force == "first" then force = not d or d.attempts == 0 and not d.sent end
  -- Most queued messages are waiting for backoff. Skip native presence
  -- and roster reads until a send is possible in this session.
  if d and d.session == session and (d.attempts >= self.attempts or not force and now < d.nextAt) then return false end
  if not force and not ns.Presence.Online(name) then return false end
  if not d then
    d = { attempts = 0, nextAt = 0, session = session }
    records[key] = d
  elseif d.session ~= session then
    -- Resetting the session budget cannot restore a first-send exemption.
    if d.attempts > 0 then d.sent = true end
    d.attempts, d.nextAt, d.session = 0, 0, session
  end
  d.at = now
  if expires and (d.expires or 0) < expires then d.expires = expires end
  if not send() then return false end
  d.attempts = d.attempts + 1
  d.nextAt = now + math.min(self.base * 2 ^ (d.attempts - 1), self.cap)
  return true
end

-- True the first time a key is offered, for messages sent once at once and
-- later repeated only while the recipient is online.
function Outbox:First(key)
  if not self.ready() then return false end
  local records = self.records()
  local d = Read(records, key)
  if d then d.at = self.now(); return false end
  records[key] = { attempts = 1, nextAt = 0, at = self.now(), done = true }
  return true
end

-- Offer a contribution once even if the player is away. Only an accepted
-- queue marks that first offer. Later funding updates require presence.
function Outbox:Offer(key, who, send, ...)
  if not self.ready() or not ns.Presence.Recipient(who) then return false end
  local d = Read(self.records(), key)
  if d then
    d.at = self.now()
    if not ns.Presence.Online(who) then return false end
  end
  if not send(...) then return false end
  if not d then self:First(key) end
  return true
end

-- The recipient acknowledged this message: never send it again.
function Outbox:Delivered(key)
  if not self.ready() then return end
  local records = self.records()
  local d = Read(records, key) or { attempts = 0, nextAt = 0 }
  d.done, d.at = true, self.now()
  records[key] = d
end

-- Attempts so far and whether acknowledged, or nil for an unknown key.
function Outbox:State(key)
  local d = self.ready() and Read(self.records(), key)
  if type(d) == "table" then return d.attempts, d.done == true end
end

-- Pruning by count drops the least recently touched records first.
function Outbox:Prune(now)
  if not self.ready() then return end
  local records, kept = self.records(), {}
  now = now or self.now()
  for key in pairs(records) do
    local d = Read(records, key)
    if d and d.done and not Number(d.at) then d.at = now end
    if not d or not Number(d.at)
      or now - d.at > self.keep and not (d.expires and now <= d.expires) then records[key] = nil
    else kept[#kept + 1] = key end
  end
  if #kept <= self.max then return end
  table.sort(kept, function(a, b) return records[a].at > records[b].at end)
  for i = self.max + 1, #kept do records[kept[i]] = nil end
end
