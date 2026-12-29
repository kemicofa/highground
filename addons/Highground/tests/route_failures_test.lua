-- The router is also used without the in-game error wrapper.
local t = dofile("../../tools/harness.lua")("route failures")
local ns = {}
dofile("../../tests/locale_fixture.lua")(ns)
assert(loadfile("libs/core/Router.lua"))("test", ns)
assert(loadfile("libs/core/RouterNavigation.lua"))("test", ns)

t.test("a malformed location is rejected without consulting its metatable", function()
  local r = ns.Router.New()
  local reads = 0
  local bad = setmetatable({}, { __index = function()
    reads = reads + 1
    error("unavailable")
  end })
  r:Register("base")
  r:Register("bad", { redirect = function() return bad end })
  assert(r:Navigate("base"))
  local target, failure = r:Resolve(bad)
  assert(not target and failure.code == "invalid_target")
  local ok, err = r:Navigate("bad")
  assert(not ok and err.code == "invalid_target")
  t.equal(reads, 0, "location fields are plain data")
  t.equal(r:Current().name, "base", "redirect does not replace the current page")
end)

t.test("an unreadable refusal or error cannot leave navigation busy", function()
  local r = ns.Router.New()
  local bad = {}
  setmetatable(bad, { __tostring = function() error(bad, 0) end })
  r:Register("base")
  r:Register("blocked", { beforeEnter = function() return false, bad end })
  r:Register("broken", { enter = function() error(bad, 0) end })
  local cancels = 0
  r:On("cancel", function(event)
    assert(type(event.failure.message) == "string")
    cancels = cancels + 1
  end)
  for _, name in ipairs({ "blocked", "broken" }) do
    local ok, failure = r:Navigate(name)
    assert(not ok)
    t.equal(failure.code, name == "blocked" and "blocked" or "callback_error", "original category")
    assert(r:Navigate("base"), "router recovered")
  end
  t.equal(cancels, 2, "one cancellation per attempt")
  t.equal(#r:History(), 1, "failed attempts left no entries")
end)

t.finish("Route failures: " .. t.tests .. " tests, " .. t.checks .. " checks")
