# Saved data

[Documentation](README.md) · [Development](development.md) · [Data scopes](data-scopes.md)

SavedVariables can hold anything after a bad import, a manual edit or a different release. Loading must repair or skip damaged values instead of failing, and every persisted collection needs a size cap or age limit plus a test with damaged input.

## Helpers

`ns.Saved` ([libs/core/Saved.lua](../../../libs/HighgroundKit/core/Saved.lua), loaded after `Util.lua` in every host) repairs shapes that a bad import, a manual edit or another release can leave behind. Reads never create saved data.

| Helper | Use |
| --- | --- |
| `Saved.Table(parent, key)` | `parent[key]` as a table, replacing a missing or wrong-typed value |
| `Saved.Defaults(db, defaults)` | Fill missing or wrong-typed fields; keep values of the right type; default tables merge recursively and are always copied, never aliased |
| `Saved.Check(db, schema)` | Clear fields that do not match a rule (`"number"`, `"boolean"`, `"string"`, `"table"` or `{ type = "number", min, max }`; NaN and infinity count as damaged) so defaults apply again |
| `Saved.Copy(value)` | Copy plain data up to 16 table levels deep. Skip functions, userdata and links to ancestors. Shared subtables get independent copies. |
| `Saved.Count(map)`, `Saved.Room(map, limit)` | Size checks for bounded collections |
| `Saved.Migrate(db, field, version, fn)` | Run an idempotent upgrade once; a missing or damaged marker counts as version 1, newer data is not downgraded |
| `Saved.Version(value)` | Return a positive integer version or nil for a damaged marker, including fractions and non-finite numbers. |

## Settings recovery

Login checks window anchors and offsets before placing panels. An unseeded character can still inherit a valid older account position. Later logins fall back to the default position if the character's copy is damaged. Valid alert channels, spell tracking and burst choices survive alongside damaged entries.

Legacy profiles and size layouts are checked before use. A damaged layout falls back to the character's base settings without replacing other sizes. Battleground exports need a valid 10v10 snapshot and valid data for every included size. Missing sizes in older exports inherit 10v10. A failed copy leaves live settings and active previews alone.

## Early scoped writes

`Scope.Store` and `Scope.Saved` ([libs/core/Scope.lua](../../../libs/HighgroundKit/core/Scope.lua)) need the saved table, the character and the realm or ruleset. Until all are known, writes wait in a pending store; the first resolved store of the same kind takes them over. Newer pending values win, tables merge, and list entries join the newest end of their list: the front for `Scope.NEWEST_FIRST` lists (macro backups, match history, bounty claims and kills), the end otherwise. Add a newest-first store's name there.

## Bounty recovery

Before guild sync or funding runs, [Recovery.lua](../../../libs/HighgroundKit/bounty/Recovery.lua) checks shared boards and the current character, faction and organization stores. A change of scope checks the newly opened local lists. Unreadable records are set aside under `bountyRecovery` in the affected save or scope. The first damaged value for each collection and key is retained separately from the active rows. Optional history, evidence, sighting and funding problems can be isolated without discarding the underlying reward. Valid rows after a gap in a list retain their order.

The login notice means some data could not be used. Check **Claims & payments** and **Gold & settings** before posting. Unreadable rows are excluded from totals and cannot establish a payment. Back up the saved files before attempting a manual repair. A damaged counter resumes after existing offer, claim and suggestion IDs. Newer unsupported shared versions stay untouched.

## Bounded stores

Battleground upgrade markers use `Saved.Migrate`. Learned revive lags (`scoped.rules[…].reviveLag`) keep the last nine samples, each 0-3 seconds. Remembered enemy specs keep the 4,000 most recently seen names from the last 120 days, pruned once per match (`Core.PruneHistory`); spec tags and team healer marks, hand-set ones included, follow the same limits, healer marks also once after login. Max mana and health per class and spec name (`fingerprints["CLASS/Spec"]`) were saved but never read: `fingerprintsVersion` 2 removes them, and the mana model's `cata/CLASS/tree` samples stay. Shared contributions awaiting a decision have a 90-day grace period after expiry (`Public.CONTRACT_GRACE`). Approved claims keep their offers and reservations until payment. Each character refreshes its account gold snapshot on login, with separate reservations for approved payments and unfilled guild or community slots. Other realm and faction boards are pruned once per session (`Public.PruneOtherScopes`). Match history keeps 100 matches per character and moves their timelines to a [load-on-demand archive](#match-history-archive).

## Match history archive

Match history keeps each character's 100 latest matches (`scoped.character[…].matches`, newest first) with the map, result, duration, stats and spec. A match's objective events (`events`, `{ at, text }`) wait in `HighgroundDB` until the bundled load-on-demand addon `HighgroundMatchData` takes them; an archived summary keeps only its event count (`archived`). The archive, `HighgroundMatchArchiveDB`, uses the same character keys: `scoped.character[<key>].timelines[<match id>] = { started, events }` ([MatchArchive.lua](../../../libs/HighgroundKit/pvp/MatchArchive.lua)).

WoW reads an addon's SavedVariables only when it loads and leaves an unloaded addon's file untouched, so archived timelines cost no memory until one is needed. The archive loads when:

- match history's detail view or **Full timeline** shows an archived match (waiting timelines and the guide's samples need no archive);
- after a loading screen outside instances, 20 of the current character's timelines wait; in combat it waits for combat to end.

On load, every character's waiting timelines move into the archive. Subsequent matches go there when they finish. Summaries stay in `HighgroundDB`. Match IDs are local to a character. A previous name-based timeline can follow its summary to a GUID key when the old character name, scope and match start agree. Unrelated timelines with the same match ID stay separate. Loading discards orphaned timelines and unreadable rows, joins gaps in numeric order and updates event counts. After a reload, a resumed match can continue recording after a damaged event. The 100-match limit also removes the evicted timeline from a loaded archive.

| Limit | Value | Why |
| --- | --- | --- |
| Matches per character | 100 | Unchanged; a summary is about 0.75 KiB in the simulator |
| Events per match | 1,000; 200 without the archive | 22 recorded WoW Forever matches logged 1.4 to 6.6 events a minute (Darkspear Islands up to 6.6, Arathi Basin 3.2 to 4.8, Warsong Gulch about 2); a 27-minute Arathi Basin reached 130. 1,000 covers a 40-minute Alterac Valley at 25 a minute, or two hours at 8. The earliest events go first. |
| Waiting timelines | 20 per character | Then the archive loads at the next safe moment. 19 waiting timelines hold at most about as many events as a full history did before (100 × 200) |
| Archive total | 50,000 events | The oldest timelines (by start, any character) go first; summaries stay. About 800 matches of 60 events, or one character's 100 matches of 500; about 9 MiB of Lua memory while loaded (186 bytes per event in the simulator) |

Without the archive addon (a manual install without the folder, or disabled for the character), timelines stay in `HighgroundDB` with at most 200 events per match, as before. The detail view says when an archived timeline cannot be shown, or was dropped by the total cap; the summary remains.

## Errors and diagnostics

`Util.RecordError` keeps up to 64 distinct messages in `errors`. Further new failures increment `errorsDropped`. Repeats keep counting against the first trace, date and addon build. A new message still sets the panel notice even when the log is full. Loading ignores invalid counts, keeps usable older entries without build metadata and counts overflow from oversized logs once.

Use **Help and commands → Show errors in chat** (`/hg err`) for an alphabetical list, the dropped count and current health, aura, map and marker errors. Long messages are shortened only for display. **Clear recorded errors** (`/hg clearerr`) clears the error log, panel notice and those current error messages. Readability counters, diagnostic snapshots and recordings are retained.

## Battleground recordings

`/hg bg profiler start` ([core/Profiler.lua](../core/Profiler.lua), [core/ProfilerProbes.lua](../core/ProfilerProbes.lua)) keeps the newest three `bgProfiles` sessions, newest first. Each holds 4,000 event rows plus one final `end` row, 63 named stage timings plus the `other` group, and 30 errors. Further events increment `dropped`. Row text is limited to 300 bytes without splitting UTF-8 characters.

`bgProfilerOn` keeps the recorder armed across reloads. [ProfilerRecords.lua](../core/ProfilerRecords.lua) recovers rows after gaps in their numeric order and checks counters and timings before callbacks resume. An open session under four hours old can resume in the same battleground. An incompatible or stale open session closes as `lost`. A clock reset preserves elapsed time. The recorder installs its probes only while recording.

Rows are `<seconds since start> <kind> <text>`. From the repository root, `python3 scripts/bg_profile.py <SavedVariables/Highground.lua>` reports on the newest recording. It includes wave accuracy per graveyard (`(no graveyard)` for unplaced waves) and each assault captured, defended or taken over. Select an older recording with `--session 2` or all recordings with `--session 0`. Use `--timeline --kinds wave,me` for selected events or `--json` for the selected sessions.

The reader orders sessions, event rows and errors by their numeric keys, including entries after gaps. It skips invalid timings in the report and writes non-finite numbers as JSON `null`. It reads the saved file without running Lua or changing it. If the file is incomplete, the command returns an error. Wait for WoW to finish writing it before retrying.

| Kind | Recorded |
| --- | --- |
| `start`, `resume`, `end`, `map` | Session boundaries, instance, the resolved battleground and rules key, whether Highground tracks it |
| `chat` | Battleground (`A`/`H`/`N`), boss, monster and system lines; `=> English` when the translation tables matched a localized line. Lines whose text the game withholds (WoW Forever's chat lockdown) are only counted as `chat hidden` |
| `match` | Match state changes and the result |
| `me` | Your deaths: death events, the game's spirit-healer countdown, and on resurrection the error against that countdown (`healerErr`) and against Highground's clock (`gyErr`) |
| `wave` | Each resurrection wave Highground learns (`exact`, `guide`, `shared`, `cap`), with `err` = the wave minus the prediction it replaced and `kept=false` when it was not used (a late teammate report or a lower-ranked source); repeats within 1.5 s are the same wave |
| `gy`, `clock`, `advice` | Graveyard clock changes, period, downtime and shared-clock changes, and "die now" advice |
| `node`, `poi`, `widget`, `vignette`, `flag` | Base ownership and capture timers, raw map POIs and icons, widget text (numbers alone at most every 15 s), vignettes, flag carriers and respawn |
| `res`, `obj` | What the resurrection and objective windows show, on a change of rows and every 10 s |
| `comms`, `area`, `summary` | Chat lockdown and send blocks, your subzone, and a 30 s roster, timer-statistics, memory and frame-rate summary |
