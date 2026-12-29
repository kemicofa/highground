local _, ns = ...
local Locale = ns.Macros.Host.Messages
local Macros = ns.Macros
local Host = Macros.Host
local Suggest = {}
Macros.Suggest = Suggest

---------------------------------------------------------------------------
-- Autocomplete providers for Kit.Dropdown (ui/kit/Lists.lua). A provider
-- gets the text before the cursor and returns the word being typed and
-- candidates ({ text, icon?, hint? }); accepting replaces that word. More
-- sources in macros/Sources.lua.
---------------------------------------------------------------------------
Suggest.LIMIT = 200 -- matches kept; the list scrolls through them
local Call, Plain = Host.call, Host.value

local Config = Macros.Config

-- A list that takes each name once: add(name[, item]) appends item (the
-- name itself by default) unless the name is empty or already in.
-- Returns list, set (names in it), add.
function Suggest.Unique()
  local list, set = {}, {}
  return list, set, function(name, item)
    if type(name) ~= "string" or name == "" or set[name] then return end
    set[name] = true
    list[#list + 1] = item or name
  end
end

-- Spells in your spellbook and your pet's, plus your class's catalog
-- spells for this game (so preset spells you have not learned show too).
-- Cached until SPELLS_CHANGED.
local spellCache
Suggest.inBook = {}

function Suggest.Spells()
  if spellCache then return spellCache end
  local list, set, add = Suggest.Unique()
  local book = C_SpellBook
  if book and book.GetNumSpellBookSkillLines and Enum and Enum.SpellBookSpellBank then
    for line = 1, Plain(Call(book.GetNumSpellBookSkillLines)) or 0 do
      local info = Call(book.GetSpellBookSkillLineInfo, line)
      local first, count = info and info.itemIndexOffset or 0, info and info.numSpellBookItems or 0
      for i = first + 1, first + count do
        local item = Call(book.GetSpellBookItemInfo, i, Enum.SpellBookSpellBank.Player)
        if not (item and item.isPassive) then
          add(Plain(Call(book.GetSpellBookItemName, i, Enum.SpellBookSpellBank.Player)))
        end
      end
    end
  elseif GetNumSpellTabs then
    for tab = 1, Plain(Call(GetNumSpellTabs)) or 0 do
      local _, _, offset, count = Call(GetSpellTabInfo, tab)
      for i = (offset or 0) + 1, (offset or 0) + (count or 0) do
        if not Plain(Call(IsPassiveSpell, i, "spell")) then
          add(Plain(Call(GetSpellBookItemName, i, "spell")))
        end
      end
    end
    for i = 1, Plain(Call(HasPetSpells)) or 0 do
      add(Plain(Call(GetSpellBookItemName, i, "pet")))
    end
  end
  wipe(Suggest.inBook)
  for name in pairs(set) do Suggest.inBook[name] = true end
  local class = Host.Class()
  for _, e in ipairs(Macros.catalog) do
    if not e.lines and (e.class == nil or e.class == class) then add(Macros.SpellFor(e.spell, nil, e.class)) end
  end
  table.sort(list)
  spellCache = list
  return list
end

function Suggest.ClearSpells() spellCache = nil end

-- Row icon of a spell suggestion (Kit.Dropdown calls it when the row is
-- first drawn): the spell's texture, else item.fallbackIcon.
function Suggest.SpellIcon(item)
  return Host.SpellTexture(item.text) or item.fallbackIcon
end

-- Best matches for word in list: prefix, then word start, then anywhere.
function Suggest.Match(list, word, hint)
  local w = (word or ""):lower()
  local ranked = {}
  for _, item in ipairs(list) do
    local text = type(item) == "table" and item.text or item
    local l = text:lower()
    local rank = (w == "" and 2) or (l:sub(1, #w) == w and 1) or (l:find(" " .. w, 1, true) and 2)
      or (#w >= 2 and l:find(w, 1, true) and 3)
    if rank and l ~= w then
      local src = type(item) == "table" and item or {}
      ranked[#ranked + 1] = { rank = rank, text = text, hint = src.hint or hint, at = #ranked,
        icon = src.icon, fallbackIcon = src.fallbackIcon }
    end
  end
  local book = Suggest.inBook
  table.sort(ranked, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    local ka, kb = book[a.text] and 1 or 0, book[b.text] and 1 or 0 -- yours before catalog-only
    if ka ~= kb then return ka > kb end
    if w == "" then return a.at < b.at end -- nothing typed: keep the source's order
    return a.text < b.text
  end)
  local out = {}
  for i = 1, math.min(Suggest.LIMIT, #ranked) do out[i] = ranked[i] end
  return out
end

-- Providers ----------------------------------------------------------------
function Suggest.SpellProvider(before)
  local word = before:match("^%s*(.-)$")
  local out = Suggest.Match(Suggest.Spells(), word)
  for _, o in ipairs(out) do
    o.icon = Suggest.SpellIcon
    if not Suggest.inBook[o.text] then o.hint = Locale:Get("macros.suggest.not_learned.845973") end
  end
  return word, out
end

-- Marker numbers for /tm, Skull first, and reset= words, rebuilt when the
-- language changes so their hints follow it.
local MARKERS, RESETS, listsLocale = {}, {}, nil
local function Lists()
  local locale = Locale:GetLocale()
  if listsLocale == locale then return MARKERS, RESETS end
  listsLocale = locale
  for i = #Config.MARKERS, 1, -1 do
    MARKERS[#Config.MARKERS - i + 1] = { text = tostring(i), hint = Config.MARKERS[i] }
  end
  MARKERS[#Config.MARKERS + 1] = { text = "0", hint = Locale:Get("macros.suggest.clear.168cbb") }
  for i, r in ipairs(Config.RESETS) do RESETS[i] = { text = r.key, hint = r.hint } end
  return MARKERS, RESETS
end
local UNIT_LIST, VALUES, DIRECTIVES = Config.SUGGEST_UNITS, Config.CONDITION_VALUES, Config.DIRECTIVES

local COND_LIST
local function Conditions()
  if COND_LIST then return COND_LIST end
  COND_LIST = {}
  for name in pairs(Macros.Compiler.CONDITIONS) do
    if Macros.Compiler.Available("condition", name) then -- only this game's
      COND_LIST[#COND_LIST + 1] = name
      COND_LIST[#COND_LIST + 1] = "no" .. name
    end
  end
  table.sort(COND_LIST)
  return COND_LIST
end

-- Macro text: what fits where the cursor is.
function Suggest.CodeProvider(before)
  local line = before:match("([^\n]*)$") or ""
  local directive = line:match("^%s*#(%a*)$")
  if directive then return directive, Suggest.Match(DIRECTIVES, directive), " " end
  local shown = line:match("^%s*#show%a*%s+([^;]*)$")
  if shown then return Suggest.SpellProvider(shown) end
  local cmd = line:match("^%s*/(%a*)$")
  if cmd then
    local list = {}
    for name in pairs(Macros.Compiler.COMMANDS) do
      if Macros.Compiler.Available("command", name) then list[#list + 1] = { text = name, hint = Config.COMMAND_HINTS[name] } end
    end
    return cmd, Suggest.Match(list, cmd), " "
  end
  local script, code = line:match("^%s*/(%a+)%s(.*)$")
  script = script and script:lower()
  if script == "run" or script == "script" then return Suggest.ScriptProvider(code) end
  local open = line:match(".*()%[")
  local close = line:match(".*()%]")
  if open and (not close or close < open) then
    local word = line:sub(open + 1):match("([^,%s]*)$") or ""
    local unit = word:match("^@(.*)$")
    if unit then return unit, Suggest.Match(UNIT_LIST, unit, "unit") end
    if word:match("^target=") then return word:sub(8), Suggest.Match(UNIT_LIST, word:sub(8), "unit") end
    local name, value = word:match("^(%a+):(.*)$")
    if name == "known" or name == "noknown" then return Suggest.SpellProvider(value) end
    local values = name and VALUES[(name:gsub("^no", ""))]
    if values then
      local last = value:match("([^/]*)$") -- mod:shift/ctrl: one value per /
      return last, Suggest.Match(values, last)
    end
    if name then return "", {} end
    return word, Suggest.Match(Conditions(), word, "condition")
  end
  local command = line:match("^%s*/(%a+)")
  if command and Macros.Compiler.COMMANDS[command:lower()] then
    local kind = command:lower()
    if kind == "tm" or kind == "targetmarker" then
      local n = line:match("[%]%s](%d?)$")
      if n then return n, Suggest.Match((Lists()), n) end
    end
    if kind == "castsequence" then
      local r = line:match("reset=([%w/]*)$")
      if r then local last = r:match("([^/]*)$"); return last, Suggest.Match(select(2, Lists()), last) end
    end
    if kind == "cast" or kind == "use" or kind == "cancelaura" or kind == "castsequence" or kind == "castrandom" then
      local word = line:match("[%];,]%s*!?([^%];,]*)$") or line:match("^%s*/%a+%s+!?([^%[%];,]*)$")
      if word and kind == "use" then return Suggest.ItemProvider(word) end
      if word and kind == "cancelaura" then return Suggest.AuraProvider(word) end
      if word then return Suggest.SpellProvider((word:gsub("^reset=%S*%s+", ""))) end
    end
  end
  return "", {}
end

-- A provider for a comma-separated field ("Ice Block, Invis"): provider
-- completes the piece after the last comma.
function Suggest.LastItem(provider)
  return function(before) return provider(before:match("([^,]*)$")) end
end

-- Give box a suggestion list (Kit.Dropdown.Attach). Call after the box's
-- own SetScript calls (SetScript drops hooks).
function Suggest.Attach(box, provider, multiline)
  if multiline then return Host.Kit.Dropdown.Attach(box, provider, true) end
  -- In a form field, replace the current name through the next separator.
  -- Keep spaces before commas and any explicit rank or adjacent steps.
  Host.Kit.Dropdown.Attach(box, function(before, after)
    local word, items, suffix = provider(before)
    local tail = after and after:match("^[^,(]*") or ""
    return word, items, suffix, #(tail:gsub("%s+$", ""))
  end)
end

Host.Events({ SPELLS_CHANGED = function() Suggest.ClearSpells() end }, "macros suggest")
