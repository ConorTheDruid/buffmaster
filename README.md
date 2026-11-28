# Buff Master

*Version 1.0.0 · World of Warcraft: Forever*

Buff strangers. Earn ranks. See who says thanks.

Buff Master keeps a record of the buffs you give other players. Every good buff earns XP toward your rank and levels up that buff, and it all goes into a stats book you can flip through. It also keeps track of who buffs you, and helps you thank them.

## Features

- **Ranks:** climb from Bronze to Silver, Gold, Platinum and Diamond.
- **Buff levels:** every buff levels up on its own. Its color goes from white to green, blue, purple and, at level 25, orange.
- **Stats book:** five tabs covering your deeds, buffs given, buffs received, the classes you serve, and how it all works.
- **Tracker:** a small movable window with your rank, XP and mana tier. Click it to show buff levels.
- **Buff suggestions:** target a friendly player to see a buff they're missing, and bind a key to cast it (out of combat).
- **Thanks:** when someone buffs you, a popup lets you thank them with one click. When someone thanks you, you get bonus XP and buttons to reply.
- **Mana tiers:** from Mana Sipper to Bottomless Well, by how much mana you spend on others.

## Tracked buffs

| Class | Buffs |
|---|---|
| Paladin | Blessings of Might, Wisdom, Kings, Salvation, Sanctuary and Light, with their Greater versions |
| Priest | Fortitude, Divine Spirit and Shadow Protection, with their Prayer versions |
| Mage | Arcane Intellect and Brilliance, Amplify Magic, Dampen Magic |
| Druid | Mark and Gift of the Wild, Thorns |
| Warlock | Unending Breath, Soulstone |

## How XP works

Your XP depends on who you buffed:

| Who | XP |
|---|---|
| Stranger | 10 |
| Guildmate (not in your group) | 6 |
| In a party | 5 |
| In a dungeon, raid or battleground group | 2 |

It also depends on how the buff landed:

| Outcome | When | XP |
|---|---|---|
| Fresh | They didn't have the buff | Full |
| On time | 5 minutes or less was left (for short buffs, half the duration or less) | Full |
| Upgrade | A higher rank replaced a lower one | Full |
| Early | More time than that was left, or you replaced one of your own blessings | Scaled: with 25% left, 75% of the XP, rounded down |
| Inefficient | You gave Might to a mage, priest or warlock who lacked Wisdom or Kings, and you could have cast it | Half |
| Spam | Recast within a minute | None |
| Wasted | A mana buff on a class with no mana, like Wisdom on a warrior | None |

- **Smart pick (+2):** give a different blessing to someone who already has another paladin's.
- **Thanks (+5):** they thank you within 10 minutes of your buff, once a day per player.
- Buffs that earn no XP stay out of your totals. They're counted separately.
- Buffs you cast on yourself earn no XP, but they're counted on the Received page.

### Ranks

| Rank | XP |
|---|---|
| Bronze | 100 |
| Silver | 1,000 |
| Gold | 5,000 |
| Platinum | 15,000 |
| Diamond | 40,000 |

## Installing

1. Download the add-on and unzip it.
2. Put the `BuffMaster` folder in `World of Warcraft\_forever_\Interface\AddOns`. The folder must be named exactly `BuffMaster`.
3. Restart the game.

## Using it

- **Right-click** the tracker to open the stats book.
- **Click** it to show or hide buff levels.
- **Shift-click** it to open settings.
- **Drag** it to move it.

### Commands

`/buffm` works in place of `/buffmaster`.

| Command | What it does |
|---|---|
| `/buffmaster` | Open the stats book |
| `/buffmaster settings` | Open settings |
| `/buffmaster ui` | Show or hide the tracker |
| `/buffmaster lock` | Lock or unlock the tracker's position |
| `/buffmaster uireset` | Move the tracker back to the middle |
| `/buffmaster suggest on\|off` | Buff suggestions for your target |
| `/buffmaster bind <key>` | Set the key that casts the suggested buff |
| `/buffmaster unbind` | Remove that key |
| `/buffmaster thankback` | Thank whoever buffed you last (handy in a macro) |
| `/buffmaster thanks` | Who thanks you, by class |
| `/buffmaster received` | Who buffs you most |
| `/buffmaster toasts on\|off` | "X buffed you" popups |
| `/buffmaster chat on\|off` | A chat line for each buff you give |
| `/buffmaster spam noxp\|full\|ignore` | How spam casts are treated |
| `/buffmaster history [n]` | Recent buffs, in chat |
| `/buffmaster print` | Stats, in chat |
| `/buffmaster reset confirm` | Wipe this character's stats |
| `/buffmaster status` | Diagnostics |

## Good to know

- **It never casts for you.** The suggestion key casts only when you press it.
- **It never chats on its own.** Thanks, emotes, whispers and says are sent only when you click a button or use the command. Thanking someone also sends them a hidden add-on message, so their Buff Master (if they run it) knows.
- **Stats are per character** and stay on your computer. Settings are shared by all your characters.
- **Combat can hide buffs.** The game sometimes won't let add-ons read another player's buffs. Buff Master then goes by your own last cast.
- **Deaths look like cancels.** If your buff disappears early, recasting it counts as Early, because the game doesn't say why it went away.
- **Tuning:** XP values, thresholds and rules are all in `Config.lua`.
