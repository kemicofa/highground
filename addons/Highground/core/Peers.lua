local ADDON, ns = ...
local U, Core = ns.Util, ns.Core
local P = { PREFIX = "HighgroundU", CHANNEL = ns.Scope.Channel("HighgroundUsers"), TTL = 900, LIMIT = 500,
  peers = {}, count = 0, active = {}, rosters = {} }
ns.Peers = P
P.contexts = { "PARTY", "RAID", "INSTANCE_CHAT", "GUILD", "CHANNEL" }

-- Only released x.y.z versions participate in update checks. Development
-- builds still announce presence as "?"; prereleases never advertise updates.
function P.VersionParts(version)
  if type(version) ~= "string" or #version > 20 then return end
  local a, b, c = version:match("^(%d+)%.(%d+)%.(%d+)$")
  if not a or #a > 6 or #b > 6 or #c > 6 then return end
  if (#a > 1 and a:sub(1, 1) == "0") or (#b > 1 and b:sub(1, 1) == "0")
    or (#c > 1 and c:sub(1, 1) == "0") then return end
  return tonumber(a), tonumber(b), tonumber(c)
end

function P.Newer(a, b)
  local a1, a2, a3 = P.VersionParts(a)
  local b1, b2, b3 = P.VersionParts(b)
  if not a1 or not b1 then return false end
  if a1 ~= b1 then return a1 > b1 end
  if a2 ~= b2 then return a2 > b2 end
  return a3 > b3
end

function P.Version()
  if not P.version then
    P.version, P.base = ns.Api.AddOnVersion(ADDON)
    P.version = P.version or "?"
  end
  return P.version
end

-- Keep the full label locally. Only a stable build may announce a release.
function P.AnnouncementVersion()
  local build = P.Version()
  return P.VersionParts(build) and build or "?"
end

-- A prerelease still compares against later numeric releases. Do not treat
-- an older beta client announcing this same base version as an upgrade.
local function InstalledBase()
  local build = P.Version()
  return P.base or build
end

function P.LocalVersion()
  return P.VersionParts(InstalledBase()) and P.Version() or "?"
end

function P.Enabled() return Core.db ~= nil and Core.db.peerDiscovery ~= false end
function P.RealmEnabled() return P.Enabled() and Core.db.peerRealmDiscovery ~= false end
function P.NoticesEnabled() return Core.db ~= nil and Core.db.peerVersionNotices ~= false end

function P.Key(name)
  name = ns.Network.Name(name)
  return name and name:lower()
end

function P.ClearContext(context)
  for _, peer in pairs(P.peers) do peer.contexts[context] = nil end
end

function P.Clear()
  if P.Roster then P.Roster.Reset() end
  wipe(P.peers); P.count, P.limitedUntil = 0, nil
  wipe(P.active); wipe(P.rosters)
end

function P.Prune()
  local now = GetTime()
  for key, peer in pairs(P.peers) do
    if now - peer.seen >= P.TTL then
      P.peers[key], P.count = nil, P.count - 1
    end
  end
end

-- Anyone in the realm channel can announce any version. A newer release
-- counts when it is at most one major version ahead of ours and comes from
-- a guild or group member, or once a second character in the channel has
-- also reported a newer release.
local function Plausible(version, key, context)
  local major, mine = P.VersionParts(version), P.VersionParts(InstalledBase())
  if not major or not mine or major > mine + 1 then return false end
  if context ~= "CHANNEL" or P.confirmed then return true end
  if P.claimant and P.claimant ~= key then P.confirmed = true; return true end
  P.claimant = key
  return false
end

local function Notice(version, key, context)
  if not P.Newer(version, InstalledBase()) or not Plausible(version, key, context) then return end
  if not P.latest or P.Newer(version, P.latest) then P.latest = version end
  if P.notified or not P.NoticesEnabled() then return end
  local last, now = Core.db.peerVersionNotice, time()
  if type(last) == "number" and now - last < 86400 then return end
  P.notified, Core.db.peerVersionNotice = true, now
  U.Say(ns.Locale:Format("highground.peers.highground_version_was_detected_you_have_value4.752a4d", { version = version, value4 = P.Version() }), "warning")
end

-- O(1) receipt, one record per character across every context. No saved
-- roster, per-message scan, response, or unbounded sender/rate-limit table.
function P.Observe(sender, version, context)
  local key = P.Key(sender)
  if not key or key == P.me then return end
  local now, peer = GetTime(), P.peers[key]
  if peer and peer.contexts[context] and now - peer.contexts[context] < 10 then return end
  if not peer then
    if P.count >= P.LIMIT then P.limitedUntil = now + P.TTL; return end
    peer = { contexts = {}, realm = ns.Caps.rulesetRealms
      or key:match("%-(.+)$") == (Core.myRealm or ""):lower() }
    P.peers[key], P.count = peer, P.count + 1
  end
  peer.seen, peer.version, peer.contexts[context] = now, version, now
  Notice(version, key, context)
end

-- The view and on-demand diagnostics share these counts. Context rows overlap;
-- the local character counts once without needing an announcement or echo.
function P.Summary()
  if P.RefreshContexts then P.RefreshContexts() end
  local now = GetTime()
  local selfCount = P.Enabled() and P.me and 1 or 0
  local roster = P.Roster and P.Roster.Snapshot()
  local out = { total = selfCount, realm = selfCount, selfCount = selfCount, unconfirmed = 0, roster = roster ~= nil,
    versions = {}, contexts = {}, active = P.active,
    limited = P.limitedUntil and now < P.limitedUntil or P.Roster and P.Roster.oversized }
  if selfCount > 0 then
    out.versions[P.LocalVersion()] = 1
  end
  for _, context in ipairs(P.contexts) do out.contexts[context] = P.active[context] and selfCount or 0 end
  for key, peer in pairs(P.peers) do
    if now - peer.seen < P.TTL then
      -- GetTime can be identical across events in one frame. Retain an
      -- announcement at the request boundary until a later complete list.
      local absent = roster and peer.contexts.CHANNEL and peer.contexts.CHANNEL < roster.cutoff and not roster.members[key]
      local other
      for _, context in ipairs(P.contexts) do
        local seen, roster = peer.contexts[context], P.rosters[context]
        if context ~= "CHANNEL" and seen and now - seen < P.TTL then other = true end
        if P.active[context] and seen and now - seen < P.TTL and (not roster or roster[key]) then
          if context ~= "CHANNEL" or not absent then out.contexts[context] = out.contexts[context] + 1 end
        end
      end
      if not absent or other then
        out.total = out.total + 1
        if peer.realm then out.realm = out.realm + 1 end
        out.versions[peer.version] = (out.versions[peer.version] or 0) + 1
      end
    end
  end
  if roster then
    for key in pairs(roster.members) do
      local peer = P.peers[key]
      if key ~= P.me then
        if not peer or now - peer.seen >= P.TTL then
          out.total, out.unconfirmed = out.total + 1, out.unconfirmed + 1
          if ns.Caps.rulesetRealms or key:match("%-(.+)$") == (Core.myRealm or ""):lower() then out.realm = out.realm + 1 end
        end
        if not peer or not peer.contexts.CHANNEL or now - peer.contexts.CHANNEL >= P.TTL then
          out.contexts.CHANNEL = out.contexts.CHANNEL + 1
        end
      end
    end
  end
  return out
end
