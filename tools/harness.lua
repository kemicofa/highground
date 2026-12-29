---------------------------------------------------------------------------
-- The test harness every *_test.lua uses: named tests, assertions that
-- count checks, and a summary that exits with status 1 on any failure.
--
--   local t = dofile("../../tools/harness.lua")("label")
--   t.test("name", function() t.equal(actual, expected, "why") end)
--   t.finish("Label: " .. t.tests .. " tests")
--
-- equal(actual, expected[, why]) and close(actual, expected[, why, epsilon])
-- only format a message for a mismatch. A broken __tostring method must not
-- hide a failure or prevent later tests from running.
--
-- A failing test prints its traceback and the run goes on; finish() then
-- exits unsuccessfully. "PASS label: name" lines go to stdout, failures to
-- stderr. The label is optional.
---------------------------------------------------------------------------
-- Line-buffer stdout so PASS lines and stderr failures stay in order when
-- the runner captures both into one file.
io.stdout:setvbuf("line")

local function describe(value)
  local ok, text = pcall(tostring, value)
  if ok and type(text) == "string" then return text end
  return "<" .. type(value) .. ">"
end

local function mismatch(actual, expected, why)
  local reason = why ~= nil and describe(why) .. ": " or ""
  error(reason .. "expected " .. describe(expected) .. ", got " .. describe(actual), 3)
end

return function(label)
  local t = { tests = 0, checks = 0, failures = 0 }
  local prefix = label and (label .. ": ") or ""

  function t.test(name, run)
    t.tests = t.tests + 1
    local ok, err = xpcall(run, debug.traceback)
    if ok then
      print("PASS " .. prefix .. name)
    else
      t.failures = t.failures + 1
      io.stderr:write("FAIL " .. prefix .. name .. "\n" .. describe(err) .. "\n")
    end
  end

  function t.equal(actual, expected, why)
    t.checks = t.checks + 1
    if actual ~= expected then mismatch(actual, expected, why) end
  end

  -- equal, but numbers only need to be within epsilon (default 1e-6).
  function t.close(actual, expected, why, epsilon)
    t.checks = t.checks + 1
    if type(actual) == "number" and type(expected) == "number" then
      -- Keep the strict comparison so NaN fails as well.
      if not (math.abs(actual - expected) < (epsilon or 0.000001)) then mismatch(actual, expected, why) end
    elseif actual ~= expected then
      mismatch(actual, expected, why)
    end
  end

  -- Prints the summary line; exits 1 after a failure (or if nothing ran).
  function t.finish(summary)
    if summary then print(summary) end
    if t.failures > 0 or t.tests + t.checks == 0 then os.exit(1) end
  end

  return t
end
