local _, ns = ...

-- Native addon switches are independent of profiles and panel preferences.
-- Snapshot once while loading: changing a switch takes effect after reload.
local M = { list = {
  ns.Localization.Define({ key = "battlegrounds", name = ns.Locale:Get("highground.modules.battlegrounds.2de13e"), addon = "HighgroundModuleBattlegrounds", standalone = "HighgroundBattlegrounds",
    description = ns.Locale:Get("highground.modules.enemy_targets_map_intel_timers_flag_carriers.d5cc25") }, { name = "highground.modules.battlegrounds.2de13e", description = "highground.modules.enemy_targets_map_intel_timers_flag_carriers.d5cc25" }),
  ns.Localization.Define({ key = "arena", name = ns.Locale:Get("highground.modules.arena.1a4ba8"), addon = "HighgroundModuleArena", standalone = "HighgroundArena",
    description = ns.Locale:Get("highground.modules.arena_opponents_with_target_and_focus.743593") }, { name = "highground.modules.arena.1a4ba8", description = "highground.modules.arena_opponents_with_target_and_focus.743593" }),
  ns.Localization.Define({ key = "nearby", name = ns.Locale:Get("highground.modules.nearby.f1536c"), addon = "HighgroundModuleNearby", standalone = "HighgroundNearby",
    description = ns.Locale:Get("highground.modules.nearby_enemies_encounter_history_and_your_enemy.d82065") }, { name = "highground.modules.nearby.f1536c", description = "highground.modules.nearby_enemies_encounter_history_and_your_enemy.d82065" }),
  ns.Localization.Define({ key = "bounties", name = ns.Locale:Get("highground.modules.bounties.eba0bf"), addon = "HighgroundModuleBounties", standalone = "HighgroundBounties",
    description = ns.Locale:Get("highground.modules.personal_and_shared_bounties_wanted_posters_claims.74b883") }, { name = "highground.modules.bounties.eba0bf", description = "highground.modules.personal_and_shared_bounties_wanted_posters_claims.74b883" }),
  ns.Localization.Define({ key = "reputation", name = ns.Locale:Get("highground.modules.reputation.5f2160"), addon = "HighgroundModuleReputation", standalone = "HighgroundReputation",
    description = ns.Locale:Get("highground.modules.player_reports_and_moderation_in_your_guild.e93a09") }, { name = "highground.modules.reputation.5f2160", description = "highground.modules.player_reports_and_moderation_in_your_guild.e93a09" }),
  ns.Localization.Define({ key = "macros", name = ns.Locale:Get("highground.modules.macros.899bd6"), addon = "HighgroundModuleMacros", standalone = "HighgroundMacros",
    description = ns.Locale:Get("highground.modules.macro_presets_the_macro_builder_and_spell.4132f4") }, { name = "highground.modules.macros.899bd6", description = "highground.modules.macro_presets_the_macro_builder_and_spell.4132f4" }),
}, byKey = {}, featureOwners = {}, absent = {} }
ns.Modules = M
-- A game without arenas (WoW Forever) has no Arena module: no page, switch,
-- command, preview, guide chapter or setting, and its features stay off.
local game = ns.Games and ns.Games[ns.GAME]
if game and not game.arenaSize then
  for i = #M.list, 1, -1 do
    if M.list[i].key == "arena" then table.remove(M.list, i) end
  end
  M.absent.arena = true
end
local Api = ns.Api
-- Installed folders change after a client restart. Include disabled copies,
-- but never infer duplicates from similar names (data/modules are required).
local standalones
function M.StandaloneAddons()
  if standalones then return standalones end
  standalones = {}
  for _, def in ipairs(M.list) do
    if Api.AddOnExists(def.standalone) then standalones[#standalones + 1] = def end
  end
  return standalones
end

function M.Installed(key)
  local def = M.byKey[key]
  return def and Api.AddOnExists(def.addon, key) or false
end

function M.Selected(key)
  if not M.Installed(key) then return nil end
  local state, character = Api.AddOnEnableState(M.byKey[key].addon)
  if state == nil then return nil, nil, true end
  return state == 2, character, true
end

-- Existing source installations without the new folders retain their
-- setup. Missing or unreadable switches in a bundle never start a feature.
local installed = false
for _, def in ipairs(M.list) do
  M.byKey[def.key] = def
  local selected, _, present = M.Selected(def.key)
  def.active = selected == true
  installed = installed or present
end
if not installed then for _, def in ipairs(M.list) do def.active = true end end

function M.Active(key)
  if key == nil then return true end
  if type(key) == "table" then
    for _, owner in ipairs(key) do if M.Active(owner) then return true end end
    return false
  end
  return M.byKey[key] and M.byKey[key].active == true or false
end

function M.FeatureEnabled(key) return M.Active(M.featureOwners[key]) end

-- Entry points also use this guard, so slash commands, key bindings and
-- old links cannot reopen a disabled module or restart its previews.
function M.Require(key)
  if M.Active(key) then return true end
  if ns.Hub and M.byKey[key] then ns.Hub.Show("module-" .. key) end
  return false
end

function M.Pending(key)
  if key then
    local selected = M.Selected(key)
    return selected ~= nil and selected ~= M.Active(key)
  end
  for _, def in ipairs(M.list) do if M.Pending(def.key) then return true end end
  return false
end

-- One selection read per module for the whole layout. All checkboxes,
-- status labels and the reload prompt describe the same client response.
function M.Selections()
  local choices, pending = {}, false
  for _, def in ipairs(M.list) do
    local selected, character, present = M.Selected(def.key)
    local changed = selected ~= nil and selected ~= def.active
    local writable = selected ~= nil and Api.AddOnControl(not selected, character) ~= nil
    pending = pending or changed
    choices[def.key] = { selected = selected, present = present, writable = writable, pending = changed }
  end
  return choices, pending
end

function M.Status(choice, missing)
  if not choice.present then return ns.Locale:Get(missing) end
  if choice.pending then
    return choice.selected and ns.Locale:Get("highground.modules.off_now_enables_after_reload.e91b79")
      or ns.Locale:Get("highground.modules.on_now_disables_after_reload.fcfe7b")
  end
  if not choice.writable then return ns.Locale:Get("highground.modules.addon_controls_are_unavailable_on_this_client.ac77f7") end
  return choice.selected and ns.Locale:Get("highground.modules.enabled_for_this_character.7bdd27")
    or ns.Locale:Get("highground.modules.disabled_for_this_character.f001b0")
end

local function Failure(key) return false, ns.Locale:Get(key), key end

function M.SetEnabled(key, enabled)
  if InCombatLockdown and InCombatLockdown() then return Failure("highground.modules.change_addons_after_combat.77ccf7") end
  local selected, character, present = M.Selected(key)
  if not present then return Failure("highground.modules.install_the_complete_highground_bundle_and_restart.c03f49") end
  if selected == nil or type(enabled) ~= "boolean" then return Failure("highground.modules.addon_controls_are_unavailable_on_this_client.ac77f7") end
  if selected == enabled then return true end
  local change, who = Api.AddOnControl(enabled, character)
  if not (change and who) then return Failure("highground.modules.addon_controls_are_unavailable_on_this_client.ac77f7") end
  local ok = Api.AddOnAction(change, M.byKey[key].addon, who)
  local after, current = M.Selected(key)
  if not ok or current ~= character or after ~= enabled then
    return Failure("highground.modules.wow_could_not_change_this_addon.977398")
  end
  local save = Api.Fn("C_AddOns", "SaveAddOns")
  if save and not Api.AddOnAction(save) then return Failure("modules.save_failed") end
  return true
end

function M.Reload()
  if InCombatLockdown and InCombatLockdown() then return Failure("highground.modules.reload_after_combat.470c90") end
  local reload = ReloadUI or (C_UI and C_UI.Reload)
  if Api.AddOnAction(reload) then return true end
  return Failure("highground.modules.use_reload_to_apply_addon_changes.36dcca")
end
