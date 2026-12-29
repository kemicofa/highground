local _, ns = ...

---------------------------------------------------------------------------
-- Unit tokens built once. Battleground and arena scans run several times a
-- second; indexing these avoids building "nameplate" .. i on every pass.
---------------------------------------------------------------------------
-- The lists are Util.UnitTokens' own tables, shared with every other scan.
local U = ns.Util
local T = { nameplate = U.UnitTokens("nameplate", 40), arena = U.UnitTokens("arena", 5),
  raid = U.UnitTokens("raid", 40), party = U.UnitTokens("party", 4), target = {} }
ns.UnitTokens = T
-- T.target[unit] is that unit's target token: "raid3" -> "raid3target".
for _, list in ipairs({ T.nameplate, T.arena, T.raid, T.party }) do
  for _, unit in ipairs(list) do T.target[unit] = unit .. "target" end
end
for _, unit in ipairs({ "player", "target", "focus", "mouseover", "softenemy" }) do T.target[unit] = unit .. "target" end
-- And a teammate's target's own: "raid3target" -> "raid3targettarget".
for _, list in ipairs({ T.raid, T.party }) do
  for _, unit in ipairs(list) do T.target[T.target[unit]] = T.target[unit] .. "target" end
end

-- Your group's tokens and how many to read: raid1..N in a raid, otherwise
-- party1..N-1 (you are not a party token).
function T.Group()
  local n = U.read(GetNumGroupMembers)
  if type(n) ~= "number" or n < 0 or n % 1 ~= 0 then n = 0 end
  if U.read(IsInRaid) then return T.raid, math.min(n, #T.raid) end
  return T.party, math.min(math.max(n - 1, 0), #T.party)
end

-- Chat can include a realm, a character name or just a Forever first
-- name. Prefer exact matches, keep both halves of a Forever name and
-- never pick an arbitrary teammate when two names fit.
function T.UnitKey(unit)
  local key = ns.Core.CanonUnit or ns.Core.UnitShort
  return key(unit)
end

function T.Member(name)
  if not U.plain(name) or type(name) ~= "string" or name == "" then return end
  local qualified = name:find("-", 1, true)
  if qualified and ns.Core.Canon then name = ns.Core.Canon(name) end
  local list, count = T.Group()
  local best, identity, exact, ambiguous
  for i = 0, count do
    local unit = i == 0 and "player" or list[i]
    local key = T.UnitKey(unit)
    if U.plain(key) and type(key) == "string" then
      if qualified then
        if key == name then return unit end
      else
        local short = key:match("^[^-]+")
        local match = name == short
        if match or not exact and ns.GAME == "forever" and ns.Core.FirstName(short) == name then
          if not best or (match and not exact) then
            best, identity, exact, ambiguous = unit, key, match, nil
          elseif key ~= identity then
            ambiguous = true
          end
        end
      end
    end
  end
  if ambiguous then return nil, true end
  return best
end

-- Resolves a battleground announcement without assuming either a realm
-- or which side the character's original faction is playing for.
function T.Participant(name)
  if type(name) ~= "string" or not U.plain(name) or name == "" then return end
  local member, ambiguous = T.Member(name)
  local key, collision
  if ns.EnemyKeyByName then key, collision = ns.EnemyKeyByName(name) end
  if ambiguous or collision or member and key then return nil, nil, true end
  return member, key
end
