# Battleground coverage

[Documentation](README.md) · [Highground overview](../README.md)

## Supported battlegrounds and remaining work

The registry covers all eight standard Cataclysm battlegrounds, fifteen Retail battlegrounds including Slayer's Rise, and WoW Forever's four: Warsong Gulch, Arathi Basin, Alterac Valley and Darkspear Islands. Forever's entries are its own: classic map positions, 300-second Alterac Valley captures, named start graveyards and one shared resurrection clock. Registration does not imply a complete objective simulation.

| Battlegrounds | Implemented scope | Remaining limits |
| --- | --- | --- |
| Warsong Gulch, Twin Peaks | Carrier state, configured flag stacks, observed resurrection waves, localized announcements, flag respawn countdown after a capture (WoW Forever 11 s, Cata 23 s, otherwise learned) with pins at both flag rooms on WoW Forever and Cata | Unseen mid-match stack start stays unknown; custom server message formats need verification; Retail and Twin Peaks show no countdown until one respawn has been seen |
| Arathi Basin, Battle for Gilneas, Deepwind Gorge | Node captures, graveyard availability, standard resource trends; scores from the classic scoreboard text or the modern double score bar (Retail, WoW Forever) | Blitz AB/Deepwind show observed ownership/reset phases; long-term victory prediction is disabled while bases cycle. WoW Forever's Arathi Basin starts from classic point rates; other WoW Forever maps have no seeded score rates, so the prediction appears once a few steady score ticks at a base count are learned, then from the start of later matches |
| Eye of the Storm | Carrier, four towers, normal/rated capture variants, resource trends | Future flag deliveries cannot be predicted |
| Darkspear Islands (WoW Forever) | Flag carrier, four base graveyards with 60-second captures, 30-second resurrection waves, base callouts and resource trends; base ownership from the map icons recorded in live matches, on any client language; named Horde and Alliance start graveyards | Horde-owned Shipwreck Cove icon (148) is inferred, not observed; start graveyard spots are estimated from the world map; the flag respawn time is unpublished, so its countdown appears only after one capture-to-"The flag has been reset." gap has been learned; future flag deliveries cannot be predicted |
| Temple of Kotmogu | Orb carriers and estimated stacks | No position-dependent victory model |
| Alterac Valley, Isle of Conquest, Slayer's Rise | Capture POIs, observed resurrection waves, visible objective widgets and announcements | No complete gate, vehicle, boss or reinforcement victory model |
| Silvershard Mines, Deephaul Ravine | Resurrection waves (both fixed Silvershard graveyards), carrier tokens, visible cart landmarks/control and delivery announcements | No enemy map positions in Silvershard (no coordinates or named areas); no inferred cart arrival or crystal respawn timer |
| Seething Shore | Enemy observations and resurrection waves | Azerite spawn/collection mechanics |
| Strand of the Ancients | Observed graveyards, visible round/gate/relic status and announcements | No inferred vehicle cooldown or gate destruction timing |
| Ashran, Wintergrasp | Retail registry, resurrection waves, visible event/siege/round status and announcements | No prediction for hidden events; Cata outdoor Wintergrasp is not implemented |

Each battleground has a file under [features/battlegrounds/config/battlegrounds/](../features/battlegrounds/config/battlegrounds/) that declares client support, implemented scope and rule provenance. Highground loads these through `features/battlegrounds/`. See [editing battleground rules](battleground-rules.md) for fields and override precedence.

## Enemy roster

Your own scoreboard row tells Highground which side you are on, including in cross-faction matches. Until it arrives, Highground looks for a clear majority with at least two matching group members, then tries the game's battleground faction. A corrected team clears targets from the previous list.

A one-team scoreboard tab keeps the existing list. With both teams visible but some rows still loading, new opponents can appear immediately. A missing row keeps its last known details for up to 10 seconds of partial updates. A full update removes departed opponents immediately. Protected click bindings wait until combat ends.

Use **Help and commands → Show errors in chat** (`/hg err`) for roster status, or **Inspect target in chat** (`/hg probe`) to check scoreboard availability and team counts.

## Class and targeting coverage

Class tables cover 13 Retail classes, the 9 WoW Forever classes and 10 Cata classes. Spec-specific range overrides handle melee/ranged hybrids. Cata's explicit class-ID list includes Druid ID 11 despite the missing Monk ID 10. These profiles are targeting heuristics: only Retail Frost DK has hand-authored matchup adjustments. Talent and glyph cooldown changes are not modelled.

Cata resolves readable scoreboard spec names to its 30 talent-tree profiles. When specialization enumeration is unavailable, it uses a bundled Cata catalog, including Combat Rogue and the single Feral Combat tree. Client-provided localized names take precedence; the bundled fallback names are English. Your own Cata spec is resolved by selected talent tree, or points spent when the primary tree is unavailable. On WoW Forever, whose specialization index always names the first tree, it is the tree with the most points spent; with none spent there is no spec. Empty or unrecognized scoreboard names do not establish a live spec.

When live spec data is unavailable, [personal buffs and learned mana samples](observations.md#estimated-specs-cata) can provide a labeled estimate. These clues do not identify every spec, and similar mana pools remain inconclusive.

Retail uses only readable observations for decisions; historical specs and active aura categories are not equivalent to live spec identification or enemy cooldown tracking. Generic Retail crowd control is displayed without assuming it breaks on damage. WoW Forever refuses addons enemy auras in a match, so its scoring has no defensive, spent or burst values and no GO window; those settings and multipliers are hidden there, as are the orb values (it has no Temple of Kotmogu). Cata tracks observed cooldown casts; additional recipients of an existing area aura do not restart the cooldown.

## Observation limits

Map positions can be exact, estimated or unknown, and resurrection clocks depend on observed events. The objective overview distinguishes recent sightings from unknown enemy positions, and sorts contested friendly bases by urgency. Visible status is copied from client widgets and landmarks; unavailable state remains absent.

Recorded flag, orb and node formats cover English, German, Spanish, French, Korean, Russian, Simplified Chinese and Traditional Chinese. Local node names come from map observations. Unsupported languages, custom server messages and English-only fallback landmark aliases still need fixtures. See [observations and timers](observations.md) for position quality, shared intel, wave timing and the Cata Warsong/Twin Peaks/Gilneas graveyard rules.

For validation requirements and useful fixtures to collect, see [development](development.md#validation).
