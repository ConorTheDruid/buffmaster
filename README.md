# Buff Master

*Version 0.1.0*

A World of Warcraft: Forever add-on that tracks the buffs you give other players. Think of it as a log of small kindnesses, with ranks and badges that grow as you buff more people.

The idea came from playing a paladin: running past strangers and casting Kings, Might, or Wisdom on them is fun, and it would be nice to see that add up over time.

> **Platform note:** WoW Forever (released Nov 4, 2026) is built on the Classic line, so the Classic add-on API is assumed throughout. Verify the interface version for the `.toc` and confirm the API calls below in-game before relying on them.

---

## Core concept

- Every buff you cast on another player is logged.
- **Raw stats** count everything: total buffs given, totals per buff, and how many went to strangers versus group members.
- **Rank XP** is earned only for "real" buffs (see spam handling), and the amount depends on who you buffed and where.
- As XP accumulates you climb ranks such as Bronze, Silver, and Gold.

## What gets tracked

For each successful buff cast by the player on someone else:

- Spell (e.g. Blessing of Kings)
- Target name
- Target relationship: stranger, party/raid member, guild member
- Whether you were inside an instance (dungeon or raid)
- Whether it was a fresh apply or a refresh
- Timestamp
- Whether it earned XP

Self-buffs are excluded.

## XP tiers

Highest to lowest:

1. **Random stranger** (not in your group): most XP
2. **Party member out in the world** (questing together): middle XP
3. **Group member inside a dungeon or raid** (e.g. LFG): least XP

Open idea: guild members as their own tier, roughly level with "party in the world."

Exact XP values are still to be decided. Make them easy to tune in one place.

## Spam handling

Repeat buffs count. Spamming the same buff on the same person should not earn credit.

- **Fresh apply** (target had no buff of that type from you): always counts.
- **Refresh**: counts for XP only when the previous buff was near expiry. The proposed window is less than 20% of its duration remaining, so it scales across buffs of different lengths.
- The add-on remembers when you last cast each buff on each person, so it can work out the time left without querying the target.
- The combat log reports `SPELL_AURA_APPLIED` for fresh applies and `SPELL_AURA_REFRESH` for refreshes, which helps distinguish the two.

**Default behavior:** spam casts still go into the raw buff counter but earn **no rank XP**.

**Setting:** a player toggle controls how spam is treated. It's a just-for-fun add-on, so players choose what they want tracked.

## Detection (technical sketch)

- Listen to `COMBAT_LOG_EVENT_UNFILTERED` and filter to events where the source is the player and the target is another player.
- Use the destination flags (`COMBATLOG_OBJECT_AFFILIATION_MINE / PARTY / RAID / OUTSIDER`) and/or `UnitInParty` / `UnitInRaid` to classify the target.
- Use `IsInInstance()` to tell instance groups apart from world groups.
- Use `IsInGuild()` and guild roster checks for the guild tier.
- Keep a watchlist of tracked buff spell IDs, starting with the paladin blessings and extendable to other classes' buffs.
- Store everything in `SavedVariables` (per character, with an account-wide summary as an option).

## Ranks and badges

- Bronze, Silver, and Gold ranks driven by XP. Thresholds are still to be decided.
- Possible badges: first stranger buffed, 100 strangers buffed, all three blessings used, and so on.
- Rank-up moment: a toast pop-up with a sound ("Silver Buff Master unlocked!").

## Social features (add-on-to-add-on)

Players who both have the add-on can talk to each other through hidden add-on messages (`C_ChatInfo.SendAddonMessage` over PARTY, RAID, GUILD, or WHISPER).

- Show a player's Buff Master rank in their tooltip.
- Guild leaderboard.
- When you buff a stranger who also has the add-on, they get a small "Buffed by Conor, Gold Buff Master" pop-up.
- Respect throttling: keep messages small and infrequent.

## UI

The visual design will be worked out separately (Claude Design). Available building blocks:

- A movable main window with a stats summary
- A status bar for rank XP
- A scrolling list for buff history or per-spell breakdown
- Tooltips, icons (custom textures), and custom fonts
- Checkboxes and sliders for settings (spam toggle, refresh window)
- Fade, pop, and slide animations, plus sounds for toasts

Limits: no web content or network access (stats stay local apart from add-on messages), and the add-on can't automate casting.

## Prototype plan

1. A `.toc` file and a skeleton Lua file that loads, with a `/buffmaster` slash command.
2. Combat log listener that prints a line in chat when you buff someone, with the target's tier.
3. Saved counts (total, per spell, per tier) that persist across `/reload`.
4. Spam and refresh logic, plus the XP calculation.
5. A minimal window with counts, current rank, and an XP bar.
6. Settings, toasts, badges, and add-on messaging.

## Open questions

- XP values for each tier and the rank thresholds
- Whether guild members get their own tier
- Final refresh window (20% proposed)
- Which non-paladin buffs to support at launch
- Per-character versus account-wide stats
