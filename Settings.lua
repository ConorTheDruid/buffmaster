-- Buff Master: settings window. Open with /buffmaster settings or right-click the tracker.
-- Built from the game's own templates so it looks like a native panel.
local ADDON, ns = ...

local panel
local controls = {}   -- each has :Refresh()
local capturing = false

local function S() return BuffMasterDB.settings end
local function UIOpts() return BuffMasterDB.settings.ui or {} end
local function Print(msg) if ns.Print then ns.Print(msg) end end

---------------------------------------------------------------------------
-- Small widget helpers
---------------------------------------------------------------------------
local function Header(parent, text, y)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetPoint("TOPLEFT", 16, y)
    fs:SetText(text)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetPoint("LEFT", fs, "RIGHT", 6, 0)
    line:SetPoint("RIGHT", parent, "RIGHT", -16, 0)
    line:SetHeight(1)
    if line.SetColorTexture then line:SetColorTexture(1, 0.82, 0, 0.35) end
    return fs
end

local function Check(parent, label, y, get, set)
    local cb = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("TOPLEFT", 20, y)
    local fs = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", cb, "RIGHT", 4, 1)
    fs:SetText(label)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    cb.Refresh = function(self) self:SetChecked(get() and true or false) end
    controls[#controls + 1] = cb
    return cb
end

local function Button(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

-- "Label:   [value]" where clicking the button cycles through options.
local function Cycle(parent, label, y, options, get, set)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("TOPLEFT", 26, y - 4)
    fs:SetText(label)
    local b = Button(parent, "", 130, nil)
    b:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -24, y)
    b:SetScript("OnClick", function(self)
        local cur = get()
        local idx = 1
        for i, o in ipairs(options) do if o.value == cur then idx = i end end
        set(options[idx % #options + 1].value)
        self:Refresh()
    end)
    b.Refresh = function(self)
        local cur = get()
        for _, o in ipairs(options) do if o.value == cur then self:SetText(o.text) end end
    end
    controls[#controls + 1] = b
    return b
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
local function KeyCombo(key)
    if key == "LSHIFT" or key == "RSHIFT" or key == "LCTRL" or key == "RCTRL"
        or key == "LALT" or key == "RALT" then return nil end
    local combo = key
    if IsShiftKeyDown() then combo = "SHIFT-" .. combo end
    if IsControlKeyDown() then combo = "CTRL-" .. combo end
    if IsAltKeyDown() then combo = "ALT-" .. combo end
    return combo
end

local function Build()
    local ok, f = pcall(CreateFrame, "Frame", "BuffMasterSettings", UIParent, "BasicFrameTemplateWithInset")
    if not ok then f = CreateFrame("Frame", "BuffMasterSettings", UIParent) end
    panel = f
    f:SetSize(360, 600)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:Hide()
    tinsert(UISpecialFrames, "BuffMasterSettings")   -- Escape closes it

    local title = f.TitleText or f.title
    if not title then
        title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOP", 0, -6)
    end
    title:SetText("Buff Master Settings")

    local y = -34

    -- Window ---------------------------------------------------------------
    Header(f, "Window", y); y = y - 22
    Check(f, "Show the tracker window", y,
        function() return UIOpts().shown end,
        function(v) if (UIOpts().shown and true or false) ~= v then ns.UI.Toggle() end end)
    y = y - 26
    Check(f, "Lock its position", y,
        function() return UIOpts().locked end,
        function(v) if (UIOpts().locked and true or false) ~= v then ns.UI.ToggleLock() end end)
    y = y - 30
    Cycle(f, "Style", y,
        { { value = "modern", text = "Modern (dark)" }, { value = "classic", text = "Classic (parchment)" } },
        function() return UIOpts().style or "modern" end,
        function(v) ns.UI.SetStyle(v) end)
    y = y - 28
    local resetPos = Button(f, "Reset position", 130, function() ns.UI.ResetPosition() end)
    resetPos:SetPoint("TOPRIGHT", f, "TOPRIGHT", -24, y)
    y = y - 34

    -- Buff tracking ----------------------------------------------------------
    Header(f, "Buff tracking", y); y = y - 22
    Check(f, "Chat line for each buff you give", y,
        function() return S().chatLog end,
        function(v) S().chatLog = v end)
    y = y - 30
    Cycle(f, "Spam refreshes", y,
        { { value = "noxp", text = "Count, no XP" }, { value = "full", text = "Count with XP" },
          { value = "ignore", text = "Ignore" } },
        function() return S().spamMode end,
        function(v) S().spamMode = v end)
    y = y - 30

    -- Refresh window: [-] 20% [+]
    local rwLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    rwLabel:SetPoint("TOPLEFT", 26, y - 4)
    rwLabel:SetText("Refresh counts when under")
    local plus = Button(f, "+", 24, nil)
    plus:SetPoint("TOPRIGHT", f, "TOPRIGHT", -24, y)
    local rwValue = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    rwValue:SetPoint("RIGHT", plus, "LEFT", -6, 0)
    rwValue:SetWidth(70)
    local minus = Button(f, "-", 24, nil)
    minus:SetPoint("RIGHT", rwValue, "LEFT", -6, 0)
    local function SetWindow(delta)
        local v = math.floor((S().refreshWindow + delta) * 100 + 0.5) / 100
        S().refreshWindow = math.max(0.05, math.min(1, v))
        rwValue:Refresh()
    end
    plus:SetScript("OnClick", function() SetWindow(0.05) end)
    minus:SetScript("OnClick", function() SetWindow(-0.05) end)
    rwValue.Refresh = function(self)
        self:SetText(("%d%% left"):format(math.floor(S().refreshWindow * 100 + 0.5)))
    end
    controls[#controls + 1] = rwValue
    y = y - 34

    -- Suggestions --------------------------------------------------------------
    Header(f, "Suggestions", y); y = y - 22
    Check(f, "Suggest a buff for my target", y,
        function() return S().suggest end,
        function(v)
            S().suggest = v
            if ns.UpdateSuggestion then ns.UpdateSuggestion() end
        end)
    y = y - 30
    local keyLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    keyLabel:SetPoint("TOPLEFT", 26, y - 4)
    keyLabel:SetText("Cast key")
    local clearKey = Button(f, "Clear", 56, function()
        if ns.BindCastKey then ns.BindCastKey("") end
    end)
    clearKey:SetPoint("TOPRIGHT", f, "TOPRIGHT", -24, y)
    local setKey = Button(f, "", 110, nil)
    setKey:SetPoint("RIGHT", clearKey, "LEFT", -4, 0)
    setKey.Refresh = function(self)
        if capturing then self:SetText("Press a key...") return end
        self:SetText((ns.CastKey and ns.CastKey()) or "Not bound")
    end
    setKey:SetScript("OnClick", function(self)
        if InCombatLockdown and InCombatLockdown() then
            Print("Can't change key bindings in combat.")
            return
        end
        capturing = true
        self:Refresh()
        f:EnableKeyboard(true)
        if f.SetPropagateKeyboardInput then f:SetPropagateKeyboardInput(false) end
    end)
    controls[#controls + 1] = setKey
    f:SetScript("OnKeyDown", function(self, key)
        if not capturing then return end
        if key == "ESCAPE" then
            capturing = false
        else
            local combo = KeyCombo(key)
            if not combo then return end   -- just a modifier so far
            capturing = false
            if ns.BindCastKey then ns.BindCastKey(combo) end
        end
        self:EnableKeyboard(false)
        setKey:Refresh()
    end)
    y = y - 34

    -- Social -----------------------------------------------------------------
    Header(f, "Social", y); y = y - 22
    Check(f, "Tell players I buff (if they run Buff Master)", y,
        function() return S().shareBuffs end,
        function(v) S().shareBuffs = v end)
    y = y - 26
    Check(f, "Show \"X buffed you  [Thank]\" toasts", y,
        function() return S().thankToasts end,
        function(v) S().thankToasts = v end)
    y = y - 34

    -- Previews -----------------------------------------------------------------
    Header(f, "Previews", y); y = y - 26
    local p1 = Button(f, "XP popup", 100, function() if ns.TestPopup then ns.TestPopup() end end)
    p1:SetPoint("TOPLEFT", 22, y)
    local p2 = Button(f, "Thank-you", 100, function() ns.Comm.PreviewThanks() end)
    p2:SetPoint("LEFT", p1, "RIGHT", 6, 0)
    local p3 = Button(f, "Buffed you", 100, function() ns.Comm.PreviewToast(false) end)
    p3:SetPoint("LEFT", p2, "RIGHT", 6, 0)
    y = y - 26
    local p4 = Button(f, "Milestone", 100, function() ns.Comm.PreviewToast(true) end)
    p4:SetPoint("TOPLEFT", 22, y)
    local p5 = Button(f, "Buff list", 100, function()
        local o = UIOpts()
        o.expanded = not o.expanded
        ns.UI.Update()
    end)
    p5:SetPoint("LEFT", p4, "RIGHT", 6, 0)
    y = y - 40

    local statsBtn = Button(f, "Open stats", 100, function() if ns.OpenStats then ns.OpenStats() end end)
    statsBtn:SetPoint("LEFT", p5, "RIGHT", 6, 0)

    -- Danger zone ----------------------------------------------------------------
    local reset = Button(f, "Reset this character's stats...", 220, function()
        StaticPopup_Show("BUFFMASTER_RESET_STATS")
    end)
    reset:SetPoint("BOTTOM", f, "BOTTOM", 0, 16)

    f:SetScript("OnShow", function()
        for _, c in ipairs(controls) do c:Refresh() end
    end)
    f:SetScript("OnHide", function(self)
        capturing = false
        self:EnableKeyboard(false)
    end)
end

StaticPopupDialogs["BUFFMASTER_RESET_STATS"] = {
    text = "Reset all Buff Master stats for this character?\nRank, XP, buff levels, mana and history will be wiped.",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function() if ns.ResetStats then ns.ResetStats() end end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

function ns.OpenSettings()
    if not panel then Build() end
    if panel:IsShown() then panel:Hide() else panel:Show() end
end

function ns.OnBindingChanged()
    if panel and panel:IsShown() then
        for _, c in ipairs(controls) do c:Refresh() end
    end
end

---------------------------------------------------------------------------
-- Entry in the game's Options -> AddOns list (where this client supports it).
---------------------------------------------------------------------------
local function RegisterOptionsEntry()
    local stub = CreateFrame("Frame")
    stub.name = "Buff Master"
    local text = stub:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    text:SetPoint("TOPLEFT", 16, -16)
    text:SetText("Buff Master")
    local b = CreateFrame("Button", nil, stub, "UIPanelButtonTemplate")
    b:SetSize(200, 26)
    b:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
    b:SetText("Open Buff Master settings")
    b:SetScript("OnClick", function()
        if SettingsPanel and SettingsPanel:IsShown() then HideUIPanel(SettingsPanel) end
        if InterfaceOptionsFrame and InterfaceOptionsFrame:IsShown() then HideUIPanel(InterfaceOptionsFrame) end
        if not panel then Build() end
        panel:Show()
    end)
    if Settings and Settings.RegisterCanvasLayoutCategory then
        local cat = Settings.RegisterCanvasLayoutCategory(stub, "Buff Master")
        Settings.RegisterAddOnCategory(cat)
    elseif InterfaceOptions_AddCategory then
        InterfaceOptions_AddCategory(stub)
    end
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
    local ok, err = pcall(RegisterOptionsEntry)
    if not ok and ns.IsDebug and ns.IsDebug() then Print("debug: options entry: " .. tostring(err)) end
end)
