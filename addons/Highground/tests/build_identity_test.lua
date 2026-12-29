-- Run from addons/Highground with luajit tests/build_identity_test.lua.
local t = dofile("../../tools/harness.lua")("build identity")
local new = dofile("../../tools/wowsim/battleground/runtime.lua")

local function client(stage)
  return new("retail", {}, function(s, env)
    s.guild = "Watch"
    local read = env.C_AddOns.GetAddOnMetadata
    env.C_AddOns.GetAddOnMetadata = function(addon, field)
      if addon == "Highground" then
        if field == "Version" then return "3.7.0" end
        if field == "X-Release-Type" then return stage end
      end
      return read(addon, field)
    end
    env.C_ChatInfo.SendAddonMessage = function(prefix, message, channel)
      if prefix == "HighgroundU" and channel == "GUILD" then s.presence = message end
      return true
    end
  end)
end

t.test("a numbered beta reports presence without announcing a stable update", function()
  local s = client("beta.2")
  local P = s.ns.Peers
  s.now = s.now + 30
  P.Tick()
  t.equal(s.presence, "1|" .. P.scope .. "|?", "presence without a release claim")
  t.equal(s.ns.Hub.Version(), "3.7.0-beta.2", "local build includes the stage")
  s:assertHealthy()
end)

t.finish("Build identity: " .. t.tests .. " tests, " .. t.checks .. " checks")
