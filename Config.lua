-- Buff Master: all tunable numbers live here.
local _, ns = ...
ns = ns or {}

ns.Config = {
    -- Rank XP per counted buff, by target tier.
    xp = {
        stranger = 10, -- not in your group
        guild    = 6,  -- guild member, not in your group
        party    = 5,  -- group member, out in the world
        instance = 2,  -- group member, inside a dungeon / raid / battleground
    },

    -- Ranks, lowest first. `xp` is the total needed to reach that rank.
    ranks = {
        { name = "Unranked", xp = 0 },
        { name = "Bronze",   xp = 100 },
        { name = "Silver",   xp = 1000 },
        { name = "Gold",     xp = 5000 },
        { name = "Platinum", xp = 15000 },
        { name = "Diamond",  xp = 40000 },
    },

    -- Chronicle milestones (purple trophy lines in the stats book).
    -- Buffs given of one kind ("Blessed 100 people with [icon]"):
    givenMilestones = { 50, 100, 250, 500, 1000, 2500, 5000, 10000 },
    -- All buffs given together:
    givenTotalMilestones = { 250, 500, 1000, 2500, 5000, 10000, 25000 },

    -- Defaults for player settings (saved account-wide in BuffMasterDB.settings).
    defaults = {
        -- What to do with a refresh that lands while the buff still has plenty of time left:
        --   "noxp"   = count in raw stats, no rank XP (default)
        --   "full"   = count and earn XP anyway
        --   "ignore" = don't record it at all
        spamMode = "noxp",
        -- Print a chat line for each buff (milestones always print).
        chatLog = false,
        -- Show a "X buffed you [Thank]" toast when another player buffs you.
        thankToasts = true,
        -- Suggest a buff when you target a friendly player.
        suggest = true,
    },

    -- How a cast counts (Given page: "How they landed"), in seconds. Fresh, on
    -- time and upgrade earn full XP; early earns the share of the buff that was
    -- used up; spam and wasted earn nothing.
    outcome = {
        onTime = 300,    -- refreshing with this much time left or less is "on time"
        onTimeMax = 0.5, -- ...but never more than this fraction of the buff (5 min blessings)
        spam = 60,       -- recast within this long of the last application
    },

    -- Each class's buffs and the level they unlock at (Summary page). The level
    -- is only a fallback for when the game doesn't give one. `item` buffs come
    -- from an item, not the spellbook, so the level alone decides.
    classBuffs = {
        PALADIN = { { "might", 4 }, { "wisdom", 14 }, { "kings", 20 }, { "salvation", 26 },
                    { "sanctuary", 30 }, { "light", 40 } },
        PRIEST  = { { "fortitude", 1 }, { "spirit", 30 }, { "shadowprot", 30 } },
        MAGE    = { { "intellect", 1 }, { "dampen", 12 }, { "amplify", 18 } },
        DRUID   = { { "wild", 1 }, { "thorns", 6 } },
        WARLOCK = { { "breath", 16 }, { "soulstone", 18, item = true } },
    },

    historySize = 200,

    -- Mana tracker: "that's about N <potion>" for fun. A Major Mana Potion
    -- restores 1350-2250 mana, so ~1800 on average.
    manaPotion = { name = "Major Mana Potions", mana = 1800 },

    -- Mana tiers (the thin blue bar). `xp` = total mana spent on others to reach it.
    manaRanks = {
        { name = "Mana Sipper",           xp = 0 },
        { name = "Mana Spender",          xp = 5000 },
        { name = "Mana Consumer",         xp = 25000 },
        { name = "Mana Guzzler",          xp = 75000 },
        { name = "Mana Devourer",         xp = 200000 },
        { name = "Mana Furnace",          xp = 500000 },
        { name = "Arcane Philanthropist", xp = 1000000 },
        { name = "Bottomless Well",       xp = 2500000 },
    },

    -- Thanks: bonus XP when someone you buffed thanks you (Thank button or /thank),
    -- at most once per player per day. Thanks only count within `thanksWindow`
    -- seconds of your buff on them.
    thanksBonus = 5,
    thanksWindow = 600,

    -- The Thank button does /thank plus one random emote from this list.
    -- Emote tokens: WAVE, HUG, BOW, CHEER, SMILE, SALUTE, KISS, FLEX, DANCE, ...
    -- Empty the list ( {} ) for just /thank.
    thankEmotes = { "WAVE", "HUG", "BOW", "CHEER", "SMILE", "SALUTE" },

    -- Reply buttons on the "Thank you!" toast (up to 3), emoted at whoever thanked you.
    thankReplyEmotes = { "HUG", "SMILE", "WAVE" },

    -- Buffs you RECEIVE: milestones (per player, per buff and per player overall)
    -- that add [Whisper] / [Say] buttons to the toast. Nothing is sent unless you click.
    receivedMilestones = { 10, 25, 50, 100, 250, 500, 1000 },
    -- %s = their name, %s = ordinal ("100th"), %s = buff name.
    milestoneWhisper = "%s, that's the %s time you've buffed me with %s! Thank you!",
    milestoneSay     = "%s just buffed me with %s for the %s time!",
    -- Overall (any buff): %s = name, %d = count.
    milestoneWhisperTotal = "%s, you've buffed me %d times now! Thank you!",
    milestoneSayTotal     = "%s has buffed me %d times now!",

    -- Bonus XP for giving a target a blessing they lack while they already carry
    -- another paladin's (e.g. Might on a warrior who already has Kings).
    smartBonus = 2,

    -- Poor fits ("Inefficient"): effect -> target class -> better effects. Earns half XP (and no
    -- smart bonus) if the target lacks one of the better buffs and you know it.
    poorFit = {
        might = {
            MAGE    = { "wisdom", "kings" },
            PRIEST  = { "wisdom", "kings" },
            WARLOCK = { "wisdom", "kings" },
        },
    },
    poorFitXP = 0.5,

    -- Buff levels: each buff effect levels up on its own with the XP it earns.
    -- Level n -> n+1 needs buffLevelBase * n XP (50, 100, 150, ...).
    buffLevelBase = 50,

    -- Classes with no mana. Mana-only buffs on them are "misfits": no XP.
    noManaClasses = { WARRIOR = true, ROGUE = true, DEATHKNIGHT = true },

    -- Buff suggestions when you target a friendly player.
    -- Effects you don't know, or the target already has, are skipped.
    suggest = {
        -- Paladin: one blessing per target, so the FIRST missing effect wins.
        -- A role ("TANK", "HEALER") overrides the class list. Druids in bear form
        -- count as TANK, in cat form use the ROGUE list.
        blessing = {
            TANK    = { "kings", "might", "sanctuary", "light" },   -- never Salvation on a tank
            HEALER  = { "wisdom", "kings", "salvation", "light" },
            WARRIOR = { "might", "kings", "light", "salvation" },
            ROGUE   = { "might", "kings", "salvation", "light" },
            HUNTER  = { "kings", "wisdom", "salvation", "might" },  -- Kings = Agility; Might doesn't help ranged in Classic
            MAGE    = { "wisdom", "kings", "salvation" },
            WARLOCK = { "wisdom", "kings", "salvation" },
            PRIEST  = { "wisdom", "kings", "salvation" },
            DRUID   = { "kings", "wisdom", "might", "salvation" },
            SHAMAN  = { "kings", "wisdom", "might", "salvation" },
            PALADIN = { "kings", "wisdom", "might", "salvation" },
        },
        -- Buffs that stack: suggested in this order. `classes` / `roles` limit who
        -- gets it; `swim` only while you're swimming. Mana-only buffs are skipped on
        -- classes without mana automatically.
        stacking = {
            { effect = "fortitude" },
            { effect = "wild" },
            { effect = "intellect" },
            { effect = "spirit" },
            { effect = "thorns", classes = { WARRIOR = true }, roles = { TANK = true } },
            { effect = "breath", swim = true },
            -- Shadow Protection, Amplify / Dampen Magic: situational, not suggested.
        },
    },

    -- Stats tome: fonts. The "hand" font (sentences, captions) is a bundled
    -- font file. Until you add one, the game's normal font is used. To use
    -- IM Fell English, put the .ttf files in BuffMaster\media\fonts\ and set:
    --   hand       = "Interface\\AddOns\\BuffMaster\\media\\fonts\\IMFellEnglish-Regular.ttf",
    --   handItalic = "Interface\\AddOns\\BuffMaster\\media\\fonts\\IMFellEnglish-Italic.ttf",
    -- New font files need a full game restart, not just /reload.
    tome = {
        hand = nil,
        handItalic = nil,
        -- Size of the whole book (text included). 1 = the original design size.
        scale = 1.15,
    },

    -- Stats tome: fun one-liners ("delight strips"). Each shows only when its
    -- condition is met. `min` is the threshold for the number the line is about.
    delights = {
        given_time   = { min = 3600, text = "All told, %s of blessings. %s" },
        given_wasted = { min = 1,    text = "%s mana wasted. That's %s, poured on the ground." },
        recv_patron  = { min = 3600, text = "%s alone has kept you buffed for %d hours. Perhaps a thank-you is in order." },
        -- Top received buff turned into hours. %d = count, %d = hours. Effects
        -- without a line here get no strip.
        recv_effect  = { min = 10, text = {
            fortitude = "%d Fortitudes means %d hours of extra stamina. You have been very hard to kill.",
            wild      = "%d Marks of the Wild means %d hours well armoured against the world.",
            intellect = "%d Arcane Intellects means %d hours with a deeper well of mana.",
            spirit    = "%d Divine Spirits means %d hours of quicker mana between fights.",
            kings     = "%d Blessings of Kings means %d hours of being a little better at everything.",
            might     = "%d Blessings of Might means %d hours of hitting harder.",
            wisdom    = "%d Blessings of Wisdom means %d hours of mana that refills itself.",
        } },
        class_rogue  = { class = "ROGUE", minGiven = 10, maxRate = 0.1,
                         text = "Rogues have taken %d of your blessings and thanked you %s. They are, after all, rogues." },
        -- Fallback when the least grateful class isn't rogues (or rogues behave).
        class_least  = { text = "%s have taken %d of your blessings and thanked you %s." },
    },

    -- Tracked buffs. `ids` is any rank of the spell; matching is by spell name,
    -- so all ranks count.
    -- `family`  : buffs that overwrite each other ON ONE TARGET FROM YOU. A paladin
    --             has one blessing per target; Amplify / Dampen Magic replace each
    --             other. Stacking buffs (Mark of the Wild + Thorns) use separate
    --             families and both earn XP.
    -- `effect`  : buffs that are the same effect (Blessing / Greater Blessing of Kings).
    --             Casting an effect the target already has from someone else is a
    --             "duplicate" (no XP). Buff levels are tracked per effect.
    --             Defaults to `family`.
    -- `label`   : short name for the buff level list.
    -- `duration`: seconds, used when the target's buffs can't be read. Verify in-game.
    -- `name`    : English fallback if the client can't look the ID up.
    -- `group`   : "all" = hits every group member, "class" = every member of the target's class.
    -- `manaOnly`: no use to classes without mana (see noManaClasses).
    -- `swim`    : also counts a "water rescue" if you were swimming when you cast it.
    -- `levelBase`: overrides buffLevelBase for this buff's levels (lower = levels faster).
    buffs = {
        -- Paladin
        { family = "blessing", effect = "kings",     label = "Kings",      ids = { 20217 }, duration = 300, name = "Blessing of Kings" },
        { family = "blessing", effect = "kings",     label = "Kings",      ids = { 25898 }, duration = 900, group = "class", name = "Greater Blessing of Kings" },
        { family = "blessing", effect = "might",     label = "Might",      ids = { 19740 }, duration = 300, name = "Blessing of Might" },
        { family = "blessing", effect = "might",     label = "Might",      ids = { 25782 }, duration = 900, group = "class", name = "Greater Blessing of Might" },
        { family = "blessing", effect = "wisdom",    label = "Wisdom",     ids = { 19742 }, duration = 300, manaOnly = true, name = "Blessing of Wisdom" },
        { family = "blessing", effect = "wisdom",    label = "Wisdom",     ids = { 25894 }, duration = 900, group = "class", manaOnly = true, name = "Greater Blessing of Wisdom" },
        { family = "blessing", effect = "salvation", label = "Salvation",  ids = { 1038 },  duration = 300, name = "Blessing of Salvation" },
        { family = "blessing", effect = "salvation", label = "Salvation",  ids = { 25895 }, duration = 900, group = "class", name = "Greater Blessing of Salvation" },
        { family = "blessing", effect = "light",     label = "Light",      ids = { 19977 }, duration = 300, name = "Blessing of Light" },
        { family = "blessing", effect = "light",     label = "Light",      ids = { 25890 }, duration = 900, group = "class", name = "Greater Blessing of Light" },
        { family = "blessing", effect = "sanctuary", label = "Sanctuary",  ids = { 20911 }, duration = 300, name = "Blessing of Sanctuary" },
        { family = "blessing", effect = "sanctuary", label = "Sanctuary",  ids = { 25899 }, duration = 900, group = "class", name = "Greater Blessing of Sanctuary" },

        -- Priest
        { family = "fortitude",  label = "Fortitude",   ids = { 1243 },  duration = 1800, name = "Power Word: Fortitude" },
        { family = "fortitude",  label = "Fortitude",   ids = { 21562 }, duration = 3600, group = "all", name = "Prayer of Fortitude" },
        { family = "spirit",     label = "Spirit",      ids = { 14752 }, duration = 1800, name = "Divine Spirit" },
        { family = "spirit",     label = "Spirit",      ids = { 27681 }, duration = 3600, group = "all", name = "Prayer of Spirit" },
        { family = "shadowprot", label = "Shadow Prot", ids = { 976 },   duration = 600,  name = "Shadow Protection" },
        { family = "shadowprot", label = "Shadow Prot", ids = { 27683 }, duration = 1200, group = "all", name = "Prayer of Shadow Protection" },

        -- Mage
        { family = "intellect", label = "Intellect", ids = { 1459 },  duration = 1800, manaOnly = true, name = "Arcane Intellect" },
        { family = "intellect", label = "Intellect", ids = { 23028 }, duration = 3600, group = "all", manaOnly = true, name = "Arcane Brilliance" },
        { family = "magic", effect = "amplify", label = "Amplify Magic", ids = { 1008 }, duration = 600, name = "Amplify Magic" },
        { family = "magic", effect = "dampen",  label = "Dampen Magic",  ids = { 604 },  duration = 600, name = "Dampen Magic" },

        -- Druid
        { family = "wild",   label = "Mark of the Wild", ids = { 1126 },  duration = 1800, name = "Mark of the Wild" },
        { family = "wild",   label = "Mark of the Wild", ids = { 21849 }, duration = 3600, group = "all", name = "Gift of the Wild" },
        { family = "thorns", label = "Thorns",           ids = { 467 },   duration = 600,  name = "Thorns" },

        -- Warlock
        { family = "breath", label = "Unending Breath", ids = { 5697 }, duration = 600, swim = true, name = "Unending Breath" },
        -- Soulstone: used from the item, which casts "Soulstone Resurrection" on the target.
        -- 30 min cooldown, so it levels 5x faster than other buffs.
        { family = "soulstone", label = "Soulstone", ids = { 20707, 20762, 20763, 20764, 20765 },
          duration = 1800, levelBase = 10, name = "Soulstone Resurrection" },
    },
}
