local _, ns = ...
local Core, Bounty, Chat = ns.Core, ns.Bounty, ns.Chat
local Share = {}
Bounty.Share = Share

---------------------------------------------------------------------------
-- Chat carries a self-contained, versioned text token. Addon hyperlinks
-- are local-only, so receiving clients turn the token into a clickable
-- link. No guild membership, addon-message exchange or sender cache is
-- needed; the sender may be offline when the recipient clicks it.
-- Wire: [HGB:<payload>], with %XX escapes in names and notes. Version 1
-- carries target, gold, poster and note; version 2 adds audience and kill
-- terms; version 3 adds encoded origin intel. Encode writes version 2 or 3.
-- Organization membership and approval are never imported from chat.
---------------------------------------------------------------------------
local LINK = "addon:HighgroundB:"
local MAX_CHAT = 255
local INVALID = "shared.share.invalid_or_unsupported_bounty_link.3d4854"

local function Escape(text)
  return (text:gsub("[%%:%[%]]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function Unescape(text)
  if text:gsub("%%%x%x", ""):find("%", 1, true) then return nil end
  return (text:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))
end

-- Require the realm in the wire format: a recipient may be on another
-- realm. Keep full names (including Forever's spaces and UTF-8 bytes).
local function ValidName(name)
  if type(name) ~= "string" or name:find("[%c|,;:%[%]%%]") then return false end
  local short, realm = name:match("^([^-]+)%-(.+)$")
  return short and not short:find("%d") and not short:match("^%s") and not short:match("%s$")
    and not realm:find("%s") and Core.Canon(name) == name
end

function Share.Decode(payload)
  if type(payload) ~= "string" or Core.issecret(payload) or #payload + 6 > MAX_CHAT
    or payload:find("[%c|%[%]]") then return nil, ns.Locale:Get(INVALID) end
  local audience, count, methods, origin
  local body = payload
  if body:sub(1, 2) == "3:" then
    local encoded
    body, encoded = body:match("^3:(.*):([%w+/=]+)$")
    local raw = encoded and ns.Codec.Decode64(encoded)
    local data = raw and ns.Codec.Unpack(raw)
    if type(data) ~= "table" then return nil, ns.Locale:Get(INVALID) end
    origin = Bounty.Sightings.Validate({ by = data[1], at = data[2], zone = data[3], area = data[4],
      mapID = data[5], world = data[6], guid = data[7] })
    if not origin then return nil, ns.Locale:Get(INVALID) end
    body = "2:" .. body
  end
  if body:sub(1, 2) == "2:" then
    audience, body, count, methods = body:match("^2:(%a+):(.*):(%d+):([^:]*)$")
    if audience ~= "private" and audience ~= "guild" and audience ~= "community" then return nil, ns.Locale:Get(INVALID) end
    if not Bounty.Terms.Validate(count, methods) then return nil, ns.Locale:Get(INVALID) end
    body = "1:" .. body
  end
  local name, gold, by, note = body:match("^1:([^:]+):(%d+):([^:]+):([^:]*)$")
  if not name then return nil, ns.Locale:Get(INVALID) end
  name, by, note, gold = Unescape(name), Unescape(by), Unescape(note), tonumber(gold)
  if not ValidName(name) or not ValidName(by) or not gold or gold > Bounty.MAX_GOLD
    or not note or #note > Bounty.NOTE_MAX or note:find("%c") or note ~= Bounty.Clean(note) then
    return nil, ns.Locale:Get(INVALID)
  end
  return { name = name, gold = gold, by = by, note = note ~= "" and note or nil,
    intel = origin and { origin = origin, latest = origin } or nil,
    importAudience = audience or "private", killsRequired = tonumber(count) or 1, killMethods = methods or "" }
end

function Share.Encode(b)
  if type(b) == "table" and b.state == "public" then return nil, ns.Locale:Get("shared.share.shared_rewards_have_separate_contributors_use_shared.d00b53") end
  if type(b) ~= "table" or not ValidName(b.name) or not ValidName(b.by)
    or type(b.gold) ~= "number" or b.gold ~= math.floor(b.gold) or b.gold < 0 or b.gold > Bounty.MAX_GOLD
    or (b.note ~= nil and type(b.note) ~= "string") then return nil, ns.Locale:Get(INVALID) end
  local payload = table.concat({ "2", (b.state == "pending" or b.state == "approved") and (b.organization and "community" or "guild") or "private",
    Escape(b.name), tostring(b.gold), Escape(b.by), Escape(b.note or ""), Bounty.Terms.Count(b), b.killMethods or "" }, ":")
  local intel = Bounty.Sightings.Pack(b)
  local a = intel and intel.origin
  if a then
    local location = ns.Codec.Encode64(ns.Codec.Pack({ a.by, a.at, a.zone, a.area, a.mapID, a.world, a.guid }))
    payload = "3:" .. payload:sub(3) .. ":" .. location
  end
  if #payload + 6 > MAX_CHAT then return nil, ns.Locale:Get("shared.share.bounty_details_are_too_long_for_one.c0349e") end
  if not Share.Decode(payload) then return nil, ns.Locale:Get(INVALID) end
  return payload
end

-- Prepare a draft in the player's chosen chat. Never send it for them or
-- overwrite an existing draft. Reject overflow instead of truncating data.
function Share.Draft(b, payload)
  -- A window can outlive the reward until its next refresh. Recheck
  -- visibility, lifetime and the exact terms that the player reviewed.
  if not b or not payload or not Bounty.Visible(b) or not Bounty.Pot.Live(b) or Share.Encode(b) ~= payload then
    return nil, ns.Locale:Get("bounty.form.changed")
  end
  local ok, problem = Chat.Draft("[HGB:" .. payload .. "]")
  if ok then return true end
  return nil, problem == "full" and ns.Locale:Get("shared.share.not_enough_room_in_the_chat_draft.7812ee")
    or problem == "locked" and ns.Locale:Get("shared.chat.locked")
    or ns.Locale:Get("shared.share.chat_is_not_available.20aba3")
end

function Share.ToChat(name)
  local b = Bounty.Entry(name)
  if not b then return Bounty.Say(ns.Locale:Format("shared.share.no_bounty_on_value2.bce987", { value2 = tostring(name) })) end
  local payload, err = Share.Encode(b)
  if not payload then return Bounty.Say(err) end
  Chat.AfterCommand(function()
    if not ns.Util.ModuleEnabled("bounties") then return end
    local current = Bounty.Entry(name)
    local ok, problem = Share.Draft(current == b and current, payload)
    if not ok then Bounty.Say(problem) end
  end, Bounty.Say)
end

Share.Filter = Chat.LinkFilter("%[HGB:([^%[%]]+)%]", function(payload)
  local b = Share.Decode(payload)
  if not b then return nil end -- leave malformed or future versions as plain text
  local label = ns.Locale:Format("shared.share.bounty_value2_value4.a709c7", { value2 = Core.DisplayName(b.name), value4 = Bounty.GoldText(b) })
  return ns.Theme.TipHex("gold") .. "|H" .. LINK .. payload .. "|h" .. label .. "|h|r"
end)

function Share.OnLink(link)
  if type(link) ~= "string" or Core.issecret(link) or link:sub(1, #LINK) ~= LINK then return end
  if not Core.db then return end
  local payload = link:sub(#LINK + 1)
  local b, err = Share.Decode(payload)
  if not b then return Bounty.Say(err) end
  Share.ShowImport(payload)
end

function Share.Install()
  Chat.InstallLinks(Share.Filter, Share.OnLink, "bounty share")
end
