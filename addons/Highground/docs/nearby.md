# Nearby enemies

[User guide](user-guide.md#nearby-enemies) · [Nearby commands](commands.md#nearby) · [Data scopes](data-scopes.md)

Nearby tracks hostile players outside battlegrounds, arenas, dungeons and raids. New installations start with it on. Change that under **Nearby → Settings** or with `/hg nearby on|off`. Use `/hg nearby` to check your saved settings and current counts.

## Spot an enemy sooner

Turn on enemy nameplates. Nearby also checks your target, focus, mouseover and the game’s soft enemy target when available. It responds as names and hostility become readable, briefly retries players who are still loading and checks visible units when tracking resumes. Cataclysm can also detect enemies through the combat log.

- **NEARBY: N** counts distinct, living enemy players visible through those sources. It includes players beyond the row limit and opposing players on flight paths even if you cannot attack them. It updates on sightings, nameplate departures and once a second, even in combat. The header stays visible at zero. Remembered rows and combat-log-only sightings do not raise this count.
- **The list** shows your most recent personal encounters. An enemy visible through several sources, or a local name seen with and without its realm, gets one row. Other players’ reports can put someone on your map or trigger a tracking alert. The row still shows when and where you last saw that enemy, their layer and their stealth state.
- **During combat**, existing rows keep updating. New enemies can appear in the header as **+N after combat** until the game lets the rows change.
- **Click a row** to target the enemy. Right-click to focus them and return to your previous target. Hover for the full location, guild and encounter history.

Sightings stay fresh while an enemy remains visible. Set fade and forget times in **Nearby → Settings**. Set the row count, scale, spacing and dimensions under **Nearby → Appearance**. Use `/hg nearby clear` to clear recent sightings while the live counter keeps running.

Try `/hg guide nearby` for the walkthrough or `/hg nearby test` for sample rows, marks, map pins and heat. The guild-only example appears on the map. Sample pins appear around you on the zone, continent and world maps. If your zone is unavailable, the sample uses the map you are viewing. Repeat the test command to stop.

## Fight mode

In a party or raid, turn on **Use Highground in open-world fights** under **Battlegrounds → Settings → Open world**. The Battlegrounds module provides this feature. It starts enabled and you can toggle it with `/hg nearby fights on|off`.

A recent sighting in your zone can start a fight. Recommendations can use enemies reported by your group or guild in the last 30 seconds. Nearby still shows only personal encounters. This is the single list for open-world fights. The battleground board, timers, flags, objectives, spec tags and capture sharing stay off.

Rank appears over the class icon. The recommended target stands out, a health bar replaces the age while an enemy is visible and an eye shows who is targeting you. Healer crosses, burst marks, crowd control and the target crosshair follow the fight. Turn off **Target recommendations** to keep the usual order without ranks.

Rows reorder outside combat. If combat starts before the panel opens, the panel can open afterwards. Fight mode ends a minute after the last sighting, once combat is over.

## Sounds and stealth

**Sound** at the bottom of the panel controls the same alert as Nearby’s sound setting. New enemies play a two-note chime at most once every ten seconds. Shared **Sounds** and per-enemy mutes also apply.

**Enemy stealth** controls chat and separate entry and exit cues for Stealth, Prowl, Vanish, Invisibility, Shadowmeld and Camouflage. Cataclysm uses the combat log. On Retail and WoW Forever, a readable cast or hiding aura on a visible enemy signals entry. Seeing that player again without the aura signals exit. Restricted data can prevent confirmation.

## Sharing and layers

Review these defaults in **Nearby → Settings**. Sharing works in the open world and pauses during chat lockdown.

| Audience | What others receive | Setting |
| --- | --- | --- |
| Party or raid | Sightings and your position, batched every 3 seconds | Share sightings with your group, on by default |
| Guild | Sightings and your position, even for members in other zones, every 10 seconds | Also share with your guild, on by default |
| Highground users of your faction on the realm | A square about 5% of the zone wide, every 20 seconds | Share sightings with every Highground user, on by default where supported |

Group sightings can repeat after 15 seconds and guild sightings after 30, or sooner if you move. Nearby suppresses redundant reports. The realm channel is unavailable on Cataclysm. Realm reports from your zone appear as **Reported by NAME**. Other zones contribute to the heatmap.

**World map sightings** is on by default. Check your zone map (Shift+M), continent or world map. Pins use the most recent report and show where the observer stood. A circle indicates the enemy’s possible distance, such as melee range, about 28 yards or a nameplate’s reach of 60 yards. Nearby reports at one spot share a count. Hover for sources, times, layers and bounties. Pins fade with the sighting and disappear when it is forgotten.

On **WoW Forever**, Nearby normally hides reports known to be on another layer. These include sightings from a group member the game places on another layer in your zone and your own sightings from before a layer change. Guild and realm reports have an unknown layer and remain visible. Use **Layers** on the world map, **Also show enemies seen on other layers** in settings or `/hg nearby layers all|mine` to change this. Other-layer sightings appear gray. Check the button’s tooltip for counts. Layer tags and tracking alerts tell you when the player was elsewhere.

## Tracking an enemy

Select **Track** on a journal entry, or use `/hg nearby track NAME` and `/hg nearby untrack NAME`. Use `target` for a selected player. Include the realm or select the journal entry for namesakes. Track up to 20 players. Open the list with `/hg nearby tracked`.

A tracked enemy has a named map pin, including for reports from other zones. The journal keeps the latest report. **Tracked enemy** alerts give a location, sound and center-screen message at most every two minutes per zone. Use Nearby’s alert settings or `/hg nearby tracking on|off`. Muted enemies stay quiet.

**Watch for tracked enemies with every Highground user** is on by default where supported. Everyone in the realm and faction channel can see whom you track. Requests go out in short batches so long names fit. Replies include the zone, sub-zone and an approximate square about 5% of the zone wide. Use `/hg nearby watch off` to stop requests and replies. This feature is unavailable on Cataclysm.

## Map marks and World PvP calls

Alt+right-click a zone map to mark the spot you clicked. Choose **Enemies here** (10 minutes), **Ganker** (15 minutes) or **Help needed** (5 minutes). To mark where you stand, use `/hg nearby mark enemies|ganker|help`, the **Mark the map** action under Nearby → Commands or the **Mark enemies at my position** key binding.

- Try this in the Nearby guide, `/hg nearby test` or the Nearby bounty sample. **PREVIEW** marks stay on your screen. Clear them without touching your live marks. Ending the sample discards them.
- In play you can have five marks at once. A sixth replaces your oldest. Nearby combines close marks of the same kind into one pin with a count. Hover for the source, age and time left.
- Your group and guild receive marks through your sighting settings. **Share map marks with every Highground user** (`/hg nearby marks world on|off`) is opt-in and shares the marked spot. Live marks repeat every two minutes for late arrivals. Repeats pause in instances, previews and chat lockdown.
- **Clear my marks** in the menu or `/hg nearby mark clear` clears your marks immediately. Highground sends removals to the channels that accepted them while sharing is enabled. If a player misses the removal, the mark expires on its original timer.
- Turn marks off with `/hg nearby marks off`. Hiding **World map sightings** hides pins while allowing you to keep sharing marks and receiving alerts.

**World PvP calls** (`/hg nearby calls on|off`) alert you to new marks in your zone. They also announce a known ganker spotted by your group or guild (three kills against you by default) or a nearby raid (eight enemies close together in the last minute by default). Those ganker and raid alerts have a five-minute cooldown.

## World activity and heat

Select **Open world activity** on Nearby’s overview or use `/hg activity`. The most recently active zones come first. Select a zone for its enemy count, classes, guilds, marks, kills and rewards, then choose **Show on map**. Try **World activity** on Nearby’s Previews page or `/hg activity test` to explore sample zones.

**Share kills and deaths** (`/hg nearby feed on|off`) starts on. It shares your kills of enemy players and deaths to them, including your position, with your group and guild. Their reports stay in activity for 30 minutes. With realm sharing, a coarse square also goes to that channel. Realm reports feed the heatmap.

**Enemy heatmap** is on by default under **World map sightings**. It shows the last hour on zone, continent and world maps. Each enemy counts once at their latest spot. Newer data weighs more. Cells about 100 yards wide on the zone map get finer as you zoom. The area also reflects the uncertainty of the source. Enemy groups gathering within about 150 yards stand out.

Look for your faction’s color where your side killed more enemies. A badge shows the leading crest or crossed swords for a tie, with your kills first. Hover for the count, score and last sighting. The preview shows examples of all three outcomes.

Only cells with kills appear by default. **Show all activity** (`/hg nearby heat all on|off`) adds cells with sightings alone. Both views use the same history. Turning off the heatmap or **World map sightings** discards that history.

## Enemy journal

Use **History** even when the list is empty, or open `/hg journal`. Search by name, class, guild, area or note. **All**, **Tracked** and **Bounty** filter the results. **Clear search** restores the list. **Previous** and **Next** select a visible entry.

- Write a private note, track an enemy, start a [bounty](user-guide.md#bounties) or mute their Nearby, stealth and bounty sighting alerts. Muting preserves history.
- The journal keeps up to 1,000 enemies, most recently seen first. The longest unseen eligible entry makes room. Active bounty targets and tracked enemies are protected from eviction, deletion and `/hg nearby forget`. Stop tracking or wait for the bounty to end first.
- **Undo delete** restores the last removed entry while preserving any newer encounter. `/hg nearby forget` clears eligible records for the current character, faction and realm or Forever ruleset. Older records with an uncertain owner or ruleset remain hidden in saved data.

Hover details and the open profile show encounter counts, kills and deaths. Cataclysm counts killing blows from the combat log. Retail and WoW Forever can count your own or your pet’s killing blows on enemies in sightings or history, and honor messages naming a unique victim. A killing blow and its honor message count once. Highground uses the full realm or Forever surname where available, and ignores an extra realm in Forever messages. Generic honor gains and ambiguous names add no kills. A death counts on these clients when the recap identifies the enemy.
