# Full-addon simulations

[Documentation](README.md) · [Development](development.md)

The simulator runs the real addon under LuaJIT with a controlled WoW API boundary. It loads the selected client's TOC in order, loads XML script references and pin templates, sends `ADDON_LOADED` and `PLAYER_LOGIN`, and then runs the requested situations. `C_AddOns.LoadAddOn` runs a load-on-demand folder beside the addon (such as `../HighgroundLocaleDeDE`) once, in its own namespace; `sim.missingAddons` and `sim.disabledAddons` make it fail as the game does. Roster, scoring, event handlers, settings, windows, map providers and packet handling are the production modules.

## Where the tooling lives

| Location | Contents |
| --- | --- |
| `tools/wowsim/` (repository root) | Generic simulator: `runtime.lua` (events, timers, combat, slash commands and hooks), `manifest.lua` (TOCs, XML and load-on-demand folders), `frames.lua` (widgets), `clicks.lua` (secure clicks), `api.lua` (game API fixtures), `geometry.lua` (optional anchor resolver), `anchors.lua` (optional rejection of temporary anchor-dependency cycles), `resize.lua` (optional deferred `OnSizeChanged` and edit-box text reflow, as in the game), `clubs.lua` (optional native communities and guild club: `C_Club` with loading, disabled and unknown-member states) |
| `tools/harness.lua` | The shared harness provides `test`, `equal(actual, expected[, why])`, `close(actual, expected[, why, epsilon])`, pass and failure counts and `finish`. Both assertions accept an optional explanation and only format mismatches. For numbers, `close` requires an absolute difference below the tolerance (default 0.000001). |
| `tools/lint/` | The generic validator (`lint.py`: duplicate TOC entries, XML references, unloaded modules, accidental globals, scope errors, 400-line limit, Lua 5.1 compilation), its LuaJIT global read/write scanner (`globals.lua`), the scope analyser (`scopes.py`), known findings (`baseline.txt`) and the report-only unused-code finder (`dead.py`, `references.py`) |
| `tools/coverage.lua` | Line and function coverage for `tests/run.sh --coverage` |
| `tools/wowsim/battleground/` | The battleground extension (`runtime.lua`): scoreboard, PvP state, area POIs, flags, graveyards, `sim:join`, `sim:enemy`, `sim:command`, Highground's own error fields; map canvases and pins (`maps.lua`). Highground and Highground Battlegrounds both run on it |
| `tests/simulation/character.lua`, `bounty.lua` | The Cata character pane, bounty scenario helpers |
| `tests/simulation/scenarios/` | The situations, one group per file |
| `tests/validate.py` | `tools/lint` with Highground's TOCs, modules and allowed globals, plus manifest order and theme-colour checks |

All feature suites run from `addons/Highground/` using the shared simulator. `tests/validate.py` runs `tools/lint` on both Highground TOCs and their owned feature files.

## Run situations

From `addons/Highground/`:

```sh
# Everything, every addon: validation, unit regressions, simulations and
# release checks
bash ../../tests/run.sh

# Full-addon simulations only
luajit tests/simulation_test.lua

# One group of situations
luajit tests/simulation_test.lua targeting
```

The runner prints each scenario's result and exits unsuccessfully if any assertion fails. Group names come from [tests/simulation_test.lua](../tests/simulation_test.lua):

| Group | Situations |
| --- | --- |
| `match` | Both manifests, match entry and exit, filtered scoreboard, consecutive matches, saved settings, isolated addon instances |
| `battlegroundsizes` | Settings per battleground size: separate copies, other addons untouched, matches and world fights fixing the edited size, run switches and their migration (per game: rated play named, no unrated switch on WoW Forever), the size tabs on every page, Preview (sample counts, dragging, lock, closing; Open world shows Nearby in fight mode), Copy to other sizes, size-named commands/guide switches/presets/panel menus, reloads, guide steps |
| `characterprofiles` | Settings per character: new characters copying the last one, Copy into per addon (every size), export/import named after the sender, old codes and named profiles becoming imports, the Profiles page and `/hg profile`, `/hg export`, `/hg import` |
| `targeting` | Range changes in combat, deferred secure macros and scaling, defensive casts and fades, tracking controls, Retail health, teammate focus markers |
| `sniper` | New/legacy style switching and skull toggle, health-based pulse and kill windows, unknown/restricted health, reduced motion, placement controls and size-independent gaps, unusable nameplates, saved heights, profiles and reloads on Cata, Retail and WoW Forever |
| `snipercolors` | Modern/legacy colour pickers, live component colours and mini preview, cancellation and individual resets, Legacy dot colour, GO/theme/profile/reload persistence, the theme-coloured default ring and its overrides, the gold-to-theme upgrade, malformed values and cached RGB reuse |
| `priority` | Immunity and CC eligibility, target stickiness, active and expired defenses, cooldown caps, failed aura reads, GO comparisons, matchup fallback |
| `settings` | Profile validation, UI and command bounds, saved-value repair, obsolete keys, behavior round-trips, score previews |
| `hero` | Mouse and macro clicks, key-down settings, focus and target restore, shift-click calls, GO binding, combat pinning, missing units, names across realms |
| `layout` | Compact layout and docking, background opacity, appearance settings, spec icons, health and mana, hiding the kill-target card |
| `panelcontrols` | Unlocking after setup through the cogwheel, Home and minimap controls, Frameless drag handles, saved positions, compact combat restrictions, drags released in combat and large text |
| `capping` | Capture casts learned from announcements, visible and combat-log captures, alerts, the base you are in |
| `profiler` | `/hg bg profiler`: waiting outside, recording a match, resurrection countdowns and WoW Forever's 31.6-second cycle, map POIs without an icon field, resuming after a reload, auto-stop and reload offer on leaving, row and session caps, damaged saved recordings. `tests/profiler_recovery_test.lua` covers sparse rows, stage counters, clock resets and UTF-8 limits |
| `objectives` | Cata, Retail and Blitz capture durations, map pins, flag pickups, assault stacks and resets. Combat handoffs on both click settings, realm collisions and inert sample clicks across Cata, Retail and WoW Forever |
| `arena` | Arena panel visibility, secure target and focus clicks in combat, unseen and dead opponents, preview |
| `playerfeatures` | Role presets, full profiles and combat deferral, automatic assignments, retired callout links, alert priority, restricted health, carrier advice, journals, match history across reloads and reconnects, claims, macro recovery/import choices, localized messages and observed objective widgets |
| `quickcalls` | Optional movable callout panel, direct battleground sends on all clients, UTF-8 area name limits, combat clicks, cooldown, chat failures, disabled previews, saved positions, combat drags and resets, idle refreshes and enlarged text |
| `quickroutes` | Optional destination counts and All clear, WSG/Twin Peaks EFC routes, map and match changes, localized destinations, shared cooldown, settings, profiles, previews and enlarged text |
| `playerflows` | Setup previews, Cata DR and interrupt estimates, Retail display-only casts/CC, macro undo and import review, damaged profiles, guild claims and localized map announcements with timers off |
| `setup` | Guided role and placement flow, saved positions and backups, current settings, closing/combat/match cleanup, hidden-header restoration, hub navigation, large text, profile snapshots and automatic-switching controls |
| `onboarding` | First-install guide, fresh versus existing defaults, unrated matches, five-row lists, addon feature pages, collapsible navigation and large-text layouts |
| `community` | Home's Discord invite across clients, regions, factions and rulesets; Forever's per-character dismissal and guide handoff; copy selection, close/Escape and reopening; disabled modules; combat/instance deferral and layouts, without native community actions |
| `coach` | Visual sample navigation and saved steps, arrows and visible targets, the native world map and pooled enemy pins, map restoration and unavailable maps, combat/match cleanup, and large-text layout |
| `guides` | Native guide targets and independent resume on three clients; single-row navigation, text measurement and scrolling, status/marker targets, Quick Call isolation, Nearby → History → Add bounty, native macro tabs, reduced motion, assisted native clicks, cancellation, and branch-aware Back |
| `guidenext` | Next stays enabled on every step that asks for a click and moves exactly one step, in each native and bounty guide on three clients, with the example open or closed and with large-text tab menus; a resumed timeline step opens the timeline; finished guides report completion on Addons or in chat and cards show progress |
| `tour` | Addons directory and independent guides, grouped Battlegrounds targeting/objectives with saved-progress migration, separate bounty path progress, both path pickers in standalone and embedded windows, deferred first offers, native tool round trips, disabled-panel samples, cleanup and availability filtering |
| `usability` | Default panel separation at smaller resolutions, safe macro edits, visible detailed settings, navigation persistence and parent dependencies, journal paging/search/filter/undo at 100% and 150% text, match deletion recovery |
| `choicepreview` | Visible descriptions alongside Alerts/role dropdowns and above theme menus, transient hover previews, large text and standalone/embedded layouts |
| `profileshare` | Chat links per addon from the Profiles page and `/hg profile share`, transfers of a frozen export, simultaneous readers, imports named after the sender that apply only when copied, timeouts, malformed data and copying after combat. `tests/profile_transfers_test.lua` covers repeated clicks, interrupted downloads, feedback limits, expiry and Forever surnames. `tests/chat_drafts_test.lua` covers command cleanup, conversation changes and priority over a queued link |
| `profileworkspace` | Profiles page and export/import window layouts at 100%/150% text and both themes on Cata, Retail and WoW Forever, two-click Copy into and Delete (timeouts, rows changing under a confirmation), the Profiles guide on the real page, and older profiles (retired callout channels, alert text fields, tuning-only codes, omitted switches) copied from imports |
| `graveyards` | Cata Warsong pins, live graveyard IDs, excluded flag-room spawns, shared reports, resurrection clocks, rematches |
| `rezclock` | Revivals across realm collisions, raid-slot changes and immediate rematches, unreadable healer countdowns, the map off, the unplaced fallback graveyard, teammate revivals off the wave, coming back at your corpse (before or after the countdown ends), the match's end, a vanished release position, waves shared between two teammates' addons (version 3 tenths, version 2 seconds), Alterac Valley's neighbouring bases keeping their own graveyards and clocks |
| `intel` | Area pins, node announcements, large stacks, unlocated combat events, packets between two addon instances, stale pins, deaths, pins updated in place under the mouse |
| `spectags` | Hand-tagged enemy specs: hover picker and Forever class-only scoreboards, team messages and malformed input, chat-lockdown retries, precedence over history and under the scoreboard, preview/guide isolation, class-name history cleanup |
| `teamicons` | Team icons: the group leader's icons on nameplates and party frames, a second outline colour for a repeated icon, class and unknown icons and non-members refused, the member, chat lockdown and battleground locks, icons kept through a battleground and dropped on leaving your own group, placement beside a healer cross and the automatic Healer icon in its place, frame marks in the frame's strata, battleground strangers' smaller automatic icons without an outline and their healers' crosses, `/hg icons everyone` and `/hg icons auto`, the plate and frame switches, `/hg icon`, the key's picker without class icons, No icon and Automatic, the Team icons window and `/hg icons clear`, recovery from damaged saved marks and revisions, solo login, and the `/hg icons test` sample (strangers, the class fallback and its own switches) on the Previews page |
| `teamiconpanel` | Team icon shortcuts: the quick panel offered once when you lead a new group, its member rows with automatic icons, the picker with only the special icons, Remove all, X, `/hg icons panel` and the window's Quick panel button, closing on entering a battleground and returning for a new group, locked rows for a member, the Quick panel switch, and the right-click Team icon entry (roles, an Other submenu, No icon, Automatic, yourself included, nothing for non-members, members or in a match), changes in group order while picking, same-size replacements and damaged marks before login |
| `teamiconshare` | Team icon sharing and automatic icons: the leader's party snapshot after edits (coalesced, no rule), answers to member requests (once per burst), retries after throttling or missing timers, replacement of queued edits, final refusals, leadership changes, malformed and delayed updates, revision rollover, repair of missing parts and a 40-player raid limited to one message every five seconds, nothing sent in a match, members asking on joining, snapshots accepted only from the group leader on party or raid chat, multi-part changes, replacement (an older leader's rule ignored) and battleground persistence, a 30-member raid split over several messages and reassembled on another client, role icons with the class fallback and the leader's icons first, `none` and `clear`, `/hg icons auto`, none in dungeons until `/hg icons dungeons on` (a switch off by default) and the window's switches |
| `teamhealers` | Friendly healers on WoW Forever: inspecting teammates who can heal one at a time, ignored answers for other players, retries and once-a-match requests, green crosses on nameplates and raid frames, hand marks by key binding, `/hg healer [NAME]` and the Team healers window, the inspect switch, the `/hg healers test` sample, and Retail group roles without inspects |
| `druidforms` | WoW Forever enemy druids from power type: ~Restoration when mostly on mana, ~Feral when mostly rage or energy, the keep thresholds, hand tags win and untagging restores the guess, no guess below level 20, no guess on Retail or Cata, the `/hg bg test` sample druid, a Moonkin model naming Balance at once, unknown model IDs counted, hidden models given up after a few tries |
| `talentspecs` | Your own spec on WoW Forever from points spent per talent tree, tree-order fallback, no points, clients without trait groups, and the spec recorded in match history |
| `addonsettings` | Addon settings, appearances and preview ownership; Nearby first-visit layout, rapid switches, scroll preservation and hidden-page cleanup; independent geometry and legacy profile migration; scoped resets; cogwheel destinations; page reuse and disabled-module guards on all three clients |
| `configuration` | Saved and live language changes in addon preferences, sound-only alert controls, and unavailable Reputation settings with future-version data on all three clients |
| `enemyappearance` | Enemy styling controls and command parity, all theme palettes, local overrides and presets preserving visibility, width, scale and the live roster; health-style/theme transitions with native-like anchor checks; large-text bar clearance, combat deferral, profile validation/reload, restricted-health tint changes and disabled modules on Cata, Retail and Forever |
| `previewcleanup` | Stop size previews, restore lock and frameless settings, and check individual sample lifecycles |
| `appearancepreview` | Appearance toolbar and live samples, marker controls, saved-position restoration, global preview handoffs and stop, combat and instance teardown, disabled addons, cue auditioning while muted, sound selection and stealth variants on all three clients |
| `addonwindows` | Separate addon launchers, settings/window isolation, legacy routes, Reputation preference sharing, widget reuse, matching command/launcher/guide guards with disabled modules, and saved/live language selection with English fallback on all three clients |
| `commands` | Settings aliases, profiles, input checks, diagnostics, target calls, previews, the Help and commands page and per-addon launchers, minimap button, `/hg help` |
| `previews` | Battleground and all-addon command/UI routing on Cata, Retail and Forever; disabled addons, existing previews, validation, combat/instance cleanup, guide/placement handoffs, local kill calls and sample isolation |
| `compatibility` | Cata character-pane rune and hit guards, Retail left alone |
| `bursts` | Cata burst markers: PURGE or CC per class, enrage, `/hg burst` and its preview |
| `forever` | WoW Forever on the Retail manifest: classic classes and talent trees, unrated battlegrounds, `/hg bg test` |
| `nearby` | Open-world enemy list, fading, combat-frozen rows, Cata combat-log sightings, preview |
| `bounty` | Personal and guild bounties, officer approval and trust, sync, the board form, two-part names. See also `tests/bounty_recovery_test.lua` for damaged stores, ruleset switches and reloads. |
| `bountyboard` | Bounties in battlegrounds and arenas, shared sightings, `/hg bounty`, board tabs, search and purse, alerts, theme and position |
| `bountyshare` | Chat links between Highground players, including return to the separate board after import, recovery when a timer is refused, and preserving unsent text. `tests/chat_drafts_test.lua` covers deferred drafts. `tests/bounty_exports_test.lua` checks audience separation, both command pages, format choices, changes during copying and the practice window. `tests/bounty_imports_test.lua` checks older HGB2 codes, pooled links, incomplete records, payer identity, changed rewards and enlarged import controls |
| `bountypreview` | Local nearby, guild, shared and kill/claim previews; no real data or network changes |
| `bountypublic` | Shared bounty commands, creation audiences, draft handling, preferences and board layout. See also `tests/bounty_steps.lua` for keyboard navigation, recent enemies, the private shortcut, stale drafts and currency entry, and `tests/bounty_live_preview.lua` for local saves and contributions |
| `macros` | Macro catalog in every game, copying to General and Character, the build tab, compiler diagnostics, autocomplete, existing macros, base64 sharing, saved variants, window position |
| `macroforever` | WoW Forever presets: new spells and talents, renamed and removed spells, kept off Classic Era and TBC |
| `macroedges` | Byte limits with localized names, form choices that no longer apply, unique ranked preset names, explicit editor save states, import and combat failures |
| `macroblocks` | The macros window on shared blocks: recycled preset cards and card snapping, page tabs and the compact page menu target, modes, footer toolbar, status badges, builder section cards at 100% and 150% text, confirmed History restores, damaged backups, failed writes, stale edits and import review |
| `macrocode` | Optional highlighted preset source, target changes, remembered visibility, theme/font reflow, complete long macros and nested scrolling |
| `macroeditor` | Caret-local completion above/below, scrolling, Escape/Tab, empty drafts, folded settings, clearing old recipes, save destinations, combat state, and windows opened directly or from configuration at 100%, 125% and 150% text |
| `macrobuild` | Ordered actions, independent targets, fallbacks, items, buffs to remove, sequences, suggestion lists that keep the highlighted row in view, Customize macro, syntax colours, stances, alternative actions, pet orders, channel guard, gear swaps, announce lines |
| `macroranks` | PvP and PvE presets, highest spell ranks on WoW Forever, none on Retail and Cata, RANKS presets, failed action placement and verified retry counts |
| `macroscripts` | Script presets and Build tab actions per game, the switch, and /run and /script checks for blocked, removed, unsure and secret API calls |
| `macroui` | Macro cards and builder details: theme repaints, auto attack, deleting in game, target buttons, arena and party brackets, long lines |
| `macrowindow` | Target variants and tooltips, game-specific arena sizes, preset cards and game labels |
| `macromerge` | Preserve manual macro edits and sequence reset choices when the recipe changes |
| `helpers` | Shared helpers every addon builds on: `Util` text and game data, `Kit.Tooltip` and `Kit.ClassIcon`, game metadata, macro vocabulary, the macro `Host` boundary |
| `hub` | The configuration window: sidebar pages, borrowing settings, separate tool launchers, combat and entry points |
| `tooltips` | Minimap menu entries, actions and tooltip text/colours |
| `comms` | Addon-message prefix registration, wire formats and routing to the correct module |
| `theme` | Theme API reads, repainting, saved and late-registered themes, Kit controls, dialogs, dropdown and copy box |
| `accessibility` | Composited text and control contrast for every palette, class-name ink, focus and selection shapes, reduced motion in combat and after reload |
| `themes` | Every shipped theme sets every token; Highground, Class Colors, Dark, Ember, Parchment and Azeroth re-skin every open window, also in combat, without resizing; `/hg theme`, the Appearance picker, reloads |
| `classrows` | Class-coloured row surfaces for enemies, arena and Nearby, custom class colours, neutral presets, repaint while idle and combat bindings |
| `roworder` | Enemy list per size (fixed order, best first, top targets), its saved preference, deferred secure reorders in combat, new matches and row limits |
| `nearbycount` | The live **NEARBY: N** count, visible enemies, restricted identities and combat-log-only sightings. Also run `luajit tests/nearby_personal_test.lua` for late player lookups, soft targets, reused plates after a pause, realm suffixes, settings and personal vs shared rows |
| `bountysuggestions` | Death-report suggestions in Highground, using the shared suite in `addons/Highground/tests/bounties/suggestions/` |
| `headers` | `Kit.Header` alignment inside and outside dialogs, text actions, macro metadata and the profile header |
| `windows` | `Kit.Windows`: one foreground tool, nested child dialogs, review return paths and standalone kit instances; pages mounted in another window (bounty pages, hub pages): one shadow and drags that move the holding window |
| `panelcogs` | HUD cog access and fades, reduced motion, invisible-but-shown secure windows and header controls at enlarged text |
| `navigation` | Sidebar group expansion: intermediate states, following sections, row fades, chevrons and input only on revealed rows |
| `router` | Hub routing: Home shortcut, Back/Forward history, component mounting and combat |
| `motion` | Motion tokens and fallbacks, the shared driver, retargeting and reversals, stale hides, entrances and reduced motion |
| `motioncues` | Pooled transition records, easings, interrupted, hidden and reduced fades, protected frames in combat and deferred hides, progress and native Flash, Pop, Slide and Pulse cues |
| `effects` | Glints, glows and hover halos, resizing during animation, and modern and legacy gradient APIs |

`luajit tests/macro_imports_test.lua` exercises the scrollable paste and export windows, same-name macros in different tabs, rename checks, filtering, language switches and retry after a partial save. A 120-entry batch verifies that selecting, paging and searching use the existing analysis and that the final plan checks all selected bodies again.

`luajit tests/command_inputs_test.lua` compares command aliases and owners across client families. It checks that incorrect input leaves settings, previews and outgoing messages alone, including rejected game settings and invalid numbers typed in the UI.

`luajit tests/native_settings_test.lua` checks both settings windows, the command and its button, late panels, rejected registration, identical translated labels, unavailable pages and unsaved changes. It also checks that a disabled addon opens its overview without building its controls.

`luajit tests/module_switches_test.lua` exercises the per-character API, unavailable and restricted values, save and reload failures, directory query counts and language changes on module overviews.

`luajit tests/guide_modules_test.lua` exercises Addons switches and **Visit** on Cata, Retail and Forever, including disabled modules, saved guide progress, Back navigation, legacy checklist routes, combat and large text. `luajit tests/guide_localization_test.lua` checks saved language, fallback, long labels, live bindings and untranslated command syntax in the grouped Battlegrounds guides and command catalog. `luajit tests/locale_loading_test.lua` checks that a login loads only English and the language in use, that choosing a language loads its addon once, and the English fallback and picker notice for a missing or disabled language. `luajit tests/modules_test.lua` covers the **How addons work** walkthrough and installation notices. The player-facing demonstration is `/hg guide addons`.

Use `new("forever", savedSettings)` for the Retail manifest with WoW Forever’s interface 16001 and no secure snippet compiler. Set `sim.regionalNames = true` to exercise split first names and surnames. For other builds, set `env.GetBuildInfo` in the configuration callback.

`tests/battleground_objectives_test.lua`, `battleground_roster_test.lua`, `battleground_timers_test.lua` and `battleground_waves_test.lua` run real battleground rules through the simulator: flag, single-flag and orb carriers, team detection without your own scoreboard row, score prediction (including dead heats and learned rates), graveyard names by side and for cross-faction teams, map pin tooltips, spirit guides, resurrection advice and cart/round status widgets.

`tests/battleground_casts_test.lua` covers banner casts across realms, delayed or interrupted casts, channels, chat retries across matches, probe limits, damaged spell records and translated capture previews.

`luajit tests/flag_scores_test.lua` compares score and chat observations, delayed updates, hidden or incomplete scores, stale carriers, winning points and the Forever group report. The fixtures use the score widgets identified by [Capping for Classic and Forever](https://github.com/BigWigsMods/Capping/blob/4e968a0806b0cbf02fb16a226693ef8633e7a97b/Modules/WarsongGulchTwinPeaks.lua#L317-L408) and [Retail](https://github.com/BigWigsMods/Capping/blob/4e968a0806b0cbf02fb16a226693ef8633e7a97b/Modules/WarsongGulchTwinPeaks.lua#L174-L202). Try the flag row in the Objectives guide, `/hg bg test` or `/hg test`. Its sample stays local.

`luajit tests/assault_clocks_test.lua` covers announcements on either side of the first scan, re-entry, cross-faction attacks, consecutive assaults, defenses, capture learning, a recorded French broadcast, stale reports between updates and untimed samples on all three client families.

`luajit tests/forever_reports_test.lua` follows a ghost through a live-style Warsong Gulch countdown, checks the release action and its cleanup, and exercises instance, raid and party selection, combat and local samples. `luajit tests/battleground_share_test.lua` also covers missing template metadata, the older-client draft path and protected kill calls. These cases check the action passed to the game. To verify delivery in WoW Forever, have a teammate confirm the current time in chat after a Ctrl-click and after a Shift-click with `/hg call i` while out of combat.

Run `luajit tests/active_reports_test.lua` to click between a game event and a panel update. The tests cover corrected waves, a newly contested graveyard, stopped or delayed casts, flag resets, stale map tooltips, match changes and an unfinished whisper.

`tests/battleground_forecast_test.lua` exercises scoreboard updates, localized thousands separators, hidden and mismatched widgets, incomplete learning intervals, damaged rates, simultaneous captures, defenses and the translated forecast shown on screen and in chat.

`luajit tests/teammate_names_test.lua` exercises ambiguous names, Forever surnames, quoted icons, role changes, delayed names, roster moves and both command pages. Run `luajit tests/simulation_test.lua teamhealers` for late, missing, cancelled or rejected inspections and to check that opening WoW’s Inspect window takes priority.

`luajit tests/world_marks_test.lua` checks map clicks before navigation, the older mouse-event fallback, preview placement and clearing, the key binding, two-client updates, expiry, blocked messages and per-channel retries. Run `luajit tests/world_maps_test.lua` for map types and translations between zones and continents.

`tests/battleground_observers_test.lua` checks both map views after group changes, cross-realm namesakes, Forever surnames, contested base announcements, teammate areas and which sightings can be shared.

Run `luajit tests/reputation_transfers_test.lua` to check lost acknowledgements, overlapping retries, slow fragments, a full sender queue and updates from more than 100 past moderators. `luajit tests/reputation_update_check_test.lua` checks the progress count, completion, timeout and cancellation on all three clients. It also checks the scope of `/hg reputation sync selected`, invalid arguments and the command list in `/hg reputation help`. `luajit tests/reputation_coach_test.lua` exercises the separate sample in the Reputation guide.

`tests/profile_identity_test.lua` exercises delayed or restricted character details, realm and surname collisions, recovery of old size layouts and sparse imports, stale confirmations, command availability, invalid codes and the work done during profile browsing.

`tests/match_archive_test.lua` covers match timelines in the load-on-demand `HighgroundMatchData`: logins that leave it unloaded, opening an archived match, automatic loading after 20 waiting timelines outside instances and combat, collisions between characters, name-to-GUID migration, delayed results, interrupted timelines, UTF-8 events, undo at the history limit, the 200-event fallback and the guide's samples. The `addonwindows` group checks history access with only Arena enabled and with both recording modules disabled. Its sessions pass the archive through `sim.addonSaved`, which the simulator installs as the folder's SavedVariables when it loads.

In particular, `addons/Highground/tests/bounty_public_test.lua` and `bounty_public_claims_test.lua` exercise shared contributions, funding, transport and claims. `bounty_public_prune_test.lua` and `bounty_public_audiences_test.lua` cover delayed payments, ledger retention, offline reservations, guild review replay and funding after partial payment. Use `bash tests/run.sh Highground` from the repository root to run them with that addon's other tests.

## Write a scenario

Add a test to the relevant file in `tests/simulation/scenarios/`. Keep files below 400 lines; register another group in [the runner](../tests/simulation_test.lua) when needed. For example:

```lua
local test, new, equal = ...

test("an enemy leaving reach clears the live target", function()
  local sim = new("cata")
  local enemy = sim:enemy("Runner", { yards = 20 })
  sim:join(93, 529, "Arathi Basin")
  equal(sim.ns.GetKillNow().key, "Runner-Realm", "nearby enemy selected")

  enemy.yards = 70
  sim:advance(0.5)
  equal(sim.ns.GetKillNow(), nil, "out-of-reach enemy no longer selected")
end)
```

Change scenario inputs, then drive events or time. Avoid calling internal scoring or rendering functions directly: allowing the registered handlers and timers to run catches wiring and lifecycle regressions. Assert visible behavior where possible: row text, pin positions, macro attributes, chat drafts or outgoing packets. State assertions help explain intermediate decisions.

## Simulator interface

| Operation or field | Purpose |
| --- | --- |
| `new("cata" or "retail" or "forever", savedSettings)` | Fresh isolated addon environment; optional saved variables |
| `new(client, savedSettings, configure)` | Optional `configure(sim, env)` to set game APIs or Blizzard UI fixtures before addon loading |
| `sim.addon`, `sim.savedVariable`, `sim.manifest` | Set in `configure` to load another addon: its folder name, its saved-variables global (default `<addon>DB`) and its TOC (default `<addon>_Cata.toc` on `"cata"`, `<addon>.toc` otherwise). Highground's extension sets `Highground` and `HighgroundDB` |
| `sim.loaded` | Ordered primary files relative to the TOC folder, including nested XML dependencies and automatic `Bindings.xml`. Each client loads a given file once. |
| `sim.addonSaved` | Saved variables for a sibling loaded through `C_AddOns.LoadAddOn`. The simulator applies them after that folder's scripts and before its `ADDON_LOADED` event. |
| `sim.checks` | Functions `check(sim, db)` returning error messages; every event, clock step and click runs them |
| `sim:enemy(name, fields)` | Add a scoreboard enemy and nameplate unit; returns the mutable unit and token |
| `sim:join(mapID, instanceID, name)` / `sim:leave()` | Deliver world/scoreboard events and advance the drivers |
| `sim:advance(seconds)` | Run scheduled callbacks and visible-frame updates with a virtual clock. `C_Timer` matches the game: zero delays wait for the next step, `NewTimer`/`NewTicker` handles are passed to their callbacks, tickers honour an iteration count, and handles support `Cancel`/`IsCancelled` |
| `sim:event(name, ...)` | Dispatch an event only to registered frames |
| `sim:runScript(frame, script, ...)` | Deliver a widget script and its hooks in order, for example a poster's inherited `OnHide`. Replacing or clearing one script with `SetScript` removes its earlier hooks. Run `luajit tests/window_hooks_test.lua` from the addon folder to check dispatch, window activation and cleanup. |
| `sim:setCombat(boolean)` | Change combat restrictions and send the regeneration event |
| `sim:combatLog(kind, sourceName, targetName, spellID, fields)` | Send a combat-log observation. Optional `fields`: `sourceGUID`, `sourceFlags`, `destGUID`, `destFlags`, `spellName`, `school` and `suffix` (such as `{ amount, overkill }`); `sim.combatFlags` names common unit flags |
| `sim:command(text)` | Run the actual `/hg` command dispatcher |
| `sim:slash(key, text)` | Run any `SlashCmdList[key]`, such as `HIGHGROUNDMACROS` |
| `sim:click(frameOrName, button, shift, upOnly)` | Deliver a simulated secure click. The default is left-button down and up without Shift. `upOnly` models `/click`. The carrier tests support only their specific reaction, life and combat conditions |
| `sim:poi(textureIndex)` | Update the Stables fixture and send `AREA_POIS_UPDATED` |
| `sim:entry(name)` | Inspect the resulting roster entry |
| `sim.units`, `sim.scores`, `sim.pois`, `sim.flagPositions` | Mutable game observations |
| `sim.graveyards`, `sim.releasePosition`, `sim.healerTime` | Client graveyard list, resurrection destination and healer countdown |
| `sim.faction` | Player faction: 1 for Alliance (default), 0 for Horde; set the player's scoreboard faction to match |
| `sim.env.HighgroundRow1`, `sim.env.WorldMapFrame.pins` | Rendered widgets and pins |
| `sim.sent`, `sim.messages`, `sim.sounds`, `sim.chatDraft` | Captured outgoing effects. Addon messages and chat over 255 bytes fail as in the game |
| `sim.sendResult`, `sim.chatLockdown`, `sim.addonMessagesRestricted` | Addon-message result (default success: `true` on Cata, `0` on Retail; other values reject the message) and Retail chat restrictions |

Unit fields include `yards`, `health`, `maxHealth`, `mana`, `maxMana`, `dead`, `position = { x, y }`, `buffs`, `debuffs` and Retail aura `categories`. A unit can be assigned to another token, such as `sim.units.target = enemy`, to model targeting without changing its identity.

Every event and clock step checks errors captured by the addon, including guarded core stages, map drawing, health rendering, focus markers and timer drivers. The frame fixture records widgets and rejects protected visibility, layout, scale and attribute changes during combat. Missing widget queries fail rather than returning fabricated answers. Presentation-only setters are inert.

Each simulator tracks one explicitly focused edit box. `SetFocus()` transfers input from the previous box, `HasFocus()` checks ownership, and `ClearFocus()` only fires on a transition. A hidden box cannot take focus. Hiding or moving its parent out of view releases focus. The fixture leaves automatic focus and mouse hit-testing to the client. Exercise these paths from the addon folder with `luajit tests/wowsim_test.lua` and `luajit tests/ui_timeouts_test.lua`.

## Data provenance

Arena display calls follow Blizzard's generated [unit API](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitDocumentation.lua), [aura API](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/UnitAuraDocumentation.lua), and [status bar API](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/SimpleStatusBarAPIDocumentation.lua). Cata diminishing-return categories and the conservative 20-second reset bound were checked against [DRList's maintained Cata data](https://github.com/wardz/DRList-1.0/tree/master/DRList-1.0). Interrupts use observed casts and base cooldowns, without assuming talent or reset state.

`ChatFlags1.lua` and `ChatNodes1–3.lua` contain recorded game message formats from AzerothCore's [broadcast text](https://github.com/azerothcore/azerothcore-wotlk/blob/master/data/sql/base/db_world/broadcast_text.sql) and [localized broadcast text](https://github.com/azerothcore/azerothcore-wotlk/blob/master/data/sql/base/db_world/broadcast_text_locale.sql) tables. Only formats are carried over; matching, normalization and player-name substitution run in Highground. Coverage includes deDE, esES/esMX, frFR, koKR, ruRU, zhCN and zhTW alongside the existing English parsers. These historical formats do not certify current or custom server wording.

Objective widgets use Blizzard's [UI widget API](https://github.com/Gethe/wow-ui-source/blob/live/Interface/AddOns/Blizzard_APIDocumentationGenerated/UIWidgetManagerDocumentation.lua). No cart arrival, gate destruction, boss or event countdown is inferred from a status label. Simulations exercise event and widget fixtures; actual visual layout, restricted-value rendering and localized messages still need the in-client checks below.

Localized node identity uses client area IDs from [AreaTable.dbc](https://github.com/jenascore/DBC-Maps-Vmaps-430/blob/master/dbc/AreaTable.dbc), interpreted with Firelands' [AreaTableEntry layout](https://github.com/FirelandsProject/firelands-cata/blob/master/src/server/game/DataStores/DBCStructure.h). The current client supplies the localized area name. French plural/case differences and Russian declined nouns are covered without guessing which node a message means.

## Boundaries

The XML loader follows external `Script` and `Include` references and reads the map pin templates. It does not interpret arbitrary inline XML code or render the interface. The Python validator checks XML syntax. From the repository root, `python3 -m unittest discover -s tests -p test_manifests.py` compares the actual load order and package contents for all three clients.

This is integration coverage close to end-to-end testing, without launching WoW. The click fixture models registered down/up events, Shift attributes, the addon's secure return-target snippets and the `/targetexact`, `/focus`, `/targetlasttarget` and `/cleartarget` commands. Unsupported actions fail explicitly. It does not render pixels, model mouse hit-testing, emulate the full secure/taint or macro systems, reproduce every secret-value operation or certify undocumented server behavior. Keep the in-client checks in [development](development.md#before-release), especially for secure actions, new event formats and visual layout.

The simulator has no production dependencies and is excluded from release ZIPs. Packages contain TOC/XML dependencies and `X-Package-Files`; neither `tools/` nor `tests/` is included. Its clock advances immediately; long flag and resurrection scenarios do not wait in real time.

The arena scenarios verify that ready and expired cooldown widgets remain hidden across repeated row refreshes. `luajit tests/arena_display_test.lua` also covers a returning opponent, a replacement in combat, late events, restricted values and all three preview trinket states. `tools/wowsim/geometry.lua` is an optional anchor resolver used by editor layout tests. Its font metrics are approximate. As in the game, its `GetStringWidth` stops at the width of a single-line string, while `GetUnboundedStringWidth` measures the full text.
