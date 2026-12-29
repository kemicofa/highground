local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local Macros = ns.Macros
local Host = Macros.Host
local C = Macros.Compiler

---------------------------------------------------------------------------
-- Macros.Analyze(text[, opts]): Compile (macros/Compiler.lua) plus checks
-- that need the game: items you don't have, spells missing from your
-- spellbook (Macros.Known), pinned spell ranks (macros/Ranks.lua) and
-- toggles (cancelaura of the spell it casts).
-- opts.pet: pet macro, skip the spellbook check.
---------------------------------------------------------------------------
-- Addons register their slash commands while loading: read the client's
-- list again once they all have (macros/Compiler.lua C.InClient).
Host.Events({ PLAYER_LOGIN = function() C.InClientReset() end }, "macro commands")

-- Whether a spell is in your spellbook (by name).
function Macros.Known(name)
  return Host.value((Host.call(Host.Api.Fn("C_Spell", "GetSpellInfo"), name))) ~= nil
end

local function Owned(name)
  return Host.Api.ItemCount(name) > 0 or Host.Api.IsEquippedItem(name)
end

local function Slot(name)
  return name == "" or tonumber(name) or name:find("^%d+%s+%d+$") or name:lower() == "null"
end

-- Spells you are missing for a macro on this game.
function Macros.Missing(o)
  local missing = {}
  local list = o.verb == "castsequence" or o.verb == "castrandom"
  for _, spell in ipairs(Macros.Needs(o)) do
    local name = Macros.Ranks.Parse(spell)
    if not Slot(name) and not Macros.Known(name) and not (list and Owned(spell)) then missing[#missing + 1] = name end
  end
  return missing
end

-- A one-word verdict of an Analyze result and its colour token:
-- "2 ERRORS" danger, "1 WARNING" warning, "OK" success.
function Macros.Verdict(result)
  local Plural = Host.Plural
  if result.errors > 0 then return Plural(result.errors, "ERROR"), "danger" end
  if result.warnings > 0 then return Plural(result.warnings, "WARNING"), "warning" end
  return "OK", "success"
end

-- A sequence or random list may contain either spells or usable items.
-- Check each step but report a repeated problem only once on that line.
local function CheckStep(e, action, checked, pet, warn)
  if checked then
    if checked[action] then return end
    checked[action] = true
  end
  local spell, pinned = Macros.Ranks.Parse(action)
  if Slot(spell) then return end
  local equip = e.cmd == "equip"
  if not equip and Macros.Known(spell) then return spell, pinned end
  if Owned(action) then return end
  if equip or (e.cmd == "use" or e.cmd == "userandom") and not pinned then
    if Host.Api.Fn("C_Item", "GetItemCount") then
      warn(e.n, Locale:Format("macros.analyze.you_don_t_have_item_in_your.e5c676", { item = action }))
    end
  elseif not pet then
    warn(e.n, Locale:Format(e.cmd == "cast" and "macros.analyze.spell_is_not_in_your_spellbook_other.9f2172"
      or "macros.analyze.missing_step", { spell = spell }))
    return spell, pinned
  end
end

local function CheckActions(e, result, cancelled, pet, warn)
  local multiple = #e.clauses > 1 or e.clauses[1] and e.clauses[1].steps
  local checked, unranked = multiple and {}, multiple and {}
  local spells
  for _, c in ipairs(e.clauses) do
    for i = 1, c.steps and #c.steps or 1 do
      local action = c.steps and c.steps[i] or c.action
      local spell, pinned = CheckStep(e, action, checked, pet, warn)
      if spell and not pet then
        if cancelled[spell:lower()] then result.toggles = true end
        if pinned then
          spells = spells or {}
          spells[#spells + 1] = { spell, pinned }
        elseif unranked then
          unranked[spell] = true
        end
      end
    end
  end
  if not spells then return end
  -- A rank beside the same unranked spell is a deliberate downrank.
  if not Macros.Ranks.Supported() then
    warn(e.n, Locale:Get("macros.analyze.this_game_has_no_spell_ranks_leave.d5de73"))
    return
  end
  for _, entry in ipairs(spells) do
    local spell, pinned = entry[1], entry[2]
    local _, top = Macros.Ranks.Highest(spell)
    if top and top > pinned and not (unranked and unranked[spell]) then
      warn(e.n, Locale:Format("macros.analyze.spell_stays_on_rank_pinned_you_know.8d7e09", { spell = spell, pinned = pinned, top = top }))
    elseif top and pinned > top then
      warn(e.n, Locale:Format("macros.analyze.you_don_t_know_rank_pinned_of.234974", { pinned = pinned, spell = spell }))
    end
  end
end

function Macros.Analyze(text, opts)
  local result = C.Compile(text)
  local cancelled, castSeen = {}, false
  local function warn(line, msg)
    result.problems[#result.problems + 1] = { line = line, level = "warning", text = msg }
    result.warnings = result.warnings + 1
  end
  for _, e in ipairs(result.lines) do
    if e.cmd == "stopcasting" and castSeen then
      warn(e.n, Locale:Get("macros.analyze.stopcasting_after_a_spell_does_not_guarantee.22b324"))
    end
    if e.cmd == "cast" or e.cmd == "castsequence" or e.cmd == "castrandom" then
      if castSeen then result.multiple = true end
      if e.cmd == "castsequence" then result.sequence = true end
      castSeen = true
    end
    if e.cmd == "cancelaura" and e.clauses then
      for _, c in ipairs(e.clauses) do cancelled[c.action:lower()] = true end
    elseif e.clauses and (e.cmd == "equip" or C.ActionVerb(e.cmd)) then
      CheckActions(e, result, cancelled, opts and opts.pet, warn)
    end
  end
  return result
end
