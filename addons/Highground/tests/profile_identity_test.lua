-- Run from addons/Highground with luajit tests/profile_identity_test.lua.
local t = dofile("../../tools/harness.lua")("profile identity")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

t.test("learning the character GUID after login keeps every battleground size", function()
  local sim = new("cata", nil, function(s) s.units.player.guid = nil end)
  local CS, C = sim.ns.CharacterSettings, sim.ns.Core
  assert(CS.Select("bg40"))
  C.SetFeature("sniper", false)
  assert(CS.Select("bg10"))
  C.SetFeature("sniper", true)
  local previous = CS.Key()
  sim.units.player.guid = "Player-1-A"
  sim:event("PLAYER_ENTERING_WORLD")
  assert(CS.Select("bg40"))
  t.equal(C.On("sniper"), false, "epic settings survive")
  t.equal(CS.Key(), "Player-1-A", "the GUID is authoritative")
  t.equal(C.db.characters[previous], nil, "no duplicate fallback profile")
  t.equal(C.db.liveCharacter, CS.Key(), "live settings belong to the same character")
  sim:assertHealthy()
end)

local function player(client, db, char, name, realm, guid)
  return new(client, db, function(s, env)
    env.HighgroundCharDB = char or {}
    s.units.player.name, s.units.player.realm, s.units.player.guid = name, realm, guid
    s.regionalNames = client == "forever"
    env.GetNormalizedRealmName = function() return realm or "" end
  end)
end

t.test("missing and secret character IDs cannot move saved settings away from an established GUID", function()
  local sim = player("retail", nil, nil, "Hero", "Realm", "A")
  local CS = sim.ns.CharacterSettings
  assert(CS.Select("bg15"))
  sim.ns.Core.SetFeature("sniper", false)
  local original = CS.Entry()
  for _, guid in ipairs({ "", { secret = true } }) do
    sim.units.player.guid = guid
    sim:event("PLAYER_ENTERING_WORLD")
    CS.Save()
    t.equal(CS.Key(), "A", "keep the session GUID")
    t.equal(CS.Entry(), original, "the current entry is unchanged")
  end
  sim.units.player.guid = nil
  sim:event("PLAYER_LOGOUT")
  local again = player("retail", sim.env.HighgroundDB, sim.env.HighgroundCharDB, "Hero", "Realm", nil)
  local later = again.ns.CharacterSettings
  t.equal(later.Key(), "A", "this character remembers its last resolved profile")
  t.equal(later.Entry(), original, "no replacement during loading")
  t.equal(again.ns.Core.On("sniper"), false, "the saved settings load")
  sim:assertHealthy()
  again:assertHealthy()
end)

t.test("two same-name characters without GUIDs have separate setups and cannot be deleted by accident", function()
  local east = player("cata", nil, nil, "Vale", "East", nil)
  east.ns.Core.SetFeature("sniper", false)
  east:event("PLAYER_LOGOUT")
  local west = player("cata", east.env.HighgroundDB, nil, "Vale", "West", nil)
  west.ns.Core.SetFeature("sniper", true)
  west:event("PLAYER_LOGOUT")
  local a, b = east.ns.CharacterSettings.Key(), west.ns.CharacterSettings.Key()
  assert(a ~= b, "realm is part of the fallback")
  local sim = player("cata", west.env.HighgroundDB, nil, "Other", "North", "C")
  local C, CS = sim.ns.Core, sim.ns.CharacterSettings
  sim:command("profile copy battlegrounds Vale")
  t.equal(C.On("sniper"), true, "no arbitrary copy")
  sim:command("profile delete vAle")
  assert(CS.Entry(a) and CS.Entry(b), "ambiguous delete changes nothing")
  t.equal(sim.ns.Hub.current, "profiles", "choose the intended record on the page")
  local shown = {}
  for _, row in ipairs(sim.ns.Options.panel.rows) do shown[row.name:GetText()] = true end
  assert(shown["Vale-East"] and shown["Vale-West"], "the page shows the two realms")
  sim:command("profile copy battlegrounds vale-East")
  t.equal(C.On("sniper"), false, "the qualified copy finds its character")
  sim:command("profile delete Vale-West")
  assert(CS.Entry(a) and not CS.Entry(b), "only West is deleted")
  sim:assertHealthy()
end)

t.test("Forever fallback keys and exports retain both parts of the character name", function()
  local first = player("forever", nil, nil, "Aria Moon", "Realm")
  local CS = first.ns.CharacterSettings
  t.equal(CS.Name(), "Aria Moon", "display surname")
  t.equal(CS.Parse(CS.Export("nearby")).name, "Aria Moon", "export surname")
  first:event("PLAYER_LOGOUT")
  local second = player("forever", first.env.HighgroundDB, nil, "Aria Dawn", "Realm")
  assert(CS.Key() ~= second.ns.CharacterSettings.Key(), "independent characters")
  second:command("profile nearby")
  local row = second.ns.Options.panel.rows[2]
  t.equal(row.name:GetText(), "Aria Moon", "do not show the internal realm")
  first:assertHealthy()
  second:assertHealthy()
end)

t.test("the legacy short-name setup and layouts move only when the matching character loads", function()
  local initial = player("retail", nil, nil, "Pine", "East", "Old")
  local db = initial.env.HighgroundDB
  initial.ns.CharacterSettings.Select("bg40")
  initial.ns.Core.SetFeature("sniper", false)
  initial.ns.CharacterSettings.Select("bg10")
  initial:event("PLAYER_LOGOUT")
  local entry = db.characters.Old
  entry.identity = nil
  db.characters["name:Pine"], db.characters.Old, db.liveCharacter = entry, nil, "name:Pine"
  local renamed = player("retail", db, nil, "Pine", "East", "New")
  t.equal(db.characters.New, entry, "adopt the old setup")
  t.equal(db.characters["name:Pine"], nil, "remove the superseded fallback")
  renamed.ns.CharacterSettings.Select("bg40")
  t.equal(renamed.ns.Core.On("sniper"), false, "the old epic choice is still there")
  renamed:assertHealthy()
end)

t.test("unavailable names wait for the next player event without fabricating a profile", function()
  local sim = player("retail", nil, nil, "Unknown", "Realm")
  local CS = sim.ns.CharacterSettings
  assert(not CS.loaded and not CS.Key(), "no profile named after a loading placeholder")
  t.equal(CS.Export("shared"), nil, "no export before the character is known")
  t.equal(CS.CopyScope({ bg15 = true }), 0, "cannot overwrite another size")
  sim.units.player.name, sim.units.player.guid = "Real", "RealID"
  sim:event("UNIT_NAME_UPDATE", "player")
  assert(CS.loaded and CS.Export("shared"), "login resumes with a known character")
  t.equal(CS.Key(), "RealID", "identifier")
  sim:assertHealthy()
end)

t.test("a GUID already holding settings wins over a temporary fallback", function()
  local sim = player("retail", nil, nil, "Hero", "Realm", "A")
  local CS = sim.ns.CharacterSettings
  assert(CS.Select("bg15"))
  sim.ns.Core.SetFeature("sniper", false)
  sim:event("PLAYER_LOGOUT")
  local db = sim.env.HighgroundDB
  local original = CS.Entry()
  local again = player("retail", db, nil, "Hero", "Realm")
  local cs = again.ns.CharacterSettings
  local fallback = cs.Key()
  again.ns.Core.SetFeature("sniper", true)
  again.units.player.guid = "A"
  again:event("UNIT_NAME_UPDATE", "player")
  t.equal(cs.Entry(), original, "the current GUID keeps its setup")
  t.equal(db.characters[fallback], nil, "no extra profile left from loading")
  cs.Select("bg15")
  t.equal(again.ns.Core.On("sniper"), false, "existing size remains")
  local char = again.env.HighgroundCharDB
  local third = player("retail", db, char, "Other", "New")
  assert(third.ns.CharacterSettings.Key() ~= "A", "stale key for a different name has no effect")
  again:assertHealthy()
  third:assertHealthy()
end)

t.test("saved size layouts migrate from a short name and unrelated layouts stay put", function()
  local function sizes(n) return { bg40 = { snap = { points = { killPer = n } } } } end
  local db = { sizeLayouts = { ["name:Fir"] = sizes(8), ["name:Oak"] = sizes(2) } }
  local s = player("cata", db, nil, "Fir", "East", "FirID")
  local CS = s.ns.CharacterSettings
  assert(CS.Select("bg40"))
  t.equal(db.points.killPer, 8, "adopt this character's saved size")
  assert(db.sizeLayouts["name:Oak"] and not db.sizeLayouts["name:Fir"], "only Fir's layout was consumed")
  s:assertHealthy()
end)

t.test("no confirmation can use a row after the list shifts or replaces the entry", function()
  local s = new("retail")
  local CS, C = s.ns.CharacterSettings, s.ns.Core
  local code = CS.Export("battlegrounds")
  for _, name in ipairs({ "A", "B", "C" }) do assert(CS.Import(code, name)) end
  local rows = CS.Profiles("battlegrounds")
  local target = rows[3].source
  assert(CS.Delete(rows[2].source))
  C.SetFeature("sniper", false)
  assert(not CS.Copy(target, "battlegrounds") and not CS.Delete(target), "C replaced B in this slot")
  assert(not C.On("sniper") and #C.db.profileImports == 2, "neither copy nor deletion happened")
  assert(not CS.Delete(rows[1].source) and not CS.Delete(nil), "the local player is protected")
  assert(not CS.Copy(nil, "battlegrounds"), "a missing source is harmless")
  local backup = s.ns.Saved.Copy(CS.Entry())
  backup.name, backup.identity = "Clone", "Clone-East"
  C.db.characters.CloneID = backup
  local source = CS.Profiles("nearby")[2].source
  C.db.characters.CloneID = s.ns.Saved.Copy(backup)
  assert(not CS.Copy(source, "nearby") and not CS.Delete(source), "replaced characters also require reselection")
  s:assertHealthy()
end)

t.test("sparse imports survive reload and ambiguous deletion checks all addons", function()
  local s = player("cata", nil, nil, "Fenn", "East", "F")
  local CS, db = s.ns.CharacterSettings, s.ns.Core.db
  assert(CS.Import(CS.Export("arena"), "Vale"))
  assert(CS.Import(CS.Export("nearby"), "Zed"))
  local imports = db.profileImports
  imports[2].name = "vaLe"
  imports[99], imports[2] = imports[2], nil
  imports.metadata = "preserved"
  s:event("PLAYER_LOGOUT")
  local other = player("cata", db, nil, "Lark", "East", "L")
  local cs = other.ns.CharacterSettings
  t.equal(#cs.Profiles("nearby"), 3, "the import beyond the hole is available")
  t.equal(imports.metadata, "preserved", "unrelated keys survive")
  other:command("profile delete vale")
  assert(imports[1] and imports[2], "different addons may have the same legacy name")
  for _, name in ipairs({ "VALE", "fenn", "Fenn-East", "Fenn\nEast" }) do
    assert(cs.Import(cs.Export("arena"), name))
  end
  t.equal(imports[3].name, "VALE (2)", "case-insensitive suffixes")
  t.equal(imports[4].name, "fenn (2)", "do not shadow another character")
  t.equal(imports[5].name, "Fenn-East (2)", "do not shadow a qualified name")
  t.equal(imports[6].name, "Fenn East", "names fit one line")
  other:assertHealthy()
end)

t.test("listing never materializes the four legacy sizes and hidden pages stay idle", function()
  local s = new("forever", { profiles = { Good = { points = { killPer = 9 } } } })
  local parts, cs, calls = s.ns.SettingsParts, s.ns.CharacterSettings, 0
  local filter = parts.Filter
  parts.Filter = function(...) calls = calls + 1; return filter(...) end
  local profiles = cs.Profiles("battlegrounds")
  t.equal(calls, 0, "no copies to list one legacy profile")
  assert(cs.Copy(profiles[2].source, "battlegrounds"))
  t.equal(s.ns.Core.db.points.killPer, 9, "copy still materializes all sizes")
  s:command("profile")
  local p = s.ns.Options.panel
  local row = p.rows[2]
  row.delete:Click()
  s.ns.Hub.win:Hide()
  local refreshes, refresh = 0, p.RefreshProfiles
  p.RefreshProfiles = function(...) refreshes = refreshes + 1; return refresh(...) end
  for _ = 1, 10 do cs.Changed() end
  t.equal(refreshes, 0, "no hidden rebuilds")
  s:command("profile")
  row.delete:Click()
  assert(row.delete.armed and row.item, "the hidden confirmation did not survive")
  s:assertHealthy()
end)

t.test("a stale size dialog cannot overwrite an unrelated size", function()
  local s = new("retail")
  local CS, C = s.ns.CharacterSettings, s.ns.Core
  local w = s.ns.Options.OpenScopeCopy()
  w.boxes[3]:Click()
  assert(w.apply:IsEnabled(), "one destination chosen")
  assert(CS.Select("bg15"))
  C.SetFeature("sniper", false)
  assert(not w:IsShown() or not w.apply:IsEnabled(), "the displayed source is no longer live")
  w.apply:Click()
  t.equal(CS.CopyScope({ bg40 = false }), 0, "unchecked sizes stay unchanged")
  assert(CS.Select("bg40") and C.On("sniper"), "no accidental change")
  w = s.ns.Options.OpenScopeCopy()
  w.boxes[1]:Click()
  s:setCombat(true)
  assert(not w.apply:IsEnabled(), "cannot apply during combat")
  s:setCombat(false)
  assert(w.apply:IsEnabled(), "can apply again with the same source")
  s:assertHealthy()
end)

t.test("a new confirmation disarms the previous row and the other button", function()
  local s = new("forever")
  local cs = s.ns.CharacterSettings
  local code = cs.Export("shared")
  for _, name in ipairs({ "A", "B" }) do assert(cs.Import(code, name)) end
  s:command("profile general")
  local rows = s.ns.Options.panel.rows
  rows[2].delete:Click()
  rows[3].copy:Click()
  assert(rows[3].copy.armed and not rows[2].delete.armed, "only the most recent action is armed")
  rows[3].delete:Click()
  assert(not rows[3].copy.armed and rows[3].delete.armed, "one confirmation per row")
  s:assertHealthy()
end)

t.test("conflicting fields or unreadable codes cannot change the import list", function()
  local s = new("cata")
  local CS, Codec = s.ns.CharacterSettings, s.ns.Codec
  local valid = CS.Export("nearby")
  local plain = Codec.Decode64(valid)
  for _, bad in ipairs({ false, true, 1, {}, { secret = true }, Codec.Encode64(plain .. ";n=Other"),
    Codec.Encode64(plain .. ";a=shared"), Codec.Encode64(plain .. ";!"), Codec.Encode64(plain:gsub(";a=", ";extra=")) }) do
    assert(not CS.Import(bad), "bad record is rejected")
  end
  t.equal(#s.ns.Core.db.profileImports, 0, "no partial imports")
  assert(CS.Import(valid), "valid code still works")
  s:assertHealthy()
end)

t.test("commands cannot open, copy or send settings for unavailable addons", function()
  local F = dofile("tests/modules/fixture.lua")
  local s = new("forever", nil, F.configure({ nearby = true }))
  local CS, C = s.ns.CharacterSettings, s.ns.Core
  assert(CS.Import(CS.Export("nearby"), "Moon"))
  C.SetTuning("option", "nearbyRows", 7)
  for _, command in ipairs({ "profile nearby", "profile copy nearby Moon", "profile share nearby", "export nearby" }) do
    s:command(command)
    t.equal(s.ns.Hub.current, "module-nearby", "disabled settings have an explicit route")
    assert(not s.chatDraft and not s.env.HighgroundProfileExport, "no disabled sharing")
  end
  t.equal(C.O("nearbyRows"), 7, "the other settings stay put")
  s:command("export arena")
  assert(not s.env.HighgroundProfileExport, "Forever has no Arena")
  s:command("profile general")
  t.equal(s.ns.Options.panel.addon, "shared", "general preferences are available")
  s:assertHealthy()
end)

t.test("general profiles still work without the Battlegrounds module", function()
  local s = new("retail", { profiles = { Old = { points = { killPer = 9 } } } },
    dofile("tests/modules/fixture.lua").configure({ battlegrounds = true }))
  s:command("profile")
  t.equal(s.ns.Options.panel.addon, "shared", "the default list is usable")
  s:command("profile delete Old")
  t.equal(#s.ns.Core.db.profileImports, 0, "another available part allows deleting a whole legacy profile")
  s:assertHealthy()
end)

t.finish("Profile identity: " .. t.tests .. " tests")
