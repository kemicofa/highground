local test, new, equal = ...

test("stop all restores the lock and frameless setting of size previews", function()
  local sim = new("retail", { locked = true, style = { frameless = true } })
  local CS, C = sim.ns.CharacterSettings, sim.ns.Core
  for _, scope in ipairs({ "bg10", "world", "bg40" }) do
    assert(CS.Select(scope) and CS.TogglePreview())
    assert(CS.Previewing() and not C.db.locked and not C.StyleDB().frameless)
    sim:command("test stop")
    assert(not CS.Previewing() and not sim.ns.PreviewTests.AnyActive())
    equal(C.db.locked, true, "saved lock restored")
    equal(C.StyleDB().frameless, true, "saved style restored")
    sim:assertHealthy()
  end
end)
