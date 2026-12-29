local _, ns = ...
local Core, P, Parts, CS, Codec, L = ns.Core, ns.Options.Profiles, ns.SettingsParts, ns.CharacterSettings, ns.Codec, ns.Locale

---------------------------------------------------------------------------
-- Profiles: your other characters' settings and imported ones, per addon.
-- Imports are named after the character that exported them:
-- HighgroundDB.profileImports = { { name, received, addons = { [addon] =
-- data } } }, or { name, received, snap } for a profile saved by an older
-- version (every addon's part of one snapshot). Copying replaces this
-- character's settings for that addon; for Battlegrounds, every size.
---------------------------------------------------------------------------
local function Imports() return ns.Saved.Table(Core.db, "profileImports") end
local function Valid(addon) for _, key in ipairs(Parts.ADDONS) do if key == addon then return true end end end

-- A whole profile from an older version kept shared panel values (timer
-- scale and widths, compact) that each addon's own values derive from:
-- derive them before taking one addon's part.
local function Normalized(snap)
  local prepared = P.Prepare(snap)
  if not prepared then return end
  if not prepared.setup then return snap end
  local copy = ns.Saved.Copy(snap)
  copy.setup.style = prepared.setup.style
  return copy
end

-- A confirmation belongs to the record the player saw. Import indices
-- can shift while waiting for a second click.
local function Record(source)
  if type(source) ~= "table" then return end
  local record
  if type(source.character) == "string" and not source.import then
    record = CS.Entry(source.character)
  elseif not source.character and type(source.import) == "number" and source.import > 0 and source.import % 1 == 0 then
    record = Imports()[source.import]
  end
  if type(record) == "table" and (not source.record or record == source.record) then return record end
end

-- What a profile holds for addon: a snapshot, or for Battlegrounds one per size.
local function Data(source, addon)
  local item = Record(source)
  if not item then return end
  if type(item.addons) == "table" then
    local part = item.addons[addon]
    return type(part) == "table" and part or nil
  end
  if type(item.snap) ~= "table" then return end
  local snap = Normalized(item.snap)
  if not snap then return end
  if addon ~= "battlegrounds" then return Parts.Filter(snap, addon) end
  local sizes = {}
  for _, scope in ipairs(CS.SCOPES) do sizes[scope] = Parts.Filter(snap, addon) end
  return sizes
end
CS.ProfileData = Data

-- Do not expand an old snapshot into four size copies just to list it.
-- Without a filter (delete by name), look across all addons in one pass.
local function Offers(record, addon)
  if type(record) ~= "table" or type(record.name) ~= "string" or not record.name:find("%S") then return end
  if type(record.addons) == "table" then
    if addon then return type(record.addons[addon]) == "table" and addon end
  elseif type(record.snap) ~= "table" or not P.Prepare(record.snap) then return
  elseif addon then return addon end
  local first
  for _, key in ipairs(Parts.ADDONS) do
    if type(record.addons) ~= "table" or type(record.addons[key]) == "table" then
      if key == "shared" or ns.Modules.Active(key) then return key end
      first = first or key
    end
  end
  return first
end

local function Qualified(entry)
  local full = entry.identity
  if type(entry.name) == "string" and type(full) == "string" and full:match("^([^-]+)%-.+$") == entry.name then return Core.DisplayName(full, true) end
end

-- Keep ordinary names short. Only namesakes need realm labels.
function CS.Profiles(addon)
  local own, list, seen = CS.Key(), {}, {}
  local function add(item)
    item.source.record = item.record
    local name = item.name:lower()
    seen[name] = (seen[name] or 0) + 1
    list[#list + 1] = item
  end
  if own then
    for key, entry in pairs(type(Core.db.characters) == "table" and Core.db.characters or {}) do
      local offered = type(key) == "string" and key ~= "" and key ~= own and CS.Entry(key) and Offers(entry, addon)
      if offered then
        add({ source = { character = key }, record = entry, name = entry.name, full = Qualified(entry),
          class = type(entry.class) == "string" and entry.class or nil, kind = "character", addon = offered })
      end
    end
    for i, item in ipairs(Imports()) do
      local offered = Offers(item, addon)
      if offered then
        add({ source = { import = i }, record = item, name = item.name, kind = "import", received = item.received, addon = offered })
      end
    end
  end
  local name = CS.Name()
  seen[name:lower()] = (seen[name:lower()] or 0) + 1
  for _, item in ipairs(list) do
    item.label = seen[item.name:lower()] > 1 and item.full or item.name
  end
  table.sort(list, function(a, b)
    if a.kind ~= b.kind then return a.kind == "character" end
    if a.label ~= b.label then return a.label < b.label end
    if a.kind == "character" then return a.source.character < b.source.character end
    return a.source.import < b.source.import
  end)
  table.insert(list, 1, { source = { character = own }, name = name, label = name, class = Core.me.class, kind = "self" })
  return list
end

local function Fail(key) return false, L:Get(key) end

-- Older exports may omit a size. Only a valid 10v10 snapshot can fill
-- those gaps. Check every size before changing settings or ending previews.
local function Check(snap, flavor)
  if type(snap) ~= "table" then return false end
  if flavor then snap.flavor = flavor end -- newly decoded imports only
  return P.Prepare(snap) ~= nil
end

local function ValidData(addon, data, flavor)
  if addon ~= "battlegrounds" then return Check(data, flavor) end
  if type(data) ~= "table" or type(data.bg10) ~= "table" then return false end
  for key, snap in pairs(data) do
    if not CS.SCOPE_SET[key] or not Check(snap, flavor) then return false end
  end
  return true
end

-- Replace this character's settings for addon with a profile's.
function CS.Copy(source, addon)
  if not Valid(addon) then return Fail("profiles.list.unknown_addon") end
  if InCombatLockdown() then return Fail("profiles.list.after_combat") end
  if not CS.loaded or type(source) ~= "table" then return Fail("profiles.list.missing") end
  if source.character == CS.Key() then return Fail("profiles.list.same") end
  local data = Data(source, addon)
  if type(data) ~= "table" then return Fail("profiles.list.missing") end
  if not ValidData(addon, data) then return Fail("profiles.list.invalid") end
  -- Panels unlocked for a preview or placement relock first.
  CS.StopPreview()
  if ns.Setup and ns.Setup.placement then ns.Setup.EndPlacement(false) end
  CS.Save()
  local entry = CS.Entry(nil, true)
  if addon == "battlegrounds" then
    local sizes = {}
    -- A profile without a size starts it from its 10v10 settings.
    for _, scope in ipairs(CS.SCOPES) do sizes[scope] = ns.Saved.Copy(data[scope] or data.bg10) end
    entry.addons.battlegrounds = sizes
    Core.pos.liveScope = nil
    CS.Update()
  else
    entry.addons[addon] = ns.Saved.Copy(data)
    CS.LoadPart(addon, data)
    Parts.Refresh()
  end
  CS.Changed()
  return true
end

function CS.Delete(source)
  if not CS.loaded or not Record(source) or source.character == CS.Key() then return false end
  if source.character then Core.db.characters[source.character] = nil
  else table.remove(Imports(), source.import) end
  CS.Changed()
  return true
end

---------------------------------------------------------------------------
-- Export and import. WB2: base64 of "WB2;n=<character>;f=<client>;a=<addon>;
-- x=<base64 of Codec.Pack(data)>". Older "WB1" profile codes still import.
---------------------------------------------------------------------------
function CS.Export(addon)
  if not CS.loaded or not Valid(addon) then return nil end
  CS.Save()
  local data = CS.Entry(nil, true).addons[addon]
  if not ValidData(addon, data) then return nil end
  local ok, packed = pcall(Codec.Pack, data)
  if not ok or #packed > 131072 then return nil end
  local name = P.CleanName(CS.Name()) or "?"
  return Codec.Encode64(table.concat({ "WB2", "n=" .. name, "f=" .. ns.CLIENT, "a=" .. addon,
    "x=" .. Codec.Encode64(packed) }, ";"))
end

function CS.Parse(text)
  if type(text) ~= "string" or ns.Util.secret(text) then return nil, L:Get("profiles.list.invalid") end
  text = text:gsub("%s+", "")
  local plain = Codec.Decode64(text) or ""
  if plain:match("^WB2;") then
    local fields = {}
    for token in plain:sub(5):gmatch("[^;]+") do
      local key, value = token:match("^([nfax])=(.*)$")
      if not key or fields[key] then return nil, L:Get("profiles.list.invalid") end
      fields[key] = value
    end
    local raw = fields.x and Codec.Decode64(fields.x)
    local data = raw and Codec.Unpack(raw)
    local addon, flavor = fields.a, fields.f
    if not (Valid(addon) and (flavor == "cata" or flavor == "retail") and ValidData(addon, data, flavor)) then
      return nil, L:Get("profiles.list.invalid")
    end
    return { name = P.CleanName(fields.n), addons = { [addon] = data }, addon = addon }
  end
  local snap, err = P.ParseString(text)
  if not snap then return nil, err end
  if not P.Prepare(snap) then return nil, L:Get("profiles.list.invalid") end
  return { name = snap.name, snap = snap }
end

local function Unique(name)
  local taken, own = {}, CS.Key()
  local function reserve(value)
    if type(value) == "string" then taken[value:lower()] = true end
  end
  for key, entry in pairs(type(Core.db.characters) == "table" and Core.db.characters or {}) do
    if key ~= own and type(entry) == "table" then reserve(entry.name); reserve(Qualified(entry)) end
  end
  for _, item in ipairs(Imports()) do if type(item) == "table" then reserve(item.name) end end
  local lower = name:lower()
  if not taken[lower] then return name end
  local n = 2
  while taken[lower .. " (" .. n .. ")"] do n = n + 1 end
  return name .. " (" .. n .. ")"
end

-- Keep an import in the list; nothing changes until it is copied. sender
-- names a profile received in chat.
function CS.Import(text, sender)
  local parsed, err = CS.Parse(text)
  if not parsed then return false, err end
  local name = Unique(P.CleanName(sender) or parsed.name or L:Get("profiles.list.imported_name"))
  local item = { name = name, received = time(), addons = parsed.addons, snap = parsed.snap }
  local imports = Imports()
  imports[#imports + 1] = item
  CS.Changed()
  return true, L:Format("profiles.list.imported", { name = name }), #imports, parsed.addon
end
