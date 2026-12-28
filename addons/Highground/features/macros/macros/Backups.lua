local _, ns = ...
local Locale, Localization = ns.Macros.Host.Messages, ns.Macros.Host.Localization
local M = ns.Macros
local H = M.Host
local B = {}
M.Backups = B

local function Character() return H.Scope.Character() end
local function Store(perCharacter)
  return H.Scope.Saved("macroBackups", perCharacter and "character" or "account")
end

local function Integer(n)
  return type(n) == "number" and n >= 0 and n < 2 ^ 53 and n % 1 == 0
end

local function Snapshot(m)
  return type(m) == "table" and type(m.name) == "string" and m.name ~= "" and #m.name <= M.NAME_MAX
    and not m.name:find("%c") and type(m.body) == "string" and #m.body <= M.BODY_MAX
    and (m.perCharacter == nil or type(m.perCharacter) == "boolean")
    and (m.icon == nil or type(m.icon) == "string" or Integer(m.icon))
end

local function Valid(e, character)
  return type(e) == "table" and Integer(e.at) and Integer(e.sequence)
    and Snapshot(e.after) and (e.after.perCharacter == true) == character
    and (not character or type(e.character) == "string")
    and (e.before == nil or Snapshot(e.before) and e.before.name == e.after.name
      and (e.before.perCharacter == true) == character)
    and (e.reason == nil or type(e.reason) == "string")
    and (e.author == nil or type(e.author) == "string")
    and (e.undone == nil or type(e.undone) == "boolean")
end

function B.All()
  local list = {}
  for _, character in ipairs({ false, true }) do
    for _, e in ipairs(Store(character)) do
      if Valid(e, character) then list[#list + 1] = e end
    end
  end
  table.sort(list, function(a, b) return a.at > b.at or a.at == b.at and a.sequence > b.sequence end)
  while #list > 40 do table.remove(list) end
  return list
end
function B.Record(before, after, reason)
  local shared = H.Scope.Store("account")
  local sequence = tonumber(shared.macroSequence)
  if not Integer(sequence) then
    sequence = 0
    for _, old in ipairs(B.All()) do sequence = math.max(sequence, old.sequence) end
  end
  shared.macroSequence = sequence + 1
  local e = { before = before, after = after, reason = reason or Locale:Get("macros.backups.edit.530164"), at = time(),
    character = Character(), sequence = shared.macroSequence,
    author = H.DisplayName(H.value(H.call(GetUnitName, "player", true)) or H.value(H.call(UnitName, "player"))) }
  local list = Store(after.perCharacter)
  table.insert(list, 1, e)
  while #list > 40 do table.remove(list) end
  return e
end
local CHANGED = "macros.backups.the_macro_changed_again_restore_its_newest.becc21"
-- Why a backup cannot be restored now, or nil and the macro it changes.
function B.Check(e)
  if InCombatLockdown() then return Locale:Get("macros.backups.leave_combat_before_restoring_a_macro.661f7a") end
  local character = type(e) == "table" and type(e.after) == "table" and e.after.perCharacter == true
  if not Valid(e, character) then return Locale:Get("macros.backups.could_not_restore_the_macro.833691") end
  if e.undone then return Locale:Get("macros.backups.already_restored.71b4c5") end
  local after = e.after
  if after.perCharacter and e.character ~= Character() then return Locale:Get("macros.backups.restore_this_macro_on_its_original_character.b72fac") end
  -- Identical text can recur. Check the newest outstanding write to this
  -- name and tab, including when a confirmation outlives its history entry.
  local newest
  for _, entry in ipairs(Store(character)) do
    if Valid(entry, character) and not entry.undone and entry.after.name == after.name then newest = entry; break end
  end
  if newest ~= e then return Locale:Get(CHANGED) end
  local current = M.Unique(after.name, character)
  if not current or current.body ~= after.body then return Locale:Get(CHANGED) end
  return nil, current
end

function B.Undo(e)
  local why, current = B.Check(e)
  if why then return false, why end
  local ok
  if e.before then
    ok = pcall(EditMacro, current.index, e.before.name, e.before.icon or M.ICON, e.before.body)
  elseif DeleteMacro then ok = pcall(DeleteMacro, current.index) end
  local restored, readable = M.Unique(current.name, current.perCharacter)
  if not ok or not readable or (restored and restored.body) ~= (e.before and e.before.body) then
    return false, Locale:Get("macros.backups.could_not_restore_the_macro.833691")
  end
  e.undone = true
  if M.Window.Refresh then M.Window.Refresh() end
  return true, e.before and Locale:Get("macros.backups.previous_macro_restored.6ec721") or Locale:Get("macros.backups.created_macro_removed.4a6fe7")
end
function B.Open()
  if not B.win then
    B.win = H.Kit.Browser(H.PREFIX .. "MacroBackups", { title = Locale:Get("macros.backups.macro_history.5e12f2"),
      hint = Locale:Get("macros.backups.this_character_s_macro_changes_and_shared.10ef5c"),
      data = function()
        local list = {}
        for i, e in ipairs(B.All()) do
          list[#list + 1] = { key = i, backup = e, title = e.after.name,
            summary = (e.reason or Locale:Get("macros.backups.edit.530164")) .. "  ·  " ..
              (e.undone and Locale:Get("macros.backups.already_restored.71b4c5") or H.call(date, "%m-%d %H:%M", e.at) or ""),
            detail = Locale:Format("macros.backups.value1_macro_value3_before_value5_after_e.2ac14a", { value1 = (e.after.perCharacter and Locale:Get("macros.backups.character.ee9946") or Locale:Get("highground.hub.general.9239ee")), value3 = (e.author and ("\n" .. e.author) or ""), value5 = (e.before and e.before.body or Locale:Get("macros.backups.did_not_exist.2c9e7b")), e_after_body = e.after.body }) }
        end
        return list
      end,
      -- A restore cannot itself be undone: the second click on the same
      -- backup confirms (Kit.Confirmation); another backup or hiding resets.
      actions = { { label = Locale:Get("macros.backups.undo_change.4fb8fe"), enabled = function(e) return not e.backup.undone end,
        run = function(e)
          local backup = e.backup
          local why = B.Check(backup)
          if why then B.confirm:Reset(); return false, why end
          if not B.confirm:Request(backup) then
            return nil, Locale:Format(backup.before and "macros.history.confirm.restore" or "macros.history.confirm.delete",
              { name = backup.after.name })
          end
          return B.Undo(backup)
        end } },
    })
    B.confirm = H.Kit.Confirmation(B.win)
  end
  B.win:Open(); return B.win
end

H.Scope.Listen(function() H.Scope.Close(B.win) end)
