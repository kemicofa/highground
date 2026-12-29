local _, ns = ...
local B, U = ns.Bounty, ns.Util
local P = { ready = false }
B.Public = P
P.MAX_DURATION = 30 * 86400
P.CLAIM_WINDOW = 15 * 60
P.FUNDS_TTL = 5 * 60
P.MAX_OFFERS, P.MAX_OWN = 2000, 20
-- Offers kept per posting character, closed ones included: one player
-- cannot fill the shared board (P.Merge).
P.MAX_SENDER = 50
P.MAX_CLAIMS = 2000
-- An expired, unpaid contribution to a shared reward waits this long for a
-- delayed owner decision, then is pruned so it cannot hold a slot forever.
P.CONTRACT_GRACE = 90 * 86400

function P.Now()
  return U.value(U.call(GetServerTime)) or time()
end

P.Copy = ns.Saved.Copy

function P.Integer(n, lo, hi)
  return type(n) == "number" and n == n and n == math.floor(n) and n >= lo and n <= hi
end

function P.ID(id)
  return type(id) == "string" and #id >= 8 and #id <= 64 and not id:find("[^%w%.%-]")
end

function P.Name(name)
  if type(name) ~= "string" or #name > 96 or name:find("[%c,;:|]") then return nil end
  name = ns.Core.Canon(name:match("^%s*(.-)%s*$"))
  if not name then return nil end
  local short, realm = name:match("^([^-]+)-(.+)$")
  if not short or short:find("%d") or not realm then return nil end
  return name
end

-- Missing fields compare equal to the nil returned by Name for invalid
-- input. Require a real, fully qualified player name on incoming records.
function P.ValidName(name)
  return type(name) == "string" and not ns.Core.issecret(name) and P.Name(name) == name
end

function P.Scope()
  local faction = U.read(UnitFactionGroup, "player") or "Unknown"
  if ns.Caps.rulesetRealms then return B.Scope.Key() .. ":" .. faction end
  return (ns.GAME or ns.CLIENT) .. ":" .. (ns.Core.myRealm or "") .. ":" .. faction
end

local function Identity()
  local seed = U.value(U.call(UnitGUID, "player")) or B.Me() or "player"
  local hash = 5381
  for i = 1, #seed do hash = (hash * 33 + seed:byte(i)) % 2147483647 end
  return string.format("%08x%08x%08x", P.Now(), hash, math.random(0, 2147483646))
end

-- HighgroundBountyData owns the SavedVariables file for all three clients.
-- A shared variable name in separate addon files is not shared persistence.
function P.Init()
  if P.ready or ns.STANDBY then return end
  local db = _G.HighgroundBountyNetworkDB
  if type(db) == "table" and db.version and db.version ~= 1 and db.version ~= 2 and db.version ~= 3 then
    P.loadError = ns.Locale:Get("shared.publicstore.shared_bounty_data_needs_a_newer_addon.c4fea4")
    B.Say(P.loadError)
    return
  end
  db = type(db) == "table" and db or {}
  -- Version 3 retains old records. Older clients must not load a delegated
  -- contribution and let its contributor override the original reviewer.
  db.version = 3
  if not P.ID(db.id) then db.id, db.identityAt = Identity(), P.Now() end
  db.sequence = P.Integer(db.sequence, 0, 1000000000) and db.sequence or 0
  db.aliases = type(db.aliases) == "table" and db.aliases or {}
  db.aliases[db.id] = true
  _G.HighgroundBountyNetworkDB = db
  P.db, P.ready = db, true
  B.Recovery.Network(db)
end

function P.Data()
  if P.pruning then return P.pruning end
  if not P.ready then return { offers = {}, claims = {} } end
  local data = ns.Saved.Table(P.db.scopes, P.Scope())
  ns.Saved.Table(data, "offers"); ns.Saved.Table(data, "claims")
  return data
end

-- Other realm/faction scopes follow the same pruning rules, once per
-- session; a scope left without offers or claims is removed.
function P.PruneOtherScopes()
  if not P.ready then return end
  local current = P.Scope()
  for key, data in pairs(P.db.scopes) do
    if key ~= current then
      if type(data) ~= "table" then P.db.scopes[key] = nil else
        ns.Saved.Table(data, "offers"); ns.Saved.Table(data, "claims")
        P.pruning = data
        U.Guard("shared bounties", P.Prune)
        P.pruning = nil
        if not data.bountyRecovery and next(data.offers) == nil and next(data.claims) == nil then P.db.scopes[key] = nil end
      end
    end
  end
end

function P.NewID()
  local db = P.db
  if db.sequence >= 1000000000 or #db.id > 53 then
    -- Keep older contributions manageable when the next ID would be too long.
    db.id, db.identityAt, db.sequence = Identity(), P.Now(), 0
    db.aliases[db.id] = true
  end
  db.sequence = db.sequence + 1
  return db.id .. "." .. db.sequence
end

-- Account IDs travel in clear: they keep alts to one offer per target,
-- but a received offer can copy one. An offer is mine only when it was
-- posted here: walletScope (never sent) marks those, and older ones need
-- their posting character. Imported offline copies never are.
function P.Account(p)
  return P.ready and P.db.aliases[p.contributor] == true
end

function P.Mine(p)
  return P.Account(p) and not p.imported and (p.walletScope ~= nil or p.by == B.Me())
end

function P.CanManage(p)
  return P.Mine(p) and p.by == B.Me()
end

function P.Receiving() return ns.Core.O("bountyReceive") == true end
function P.Publishing() return ns.Core.O("bountyPublish") == true end
function P.Connected() return P.Receiving() or P.Publishing() end

function P.Duration(value)
  if value == nil or value == "" then return (ns.Core.O("bountyDurationHours") or 24) * 3600 end
  if type(value) == "number" then return P.Integer(value, 300, P.MAX_DURATION) and value or nil end
  local n, unit = tostring(value):lower():match("^(%d+)([mhd])$")
  local seconds = n and tonumber(n) * ({ m = 60, h = 3600, d = 86400 })[unit]
  return seconds and P.Integer(seconds, 300, P.MAX_DURATION) and seconds or nil
end

function P.Remaining(at)
  local n = math.max(0, at - P.Now())
  if n >= 86400 then return ns.Locale:Format("shared.publicstore.value1_d_value3_h.2b5f11", { value1 = math.floor(n / 86400), value3 = math.floor(n % 86400 / 3600) }) end
  if n >= 3600 then return ns.Locale:Format("shared.publicstore.value1_h_value3_m.869c24", { value1 = math.floor(n / 3600), value3 = math.floor(n % 3600 / 60) }) end
  return math.ceil(n / 60) .. "m"
end
