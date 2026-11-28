-- Buff Master: stats window as an open tome (Summary / Given / Received / Classes / Info).
-- Open with /buffmaster stats, right-click the tracker, or the button in Settings.
-- Design: design/stats-tome/IMPLEMENTATION.md. Custom art isn't made yet, so the
-- cover, pages, ribbons and crests are drawn with plain colour textures.
local ADDON, ns = ...
local C, L = ns.Config, ns.Logic

local W, H = 720, 420
local PAGE_W = 304
local MASK = "Interface\\CharacterFrame\\TempPortraitAlphaMask"
local CLASS_TEX = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"
local MEDIA = "Interface\\AddOns\\BuffMaster\\media\\"

---------------------------------------------------------------------------
-- Colours
---------------------------------------------------------------------------
local function Hex(h)
    return { tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255 }
end

local INK          = Hex("3d240a")
local INK_LIGHT    = Hex("73522a")
local INK_FAINT    = Hex("9a7a4a")
local RUBRIC       = Hex("8a1e12")
local GILT         = Hex("a8781a")
local GOLD_LINE    = Hex("c9a24a")
local LEATHER      = Hex("5a1f14")
local LEATHER_DARK = Hex("3a120a")
local LEATHER_EDGE = Hex("1f0a05")
local PARCH        = Hex("f2e4c0")
local PARCH_EDGE   = Hex("cdb07a")
local SHADOW       = Hex("3c230a")
local DELIGHT_INK  = Hex("5a3510")
local WHITE        = { 1, 1, 1 }

-- Inline colour codes for parts of a line.
local MANA_CODE   = "|cff2a4e8a"
local MANA_INK    = Hex("2a4e8a")
local GAIN_CODE   = "|cff1a6e1a"
local FAINT_CODE  = "|cff9a7a4a"
local LIGHT_CODE  = "|cff73522a"

-- Podium / crest metals: { top, bottom }.
local METAL = {
    Diamond  = { Hex("c8f0ff"), Hex("5aa8d0") },
    Platinum = { Hex("eef1f4"), Hex("a9b4bf") },
    Gold   = { Hex("f0d27a"), Hex("a8781a") },
    Silver = { Hex("d7d9dc"), Hex("8e9398") },
    Bronze = { Hex("e0a070"), Hex("9a5a2a") },
}
local METAL_NONE = { Hex("d8c49a"), Hex("9a7a4a") }

-- Level bar ink: darker than item-quality colours so it reads on parchment.
local function LevelInk(lv)
    if lv >= 25 then return Hex("b05a00") end
    if lv >= 15 then return Hex("7a2ab0") end
    if lv >= 10 then return Hex("0060c0") end
    if lv >= 5 then return Hex("178a00") end
    return INK_LIGHT
end

local function TierRing(lv)
    if ns.UI and ns.UI.TierColor then
        local r, g, b = ns.UI.TierColor(lv)
        return { r, g, b }
    end
    return GILT
end

---------------------------------------------------------------------------
-- Text helpers
---------------------------------------------------------------------------
local function Num(n) return (ns.Commas or tostring)(n or 0) end
local function ClassLabel(c) return ns.ClassLabel and ns.ClassLabel(c) or (c or "?") end
local function Short(name)
    if not name then return "someone" end
    return Ambiguate and Ambiguate(name, "short") or name
end

local PLURAL = {
    WARRIOR = "Warriors", PALADIN = "Paladins", HUNTER = "Hunters", ROGUE = "Rogues",
    PRIEST = "Priests", SHAMAN = "Shamans", MAGE = "Mages", WARLOCK = "Warlocks",
    DRUID = "Druids", DEATHKNIGHT = "Death Knights", MONK = "Monks",
    DEMONHUNTER = "Demon Hunters", EVOKER = "Evokers",
}
local function Plural(c) return PLURAL[c] or (ClassLabel(c) .. "s") end

local function Ordinal(n)
    local tens, ones = n % 100, n % 10
    local suffix = (tens >= 11 and tens <= 13) and "th" or (({ "st", "nd", "rd" })[ones] or "th")
    return Num(n) .. suffix
end

local function Times(n)
    if n == 0 then return "not once" end
    if n == 1 then return "once" end
    if n == 2 then return "twice" end
    return Num(n) .. " times"
end

local function Potions(mana)
    local p = C.manaPotion
    local one = (p.name:gsub("s$", ""))
    local n = mana / p.mana
    if n < 0.75 then return "less than a " .. one end
    if n < 1.3 then return "a " .. one end
    if n <= 1.7 then return "a " .. one .. " and a half" end
    return Num(math.floor(n + 0.5)) .. " " .. p.name
end

local function HoursMinutes(sec)
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60 + 0.5)
    if m == 60 then h, m = h + 1, 0 end
    local hs = h == 1 and "1 hour" or (Num(h) .. " hours")
    local ms = m == 1 and "1 minute" or (m .. " minutes")
    if h == 0 then return ms end
    if m == 0 then return hs end
    return hs .. " and " .. ms
end

local function Pct(a, b) return b > 0 and math.floor(100 * a / b + 0.5) or 0 end

local function Sorted(t, valueOf)
    local list = {}
    for k, v in pairs(t or {}) do
        local n = valueOf and valueOf(v) or v
        if type(n) == "number" and n > 0 then list[#list + 1] = { k = k, v = v, n = n } end
    end
    table.sort(list, function(a, b) return a.n > b.n end)
    return list
end

---------------------------------------------------------------------------
-- Buff data: effect -> single-target duration and full spell name.
---------------------------------------------------------------------------
local effectDur, effectName, effectIsGroup = {}, {}, {}
local effectOrder, effectManaOnly = {}, {}   -- every tracked effect, in Config order
local function EffectData()
    if next(effectDur) then return end
    for _, def in ipairs(C.buffs) do
        local e = def.effect or def.family
        if effectDur[e] == nil then effectOrder[#effectOrder + 1] = e end
        if def.manaOnly then effectManaOnly[e] = true end
        if effectDur[e] == nil or (effectIsGroup[e] and not def.group) then
            effectDur[e] = def.duration or 0
            effectName[e] = (ns.SpellName and ns.SpellName(def.ids[1])) or def.name or e
            effectIsGroup[e] = def.group and true or false
        end
    end
end

local function EffectOf(spellName)
    local def = ns.LookupBuff and ns.LookupBuff(spellName)
    return def and (def.effect or def.family)
end

local function EffectLabel(e)
    local info = ns.EffectInfo and ns.EffectInfo[e]
    return info and info.label or e
end

local function EffectIcon(e)
    local info = ns.EffectInfo and ns.EffectInfo[e]
    return info and info.icon
end

local function EffectLevel(db, e)
    local info = ns.EffectInfo and ns.EffectInfo[e]
    local base = (info and info.levelBase) or C.buffLevelBase
    return L.BuffLevel((db.buffXP and db.buffXP[e]) or 0, base)
end

-- Buffs given, counted per effect (all ranks and group versions together).
local function GivenByEffect(db)
    local t = {}
    for spell, n in pairs(db.bySpell or {}) do
        local e = EffectOf(spell) or spell
        t[e] = (t[e] or 0) + n
    end
    return t
end

-- Classes with at least 3 chances to thank you, most grateful first.
local function RatedClasses(db)
    local rated = {}
    for class, s in pairs(db.thanksByClass or {}) do
        if (s.opps or 0) >= 3 then
            rated[#rated + 1] = { class = class, thanks = s.thanks or 0, opps = s.opps, rate = (s.thanks or 0) / s.opps }
        end
    end
    table.sort(rated, function(a, b) return a.rate > b.rate end)
    return rated
end

---------------------------------------------------------------------------
-- Widget helpers
---------------------------------------------------------------------------
local fonts = {}
local FONT_DISPLAY = "Fonts\\MORPHEUS.TTF"
local FONT_BODY    = "Fonts\\FRIZQT__.TTF"

-- role: "display", "body", "hand", "handItalic"
local function Font(role, size)
    local key = role .. size
    if fonts[key] then return fonts[key] end
    local tome = C.tome or {}
    local file, fallbackSize = FONT_BODY, size
    if role == "display" then
        file = FONT_DISPLAY
    elseif role == "hand" or role == "handItalic" then
        file = (role == "handItalic" and (tome.handItalic or tome.hand)) or tome.hand
        if not file then file = FONT_BODY end
    end
    local fo = CreateFont("BuffMasterTome_" .. key)
    local ok = pcall(fo.SetFont, fo, file, fallbackSize, "")
    if not ok or not fo:GetFont() then fo:SetFont(FONT_BODY, size - 1, "") end
    fo:SetShadowOffset(0, 0)
    fonts[key] = fo
    return fo
end

local function Text(parent, role, size, color, justify, width, wrap)
    local fs = parent:CreateFontString(nil, "OVERLAY")
    fs:SetFontObject(Font(role, size))
    local c = color or INK
    fs:SetTextColor(c[1], c[2], c[3])
    fs:SetShadowOffset(0, 0)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetJustifyV("TOP")
    if width then fs:SetWidth(width) end
    fs:SetWordWrap(wrap and true or false)
    return fs
end

local function SetSolid(t, c, a)
    if t.SetColorTexture then t:SetColorTexture(c[1], c[2], c[3], a or 1) else t:SetTexture(c[1], c[2], c[3], a or 1) end
end

local function Solid(parent, layer, c, a, sub)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sub or 0)
    SetSolid(t, c, a)
    return t
end

-- c1/a1 = bottom (VERTICAL) or left (HORIZONTAL); c2/a2 = top or right.
-- Tries the modern API, then the older ones; plain colour if none work.
local function Gradient(t, orient, c1, a1, c2, a2)
    SetSolid(t, WHITE, 1)
    if CreateColor and pcall(t.SetGradient, t, orient,
        CreateColor(c1[1], c1[2], c1[3], a1), CreateColor(c2[1], c2[2], c2[3], a2)) then
        return
    end
    if t.SetGradientAlpha and pcall(t.SetGradientAlpha, t, orient,
        c1[1], c1[2], c1[3], a1, c2[1], c2[2], c2[3], a2) then
        return
    end
    if a1 == 1 and a2 == 1 and pcall(t.SetGradient, t, orient, c1[1], c1[2], c1[3], c2[1], c2[2], c2[3]) then
        return
    end
    SetSolid(t, c2, (a1 + a2) / 2)
end

-- Clip a texture to a circle (skipped quietly on clients without masks).
local function Round(parent, tex)
    if not (parent.CreateMaskTexture and tex.AddMaskTexture) then return end
    pcall(function()
        local m = parent:CreateMaskTexture()
        m:SetTexture(MASK, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
        m:SetAllPoints(tex)
        tex:AddMaskTexture(m)
    end)
end

local function Disc(parent, size, c, layer, sub)
    local t = Solid(parent, layer, c, 1, sub)
    t:SetSize(size, size)
    Round(parent, t)
    return t
end

local function Visible(region, on) if on then region:Show() else region:Hide() end end

-- Round icon with a coloured ring and an optional level badge.
local function Medal(parent, size, badge)
    local m = CreateFrame("Frame", nil, parent)
    m:SetSize(size, size)
    m.edge = Disc(m, size + 2, INK, "BORDER")
    m.edge:SetPoint("CENTER")
    m.ring = Disc(m, size, GILT, "ARTWORK", 0)
    m.ring:SetPoint("CENTER")
    m.icon = m:CreateTexture(nil, "ARTWORK", nil, 2)
    m.icon:SetSize(size - 4, size - 4)
    m.icon:SetPoint("CENTER")
    Round(m, m.icon)
    if badge then
        local b = CreateFrame("Frame", nil, m)
        b:SetSize(18, 18)
        b:SetPoint("BOTTOMRIGHT", m, "BOTTOMRIGHT", 4, -3)
        b:SetFrameLevel(m:GetFrameLevel() + 2)
        b.ring = Disc(b, 18, GILT, "ARTWORK", 0)
        b.ring:SetPoint("CENTER")
        b.dot = Disc(b, 16, INK, "ARTWORK", 1)
        b.dot:SetPoint("CENTER")
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("CENTER", 0, 0)
        m.badge = b
    end
    function m:Set(icon, ring, level, coords)
        self.icon:SetTexture(icon or QUESTION)
        if coords then
            local l, r, t, bt = coords[1], coords[2], coords[3], coords[4]
            local dx, dy = (r - l) * 0.06, (bt - t) * 0.06
            self.icon:SetTexCoord(l + dx, r - dx, t + dy, bt - dy)
        else
            self.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        end
        SetSolid(self.ring, ring or GILT, 1)
        if self.badge then
            Visible(self.badge, level ~= nil)
            if level then
                self.badge.text:SetText(level)
                SetSolid(self.badge.ring, ring or GILT, 1)
            end
        end
    end
    function m:SetClass(class)
        local col = RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
        local tc = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
        self:Set(tc and CLASS_TEX or QUESTION, col and { col.r, col.g, col.b } or INK_FAINT, nil, tc)
    end
    return m
end

local function Bar(parent, width, height, color)
    local b = CreateFrame("Frame", nil, parent)
    b:SetSize(width, height)
    b.track = Solid(b, "BACKGROUND", INK, 0.18)
    b.track:SetAllPoints()
    b.fill = Solid(b, "ARTWORK", color or GILT, 1)
    b.fill:SetPoint("TOPLEFT")
    b.fill:SetPoint("BOTTOMLEFT")
    function b:SetFrac(f, c)
        if c then SetSolid(self.fill, c, 1) end
        f = math.max(0, math.min(1, f or 0))
        Visible(self.fill, f > 0)
        self.fill:SetWidth(math.max(1, width * f))
    end
    return b
end

-- Section title centred on a gilt rule that fades out at both ends.
local function Ornament(parent, label)
    local o = CreateFrame("Frame", nil, parent)
    o:SetSize(PAGE_W, 14)
    o.text = Text(o, "display", 11, RUBRIC, "CENTER")
    o.text:SetPoint("CENTER")
    o.text:SetText(label)
    local l = o:CreateTexture(nil, "ARTWORK")
    l:SetHeight(1)
    l:SetPoint("LEFT", o, "LEFT", 0, 0)
    l:SetPoint("RIGHT", o.text, "LEFT", -8, 0)
    Gradient(l, "HORIZONTAL", GILT, 0, GILT, 0.9)
    local r = o:CreateTexture(nil, "ARTWORK")
    r:SetHeight(1)
    r:SetPoint("LEFT", o.text, "RIGHT", 8, 0)
    r:SetPoint("RIGHT", o, "RIGHT", 0, 0)
    Gradient(r, "HORIZONTAL", GILT, 0.9, GILT, 0)
    return o
end

local function SecTitle(parent, label)
    local fs = Text(parent, "display", 11, RUBRIC, "LEFT", PAGE_W)
    fs:SetText(label)
    return fs
end

-- The "delight" strip: a fun line on a faint gilt band.
local function Delight(parent)
    local d = CreateFrame("Frame", nil, parent)
    d:SetWidth(PAGE_W)
    d.bg = Solid(d, "BACKGROUND", GILT, 0.12)
    d.bg:SetAllPoints()
    d.top = Solid(d, "BORDER", GILT, 0.5)
    d.top:SetHeight(1)
    d.top:SetPoint("TOPLEFT"); d.top:SetPoint("TOPRIGHT")
    d.bot = Solid(d, "BORDER", GILT, 0.5)
    d.bot:SetHeight(1)
    d.bot:SetPoint("BOTTOMLEFT"); d.bot:SetPoint("BOTTOMRIGHT")
    d.text = Text(d, "handItalic", 11, DELIGHT_INK, "CENTER", PAGE_W - 16, true)
    d.text:SetPoint("TOPLEFT", 8, -5)
    function d:SetLine(s)
        self.text:SetText(s)
        local h = math.ceil(self.text:GetStringHeight()) + 10
        self:SetHeight(h)
        return h
    end
    return d
end

local function Empty(parent)
    return Text(parent, "hand", 12, INK_LIGHT, "LEFT", PAGE_W, true)
end

local function Footnote(parent)
    return Text(parent, "handItalic", 10, INK_LIGHT, "CENTER", PAGE_W, true)
end

-- Up to six medallions in a row: icon, name, caption.
local function MedalRow(parent, badge)
    local MAX, ROW_H = 6, 82
    local row = CreateFrame("Frame", nil, parent)
    row:SetSize(PAGE_W, ROW_H)
    row.slots = {}
    for i = 1, MAX do
        local s = CreateFrame("Frame", nil, row)
        s.medal = Medal(s, 40, badge)
        s.medal:SetPoint("TOP", 0, -2)
        s.name = Text(s, "body", 11, INK, "CENTER")
        s.name:SetPoint("TOP", s.medal, "BOTTOM", 0, -4)
        s.sub = Text(s, "hand", 10, INK_LIGHT, "CENTER", nil, true)
        s.sub:SetPoint("TOP", s.name, "BOTTOM", 0, -2)
        row.slots[i] = s
    end
    -- items: { icon, ring, level, name, sub, locked }, centred on the page
    function row:SetItems(items)
        local n = math.min(#items, MAX)
        local sw = math.min(PAGE_W / math.max(n, 1), 100)
        local left = (PAGE_W - n * sw) / 2
        local small = n > 4
        for i, s in ipairs(self.slots) do
            local it = items[i]
            Visible(s, it ~= nil)
            if it then
                s:SetSize(sw, ROW_H)
                s:ClearAllPoints()
                s:SetPoint("TOPLEFT", left + (i - 1) * sw, 0)
                s.medal:Set(it.icon, it.ring, it.level)
                s.medal.icon:SetDesaturated(it.locked and true or false)
                s.medal:SetAlpha(it.locked and 0.45 or 1)
                s.name:SetFontObject(Font("body", small and 9 or 11))
                s.sub:SetFontObject(Font("hand", small and 9 or 10))
                local nc, sc = it.locked and INK_FAINT or INK, it.locked and INK_FAINT or INK_LIGHT
                s.name:SetTextColor(nc[1], nc[2], nc[3])
                s.sub:SetTextColor(sc[1], sc[2], sc[3])
                s.name:SetWidth(sw - 1)
                s.sub:SetWidth(sw)
                s.name:SetText(it.name)
                s.sub:SetText(it.sub)
            end
        end
    end
    return row
end

-- The player's blessings for the Summary page: most given first, then ones you
-- know but haven't given, then the ones still locked, by level.
local function MyBlessings(db)
    local items, seen = {}, {}
    local function Add(e, n)
        seen[e] = true
        local lv = EffectLevel(db, e)
        items[#items + 1] = { icon = EffectIcon(e), ring = TierRing(lv), level = lv,
            name = EffectLabel(e), sub = Num(n) .. " given" }
    end
    for _, e in ipairs(Sorted(GivenByEffect(db))) do Add(e.k, e.n) end

    local spellId = {}
    for _, def in ipairs(C.buffs) do
        local e = def.effect or def.family
        if not def.group and not spellId[e] then spellId[e] = def.ids[1] end
    end
    local _, class = UnitClass("player")
    local myLevel = UnitLevel("player") or 1
    local locked = {}
    for _, b in ipairs((class and C.classBuffs[class]) or {}) do
        local e, need = b[1], b[2]
        if not seen[e] then
            local get = (C_Spell and C_Spell.GetSpellLevelLearned) or GetSpellLevelLearned
            if get and not b.item and spellId[e] then
                local ok, lv = pcall(get, spellId[e])
                if ok and type(lv) == "number" and lv > 1 then need = lv end
            end
            local known
            if b.item then known = myLevel >= need
            else known = ns.KnownEffects and ns.KnownEffects[e] end
            if known then
                Add(e, 0)
            else
                locked[#locked + 1] = { need = need, icon = EffectIcon(e), ring = INK_FAINT,
                    name = EffectLabel(e), locked = true,
                    sub = need > myLevel and ("Unlocked\nat level " .. need) or "Not yet\nlearned" }
            end
        end
    end
    table.sort(locked, function(a, b) return a.need < b.need end)
    for _, it in ipairs(locked) do items[#items + 1] = it end
    return items
end

-- Grid of big numbers with a caption under each.
local function StatGrid(parent, cols, rows, bigSize, rowGap)
    local g = CreateFrame("Frame", nil, parent)
    local cw = PAGE_W / cols
    local ch = bigSize + 30
    g.height = rows * ch + (rows - 1) * (rowGap or 10)
    g:SetSize(PAGE_W, g.height)
    g.cells = {}
    for r = 1, rows do
        for c = 1, cols do
            local cell = CreateFrame("Frame", nil, g)
            cell:SetSize(cw, ch)
            cell:SetPoint("TOPLEFT", (c - 1) * cw, -(r - 1) * (ch + (rowGap or 10)))
            cell.big = Text(cell, "display", bigSize, INK, "CENTER", cw - 2)
            cell.big:SetPoint("TOP", 0, 0)
            cell.lbl = Text(cell, "hand", 10, INK_LIGHT, "CENTER", cw - 4, true)
            cell.lbl:SetPoint("TOP", cell.big, "BOTTOM", 0, -2)
            g.cells[#g.cells + 1] = cell
        end
    end
    -- list: { { n, label }, ... }
    function g:SetCells(list)
        for i, cell in ipairs(self.cells) do
            local e = list[i]
            Visible(cell, e ~= nil)
            if e then
                cell.big:SetText(type(e[1]) == "string" and e[1] or Num(e[1]))
                cell.lbl:SetText(e[2])
            end
        end
    end
    return g
end

-- Vertical layout: every Fill re-places what it shows from the top down.
local function Begin(p) p.y = 0 end
local function Put(p, region, h, gap, x)
    p.y = p.y - (gap or 0)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", p, "TOPLEFT", x or 0, p.y)
    if h == nil then
        h = region.GetStringHeight and math.ceil(region:GetStringHeight()) or region:GetHeight()
    end
    region:Show()
    p.y = p.y - h
end

-- Row separator under list rows.
local function RowLine(row)
    local t = Solid(row, "BORDER", INK_FAINT, 0.35)
    t:SetHeight(1)
    t:SetPoint("BOTTOMLEFT"); t:SetPoint("BOTTOMRIGHT")
    return t
end

---------------------------------------------------------------------------
-- Pages. Each BUILD function creates its widgets once and returns Fill(db).
---------------------------------------------------------------------------
local BUILD = {}

-- Chronicle: given (blue arrow), received (green arrow) and milestones
-- (purple trophy), newest first.
local CHRON_ROWS = 6
local GIVEN_TINT    = Hex("2a4e8a")   -- matches the Given ribbon
local GOT_TINT      = Hex("2f6a2a")   -- matches the Received ribbon
local MILESTONE_TINT = Hex("7a3ab8")

local function InlineIcon(e)
    local icon = e and EffectIcon(e)
    if not icon then return "" end
    return ("|T%s:14:14:0:0:64:64:5:59:5:59|t"):format(icon)
end

local function BuffBit(e, fallback)
    local label = (e and EffectLabel(e)) or fallback or "a buff"
    local icon = InlineIcon(e)
    return icon ~= "" and (icon .. " " .. label) or label
end

local function ChronicleGiven(h)
    local e = EffectOf(h.spell)
    local who = Short(h.target)
    local s = who .. "  " .. BuffBit(e, h.spell)
    local k = h.kind
    if (h.xp or 0) > 0 and (k == "early" or k == "spam" or k == "overwrite" or k == "duplicate") then
        return s .. "  " .. GAIN_CODE .. "+" .. h.xp .. "|r" .. FAINT_CODE .. " (early)|r"
    end
    if k == "spam" or k == "early" then return FAINT_CODE .. who .. "|r  " .. BuffBit(e, h.spell) .. FAINT_CODE .. ", too soon|r" end
    if k == "overwrite" then return s .. FAINT_CODE .. ", replaced a blessing|r" end
    if k == "duplicate" then return s .. FAINT_CODE .. ", already had it|r" end
    if k == "misfit" then return s .. FAINT_CODE .. ", wasted|r" end
    if (h.xp or 0) > 0 then s = s .. "  " .. GAIN_CODE .. "+" .. h.xp .. "|r" end
    if h.poor then s = s .. FAINT_CODE .. " (inefficient)|r" end
    return s
end

local function ChronicleMilestone(m)
    if m.kind == "given" then
        return ("Blessed %s people with %s"):format(Num(m.n), InlineIcon(m.effect) ~= "" and InlineIcon(m.effect) or EffectLabel(m.effect))
    elseif m.kind == "givenTotal" then
        return ("Blessed %s people in all"):format(Num(m.n))
    elseif m.kind == "got" then
        return ("Received %s %s from %s"):format(Ordinal(m.n), BuffBit(m.effect), Short(m.name))
    elseif m.kind == "gotTotal" then
        return ("Received %s buff from %s"):format(Ordinal(m.n), Short(m.name))
    end
    return "A milestone"
end

-- Newest entries across the three lists: { t, mark, tint, text }.
local function ChronicleEntries(db, max)
    local out = {}
    local lists = {
        { list = db.milestones or {}, prio = 3, make = function(m)
            return { t = m.t, mark = "trophy", tint = MILESTONE_TINT, text = ChronicleMilestone(m) } end },
        { list = db.history or {}, prio = 2, make = function(h)
            return { t = h.t, mark = "arrow", flip = true, tint = GIVEN_TINT, text = ChronicleGiven(h) } end },
        { list = db.gotHistory or {}, prio = 1, make = function(g)
            return { t = g.t, mark = "arrow", tint = GOT_TINT, text = Short(g.name) .. "  " .. BuffBit(g.effect) } end },
    }
    local pos = { 1, 1, 1 }
    while #out < max do
        local best
        for i, l in ipairs(lists) do
            local e = l.list[pos[i]]
            if e and (not best or (e.t or 0) > (lists[best].list[pos[best]].t or 0)
                or ((e.t or 0) == (lists[best].list[pos[best]].t or 0) and l.prio > lists[best].prio)) then
                best = i
            end
        end
        if not best then break end
        out[#out + 1] = lists[best].make(lists[best].list[pos[best]])
        pos[best] = pos[best] + 1
    end
    return out
end

local function WhenText(t)
    if not t then return "" end
    if date("%Y%m%d", t) == date("%Y%m%d") then return "Today, " .. date("%H:%M", t) end
    return date("%d %b, %H:%M", t)
end

function BUILD.summary(Lp, Rp)
    -- Left page ------------------------------------------------------------
    local head = CreateFrame("Frame", nil, Lp)
    head:SetSize(PAGE_W, 72)

    -- Rank crest: a white shield texture tinted with the rank's metal.
    local crest = CreateFrame("Frame", nil, head)
    crest:SetSize(62, 72)
    crest:SetPoint("TOPLEFT")
    crest.shield = crest:CreateTexture(nil, "ARTWORK")
    crest.shield:SetSize(72, 72)
    crest.shield:SetPoint("CENTER")
    crest.shield:SetTexture(MEDIA .. "shield")
    crest.letter = Text(crest, "body", 24, Hex("2b2f33"), "CENTER")
    crest.letter:SetPoint("CENTER", 0, 4)

    local deeds = Text(head, "handItalic", 11, INK_LIGHT, "LEFT", PAGE_W - 76)
    deeds:SetPoint("TOPLEFT", 76, -12)
    local rankName = Text(head, "display", 19, INK, "LEFT", PAGE_W - 76)
    rankName:SetPoint("TOPLEFT", 76, -27)
    local renown = Text(head, "hand", 11, INK_LIGHT, "LEFT", PAGE_W - 76)
    renown:SetPoint("TOPLEFT", 76, -52)

    local rankBar = Bar(Lp, PAGE_W, 6, GILT)
    local rankLabels = CreateFrame("Frame", nil, Lp)
    rankLabels:SetSize(PAGE_W, 11)
    local segs = #C.ranks - 1
    -- Where each rank sits on the bar (0 to 1): even steps, with a longer last
    -- one, since the last label is right-aligned and needs the room.
    local step = 0.9 / segs
    local function RankPos(i)
        if i >= #C.ranks then return 1 end
        return (i - 1) * step
    end
    for i = 2, #C.ranks do
        -- Notch at the threshold, reaching a little past the bar.
        local notch = Solid(rankBar, "OVERLAY", INK, 0.8)
        notch:SetSize(1, 10)
        notch:SetPoint("CENTER", rankBar, "LEFT", math.min(PAGE_W * RankPos(i), PAGE_W - 0.5), 0)
        local fs = Text(rankLabels, "body", 9, INK_LIGHT, i == #C.ranks and "RIGHT" or "CENTER")
        if i == #C.ranks then
            fs:SetPoint("TOPRIGHT", 0, 0)
        else
            fs:SetPoint("TOP", rankLabels, "TOPLEFT", PAGE_W * RankPos(i), 0)
        end
        fs:SetText(C.ranks[i].name)
    end

    local manaSec = SecTitle(Lp, "Of mana spent")
    local manaBar = Bar(Lp, PAGE_W, 6, MANA_INK)
    local manaLabels = CreateFrame("Frame", nil, Lp)
    manaLabels:SetSize(PAGE_W, 11)
    local manaFrom = Text(manaLabels, "body", 9, MANA_INK, "LEFT")
    manaFrom:SetPoint("TOPLEFT", 0, 0)
    local manaTo = Text(manaLabels, "body", 9, INK_LIGHT, "RIGHT")
    manaTo:SetPoint("TOPRIGHT", 0, 0)
    local manaText = Text(Lp, "hand", 12, INK, "LEFT", PAGE_W, true)
    local chronSec = SecTitle(Lp, "Chronicle")
    local chron = {}
    for i = 1, CHRON_ROWS do
        local r = CreateFrame("Frame", nil, Lp)
        r:SetSize(PAGE_W, 17)
        r.mark = r:CreateTexture(nil, "ARTWORK")
        r.mark:SetSize(13, 13)
        r.mark:SetPoint("LEFT", 0, 1)
        r.line = Text(r, "hand", 12, INK, "LEFT", PAGE_W - 18)
        r.line:SetPoint("LEFT", 18, 1)
        -- Hover for the time (no room for a timestamp column).
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            if not self.when then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(self.when, 1, 1, 1)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        chron[i] = r
    end
    local chronEmpty = Empty(Lp)

    -- Right page -----------------------------------------------------------
    local blessOrn = Ornament(Rp, "Blessings")
    local medals = MedalRow(Rp, true)
    local medalsEmpty = Empty(Rp)
    local deedsOrn = Ornament(Rp, "Deeds")
    local deedsGrid = StatGrid(Rp, 3, 2, 17, 10)
    local gratOrn = Ornament(Rp, "Gratitude")
    local gratText = Text(Rp, "hand", 12, INK, "CENTER", PAGE_W - 16, true)

    return function(db)
        -- Left
        local idx, rank, nextRank = L.RankFor(db.xp, C.ranks)
        local metal = METAL[rank.name] or METAL_NONE
        crest.shield:SetVertexColor(metal[1][1], metal[1][2], metal[1][3])
        crest.letter:SetText(idx == 1 and "?" or rank.name:sub(1, 1))
        deeds:SetText(("The deeds of %s,"):format((ns.PlayerFullName and ns.PlayerFullName()) or UnitName("player") or "you"))
        rankName:SetText(idx == 1 and "Not yet ranked" or (rank.name .. " Buff Master"))
        if nextRank then
            renown:SetText(("%s renown · %s at %s"):format(Num(db.xp), nextRank.name, Num(nextRank.xp)))
        else
            renown:SetText(Num(db.xp) .. " renown · the highest rank")
        end
        local frac = 1
        if nextRank then
            local from, to = RankPos(idx), RankPos(idx + 1)
            frac = from + (to - from) * (db.xp - rank.xp) / (nextRank.xp - rank.xp)
        end

        Begin(Lp)
        Put(Lp, head, 72)
        Put(Lp, rankBar, 6, 10)
        rankBar:SetFrac(frac)
        Put(Lp, rankLabels, 11, 4)

        Put(Lp, manaSec, 14, 10)
        local spent = db.manaSpent or 0
        -- Mana tier bar: progress from the current tier to the next one.
        local _, tier, nextTier = L.RankFor(spent, C.manaRanks)
        manaBar:SetFrac(nextTier and ((spent - tier.xp) / (nextTier.xp - tier.xp)) or 1)
        manaFrom:SetText(tier.name)
        manaTo:SetText(nextTier and (nextTier.name .. " at " .. Num(nextTier.xp)) or "the last tier")
        Put(Lp, manaBar, 6, 4)
        Put(Lp, manaLabels, 11, 3)
        if spent > 0 then
            manaText:SetText(("%s mana poured into others, about %s."):format(Num(spent), Potions(spent)))
        else
            manaText:SetText(LIGHT_CODE .. "No mana spent on others yet.|r")
        end
        Put(Lp, manaText, nil, 4)

        Put(Lp, chronSec, 14, 10)
        local entries = ChronicleEntries(db, CHRON_ROWS)
        local n = #entries
        for i, r in ipairs(chron) do
            local e = entries[i]
            if e then
                r.mark:SetTexture(MEDIA .. e.mark)
                -- Given arrows point left, received ones right.
                if e.flip then r.mark:SetTexCoord(1, 0, 0, 1) else r.mark:SetTexCoord(0, 1, 0, 1) end
                r.mark:SetVertexColor(e.tint[1], e.tint[2], e.tint[3])
                r.line:SetText(e.text)
                r.when = WhenText(e.t)
                Put(Lp, r, 17, i == 1 and 3 or 0)
            else
                r:Hide()
            end
        end
        if n == 0 then
            chronEmpty:SetText("No blessings given yet. The road is full of strangers.")
            Put(Lp, chronEmpty, nil, 3)
        else
            chronEmpty:Hide()
        end

        -- Right
        Begin(Rp)
        Put(Rp, blessOrn, 14)
        local items = MyBlessings(db)
        if #items > 0 then
            medals:SetItems(items)
            Put(Rp, medals, 82, 10)
            medalsEmpty:Hide()
        else
            medals:Hide()
            medalsEmpty:SetText("No blessings given yet. The road is full of strangers.")
            Put(Rp, medalsEmpty, nil, 12)
        end

        Put(Rp, deedsOrn, 14, 12)
        deedsGrid:SetCells({
            { db.total, "blessings given" }, { db.strangerCount, "strangers aided" },
            { db.swimRescues, "saved from drowning" }, { db.smartPicks, "wise choices" },
            { db.peerCount, "fellow Masters met" },
            { math.floor((db.buffSeconds or 0) / 3600), "hours of blessings" },
        })
        Put(Rp, deedsGrid, deedsGrid.height, 10)

        Put(Rp, gratOrn, 14, 18)
        local thanked = db.thanksReceived or 0
        local s = thanked == 0 and "No one has thanked you yet." or ("Thanked " .. Times(thanked) .. ".")
        local rated = RatedClasses(db)
        if #rated >= 2 then
            s = s .. (" The %s remember you best; the %s rarely look back."):format(
                Plural(rated[1].class):lower(), Plural(rated[#rated].class):lower())
        elseif #rated == 1 then
            s = s .. (" The %s remember you best."):format(Plural(rated[1].class):lower())
        end
        gratText:SetText(s)
        Put(Rp, gratText, nil, 8, 8)
    end
end

local TIER_ORDER = { "stranger", "guild", "party", "instance" }
-- "45m", "12h 30m", "240h"
local function ShortTime(secs)
    local m = math.floor(secs / 60)
    local h = math.floor(m / 60)
    if h == 0 then return m .. "m" end
    if h >= 100 or m % 60 == 0 then return Num(h) .. "h" end
    return h .. "h " .. (m % 60) .. "m"
end

local TIER_LABEL = {
    stranger = "Strangers", guild = "Guildmates",
    party = "In a Party", instance = "In a Dungeon",
}

function BUILD.given(Lp, Rp)
    -- Left page ------------------------------------------------------------
    local title = Text(Lp, "display", 16, INK, "CENTER", PAGE_W)
    title:SetText("Blessings bestowed")
    local sub = Text(Lp, "hand", 11, INK_LIGHT, "CENTER", PAGE_W, true)
    sub:SetText("Each blessing ranks up the more you use it.")
    local ROW_H = 43
    local rows = {}
    for i = 1, 5 do
        local r = CreateFrame("Frame", nil, Lp)
        r:SetSize(PAGE_W, ROW_H)
        r.medal = Medal(r, 34, false)
        r.medal:SetPoint("LEFT", 0, 0)
        r.level = Text(r, "hand", 11, INK, "RIGHT")
        r.level:SetPoint("TOPRIGHT", 0, -6)
        r.name = Text(r, "body", 12, INK, "LEFT")
        r.name:SetPoint("TOPLEFT", 44, -6)
        r.name:SetPoint("RIGHT", r.level, "LEFT", -6, 0)
        r.bar = Bar(r, PAGE_W - 44, 4)
        r.bar:SetPoint("TOPLEFT", 44, -23)
        r.detail = Text(r, "hand", 10, INK_LIGHT, "LEFT", PAGE_W - 44)
        r.detail:SetPoint("TOPLEFT", 44, -31)
        RowLine(r)
        rows[i] = r
    end
    local empty = Empty(Lp)

    -- Level colour legend: white -> green -> blue -> purple -> orange, one
    -- segment per colour, with the level each one starts at underneath.
    local LEGEND = { 1, 5, 10, 15, 25 }
    local legend = CreateFrame("Frame", nil, Lp)
    legend:SetSize(PAGE_W, 22)
    legend:SetPoint("BOTTOMLEFT", Lp, "BOTTOMLEFT", 0, 0)   -- always at the foot of the page
    local segW = (PAGE_W - 4 * 3) / #LEGEND
    for i, lv in ipairs(LEGEND) do
        local x = (i - 1) * (segW + 3)
        local edge = Solid(legend, "BORDER", INK, 0.55)
        edge:SetSize(segW, 7)
        edge:SetPoint("TOPLEFT", x, 0)
        local fill = Solid(legend, "ARTWORK", TierRing(lv), 1)
        fill:SetPoint("TOPLEFT", edge, "TOPLEFT", 1, -1)
        fill:SetPoint("BOTTOMRIGHT", edge, "BOTTOMRIGHT", -1, 1)
        local lbl = Text(legend, "body", 9, INK_LIGHT, "LEFT")
        lbl:SetPoint("TOPLEFT", edge, "BOTTOMLEFT", 0, -3)
        lbl:SetText(i == #LEGEND and ("Lvl " .. lv .. "+") or ("Lvl " .. lv))
    end

    -- Buff time given, split by buff: icon with its time underneath.
    local TIME_MAX, TIME_H = 6, 30
    local timeOrn = Ornament(Lp, "")
    local timeRow = CreateFrame("Frame", nil, Lp)
    timeRow:SetSize(PAGE_W, TIME_H)
    local timeCells = {}
    for i = 1, TIME_MAX do
        local c = CreateFrame("Frame", nil, timeRow)
        c.icon = c:CreateTexture(nil, "ARTWORK")
        c.icon:SetSize(16, 16)
        c.icon:SetPoint("TOP", 0, 0)
        c.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        c.time = Text(c, "hand", 10, INK, "CENTER")
        c.time:SetPoint("TOP", c.icon, "BOTTOM", 0, -2)
        timeCells[i] = c
    end
    local timeStrip = Delight(Lp)

    -- Right page -----------------------------------------------------------
    local aidedOrn = Ornament(Rp, "Heroes Buffed")
    local tierGrid = CreateFrame("Frame", nil, Rp)
    local BAR_H, BAR_W = 56, 36
    local CHART_H = 14 + BAR_H + 16   -- number, bar, label
    tierGrid:SetSize(PAGE_W, CHART_H)
    local base = Solid(tierGrid, "BORDER", INK, 0.5)
    base:SetHeight(1)
    base:SetPoint("BOTTOMLEFT", 0, 15); base:SetPoint("BOTTOMRIGHT", 0, 15)
    local cellW = PAGE_W / #TIER_ORDER
    local cells = {}
    for i, t in ipairs(TIER_ORDER) do
        local c = CreateFrame("Frame", nil, tierGrid)
        c:SetSize(cellW, CHART_H)
        c:SetPoint("TOPLEFT", (i - 1) * cellW, 0)
        c.fill = Solid(c, "ARTWORK", GILT, 1)
        c.fill:SetWidth(BAR_W)
        c.fill:SetPoint("BOTTOM", 0, 16)
        c.count = Text(c, "body", 11, INK, "CENTER")
        c.count:SetPoint("BOTTOM", c.fill, "TOP", 0, 2)
        c.label = Text(c, "hand", 10, INK_LIGHT, "CENTER")
        c.label:SetPoint("BOTTOM", 0, 0)
        c.label:SetText(TIER_LABEL[t])
        c:EnableMouse(true)
        c:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(TIER_LABEL[t], 1, 0.82, 0)
            GameTooltip:AddLine((C.xp[t] or 0) .. " renown per buff", 1, 1, 1)
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
        cells[t] = c
    end
    local unique = Text(Rp, "hand", 10, INK_LIGHT, "CENTER", PAGE_W, true)
    local aidedEmpty = Empty(Rp)

    -- How each blessing landed: one row per blessing, one column per outcome.
    local OUTCOMES = {
        { k = "fresh",   label = "Fresh", w = 32, color = Hex("2f6a2a"), tip = "They didn't have this buff." },
        { k = "ontime",  label = "On time", w = 42, color = Hex("2f6a2a"),
          tip = "Efficient refresh: 5 minutes or less was left (for short buffs, less than half)." },
        { k = "upgrade", label = "Upgrade", w = 46, color = MANA_INK, tip = "Your higher rank replaced a lower rank." },
        { k = "early",   label = "Early", w = 32, color = INK,
          tip = "Plenty of time was left on it, or it replaced another of your blessings. Earns less XP the more time was left." },
        { k = "inefficient", label = "Inefficient", w = 54, color = INK,
          tip = "You could have given a better blessing they didn't have, like Might on a mage instead of Wisdom or Kings. Earns half XP." },
        { k = "spam",    label = "Spam", w = 34, color = RUBRIC, tip = "Cast again within a minute of the last one." },
        { k = "wasted",  label = "Wasted", w = 40, color = RUBRIC, tip = "A mana buff on someone with no mana." },
    }
    local OUT_ICON, OUT_ROW, OUT_MAX = 24, 19, 6
    -- Some outcomes can only happen to certain buffs.
    local function CanBe(k, effect)
        if k == "wasted" then return effectManaOnly[effect] end
        if k == "inefficient" then return C.poorFit[effect] end
        return true
    end
    local outOrn = Ornament(Rp, "How they landed")
    local outEmpty = Empty(Rp)
    local outHead = CreateFrame("Frame", nil, Rp)
    outHead:SetSize(PAGE_W, 13)
    local outLabels = {}
    for i, o in ipairs(OUTCOMES) do
        local c = CreateFrame("Frame", nil, outHead)
        c.text = Text(c, "hand", 10, INK_LIGHT, "CENTER")
        c.text:SetPoint("TOP")
        c.text:SetText(o.label)
        c:EnableMouse(true)
        c:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(o.label, 1, 0.82, 0)
            GameTooltip:AddLine(o.tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
        outLabels[i] = c
    end
    local outRows = {}
    for i = 1, OUT_MAX do
        local r = CreateFrame("Frame", nil, Rp)
        r:SetSize(PAGE_W, OUT_ROW)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(15, 15)
        r.icon:SetPoint("LEFT", 2, 0)
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.cells = {}
        for j in ipairs(OUTCOMES) do r.cells[j] = Text(r, "body", 11, INK, "CENTER") end
        r:EnableMouse(true)
        r:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(self.label, 1, 0.82, 0)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        RowLine(r)
        outRows[i] = r
    end
    local wasteStrip = Delight(Rp)

    return function(db)
        EffectData()
        -- Left
        Begin(Lp)
        Put(Lp, title, 20)
        Put(Lp, sub, nil, 0)
        local list = Sorted(GivenByEffect(db))
        for i, r in ipairs(rows) do
            local e = list[i]
            if e then
                local lv, into, need = EffectLevel(db, e.k)
                local mana = db.manaByEffect and db.manaByEffect[e.k] or 0
                r.medal:Set(EffectIcon(e.k), TierRing(lv))
                r.name:SetText(effectName[e.k] or EffectLabel(e.k))
                r.level:SetText("Level " .. lv)
                r.bar:SetFrac(into / need, LevelInk(lv))
                r.detail:SetText(("%s given · %s mana · %s / %s to level %d"):format(
                    Num(e.n), Num(mana), Num(into), Num(need), lv + 1))
                Put(Lp, r, ROW_H, i == 1 and 6 or 0)
            else
                r:Hide()
            end
        end
        if #list == 0 then
            empty:SetText("No blessings given yet. The road is full of strangers.")
            Put(Lp, empty, nil, 8)
            legend:Hide()
        else
            empty:Hide()
            legend:Show()
        end

        -- Time split. The total is the sum of the parts, so they always agree.
        local times, secs = Sorted(db.timeByEffect), 0
        for _, e in ipairs(times) do secs = secs + e.n end
        if #times > 0 then
            timeOrn.text:SetText("Total buff time: " .. ShortTime(secs))
            Put(Lp, timeOrn, 14, 6)
            Put(Lp, timeRow, TIME_H, 4)
            local shown = math.min(#times, TIME_MAX)
            local w = PAGE_W / shown
            for i, c in ipairs(timeCells) do
                local e = times[i]
                Visible(c, e ~= nil)
                if e then
                    c:SetSize(w, TIME_H)
                    c:ClearAllPoints()
                    c:SetPoint("TOPLEFT", (i - 1) * w, 0)
                    c.icon:SetTexture(EffectIcon(e.k) or QUESTION)
                    c.time:SetText(ShortTime(e.n))
                end
            end
        else
            timeOrn:Hide()
            timeRow:Hide()
        end

        local d = C.delights.given_time
        if secs >= d.min then
            local days = secs / 86400
            local cmp = ""
            if days >= 30 / 24 then
                local n = math.floor(days)
                cmp = n == 1 and "That's more than a full day." or ("That's " .. n .. " full days.")
            elseif secs >= 20 * 3600 then
                cmp = "You've kept the realm buffed for nearly a full day."
            end
            local line = d.text:format(HoursMinutes(secs), cmp):gsub("%s+$", "")
            -- Only when it fits above the colour legend.
            local h = timeStrip:SetLine(line)
            if -Lp.y + 8 + h + 6 <= Lp:GetHeight() - 22 then
                Put(Lp, timeStrip, h, 8)
            else
                timeStrip:Hide()
            end
        else
            timeStrip:Hide()
        end

        -- Right
        Begin(Rp)
        Put(Rp, aidedOrn, 14)
        if (db.total or 0) > 0 then
            local max = 1
            for _, t in ipairs(TIER_ORDER) do max = math.max(max, (db.byTier and db.byTier[t]) or 0) end
            for _, t in ipairs(TIER_ORDER) do
                local n = (db.byTier and db.byTier[t]) or 0
                local c = cells[t]
                c.count:SetText(Num(n))
                c.fill:SetHeight(math.max(1, BAR_H * n / max))
                local col = n > 0 and INK or INK_FAINT
                c.count:SetTextColor(col[1], col[2], col[3])
            end
            Put(Rp, tierGrid, CHART_H, 6)
            aidedEmpty:Hide()
            local heroes = db.heroCount or 0
            unique:SetText(heroes == 1 and "1 unique hero buffed" or (Num(heroes) .. " unique heroes buffed"))
            Put(Rp, unique, nil, 6)
        else
            tierGrid:Hide()
            unique:Hide()
            aidedEmpty:SetText("No one aided yet. The road is full of strangers.")
            Put(Rp, aidedEmpty, nil, 10)
        end

        Put(Rp, outOrn, 14, 12)
        local landed = Sorted(db.outcomes, function(o)
            local n = 0
            for _, v in pairs(o) do n = n + v end
            return n
        end)
        Visible(outHead, #landed > 0)
        Visible(outEmpty, #landed == 0)
        if #landed == 0 then
            outEmpty:SetText("Nothing yet. Every blessing you cast is tallied here.")
            Put(Rp, outEmpty, nil, 8)
        else
            -- A column only exists if one of these buffs can land that way.
            local show, totalW, colX, colW = {}, 0, {}, {}
            for j, o in ipairs(OUTCOMES) do
                for i = 1, math.min(#landed, OUT_MAX) do
                    if CanBe(o.k, landed[i].k) or (landed[i].v[o.k] or 0) > 0 then show[j] = true end
                end
                if show[j] then totalW = totalW + o.w end
            end
            local x = OUT_ICON
            for j, c in ipairs(outLabels) do
                Visible(c, show[j])
                if show[j] then
                    colX[j], colW[j] = x, OUTCOMES[j].w * (PAGE_W - OUT_ICON) / totalW
                    x = x + colW[j]
                    c:SetSize(colW[j], 13)
                    c:ClearAllPoints()
                    c:SetPoint("TOPLEFT", colX[j], 0)
                end
            end
            Put(Rp, outHead, 13, 6)
            for i, r in ipairs(outRows) do
                local e = landed[i]
                if e then
                    r.icon:SetTexture(EffectIcon(e.k) or QUESTION)
                    r.label = effectName[e.k] or EffectLabel(e.k)
                    for j, fs in ipairs(r.cells) do
                        local o = OUTCOMES[j]
                        local n = e.v[o.k] or 0
                        Visible(fs, show[j])
                        if show[j] then
                            fs:SetWidth(colW[j])
                            fs:ClearAllPoints()
                            fs:SetPoint("LEFT", colX[j], 0)
                        end
                        if n == 0 and not CanBe(o.k, e.k) then
                            fs:SetText("")   -- can't happen to this buff
                        else
                            fs:SetText(Num(n))
                        end
                        local col = n > 0 and o.color or INK_FAINT
                        fs:SetTextColor(col[1], col[2], col[3])
                    end
                    Put(Rp, r, OUT_ROW, i == 1 and 2 or 0)
                end
            end
        end
        for i, r in ipairs(outRows) do
            if not landed[i] then r:Hide() end
        end

        local wasted = db.manaWasted or 0
        local dw = C.delights.given_wasted
        if wasted >= dw.min then
            -- Only when it fits above the page number.
            local h = wasteStrip:SetLine(dw.text:format(Num(wasted), Potions(wasted)))
            if -Rp.y + 8 + h <= Rp:GetHeight() then
                Put(Rp, wasteStrip, h, 8)
            else
                wasteStrip:Hide()
            end
        else
            wasteStrip:Hide()
        end
    end
end

function BUILD.received(Lp, Rp)
    -- Left page ------------------------------------------------------------
    local title = Text(Lp, "display", 16, INK, "CENTER", PAGE_W)
    title:SetText("Kindness returned")
    local hero = CreateFrame("Frame", nil, Lp)
    hero:SetSize(PAGE_W, 34)
    hero.big = Text(hero, "display", 30, INK, "LEFT")
    hero.big:SetPoint("BOTTOMLEFT", 0, 0)
    hero.cap = Text(hero, "hand", 12, INK_LIGHT, "LEFT")
    hero.cap:SetPoint("BOTTOMLEFT", hero.big, "BOTTOMRIGHT", 8, 4)
    hero.cap:SetText("blessings from other players")
    local patronsSec = SecTitle(Lp, "Your patrons")
    local rows = {}
    for i = 1, 4 do
        local r = CreateFrame("Frame", nil, Lp)
        r:SetSize(PAGE_W, 40)
        r.medal = Medal(r, 28, false)
        r.medal:SetPoint("LEFT", 0, 0)
        r.total = Text(r, "display", 13, INK, "RIGHT")
        r.total:SetPoint("TOPRIGHT", 0, -5)
        r.name = Text(r, "body", 12, INK, "LEFT")
        r.name:SetPoint("TOPLEFT", 38, -6)
        r.name:SetPoint("RIGHT", r.total, "LEFT", -6, 0)
        r.detail = Text(r, "hand", 10, INK_LIGHT, "LEFT", PAGE_W - 38)
        r.detail:SetPoint("TOPLEFT", 38, -23)
        RowLine(r)
        rows[i] = r
    end
    local empty = Empty(Lp)
    local patronStrip = Delight(Lp)

    -- Right page -----------------------------------------------------------
    -- Every buff you can receive, received or not (greyed out at 0).
    local recvOrn = Ornament(Rp, "Blessings received")
    local CELL_H, COLS = 66, 4
    local grid = CreateFrame("Frame", nil, Rp)
    grid:SetWidth(PAGE_W)
    grid.cells = {}
    local cw = PAGE_W / COLS
    local function Cell(i)
        local c = grid.cells[i]
        if c then return c end
        c = CreateFrame("Frame", nil, grid)
        c:SetSize(cw, CELL_H)
        c:SetPoint("TOPLEFT", ((i - 1) % COLS) * cw, -math.floor((i - 1) / COLS) * CELL_H)
        c.medal = Medal(c, 28, false)
        c.medal:SetPoint("TOP", 0, -1)
        c.name = Text(c, "body", 10, INK, "CENTER", cw - 2)
        c.name:SetPoint("TOP", c.medal, "BOTTOM", 0, -3)
        c.got = Text(c, "hand", 10, INK_LIGHT, "CENTER", cw - 2)
        c.got:SetPoint("TOP", c.name, "BOTTOM", 0, -1)
        c.self = Text(c, "hand", 9, INK_FAINT, "CENTER", cw - 2)
        c.self:SetPoint("TOP", c.got, "BOTTOM", 0, -1)
        -- Full name on hover (long names are cut short).
        c:EnableMouse(true)
        c:SetScript("OnEnter", function(self)
            if not self.label then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(self.label, 1, 0.82, 0)
            GameTooltip:AddLine(self.tip, 1, 1, 1)
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
        grid.cells[i] = c
        return c
    end
    local effectStrip = Delight(Rp)

    return function(db)
        EffectData()
        -- Left
        Begin(Lp)
        Put(Lp, title, 20)
        hero.big:SetText(Num(db.gotTotal or 0))
        Put(Lp, hero, 34, 4)
        Put(Lp, patronsSec, 14, 10)
        local top = Sorted(db.gotFrom, function(p) return p.total or 0 end)
        for i, r in ipairs(rows) do
            local e = top[i]
            if e then
                local p = e.v
                r.medal:SetClass(p.class)
                local cls = p.class and ClassLabel(p.class):lower() or ""
                r.name:SetText((p.name or "?") .. "  " .. LIGHT_CODE .. cls .. "|r")
                r.total:SetText(Num(p.total))
                local parts = {}
                for _, b in ipairs(Sorted(p.byEffect)) do
                    parts[#parts + 1] = EffectLabel(b.k) .. " " .. b.n
                end
                r.detail:SetText(table.concat(parts, ", "))
                Put(Lp, r, 40, i == 1 and 3 or 0)
            else
                r:Hide()
            end
        end
        if #top == 0 then
            empty:SetText("No one has buffed you yet.")
            Put(Lp, empty, nil, 3)
            patronStrip:Hide()
        else
            local p = top[1].v
            local secs = 0
            for e, n in pairs(p.byEffect or {}) do secs = secs + n * (effectDur[e] or 0) end
            local d = C.delights.recv_patron
            if secs >= d.min then
                Put(Lp, patronStrip, patronStrip:SetLine(d.text:format(p.name or "?", math.floor(secs / 3600))), 12)
            else
                patronStrip:Hide()
            end
            empty:Hide()
        end

        -- Right
        Begin(Rp)
        Put(Rp, recvOrn, 14)
        local got = Sorted(db.gotByEffect)
        local _, myClass = UnitClass("player")
        local noMana = myClass and C.noManaClasses[myClass]
        local shown = 0
        for _, e in ipairs(effectOrder) do
            if not (noMana and effectManaOnly[e]) then
                shown = shown + 1
                local c = Cell(shown)
                local n = (db.gotByEffect or {})[e] or 0
                local own = (db.selfByEffect or {})[e] or 0
                -- Greyed out only if you've never had it at all (others or yourself).
                local active = n > 0 or own > 0
                c.medal:Set(EffectIcon(e), n > 0 and GILT or (active and INK_LIGHT or INK_FAINT))
                if c.medal.icon.SetDesaturated then c.medal.icon:SetDesaturated(not active) end
                c.medal:SetAlpha(active and 1 or 0.45)
                c.label = effectName[e] or EffectLabel(e)
                c.name:SetText(EffectLabel(e))
                local col = active and INK or INK_FAINT
                c.name:SetTextColor(col[1], col[2], col[3])
                c.got:SetText(n > 0 and (Num(n) .. " received") or (own > 0 and "none from others" or "none yet"))
                c.self:SetText(own > 0 and ("(" .. Num(own) .. " self cast)") or "")
                c.tip = ("%s from other players%s"):format(Num(n),
                    own > 0 and (", " .. Num(own) .. " cast on yourself") or "")
                c:Show()
            end
        end
        for i = shown + 1, #grid.cells do grid.cells[i]:Hide() end
        local rowsUsed = math.ceil(shown / COLS)
        grid:SetHeight(rowsUsed * CELL_H)
        Put(Rp, grid, rowsUsed * CELL_H, 10)

        local d = C.delights.recv_effect
        local first = got[1]
        local line = first and first.n >= d.min and d.text[first.k]
        if line then
            local hours = math.floor(first.n * (effectDur[first.k] or 0) / 3600)
            Put(Rp, effectStrip, effectStrip:SetLine(line:format(first.n, hours)), 14)
        else
            effectStrip:Hide()
        end
    end
end

-- Debts of kindness: who has given more, you or them?
local function DebtLines(db)
    local all = {}
    local function add(t) for k in pairs(t or {}) do all[k] = true end end
    add(db.byClass); add(db.gotByClass)
    local list = {}
    for c in pairs(all) do
        local g, r = (db.byClass and db.byClass[c]) or 0, (db.gotByClass and db.gotByClass[c]) or 0
        list[#list + 1] = { class = c, given = g, got = r, sum = g + r }
    end
    table.sort(list, function(a, b) return a.sum > b.sum end)
    local out = {}
    for i = 1, math.min(3, #list) do
        local e = list[i]
        local name = Plural(e.class)
        if e.got == 0 and e.given >= 10 then
            out[#out + 1] = name .. " owe you everything."
        elseif e.got > 0 and e.got >= 1.5 * e.given then
            out[#out + 1] = ("%s have blessed you %s; you've blessed them %s."):format(name, Times(e.got), Num(e.given))
        elseif e.got > 0 and e.given > 0 and math.abs(e.got - e.given) <= 0.25 * math.max(e.got, e.given) then
            out[#out + 1] = ("%s are nearly square, %s to %s."):format(name, Num(e.got), Num(e.given))
        end
    end
    return out
end

function BUILD.classes(Lp, Rp)
    -- Left page ------------------------------------------------------------
    local title = Text(Lp, "display", 16, INK, "CENTER", PAGE_W)
    title:SetText("Whom you serve")
    local sub = Text(Lp, "hand", 11, INK_LIGHT, "CENTER", PAGE_W)
    sub:SetText("Blessings given, and how often they thanked you.")
    local rows = {}
    for i = 1, 5 do
        local r = CreateFrame("Frame", nil, Lp)
        r:SetSize(PAGE_W, 40)
        r.medal = Medal(r, 24, false)
        r.medal:SetPoint("LEFT", 0, 0)
        r.count = Text(r, "display", 13, INK, "RIGHT")
        r.count:SetPoint("TOPRIGHT", 0, -4)
        r.name = Text(r, "body", 12, INK, "LEFT")
        r.name:SetPoint("TOPLEFT", 34, -5)
        r.name:SetPoint("RIGHT", r.count, "LEFT", -6, 0)
        r.bar = Bar(r, PAGE_W - 34, 4)
        r.bar:SetPoint("TOPLEFT", 34, -21)
        r.detail = Text(r, "hand", 10, INK_LIGHT, "LEFT", PAGE_W - 34)
        r.detail:SetPoint("TOPLEFT", 34, -28)
        RowLine(r)
        rows[i] = r
    end
    local empty = Empty(Lp)
    local countNote = Footnote(Lp)
    countNote:SetPoint("BOTTOMLEFT", Lp, "BOTTOMLEFT", 0, 4)
    countNote:SetText(("*Totals count every blessing that earned XP, even early and inefficient ones. "
        .. "Blessing the same person again within %d minutes is still one chance to thank you."):format(C.thanksWindow / 60))

    -- Right page -----------------------------------------------------------
    local gratOrn = Ornament(Rp, "Gratitude")
    local podium = CreateFrame("Frame", nil, Rp)
    podium:SetSize(PAGE_W, 122)
    -- Columns left to right: 2nd, 1st, 3rd place.
    local PLACE = {
        { rank = 2, block = 34, circle = 30, size = 11, metal = METAL.Silver },
        { rank = 1, block = 48, circle = 36, size = 12, metal = METAL.Gold },
        { rank = 3, block = 24, circle = 28, size = 11, metal = METAL.Bronze },
    }
    local cols = {}
    for k, pl in ipairs(PLACE) do
        local col = CreateFrame("Frame", nil, podium)
        col:SetSize(84, 122)
        col:SetPoint("BOTTOMLEFT", 16 + (k - 1) * 94, 0)
        col.block = col:CreateTexture(nil, "ARTWORK")
        col.block:SetSize(84, pl.block)
        col.block:SetPoint("BOTTOM")
        Gradient(col.block, "VERTICAL", pl.metal[2], 1, pl.metal[1], 1)
        col.pct = Text(col, "hand", 10, INK_LIGHT, "CENTER", 84)
        col.pct:SetPoint("BOTTOM", col.block, "TOP", 0, 4)
        col.name = Text(col, "body", pl.size, INK, "CENTER", 84)
        col.name:SetPoint("BOTTOM", col.pct, "TOP", 0, 2)
        col.medal = Medal(col, pl.circle, false)
        col.medal:SetPoint("BOTTOM", col.name, "TOP", 0, 3)
        col.place = pl
        cols[k] = col
    end
    local podiumEmpty = Empty(Rp)
    local leastStrip = Delight(Rp)
    local debtOrn = Ornament(Rp, "Debts of kindness")
    local debtText = Text(Rp, "hand", 12, INK, "CENTER", PAGE_W - 12, true)
    local foot = Footnote(Rp)
    foot:SetText("Classes need 3 blessings before they are ranked.")

    return function(db)
        -- Left
        Begin(Lp)
        Put(Lp, title, 20)
        Put(Lp, sub, nil, 0)
        local list = Sorted(db.byClass)
        local max = list[1] and list[1].n or 1
        for i, r in ipairs(rows) do
            local e = list[i]
            if e then
                local th = db.thanksByClass and db.thanksByClass[e.k] or {}
                local got = db.gotByClass and db.gotByClass[e.k] or 0
                r.medal:SetClass(e.k)
                r.name:SetText(Plural(e.k))
                r.count:SetText(Num(e.n))
                r.bar:SetFrac(e.n / max)
                r.detail:SetText(("thanked you %d of %d times* · they buffed you %s"):format(
                    th.thanks or 0, th.opps or 0, Num(got)))
                Put(Lp, r, 40, i == 1 and 6 or 0)
            else
                r:Hide()
            end
        end
        if #list == 0 then
            empty:SetText("No blessings given yet. The road is full of strangers.")
            Put(Lp, empty, nil, 6)
        else
            empty:Hide()
        end
        Visible(countNote, #list > 0)

        -- Right
        Begin(Rp)
        Put(Rp, gratOrn, 14)
        local rated = RatedClasses(db)
        if #rated > 0 then
            for _, col in ipairs(cols) do
                local e = rated[col.place.rank]
                Visible(col, e ~= nil)
                if e then
                    col.medal:SetClass(e.class)
                    col.name:SetText(Plural(e.class))
                    col.pct:SetText(Pct(e.thanks, e.opps) .. "%" .. (col.place.rank == 1 and ", most grateful" or ""))
                end
            end
            Put(Rp, podium, 122, 8)
            podiumEmpty:Hide()
        else
            podium:Hide()
            podiumEmpty:SetText("Needs at least 3 blessings on a class to rank it.")
            Put(Rp, podiumEmpty, nil, 8)
        end

        leastStrip:Hide()
        if #rated >= 2 then
            local least = rated[#rated]
            local given = (db.byClass and db.byClass[least.class]) or 0
            local dr, dl = C.delights.class_rogue, C.delights.class_least
            local line
            if least.class == dr.class and given >= dr.minGiven and least.rate <= dr.maxRate then
                line = dr.text:format(given, Times(least.thanks))
            else
                line = dl.text:format(Plural(least.class), given, Times(least.thanks))
            end
            Put(Rp, leastStrip, leastStrip:SetLine(line), 12)
        end

        Put(Rp, debtOrn, 14, 16)
        local debts = DebtLines(db)
        debtText:SetText(#debts > 0 and table.concat(debts, " ") or (LIGHT_CODE .. "No debts either way yet.|r"))
        Put(Rp, debtText, nil, 8, 6)
        Put(Rp, foot, nil, 8)
    end
end

-- How the add-on works. Numbers come from Config, so they stay true if tuned.
function BUILD.info(Lp, Rp)
    local GOOD, MEH, BAD = Hex("2f6a2a"), INK, RUBRIC
    local OUT = {
        fresh = { "Fresh", GOOD }, ontime = { "On time", GOOD }, upgrade = { "Upgrade", GOOD },
        early = { "Early", MEH }, inefficient = { "Inefficient", MEH }, spam = { "Spam", BAD }, wasted = { "Wasted", BAD },
    }

    -- Left page: the rules -------------------------------------------------
    local title = Text(Lp, "display", 16, INK, "CENTER", PAGE_W)
    title:SetText("How it works")
    local whatOrn = Ornament(Lp, "What earns XP")
    local rules = {}
    for i, e in ipairs({
        { "fresh",   "they didn't have the buff" },
        { "ontime",  ("%d minutes or less left*"):format(C.outcome.onTime / 60) },
        { "upgrade", "higher rank replaces a lower one" },
        { "early",   "partial XP for the time used up" },
        { "inefficient", "a better blessing was missing" },
        { "spam",    ("recast within %d seconds"):format(C.outcome.spam) },
        { "wasted",  "a mana buff on a warrior" },
    }) do
        local r = CreateFrame("Frame", nil, Lp)
        r:SetSize(PAGE_W, 15)
        local o = OUT[e[1]]
        local name = Text(r, "body", 11, o[2], "LEFT", 68)
        name:SetPoint("TOPLEFT", 0, -1)
        name:SetText(o[1])
        local text = Text(r, "hand", 10, INK, "LEFT", 190)
        text:SetPoint("TOPLEFT", 70, -2)
        text:SetText(e[2])
        r.xp = Text(r, "body", 10, o[2], "RIGHT", 44)
        r.xp:SetPoint("TOPRIGHT", 0, -2)
        r.k = e[1]
        RowLine(r)
        rules[i] = r
    end
    local note = Footnote(Lp)
    note:SetText(("*For short buffs, %d%% of the duration or less."):format(C.outcome.onTimeMax * 100))
    local muchOrn = Ornament(Lp, "How much, by who you buffed")
    local xpGrid = StatGrid(Lp, 4, 1, 16)
    local moreOrn = Ornament(Lp, "Bonuses and levels")
    local more = Text(Lp, "hand", 10, INK, "LEFT", PAGE_W, true)
    more:SetText(table.concat({
        ("Smart pick, +%d: give a different blessing to someone who has another paladin's."):format(C.smartBonus),
        ("Thanks, +%d: they thank you within %d minutes (once a day per player)."):format(
            C.thanksBonus, C.thanksWindow / 60),
        ("Levels: each buff levels with the XP it earns, %d for the first level, then %d, %d..."):format(
            C.buffLevelBase, C.buffLevelBase * 2, C.buffLevelBase * 3),
        "If your buff vanishes early, recasting it counts as Early.",
    }, "\n"))
    more:SetSpacing(2)

    -- Right page: paladin examples on a stranger ---------------------------
    local exOrn = Ornament(Rp, "Examples from a paladin")
    local exSub = Text(Rp, "hand", 10, INK_LIGHT, "CENTER", PAGE_W, true)
    exSub:SetText("Buffing a stranger with 5 minute blessings.")
    local EXAMPLES = {
        { "kings",  "fresh",   "Kings on someone with no blessing." },
        { "kings",  "spam",    "Kings on them again 20 seconds later." },
        { "wisdom", "ontime",  "Your Wisdom on a priest has a minute left, so you renew it." },
        { "might",  "upgrade", "Might rank 2 over another paladin's Might rank 1." },
        { "kings",  "early",   "You gave them Might 90 seconds ago, then switch to Kings (70% left).", left = 0.7 },
        { "might",  "fresh",   "Might on a warrior who already has another paladin's Kings. A smart pick!", smart = true },
        { "wisdom", "wasted",  "Wisdom on a warrior or rogue. They have no mana." },
        { "might",  "inefficient", "Might on a mage when you could have given Wisdom or Kings.", poor = true },
        { "might",  "fresh",   "Might on a mage who already has Wisdom and Kings. A smart pick!", smart = true },
    }
    local EX_H = 34
    local rows = {}
    for i, e in ipairs(EXAMPLES) do
        local r = CreateFrame("Frame", nil, Rp)
        r:SetSize(PAGE_W, EX_H)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(22, 22)
        r.icon:SetPoint("LEFT", 0, 0)
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local text = Text(r, "hand", 11, INK, "LEFT", PAGE_W - 30 - 74, true)
        text:SetPoint("LEFT", 30, 0)
        text:SetText(e[3])
        local o = OUT[e[2]]
        local verdict = Text(r, "body", 11, o[2], "RIGHT", 70)
        verdict:SetPoint("TOPRIGHT", 0, -5)
        verdict:SetText(o[1])
        r.xp = Text(r, "body", 10, o[2], "RIGHT", 60)
        r.xp:SetPoint("TOPRIGHT", 0, -19)
        RowLine(r)
        rows[i] = r
    end

    return function()
        local mode = BuffMasterDB.settings.spamMode   -- decides what early and spam casts do
        local function Earns(k)
            if k == "fresh" or k == "ontime" or k == "upgrade" then return true end
            if k == "inefficient" then return false end
            return k ~= "wasted" and mode == "full"   -- early is partial otherwise
        end
        local function NoXP(k)
            return k == "spam" and mode == "ignore" and "ignored" or "no XP"
        end

        Begin(Lp)
        Put(Lp, title, 20)
        Put(Lp, whatOrn, 14, 4)
        for i, r in ipairs(rules) do
            r.xp:SetText(Earns(r.k) and "full XP" or (r.k == "early" and "partial" or r.k == "inefficient" and "half XP" or NoXP(r.k)))
            Put(Lp, r, 15, i == 1 and 4 or 0)
        end
        Put(Lp, note, nil, 3)
        Put(Lp, muchOrn, 14, 8)
        local list = {}
        for i, t in ipairs(TIER_ORDER) do list[i] = { (C.xp[t] or 0) .. "xp", TIER_LABEL[t] } end
        xpGrid:SetCells(list)
        Put(Lp, xpGrid, 34, 6)
        Put(Lp, moreOrn, 14, 8)
        Put(Lp, more, nil, 4)

        Begin(Rp)
        Put(Rp, exOrn, 14)
        Put(Rp, exSub, nil, 4)
        for i, r in ipairs(rows) do
            local e = EXAMPLES[i]
            r.icon:SetTexture(EffectIcon(e[1]) or QUESTION)
            if Earns(e[2]) or e.poor then
                local xp = C.xp.stranger + (e.smart and C.smartBonus or 0)
                if e.poor then xp = math.floor(xp * C.poorFitXP + 0.5) end
                r.xp:SetText(("+%d XP"):format(xp))
            elseif e.left then
                r.xp:SetText(("+%d XP"):format(L.PartialXP(C.xp.stranger, 1 - e.left)))
            else
                r.xp:SetText(NoXP(e[2]))
            end
            Put(Rp, r, EX_H, i == 1 and 4 or 0)
        end
    end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local TABS = {
    { id = "summary",  label = "Summary",  color = Hex("8a1e12"), folio = { "i", "ii" } },
    { id = "given",    label = "Given",    color = Hex("2a4e8a"), folio = { "iii", "iv" } },
    { id = "received", label = "Received", color = Hex("2f6a2a"), folio = { "v", "vi" } },
    { id = "classes",  label = "Classes",  color = Hex("6a3f9a"), folio = { "vii", "viii" } },
    { id = "info",     label = "Info",     color = Hex("7a5a1e"), folio = { "ix", "x" } },
}

local win, book, folioL, folioR
local ribbons, pages = {}, {}
local current = 1
local errorShown = false

local function Sound(key)
    if SOUNDKIT and SOUNDKIT[key] and PlaySound then PlaySound(SOUNDKIT[key]) end
end

local function Pos()
    local s = BuffMasterDB.settings
    s.statsPos = s.statsPos or {}
    return s.statsPos
end

local function Refresh()
    if not (win and win:IsShown()) then return end
    local pg = pages[TABS[current].id]
    local ok, err = pcall(pg.Fill, BuffMasterCharDB)
    if not ok and not errorShown then
        errorShown = true
        if ns.Print then ns.Print("|cffff6060Stats window error:|r " .. tostring(err)) end
    end
end
ns.StatsRefresh = Refresh

local function SelectTab(i, quiet)
    current = i
    for j, b in ipairs(ribbons) do b:SetHeight(j == i and 82 or 60) end
    for j, t in ipairs(TABS) do
        local pg = pages[t.id]
        Visible(pg.L, j == i)
        Visible(pg.R, j == i)
    end
    folioL:SetText("- " .. TABS[i].folio[1] .. " -")
    folioR:SetText("- " .. TABS[i].folio[2] .. " -")
    Refresh()
    if not quiet then
        Sound("IG_ABILITY_PAGE_TURN")
        if UIFrameFadeIn then
            UIFrameFadeIn(pages[TABS[i].id].L, 0.15, 0, 1)
            UIFrameFadeIn(pages[TABS[i].id].R, 0.15, 0, 1)
        end
    end
end

local function Build()
    local pos = Pos()
    win = CreateFrame("Frame", "BuffMasterStats", UIParent)
    win:SetSize(W, H)
    win:SetScale((C.tome and C.tome.scale) or 1)
    win:SetPoint(pos.point or "CENTER", UIParent, pos.point or "CENTER", pos.x or 0, pos.y or 40)
    win:SetFrameStrata("HIGH")
    win:SetToplevel(true)
    win:SetMovable(true)
    win:SetClampedToScreen(true)
    win:Hide()
    tinsert(UISpecialFrames, "BuffMasterStats")

    -- Ribbons sit below the book so their tops tuck behind the cover.
    for i, t in ipairs(TABS) do
        local b = CreateFrame("Button", nil, win)
        b:SetFrameLevel(win:GetFrameLevel() + 1)
        b:SetSize(62, 60)
        b:SetPoint("TOPLEFT", win, "TOPLEFT", 362 + (i - 1) * 70, -390)
        local bg = Solid(b, "BACKGROUND", t.color, 1)
        bg:SetAllPoints()
        local tip = Solid(b, "BORDER", { 0, 0, 0 }, 0.3)   -- stands in for the notched tip
        tip:SetPoint("BOTTOMLEFT"); tip:SetPoint("BOTTOMRIGHT")
        tip:SetHeight(5)
        local hl = Solid(b, "HIGHLIGHT", WHITE, 0.12)
        hl:SetAllPoints()
        local label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("BOTTOM", 0, 9)
        label:SetText(t.label)
        label:SetTextColor(0.96, 0.90, 0.75)
        b:SetScript("OnClick", function() if current ~= i then SelectTab(i) end end)
        ribbons[i] = b
    end

    book = CreateFrame("Frame", nil, win)
    book:SetAllPoints()
    book:SetFrameLevel(win:GetFrameLevel() + 3)
    book:EnableMouse(true)
    book:RegisterForDrag("LeftButton")
    book:SetScript("OnDragStart", function() win:StartMoving() end)
    book:SetScript("OnDragStop", function()
        win:StopMovingOrSizing()
        local point, _, _, x, y = win:GetPoint()
        local p = Pos()
        p.point, p.x, p.y = point, x, y
    end)

    -- Leather cover with a gilt tooled line.
    local function Inset(c, inset, sub)
        local t = Solid(book, "BACKGROUND", c, 1, sub)
        t:SetPoint("TOPLEFT", inset, -inset)
        t:SetPoint("BOTTOMRIGHT", -inset, inset)
    end
    Inset(LEATHER_EDGE, 0, -8)
    Inset(Hex("4a180f"), 2, -7)
    Inset(GOLD_LINE, 6, -6)
    Inset(LEATHER_DARK, 7, -5)
    Inset(LEATHER, 10, -4)

    -- Parchment pages, shaded toward the spine and the outer edge.
    local function Page(x, spineRight)
        local p = Solid(book, "BORDER", PARCH, 1, 0)
        p:SetSize(344, 400)
        p:SetPoint("TOPLEFT", x, -10)
        local spine = book:CreateTexture(nil, "BORDER", nil, 1)
        spine:SetSize(28, 400)
        local edge = book:CreateTexture(nil, "BORDER", nil, 1)
        edge:SetSize(22, 400)
        if spineRight then
            spine:SetPoint("TOPRIGHT", p)
            Gradient(spine, "HORIZONTAL", SHADOW, 0, SHADOW, 0.45)
            edge:SetPoint("TOPLEFT", p)
            Gradient(edge, "HORIZONTAL", PARCH_EDGE, 0.9, PARCH_EDGE, 0)
        else
            spine:SetPoint("TOPLEFT", p)
            Gradient(spine, "HORIZONTAL", SHADOW, 0.45, SHADOW, 0)
            edge:SetPoint("TOPRIGHT", p)
            Gradient(edge, "HORIZONTAL", PARCH_EDGE, 0, PARCH_EDGE, 0.9)
        end
        for _, top in ipairs({ true, false }) do
            local t = book:CreateTexture(nil, "BORDER", nil, 1)
            t:SetHeight(14)
            t:SetPoint(top and "TOPLEFT" or "BOTTOMLEFT", p)
            t:SetPoint(top and "TOPRIGHT" or "BOTTOMRIGHT", p)
            if top then
                Gradient(t, "VERTICAL", PARCH_EDGE, 0, PARCH_EDGE, 0.7)
            else
                Gradient(t, "VERTICAL", PARCH_EDGE, 0.7, PARCH_EDGE, 0)
            end
        end
    end
    Page(14, true)
    Page(362, false)
    local spine = Solid(book, "BORDER", LEATHER_DARK, 1, 2)
    spine:SetSize(4, 408)
    spine:SetPoint("TOPLEFT", 358, -6)

    local close = CreateFrame("Button", nil, book, "UIPanelCloseButton")
    close:SetSize(30, 30)
    close:SetPoint("CENTER", book, "TOPRIGHT", -6, -6)
    close:SetFrameLevel(book:GetFrameLevel() + 6)
    close:SetScript("OnClick", function() win:Hide() end)

    folioL = Text(book, "hand", 10, INK_FAINT, "CENTER", 120)
    folioL:SetPoint("TOP", book, "TOPLEFT", 14 + 172, -378)
    folioR = Text(book, "hand", 10, INK_FAINT, "CENTER", 120)
    folioR:SetPoint("TOP", book, "TOPLEFT", 362 + 172, -378)

    for _, t in ipairs(TABS) do
        local Lp = CreateFrame("Frame", nil, book)
        Lp:SetSize(PAGE_W, 350)
        Lp:SetPoint("TOPLEFT", 34, -26)
        Lp:SetFrameLevel(book:GetFrameLevel() + 2)
        local Rp = CreateFrame("Frame", nil, book)
        Rp:SetSize(PAGE_W, 346)
        Rp:SetPoint("TOPLEFT", 382, -30)
        Rp:SetFrameLevel(book:GetFrameLevel() + 2)
        local ok, fill = pcall(BUILD[t.id], Lp, Rp)
        if not ok then
            if ns.Print then ns.Print("|cffff6060Stats window error (" .. t.id .. "):|r " .. tostring(fill)) end
            fill = function() end
        end
        pages[t.id] = { L = Lp, R = Rp, Fill = fill }
    end

    win:SetScript("OnShow", function()
        Sound("IG_SPELLBOOK_OPEN")
        Refresh()
    end)
    win:SetScript("OnHide", function() Sound("IG_SPELLBOOK_CLOSE") end)
    SelectTab(current, true)
end

function ns.OpenStats()
    if not win then Build() end
    if win:IsShown() then win:Hide() else win:Show() end
end
