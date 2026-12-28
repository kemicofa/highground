local _, ns = ...
local B = ns.Bounty
local S = {}
B.Scope = S

-- Bounty storage and wire envelopes remain feature-owned; all addons use
-- the same game, region, realm and Forever ruleset boundaries.
S.Ruleset, S.Key, S.Label = ns.Scope.Ruleset, ns.Scope.Key, ns.Scope.Label

function S.Wrap(text)
  if not ns.Caps.rulesetRealms then return text end
  return "3:" .. (S.Ruleset() or S.Key()) .. ";" .. text
end

function S.Unwrap(text)
  if not ns.Caps.rulesetRealms then return text end
  local scope, payload = text:match("^3:([^;]+);(.*)$")
  if scope == (S.Ruleset() or S.Key()) then return payload end
end

local personal = { bountyPersonal = true, bountyKills = true, bountyInterest = true, bountyMatches = true, bountyMatchesAt = true }
function S.Saved(name)
  return ns.Scope.Saved(name, personal[name] and "character"
    or (name == "bountyOrganizations" or name == "bountyGuild") and "social" or "faction")
end

-- Guild sync expires old entries at login and may run before the wallet.
-- Both readers need the same recovered stores, in either event order.
function S.Start()
  if not B.Public.loadError then B.Public.Init() end
  S.Check()
end

function S.Check()
  if ns.Modules and not ns.Modules.Active("bounties") then return false end
  local key = ns.Scope.Character()
  if key == S.current and S.initialized and S.network == B.Public.db then return false end
  local previous = S.current
  B.Recovery.Local()
  S.current, S.initialized, S.network = key, true, B.Public.db
  if not previous or previous == key then return false end
  local P = B.Public
  for _, field in ipairs({ "outbox", "incoming", "rates", "peers", "replies" }) do wipe(P[field] or {}) end
  P.cache, P.nextHello, P.nextHeartbeat, P.nextPrune = nil, 0, 0, 0
  P.quietUntil = GetTime() + 12
  wipe(B.seen or {})
  if B.Poster then
    wipe(B.Poster.pending)
    if B.Poster.win then B.Poster.win:Hide() end
    B.Poster.StopPreview()
  end
  -- Discard return paths and drafts referencing the previous realmset.
  for _, name in ipairs({ "GoldView", "Form", "Details", "Ledger", "Import", "Preview" }) do
    local w = B[name] and B[name].win
    if w then
      ns.Kit.Windows.Forget(w)
      ns.Kit.Windows.Close(w)
    end
  end
  B.Emit("scope", previous, key)
  B.Emit("updated")
  return true
end

ns.Scope.Listen(S.Check)
