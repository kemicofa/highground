# Sharing a bounty

[User guide](user-guide.md#bounties) · [Commands](commands.md#bounties) · [Data scopes](data-scopes.md)

## Choose what to share

1. Open **Bounties** with `/hg bounty`. Pick **My bounties**, **Guild & communities** or **Shared board**. In the middle view, select the guild or community first.
2. Open **View bounty → Share bounty**. Check the audience, target, amount per approved kill and note. A card can show rewards from several sources. The link only covers the selected audience.
3. Choose a format and press **Ctrl+C**. Paste it into a message, check the recipient and send it yourself.

| Format | What gets selected |
| --- | --- |
| **Link** | A `highground://bounty/` link for Highground’s import window. This is the default. **Select link to copy** returns to it. |
| **Full post** | A readable description with the reward terms, poster, realm or ruleset, note and the import link. |
| **Raw code** | The same snapshot as the link in a form you can paste directly into the addon. |

For example, you have a private 700g reward for Iron Fist, and a different player has posted a shared 100g reward. The card can show 800g. **Share bounty** from **Shared board** prepares the 100g reward and the other player’s note. Use **My bounties** for your private reward.

The audience determines what Highground includes. Anyone you send the text to can read it. Review notes and sighting information before sharing. If a pot changes while the window is open, Highground refreshes the selected format. Copy the updated text again. Previously sent links keep their old contents.

## Choose a reward by name

Open **Bounties → Commands → Export a bounty** or the same action in **Help and commands**. Enter the full player name or use `target`. Pick **Audience** and **Copy as**. The community list includes IDs to distinguish identical names.

| Example | Result |
| --- | --- |
| `/hg bounty export Iron Fist` | Automatic selection and a link. Highground checks your personal entry, then visible organization entries, then the shared board. |
| `/hg bounty export Iron Fist; private` | The private link. |
| `/hg bounty export Iron Fist; global; post` | The full shared post, even when you have a private note about this player. |
| `/hg bounty export target; guild; code` | The guild code for your current target. |
| `/hg bounty export target; club:42; link` | A link for community 42. Substitute the ID in the community list. |
| `/hg bounty export Iron Fist; post` | Automatic selection in full post format. |

The separators let names contain spaces. A requested audience must have an available reward. If the target has several rewards, choose an audience explicitly.

**Share in chat** prepares a short link for a private or group entry that fits. It goes at the end of your draft. You can also use `/hg bounty share NAME` for the default entry. Check the channel and recipient, then press Enter. If the bounty changes, reopen it to review the new terms. A compact chat link describes a single reward. Use the full import link to preserve a pot’s contributors.

## Import and review

Open **Import bounty** on the board or use `/hg bounty import`. Paste one link, complete post or code and choose **Review import**. Check the audience, target, poster, gold per kill, number of kills, preferred finishes, expiry and notes. Replacing a personal entry takes an explicit confirmation. A live reward you’ve already shared stays protected. Changed terms require a new review.

- A private or group import does not enroll you in a community, grant moderator approval or start advertising a bounty. To publish a private draft on an organization board, submit it separately for approval. Community exports copy the selected reward. Short chat links identify the source audience and older links import as private copies.
- A global import works while the creator is offline and enables receiving shared bounties. Publishing remains a separate choice. You can import another poster’s offer with an empty wallet. Funding checks still apply to your own rewards.
- An offline snapshot cannot prove identity or available funds. Highground waits for a verified update from the posting character. For sighting alerts, explicit imports count at their stated amount and network offers use funded totals.
- Pot codes (`HGB3`) preserve original reviewers, contributions and terms. Earlier `HGB2` codes still work. New snapshots can update unverified copies. They cannot roll back authenticated records, grant review authority or bypass the game, region, realm or ruleset and faction checks for shared offers.

## Optional Discord posts and proof

A shared reward already appears in game. **Discord channel** opens a separate window with the address of the matching board. Return to the sharing window for the bounty itself. Private and group exports have no global Discord action. Highground never uploads evidence or sends a post for you.

The [Highground Discord](https://discord.gg/xu3VsxRjca) has `#bounties-pve`, `#bounties-pvp`, `#bounties-rp` and `#bounties-rp-pvp` boards. For a global kill, open the matching `#bounty-proofs-*` channel from the poster. Use the pinned template for the original post, contribution ID, target, hunter, region, ruleset, kill number, time, location, preferred finish and screenshot or video.

Try **Share & import** in `/hg bounty guide exchange` to practice changing audience, copying a post and reviewing a sample. Tour codes work only in the tour.
