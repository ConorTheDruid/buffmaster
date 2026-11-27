-- Buff Master: big stats window with tabs (Overview / Given / Received / Classes).
-- Open with /buffmaster stats, Shift-click the tracker, or the button in Settings.
local ADDON, ns = ...
local C, L = ns.Config, ns.Logic

local WIDTH, HEIGHT = 540, 500
local ROW_H, HEAD_H = 22, 30
local BAR_X, BAR_W = 300, 190

local win, scroll, content
local rows = {}            -- pooled row frames
local tab = "overview"
local tabButtons = {}

local function Commas(n) return (ns.Commas or tostring)(n or 0) end
local function ClassLabel(c) return ns.ClassLabel and ns.ClassLabel(c) or (c or "?") end
local function ClassHex(c)
    local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[c]
    if not col then return "|cffffffff" end
    return ("|cff%02x%02x%02x"):format(col.r * 255, col.g * 255, col.b * 255)
end
local CLASS_TEX = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"

local function EffectIcon(effect)
    local i = ns.EffectInfo and ns.EffectInfo[effect]
    return i and i.icon, i and i.label or effect, i and i.levelBase
end

local function SpellIcon(name)
    local def = ns.LookupBuff and ns.LookupBuff(name)
    return def and def.icon
end

local function Pct(a, b) return b > 0 and math.floor(100 * a / b + 0.5) or 0 end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function GetRow(i)
    if rows[i] then return rows[i] end
    local r = CreateFrame("Frame", nil, content)
    r:SetHeight(ROW_H)

    r.bar = r:CreateTexture(nil, "BACKGROUND")
    r.bar:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", BAR_X, 3)
    r.bar:SetHeight(4)

    r.icon = r:CreateTexture(nil, "ARTWORK")
    r.icon:SetSize(18, 18)

    r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.left:SetJustifyH("LEFT")
    r.left:SetWordWrap(false)

    r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.right:SetPoint("RIGHT", r, "RIGHT", -6, 0)
    r.right:SetJustifyH("RIGHT")

    rows[i] = r
    return r
end

-- spec: { header = text } | { spacer = true } |
--       { left, right, icon, coords, indent, frac, color = {r,g,b}, dim = bool }
local function Render(specs)
    local y = -4
    local w = content:GetWidth()
    for i, sp in ipairs(specs) do
        local r = GetRow(i)
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
        r:SetWidth(w)
        r.bar:Hide()
        r.icon:Hide()
        r.right:SetText("")
        r.left:ClearAllPoints()

        if sp.header then
            r:SetHeight(HEAD_H)
            r.left:SetFontObject("GameFontNormalLarge")
            r.left:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 4, 4)
            r.left:SetText(sp.header)
            r.left:SetTextColor(1, 0.82, 0)
            y = y - HEAD_H
        elseif sp.spacer then
            r:SetHeight(8)
            r.left:SetText("")
            y = y - 8
        else
            r:SetHeight(ROW_H)
            local x = 8 + (sp.indent or 0)
            if sp.icon then
                r.icon:SetTexture(sp.icon)
                if sp.coords then
                    r.icon:SetTexCoord(sp.coords[1], sp.coords[2], sp.coords[3], sp.coords[4])
                else
                    r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
                end
                r.icon:SetPoint("LEFT", r, "LEFT", x, 0)
                r.icon:Show()
                x = x + 24
            end
            r.left:SetFontObject(sp.small and "GameFontHighlightSmall" or "GameFontHighlight")
            r.left:SetPoint("LEFT", r, "LEFT", x, 0)
            r.left:SetPoint("RIGHT", r, "RIGHT", -110, 0)
            r.left:SetText(sp.left or "")
            local c = sp.color
            if sp.dim then r.left:SetTextColor(0.7, 0.7, 0.7)
            elseif c then r.left:SetTextColor(c[1], c[2], c[3])
            else r.left:SetTextColor(1, 1, 1) end
            r.right:SetText(sp.right or "")
            if sp.frac and sp.frac > 0 then
                r.bar:SetWidth(math.max(2, BAR_W * math.min(1, sp.frac)))
                local bc = sp.barColor or { 1, 0.82, 0 }
                if r.bar.SetColorTexture then r.bar:SetColorTexture(bc[1], bc[2], bc[3], 0.55) end
                r.bar:Show()
            end
            y = y - ROW_H
        end
        r:Show()
    end
    for i = #specs + 1, #rows do rows[i]:Hide() end
    content:SetHeight(-y + 8)
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------
local function SortedPairs(t, valueOf)
    local list = {}
    for k, v in pairs(t or {}) do list[#list + 1] = { k = k, v = v, n = valueOf and valueOf(v) or v } end
    table.sort(list, function(a, b) return a.n > b.n end)
    return list
end

local BUILD = {}

function BUILD.overview(db)
    local s = {}
    local _, rank, nextRank = L.RankFor(db.xp, C.ranks)
    s[#s + 1] = { header = "Rank" }
    s[#s + 1] = { left = rank.name, right = Commas(db.xp) .. " XP", color = { 1, 0.82, 0 },
        frac = nextRank and (db.xp - rank.xp) / (nextRank.xp - rank.xp) or 1 }
    if nextRank then
        s[#s + 1] = { left = "Next: " .. nextRank.name, right = Commas(nextRank.xp - db.xp) .. " to go", dim = true, indent = 12 }
    end
    local spent = db.manaSpent or 0
    local _, tier, nextTier = L.RankFor(spent, C.manaRanks)
    s[#s + 1] = { left = tier.name, right = Commas(spent) .. " mana", color = { 0.4, 0.7, 1 }, barColor = { 0.3, 0.55, 1 },
        frac = nextTier and (spent - tier.xp) / (nextTier.xp - tier.xp) or 1 }
    if nextTier then
        s[#s + 1] = { left = "Next: " .. nextTier.name, right = Commas(nextTier.xp - spent) .. " to go", dim = true, indent = 12 }
    end

    s[#s + 1] = { header = "Buffs" }
    s[#s + 1] = { left = "Buffs given", right = Commas(db.total) }
    s[#s + 1] = { left = "Buffs received", right = Commas(db.gotTotal or 0) }
    s[#s + 1] = { left = "Earned XP", right = Commas(db.counted), indent = 12, dim = true }
    s[#s + 1] = { left = "Refreshes", right = Commas(db.refreshes), indent = 12, dim = true }
    s[#s + 1] = { left = "Spam / overwrites", right = (db.spam or 0) .. " / " .. (db.overwrites or 0), indent = 12, dim = true }
    s[#s + 1] = { left = "Smart picks", right = Commas(db.smartPicks or 0), indent = 12, dim = true }
    s[#s + 1] = { left = "Duplicates / misfits", right = (db.duplicates or 0) .. " / " .. (db.misfits or 0), indent = 12, dim = true }
    if (db.swimRescues or 0) > 0 then
        s[#s + 1] = { left = "Water rescues", right = Commas(db.swimRescues), indent = 12, dim = true }
    end

    s[#s + 1] = { header = "People" }
    s[#s + 1] = { left = "Unique strangers buffed", right = Commas(db.strangerCount) }
    s[#s + 1] = { left = "Thanks received", right = Commas(db.thanksReceived or 0) }
    s[#s + 1] = { left = "Thanks given", right = Commas(db.thanksGiven or 0) }
    s[#s + 1] = { left = "Buff Masters met", right = Commas(db.peerCount or 0) }

    s[#s + 1] = { header = "Mana" }
    s[#s + 1] = { left = "Spent on others", right = Commas(spent) }
    s[#s + 1] = { left = "That's about", right = ("%d %s"):format(math.floor(spent / C.manaPotion.mana), C.manaPotion.name), indent = 12, dim = true }
    s[#s + 1] = { left = "Wasted (no XP)", right = Commas(db.manaWasted or 0), indent = 12, dim = true }
    return s
end

function BUILD.given(db)
    local s = {}
    s[#s + 1] = { header = "Buffs given" }
    local list = SortedPairs(db.bySpell)
    local max = list[1] and list[1].n or 1
    for _, e in ipairs(list) do
        s[#s + 1] = { icon = SpellIcon(e.k) or QUESTION, left = e.k, right = Commas(e.n), frac = e.n / max }
    end
    if #list == 0 then s[#s + 1] = { left = "Nothing yet. Go buff someone!", dim = true } end

    s[#s + 1] = { header = "Buff levels" }
    local lv = SortedPairs(db.buffXP)
    for _, e in ipairs(lv) do
        if e.n > 0 then
            local icon, label, base = EffectIcon(e.k)
            local level, into, need = L.BuffLevel(e.n, base or C.buffLevelBase)
            local mana = db.manaByEffect and db.manaByEffect[e.k] or 0
            s[#s + 1] = { icon = icon or QUESTION, left = ("%s  -  Level %d"):format(label, level),
                right = ("%d / %d"):format(into, need), frac = into / need, barColor = { 0.4, 0.8, 1 } }
            if mana > 0 then
                s[#s + 1] = { left = Commas(mana) .. " mana spent", indent = 24, small = true, dim = true }
            end
        end
    end

    s[#s + 1] = { header = "By target" }
    local labels = { stranger = "Strangers", guild = "Guild members", party = "Party (world)", instance = "Group (instance)" }
    local tmax = 1
    for _, n in pairs(db.byTier) do tmax = math.max(tmax, n) end
    for _, t in ipairs({ "stranger", "guild", "party", "instance" }) do
        local n = db.byTier[t] or 0
        s[#s + 1] = { left = labels[t], right = Commas(n), frac = n / tmax }
    end

    s[#s + 1] = { header = "Recent buffs" }
    for i = 1, math.min(15, #db.history) do
        local h = db.history[i]
        local xp = h.xp > 0 and ("|cff66ff66+%d|r"):format(h.xp) or ("|cff999999%s|r"):format(h.kind)
        s[#s + 1] = { icon = SpellIcon(h.spell) or QUESTION, small = true,
            left = ("%s  %s > %s%s|r"):format(date("%m-%d %H:%M", h.t), h.spell, ClassHex(h.class), h.target or "?"),
            right = xp }
    end
    return s
end

function BUILD.received(db)
    local s = {}
    s[#s + 1] = { header = "Buffs received" }
    s[#s + 1] = { left = "Total from other players", right = Commas(db.gotTotal or 0) }
    s[#s + 1] = { left = "Counted when the game can name the caster (target, group, mouseover, nameplate).",
        small = true, dim = true }

    local list = SortedPairs(db.gotByEffect)
    local max = list[1] and list[1].n or 1
    for _, e in ipairs(list) do
        local icon, label = EffectIcon(e.k)
        s[#s + 1] = { icon = icon or QUESTION, left = label, right = Commas(e.n), frac = e.n / max, barColor = { 0.4, 1, 0.6 } }
    end

    s[#s + 1] = { header = "Top buffers" }
    local top = SortedPairs(db.gotFrom, function(p) return p.total end)
    for i = 1, math.min(15, #top) do
        local p = top[i].v
        local parts = {}
        for _, e in ipairs(SortedPairs(p.byEffect)) do
            local _, label = EffectIcon(e.k)
            parts[#parts + 1] = ("%s %d"):format(label, e.n)
        end
        local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[p.class]
        s[#s + 1] = { icon = tc and CLASS_TEX or QUESTION, coords = tc,
            left = ClassHex(p.class) .. (p.name or "?") .. "|r", right = Commas(p.total),
            frac = p.total / top[1].n, barColor = { 0.4, 1, 0.6 } }
        s[#s + 1] = { left = table.concat(parts, ", "), indent = 24, small = true, dim = true }
    end
    if #top == 0 then s[#s + 1] = { left = "Nobody yet.", dim = true } end

    s[#s + 1] = { header = "By caster class" }
    local cls = SortedPairs(db.gotByClass)
    local cmax = cls[1] and cls[1].n or 1
    for _, e in ipairs(cls) do
        local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[e.k]
        s[#s + 1] = { icon = tc and CLASS_TEX or QUESTION, coords = tc,
            left = ClassHex(e.k) .. ClassLabel(e.k) .. "|r", right = Commas(e.n), frac = e.n / cmax, barColor = { 0.4, 1, 0.6 } }
    end
    return s
end

function BUILD.classes(db)
    local s = {}
    local classes = {}
    local function add(t) for k in pairs(t or {}) do classes[k] = true end end
    add(db.byClass); add(db.thanksByClass); add(db.gotByClass)

    local list = {}
    for c in pairs(classes) do
        local th = db.thanksByClass and db.thanksByClass[c] or { opps = 0, thanks = 0 }
        list[#list + 1] = { class = c, buffed = db.byClass[c] or 0, opps = th.opps, thanks = th.thanks,
            got = db.gotByClass and db.gotByClass[c] or 0 }
    end
    table.sort(list, function(a, b) return a.buffed > b.buffed end)

    s[#s + 1] = { header = "Classes" }
    if #list == 0 then s[#s + 1] = { left = "No class data yet.", dim = true } return s end
    local max = list[1].buffed > 0 and list[1].buffed or 1
    for _, e in ipairs(list) do
        local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[e.class]
        s[#s + 1] = { icon = tc and CLASS_TEX or QUESTION, coords = tc,
            left = ClassHex(e.class) .. ClassLabel(e.class) .. "|r", right = "buffed " .. Commas(e.buffed),
            frac = e.buffed / max }
        s[#s + 1] = { indent = 24, small = true, dim = true,
            left = ("thanked you %d of %d times (%d%%)   -   buffed you %d"):format(e.thanks, e.opps, Pct(e.thanks, e.opps), e.got) }
    end

    -- Gratitude ranking (classes with at least 3 chances to thank you).
    local rated = {}
    for _, e in ipairs(list) do if e.opps >= 3 then rated[#rated + 1] = e end end
    table.sort(rated, function(a, b) return a.thanks / a.opps > b.thanks / b.opps end)
    s[#s + 1] = { header = "Gratitude" }
    if #rated == 0 then
        s[#s + 1] = { left = "Needs at least 3 buffs on a class to rate it.", dim = true }
    else
        for i, e in ipairs(rated) do
            local tag = (i == 1 and "  (most grateful)") or (i == #rated and #rated > 1 and "  (least grateful)") or ""
            local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[e.class]
            s[#s + 1] = { icon = tc and CLASS_TEX or QUESTION, coords = tc,
                left = ClassHex(e.class) .. ClassLabel(e.class) .. "|r" .. tag,
                right = Pct(e.thanks, e.opps) .. "%", frac = e.thanks / e.opps, barColor = { 1, 0.5, 0.8 } }
        end
    end
    return s
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function Refresh()
    if not (win and win:IsShown()) then return end
    local ok, specs = pcall(BUILD[tab], BuffMasterCharDB)
    if not ok then specs = { { header = "Error" }, { left = tostring(specs), small = true } } end
    Render(specs)
    for key, b in pairs(tabButtons) do
        if key == tab then b:Disable() else b:Enable() end
    end
end
ns.StatsRefresh = Refresh

local function Build()
    local ok, f = pcall(CreateFrame, "Frame", "BuffMasterStats", UIParent, "BasicFrameTemplateWithInset")
    if not ok then f = CreateFrame("Frame", "BuffMasterStats", UIParent) end
    win = f
    f:SetSize(WIDTH, HEIGHT)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:Hide()
    tinsert(UISpecialFrames, "BuffMasterStats")

    local title = f.TitleText or f.title
    if not title then
        title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOP", 0, -6)
    end
    title:SetText("Buff Master Stats")

    local tabs = { { "overview", "Overview" }, { "given", "Given" }, { "received", "Received" }, { "classes", "Classes" } }
    local prev
    for _, t in ipairs(tabs) do
        local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(100, 24)
        b:SetText(t[2])
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 16, -32) end
        b:SetScript("OnClick", function() tab = t[1]; scroll:SetVerticalScroll(0); Refresh() end)
        tabButtons[t[1]] = b
        prev = b
    end

    scroll = CreateFrame("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -64)
    scroll:SetPoint("BOTTOMRIGHT", -32, 12)
    content = CreateFrame("Frame", nil, scroll)
    content:SetSize(WIDTH - 48, 10)
    scroll:SetScrollChild(content)

    f:SetScript("OnShow", Refresh)
end

function ns.OpenStats()
    if not win then Build() end
    if win:IsShown() then win:Hide() else win:Show() end
end
