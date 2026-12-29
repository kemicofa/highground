-- Run from addons/Highground with luajit tests/teammate_names_test.lua.
local t = dofile("../../tools/harness.lua")("teammate names")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function party(client)
  local s = new(client, {}, function(_, e)
    -- The base simulator reports every Retail spec as damage.
    local spec = e.GetSpecializationInfoForClassID
    e.GetSpecializationInfoForClassID = function(id, i)
      local sid, name, desc, texture, role = spec(id, i)
      return sid, name, desc, texture, id == 5 and i < 3 and "HEALER" or role
    end
  end)
  s.members, s.regionalNames = 3, client == "forever"
  for i, realm in ipairs({ "East", "West" }) do
    local name = s.regionalNames and ("Luna " .. realm) or "Luna"
    s.units["party" .. i] = { name = name, realm = realm, classID = 5, guid = "Player-1-0" .. i }
  end
  s.env.IsInGroup = function(kind) return kind ~= s.env.LE_PARTY_CATEGORY_INSTANCE end
  s.env.UnitIsGroupLeader = function(unit) return unit == "player" end
  s:event("GROUP_ROSTER_UPDATE")
  return s, s.ns.Core
end

local function command(s, id, owner)
  local key = owner and owner .. "-commands" or "tools"
  s.ns.Hub.Open(key)
  for _, row in ipairs(s.ns.Options.byKey[key].commandRows) do
    if row.definition.id == id then
      row.button:Click()
      local form = s.ns.Options.commandForm
      assert(form and form:IsVisible() and form.row == row.definition, "opens a labeled form for " .. id)
      return form
    end
  end
  error("missing " .. id)
end

local function healerRow(s, key)
  for _, row in pairs(s.ns.TeamHealers.win.list.rows) do
    if row:IsVisible() and row.item.key == key then return row end
  end
  error("no visible row for " .. key)
end

for _, client in ipairs({ "retail", "cata", "forever" }) do
  t.test(client .. " a shared first name cannot change the first party member", function()
    local s, C = party(client)
    s.units.target = s.units.party1
    s:command("healer Luna")
    s:command("icon Luna tank")
    local hint = s.ns.Locale:Get("team.name.ambiguous")
    assert(s.messages[#s.messages]:find(hint, 1, true), "icon warns about the shared name")
    assert(s.messages[#s.messages - 1]:find(hint, 1, true), "healer warns about the shared name")
    assert(not C.HealerTag(C.CanonUnit("party1")), "first teammate was marked")
    assert(not next(C.TeamIconMarks()), "first teammate got the icon")
    assert(not C.HealerTag(C.CanonUnit("party2")), "second teammate was marked")
    local full = client == "forever" and "luna west" or "luna-west"
    s:command("healer " .. full)
    s:command("icon " .. full .. " flag")
    local selected = C.CanonUnit("party2")
    assert(C.HealerTag(selected).healer and C.TeamIconMarks()[selected].icon == "flag")
    s:command("icon Luna clear")
    assert(C.TeamIconMarks()[selected].icon == "flag", "ambiguous clear is also refused")
    s:command("icon Luna")
    assert(not s.ns.TeamIcons.PickerShown(), "no picker for the wrong person")
    s.members = 2
    s:event("GROUP_ROSTER_UPDATE")
    s:command("healer lUnA")
    assert(C.HealerTag(C.CanonUnit("party1")).healer, "a unique first name still works")
    s:assertHealthy()
  end)
  t.test(client .. " a healer row follows a slot move and cannot act after departure", function()
    local s, C = party(client)
    local first, second = C.CanonUnit("party1"), C.CanonUnit("party2")
    s:command("healers")
    local row = healerRow(s, first)
    s.units.party1, s.units.party2 = s.units.party2, s.units.party1
    row:Click() -- roster event still in flight
    assert(C.HealerTag(first).healer and not C.HealerTag(second), "follows the same person")
    assert(healerRow(s, first).selected)
    s.members = 2
    healerRow(s, first):Click()
    assert(C.HealerTag(first).healer and not C.HealerTag(second), "the departed mark is untouched")
    t.equal(#s.ns.TeamHealers.items, 1, "stale row removed")
    s:assertHealthy()
  end)

  t.test(client .. " group roles cannot be overridden through another control", function()
    local s, C = party(client)
    local first = C.CanonUnit("party1")
    s:command("healers")
    local _, units = C.TeamHealers()
    assert(not units.party1)
    s.units.party1.role = "HEALER"
    s:event("PLAYER_ROLES_ASSIGNED")
    _, units = C.TeamHealers()
    assert(units.party1, "role cache refreshes within the same frame")
    assert(not healerRow(s, first):IsEnabled())
    s.units.mouseover = s.units.party1
    s:command("healer")
    assert(s.messages[#s.messages]:find(s.ns.Locale:Get("team.healer.role"), 1, true))
    assert(not C.HealerTag(first), "no hidden unmark left for later")
    s.units.party1.role = "DAMAGER"
    s:event("PLAYER_ROLES_ASSIGNED")
    assert(healerRow(s, first):IsEnabled())
    _, units = C.TeamHealers()
    assert(not units.party1)
    s:assertHealthy()
  end)

  t.test(client .. " a delayed player name cannot leave a blank editable row", function()
    local s, C = party(client)
    s.units.party1.name = s.env.UNKNOWNOBJECT
    s:event("GROUP_ROSTER_UPDATE")
    s:command("healers")
    t.equal(#s.ns.TeamHealers.items, 1, "omit unreadable units")
    s.units.party1.name = "Nova"
    s:event("UNIT_NAME_UPDATE", "party1")
    t.equal(#s.ns.TeamHealers.items, 2, "name event fills in teammate")
    assert(healerRow(s, C.CanonUnit("party1")).item.name:find("Nova", 1, true))
    s:assertHealthy()
  end)

  t.test(client .. " both command references support name, pointer, picker, none and clear", function()
    local s, C = party(client)
    local full = client == "forever" and "Luna West" or "Luna-West"
    local key = C.CanonUnit("party2")
    local f = command(s, "healer", "battlegrounds")
    assert(f.fields[1].input:IsVisible() and f.fields[1].label:GetText() ~= "")
    f.fields[1].input:SetText(full)
    f.apply:Click()
    assert(C.HealerTag(key).healer)
    s.units.target = s.units.party2
    command(s, "healer").apply:Click()
    assert(C.HealerTag(key).healer == false, "blank uses target")
    f = command(s, "icon")
    f.fields[1].input:SetText(full)
    t.equal(f.fields[2].select:GetValue(), "", "the default opens the picker")
    f.apply:Click()
    assert(s.ns.TeamIcons.PickerShown() and not next(C.TeamIconMarks()))
    s.ns.TeamIconPicker.Hide()
    for _, code in ipairs({ "tank", "none", "clear" }) do
      f = command(s, "icon", "battlegrounds")
      f.fields[1].input:SetText(full)
      assert(f.fields[2].select:SetValue(code, true))
      f.apply:Click()
      local mark = C.TeamIconMarks()[key]
      if code == "clear" then assert(not mark) else t.equal(mark.icon, code, "form applies " .. code) end
    end
    s:assertHealthy()
  end)
end

t.test("Forever full surnames that are also icon commands open the intended picker", function()
  local s, C = party("forever")
  s.units.party1.name = "Luna Tank"
  s.units.target = s.units.party2
  s:event("GROUP_ROSTER_UPDATE")
  local f = command(s, "icon")
  f.fields[1].input:SetText("Luna Tank")
  f.apply:Click()
  assert(s.ns.TeamIcons.PickerShown() and not next(C.TeamIconMarks()), "unambiguous full name")
  s.ns.TeamIconPicker.Hide()
  s:command("icon Luna Tank flag")
  assert(C.TeamIconMarks()[C.CanonUnit("party1")].icon == "flag")
  assert(not C.TeamIconMarks()[C.CanonUnit("party2")])
  s:assertHealthy()
end)

t.test("a name entered for the picker cannot be interpreted as a mouseover action", function()
  local s, C = party("retail")
  s.units.party1.name = "Tank"
  s.units.mouseover = s.units.party2
  s:event("GROUP_ROSTER_UPDATE")
  local f = command(s, "icon")
  f.fields[1].input:SetText("Tank")
  f.apply:Click()
  assert(s.ns.TeamIcons.PickerShown() and not next(C.TeamIconMarks()), "word entered in the member field")
  s.ns.TeamIconPicker.Hide()
  f = command(s, "icon")
  f.fields[1].input:SetText('"Tank" tank')
  f.apply:Click()
  assert(not next(C.TeamIconMarks()), "a name field cannot append an icon command")
  s:command('icon "Tank" flag')
  assert(C.TeamIconMarks()[C.CanonUnit("party1")].icon == "flag")
  s:command("icon tank")
  assert(C.TeamIconMarks()[C.CanonUnit("party2")].icon == "tank", "bare icon still means mouseover")
  s:assertHealthy()
end)

t.test("target and nameplate changes do not invalidate roster names or icons", function()
  local s, C = party("forever")
  C.TeamHealers()
  local count, read = 0, C.CanonUnit
  C.CanonUnit = function(unit) count = count + 1; return read(unit) end
  for _, unit in ipairs({ "party1target", "raid10target", "nameplate2" }) do
    s:event("UNIT_NAME_UPDATE", unit)
    C.TeamHealers()
  end
  t.equal(count, 0, "derived unit tokens do not force a roster scan")
  s:assertHealthy()
end)

t.finish("Teammate names: " .. t.tests .. " tests, " .. t.failures .. " failures")
