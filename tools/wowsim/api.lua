---------------------------------------------------------------------------
-- Generic game APIs: units, classes and specs, auras, spells and the
-- spellbook, macros, bags and equipment, guild, chat, addon messages and
-- sounds. Game data comes from sim fields the scenario sets; addon logic
-- is never substituted. Calls the addon makes are recorded in sim.sent,
-- sim.messages, sim.sounds, sim.chat, sim.notices and sim.chatDraft.
---------------------------------------------------------------------------
return function(sim, env)
  local noop = function() end
  -- Read-only default for absent fixture data, so simulated lookups do not
  -- allocate and allocation budgets measure the addon rather than the stub.
  local EMPTY = setmetatable({}, { __newindex = function() error("read-only simulator default", 2) end })
  local classes = {
    [1] = { "WARRIOR", 71, 72, 73 }, [2] = { "PALADIN", 65, 66, 70 },
    [3] = { "HUNTER", 253, 254, 255 }, [4] = { "ROGUE", 259, 260, 261 },
    [5] = { "PRIEST", 256, 257, 258 }, [6] = { "DEATHKNIGHT", 250, 251, 252 },
    [7] = { "SHAMAN", 262, 263, 264 }, [8] = { "MAGE", 62, 63, 64 },
    [9] = { "WARLOCK", 265, 266, 267 }, [10] = { "MONK", 268, 270, 269 },
    [11] = { "DRUID", 102, 103, 104, 105 }, [12] = { "DEMONHUNTER", 577, 581, 1480 },
    [13] = { "EVOKER", 1467, 1468, 1473 },
  }
  local function read(token, field, default)
    local unit = sim.units[token]
    if unit and unit[field] ~= nil then return unit[field] end
    return default
  end
  env.wipe = function(t) for key in pairs(t) do t[key] = nil end end
  env.tinsert, env.time = table.insert, function() return math.floor(sim.now) end
  -- UTC, so results never depend on the machine's time zone.
  env.date = function(fmt, t)
    fmt = fmt or "%c"
    return os.date(fmt:sub(1, 1) == "!" and fmt or "!" .. fmt, t or env.time())
  end
  env.GetTime = function() return sim.now end
  env.GetNormalizedRealmName = function() return "Realm" end
  -- Addons: this one (its TOC fields in sim.metadata), sim.otherAddons
  -- ({ Highground = true } makes a standalone addon stand by) and
  -- load-on-demand folders beside it (sim:loadAddOn, runtime.lua).
  env.C_AddOns = {
    GetAddOnMetadata = function(name, field)
      if name == sim.addon then return (sim.metadata or EMPTY)[field] end
      return ((sim.addonMetadata or EMPTY)[name] or EMPTY)[field]
    end,
    IsAddOnLoaded = function(name)
      return name == sim.addon or (sim.otherAddons or EMPTY)[name] == true or sim.addons[name] ~= nil
    end,
    LoadAddOn = function(name) return sim:loadAddOn(name) end,
  }
  env.issecretvalue = function(value) return type(value) == "table" and value.secret == true end
  env.print = function(...) sim.messages[#sim.messages + 1] = table.concat({ ... }, " ") end
  env.strsplit = function(delimiter, text)
    local parts = {}; for part in (text .. delimiter):gmatch("(.-)" .. delimiter) do parts[#parts + 1] = part end
    return unpack(parts)
  end
  env.UNKNOWNOBJECT = "Unknown"
  env.LE_PARTY_CATEGORY_HOME, env.LE_PARTY_CATEGORY_INSTANCE = 1, 2
  env.UnitName = function(token)
    local name = read(token, "name")
    if sim.regionalNames and type(name) == "string" then
      local first, surname = name:match("^(%S+)%s+(.+)$")
      return first or name, surname
    end
    return name, read(token, "realm", "Realm")
  end
  -- Blizzard's helper assembles Forever's first name and surname; on
  -- other clients its second argument requests the full realm suffix.
  env.GetUnitName = function(token, showServerName)
    local name, second = env.UnitName(token)
    if env.issecretvalue(name) then return name end
    if env.issecretvalue(second) then return second end
    if not name then return nil end
    if second and second ~= "" then
      if sim.regionalNames then return name .. " " .. second end
      if showServerName then return name .. "-" .. second end
    end
    return name
  end
  env.UnitExists = function(token) return sim.units[token] ~= nil end
  env.UnitIsVisible = function(token) return env.UnitExists(token) and read(token, "visible", true) end
  env.IsUnitModelReadyForUI = function(token) return env.UnitIsVisible(token) and read(token, "modelReady", true) end
  env.SetPortraitTexture = function(texture, token)
    assert(env.UnitIsVisible(token), "Portrait requires a visible unit")
    texture:SetTexture("portrait:" .. env.GetUnitName(token, true))
  end
  env.UnitClass = function(token)
    local id = read(token, "classID", 8); return classes[id][1], classes[id][1], id
  end
  env.UnitFactionGroup = function(token)
    local faction = sim.faction or 1
    if read(token, "enemy", false) then faction = 1 - faction end
    return faction == 1 and "Alliance" or "Horde"
  end
  env.UnitIsDeadOrGhost = function(token) return read(token, "dead", false) or read(token, "ghost", false) end
  env.UnitIsGhost = function(token) return read(token, "ghost", false) end
  env.UnitIsPlayer = env.UnitExists
  env.UnitIsConnected = function(token) return read(token, "connected", true) end
  env.UnitIsUnit = function(a, b) return sim.units[a] ~= nil and sim.units[a] == sim.units[b] end
  env.UnitCanAttack = function(_, token) return read(token, "enemy", false) end
  env.UnitIsFriend = function(_, token) return env.UnitExists(token) and not read(token, "enemy", false) end
  env.UnitGroupRolesAssigned = function(token) return read(token, "role", "NONE") end
  env.UnitHealth = function(token) return read(token, "health", 100) end
  env.UnitHealthMax = function(token) return read(token, "maxHealth", 100) end
  env.UnitPowerMax = function(token) return read(token, "maxMana", 100000) end
  env.UnitPower = function(token) return read(token, "mana", 100000) end
  env.UnitPowerType = function(token) return read(token, "powerType", 0) end
  env.UnitLevel = function(token) return read(token, "level", sim.client == "cata" and 85 or 90) end
  env.UnitGUID = function(token) return read(token, "guid") end
  env.UnitPosition = noop
  env.UnitCastingInfo, env.UnitChannelInfo = noop, noop
  env.GetRaidTargetIndex = function(token) return read(token, "marker") end
  env.GetNumGroupMembers = function() return sim.members or 1 end
  env.GetRaidRosterInfo = function(i) return env.UnitName("raid" .. i) end
  env.IsInRaid = function() return sim.raid or false end
  -- sim.instanceType: "pvp", "arena", "party", ... (nil: the open world).
  env.IsInGroup = function() return sim.grouped or false end
  env.IsInInstance = function() return sim.instanceType ~= nil, sim.instanceType or "none" end
  env.InCombatLockdown = function() return sim.combat end
  env.IsMouseButtonDown = function(button) return sim.mouseDown == button end
  env.IsShiftKeyDown = function() return sim.shift or false end
  env.IsControlKeyDown = function() return sim.control or false end
  env.GetInstanceInfo = function()
    return sim.mapName, sim.instanceType or "none", 0, "", 10, 0, false, sim.instanceID
  end
  env.GetSubZoneText = function() return sim.area end
  env.GetZoneText = function() return sim.mapName end
  -- With an instance ID, only the current instance has a known name.
  env.GetRealZoneText = function(id) if id == nil or id == sim.instanceID then return sim.mapName end end
  env.GetMinimapZoneText = env.GetSubZoneText
  env.GetNumClasses = function() return sim.client == "cata" and 10 or 13 end
  env.GetClassInfo = function(id)
    if classes[id] and (sim.client == "retail" or id < 10 or id == 11) then return classes[id][1], classes[id][1], id end
  end
  local function spec(id, index)
    local class = classes[id]; if not class or not class[index + 1] then return end
    -- sim.specName(classToken, index) may name the spec (default "MAGE1").
    return sim.client == "cata" and id * 1000 + index or class[index + 1],
      sim.specName and sim.specName(class[1], index) or class[1] .. index, "", 1, "DAMAGER"
  end
  env.GetSpecializationInfoForClassID = spec
  env.C_SpecializationInfo = {
    GetNumSpecializationsForClassID = function(id) return #classes[id] - 1 end,
    GetSpecialization = function() return sim.specIndex end,
    GetSpecializationInfo = function(index) return spec(sim.units.player.classID, index) end,
  }
  env.C_Spell = {
    -- By ID always; by name only for spells you know, like the game.
    GetSpellTexture = function(id)
      if type(id) == "number" or sim.known[id] then return "Interface\\Icons\\Spell" .. id end
    end,
    -- A unit's rangeAnswers[spellID], else sim.inRange(spellID, unit).
    IsSpellInRange = function(id, token)
      local answers = read(token, "rangeAnswers", EMPTY)
      if answers[id] ~= nil then return answers[id] end
      if sim.inRange then return sim.inRange(id, sim.units[token]) end
    end,
    GetSpellName = function(id) return "Spell " .. id end,
    GetSpellInfo = function(name) if sim.known[name] then return { name = name } end end,
  }
  -- Like the game, every read builds a new AuraData table with its own
  -- points list, so profilers and budgets see what the client allocates.
  local function Aura(a)
    if type(a) ~= "table" or env.issecretvalue(a) then return a end
    local copy, points = {}, {}
    for key, value in pairs(a) do copy[key] = value end
    for i, value in ipairs(type(a.points) == "table" and a.points or EMPTY) do points[i] = value end
    copy.points = points
    return copy
  end
  env.C_UnitAuras = {
    -- Category filters ("HELPFUL|BIG_DEFENSIVE") read the unit's categories.
    GetAuraDataByIndex = function(token, i, filter)
      local list = (filter == nil or filter == "HELPFUL") and read(token, "buffs", EMPTY)
        or filter == "HARMFUL" and read(token, "debuffs", EMPTY) or read(token, "categories", EMPTY)[filter] or EMPTY
      return Aura(list[i])
    end,
    -- A new list of new auras the caller may keep or change.
    GetUnitAuras = function(token, filter)
      local list = {}
      for i, a in ipairs(read(token, "categories", EMPTY)[filter] or EMPTY) do list[i] = Aura(a) end
      return list
    end,
  }
  -- As in the game, any token of a unit (target, party1) finds its nameplate.
  env.C_NamePlate = { GetNamePlateForUnit = function(token)
    local plate, unit = sim.plates[token], sim.units[token]
    if plate or unit == nil then return plate end
    for i = 1, 40 do
      local other = "nameplate" .. i
      if sim.plates[other] and sim.units[other] == unit then return sim.plates[other] end
    end
  end }
  -- Game settings as strings; nil for a name this client lacks. Friendly
  -- nameplates use each client's name. sim.cvarMax[name] caps a number as a
  -- client limit would; nameplate settings are refused in combat.
  sim.cvars = { nameplateMaxDistance = "45", nameplateShowAll = "0",
    [sim.client == "cata" and "nameplateShowFriends" or "nameplateShowFriendlyPlayers"] = "0" }
  sim.cvarMax = {}
  env.C_CVar = {
    GetCVar = function(name) return sim.cvars[name] end,
    SetCVar = function(name, value)
      if sim.cvars[name] == nil or sim.combat and name:find("^nameplate") then return false end
      local n, max = tonumber(value), sim.cvarMax[name]
      sim.cvars[name] = tostring(n and max and math.min(n, max) or value)
      return true
    end,
  }
  -- Addon messages. sim.sent records accepted messages. sim.sendResult
  -- replaces the client's success result (Retail Enum 0, Classic true);
  -- any other value rejects the message, as throttling does. Retail also
  -- reports chat lockdown (sim.chatLockdown) and restricted outgoing addon
  -- messages (sim.addonMessagesRestricted). Over-long text fails as in game.
  local prefixes = {}
  env.C_ChatInfo = {
    RegisterAddonMessagePrefix = function(prefix)
      assert(type(prefix) == "string" and #prefix >= 1 and #prefix <= 16, "RegisterAddonMessagePrefix: invalid prefix")
      prefixes[prefix] = true
      return sim.client == "cata" or 0
    end,
    IsAddonMessagePrefixRegistered = function(prefix) return prefixes[prefix] == true end,
    SendAddonMessage = function(prefix, message, channel, target)
      assert(type(message) == "string" and #message <= 255, "SendAddonMessage: message longer than 255 bytes")
      local result = sim.sendResult
      if result == nil then result = sim.client == "cata" or 0 end
      if result == true or result == 0 then
        sim.sent[#sim.sent + 1] = { prefix = prefix, message = message, channel = channel, target = target, at = sim.now }
      end
      return result
    end,
  }
  if sim.client ~= "cata" then
    -- Templates the client ships, for C_XMLUtil.GetTemplateInfo checks.
    local templates = { InsecureActionButtonTemplate = true, SecureActionButtonTemplate = true }
    env.C_XMLUtil = { GetTemplateInfo = function(name) return templates[name] and { type = "Button" } or nil end }
    env.C_ChatInfo.InChatMessagingLockdown = function() return sim.chatLockdown == true end
    env.C_ChatInfo.AreOutgoingAddonChatMessagesRestricted = function() return sim.addonMessagesRestricted == true end
  end
  -- sim:combatLog sets n so nil parameters keep their positions.
  env.CombatLogGetCurrentEventInfo = function()
    local event = sim.combatEvent or EMPTY
    return unpack(event, 1, event.n or #event)
  end
  env.PlaySound = function(id) sim.sounds[#sim.sounds + 1] = id; return true end
  env.PlaySoundFile = env.PlaySound
  -- Chat drafts and filters: run the addon's real receive filter and its
  -- SetItemRef hook in sharing scenarios, without sending any messages.
  sim.chatFilters, sim.itemRefs = {}, {}
  local chatEdit = env.CreateFrame("EditBox", nil, env.UIParent)
  chatEdit:SetScript("OnTextChanged", function(self) sim.chatDraft = self:GetText() end)
  function chatEdit:Insert(text) self:SetText(self:GetText() .. text) end
  env.ChatEdit_GetActiveWindow = function() return sim.chatEditing and chatEdit or nil end
  env.ChatFrame_OpenChat = function(text)
    sim.chatEditing = true
    chatEdit:SetText(text)
  end
  env.ChatFrame_AddMessageEventFilter = function(event, callback)
    sim.chatFilters[event] = sim.chatFilters[event] or {}
    table.insert(sim.chatFilters[event], callback)
  end
  env.SetItemRef = function(link)
    -- Blizzard handles addon links without trying to open an item tooltip.
    if link:match("^addon:") then return end
    sim.itemRefs[#sim.itemRefs + 1] = link
  end
  -- Macros: sim.macros = { { name, body, perCharacter } }, general first.
  sim.macros, sim.known = {}, {}
  local function MacroIndex()
    local general, character = {}, {}
    for _, m in ipairs(sim.macros) do table.insert(m.perCharacter and character or general, m) end
    return general, character
  end
  env.GetNumMacros = function() local g, c = MacroIndex(); return #g, #c end
  env.GetMacroIndexByName = function(name)
    local g, c = MacroIndex()
    for i, m in ipairs(g) do if m.name == name then return i end end
    for i, m in ipairs(c) do if m.name == name then return 120 + i end end
    return 0
  end
  env.CreateMacro = function(name, icon, body, perCharacter)
    assert(not sim.combat, "CreateMacro in combat")
    sim.macros[#sim.macros + 1] = { name = name, icon = icon, body = body, perCharacter = perCharacter }
    return #sim.macros
  end
  env.GetMacroInfo = function(index)
    local g, c = MacroIndex()
    local m = index > 120 and c[index - 120] or g[index]
    if m then return m.name, m.icon, m.body end
  end
  env.EditMacro = function(index, name, icon, body)
    assert(not sim.combat, "EditMacro in combat")
    local g, c = MacroIndex()
    local m = index > 120 and c[index - 120] or g[index]
    m.name, m.icon, m.body = name, icon, body
    return index
  end
  env.DeleteMacro = function(index)
    assert(not sim.combat, "DeleteMacro in combat")
    local g, c = MacroIndex()
    local macro = index > 120 and c[index - 120] or g[index]
    for i, m in ipairs(sim.macros) do if m == macro then table.remove(sim.macros, i); return end end
  end
  env.GetSpellInfo = function(name) if sim.known[name] then return name end end
  -- Items: sim.bags = { "Name", ... } (owned), sim.equipped = { [slot] = "Name" }.
  sim.bags, sim.equipped = {}, {}
  local itemIDs, itemNames = {}, {}
  local function ID(name)
    if not itemIDs[name] then itemNames[#itemNames + 1] = name; itemIDs[name] = #itemNames end
    return itemIDs[name]
  end
  env.GetItemCount = function(name)
    local n = 0
    for _, b in ipairs(sim.bags) do if b == name then n = n + 1 end end
    return n
  end
  env.IsEquippedItem = function(name) for _, e in pairs(sim.equipped) do if e == name then return true end end return false end
  env.GetInventoryItemID = function(_, slot) local n = sim.equipped[slot]; return n and ID(n) end
  env.C_Item = { GetItemNameByID = function(id) return itemNames[id] end }
  env.C_Container = {
    GetContainerNumSlots = function(bag) return bag == 0 and #sim.bags or 0 end,
    GetContainerItemID = function(bag, i) local n = bag == 0 and sim.bags[i]; return n and ID(n) end,
  }
  -- Spellbook: sim.spellbook = { "Name", ... } (Cata tab API and Retail C_SpellBook).
  sim.spellbook = {}
  if sim.client == "cata" then
    env.GetNumSpellTabs = function() return 1 end
    env.GetSpellTabInfo = function() return "General", nil, 0, #sim.spellbook end
    env.GetSpellBookItemName = function(i, book) if book == "spell" then return sim.spellbook[i] end end
    env.IsPassiveSpell = function() return false end
    env.HasPetSpells = function() return 0 end
  else
    env.Enum = env.Enum or {}
    env.Enum.SpellBookSpellBank = { Player = 0, Pet = 1 }
    env.C_SpellBook = {
      GetNumSpellBookSkillLines = function() return 1 end,
      GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #sim.spellbook } end,
      GetSpellBookItemInfo = function() return { isPassive = false } end,
      GetSpellBookItemName = function(i) return sim.spellbook[i] end,
    }
  end
  env.GetGuildInfo = function(token) if token == "player" and sim.guild then return sim.guild, "Rank", sim.rank or 5 end end
  env.GetNumGuildMembers = function() return sim.guild and #(sim.roster or EMPTY) or 0 end
  env.GetGuildRosterInfo = function(i) local m = (sim.roster or EMPTY)[i]; if m then return m[1], "Rank", m[2] end end
  -- Addon code's chat is dropped silently during chat lockdown (a match).
  env.SendChatMessage = function(text, channel)
    assert(type(text) == "string" and #text <= 255, "SendChatMessage: message longer than 255 bytes")
    if sim.chatLockdown then sim.droppedChat = (sim.droppedChat or 0) + 1; return end
    sim.chat[#sim.chat + 1] = { text = text, channel = channel }
  end
  env.RaidWarningFrame = {}
  env.RaidNotice_AddMessage = function(_, text) sim.notices[#sim.notices + 1] = text end
  env.RAID_CLASS_COLORS, env.CLASS_ICON_TCOORDS, env.LOCALIZED_CLASS_NAMES_MALE = {}, {}, {}
  for _, class in pairs(classes) do
    env.RAID_CLASS_COLORS[class[1]] = { r = 0.5, g = 0.6, b = 1 }
    env.CLASS_ICON_TCOORDS[class[1]] = { 0, 1, 0, 1 }
    env.LOCALIZED_CLASS_NAMES_MALE[class[1]] = class[1]
  end
end
