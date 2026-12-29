local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local Macros = ns.Macros

---------------------------------------------------------------------------
-- Writing macros into WoW's macro tabs: General (account-wide) or
-- Character. Same name in the chosen tab: updated in place. Macros can't be
-- created or edited in combat.
---------------------------------------------------------------------------
Macros.ICON = 134400 -- question mark: #showtooltip shows the spell instead

local Host = Macros.Host
local Call, Plain = Host.call, Host.value

local function Capacity()
  return MAX_ACCOUNT_MACROS or 120, MAX_CHARACTER_MACROS or (Host.Client() ~= "retail" and 18 or 30)
end
function Macros.Limits()
  local general, character = Call(GetNumMacros)
  return Plain(general) or 0, Plain(character) or 0, Capacity()
end

-- fn(index, name, body, icon, perCharacter) for each existing macro, read
-- live without building tables; stops early when fn returns true.
-- perCharacter nil walks both tabs, else only that one.
function Macros.Each(fn, perCharacter)
  local general, character, maxGeneral = Macros.Limits()
  local function walk(from, to, inCharacter)
    for index = from, to do
      local name, icon, body = Call(GetMacroInfo, index)
      name = Plain(name)
      if type(name) == "string" and fn(index, name, Plain(body) or "", Plain(icon), inCharacter) then return true end
    end
  end
  if perCharacter ~= true and walk(1, general, false) then return end
  if perCharacter ~= false then walk(maxGeneral + 1, maxGeneral + character, true) end
end

local function Record(index, name, body, icon, perCharacter)
  return { name = name, icon = icon, body = body, index = index, perCharacter = perCharacter, existing = true }
end

-- Your existing macros, read live: { name, body, icon, index, perCharacter, existing = true }.
function Macros.Existing()
  local out = {}
  Macros.Each(function(...) out[#out + 1] = Record(...) end)
  return out
end

-- The macro with this name in one tab (General unless perCharacter), or nil.
-- A name in neither tab costs one lookup.
function Macros.Find(name, perCharacter)
  if type(name) ~= "string" or (Plain(Call(GetMacroIndexByName, name)) or 0) <= 0 then return nil end
  local found
  Macros.Each(function(index, n, body, icon, inCharacter)
    if n == name then found = Record(index, n, body, icon, inCharacter); return true end
  end, perCharacter == true)
  return found
end

local function At(index, name, character)
  local n, icon, body = Call(GetMacroInfo, index)
  body = Plain(body)
  if Plain(n) == name and type(body) == "string" then return Record(index, name, body, Plain(icon), character) end
end

-- Reads for display can use the first match. Writes and restores need a
-- unique target in the right tab, even if the global name lookup is stale.
-- A failed read is not proof that a slot is empty.
function Macros.Unique(name, perCharacter, batch)
  perCharacter = perCharacter == true
  local general, character = Call(GetNumMacros)
  local accountMax, characterMax = Capacity()
  local count, limit, offset = Plain(general), accountMax, 0
  if perCharacter then count, limit, offset = Plain(character), characterMax, accountMax end
  if type(count) ~= "number" or count < 0 or count > limit or count % 1 ~= 0 then return nil, false end
  -- One index per tab for this synchronous batch only. Never reuse macro
  -- text from the index. Reordered or resized tabs fall back to a scan.
  local tab = batch and batch[perCharacter]
  if tab and tab.count == count then
    local index = tab.slots[name]
    if index == false then return nil, false end
    if index then
      local current = At(index, name, perCharacter)
      if current then return current, true end
    elseif Plain(Call(GetMacroIndexByName, name)) == 0 then return nil, true end
  end
  local found, slots = nil, batch and {}
  for index = offset + 1, offset + count do
    local n, icon, body = Call(GetMacroInfo, index)
    n = Plain(n)
    if type(n) ~= "string" then return nil, false end
    if slots then slots[n] = slots[n] == nil and index or false end
    if n == name then
      body = Plain(body)
      if found or type(body) ~= "string" then return nil, false end
      found = Record(index, n, body, Plain(icon), perCharacter)
    end
  end
  if batch then batch[perCharacter] = { slots = slots, count = count } end
  return found, true
end

local function Created(after, index)
  local accountMax, characterMax = Capacity()
  local function InTab(i)
    if type(i) ~= "number" or i < 1 or i > accountMax + characterMax then return false end
    return (i > accountMax) == after.perCharacter
  end
  if not InTab(index) then index = Plain(Call(GetMacroIndexByName, after.name)) end
  return InTab(index) and At(index, after.name, after.perCharacter)
end

-- A return value alone cannot tell whether the game applied a write.
-- Capture the old text before calling it, then only add a history entry
-- once the new text exists. An ignored edit cannot evict the 40th backup.
local function Backed(before, after, reason, change, batch)
  local ok, index = pcall(change)
  local written
  if before then written = At(before.index, after.name, after.perCharacter)
  elseif ok then written = Created(after, Plain(index)) end
  if not written then written = Macros.Unique(after.name, after.perCharacter) end
  if not written then return false end
  local tab = batch and batch[after.perCharacter]
  if tab and not before then
    tab.slots[after.name] = written.index
    tab.count = tab.count + 1
  end
  local exact = written.body == after.body
  if Macros.Backups and (not before or written.body ~= before.body) then
    after.body = written.body
    Macros.Backups.Record(before, after, reason)
  end
  return exact
end

-- Why nothing can be written now; read at use, in the selected language.
function Macros.CombatMessage() return Locale:Get("macros.store.leave_combat_first_macros_can_t_change.6a7314") end

-- Tab names are display text. Scope keys and exported flags stay stable.
function Macros.TabName(perCharacter, sentence)
  local tab = perCharacter and Locale:Get("macros.backups.character.ee9946") or Locale:Get("highground.hub.general.9239ee")
  if sentence and Locale:GetLocale() == "enUS" then return tab:lower() end
  return tab
end

-- Validate the trimmed destination just as it will be passed to WoW.
function Macros.ValidName(name)
  return type(name) == "string" and name ~= "" and #name <= Macros.NAME_MAX and not name:find("%c")
end

-- Returns ok, message.
function Macros.Save(name, body, perCharacter, expected, batch)
  if InCombatLockdown() then return false, Macros.CombatMessage() end
  name = type(name) == "string" and Host.Trim(name) or ""
  if not Macros.ValidName(name) then return false, Locale:Get("macros.name.limit") end
  if type(body) ~= "string" or #body > Macros.BODY_MAX then return false, Locale:Format("macros.body.limit", { limit = Macros.BODY_MAX }) end
  local tab = Macros.TabName(perCharacter, true)
  local old, readable = Macros.Unique(name, perCharacter, batch)
  if not readable then return false, Locale:Format("macros.save.unverified", { name = name }) end
  if expected ~= nil and expected ~= (old and old.body or false) then
    return false, Locale:Format("macros.save.changed", { name = name })
  end
  local after = { name = name, body = body, perCharacter = perCharacter == true }
  if old then
    if old.body == body then return true, Locale:Format("macros.store.unchanged_name.465c12", { name = name }) end
    local ok = Backed(old, after, Locale:Get("macros.store.edit_import.270fbc"),
      function() EditMacro(old.index, name, old.icon or Macros.ICON, body) end, batch)
    return ok, ok and (Locale:Format("macros.store.updated_name_in_your_tab_macros.7afc0d", { name = name, tab = tab })) or Locale:Get("macros.store.could_not_update_the_macro.133492")
  end
  local general, character, maxGeneral, maxCharacter = Macros.Limits()
  if (perCharacter and character >= maxCharacter) or (not perCharacter and general >= maxGeneral) then
    return false, Locale:Format("macros.store.your_tab_macro_tab_is_full.3dee79", { tab = tab })
  end
  if not Backed(nil, after, Locale:Get("macros.store.create_import.922dc7"), function()
    return CreateMacro(name, Macros.ICON, body, perCharacter and true or false)
  end, batch) then
    return false, Locale:Get("macros.store.could_not_create_the_macro.9007df")
  end
  return true, Locale:Format("macros.store.added_name_to_your_tab_macros.7d3f92", { name = name, tab = tab })
end

-- New text for an existing macro, keeping its name and icon. Returns ok.
function Macros.Rewrite(m, body, batch)
  if InCombatLockdown() or type(body) ~= "string" or #body > Macros.BODY_MAX then return false end
  local old = Macros.Unique(m.name, m.perCharacter, batch)
  if not old or old.index ~= m.index or old.body ~= m.body then return false end
  if old.body == body then return true end
  return Backed(old, { name = old.name, body = body, perCharacter = old.perCharacter }, Locale:Get("macros.store.rank_update.e0bea8"),
    function() EditMacro(old.index, old.name, old.icon or Macros.ICON, body) end)
end
