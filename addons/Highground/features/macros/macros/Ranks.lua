local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local Macros = ns.Macros
local Host = Macros.Host
local Call, Plain = Host.call, Host.value
local Ranks = {}
Macros.Ranks = Ranks

---------------------------------------------------------------------------
-- Spell ranks, in games that have them (Host.Can("spellRanks"): WoW
-- Forever, Classic Era, The Burning Crusade). A spell name without a rank
-- casts your highest rank, but action buttons and "Name(Rank N)" macro text
-- keep the rank they were made with. When you learn a new rank, buttons and
-- macros on the rank it replaces move up to it; lower ranks kept on purpose
-- (downranking) stay. /hg macros ranks (/hgm ranks in Highground Macros)
-- moves every lower rank up.
-- Switches: highestRank (buttons), highestRankMacros (macro text).
---------------------------------------------------------------------------
Ranks.SLOTS = 180 -- action slots checked
Ranks.top = {} -- [spell name] = { id, rank }: highest rank seen
Ranks.upgrade = Host.Async.New()

function Ranks.Supported() return Host.Can("spellRanks") end

-- Rank number from a spell's subtext ("Rank 3", "Rang 3", ...), or nil.
local function Number(subtext)
  return tonumber((Plain(subtext) or ""):match("^%D*(%d+)%D*$"))
end

-- name, rank of a spell ID; rank nil for spells without ranks.
function Ranks.Of(id)
  return Host.SpellName(id), Number(Call(Host.Api.Fn("C_Spell", "GetSpellSubtext"), id))
end

-- id, rank of the highest rank you know of a spell, by name (the game
-- resolves a bare name to it), or nil.
function Ranks.Highest(name)
  local id = Host.SpellID(name)
  if not id then return nil end
  local _, rank = Ranks.Of(id)
  return id, rank
end

-- "Frostbolt(Rank 3)": the game's own word for rank when it has one.
function Ranks.Pin(spell, rank)
  return Locale:Format("macros.ranks.spell_value2_rank.c0a015", { spell = string.format("%s", spell), value2 = string.format("%s", RANK or "Rank"), rank = string.format("%d", rank) })
end

-- body with each "Name(Rank N)" replaced where to(name, n) returns a new
-- rank. Returns the new body and how many changed.
function Ranks.Rewrite(body, to)
  local count = 0
  local out = body:gsub("([^%]\n;,]+)%(([^%d%(%)]+)(%d+)%)", function(before, word, n)
    local name = before:gsub("^%s*[/#]%S+%s*", ""):gsub("^reset=%S+%s*", ""):gsub("^!", "")
    name = name:match("^%s*(.-)%s*$")
    local new = name ~= "" and to(name, tonumber(n))
    if not new or new == tonumber(n) then return nil end
    count = count + 1
    return before .. "(" .. word .. new .. ")"
  end)
  return out, count
end

-- Spell IDs on your action buttons: { [slot] = id }.
function Ranks.Buttons()
  local out = {}
  if not GetActionInfo then return out end
  for slot = 1, Ranks.SLOTS do
    local kind, id = Call(GetActionInfo, slot)
    if Plain(kind) == "spell" and Plain(id) then out[slot] = Plain(id) end
  end
  return out
end

-- Spell names with a rank on your buttons and in your macros. Read again
-- only after buttons or macros change, not on every SPELLS_CHANGED.
local tracked, trackedStale = {}, true
local function Track(name) tracked[name] = true end
local function TrackMacro(_, _, body) Ranks.Rewrite(body, Track) end
local function Tracked()
  if not trackedStale then return tracked end
  wipe(tracked)
  for _, id in pairs(Ranks.Buttons()) do
    local name, rank = Ranks.Of(id)
    if name and rank then tracked[name] = true end
  end
  Macros.Each(TrackMacro)
  trackedStale = false
  return tracked
end

-- Remember the highest rank of each tracked spell; returns the spells whose
-- highest rank went up: { [name] = { from, fromID, to, toID } }. Runs on
-- every SPELLS_CHANGED: records change in place, and nothing moved returns
-- one shared empty table (read only).
local NONE = {}
function Ranks.Update()
  local moved = NONE
  for name in pairs(Tracked()) do
    local id, rank = Ranks.Highest(name)
    local seen = Ranks.top[name]
    if rank then
      if seen and rank > seen.rank then
        if moved == NONE then moved = {} end
        moved[name] = { from = seen.rank, fromID = seen.id, to = rank, toID = id }
      end
      if seen then seen.id, seen.rank = id, rank else Ranks.top[name] = { id = id, rank = rank } end
    end
  end
  return moved
end

-- When supplied, the fourth return is the spell ID. The second is a
-- spellbook index. An unreadable cursor must never look empty.
local function Cursor()
  local ok, kind, _, _, id = pcall(GetCursorInfo)
  if not ok or Host.secret(kind) or Host.secret(id) then return "unavailable" end
  return kind, id
end

local function OnBar(slot, expected)
  local kind, action = Call(GetActionInfo, slot)
  return Plain(kind) == "spell" and Plain(action) == expected
end

local function Place(slot, previous, id)
  if InCombatLockdown() or not OnBar(slot, previous) or Cursor() then return false end
  Call(Host.Api.Fn("C_Spell", "PickupSpell"), id)
  -- An empty cursor would remove the original action. Another spell
  -- may belong to a newer drag and must stay on the cursor.
  local kind, held = Cursor()
  if kind ~= "spell" or held and held ~= id then return false end
  if InCombatLockdown() or not OnBar(slot, previous) then Call(ClearCursor); return false end
  Call(PlaceAction, slot)
  kind, held = Cursor()
  if kind == "spell" and (not held or held == previous or held == id) then Call(ClearCursor) end
  return OnBar(slot, id)
end

-- A manual request includes every lower rank; automatic requests preserve
-- deliberate downranks. Merge deferred moves even when we can apply now.
local function Request(moved)
  local pending = Ranks.upgrade.current
  local previous = pending and pending.value
  if not moved or previous and previous.kind == "all" then return { kind = "all" } end
  local request = { kind = "learned", moves = {} }
  for name, move in pairs(previous and previous.moves or {}) do request.moves[name] = move end
  for name, move in pairs(moved) do
    local old = request.moves[name]
    request.moves[name] = old and { from = old.from, fromID = old.fromID, to = move.to, toID = move.toID } or move
  end
  return request
end

local retry
local function Apply(attempt)
  local request = attempt.value
  local locked = InCombatLockdown()
  local held = not locked and Cursor()
  request.waitingFor = locked and "combat" or held and held ~= "unavailable" and "cursor" or nil
  if request.waitingFor == "cursor" then
    if retry and not retry.running then retry.Start() end
    return nil
  end
  if retry then retry.Stop() end
  if locked then return nil end
  if held == "unavailable" then
    Ranks.upgrade:Finish(attempt, "failed")
    Host.Say(Locale:Get("macros.ranks.failed"))
    return 0, 0, 1
  end
  local moved = request.kind == "learned" and request.moves or nil
  local buttons, macros, failed = 0, 0, 0
  if not moved or Host.On("highestRank") then
    for slot, id in pairs(Ranks.Buttons()) do
      local name, rank = Ranks.Of(id)
      local to
      if moved then
        local m = name and moved[name]
        to = m and m.fromID == id and m.toID
      elseif name and rank then
        local top, topRank = Ranks.Highest(name)
        to = topRank and topRank > rank and top
      end
      if to then
        if Place(slot, id, to) then buttons = buttons + 1 else failed = failed + 1 end
      end
    end
  end
  if not moved or (Host.On("highestRank") and Host.On("highestRankMacros")) then
    local batch = {}
    for _, m in ipairs(Macros.Existing()) do
      local body, n = Ranks.Rewrite(m.body, function(name, rank)
        if moved then
          local up = moved[name]
          return up and up.from == rank and up.to
        end
        local _, top = Ranks.Highest(name)
        return top and top > rank and top
      end)
      if n > 0 then
        if Macros.Rewrite(m, body, batch) then macros = macros + 1 else failed = failed + 1 end
      end
    end
  end
  Ranks.upgrade:Finish(attempt, failed > 0 and "failed" or "succeeded")
  if failed > 0 then Host.Say(Locale:Get("macros.ranks.failed")) end
  return buttons, macros, failed
end

-- moved = Ranks.Update() result, or nil for every lower rank. A pending
-- attempt records whether combat or the cursor is blocking application.
function Ranks.Apply(moved)
  -- New observations get their own first deadline. Polling a busy cursor
  -- keeps the current attempt and ticker until the blocker changes.
  if retry then retry.Stop() end
  return Apply(Ranks.upgrade:Start(Request(moved)))
end

-- "3 buttons and 1 macro", "2 macros": the counts that moved, as a list.
local counts = {}
local function Counts(buttons, macros)
  wipe(counts)
  if buttons > 0 then counts[#counts + 1] = Host.Plural(buttons, "button") end
  if macros > 0 then counts[#counts + 1] = Host.Plural(macros, "macro") end
  return Locale:List(counts)
end

local function Report(buttons, macros)
  if buttons + macros == 0 then return end
  Host.Say(Locale:Format("macros.ranks.moved_value2_up_to_your_new_spell.52b7d3", { value2 = Counts(buttons, macros) }))
end

-- /hg macros ranks (/hgm ranks): every button and macro on a lower rank
-- moves up.
function Ranks.Command()
  if not Ranks.Supported() then return Host.Say(Locale:Get("macros.ranks.this_game_has_no_spell_ranks.912921")) end
  local buttons, macros, failed = Ranks.Apply(nil)
  if not buttons then
    return Host.Say(Locale:Get(Ranks.upgrade.current.value.waitingFor == "cursor"
      and "macros.ranks.when_your_cursor_is_free_moving_your.0e2157" or "macros.ranks.after_combat_moving_your_buttons_and_macros.cdb81a"))
  end
  if failed > 0 and buttons + macros == 0 then return end
  Host.Say(buttons + macros == 0 and Locale:Get("macros.ranks.every_button_and_macro_already_casts_your.db55af")
    or Locale:Format("macros.ranks.moved_value2_up_to_your_highest_ranks.b0de8c", { value2 = Counts(buttons, macros) }))
end

-- Presets for every ranked spell in your spellbook (the RANKS mode of the
-- macros window): a bare name always casts the highest rank. Targeting
-- comes from the game: a spell without a range (yourself only, or around
-- you, like Desperate Prayer) is a plain /cast; a helpful spell with a range
-- chains mouseover, target, yourself; the rest cast on your target, with
-- focus and mouseover variants. Kept until SPELLS_CHANGED; entries are
-- reused by name so a card's chosen variant survives.
local presets, byName = nil, {}
local function Helpful(name)
  return Plain(Call(Host.Api.Fn("C_Spell", "IsSpellHelpful", "IsHelpfulSpell"), name)) and true or false
end

-- Whether a spell is cast on a unit at a distance (melee range counts).
function Ranks.HasRange(name)
  local fn = Host.Api.Fn("C_Spell", "SpellHasRange")
  if fn then return Plain(Call(fn, name)) and true or false end
  -- C_Spell.GetSpellInfo returns a table; the older global, maxRange 6th.
  local info, _, _, _, _, maxRange = Call(Host.Api.Fn("C_Spell", "GetSpellInfo"), name)
  local max = type(info) == "table" and Plain(info.maxRange) or Plain(maxRange)
  return (tonumber(max) or 0) > 0
end

local Clip = Host.Text.ClipBytes
-- Variant suffixes (" MO", " P1") leave a ranked preset this many bytes.
local VARIANT_ROOM = Macros.NAME_MAX - 3

-- "Greater Blessing of Kings" and "... of Might" clip to the same name:
-- keep the last word ("Greater Kings"), else number them, so saving one
-- preset never replaces another. Other names are WoW's 16-byte clip.
local function Names(list)
  local count, taken = {}, {}
  local function room(e) return e.target and VARIANT_ROOM or Macros.NAME_MAX end
  for _, e in ipairs(list) do
    local key = Clip(e.spell, room(e))
    count[key] = (count[key] or 0) + 1
  end
  for _, e in ipairs(list) do
    e.name = Clip(e.spell, Macros.NAME_MAX)
    if count[Clip(e.spell, room(e))] > 1 then
      local max, head, last = room(e), e.spell:match("^(.-)%s*(%S+)$")
      local name = head and #last + 2 <= max and Host.Trim(Clip(head, max - #last - 1)) .. " " .. last
      for n = 2, 99 do
        if name and name ~= " " .. last and not taken[name] then break end
        name = Clip(e.spell, max - #tostring(n) - 1) .. " " .. n
      end
      e.name = name
    end
    taken[e.name] = true
  end
end

function Ranks.Presets()
  if presets then return presets end
  presets = {}
  if not Ranks.Supported() then return presets end
  local class = Host.Class()
  for _, name in ipairs(Macros.Suggest.Spells()) do
    local rank
    if Macros.Suggest.inBook[name] then rank = select(2, Ranks.Highest(name)) end
    if rank then
      local e = byName[name]
      if not e then
        e = { spell = name, class = class, mode = "ranks", ranked = true }
        if not Ranks.HasRange(name) then
          e.self = nil -- a plain /cast
        elseif Helpful(name) then
          e.target, e.kind, e.fallback, e.self, e.party = "mouseover", "help", true, true, true
        else
          e.target, e.enemy, e.fallback = "target", true, true
        end
        byName[name] = e
      end
      e.desc = Locale:Format("macros.ranks.always_your_highest_rank_now_rank_rank.2f1551", { rank = rank })
      presets[#presets + 1] = e
    end
  end
  table.sort(presets, function(a, b) return a.spell < b.spell end)
  Names(presets)
  return presets
end

-- Apply moves kept for later.
function Ranks.Flush()
  local pending = Ranks.upgrade.current
  if not pending then
    if retry then retry.Stop() end
    return
  end
  local buttons, macros = Apply(pending)
  if buttons then Report(buttons, macros) end
end

local function SpellsChanged()
  if not (Ranks.Supported() and Host.On("highestRank")) then return end
  local moved = Ranks.Update()
  if next(moved) then
    local buttons, macros = Ranks.Apply(moved)
    if buttons then Report(buttons, macros) end
  end
end

local function Stale() trackedStale = true end
-- Games without ranks register nothing.
if Ranks.Supported() then
  retry = Host.Ticker(1, Ranks.Flush, "macro ranks")
  Host.Events({ SPELLS_CHANGED = function() presets = nil; SpellsChanged() end,
    ACTIONBAR_SLOT_CHANGED = Stale, UPDATE_MACROS = Stale,
    PLAYER_REGEN_ENABLED = function() Ranks.Flush() end },
    "macro ranks")
end
