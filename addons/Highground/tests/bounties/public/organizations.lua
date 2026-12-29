return function(addon)
local F = dofile("tests/bounties/public/fixture.lua")
local runtime = dofile("../../tools/wowsim/" .. (addon == "Highground" and "battleground/" or "") .. "runtime.lua")
local function Native()
  local members = {}
  for name, role in pairs({ ["Owner-Realm"] = 1, ["Leader-Other"] = 2, ["Moderator-Realm"] = 3,
    ["Member-Realm"] = 4, ["Hunter-Other"] = 4 }) do
    members[name] = { name = name, memberId = name, role = role, presence = 1 }
  end
  local second = {}
  for who, info in pairs(members) do
    second[who] = { name = info.name, memberId = info.memberId, role = info.role, presence = info.presence }
  end
  return { [42] = { name = "Hunters", members = members }, [43] = { name = "Hunters", members = second } }
end

local function New(name, options)
  options = options or {}
  options.addon = options.addon or addon
  local native = options.native or Native()
  options.saved = options.saved or {}
  options.runtime = function(client, saved, setup)
    return runtime(client, saved, function(s, e)
      setup(s, e)
      if options.geometry then dofile("../../tools/wowsim/geometry.lua")(s) end
      s.native = native
      e.Enum = e.Enum or {}
      e.Enum.ClubType = { BattleNet = 0, Character = 1, Guild = 2 }
      e.Enum.ClubRoleIdentifier = { Owner = 1, Leader = 2, Moderator = 3, Member = 4 }
      e.Enum.ClubMemberPresence = { Online = 1, Away = 4, Busy = 5 }
      local me = name .. "-" .. (options.realm or "Realm")
      e.C_Club = {
        GetSubscribedClubs = function()
          local out = {}
          for id, club in pairs(native) do
            if club.members[me] then out[#out + 1] = { clubId = id, clubType = 1, name = club.name } end
          end
          return out
        end,
        AreMembersReady = function() return not s.rosterLoading end,
        FocusMembers = function() end,
        GetMemberInfoForSelf = function(id) return native[id] and native[id].members[me] end,
        GetClubMembers = function(id)
          local out = {}; for who in pairs(native[id].members) do out[#out + 1] = who end; return out
        end,
        GetMemberInfo = function(id, who) return native[id] and native[id].members[who] end,
      }
      if options.configure then options.configure(s, e) end
    end)
  end
  return F.new(name, options)
end

local function B(s) return s.ns.Bounty end
local function Post(s, id, name, gold)
  assert(B(s).Add(name or "Enemy-Realm", gold or 500))
  return assert(B(s).Submit(name or "Enemy-Realm", nil, id or "club:42"))
end
local function Deliver(from, ...)
  local packets = F.flush(from)
  for _, to in ipairs({ ... }) do F.deliver(from, to, packets); to:assertHealthy() end
  return packets
end

return { New = New, B = B, Post = Post, Deliver = Deliver, public = F }
end
