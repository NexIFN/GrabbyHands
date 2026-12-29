-- Grabby Hands: keeps a list of everything you pickpocket.
-- /gh            open or close the window
-- /gh reset      clear the list (asks first)
-- /gh print      print the list to chat

local ADDON = "GrabbyHands"
local PICK_POCKET_ID = 921
local LOGO_SMALL = "Interface\\AddOns\\GrabbyHands\\Media\\GrabbyHands64"

local db
local frame, rows = nil, {}

---------------------------------------------------------------------------
-- Safe helpers (Forever can hand back "secret" values in some places)
---------------------------------------------------------------------------
local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v) == true
end

local function Safe(fn, ...)
    if not fn then return nil end
    local ok, a, b, c, d, e, f, g, h, i, j, k = pcall(fn, ...)
    if ok then return a, b, c, d, e, f, g, h, i, j, k end
    return nil
end

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then
        return Safe(C_Spell.GetSpellName, id)
    elseif GetSpellInfo then
        return (Safe(GetSpellInfo, id))
    end
end

local PICK_POCKET_NAME -- filled in at login, once spell data is ready

local function CoinText(copper)
    copper = copper or 0
    if C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString then
        local s = Safe(C_CurrencyInfo.GetCoinTextureString, copper)
        if s then return s end
    end
    if GetCoinTextureString then
        local s = Safe(GetCoinTextureString, copper)
        if s then return s end
    end
    local g = math.floor(copper / 10000)
    local s = math.floor((copper % 10000) / 100)
    local c = copper % 100
    return string.format("%dg %ds %dc", g, s, c)
end

local function SellPrice(link)
    local getter = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getter or not link then return 0 end
    local price = select(11, Safe(getter, link))
    if type(price) == "number" and not IsSecret(price) then return price end
    return 0
end

local function ItemIDFromLink(link)
    if type(link) ~= "string" then return nil end
    return tonumber(link:match("item:(%d+)"))
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
local function NewData()
    return { items = {}, picks = 0, money = 0, since = time() }
end

local function InitDB()
    if GrabbyHandsDB == nil and type(StickyFingersDB) == "table" then
        GrabbyHandsDB = StickyFingersDB  -- carry over a renamed Sticky Fingers save
    end
    StickyFingersDB = nil
    GrabbyHandsDB = GrabbyHandsDB or {}
    db = GrabbyHandsDB
    if type(db.data) ~= "table" then db.data = NewData() end
    db.data.items = db.data.items or {}
    db.data.picks = db.data.picks or 0
    db.data.money = db.data.money or 0
    db.data.since = db.data.since or time()
    db.sort = db.sort or "count"
    db.minimap = db.minimap or {}
    db.prices = db.prices or {}
end

local Refresh -- forward
local ResetPriceMemory -- forward
local countedGUIDs = {}  -- mobs already counted as a picked pocket this session

local function ResetList()
    db.data = NewData()
    wipe(countedGUIDs)
    if ResetPriceMemory then ResetPriceMemory() end
    print("|cff88ccffGrabby Hands:|r pickpocket list cleared.")
    if Refresh then Refresh() end
end

---------------------------------------------------------------------------
-- Detection
---------------------------------------------------------------------------
-- A loot window counts as pickpocket loot when either:
--  1. you cast Pick Pocket within the last few seconds, or
--  2. you are stealthed and your target is alive and hostile
--     (you can only open a living mob's loot by picking its pocket).
local pendingUntil = 0
local lootHandled = false
local moneyWatchUntil, lastMoney = 0, 0

local function IsPickPocketSpell(spellID)
    if spellID == nil or IsSecret(spellID) then return false end
    if spellID == PICK_POCKET_ID then return true end
    local name = SpellName(spellID)
    return name ~= nil and not IsSecret(name) and PICK_POCKET_NAME ~= nil and name == PICK_POCKET_NAME
end

local function LivingHostileTarget()
    if not Safe(UnitExists, "target") then return false end
    local dead = Safe(UnitIsDead, "target")
    if dead == nil or IsSecret(dead) or dead then return false end
    local hostile = Safe(UnitCanAttack, "player", "target")
    return hostile == true
end

local function IsPickPocketLoot()
    if IsFishingLoot and Safe(IsFishingLoot) then return false end
    if GetTime() <= pendingUntil then return true, "cast" end
    local stealthed = IsStealthed and Safe(IsStealthed)
    if stealthed == true and LivingHostileTarget() then return true, "stealth+living target" end
    return false
end

-- Items are NOT counted when the loot window opens. Each slot is remembered
-- as "pending" and only added to the list when the game fires
-- LOOT_SLOT_CLEARED for it, which only happens when the item actually goes
-- into your bags. If your bags are full the slot is never cleared, so it is
-- never counted. Reopening the same mob's loot later is not double counted.
local pending = {}       -- [slot] = { key, name, link, icon, quality, qty }
local currentGUID

local function TargetGUID()
    local g = Safe(UnitGUID, "target")
    if g == nil or IsSecret(g) then return nil end
    return g
end

local function CountPick()
    if currentGUID then
        if countedGUIDs[currentGUID] then return end
        countedGUIDs[currentGUID] = true
    end
    db.data.picks = db.data.picks + 1
end

local function RecordLoot()
    if lootHandled then return end
    local isPP, why = IsPickPocketLoot()
    if not isPP then return end
    lootHandled = true
    pendingUntil = 0
    wipe(pending)
    currentGUID = TargetGUID()

    moneyWatchUntil = GetTime() + 3
    lastMoney = GetMoney()

    local n = Safe(GetNumLootItems) or 0
    local moneyType = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or 2
    for slot = 1, n do
        local slotType = Safe(GetLootSlotType, slot)
        if slotType ~= moneyType then
            local icon, name, qty, _, quality = Safe(GetLootSlotInfo, slot)
            local link = Safe(GetLootSlotLink, slot)
            if name and not IsSecret(name) then
                if IsSecret(qty) or type(qty) ~= "number" or qty < 1 then qty = 1 end
                if IsSecret(quality) or type(quality) ~= "number" then quality = 1 end
                pending[slot] = {
                    key = ItemIDFromLink(link) or name, name = name, link = link,
                    icon = icon, quality = quality, qty = qty,
                }
            end
        end
    end
end

local function OnSlotCleared(slot)
    if not lootHandled or IsSecret(slot) then return end
    local p = pending[slot]
    if not p then return end
    pending[slot] = nil

    local data = db.data
    CountPick()
    local e = data.items[p.key]
    if not e then
        e = { name = p.name, count = 0, quality = p.quality }
        data.items[p.key] = e
    end
    e.count = e.count + p.qty
    e.link = p.link or e.link
    e.icon = p.icon or e.icon
    e.quality = p.quality or e.quality
    e.last = time()
    if Refresh then Refresh() end
end

local function OnLootClosed()
    wipe(pending)
    lootHandled = false
end

local function OnMoney()
    if GetTime() > moneyWatchUntil then return end
    local now = GetMoney()
    local delta = now - lastMoney
    lastMoney = now
    if delta > 0 then
        CountPick()
        db.data.money = db.data.money + delta
        if Refresh then Refresh() end
    end
end

---------------------------------------------------------------------------
-- Prices
---------------------------------------------------------------------------
-- Prices come from TSM first:
--   Auction: TSM price source db.tsmAH (default "DBMarket", then DBMinBuyout)
--   Vendor:  TSM "VendorSell"
-- If TSM is not loaded or has no data for an item, fall back to:
--   Auction: Grabby Hands' own AH price (Scan AH / passive capture), then Auctionator
--   Vendor:  the game's own sell price
local FRESH = 24 * 60 * 60
local DEFAULT_TSM_AH = "DBMarket"

local function EntryID(e)
    return e.id or ItemIDFromLink(e.link)
end

local function SavePrice(id, unit)
    if id == nil or unit == nil or IsSecret(id) or IsSecret(unit) then return end
    if type(id) ~= "number" or type(unit) ~= "number" or unit <= 0 then return end
    db.prices[id] = { price = math.floor(unit + 0.5), t = time() }
end

local function TSMLoaded()
    return TSM_API ~= nil and TSM_API.GetCustomPriceValue ~= nil
end

local function TSMPrice(source, id)
    if not TSMLoaded() or not source or not id then return nil end
    local v = Safe(TSM_API.GetCustomPriceValue, source, "i:" .. id)
    if type(v) == "number" and not IsSecret(v) and v > 0 then return v end
    return nil
end

local function AHPrice(e)
    local id = EntryID(e)
    if not id then return nil end
    local src = db.tsmAH or DEFAULT_TSM_AH
    local v = TSMPrice(src, id)
    if v then return v, "TSM " .. src end
    if src ~= "DBMinBuyout" then
        v = TSMPrice("DBMinBuyout", id)
        if v then return v, "TSM DBMinBuyout" end
    end
    local own = db.prices[id]
    if own and time() - own.t < FRESH then return own.price, "your scan" end
    if Auctionator and Auctionator.API and Auctionator.API.v1 and Auctionator.API.v1.GetAuctionPriceByItemID then
        v = Safe(Auctionator.API.v1.GetAuctionPriceByItemID, ADDON, id)
        if type(v) == "number" and not IsSecret(v) and v > 0 then return v, "Auctionator" end
    end
    if own then return own.price, "your scan (older)" end
    return nil
end

local function VendorPrice(e)
    local id = EntryID(e)
    local v = TSMPrice("VendorSell", id)
    if v then return v, "TSM" end
    v = SellPrice(e.link)
    if v > 0 then return v, "game" end
    return nil
end

local function ListIDs()
    local set = {}
    for _, e in pairs(db.data.items) do
        local id = EntryID(e)
        if id then set[id] = true end
    end
    return set
end

-- Passive capture: whatever the AH shows, keep prices for items on the list.
local function CaptureBrowse()
    if not (C_AuctionHouse and C_AuctionHouse.GetBrowseResults) then return end
    local want = ListIDs()
    local results = C_AuctionHouse.GetBrowseResults() or {}
    for _, r in ipairs(results) do
        local id = r.itemKey and r.itemKey.itemID
        if id and not IsSecret(id) and want[id] then SavePrice(id, r.minPrice) end
    end
end

local function CaptureReplicate()
    if not (C_AuctionHouse and C_AuctionHouse.GetNumReplicateItems) then return end
    local want = ListIDs()
    if next(want) == nil then return end
    local best = {}
    local n = C_AuctionHouse.GetNumReplicateItems() or 0
    for i = 0, n - 1 do
        local _, _, count, _, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
        if itemID and want[itemID] and buyout and buyout > 0 and count and count > 0 then
            local unit = buyout / count
            if not best[itemID] or unit < best[itemID] then best[itemID] = unit end
        end
    end
    for id, unit in pairs(best) do SavePrice(id, unit) end
end

local function CaptureCommodity(itemID)
    if not itemID or IsSecret(itemID) then return end
    local info = Safe(C_AuctionHouse.GetCommoditySearchResultInfo, itemID, 1)
    if info then SavePrice(itemID, info.unitPrice) end
end

local function CaptureItem(itemKey)
    if not itemKey or not itemKey.itemID then return end
    local n = Safe(C_AuctionHouse.GetNumItemSearchResults, itemKey) or 0
    local best
    for i = 1, n do
        local info = Safe(C_AuctionHouse.GetItemSearchResultInfo, itemKey, i)
        if info and info.buyoutAmount and info.buyoutAmount > 0 then
            local unit = info.buyoutAmount / math.max(1, info.quantity or 1)
            if not best or unit < best then best = unit end
        end
    end
    if best then SavePrice(itemKey.itemID, best) end
end

-- Scan AH button: searches each item on the list, one at a time.
local ahOpen = false
local scanQueue, scanTotal, scanning = {}, 0, false
local UpdateScanButton -- forward

local function CanAuction(id)
    local getter = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getter then return true end
    local ok, _, _, _, _, _, _, _, _, _, _, _, _, _, bind = pcall(getter, id)
    if not ok or IsSecret(bind) then return true end
    return bind ~= 1 and bind ~= 4 -- skip bind-on-pickup and quest items
end

local function ScanNext()
    if not ahOpen or #scanQueue == 0 then
        if scanning then
            scanning = false
            print("|cff88ccffGrabby Hands:|r AH scan finished.")
        end
        if UpdateScanButton then UpdateScanButton() end
        if Refresh then Refresh() end
        return
    end
    if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
        C_Timer.After(0.5, ScanNext)
        return
    end
    local id = table.remove(scanQueue, 1)
    local key = C_AuctionHouse.MakeItemKey(id)
    local priceSort = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
    local ok = pcall(C_AuctionHouse.SendSearchQuery, key, { { sortOrder = priceSort, reverseSort = false } }, false)
    if UpdateScanButton then UpdateScanButton() end
    C_Timer.After(1.5, ScanNext)
end

local function StartScan()
    if not ahOpen then
        print("|cff88ccffGrabby Hands:|r open the auction house first.")
        return
    end
    if scanning then return end
    wipe(scanQueue)
    for id in pairs(ListIDs()) do
        if CanAuction(id) then scanQueue[#scanQueue + 1] = id end
    end
    scanTotal = #scanQueue
    if scanTotal == 0 then
        print("|cff88ccffGrabby Hands:|r nothing on the list can be sold on the AH.")
        return
    end
    scanning = true
    ScanNext()
end

local pe = CreateFrame("Frame")
pe:RegisterEvent("AUCTION_HOUSE_SHOW")
pe:RegisterEvent("AUCTION_HOUSE_CLOSED")
pe:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
pe:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED")
pe:RegisterEvent("REPLICATE_ITEM_LIST_UPDATE")
pe:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
pe:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")
pe:SetScript("OnEvent", function(_, event, ...)
    if not db then return end
    local ok, err = pcall(function(...)
        if event == "AUCTION_HOUSE_SHOW" then
            ahOpen = true
        elseif event == "AUCTION_HOUSE_CLOSED" then
            ahOpen = false
            wipe(scanQueue)
        elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" or event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
            CaptureBrowse()
        elseif event == "REPLICATE_ITEM_LIST_UPDATE" then
            CaptureReplicate()
        elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
            CaptureCommodity(...)
        elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
            CaptureItem(...)
        end
    end, ...)
    if UpdateScanButton then UpdateScanButton() end
    if Refresh then Refresh() end
end)

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
-- Compact dark window with rogue-gold accents. Resizable (drag the bottom
-- right corner), scalable (Ctrl + mouse wheel, or /gh scale 0.8), and the
-- list scrolls with the mouse wheel.
local ROW_H = 20
local HEADER_H = 116   -- title bar, totals, stats line, column labels
local FOOTER_H = 32
local MAX_ROWS = 40
local DEFAULT_W, DEFAULT_H = 360, HEADER_H + FOOTER_H + ROW_H * 10
local MIN_W, MIN_H, MAX_W, MAX_H = 300, HEADER_H + FOOTER_H + ROW_H * 3, 640, HEADER_H + FOOTER_H + ROW_H * MAX_ROWS
local WHITE = "Interface\\Buttons\\WHITE8X8"

local ACCENT = { 1, 0.82, 0.28 }           -- rogue gold
local BG     = { 0.05, 0.055, 0.07, 0.95 }
local CARD   = { 1, 1, 1, 0.04 }
local BORDER = { 0.2, 0.21, 0.26, 1 }
local MUTED  = { 0.68, 0.70, 0.75 }
local TEXT   = { 0.93, 0.93, 0.95 }

local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:10:10:1:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:10:10:1:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:10:10:1:0|t"

-- Short money text: "12g 34s", "5s 20c", "8c", or a grey dash.
local function Coin(c)
    if not c or c <= 0 then return "|cff5a5d66-|r" end
    c = math.floor(c + 0.5)
    local g, s, cp = math.floor(c / 10000), math.floor((c % 10000) / 100), c % 100
    if g > 0 then return g .. GOLD .. " " .. s .. SILVER end
    if s > 0 then return s .. SILVER .. " " .. cp .. COPPER end
    return cp .. COPPER
end

local SORTS = { "count", "name", "value" }
local SORT_LABEL = { count = "Sort: Most", name = "Sort: A-Z", value = "Sort: Value" }

local function RowValue(e)
    local ah = AHPrice(e)
    return (ah or VendorPrice(e) or 0) * e.count
end

local function SortedItems()
    local list = {}
    for _, e in pairs(db.data.items) do list[#list + 1] = e end
    if db.sort == "name" then
        table.sort(list, function(a, b) return a.name < b.name end)
    elseif db.sort == "value" then
        for _, e in ipairs(list) do e._v = RowValue(e) end
        table.sort(list, function(a, b)
            if a._v ~= b._v then return a._v > b._v end
            return a.name < b.name
        end)
    else
        table.sort(list, function(a, b)
            if a.count ~= b.count then return a.count > b.count end
            return a.name < b.name
        end)
    end
    return list
end

local function QualityColor(q)
    local c
    if C_Item and C_Item.GetItemQualityColor then
        local r, g, b = Safe(C_Item.GetItemQualityColor, q)
        if r then c = { r = r, g = g, b = b } end
    end
    if not c and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q] then c = ITEM_QUALITY_COLORS[q] end
    return c or { r = 1, g = 1, b = 1 }
end

-- Small UI helpers -------------------------------------------------------
local function Skin(f, bg, border)
    if not f.SetBackdrop then return end
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
    f:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
end

local function Line(parent, layer, r, g, b, a)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetColorTexture(r, g, b, a or 1)
    t:SetHeight(1)
    return t
end

local function Text(parent, font, r, g, b)
    local fs = parent:CreateFontString(nil, "OVERLAY", font)
    if r then fs:SetTextColor(r, g, b) end
    fs:SetWordWrap(false)
    return fs
end

local function FlatButton(parent, label, tip)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetHeight(20)
    Skin(b, { 1, 1, 1, 0.05 }, BORDER)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("CENTER", 0, 0)
    b:SetFontString(fs)
    b:SetNormalFontObject("GameFontHighlightSmall")
    b:SetDisabledFontObject("GameFontDisableSmall")
    b:SetText(label)
    b:SetScript("OnEnter", function(self)
        if self:IsEnabled() and self.SetBackdropColor then
            self:SetBackdropColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.16)
            self:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.7)
        end
        if tip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(tip[1])
            GameTooltip:AddLine(tip[2], 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        if self.SetBackdropColor then
            self:SetBackdropColor(1, 1, 1, 0.05)
            self:SetBackdropBorderColor(BORDER[1], BORDER[2], BORDER[3], 1)
        end
        GameTooltip:Hide()
    end)
    return b
end


local scrollOffset = 0

local function VisibleRows()
    local h = frame:GetHeight() or DEFAULT_H
    return math.max(1, math.min(MAX_ROWS, math.floor((h - HEADER_H - FOOTER_H) / ROW_H)))
end

local function ApplyScale()
    if frame then frame:SetScale(db.scale or 1) end
end

local function BuildWindow()
    frame = CreateFrame("Frame", "GrabbyHandsFrame", UIParent, "BackdropTemplate")
    local size = db.size
    frame:SetSize(size and size[1] or DEFAULT_W, size and size[2] or DEFAULT_H)
    local p = db.pos
    if p then frame:SetPoint(p[1], UIParent, p[2], p[3], p[4]) else frame:SetPoint("CENTER") end
    Skin(frame, BG, BORDER)
    frame:SetFrameStrata("MEDIUM")
    frame:SetMovable(true)
    frame:SetResizable(true)
    if frame.SetResizeBounds then
        frame:SetResizeBounds(MIN_W, MIN_H, MAX_W, MAX_H)
    else
        if frame.SetMinResize then frame:SetMinResize(MIN_W, MIN_H) end
        if frame.SetMaxResize then frame:SetMaxResize(MAX_W, MAX_H) end
    end
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local a, _, ra, x, y = self:GetPoint()
        db.pos = { a, ra, x, y }
    end)
    frame:Hide()
    -- not added to UISpecialFrames on purpose: Escape does not close it
    ApplyScale()

    -- Live prices: re-read TSM / scan prices every second while open.
    local sinceRefresh = 0
    frame:SetScript("OnUpdate", function(_, elapsed)
        sinceRefresh = sinceRefresh + elapsed
        if sinceRefresh >= (db.refreshRate or 1) then
            sinceRefresh = 0
            Refresh()
        end
    end)

    -- Title bar --------------------------------------------------------
    local bar = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(36)
    bar:SetColorTexture(1, 1, 1, 1)
    local ok = bar.SetGradient and CreateColor and pcall(bar.SetGradient, bar, "HORIZONTAL",
        CreateColor(0.17, 0.14, 0.06, 1), CreateColor(0.07, 0.075, 0.09, 1))
    if not ok then bar:SetColorTexture(0.11, 0.1, 0.08, 1) end
    local barLine = Line(frame, "ARTWORK", ACCENT[1], ACCENT[2], ACCENT[3], 0.45)
    barLine:SetPoint("TOPLEFT", bar, "BOTTOMLEFT")
    barLine:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT")

    local icon = frame:CreateTexture(nil, "ARTWORK")
    icon:SetSize(30, 30)
    icon:SetPoint("LEFT", bar, "LEFT", 5, 0)
    icon:SetTexture(LOGO_SMALL)

    local title = Text(frame, "GameFontNormalLarge", ACCENT[1], ACCENT[2], ACCENT[3])
    title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 7, -1)
    title:SetShadowOffset(1, -1)
    title:SetShadowColor(0, 0, 0, 1)
    title:SetText("Grabby Hands")

    local tagline = Text(frame, "GameFontNormalSmall", MUTED[1], MUTED[2], MUTED[3])
    tagline:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
    tagline:SetShadowOffset(1, -1)
    tagline:SetShadowColor(0, 0, 0, 1)
    tagline:SetText("PICKPOCKET TRACKER")

    local close = CreateFrame("Button", nil, frame)
    close:SetSize(24, 24)
    close:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
    local cx = Text(close, "GameFontHighlightLarge", MUTED[1], MUTED[2], MUTED[3])
    cx:SetPoint("CENTER", 0, 1)
    cx:SetText("x")
    close:SetScript("OnClick", function() frame:Hide() end)
    close:SetScript("OnEnter", function() cx:SetTextColor(1, 0.35, 0.35) end)
    close:SetScript("OnLeave", function() cx:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end)

    -- Totals cards -----------------------------------------------------
    local function Card(anchorSide)
        local c = CreateFrame("Frame", nil, frame, "BackdropTemplate")
        c:SetHeight(38)
        Skin(c, CARD, { 1, 1, 1, 0.06 })
        c.label = Text(c, "GameFontNormalSmall", MUTED[1], MUTED[2], MUTED[3])
        c.label:SetPoint("TOPLEFT", 8, -6)
        c.value = Text(c, "GameFontHighlight", TEXT[1], TEXT[2], TEXT[3])
        c.value:SetPoint("BOTTOMLEFT", 8, 6)
        return c
    end
    frame.vendorCard = Card()
    frame.vendorCard:SetPoint("TOPLEFT", 8, -46)
    frame.vendorCard:SetPoint("RIGHT", frame, "CENTER", -3, 0)
    frame.ahCard = Card()
    frame.ahCard:SetPoint("TOPRIGHT", -8, -46)
    frame.ahCard:SetPoint("LEFT", frame, "CENTER", 3, 0)
    -- gold edge on the auction card, it's the number most people watch
    local edge = frame.ahCard:CreateTexture(nil, "ARTWORK")
    edge:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.8)
    edge:SetPoint("TOPLEFT", 0, 0)
    edge:SetPoint("BOTTOMLEFT", 0, 0)
    edge:SetWidth(2)

    -- Stats line -------------------------------------------------------
    frame.stats = Text(frame, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
    frame.stats:SetPoint("TOPLEFT", 10, -90)
    frame.stats:SetPoint("TOPRIGHT", -10, -90)
    frame.stats:SetJustifyH("LEFT")

    -- Column labels ----------------------------------------------------
    local COL_AH, COL_VENDOR, COL_QTY = -16, -84, -152
    local function ColLabel(text, x, justify)
        local fs = Text(frame, "GameFontDisableSmall", MUTED[1] * 0.85, MUTED[2] * 0.85, MUTED[3] * 0.85)
        fs:SetPoint("BOTTOMRIGHT", frame, "TOPRIGHT", x, -HEADER_H + 2)
        fs:SetJustifyH(justify or "RIGHT")
        fs:SetText(text)
        return fs
    end
    local hItem = Text(frame, "GameFontDisableSmall", MUTED[1] * 0.85, MUTED[2] * 0.85, MUTED[3] * 0.85)
    hItem:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 12, -HEADER_H + 2)
    hItem:SetText("ITEM")
    ColLabel("QTY", COL_QTY)
    frame.hVendor = ColLabel("VENDOR", COL_VENDOR)
    frame.hAH = ColLabel("AUCTION", COL_AH)
    local sep = Line(frame, "ARTWORK", 1, 1, 1, 0.08)
    sep:SetPoint("TOPLEFT", 8, -HEADER_H)
    sep:SetPoint("TOPRIGHT", -8, -HEADER_H)

    -- Rows -------------------------------------------------------------
    for i = 1, MAX_ROWS do
        local r = CreateFrame("Button", nil, frame)
        r:SetHeight(ROW_H)
        r:SetPoint("TOPLEFT", frame, "TOPLEFT", 8, -HEADER_H - 1 - (i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -12, -HEADER_H - 1 - (i - 1) * ROW_H)
        if i % 2 == 0 then
            local stripe = r:CreateTexture(nil, "BACKGROUND")
            stripe:SetAllPoints()
            stripe:SetColorTexture(1, 1, 1, 0.025)
        end
        local hl = r:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.09)
        local hlBar = r:CreateTexture(nil, "HIGHLIGHT")
        hlBar:SetPoint("TOPLEFT")
        hlBar:SetPoint("BOTTOMLEFT")
        hlBar:SetWidth(2)
        hlBar:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)

        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(16, 16)
        r.icon:SetPoint("LEFT", 4, 0)
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.name = Text(r, "GameFontHighlightSmall")
        r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
        r.name:SetPoint("RIGHT", r, "RIGHT", COL_QTY - 26 + 12, 0)
        r.name:SetJustifyH("LEFT")
        r.count = Text(r, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
        r.count:SetPoint("RIGHT", r, "RIGHT", COL_QTY + 12, 0)
        r.count:SetJustifyH("RIGHT")
        r.vendor = Text(r, "GameFontHighlightSmall")
        r.vendor:SetPoint("RIGHT", r, "RIGHT", COL_VENDOR + 12, 0)
        r.vendor:SetJustifyH("RIGHT")
        r.ah = Text(r, "GameFontHighlightSmall")
        r.ah:SetPoint("RIGHT", r, "RIGHT", COL_AH + 12, 0)
        r.ah:SetJustifyH("RIGHT")

        r:SetScript("OnEnter", function(self)
            local e = self.entry
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if e.link then GameTooltip:SetHyperlink(e.link) else GameTooltip:SetText(e.name) end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Pickpocketed: " .. e.count, ACCENT[1], ACCENT[2], ACCENT[3])
            local v, vsrc = VendorPrice(e)
            if v then
                GameTooltip:AddDoubleLine("Vendor (" .. vsrc .. ")", Coin(v) .. " each  /  " .. Coin(v * e.count), 1, 1, 1, 1, 1, 1)
            else
                GameTooltip:AddDoubleLine("Vendor", "can't be sold", 1, 1, 1, 0.5, 0.5, 0.5)
            end
            local a, src = AHPrice(e)
            if a then
                GameTooltip:AddDoubleLine("Auction (" .. src .. ")", Coin(a) .. " each  /  " .. Coin(a * e.count), 1, 1, 1, 1, 1, 1)
            else
                GameTooltip:AddDoubleLine("Auction", "no price yet", 1, 1, 1, 0.5, 0.5, 0.5)
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetScript("OnClick", function(self)
            if self.entry and self.entry.link and IsModifiedClick and IsModifiedClick("CHATLINK") then
                ChatEdit_InsertLink(self.entry.link)
            end
        end)
        r:Hide()
        rows[i] = r
    end

    -- thin scroll indicator on the right edge
    frame.track = frame:CreateTexture(nil, "ARTWORK")
    frame.track:SetColorTexture(1, 1, 1, 0.05)
    frame.track:SetWidth(3)
    frame.track:SetPoint("TOPRIGHT", -5, -HEADER_H - 2)
    frame.track:SetPoint("BOTTOMRIGHT", -5, FOOTER_H + 2)
    frame.thumb = frame:CreateTexture(nil, "OVERLAY")
    frame.thumb:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.6)
    frame.thumb:SetWidth(3)

    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
        if IsControlKeyDown and IsControlKeyDown() then
            db.scale = math.max(0.5, math.min(1.6, (db.scale or 1) + delta * 0.05))
            ApplyScale()
        else
            scrollOffset = scrollOffset - delta * 2
            Refresh()
        end
    end)

    frame.empty = Text(frame, "GameFontDisableSmall", MUTED[1], MUTED[2], MUTED[3])
    frame.empty:SetPoint("TOP", frame, "TOP", 0, -HEADER_H - 30)
    frame.empty:SetText("Nothing yet. Go pick some pockets!")

    -- Footer -----------------------------------------------------------
    local footLine = Line(frame, "ARTWORK", 1, 1, 1, 0.08)
    footLine:SetPoint("BOTTOMLEFT", 8, FOOTER_H - 2)
    footLine:SetPoint("BOTTOMRIGHT", -8, FOOTER_H - 2)

    local sort = FlatButton(frame, "Sort: Most")
    sort:SetWidth(84)
    sort:SetPoint("BOTTOMLEFT", 8, 6)
    sort:SetScript("OnClick", function()
        local idx = 1
        for i, s in ipairs(SORTS) do if s == db.sort then idx = i end end
        db.sort = SORTS[idx % #SORTS + 1]
        Refresh()
    end)
    frame.sortBtn = sort

    local reset = FlatButton(frame, "Reset", { "Reset list", "Clears the pickpocket list. Saved prices are kept." })
    reset:SetWidth(60)
    reset:SetPoint("BOTTOMRIGHT", -22, 6)
    reset:SetScript("OnClick", function() StaticPopup_Show("GRABBYHANDS_RESET") end)

    local scan = FlatButton(frame, "Scan AH", { "Scan AH",
        "Looks up the current lowest price of every item on your list. The auction house must be open." })
    scan:SetPoint("LEFT", sort, "RIGHT", 6, 0)
    scan:SetPoint("RIGHT", reset, "LEFT", -6, 0)
    scan:SetScript("OnClick", StartScan)
    frame.scanBtn = scan

    -- Resize grip ------------------------------------------------------
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -3, 3)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        db.size = { math.floor(frame:GetWidth() + 0.5), math.floor(frame:GetHeight() + 0.5) }
        local a, _, ra, x, y = frame:GetPoint()
        db.pos = { a, ra, x, y }
        Refresh()
    end)
    frame:SetScript("OnSizeChanged", function() Refresh() end)
end

UpdateScanButton = function()
    if not frame or not frame.scanBtn then return end
    if scanning then
        frame.scanBtn:SetText(string.format("Scanning %d/%d", scanTotal - #scanQueue, scanTotal))
        frame.scanBtn:Disable()
    else
        frame.scanBtn:SetText("Scan AH")
        if ahOpen then frame.scanBtn:Enable() else frame.scanBtn:Disable() end
    end
end

-- Remember each item's last unit prices so a change can flash
-- green (went up) or red (went down) for a few seconds.
local lastPrice, flash = {}, {}
local FLASH_SECS = 4

local function TrackChange(key, kind, unit)
    local id = key .. ":" .. kind
    local old = lastPrice[id]
    lastPrice[id] = unit or false
    if old ~= nil and unit and old and unit ~= old then
        flash[id] = { up = unit > old, untilT = GetTime() + FLASH_SECS }
    end
end

local function SetPriceText(fs, key, kind, total)
    local f = flash[key .. ":" .. kind]
    if f and GetTime() < f.untilT and total then
        fs:SetText(Coin(total))
        if f.up then fs:SetTextColor(0.3, 1, 0.3) else fs:SetTextColor(1, 0.35, 0.35) end
    else
        flash[key .. ":" .. kind] = nil
        fs:SetText(total and Coin(total) or Coin(nil))
        fs:SetTextColor(TEXT[1], TEXT[2], TEXT[3])
    end
end

Refresh = function()
    if not frame or not frame:IsShown() then return end
    local data = db.data
    local list = SortedItems()

    local total, vendorTotal, ahTotal, unpriced = 0, 0, 0, 0
    local cache = {}
    for _, e in ipairs(list) do
        total = total + e.count
        local v, a = VendorPrice(e), AHPrice(e)
        cache[e] = { v = v, a = a }
        local key = tostring(EntryID(e) or e.name)
        TrackChange(key, "vendor", v)
        TrackChange(key, "ah", a)
        vendorTotal = vendorTotal + (v or 0) * e.count
        if a then ahTotal = ahTotal + a * e.count else unpriced = unpriced + 1 end
    end

    local tsm = TSMLoaded()
    frame.vendorCard.label:SetText(tsm and "VENDOR  |cff7a7d86TSM|r" or "VENDOR")
    frame.vendorCard.value:SetText(Coin(vendorTotal))
    local ahLabel = tsm and "AUCTION  |cff7a7d86TSM|r" or "AUCTION"
    if unpriced > 0 and #list > 0 then
        ahLabel = ahLabel .. string.format("  |cff7a7d86%d unpriced|r", unpriced)
    end
    frame.ahCard.label:SetText(ahLabel)
    frame.ahCard.value:SetText(Coin(ahTotal))
    frame.stats:SetText(string.format(
        "|cffffffff%d|r picks    |cffffffff%d|r items    %s coin    since %s",
        data.picks, total, Coin(data.money), date("%b %d", data.since)))
    frame.sortBtn:SetText(SORT_LABEL[db.sort] or "Sort: Most")
    UpdateScanButton()

    local visible = VisibleRows()
    local maxOffset = math.max(0, #list - visible)
    if scrollOffset > maxOffset then scrollOffset = maxOffset end
    if scrollOffset < 0 then scrollOffset = 0 end

    for i = 1, MAX_ROWS do
        local r = rows[i]
        local e = (i <= visible) and list[i + scrollOffset] or nil
        r.entry = e
        if e then
            local c = QualityColor(e.quality or 1)
            r.icon:SetTexture(e.icon or 134400)
            r.name:SetText(e.name)
            r.name:SetTextColor(c.r, c.g, c.b)
            r.count:SetText(e.count)
            local p = cache[e]
            local key = tostring(EntryID(e) or e.name)
            SetPriceText(r.vendor, key, "vendor", p.v and p.v * e.count)
            SetPriceText(r.ah, key, "ah", p.a and p.a * e.count)
            r:Show()
            -- keep an open tooltip live too
            if GameTooltip:IsShown() and GameTooltip:GetOwner() == r then
                r:GetScript("OnEnter")(r)
            end
        else
            r:Hide()
        end
    end

    -- scroll indicator
    if #list > visible then
        local trackH = visible * ROW_H - 4
        local thumbH = math.max(12, trackH * visible / #list)
        local y = (trackH - thumbH) * (scrollOffset / maxOffset)
        frame.thumb:ClearAllPoints()
        frame.thumb:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -5, -HEADER_H - 2 - y)
        frame.thumb:SetHeight(thumbH)
        frame.thumb:Show()
        frame.track:Show()
    else
        frame.thumb:Hide()
        frame.track:Hide()
    end

    if #list == 0 then frame.empty:Show() else frame.empty:Hide() end
end

ResetPriceMemory = function() wipe(lastPrice); wipe(flash) end

local function Toggle()
    if not frame then BuildWindow() end
    if frame:IsShown() then frame:Hide() else frame:Show(); Refresh() end
end

---------------------------------------------------------------------------
-- Minimap button (the logo). Click to open, drag to move around the map.
---------------------------------------------------------------------------
local minimapBtn

local function PlaceMinimapButton()
    local angle = math.rad(db.minimap.angle or 215)
    local radius = (Minimap:GetWidth() or 140) / 2 + 6
    minimapBtn:ClearAllPoints()
    minimapBtn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function ListTotals()
    local vt, at, n = 0, 0, 0
    for _, e in pairs(db.data.items) do
        n = n + e.count
        vt = vt + (VendorPrice(e) or 0) * e.count
        at = at + (AHPrice(e) or 0) * e.count
    end
    return n, vt, at
end

local function BuildMinimapButton()
    if minimapBtn or not Minimap then return end
    local b = CreateFrame("Button", "GrabbyHandsMinimapButton", Minimap)
    minimapBtn = b
    b:SetSize(32, 32)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp")
    b:RegisterForDrag("LeftButton")
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexture(LOGO_SMALL)
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetTexture(LOGO_SMALL)
    hl:SetBlendMode("ADD")
    hl:SetAlpha(0.35)

    b:SetScript("OnClick", function() Toggle() end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            db.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        local n, vt, at = ListTotals()
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText("Grabby Hands", ACCENT[1], ACCENT[2], ACCENT[3])
        GameTooltip:AddDoubleLine("Pockets picked", db.data.picks, 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Items", n, 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Vendor value", Coin(vt), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Auction value", Coin(at), 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Click to open the list. Drag to move.", 0.55, 0.57, 0.62)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)

    PlaceMinimapButton()
    if db.minimap.hide then b:Hide() end
end

---------------------------------------------------------------------------
-- Reset confirmation
---------------------------------------------------------------------------
StaticPopupDialogs["GRABBYHANDS_RESET"] = {
    text = "Clear your Grabby Hands pickpocket list?",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function() ResetList() end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
SLASH_GRABBYHANDS1 = "/gh"
SLASH_GRABBYHANDS2 = "/grabbyhands"
SlashCmdList["GRABBYHANDS"] = function(msg)
    local raw = (msg or ""):match("^%s*(.-)%s*$")
    msg = raw:lower()
    local cmd, arg = raw:match("^(%S+)%s+(.+)$")
    if cmd and cmd:lower() == "source" then
        db.tsmAH = arg
        print("|cff88ccffGrabby Hands:|r auction prices now use TSM source: " .. arg)
        if Refresh then Refresh() end
    elseif msg == "source" then
        db.tsmAH = nil
        print("|cff88ccffGrabby Hands:|r auction prices back to TSM " .. DEFAULT_TSM_AH ..
            (TSMLoaded() and "" or "  (TSM is not loaded)"))
        if Refresh then Refresh() end
    elseif msg == "reset" then
        StaticPopup_Show("GRABBYHANDS_RESET")
    elseif msg == "print" then
        local list = SortedItems()
        print(string.format("|cff88ccffGrabby Hands:|r %d pockets picked, %s coin", db.data.picks, CoinText(db.data.money)))
        if #list == 0 then print("  (nothing yet)") end
        local vt, at = 0, 0
        for _, e in ipairs(list) do
            local v, a = VendorPrice(e), AHPrice(e)
            vt = vt + (v or 0) * e.count
            at = at + (a or 0) * e.count
            print("  " .. (e.link or e.name) .. " x" .. e.count .. "   vendor " .. Coin(v and v * e.count) .. "   AH " .. Coin(a and a * e.count))
        end
        print("  Vendor total: " .. Coin(vt) .. "   Auction total: " .. Coin(at))
    elseif cmd and cmd:lower() == "scale" then
        local v = tonumber(arg)
        if v and v >= 0.5 and v <= 1.6 then
            db.scale = v
            if ApplyScale then ApplyScale() end
            print("|cff88ccffGrabby Hands:|r window scale " .. v)
        else
            print("|cff88ccffGrabby Hands:|r scale must be between 0.5 and 1.6 (e.g. /gh scale 0.8)")
        end
    elseif msg == "resetwindow" then
        db.pos, db.size, db.scale = nil, nil, nil
        if frame then
            frame:ClearAllPoints(); frame:SetPoint("CENTER")
            frame:SetSize(DEFAULT_W, DEFAULT_H); ApplyScale()
        end
        print("|cff88ccffGrabby Hands:|r window size and position reset.")
    elseif msg == "minimap" then
        db.minimap.hide = not db.minimap.hide
        if minimapBtn then
            if db.minimap.hide then minimapBtn:Hide() else minimapBtn:Show() end
        else
            pcall(BuildMinimapButton)
        end
        print("|cff88ccffGrabby Hands:|r minimap button " .. (db.minimap.hide and "hidden" or "shown"))
    elseif msg == "scan" then
        StartScan()
    elseif msg == "help" then
        print("|cff88ccffGrabby Hands:|r /gh  open list   /gh reset  clear list   /gh print  list in chat   /gh scan  AH prices   /gh scale 0.8   /gh resetwindow   /gh minimap   /gh source <TSM price>  e.g. DBMinBuyout")
    else
        Toggle()
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("UNIT_SPELLCAST_SENT")
ev:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
ev:RegisterEvent("LOOT_READY")
ev:RegisterEvent("LOOT_OPENED")
ev:RegisterEvent("LOOT_SLOT_CLEARED")
ev:RegisterEvent("LOOT_CLOSED")
ev:RegisterEvent("PLAYER_MONEY")
ev:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON then InitDB() end
    elseif event == "PLAYER_LOGIN" then
        if not db then InitDB() end
        PICK_POCKET_NAME = SpellName(PICK_POCKET_ID)
        pcall(BuildMinimapButton)
    elseif not db then
        return
    elseif event == "UNIT_SPELLCAST_SENT" then
        local unit, _, _, spellID = ...
        if unit == "player" and IsPickPocketSpell(spellID) then pendingUntil = GetTime() + 3 end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if unit == "player" and IsPickPocketSpell(spellID) then pendingUntil = GetTime() + 3 end
    elseif event == "LOOT_READY" or event == "LOOT_OPENED" then
        pcall(RecordLoot)
    elseif event == "LOOT_SLOT_CLEARED" then
        pcall(OnSlotCleared, ...)
    elseif event == "LOOT_CLOSED" then
        pcall(OnLootClosed)
    elseif event == "PLAYER_MONEY" then
        pcall(OnMoney)
    end
end)
