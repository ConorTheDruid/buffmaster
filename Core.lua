-- Buff Master: event handling, saved data, slash commands.
local ADDON, ns = ...
local C, L = ns.Config, ns.Logic

local PREFIX = "|cff66ccff[Buff Master]|r "
local TIER_LABEL = {
    stranger = "stranger", guild = "guild member",
    party = "party (world)", instance = "group (instance)",
}

local playerGUID
local byName, byId = {}, {}   -- spell name / id -> buff def
local guildNames = {}         -- short name -> true
local debug = false

local f = CreateFrame("Frame")
f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("ADDON_ACTION_FORBIDDEN")
f:RegisterEvent("ADDON_ACTION_BLOCKED")
local lastBlocked = nil

local function Print(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg) end

---------------------------------------------------------------------------
-- Saved variables
---------------------------------------------------------------------------
local function InitDB()
    BuffMasterDB = BuffMasterDB or {}
    BuffMasterDB.settings = BuffMasterDB.settings or {}
    for k, v in pairs(C.defaults) do
        if BuffMasterDB.settings[k] == nil then BuffMasterDB.settings[k] = v end
    end
    -- One-time: per-buff chat lines became opt-in (toasts and the window cover them).
    if not BuffMasterDB.settings.chatLogOptIn then
        BuffMasterDB.settings.chatLog = false
        BuffMasterDB.settings.chatLogOptIn = true
    end

    local db = BuffMasterCharDB or {}
    BuffMasterCharDB = db
    db.version     = db.version or (next(db) == nil and 2 or 1)   -- new saves need no migration
    db.total       = db.total or 0         -- buffs that earned XP
    db.xp          = db.xp or 0
    db.counted     = db.counted or 0       -- buffs that earned XP
    db.spam        = db.spam or 0          -- recorded spam refreshes
    db.overwrites  = db.overwrites or 0    -- recorded early overwrites (e.g. Kings -> Wisdom)
    db.swimRescues = db.swimRescues or 0   -- swim buffs cast while you were swimming
    db.misfits     = db.misfits or 0       -- mana buffs given to classes without mana
    db.duplicates  = db.duplicates or 0    -- buffs the target already had from someone else
    db.smartPicks  = db.smartPicks or 0    -- different blessing than the one they had
    db.buffXP      = db.buffXP or {}       -- effect -> XP (buff levels)
    db.durations   = db.durations or {}    -- spell name -> real duration read from auras
    db.manaSpent   = db.manaSpent or 0     -- mana spent on buffs for other players
    db.manaWasted  = db.manaWasted or 0    -- ...the wasted part (no XP, or recast early)
    db.manaByEffect = db.manaByEffect or {} -- effect -> mana
    db.refreshes   = db.refreshes or 0     -- refreshes that earned XP ("renewed in time")
    db.bySpell     = db.bySpell or {}
    db.byTier      = db.byTier or {}
    db.byClass     = db.byClass or {}      -- class token ("PALADIN") -> count
    db.bySpellClass = db.bySpellClass or {} -- spell name -> class token -> count
    db.strangers   = db.strangers or {}    -- guid -> true (unique strangers)
    db.strangerCount = db.strangerCount or 0
    -- Everyone you've buffed. Only strangers were remembered at first.
    if not db.heroes then
        db.heroes, db.heroCount = {}, 0
        for guid in pairs(db.strangers) do
            db.heroes[guid] = true
            db.heroCount = db.heroCount + 1
        end
    end
    db.history     = db.history or {}
    db.milestones  = db.milestones or {}   -- newest first: { t, kind, n, effect, name }
    db.lastCast    = db.lastCast or {}     -- guid -> family -> { t, d, s }

    -- Drop expired lastCast entries so the table doesn't grow forever.
    local now = time()
    for guid, fams in pairs(db.lastCast) do
        for fam, rec in pairs(fams) do
            if now - rec.t > rec.d then fams[fam] = nil end
        end
        if next(fams) == nil then db.lastCast[guid] = nil end
    end
end

local function Settings() return BuffMasterDB.settings end

---------------------------------------------------------------------------
-- Spell watchlist
---------------------------------------------------------------------------
-- Spell ID -> name, trying every API this client might have.
local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, id)
        if ok and name then return name, "C_Spell.GetSpellName" end
    end
    if C_Spell and C_Spell.GetSpellInfo then
        local ok, info = pcall(C_Spell.GetSpellInfo, id)
        if ok and type(info) == "table" and info.name then return info.name, "C_Spell.GetSpellInfo" end
    end
    if GetSpellInfo then
        local ok, name = pcall(GetSpellInfo, id)
        if ok and name then return name, "GetSpellInfo" end
    end
    return nil
end

-- Spell ID -> icon texture.
local function SpellIcon(id)
    if C_Spell and C_Spell.GetSpellTexture then
        local ok, tex = pcall(C_Spell.GetSpellTexture, id)
        if ok and tex then return tex end
    end
    if GetSpellTexture then
        local ok, tex = pcall(GetSpellTexture, id)
        if ok and tex then return tex end
    end
    return nil
end

ns.SpellName, ns.SpellIcon = SpellName, SpellIcon
ns.LookupBuff = function(name, id) return (name and byName[name]) or (id and byId[id]) end

local watchCount, watchFallback, watchError = 0, 0, nil
local effectInfo = {}   -- effect -> { label, icon }, for the buff level list
ns.EffectInfo = effectInfo

local function BuildWatchlist()
    wipe(byName); wipe(byId)
    watchCount, watchFallback = 0, 0
    for _, def in ipairs(C.buffs) do
        for _, id in ipairs(def.ids) do
            byId[id] = def
            def.icon = def.icon or SpellIcon(id)
            local effect = def.effect or def.family
            local info = effectInfo[effect] or {}
            effectInfo[effect] = info
            info.label = info.label or def.label or def.name
            info.icon = info.icon or def.icon
            info.levelBase = info.levelBase or def.levelBase
            local name = SpellName(id)
            if name then
                byName[name] = def
                watchCount = watchCount + 1
            else
                watchFallback = watchFallback + 1
            end
            -- English fallback, so matching still works if the lookup fails.
            if def.name then byName[def.name] = def end
        end
    end
end

---------------------------------------------------------------------------
-- Target classification
---------------------------------------------------------------------------
local function RefreshGuild()
    wipe(guildNames)
    if not IsInGuild() then return end
    for i = 1, GetNumGuildMembers() do
        local full = GetGuildRosterInfo(i)
        if full then guildNames[Ambiguate(full, "none")] = true end
    end
end

local function TierFor(destName, inGroup)
    local inInstance, instanceType = IsInInstance()
    inInstance = inInstance and instanceType ~= "none"
    local shortName = Ambiguate(destName, "none")
    return L.Tier(inGroup and true or false, inInstance, guildNames[shortName] or false)
end

---------------------------------------------------------------------------
-- Recording
---------------------------------------------------------------------------
-- Chronicle milestones (stats book). kind: "given", "givenTotal", "got", "gotTotal".
local function AddMilestone(m)
    local list = BuffMasterCharDB.milestones
    m.t = m.t or time()
    table.insert(list, 1, m)
    while #list > 50 do table.remove(list) end
end
ns.AddMilestone = AddMilestone

local function InList(list, n)
    for _, v in ipairs(list or {}) do if v == n then return true end end
    return false
end

-- Buffs given of one effect, all ranks and group versions together.
local function GivenOfEffect(db, effect)
    local n = 0
    for spell, c in pairs(db.bySpell) do
        local def = byName[spell]
        if def and (def.effect or def.family) == effect then n = n + c end
    end
    return n
end

local function CheckRankUp(oldXP, newXP)
    local oldIdx = L.RankFor(oldXP, C.ranks)
    local newIdx, rank = L.RankFor(newXP, C.ranks)
    if newIdx > oldIdx then
        Print(("|cffffd100%s Buff Master unlocked!|r"):format(rank.name))
        if SOUNDKIT and SOUNDKIT.READY_CHECK then PlaySound(SOUNDKIT.READY_CHECK) end
    end
end

local function ClassLabel(class)
    return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]) or class or "?"
end

local function CheckBuffLevelUp(effect, oldXP, newXP)
    local base = (effectInfo[effect] and effectInfo[effect].levelBase) or C.buffLevelBase
    local oldLv = L.BuffLevel(oldXP, base)
    local newLv = L.BuffLevel(newXP, base)
    if newLv > oldLv then
        local info = effectInfo[effect]
        Print(("|cffffd100%s reached level %d!|r"):format(info and info.label or effect, newLv))
    end
end

-- Bonus XP from outside a buff (thanks). Returns nothing.
function ns.AddBonusXP(amount)
    local db = BuffMasterCharDB
    local oldXP = db.xp
    db.xp = db.xp + amount
    CheckRankUp(oldXP, db.xp)
    if ns.UI then ns.UI.Update() end
end
ns.Print = Print
ns.IsDebug = function() return debug end
ns.ClassLabel = function(class)
    return (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class]) or class or "?"
end

-- Rank of a spell ID. Ranks share a name, and IDs don't always go up with
-- rank (Mark of the Wild 4 has a lower ID than rank 3), so ask the client for
-- the "Rank N" text and fall back to the known ID lists.
local RANKS = {
    { 1126, 5232, 6756, 5234, 8907, 9884, 9885 }, { 21849, 21850 },        -- Mark / Gift of the Wild
    { 467, 782, 1075, 8914, 9756, 9910 },                                  -- Thorns
    { 1243, 1244, 1245, 2791, 10937, 10938 }, { 21562, 21564 },            -- Fortitude
    { 14752, 14818, 14819, 27841 }, { 976, 10957, 10958 },                 -- Spirit, Shadow Protection
    { 1459, 1460, 1461, 10156, 10157 },                                    -- Arcane Intellect
    { 1008, 8455, 10169, 10170 }, { 604, 8450, 8451, 10173, 10174 },       -- Amplify / Dampen Magic
    { 19740, 19834, 19835, 19836, 19837, 19838, 25291 }, { 25782, 25916 }, -- Might
    { 19742, 19850, 19852, 19853, 19854, 25290 }, { 25894, 25918 },        -- Wisdom
    { 19977, 19978, 19979 }, { 20911, 20912, 20913, 20914 },               -- Light, Sanctuary
}
local rankOf = {}
for _, ids in ipairs(RANKS) do
    for i, id in ipairs(ids) do rankOf[id] = i end
end
local function SpellRank(id)
    if not id or (issecretvalue and issecretvalue(id)) then return nil end
    local get = (C_Spell and C_Spell.GetSpellSubtext) or GetSpellSubtext
    if get then
        local ok, text = pcall(get, id)
        local n = ok and type(text) == "string" and tonumber(text:match("(%d+)"))
        if n then return n end
    end
    return rankOf[id]
end

-- Work out how a cast landed (L.Outcome).
--   last : your own previous cast of this family on them, if it should still be running
-- Returns outcome, before (what was on them, or nil), removedEarly
local function JudgeCast(def, effect, spellName, rank, misfit, last, snap, now)
    local before
    local running = last and last.d and now - last.t < last.d and last or nil
    local own
    if running then
        local ld = byName[running.s]
        own = {
            rem = running.d - (now - running.t), dur = running.d, s = running.s,
            rank = running.s == spellName and running.r or nil,
            same = ld ~= nil and (ld.effect or ld.family) == effect,
        }
    end
    local m = snap and snap.mine[def.family]
    if snap then
        local a = snap.auras and snap.auras[effect]
        if a then
            -- Ranks only compare within one spell (not Prayer against Power Word).
            before = { rem = a.rem, dur = a.dur, s = a.s,
                rank = a.s == spellName and a.rank or nil, same = true }
            if not a.rem and m and own and own.same then   -- time hidden: use our record
                before.rem, before.dur = own.rem, own.dur
            end
        elseif m and m.effect ~= effect then
            before = { rem = m.rem, dur = m.dur, s = m.s, same = false }
        end
    else
        before = own
    end

    local outcome = L.Outcome(misfit, before, rank, C.outcome)
    local removedEarly = false
    if outcome == "fresh" and snap and not m and own and not L.NearExpiry(own.rem, own.dur, C.outcome) then
        -- Your buff is gone but should still be running. We can't tell a
        -- right-click cancel from a dispel or death, and trusting "gone" would
        -- let a friend farm XP by cancelling and asking again.
        removedEarly = true
        before = own
        outcome = (own.dur - own.rem < C.outcome.spam) and "spam" or "early"
    elseif outcome == "upgrade" and running and running.hr and rank and rank <= running.hr then
        -- They already had this rank from you: no farming by swapping ranks.
        local rem, dur = before.rem, before.dur
        outcome = (rem and dur and dur - rem < C.outcome.spam) and "spam" or "early"
    end
    return outcome, before, removedEarly
end

-- One-time: start the tallies from the history (the last 200 buffs). Ranks
-- weren't saved, so old upgrades can't be told apart from early refreshes.
local function BackfillOutcomes(db)
    if db.outcomes then return end
    db.outcomes = {}
    local lastAt = {}   -- target + effect -> time
    local history = db.history or {}
    for i = #history, 1, -1 do   -- oldest first
        local h = history[i]
        local def = h.spell and byName[h.spell]
        if def then
            local e = def.effect or def.family
            local key = tostring(h.target) .. "|" .. e
            local kind
            if h.kind == "misfit" then kind = "wasted"
            elseif h.kind == "fresh" then kind = "fresh"
            elseif h.kind == "refresh" or h.kind == "refresh_unknown" then kind = "ontime"
            elseif h.kind == "spam" and lastAt[key] and (h.t or 0) - lastAt[key] < C.outcome.spam then kind = "spam"
            else kind = "early" end
            lastAt[key] = h.t or 0
            local o = db.outcomes[e] or {}
            db.outcomes[e] = o
            o[kind] = (o[kind] or 0) + 1
        end
    end
end

local function Record(subevent, destGUID, destName, inGroup, spellName, def, class, snap, spellID)
    local db, s = BuffMasterCharDB, Settings()
    local now = time()
    local effect = def.effect or def.family

    db.lastCast[destGUID] = db.lastCast[destGUID] or {}
    local last = db.lastCast[destGUID][def.family]
    local rank = SpellRank(spellID)

    local duplicate, smart, mine, known = L.AuraVerdict(def, snap)
    if known and mine and mine.rem and mine.dur and mine.dur > 0 then
        db.durations[mine.s] = math.floor(mine.dur + 0.5)
    end

    local misfit = def.manaOnly and def.group ~= "all" and class
        and C.noManaClasses[class] and true or false

    local outcome, before, removedEarly =
        JudgeCast(def, effect, spellName, rank, misfit, last, snap, now)
    -- A good cast of the wrong blessing (Might on a mage) is "inefficient".
    local fits = C.poorFit[effect]
    local better = class and L.BetterBuff(fits and fits[class], ns.KnownEffects, snap and snap.others)
    if better and (outcome == "fresh" or outcome == "ontime" or outcome == "upgrade") then
        outcome = "inefficient"
    end
    local remaining = before and before.rem
    local kind = L.Kind(outcome, duplicate, before and not before.same)
    local record, share = L.Decide(outcome, before, s.spamMode)

    -- Always remember the latest cast, even if it isn't recorded. `hr` is the
    -- highest rank you've had on them without a break.
    local hr = rank
    if last and last.hr and last.s == spellName and now - last.t < last.d then
        hr = math.max(hr or 0, last.hr)
    end
    db.lastCast[destGUID][def.family] = {
        t = now, d = db.durations[spellName] or def.duration, s = spellName, r = rank, hr = hr }

    if not record then
        if debug then Print(("ignored %s: %s on %s"):format(kind, spellName, destName)) end
        return kind, 0
    end

    db.outcomes = db.outcomes or {}
    local tally = db.outcomes[effect] or {}
    db.outcomes[effect] = tally
    tally[outcome] = (tally[outcome] or 0) + 1

    local tier = TierFor(destName, inGroup)
    local xp = C.xp[tier] or 0
    if better and share == 1 then
        xp = math.floor(xp * C.poorFitXP + 0.5)
    else
        xp = L.PartialXP(xp * (better and C.poorFitXP or 1), share)
    end
    local earnsXP = xp > 0
    better = earnsXP and better or nil
    smart = smart and earnsXP and share == 1 and not better
    if smart then xp = xp + (C.smartBonus or 0) end

    -- Only buffs that earn XP count toward totals, per-buff, per-class and
    -- per-tier numbers. The rest (too soon, overwritten, already had it,
    -- Wisdom on a warrior) are only counted in their own "no XP" tallies.
    local swimming = false
    if earnsXP then
        db.total = db.total + 1
        db.counted = db.counted + 1
        -- Buff time given (stats tome): early casts only add what was used up.
        local secs = (def.duration or 0) * share
        db.buffSeconds = (db.buffSeconds or 0) + secs
        db.timeByEffect = db.timeByEffect or {}
        db.timeByEffect[effect] = (db.timeByEffect[effect] or 0) + secs
        db.bySpell[spellName] = (db.bySpell[spellName] or 0) + 1
        local ofEffect = GivenOfEffect(db, effect)
        if InList(C.givenMilestones, ofEffect) then
            AddMilestone({ t = now, kind = "given", n = ofEffect, effect = effect })
        end
        if InList(C.givenTotalMilestones, db.total) then
            AddMilestone({ t = now, kind = "givenTotal", n = db.total })
        end
        db.byTier[tier] = (db.byTier[tier] or 0) + 1
        if class then
            db.byClass[class] = (db.byClass[class] or 0) + 1
            local sc = db.bySpellClass[spellName] or {}
            db.bySpellClass[spellName] = sc
            sc[class] = (sc[class] or 0) + 1
        end
        swimming = def.swim and IsSwimming and IsSwimming() and true or false
        if swimming then db.swimRescues = db.swimRescues + 1 end
        if outcome == "ontime" or outcome == "upgrade" then db.refreshes = db.refreshes + 1 end   -- renewed in time
        if smart then db.smartPicks = db.smartPicks + 1 end
        if tier == "stranger" and not db.strangers[destGUID] then
            db.strangers[destGUID] = true
            db.strangerCount = db.strangerCount + 1
        end
        if not db.heroes[destGUID] then
            db.heroes[destGUID] = true
            db.heroCount = db.heroCount + 1
        end
    else
        db.noXP = (db.noXP or 0) + 1
        db.noXPByEffect = db.noXPByEffect or {}
        db.noXPByEffect[effect] = (db.noXPByEffect[effect] or 0) + 1
        if kind == "overwrite" then db.overwrites = db.overwrites + 1
        elseif kind == "misfit" then db.misfits = db.misfits + 1
        elseif kind == "duplicate" then db.duplicates = db.duplicates + 1
        else db.spam = db.spam + 1 end
    end

    local oldXP = db.xp
    db.xp = db.xp + xp
    local oldBuffXP = db.buffXP[effect] or 0
    db.buffXP[effect] = oldBuffXP + xp

    table.insert(db.history, 1, {
        t = now, spell = spellName, target = destName, tier = tier, class = class,
        swim = swimming or nil, smart = smart or nil, poor = better or nil,
        kind = kind, xp = xp,
    })
    while #db.history > C.historySize do table.remove(db.history) end

    if s.chatLog then
        local note = (xp > 0) and ("+" .. xp .. " XP") or "no XP"
        if removedEarly then
            note = note .. ", their buff was removed early"
        elseif kind == "spam" or kind == "early" then
            note = note .. (", %ds left"):format(remaining or 0)
        elseif kind == "upgrade" then
            note = note .. ", upgrade"
        elseif kind == "overwrite" then
            note = note .. (", overwrote %s with %ds left"):format(before and before.s or "?", remaining or 0)
        elseif kind == "misfit" then
            note = note .. ", |cffff9933wasted on a " .. ClassLabel(class) .. "|r"
        elseif kind == "duplicate" then
            note = note .. ", |cffff9933they already had it|r"
        elseif kind ~= "fresh" and kind ~= "inefficient" then
            note = note .. ", refresh"
        end
        if better then
            local info = effectInfo[better]
            note = note .. ", |cffff9933inefficient, " .. (info and info.label or better) .. " was better|r"
        end
        if smart then note = note .. ", |cff66ff66smart pick +" .. C.smartBonus .. "|r" end
        if swimming then note = note .. ", |cff66ccffwater rescue!|r" end
        Print(("%s -> %s (%s, %s)"):format(spellName, destName, TIER_LABEL[tier], note))
    end

    CheckRankUp(oldXP, db.xp)
    CheckBuffLevelUp(effect, oldBuffXP, db.buffXP[effect])

    -- Track it as a thank-you opportunity for the thanks-by-class stats.
    if ns.Comm and earnsXP then
        local ok, err = pcall(ns.Comm.OnBuffGiven, {
            name = destName, class = class, spellId = def.ids[1], effect = effect,
        })
        if not ok and debug then Print("debug: comm error: " .. tostring(err)) end
    end
    if ns.UI then
        ns.UI.Update()
        ns.UI.Popup(def.icon, xp)
    end
    return kind, earnsXP and share or 0
end

---------------------------------------------------------------------------
-- Spellcast tracking
-- The combat log is off-limits to add-ons on this client (registering
-- COMBAT_LOG_EVENT_UNFILTERED is a forbidden action), so we track our own
-- casts: UNIT_SPELLCAST_SENT gives the target name, _SUCCEEDED confirms it.
---------------------------------------------------------------------------
local pending = {}  -- castGUID -> { target = name, snaps = { guid -> aura snapshot } }

local function ShortName(name)
    if not name or name == "" then return nil end
    return Ambiguate and Ambiguate(name, "none") or (name:match("^[^-]+") or name)
end

local function GroupUnits()
    local units = {}
    if IsInRaid and IsInRaid() then
        for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do units[#units + 1] = "raid" .. i end
    else
        local n = GetNumSubgroupMembers and GetNumSubgroupMembers() or GetNumPartyMembers and GetNumPartyMembers() or 0
        for i = 1, n do units[#units + 1] = "party" .. i end
    end
    return units
end

-- Find a unit token for a player name, so we can get GUID and group status.
local function FindUnit(name)
    local short = ShortName(name)
    if not short then return nil end
    local function matches(unit)
        if not UnitExists(unit) then return false end
        local n, realm = UnitName(unit)
        if not n then return false end
        if n == short or n == name then return true end
        if realm and realm ~= "" and (n .. "-" .. realm) == name then return true end
        -- This client may add a surname to one name but not the other
        -- ("Facelock Cleanfuse" vs "Facelock"), so match on the first word.
        local first = function(s) return (s:match("^(%S+)")) end
        return first(n) == first(short)
    end
    for _, u in ipairs({ "target", "mouseover", "focus", "softfriend" }) do
        if matches(u) then return u end
    end
    for _, u in ipairs(GroupUnits()) do
        if matches(u) then return u end
    end
    return nil
end
ns.FindUnit = FindUnit

---------------------------------------------------------------------------
-- Reading other players' buffs. Taken when the cast starts, before your buff
-- lands. On this client aura details can be hidden ("secret") in combat; then
-- the scan fails quietly and we fall back to our own records.
---------------------------------------------------------------------------
local function IsSecret(v) return issecretvalue and issecretvalue(v) or false end

local function ReadAura(unit, i)
    if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
        local a = C_UnitAuras.GetAuraDataByIndex(unit, i, "HELPFUL")
        if not a then return nil end
        return a.name, a.spellId, a.sourceUnit, a.duration, a.expirationTime
    elseif UnitAura then
        local name, _, _, _, dur, exp, src, _, _, id = UnitAura(unit, i, "HELPFUL")
        return name, id, src, dur, exp
    end
end

local function ScanUnit(unit, quiet)
    if not unit or not UnitExists(unit) then return nil end
    local ok, snap = pcall(function()
        -- auras: effect -> { rem, dur, s, rank }, whoever cast it
        local snap = { mine = {}, others = {}, othersFamily = {}, auras = {} }
        local t = GetTime()
        for i = 1, 40 do
            local name, id, src, dur, exp = ReadAura(unit, i)
            if IsSecret(name) or IsSecret(src) then error("secret aura data") end
            if not name then break end
            local def = byName[name] or (id and byId[id])
            if def then
                -- Own pcall: hidden times must not spoil the rest of the scan.
                pcall(function()
                    local e = def.effect or def.family
                    local a = { s = name }
                    snap.auras[e] = a
                    if IsSecret(dur) or IsSecret(exp) then return end
                    if dur and dur > 0 and exp and exp > 0 then a.rem, a.dur = exp - t, dur end
                    a.rank = SpellRank(id)
                end)
                if src and UnitIsUnit(src, "player") then
                    snap.mine[def.family] = {
                        rem = (exp and exp > 0) and (exp - t) or nil, dur = dur, s = name,
                        effect = def.effect or def.family }
                else
                    snap.others[def.effect or def.family] = true
                    snap.othersFamily[def.family] = true
                end
            end
        end
        return snap
    end)
    if ok then return snap end
    if debug and not quiet then Print("debug: couldn't read buffs on " .. unit .. " (" .. tostring(snap) .. ")") end
    return nil
end

local function InRange(unit)
    if not UnitInRange then return true end
    local inRange, checked = UnitInRange(unit)
    if checked == false then return true end
    return inRange and true or false
end

-- UNIT_SPELLCAST_SENT: remember the target and read buffs before the cast lands.
local function OnCastSent(target, castGUID, spellID)
    local p = { target = target, snaps = {} }
    pending[castGUID] = p
    local def = spellID and (byId[spellID] or byName[SpellName(spellID) or ""])
    if not def then return end
    local units = {}
    local unit = FindUnit(target)
    if unit then units[#units + 1] = unit end
    if def.group then
        for _, u in ipairs(GroupUnits()) do units[#units + 1] = u end
    end
    for _, u in ipairs(units) do
        local guid = UnitGUID(u)
        if guid and p.snaps[guid] == nil then p.snaps[guid] = ScanUnit(u) or false end
    end
end

local function RecordUnit(unit, spellName, def, snaps, spellID)
    if not unit then return end
    if not UnitExists(unit) or not UnitIsPlayer(unit) or UnitIsUnit(unit, "player") then
        if debug then Print("debug: " .. unit .. " is not another player, skipped") end
        return
    end
    local guid = UnitGUID(unit)
    local name = GetUnitName and GetUnitName(unit, true) or UnitName(unit)
    local inGroup = (UnitInParty(unit) or UnitInRaid(unit)) and true or false
    local _, class = UnitClass(unit)
    local snap = snaps and snaps[guid] or nil
    if debug then
        Print(("debug: %s buffs %s"):format(tostring(name), snap and "read" or "not readable"))
    end
    local ok, kind, share = pcall(Record, "SPELL_AURA_APPLIED", guid, name, inGroup, spellName, def, class, snap, spellID)
    if not ok then Print("|cffff6060Record error:|r " .. tostring(kind)) return end
    return kind, share
end

local function Commas(n)
    local s = tostring(math.floor(n + 0.5))
    while true do
        local r, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
        s = r
        if k == 0 then return s end
    end
end
ns.Commas = Commas

-- Mana cost of the rank you actually cast.
local function ManaCost(spellID)
    local get = (C_Spell and C_Spell.GetSpellPowerCost) or GetSpellPowerCost
    if not get then return 0 end
    local ok, costs = pcall(get, spellID)
    if not ok or type(costs) ~= "table" then return 0 end
    for _, c in ipairs(costs) do
        if c.type == 0 or c.name == "MANA" then return c.cost or 0 end
    end
    return 0
end

-- Called once per cast (group buffs too). `res` = { any, share } from the targets it hit.
local function SpendMana(def, spellID, res)
    if not res.any then return end
    local cost = ManaCost(spellID)
    if cost <= 0 then return end
    local db, effect = BuffMasterCharDB, def.effect or def.family
    local oldIdx = L.RankFor(db.manaSpent, C.manaRanks)
    db.manaSpent = db.manaSpent + cost
    local newIdx, tier = L.RankFor(db.manaSpent, C.manaRanks)
    if newIdx > oldIdx then
        Print(("|cff4da6ffYou are now a %s!|r (%s mana spent on others)"):format(tier.name, Commas(db.manaSpent)))
    end
    local useful = math.floor(cost * (res.share or 0) + 0.5)
    local wasted = cost - useful
    if useful > 0 then
        db.manaByEffect[effect] = (db.manaByEffect[effect] or 0) + useful
    end
    if wasted > 0 then
        db.manaWasted = db.manaWasted + wasted
        db.manaWastedByEffect = db.manaWastedByEffect or {}
        db.manaWastedByEffect[effect] = (db.manaWastedByEffect[effect] or 0) + wasted
    end
    if debug then Print(("debug: %d mana (%d wasted)"):format(cost, wasted)) end
end



-- One-time (save version 2): totals used to include buffs that earned no XP.
-- Take those back out using the history (the last 200 buffs; anything older
-- can't be told apart, so a little may remain in very old saves).
local function MigrateXPOnly(db)
    if (db.version or 1) >= 2 then return end
    local function Dec(t, k, n)
        if t and k and t[k] then t[k] = math.max(0, t[k] - (n or 1)) end
    end
    local noXP = 0
    for _, h in ipairs(db.history or {}) do
        if (h.xp or 0) == 0 then
            noXP = noXP + 1
            local def = byName[h.spell]
            Dec(db.bySpell, h.spell)
            if h.tier then Dec(db.byTier, h.tier) end
            if h.class then
                Dec(db.byClass, h.class)
                Dec(db.bySpellClass[h.spell], h.class)
            end
            if def and db.buffSeconds then db.buffSeconds = math.max(0, db.buffSeconds - (def.duration or 0)) end
            if h.swim then db.swimRescues = math.max(0, (db.swimRescues or 0) - 1) end
            if def then
                local e = def.effect or def.family
                db.noXPByEffect = db.noXPByEffect or {}
                db.noXPByEffect[e] = (db.noXPByEffect[e] or 0) + 1
            end
        end
    end
    db.noXP = math.max(noXP, (db.total or 0) - (db.counted or 0))
    db.refreshes = math.max(0, (db.refreshes or 0) - (db.spam or 0))
    db.total = db.counted or 0
    db.version = 2
end

-- Buffs you put on yourself (Received page: "(215 self cast)"). Counts casts;
-- no XP and nothing else in the stats.
-- Your full name. This client can give two-word names ("Peeta Surname") in
-- some places and only the first word in others (UnitName), so take the
-- longest one any API offers, plus one learned from casting on yourself.
local function StripRealm(n)
    if type(n) ~= "string" then return nil end
    return (n:gsub("%-.*$", ""))
end

function ns.PlayerFullName()
    local best = UnitName("player") or ""
    local function Try(n)
        n = StripRealm(n)
        if n and #n > #best and n:find(best, 1, true) == 1 then best = n end
    end
    pcall(function() Try(GetUnitName and GetUnitName("player", false)) end)
    pcall(function() Try(UnitFullName and UnitFullName("player")) end)
    Try(BuffMasterCharDB and BuffMasterCharDB.fullName)
    return best ~= "" and best or nil
end

-- A self-cast target name like "Peeta Surname" tells us the full name.
local function LearnFullName(targetName)
    local n = StripRealm(targetName)
    local me = UnitName("player")
    if n and me and n:find(" ", 1, true) and n:match("^(%S+)") == me then
        BuffMasterCharDB.fullName = n
    end
end

local function CountSelfCast(def, targetName)
    pcall(LearnFullName, targetName)
    local selfHit
    if def.group == "all" then
        selfHit = true
    else
        local unit = FindUnit(targetName)
        local me = UnitName("player")
        local short = StripRealm(targetName)
        local full = ns.PlayerFullName and ns.PlayerFullName()
        if not short or short == "" then
            selfHit = true
        elseif unit then
            selfHit = UnitIsUnit(unit, "player") and true or false
        else
            -- The cast target can be the two-word name ("Peeta Surname") while
            -- UnitName gives only "Peeta". No other unit matched, so it's you
            -- if the first word (or the whole name) is yours.
            selfHit = short == me or short == full or short:match("^(%S+)") == me
        end
        if not selfHit and def.group == "class" and unit then
            selfHit = select(2, UnitClass(unit)) == select(2, UnitClass("player"))
        end
    end
    if not selfHit then return end
    local db = BuffMasterCharDB
    db.selfByEffect = db.selfByEffect or {}
    local effect = def.effect or def.family
    db.selfByEffect[effect] = (db.selfByEffect[effect] or 0) + 1
    if ns.StatsRefresh then ns.StatsRefresh() end
end

local function OnCastSucceeded(castGUID, spellID)
    local p = pending[castGUID]
    pending[castGUID] = nil
    local targetName = p and p.target
    local snaps = p and p.snaps

    local def = byId[spellID]
    local spellName = SpellName(spellID)
    if not def and spellName then def = byName[spellName] end
    spellName = spellName or (def and def.name) or tostring(spellID)

    if debug then
        Print(("debug: cast %s (id %s) -> %s  %s"):format(spellName, tostring(spellID),
            tostring(targetName), def and "|cff00ff00TRACKED|r" or "|cffff6060not tracked|r"))
    end
    if not def then return end
    pcall(CountSelfCast, def, targetName)

    local res = {}
    -- Group casts count at their best target's share.
    local function Tally(kind, share)
        if kind then res.any = true end
        res.share = math.max(res.share or 0, share or 0)
    end

    if def.group then
        -- Group buffs hit every member (or every member of the target's class) in range.
        local unit = FindUnit(targetName)
        local class = unit and select(2, UnitClass(unit))
        local hit = 0
        for _, u in ipairs(GroupUnits()) do
            if UnitExists(u) and not UnitIsUnit(u, "player") and UnitIsConnected(u)
                and not UnitIsDeadOrGhost(u) and InRange(u)
                and (def.group == "all" or select(2, UnitClass(u)) == class) then
                Tally(RecordUnit(u, spellName, def, snaps, spellID))
                hit = hit + 1
            end
        end
        if hit == 0 and unit and not (UnitInParty(unit) or UnitInRaid(unit)) then
            Tally(RecordUnit(unit, spellName, def, snaps, spellID))  -- e.g. Greater Blessing on someone outside the group
        end
        SpendMana(def, spellID, res)
        return
    end

    local unit = FindUnit(targetName)
    if not unit and debug then
        Print("debug: couldn't find a unit for '" .. tostring(targetName) .. "', skipped")
        for _, u in ipairs({ "target", "mouseover", "focus", "softfriend" }) do
            local ok, exists = pcall(UnitExists, u)
            if ok and exists then
                local n, realm = UnitName(u)
                Print(("debug:   %s = '%s' realm '%s' player=%s guid=%s"):format(u, tostring(n),
                    tostring(realm), tostring(UnitIsPlayer(u)), tostring(UnitGUID(u))))
            else
                Print(("debug:   %s = (none)"):format(u))
            end
        end
    end
    Tally(RecordUnit(unit, spellName, def, snaps, spellID))
    SpendMana(def, spellID, res)
end

---------------------------------------------------------------------------
-- Buff suggestions for your target
---------------------------------------------------------------------------
local knownEffects, effectDef, effectFamily, manaOnly = {}, {}, {}, {}
ns.KnownEffects = knownEffects   -- wiped and refilled in place by RefreshKnown

local function IsKnown(id)
    if IsPlayerSpell and IsPlayerSpell(id) then return true end
    if IsSpellKnown and IsSpellKnown(id) then return true end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local ok, r = pcall(C_SpellBook.IsSpellKnown, id)
        if ok and r then return true end
    end
    return false
end

local function RefreshKnown()
    wipe(knownEffects); wipe(effectDef)
    for _, def in ipairs(C.buffs) do
        local effect = def.effect or def.family
        effectFamily[effect] = def.family
        if def.manaOnly then manaOnly[effect] = true end
        for _, id in ipairs(def.ids) do
            if IsKnown(id) then
                knownEffects[effect] = true
                -- Prefer the single-target version for the suggestion.
                if not effectDef[effect] or (effectDef[effect].group and not def.group) then
                    effectDef[effect] = def
                end
            end
        end
    end
end

local REASON = {
    missing = "they don't have it",
    refresh = "your buff is running out",
    smart   = "another paladin's blessing is already on them",
}

local SetCastSpell, CastKey
---------------------------------------------------------------------------
-- One-button cast: a secure button that casts the suggested buff on your target.
-- One key press = one cast (the game requires a real press). The spell can only
-- change out of combat, so the button is switched OFF when combat starts.
---------------------------------------------------------------------------
local CAST_BUTTON = "BuffMasterCastButton"
local castBtn

local function CastButton()
    if castBtn then return castBtn end
    castBtn = CreateFrame("Button", CAST_BUTTON, UIParent, "SecureActionButtonTemplate")
    castBtn:SetSize(1, 1)
    castBtn:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -50, 50)   -- off screen, still "shown"
    castBtn:SetAlpha(0)
    castBtn:RegisterForClicks("AnyUp", "AnyDown")
    castBtn:SetAttribute("unit", "target")
    return castBtn
end

SetCastSpell = function(spell)
    if InCombatLockdown and InCombatLockdown() then return end
    local btn = CastButton()
    if spell then
        btn:SetAttribute("type", "spell")
        btn:SetAttribute("spell", spell)
    else
        btn:SetAttribute("type", nil)
        btn:SetAttribute("spell", nil)
    end
end

CastKey = function()
    return GetBindingKey and GetBindingKey("CLICK " .. CAST_BUTTON .. ":LeftButton") or nil
end

local function BindCastKey(key)
    if ns.OnBindingChanged and C_Timer then C_Timer.After(0, ns.OnBindingChanged) end
    if InCombatLockdown and InCombatLockdown() then
        Print("Can't change key bindings in combat.")
        return
    end
    CastButton()
    local old = CastKey()
    if key == "" then
        if old then
            SetBinding(old, nil)
            SaveBindings(GetCurrentBindingSet())
            Print("Unbound " .. old .. ".")
        else
            Print("No key is bound to the cast button.")
        end
        return
    end
    key = key:upper()
    if old then SetBinding(old, nil) end
    if SetBindingClick(key, CAST_BUTTON, "LeftButton") then
        SaveBindings(GetCurrentBindingSet())
        Print(("%s now casts the suggested buff on your target (out of combat)."):format(key))
    else
        Print(("Couldn't bind '%s'. Try e.g. F, SHIFT-F, CTRL-3."):format(key))
    end
end

local function UpdateSuggestion()
    if not (ns.UI and ns.UI.SetSuggestion) then return end
    local function Show(d)
        SetCastSpell(d and d.spell)
        if d then
            d.key = CastKey()
            d.paused = InCombatLockdown and InCombatLockdown() or false
        end
        ns.UI.SetSuggestion(d)
    end
    local u = "target"
    if not Settings().suggest or not UnitExists(u) or not UnitIsPlayer(u) or UnitIsUnit(u, "player")
        or not UnitIsFriend("player", u) or UnitIsDeadOrGhost(u) then
        Show(nil)
        return
    end
    local _, class = UnitClass(u)
    local listKey = class
    local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(u)
    if role ~= "TANK" and role ~= "HEALER" then role = nil end
    if class == "DRUID" and UnitPowerType then
        local _, power = UnitPowerType(u)
        if power == "RAGE" then role = role or "TANK"
        elseif power == "ENERGY" then listKey = "ROGUE" end
    end

    local snap = ScanUnit(u, true)
    local effect, reason, skipped = L.Suggest(C.suggest, {
        known = knownEffects, class = class, listKey = listKey, role = role,
        noMana = C.noManaClasses[class] or false,
        swimming = IsSwimming and IsSwimming() or false,
        outcome = C.outcome,
        others = snap and snap.others, mine = snap and snap.mine,
        effectFamily = effectFamily, manaOnly = manaOnly,
    })
    local have = {}
    for _, sk in ipairs(skipped or {}) do
        local info = effectInfo[sk.effect]
        if info then
            have[#have + 1] = { icon = info.icon, label = info.label, by = sk.by }
        end
    end
    if not effect and #have == 0 then Show(nil) return end

    local def = effect and effectDef[effect]
    Show({
        icon = def and def.icon,
        spell = def and (SpellName(def.ids[1]) or def.name),
        have = have,
        target = UnitName(u),
        class = class,
        role = role,
        reason = def and (REASON[reason] or reason) or "all set, they have your buffs",
        blind = snap == nil,
    })
end
ns.UpdateSuggestion = UpdateSuggestion

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function ShowStats()
    local db = BuffMasterCharDB
    local _, rank, nextRank = L.RankFor(db.xp, C.ranks)
    Print(("Rank: |cffffd100%s|r  (%d XP%s)"):format(rank.name, db.xp,
        nextRank and (", %d to %s"):format(nextRank.xp - db.xp, nextRank.name) or ", max rank"))
    Print(("Buffs given: %d  (renewed in time %d)  |  no XP: %d  (too soon %d, overwrites %d)"):format(
        db.total, db.refreshes, db.noXP or 0, db.spam, db.overwrites))
    Print(("By tier: strangers %d, guild %d, party %d, instance %d  |  unique strangers %d"):format(
        db.byTier.stranger or 0, db.byTier.guild or 0, db.byTier.party or 0,
        db.byTier.instance or 0, db.strangerCount))
    Print(("Smart picks %d, duplicates %d, misfits %d"):format(db.smartPicks, db.duplicates, db.misfits))
    if db.manaSpent > 0 then
        Print(("Mana spent on others: %s (~%d %s), wasted %s"):format(Commas(db.manaSpent),
            math.floor(db.manaSpent / C.manaPotion.mana), C.manaPotion.name, Commas(db.manaWasted)))
    end
    if db.swimRescues > 0 then Print(("Water rescues: %d"):format(db.swimRescues)) end
    local spells = {}
    for name, n in pairs(db.bySpell) do spells[#spells + 1] = { name, n } end
    table.sort(spells, function(a, b) return a[2] > b[2] end)
    for _, e in ipairs(spells) do Print(("  %s: %d"):format(e[1], e[2])) end
end

local function ShowHistory(n)
    n = tonumber(n) or 10
    local h = BuffMasterCharDB.history
    if #h == 0 then Print("No buffs recorded yet.") return end
    for i = 1, math.min(n, #h) do
        local e = h[i]
        Print(("%s  %s -> %s (%s, %s, %d XP)"):format(date("%m-%d %H:%M", e.t),
            e.spell, e.target, e.tier, e.kind, e.xp))
    end
end

local function Help()
    Print("Commands:")
    Print("  /buffmaster - stats book (or right-click the tracker)")
    Print("  /buffmaster print - stats in chat")
    Print("  /buffmaster history [n] - recent buffs")
    Print("  /buffmaster spam noxp|full|ignore - how near-duplicate refreshes are treated")
    Print("  /buffmaster chat on|off - per-buff chat lines")
    Print("  /buffmaster reset confirm - wipe this character's stats")
    Print("  /buffmaster ui - show/hide the tracker window")
    Print("  /buffmaster lock - lock/unlock the window position")
    Print("  /buffmaster uireset - move the window back to the middle")
    Print("  /buffmaster testpopup - preview the XP popup")
    Print("  /buffmaster suggest on|off - suggest a buff for your target")
    Print("  /buffmaster bind <key> - key that casts the suggested buff (out of combat)")
    Print("  /buffmaster unbind - remove that key")
    Print("  /buffmaster thanks - who thanks you, by class")
    Print("  /buffmaster thankback - thank whoever buffed you last (macro this!)")
    Print("  /buffmaster received - who buffs you most")
    Print("  /buffmaster testthanks - preview the thank-you toast")
    Print("  /buffmaster settings - settings window (or Shift-click the tracker)")
    Print("  /buffmaster toasts on|off - 'X buffed you [Thank]' popups")
    Print("  /buffmaster status - diagnostics (APIs, watchlist, GUID)")
    Print("  /buffmaster debug - toggle debug output")
end

-- Used by Settings.lua.
ns.BindCastKey = BindCastKey
ns.CastKey = function() return CastKey() end
ns.TestPopup = function()
    local def = byId[20217] or byId[1243] or byId[1126]
    ns.UI.Popup(def and def.icon, 10)
    local d2 = byId[1126] or byId[1459]
    if C_Timer then C_Timer.After(0.4, function() ns.UI.Popup(d2 and d2.icon, 0) end) end
end
ns.ResetStats = function()
    BuffMasterCharDB = nil
    InitDB()
    if ns.UI then ns.UI.Update() end
    Print("Stats reset.")
end

SLASH_BUFFMASTER1 = "/buffmaster"
SLASH_BUFFMASTER2 = "/buffm"
SlashCmdList.BUFFMASTER = function(msg)
    local cmd, arg = (msg or ""):lower():match("^%s*(%S*)%s*(.-)%s*$")
    local s = Settings()
    if cmd == "" or cmd == "stats" then
        if ns.OpenStats then ns.OpenStats() else ShowStats() end
    elseif cmd == "print" then
        ShowStats()
    elseif cmd == "history" then
        ShowHistory(arg)
    elseif cmd == "spam" then
        if arg == "noxp" or arg == "full" or arg == "ignore" then
            s.spamMode = arg
            Print("Spam mode: " .. arg)
        else
            Print("Spam mode is '" .. s.spamMode .. "'. Use: noxp, full, or ignore.")
        end
    elseif cmd == "chat" then
        s.chatLog = (arg ~= "off")
        Print("Chat lines " .. (s.chatLog and "on" or "off"))
    elseif cmd == "reset" then
        if arg == "confirm" then
            BuffMasterCharDB = nil
            InitDB()
            if ns.UI then ns.UI.Update() end
            Print("Stats reset.")
        else
            Print("Type '/buffmaster reset confirm' to wipe this character's stats.")
        end
    elseif cmd == "debug" then
        debug = not debug
        Print("Debug " .. (debug and "on" or "off"))
    elseif cmd == "ui" then
        Print("Window " .. (ns.UI.Toggle() and "shown" or "hidden"))
    elseif cmd == "lock" then
        Print("Window " .. (ns.UI.ToggleLock() and "locked" or "unlocked"))
    elseif cmd == "bind" then
        if arg == "" then
            Print("Usage: /buffmaster bind <key>   e.g. /buffmaster bind F")
        else
            BindCastKey(arg)
        end
    elseif cmd == "unbind" then
        BindCastKey("")
    elseif cmd == "suggest" then
        s.suggest = (arg ~= "off")
        Print("Buff suggestions " .. (s.suggest and "on" or "off"))
        UpdateSuggestion()
    elseif cmd == "testpopup" then
        ns.TestPopup()
    elseif cmd == "settings" or cmd == "config" or cmd == "options" then
        if ns.OpenSettings then ns.OpenSettings() end
    elseif cmd == "uireset" then
        ns.UI.ResetPosition()
        Print("Window position reset")
    elseif cmd == "status" then
        local nNames = 0
        for _ in pairs(byName) do nNames = nNames + 1 end
        Print(("Watchlist: %d names (%d IDs looked up, %d using English fallback)"):format(
            nNames, watchCount, watchFallback))
        if watchError then Print("|cffff6060Watchlist error:|r " .. watchError) end
        Print("Player GUID: " .. tostring(playerGUID) .. "  (now " .. tostring(UnitGUID("player")) .. ")")
        Print(("APIs: C_Spell.GetSpellName=%s C_Spell.GetSpellInfo=%s GetSpellInfo=%s CombatLogGetCurrentEventInfo=%s"):format(
            tostring(C_Spell and C_Spell.GetSpellName ~= nil or false),
            tostring(C_Spell and C_Spell.GetSpellInfo ~= nil or false),
            tostring(GetSpellInfo ~= nil), tostring(CombatLogGetCurrentEventInfo ~= nil)))
        local name, via = SpellName(20217)
        Print(("Spell 20217 -> %s (%s)"):format(tostring(name), via or "no API worked"))
        Print("Tracking via spellcast events: " .. tostring(f:IsEventRegistered("UNIT_SPELLCAST_SUCCEEDED")))
        Print("Last blocked action: " .. tostring(lastBlocked))
    elseif ns.Comm and ns.Comm.Slash(cmd, arg) then
        -- handled by Comm.lua
    else
        Help()
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
f:SetScript("OnEvent", function(self, event, ...)
    local arg1 = ...
    if event == "UNIT_SPELLCAST_SENT" then
        local unit, target, castGUID, spellID = ...
        if unit == "player" and castGUID then OnCastSent(target, castGUID, spellID) end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, castGUID, spellID = ...
        if unit == "player" then OnCastSucceeded(castGUID, spellID) end
    elseif event == "UNIT_SPELLCAST_FAILED" or event == "UNIT_SPELLCAST_INTERRUPTED" then
        local unit, castGUID = ...
        if unit == "player" and castGUID then pending[castGUID] = nil end
    elseif event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
        local who, func = ...
        if who == ADDON then
            lastBlocked = tostring(func)
            Print("|cffff6060Blocked action:|r " .. lastBlocked)
        end
    elseif event == "ADDON_LOADED" and arg1 == ADDON then
        InitDB()
        self:UnregisterEvent("ADDON_LOADED")
    elseif event == "PLAYER_LOGIN" then
        playerGUID = UnitGUID("player")
        -- Register first so a watchlist failure can't stop tracking entirely.
        self:RegisterEvent("UNIT_SPELLCAST_SENT")
        self:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
        self:RegisterEvent("UNIT_SPELLCAST_FAILED")
        self:RegisterEvent("UNIT_SPELLCAST_INTERRUPTED")
        self:RegisterEvent("GUILD_ROSTER_UPDATE")
        local ok, err = pcall(BuildWatchlist)
        if not ok then
            watchError = tostring(err)
            Print("|cffff6060Watchlist error:|r " .. watchError)
        end
        local db = BuffMasterCharDB
        pcall(MigrateXPOnly, db)
        pcall(BackfillOutcomes, db)
        -- One-time backfill of buff time given, for saves from before it was tracked.
        if db.buffSeconds == nil then
            local secs = 0
            for name, n in pairs(db.bySpell) do
                local def = byName[name]
                if def then secs = secs + n * (def.duration or 0) end
            end
            db.buffSeconds = secs
        end
        -- Same, split by buff (the Given page adds these up).
        if db.timeByEffect == nil then
            db.timeByEffect = {}
            for name, n in pairs(db.bySpell) do
                local def = byName[name]
                if def then
                    local e = def.effect or def.family
                    db.timeByEffect[e] = (db.timeByEffect[e] or 0) + n * (def.duration or 0)
                end
            end
        end
        if IsInGuild() then
            if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster()
            elseif GuildRoster then GuildRoster() end
        end
        if ns.UI then ns.UI.Init() end
        RefreshKnown()
        self:RegisterEvent("PLAYER_TARGET_CHANGED")
        self:RegisterEvent("UNIT_AURA")
        self:RegisterEvent("SPELLS_CHANGED")
        self:RegisterEvent("PLAYER_REGEN_DISABLED")
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        CastButton()
        -- Time left on buffs changes without events, so re-check every 2 seconds.
        if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(2, UpdateSuggestion) end
        local _, rank = L.RankFor(BuffMasterCharDB.xp, C.ranks)
        Print(("Loaded. %s rank, %d buffs given. /buffmaster for stats."):format(
            rank.name, BuffMasterCharDB.total))
    elseif event == "GUILD_ROSTER_UPDATE" then
        RefreshGuild()
    elseif event == "PLAYER_TARGET_CHANGED" then
        UpdateSuggestion()
    elseif event == "PLAYER_REGEN_DISABLED" then
        -- Last moment we may touch the secure button: switch it off for the fight.
        SetCastSpell(nil)
        UpdateSuggestion()
    elseif event == "PLAYER_REGEN_ENABLED" then
        UpdateSuggestion()
    elseif event == "UNIT_AURA" then
        if arg1 == "target" then UpdateSuggestion() end
    elseif event == "SPELLS_CHANGED" then
        RefreshKnown()
        UpdateSuggestion()
    end
end)
