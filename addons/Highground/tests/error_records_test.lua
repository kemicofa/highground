-- Run from addons/Highground with luajit tests/error_records_test.lua.
local t = dofile("../../tools/harness.lua")("diagnostic recovery")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")
local C = dofile("tests/support/commands.lua")

local function unhealthy()
  local data = { errors = { [2] = { count = 3 }, wrong = "bad",
    huge = { count = math.huge }, negative = { count = -5 }, zero = { count = 0 },
    partial = { count = 2.5 }, empty = { count = {} }, [""] = { count = 2 } }, errorsDropped = 0 / 0 }
  return data
end

for _, client in ipairs({ "cata", "retail", "forever" }) do
  t.test(client .. " discards unusable records on login and can report new failures", function()
    local s = new(client, unhealthy())
    local ns, db = s.ns, s.ns.Core.db
    assert(not db.errors and not db.errorsDropped)
    local bad = setmetatable({}, { __tostring = function() error("unknown object") end })
    ns.Util.RecordError("bad", bad)
    ns.Util.RecordError("bad", { secret = true })
    t.equal(db.errors["bad: ?"].count, 2, "withheld and unprintable errors use a safe label")
    ns.Util.RecordError("first", "one\r\ntwo")
    ns.Util.RecordError("first", "one\nother trace")
    t.equal(db.errors["first: one"].count, 2, "same first line")
    t.equal(db.errors["first: one"].trace, "one\r\ntwo", "first trace intact")
    ns.Util.ClearErrors()
    s:assertHealthy()
  end)
end

t.test("a malformed oversized log keeps the oldest valid entries and adds overflow once", function()
  local s = new("retail")
  local ns, db = s.ns, s.ns.Core.db
  local U = ns.Util
  db.errors = unhealthy().errors
  db.errorsDropped = "2"
  for i = 1, 68 do
    db.errors["entry " .. i] = { count = 3, first = string.format("2026-12-29 12:%02d:%02d", math.floor(i / 60), i % 60) }
  end
  db.errors["entry 1"].version = db
  db.errors["entry 2"].trace = db.errors
  for _ = 1, 2 do
    U.RepairErrors(db)
    t.equal(ns.Saved.Count(db.errors), U.ERROR_LIMIT, "64 usable rows")
    t.equal(db.errorsDropped, 14, "counts all later occurrences")
    assert(db.errors["entry 64"] and not db.errors["entry 65"])
    assert(not db.errors["entry 1"].version and not db.errors["entry 2"].trace)
  end
  U.RecordError("later", "unsaved")
  t.equal(db.errorsDropped, 15, "new distinct messages still counted")
  U.ClearErrors()
  s:assertHealthy()
end)

t.test("repair isolates aliases and aggregates valid values for a performance report", function()
  local s = new("forever", {}, function(_, env)
    env.collectgarbage = function() return 5000 end
  end)
  local ns, db = s.ns, s.ns.Core.db
  local U = ns.Util
  db.errors, db.keep = db, true
  U.RecordError("early", "failure")
  assert(db.keep and not db["early: failure"] and db.errors["early: failure"].count == 1)
  local valid = { count = "4", trace = "kept" }
  db.errors = { old = valid, ["new: failure"] = valid, invalid = { count = math.huge } }
  U.RecordError("new", "failure")
  t.equal(valid.count, "4", "original not mutated")
  t.equal(db.errors.old.count, 4, "legacy counter")
  t.equal(db.errors["new: failure"].count, 5, "independent repeated counter")
  ns.Core.StartPerformance(function() end)
  ns.Core.StopPerformance()
  local summary = db.lastPerformance.buffersEnd
  t.equal(summary.errorKeys, 2, "valid keys only")
  t.equal(summary.errors, 9, "no nonfinite totals")
  U.ClearErrors()
  s:assertHealthy()
end)

t.test("chat uses literal report values and does not split UTF-8 or lose a trace", function()
  local s = new("cata")
  local ns, db = s.ns, s.ns.Core.db
  local errorText = string.rep("a", 316) .. "界界"
  db.errors = {
    [errorText] = { count = 2, first = 12, trace = errorText },
    ["alpha: |Hspell:1|hvalue|h\nnext"] = { count = 1, first = "12|r", version = "|n" },
    zed = { count = 2, first = "today" },
  }
  db.healthErr = "bar |Tpath|t\rboom"
  db.apiMissing = { "C_Test", {}, 5 }
  db.liveStats = { ["group|n"] = { ["z|r"] = 2, a = 1, b = {}, c = 0 / 0 }, maxVisible = 5 }
  local function read()
    local lines = {}
    ns.Commands.err("", "err", function(line)
      assert(not C.Escapes(line), "escape in " .. line)
      assert(not line:find("[\r\n]"), "one line")
      lines[#lines + 1] = C.Plain(line)
    end)
    return table.concat(lines, "\n")
  end
  local out = read()
  t.equal(read(), out, "stable report order")
  assert(C.has(out, string.rep("a", 316) .. "... x2 (since ?)"))
  assert(C.has(out, "alpha: |Hspell:1|hvalue|h next x1 (since 12|r · v|n)"))
  assert(C.has(out, "bar |Tpath|t boom") and C.has(out, "group|n: a=1 z|r=2"))
  t.equal(db.errors[errorText].trace, errorText, "stored trace intact")
  ns.Commands.clearerr("", "clearerr", function() end)
  s:assertHealthy()
end)

t.test("both commands cover current messages without erasing measurements or recordings", function()
  local s = new("forever")
  local ns, db = s.ns, s.ns.Core.db
  local probes, recordings = { health = { plain = 12 } }, { { rows = { "1.0 end left" } } }
  db.liveStats, db.bgProfiles = probes, recordings
  db.healthErr, db.auraErr, db.intelErr, db.pressureError = "bar", "aura", "map", "marker"
  ns.Intel.stats.lastError, ns.MapPins.stats.lastError = "map", "pin"
  db.errorsDropped = 7
  local lines = {}
  ns.Commands.err("", "err", function(line) lines[#lines + 1] = C.Plain(line) end)
  local report = table.concat(lines, "\n")
  for _, text in ipairs({ "health error: bar", "Aura error: aura", "Map tracking error: map",
    "Last marker error: marker", "Map pin error: pin", "7 further errors" }) do assert(C.has(report, text), text) end
  assert(not C.has(report, "no errors recorded"))
  ns.Commands.clearerr("later", "clearerr later", function() end)
  t.equal(db.healthErr, "bar", "invalid argument leaves messages intact")
  s:command("clearerr")
  assert(not db.errorsDropped and not db.healthErr and not db.auraErr and not db.intelErr and not db.pressureError)
  assert(not ns.Intel.stats.lastError and not ns.MapPins.stats.lastError)
  t.equal(db.liveStats, probes, "counters retained")
  t.equal(db.bgProfiles, recordings, "recordings retained")
  assert(C.has(C.run(s, "err"), "no errors recorded"))
  s:assertHealthy()
end)

t.finish("Diagnostic recovery: " .. t.tests .. " tests, " .. t.checks .. " checks")
