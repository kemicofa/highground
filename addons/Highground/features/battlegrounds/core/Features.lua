local _, ns = ...
local Core = ns.Core

-- Feature switches, tuning reset and test mode: one place that applies a
-- change and its side effects, for the settings pages and slash commands.

-- Side effects of turning a feature on or off (runtime lookups: these live in ui/).
local EFFECTS = {
  compact = function(on) if ns.SetCompact then ns.SetCompact(on) end end,
  minimap = function() if ns.MinimapButton then ns.MinimapButton.Apply() end end,
  killorder = function() Core.ApplyKillOrder() end,
  nearby = function() if ns.Nearby then ns.Nearby.Update() end end,
  quickCalls = function() if ns.QuickCalls then ns.QuickCalls.Update() end end,
  sniperSkull = function() if Core.RefreshScopes then Core.RefreshScopes() end end,
}
EFFECTS.sniperAnimate = EFFECTS.sniperSkull
-- Automatic team icons, and strangers' healers that keep the green cross.
EFFECTS.teamIconAuto = function() if Core.TeamIconsChanged then Core.TeamIconsChanged() end end
EFFECTS.teamIconStrangers = EFFECTS.teamIconAuto
EFFECTS.teamIconPvE = EFFECTS.teamIconAuto
EFFECTS.healerMarks = EFFECTS.teamIconAuto
EFFECTS.pressure = function() if ns.PressureChanged then ns.PressureChanged() end end
EFFECTS.quickCallsDestinations = EFFECTS.quickCalls
EFFECTS.quickCallsRoutes = EFFECTS.quickCalls

-- Set a General-page switch. Returns the new value.
function Core.SetFeature(key, on)
  on = on and true or false
  Core.db[key] = on
  local effect = EFFECTS[key]
  if effect then effect(on) end
  if ns.PvPEvents then ns.PvPEvents.Refresh() end -- live listeners follow their switches
  local Options = ns.Options
  if Options and Options.RefreshFeatures then Options.RefreshFeatures() end
  if Options and Options.PointsChanged then Options.PointsChanged() end
  if ns.Standalone then ns.Standalone.Refresh() end -- a standalone addon's page
  return on
end

-- Set a behavior option or a point value (a standalone addon's settings
-- page). Returns whether it was saved, and why not.
local function Tune(kind, key, value)
  local ok, err = Core.SetTuning(kind, key, value)
  if ns.Standalone then ns.Standalone.Refresh() end
  return ok, err
end
function Core.SetOption(key, value) return Tune("option", key, value) end
function Core.SetPoint(key, value) return Tune("point", key, value) end

-- Back to default points, weights, spec ratings and the Target behavior
-- options. Feature switches, appearance, tracking choices and the options of
-- other pages (Nearby, Bounties: def.page) are kept.
function Core.ResetTuning()
  Core.db.specRatings = {}
  wipe(Core.profileCache)
  Core.db.points, Core.db.weights = {}, {}
  for _, def in ipairs(ns.OptionsConfig.behavior) do
    if not def.page then Core.db[def.key] = def.def end
  end
  Core.BuildCurve()
end

-- Leave the /hg bg test preview.
function Core.StopTest()
  if not Core.testMode then return false end
  if Core.guidedTest then GameTooltip_Hide() end
  Core.testMode, Core.guidedTest = false, nil
  Core.SetActive(false)
  Core.ClearRoster()
  if Core.ClearPreviewSpecTags then Core.ClearPreviewSpecTags() end
  Core.CheckZone()
  return true
end
