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

-- true / false from a game call, or nil when the answer is hidden from addons
local function Truthy(fn, ...)
    if not fn then return nil end
    local ok, v = pcall(fn, ...)
    if not ok or v == nil or IsSecret(v) then return nil end
    local ok2, b = pcall(function() return v and true or false end)
    if ok2 then return b end
    return nil
end

local function IsRogue()
    local ok, _, class = pcall(UnitClass, "player")
    if not ok or class == nil or IsSecret(class) then return false end
    return class == "ROGUE"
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
-- Log and error protection
---------------------------------------------------------------------------
-- Nothing here prints to chat. /gh report shows it in a copy window.
local LOG, LOG_MAX = {}, 60
local function Log(msg)
    LOG[#LOG + 1] = date("%H:%M:%S") .. "  " .. tostring(msg)
    if #LOG > LOG_MAX then table.remove(LOG, 1) end
end

local function AddError(err)
    err = tostring(err)
    Log("ERROR " .. err)
    if not db then return end
    db.errors = db.errors or {}
    for _, e in ipairs(db.errors) do
        if e.msg == err then e.n = (e.n or 1) + 1; e.t = time(); return end
    end
    table.insert(db.errors, { msg = err, t = time(), n = 1 })
    while #db.errors > 20 do table.remove(db.errors, 1) end
end

-- Wraps a function so an error in it is noted for /gh report and never
-- stops the rest of the addon.
local function Guard(fn)
    if not fn then return nil end
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then AddError(err) end
    end
end

local function SafeScript(obj, name, fn)
    obj:SetScript(name, Guard(fn))
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
-- Schema 2: all-time list (db.data) and this play session (db.session) have
-- the same shape. Each has pickpocketed items plus what came out of junkboxes.
local SCHEMA = 3
local RECENT_SECS = 10 * 60  -- remember picked mobs across /reload this long

local function NewBox()
    return { items = {}, money = 0, opened = 0 }
end

local function NewData()
    return { items = {}, picks = 0, money = 0, since = time(), box = NewBox(),
        tries = { casts = 0, loot = 0, empty = 0, nopockets = 0 }, mobs = {} }
end

local function FixData(d)
    if type(d) ~= "table" then return NewData() end
    d.items = d.items or {}
    d.picks = d.picks or 0
    d.money = d.money or 0
    d.since = d.since or time()
    if type(d.box) ~= "table" then d.box = NewBox() end
    if type(d.tries) ~= "table" then d.tries = {} end
    for _, k in ipairs({ "casts", "loot", "empty", "nopockets" }) do d.tries[k] = d.tries[k] or 0 end
    if type(d.mobs) ~= "table" then d.mobs = {} end
    d.box.items = d.box.items or {}
    d.box.money = d.box.money or 0
    d.box.opened = d.box.opened or 0
    return d
end

local MIGRATIONS = {
    -- 1 -> 2: junkbox contents, sessions, reload memory, error list
    [2] = function()
        db.data = FixData(db.data)
        db.session = NewData()
        db.recent = {}
        db.errors = {}
    end,
    -- 2 -> 3: pick success counts (filled in by FixData), mob timers and loot alerts settings
    [3] = function() end,
}

local function InitDB()
    if GrabbyHandsDB == nil and type(StickyFingersDB) == "table" then
        GrabbyHandsDB = StickyFingersDB  -- carry over a renamed Sticky Fingers save
    end
    StickyFingersDB = nil
    GrabbyHandsDB = GrabbyHandsDB or {}
    db = GrabbyHandsDB
    local from = db.schema or 1
    for v = from + 1, SCHEMA do
        if MIGRATIONS[v] then
            local ok, err = pcall(MIGRATIONS[v])
            if not ok then AddError("upgrade to data version " .. v .. ": " .. tostring(err)) end
        end
    end
    db.schema = SCHEMA
    db.data = FixData(db.data)
    db.session = FixData(db.session)
    db.sort = db.sort or "count"
    db.minimap = db.minimap or {}
    db.prices = db.prices or {}
    db.recent = db.recent or {}
    db.errors = db.errors or {}
    db.marks = db.marks or { on = true, refill = 10 }
    db.alerts = db.alerts or { quality = 2, value = 0, sound = true }
    db.lockbox = db.lockbox or {}
    db.lockbox.learned = db.lockbox.learned or {}
    db.lockbox.skill = db.lockbox.skill or {}
    db.view = db.view or {}
    db.view.scope = db.view.scope or "all"
    db.view.src = db.view.src or "pockets"
    local now = time()
    for g, t in pairs(db.recent) do
        if now - t > RECENT_SECS then db.recent[g] = nil end
    end
end

local Refresh -- forward
local ResetPriceMemory -- forward
local ShowReport -- forward
local Lockbox = {} -- filled in by the Lockboxes section
local Marks, Alerts = {}, {} -- filled in by the Pick marks and Rare loot alert sections

local function ResetList()
    db.data = NewData()
    db.session = NewData()
    wipe(db.recent)
    if ResetPriceMemory then ResetPriceMemory() end
    Log("list reset")
    print("|cff88ccffGrabby Hands:|r pickpocket list cleared.")
    if Refresh then Refresh() end
end

local function NewSession()
    db.session = NewData()
    Log("new session")
    if Refresh then Refresh() end
end

-- Adds to both the all-time list and this session.
local function BothData(fn)
    fn(db.data)
    fn(db.session)
end

local function AddItem(kind, p)
    BothData(function(d)
        local list = (kind == "box") and d.box.items or d.items
        local e = list[p.key]
        if not e then
            e = { name = p.name, count = 0, quality = p.quality }
            list[p.key] = e
        end
        e.count = e.count + p.qty
        e.link = p.link or e.link
        e.icon = p.icon or e.icon
        e.quality = p.quality or e.quality
        e.last = time()
    end)
    if Alerts.Check then
        local ok, err = pcall(Alerts.Check, kind, p)
        if not ok then AddError("loot alert: " .. tostring(err)) end
    end
end

---------------------------------------------------------------------------
-- Detection
---------------------------------------------------------------------------
-- A loot window is pickpocket loot when either:
--  1. you cast Pick Pocket within the last few seconds, or
--  2. you are stealthed and your target is alive and hostile
--     (you can only open a living mob's loot by picking its pocket).
-- It is junkbox loot when the thing being looted is an item you have
-- pickpocketed before, or any lockbox or junkbox.
local pendingUntil = 0
local castEventsSeen = false  -- once the game has reported a Pick Pocket cast, the stealth backup is off
local lootKind            -- "pocket", "box" or nil
local lastMoney = 0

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
    if GetTime() <= pendingUntil then return true, "Pick Pocket cast" end
    -- backup for clients that don't report the cast: looting a living, hostile target while stealthed.
    -- Off once a cast has been seen, since a corpse looted while targeting a live mob would also match it.
    if castEventsSeen then return false end
    local stealthed = IsStealthed and Safe(IsStealthed)
    if stealthed == true and LivingHostileTarget() then return true, "stealthed, living target" end
    return false
end

-- Which bag item is being opened? Asked of the loot source first; the last
-- item you used from your bags is the fallback.
local lastUsed = { id = nil, t = 0 }

local function NoteUsedItem(id)
    if type(id) == "number" and not IsSecret(id) then lastUsed.id, lastUsed.t = id, GetTime() end
end

local function NoteUsedBagSlot(bag, slot)
    local id
    if C_Container and C_Container.GetContainerItemID then id = Safe(C_Container.GetContainerItemID, bag, slot) end
    if not id and GetContainerItemID then id = Safe(GetContainerItemID, bag, slot) end
    NoteUsedItem(id)
end

local function NoteUsedItemByName(item)
    if type(item) == "number" then NoteUsedItem(item) return end
    if type(item) ~= "string" then return end
    local id = ItemIDFromLink(item)
    if not id and C_Item and C_Item.GetItemInfoInstant then id = Safe(C_Item.GetItemInfoInstant, item) end
    if not id and GetItemInfoInstant then id = Safe(GetItemInfoInstant, item) end
    NoteUsedItem(id)
end

local function OpenedItemID()
    if GetLootSourceInfo then
        local guid = Safe(GetLootSourceInfo, 1)
        if type(guid) == "string" and not IsSecret(guid) and guid:find("^Item%-") then
            if C_Item and C_Item.GetItemIDByGUID then
                local id = Safe(C_Item.GetItemIDByGUID, guid)
                if type(id) == "number" then return id, "loot source" end
            end
        end
    end
    if lastUsed.id and GetTime() - lastUsed.t < 3 then return lastUsed.id, "item you just used" end
end

local function IsBoxItem(id)
    if not id then return false end
    if db.data.items[id] then return true end  -- you pickpocketed one of these
    local getter = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local name = getter and Safe(getter, id)
    if type(name) == "string" and not IsSecret(name) then
        local n = name:lower()
        return n:find("lockbox") ~= nil or n:find("junkbox") ~= nil
    end
    return false
end

-- Items are NOT counted when the loot window opens. Each slot is remembered
-- as "pending" and only counted when the game fires LOOT_SLOT_CLEARED for it,
-- which only happens when the item actually goes into your bags. If your
-- bags are full the slot is never cleared, so it is never counted.
local pending = {}         -- [slot] = { key, name, link, icon, quality, qty }
local moneySlots = {}      -- [slot] = true for coin slots in this window
local currentGUID
local windowCounted = false  -- has this window counted a pick / box yet?

-- Coin is credited once per coin slot, only from a gold change while a
-- pickpocket or junkbox window is open (or just after you looted its coin
-- and closed it). Gold from anything else is never counted.
local coinCredits, coinCleared, coinCredited = 0, 0, 0
local coinGraceUntil, coinKind = 0, nil

local function TargetGUID()
    local g = Safe(UnitGUID, "target")
    if g == nil or IsSecret(g) then return nil end
    return g
end

local function CountWindow()
    if windowCounted then return end
    windowCounted = true
    if lootKind == "box" then
        BothData(function(d) d.box.opened = d.box.opened + 1 end)
        return
    end
    if currentGUID then
        local t = db.recent[currentGUID]
        if t and time() - t < RECENT_SECS then
            Log("same mob as before, not counted as a new pick")
            return
        end
        db.recent[currentGUID] = time()
    end
    BothData(function(d) d.picks = d.picks + 1 end)
end

-- isFromItem: from LOOT_OPENED (nil from LOOT_READY, which doesn't say)
local function RecordLoot(isFromItem)
    if lootKind then
        -- the game says this loot isn't from an item: it isn't a box (a corpse looted just after using an item)
        if lootKind == "box" and isFromItem == false and not windowCounted then
            Log("  not from an item after all: not counted as a box")
            wipe(pending)
            wipe(moneySlots)
            coinCredits = 0
            lootKind = nil
        end
        return
    end
    local kind, why
    local isPP, ppWhy = IsPickPocketLoot()
    if isPP then
        kind, why = "pocket", ppWhy
    elseif isFromItem ~= false then
        local id, how = OpenedItemID()
        if IsBoxItem(id) then kind, why = "box", "opened item " .. tostring(id) .. " (" .. how .. ")" end
    end
    if not kind then return end

    lootKind, coinKind = kind, kind
    pendingUntil = 0
    windowCounted = false
    wipe(pending)
    wipe(moneySlots)
    currentGUID = (kind == "pocket") and TargetGUID() or nil
    coinCredits, coinCleared, coinCredited = 0, 0, 0
    lastMoney = GetMoney()

    local n = Safe(GetNumLootItems) or 0
    Log((kind == "pocket" and "pickpocket" or "junkbox") .. " loot: " .. why .. ", " .. n .. " slot(s)")
    if kind == "pocket" and Marks.OnPocketLoot then
        local ok, err = pcall(Marks.OnPocketLoot, n)
        if not ok then AddError("pick count: " .. tostring(err)) end
    end
    local moneyType = (Enum and Enum.LootSlotType and Enum.LootSlotType.Money) or 2
    for slot = 1, n do
        local slotType = Safe(GetLootSlotType, slot)
        if slotType == moneyType then
            moneySlots[slot] = true
            coinCredits = coinCredits + 1
        else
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
    if not lootKind or slot == nil or IsSecret(slot) then return end
    if moneySlots[slot] then
        moneySlots[slot] = nil
        coinCleared = coinCleared + 1
        return
    end
    local p = pending[slot]
    if not p then return end
    pending[slot] = nil
    CountWindow()
    AddItem(lootKind, p)
    Log("  looted " .. p.qty .. "x " .. p.name)
    if Refresh then Refresh() end
end

local function OnLootClosed()
    if lootKind then
        for _, p in pairs(pending) do Log("  left behind: " .. p.qty .. "x " .. p.name) end
        -- coin looted but its gold change not seen yet: allow it for 2 seconds
        coinCredits = math.max(0, coinCleared - coinCredited)
        coinGraceUntil = GetTime() + 2
    end
    wipe(pending)
    wipe(moneySlots)
    lootKind = nil
end

local function OnMoney()
    local now = GetMoney()
    local delta = now - lastMoney
    lastMoney = now
    if delta <= 0 or coinCredits <= 0 then return end
    if not lootKind and GetTime() > coinGraceUntil then return end
    coinCredits = coinCredits - 1
    coinCredited = coinCredited + 1
    local kind = lootKind or coinKind
    local open = lootKind
    lootKind = kind
    CountWindow()
    lootKind = open
    BothData(function(d)
        if kind == "box" then d.box.money = d.box.money + delta else d.money = d.money + delta end
    end)
    Log("  coin " .. CoinText(delta))
    if Refresh then Refresh() end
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
    for _, list in ipairs({ db.data.items, db.data.box.items }) do
        for _, e in pairs(list) do
            local id = EntryID(e)
            if id then set[id] = true end
        end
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
        C_Timer.After(0.5, Guard(ScanNext))
        return
    end
    local id = table.remove(scanQueue, 1)
    local key = C_AuctionHouse.MakeItemKey(id)
    local priceSort = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
    local sent = pcall(C_AuctionHouse.SendSearchQuery, key, { { sortOrder = priceSort, reverseSort = false } }, false)
    if not sent then Log("AH search failed for item " .. tostring(id)) end
    if UpdateScanButton then UpdateScanButton() end
    C_Timer.After(1.5, Guard(ScanNext))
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
SafeScript(pe, "OnEvent", function(_, event, ...)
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
local HEADER_H = 138   -- title bar, view toggles, totals, stats line, column labels
local FOOTER_H = 32
local MAX_ROWS = 40
local DEFAULT_W, DEFAULT_H = 360, HEADER_H + FOOTER_H + ROW_H * 10
local MIN_W, MIN_H, MAX_W, MAX_H = 300, HEADER_H + FOOTER_H + ROW_H * 3, 640, HEADER_H + FOOTER_H + ROW_H * MAX_ROWS
local WHITE = "Interface\\ChatFrame\\ChatFrameBackground"  -- plain flat texture, used by Forever's chat frames

local ACCENT = { 1, 0.82, 0.28 }           -- rogue gold
local BG     = { 0.05, 0.055, 0.07, 0.95 }
local CARD   = { 1, 1, 1, 0.04 }
local BORDER = { 0.2, 0.21, 0.26, 1 }
local MUTED  = { 0.68, 0.70, 0.75 }
local TEXT   = { 0.93, 0.93, 0.95 }

local function CoinIcon(atlas)
    if CreateAtlasMarkup then
        local ok, m = pcall(CreateAtlasMarkup, atlas, 10, 10, 1, 0)
        if ok and type(m) == "string" then return m end
    end
    return "|A:" .. atlas .. ":10:10:1:0|a"
end
local GOLD, SILVER, COPPER = CoinIcon("coin-gold"), CoinIcon("coin-silver"), CoinIcon("coin-copper")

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

-- What the window shows: this session or all time, and pockets, junkbox
-- contents, or both together.
local function ScopeData()
    return (db.view.scope == "session") and db.session or db.data
end

local function ViewEntries(d, src)
    d, src = d or ScopeData(), src or db.view.src
    if src == "pockets" then return d.items end
    if src == "boxes" then return d.box.items end
    local merged = {}
    for _, list in ipairs({ d.items, d.box.items }) do
        for k, e in pairs(list) do
            local m = merged[k]
            if not m then
                m = { name = e.name, link = e.link, icon = e.icon, quality = e.quality, count = 0 }
                merged[k] = m
            end
            m.count = m.count + e.count
            m.link, m.icon = m.link or e.link, m.icon or e.icon
        end
    end
    return merged
end

local function ViewCoin(d, src)
    d, src = d or ScopeData(), src or db.view.src
    if src == "pockets" then return d.money end
    if src == "boxes" then return d.box.money end
    return d.money + d.box.money
end

local function SortedItems()
    local list = {}
    for _, e in pairs(ViewEntries()) do list[#list + 1] = e end
    if db.sort == "name" then
        table.sort(list, function(a, b) return a.name < b.name end)
    elseif db.sort == "value" then
        local v = {}
        for _, e in ipairs(list) do v[e] = RowValue(e) end
        table.sort(list, function(a, b)
            if v[a] ~= v[b] then return v[a] > v[b] end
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
    SafeScript(b, "OnEnter", function(self)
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
    SafeScript(b, "OnLeave", function(self)
        if self.Paint then self:Paint() end
        GameTooltip:Hide()
    end)
    b.Paint = function(self)
        if not self.SetBackdropColor then return end
        if self.selected then
            self:SetBackdropColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.24)
            self:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.85)
        else
            self:SetBackdropColor(1, 1, 1, 0.05)
            self:SetBackdropBorderColor(BORDER[1], BORDER[2], BORDER[3], 1)
        end
    end
    return b
end

-- A row of joined buttons where one is picked, e.g. Session | All time.
local function Segmented(parent, options, get, set)
    local group = { buttons = {} }
    local prev
    for _, o in ipairs(options) do
        local b = FlatButton(parent, o.label, o.tip)
        b:SetWidth(o.width)
        b:SetHeight(18)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", -1, 0) end
        SafeScript(b, "OnClick", function() set(o.value) end)
        b.value = o.value
        group.buttons[#group.buttons + 1] = b
        prev = b
    end
    group.first = group.buttons[1]
    group.last = prev
    function group:Update()
        local cur = get()
        for _, b in ipairs(self.buttons) do
            b.selected = (b.value == cur)
            b:Paint()
        end
    end
    return group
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
    SafeScript(frame, "OnDragStart", frame.StartMoving)
    SafeScript(frame, "OnDragStop", function(self)
        self:StopMovingOrSizing()
        local a, _, ra, x, y = self:GetPoint()
        db.pos = { a, ra, x, y }
    end)
    frame:Hide()
    -- not added to UISpecialFrames on purpose: Escape does not close it
    ApplyScale()

    -- Live prices: re-read TSM / scan prices every second while open.
    local sinceRefresh = 0
    SafeScript(frame, "OnUpdate", function(_, elapsed)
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
    SafeScript(close, "OnClick", function() frame:Hide() end)
    SafeScript(close, "OnEnter", function() cx:SetTextColor(1, 0.35, 0.35) end)
    SafeScript(close, "OnLeave", function() cx:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end)

    -- lockbox window button, left of the close button
    local lb = CreateFrame("Button", nil, frame)
    lb:SetSize(22, 22)
    lb:SetPoint("RIGHT", close, "LEFT", -4, 0)
    local lbIcon = lb:CreateTexture(nil, "ARTWORK")
    lbIcon:SetAllPoints()
    lbIcon:SetTexture("Interface\\Icons\\INV_Misc_Bag_10_Black")
    lbIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local lbHl = lb:CreateTexture(nil, "HIGHLIGHT")
    lbHl:SetAllPoints()
    lbHl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.25)
    SafeScript(lb, "OnClick", function() Lockbox.Toggle() end)
    SafeScript(lb, "OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Lockboxes")
        GameTooltip:AddLine("Pick or open the lockboxes in your bags (/gh pl).", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    SafeScript(lb, "OnLeave", function() GameTooltip:Hide() end)

    -- View toggles -----------------------------------------------------
    frame.scopeSeg = Segmented(frame, {
        { label = "Session", value = "session", width = 58,
          tip = { "This session", "Only what you've picked since you logged in, with gold per hour." } },
        { label = "All time", value = "all", width = 58,
          tip = { "All time", "Everything since the list was last reset." } },
    }, function() return db.view.scope end, function(v) db.view.scope = v; Refresh() end)
    frame.scopeSeg.first:SetPoint("TOPLEFT", 8, -44)

    frame.srcSeg = Segmented(frame, {
        { label = "Pockets", value = "pockets", width = 50,
          tip = { "Pockets", "What you pickpocketed." } },
        { label = "Boxes", value = "boxes", width = 44,
          tip = { "Box contents", "What came out of junkboxes and lockboxes you opened." } },
        { label = "Both", value = "both", width = 40,
          tip = { "Both", "Pockets and box contents together." } },
    }, function() return db.view.src end, function(v) db.view.src = v; Refresh() end)
    frame.srcSeg.last:ClearAllPoints()
    frame.srcSeg.last:SetPoint("TOPRIGHT", -8, -44)
    -- lay the other two out leftwards from the right edge
    frame.srcSeg.buttons[2]:ClearAllPoints()
    frame.srcSeg.buttons[2]:SetPoint("RIGHT", frame.srcSeg.buttons[3], "LEFT", 1, 0)
    frame.srcSeg.buttons[1]:ClearAllPoints()
    frame.srcSeg.buttons[1]:SetPoint("RIGHT", frame.srcSeg.buttons[2], "LEFT", 1, 0)

    -- Totals cards -----------------------------------------------------
    local function Card()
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
    frame.vendorCard:SetPoint("TOPLEFT", 8, -68)
    frame.vendorCard:SetPoint("RIGHT", frame, "CENTER", -3, 0)
    frame.ahCard = Card()
    frame.ahCard:SetPoint("TOPRIGHT", -8, -68)
    frame.ahCard:SetPoint("LEFT", frame, "CENTER", 3, 0)
    -- gold edge on the auction card, it's the number most people watch
    local edge = frame.ahCard:CreateTexture(nil, "ARTWORK")
    edge:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.8)
    edge:SetPoint("TOPLEFT", 0, 0)
    edge:SetPoint("BOTTOMLEFT", 0, 0)
    edge:SetWidth(2)

    -- Stats line -------------------------------------------------------
    frame.stats = Text(frame, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
    frame.stats:SetPoint("TOPLEFT", 10, -114)
    frame.stats:SetPoint("TOPRIGHT", -10, -114)
    frame.stats:SetJustifyH("LEFT")

    -- hover the stats line: how often each kind of mob had something in its pockets
    local statsHover = CreateFrame("Frame", nil, frame)
    statsHover:SetPoint("TOPLEFT", frame.stats, "TOPLEFT", 0, 3)
    statsHover:SetPoint("BOTTOMRIGHT", frame.stats, "BOTTOMRIGHT", 0, -3)
    statsHover:EnableMouse(true)
    SafeScript(statsHover, "OnEnter", function(self)
        local d = ScopeData()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("Pick Pocket results", ACCENT[1], ACCENT[2], ACCENT[3])
        local t = d.tries
        if t.casts == 0 and t.nopockets == 0 then
            GameTooltip:AddLine("No picks counted yet.", 1, 1, 1)
        else
            GameTooltip:AddDoubleLine("Had loot", ("%d of %d (%d%%)"):format(t.loot, t.casts,
                t.casts > 0 and math.floor(t.loot * 100 / t.casts + 0.5) or 0), 0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("Empty pockets", t.empty, 0.8, 0.8, 0.8, 1, 1, 1)
            GameTooltip:AddDoubleLine("No pockets to pick", t.nopockets, 0.8, 0.8, 0.8, 1, 1, 1)
            local mobs = {}
            for name, m in pairs(d.mobs) do mobs[#mobs + 1] = { name = name, m = m } end
            table.sort(mobs, function(a, b)
                if a.m.casts ~= b.m.casts then return a.m.casts > b.m.casts end
                return a.name < b.name
            end)
            if #mobs > 0 then
                GameTooltip:AddLine(" ")
                GameTooltip:AddDoubleLine("Mob", "had loot", MUTED[1], MUTED[2], MUTED[3], MUTED[1], MUTED[2], MUTED[3])
            end
            for i = 1, math.min(15, #mobs) do
                local x = mobs[i]
                local right
                if x.m.casts > 0 then
                    right = ("%d of %d (%d%%)"):format(x.m.loot, x.m.casts, math.floor(x.m.loot * 100 / x.m.casts + 0.5))
                else
                    right = "no pockets"
                end
                GameTooltip:AddDoubleLine(x.name, right, 1, 1, 1, 1, 1, 1)
            end
            if #mobs > 15 then GameTooltip:AddLine(("and %d more"):format(#mobs - 15), MUTED[1], MUTED[2], MUTED[3]) end
        end
        GameTooltip:Show()
    end)
    SafeScript(statsHover, "OnLeave", function() GameTooltip:Hide() end)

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

        SafeScript(r, "OnEnter", function(self)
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
        SafeScript(r, "OnLeave", function() GameTooltip:Hide() end)
        SafeScript(r, "OnClick", function(self)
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
    SafeScript(frame, "OnMouseWheel", function(_, delta)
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
    SafeScript(sort, "OnClick", function()
        local idx = 1
        for i, s in ipairs(SORTS) do if s == db.sort then idx = i end end
        db.sort = SORTS[idx % #SORTS + 1]
        Refresh()
    end)
    frame.sortBtn = sort

    local reset = FlatButton(frame, "Reset", { "Reset list", "Clears the pickpocket list. Saved prices are kept." })
    reset:SetWidth(60)
    reset:SetPoint("BOTTOMRIGHT", -22, 6)
    SafeScript(reset, "OnClick", function() StaticPopup_Show("GRABBYHANDS_RESET") end)

    local scan = FlatButton(frame, "Scan AH", { "Scan AH",
        "Looks up the current lowest price of every item on your list. The auction house must be open." })
    scan:SetPoint("LEFT", sort, "RIGHT", 6, 0)
    scan:SetPoint("RIGHT", reset, "LEFT", -6, 0)
    SafeScript(scan, "OnClick", StartScan)
    frame.scanBtn = scan

    -- Resize grip ------------------------------------------------------
    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(14, 14)
    grip:SetPoint("BOTTOMRIGHT", -3, 3)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    SafeScript(grip, "OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
    SafeScript(grip, "OnMouseUp", function()
        frame:StopMovingOrSizing()
        db.size = { math.floor(frame:GetWidth() + 0.5), math.floor(frame:GetHeight() + 0.5) }
        local a, _, ra, x, y = frame:GetPoint()
        db.pos = { a, ra, x, y }
        Refresh()
    end)
    SafeScript(frame, "OnSizeChanged", function() Refresh() end)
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
    local data = ScopeData()
    local src = db.view.src
    local list = SortedItems()

    local total, vendorTotal, ahTotal, unpriced, worth = 0, 0, 0, 0, 0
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
        worth = worth + (a or v or 0) * e.count
    end
    local coin = ViewCoin(data, src)

    local tsm = TSMLoaded()
    frame.vendorCard.label:SetText(tsm and "VENDOR  |cff7a7d86TSM|r" or "VENDOR")
    frame.vendorCard.value:SetText(Coin(vendorTotal))
    local ahLabel = tsm and "AUCTION  |cff7a7d86TSM|r" or "AUCTION"
    if unpriced > 0 and #list > 0 then
        ahLabel = ahLabel .. string.format("  |cff7a7d86%d unpriced|r", unpriced)
    end
    frame.ahCard.label:SetText(ahLabel)
    frame.ahCard.value:SetText(Coin(ahTotal))
    local parts = {}
    if src ~= "boxes" then
        parts[#parts + 1] = "|cffffffff" .. data.picks .. "|r picks"
        if data.tries.casts > 0 then
            parts[#parts + 1] = "|cffffffff" .. math.floor(data.tries.loot * 100 / data.tries.casts + 0.5) .. "%|r had loot"
        end
    end
    if src ~= "pockets" then parts[#parts + 1] = "|cffffffff" .. data.box.opened .. "|r boxes" end
    parts[#parts + 1] = "|cffffffff" .. total .. "|r items"
    parts[#parts + 1] = Coin(coin) .. " coin"
    if db.view.scope == "session" then
        local secs = math.max(0, time() - data.since)
        if secs >= 300 then
            parts[#parts + 1] = Coin((worth + coin) * 3600 / secs) .. "/hr"
        else
            parts[#parts + 1] = "|cff7a7d86-/hr|r"
        end
        parts[#parts + 1] = string.format("%dh %02dm", math.floor(secs / 3600), math.floor(secs % 3600 / 60))
    else
        parts[#parts + 1] = "since " .. date("%b %d", data.since)
    end
    frame.stats:SetText(table.concat(parts, "   "))
    frame.scopeSeg:Update()
    frame.srcSeg:Update()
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

    if #list == 0 then
        if src == "boxes" then
            frame.empty:SetText("No box contents yet. Open a junkbox you pickpocketed.")
        else
            frame.empty:SetText("Nothing yet. Go pick some pockets!")
        end
        frame.empty:Show()
    else
        frame.empty:Hide()
    end
end

ResetPriceMemory = function() wipe(lastPrice); wipe(flash) end

local function Toggle()
    if not frame then BuildWindow() end
    if frame:IsShown() then frame:Hide() else frame:Show(); Refresh() end
end

---------------------------------------------------------------------------
-- Lockboxes: one button (or key) that picks the next locked box in your
-- bags, or opens it once it's unlocked. A small button shows up while you
-- have boxes; click it for the window. Steps aside when Gilded Ledger is
-- loaded, since it has the same window.
---------------------------------------------------------------------------
BINDING_HEADER_GRABBYHANDS = "Grabby Hands"
_G["BINDING_NAME_CLICK GrabbyHandsPickButton:LeftButton"] = "Pick or open the next lockbox"

do
    local PICK_LOCK = 1804
    local LOCK_SKILL_LINE = 633
    -- boxes that stay worth opening once unlocked; others are learned the first time they're seen locked
    local BOXES = { [4632] = true, [4633] = true, [4634] = true, [4636] = true, [4637] = true, [4638] = true,
        [5758] = true, [5759] = true, [5760] = true, [16882] = true, [16883] = true, [16884] = true, [16885] = true }
    local MODES = { button = { "Small button", "window" }, window = { "Opens by itself", "off" }, off = { "Off", "button" } }
    -- errors that mean "not now", not "not this box"
    local NOT_NOW = { "SPELL_FAILED_SPELL_IN_PROGRESS", "SPELL_FAILED_NOT_READY", "ERR_SPELL_COOLDOWN",
        "ERR_ABILITY_COOLDOWN", "ERR_ITEM_COOLDOWN", "SPELL_FAILED_INTERRUPTED", "SPELL_FAILED_MOVING", "ERR_INV_FULL",
        "ERR_BAG_FULL", "ERR_ITEM_LOCKED", "SPELL_FAILED_AFFECTING_COMBAT", "ERR_NOT_IN_COMBAT", "ERR_LOOT_GONE",
        "ERR_OBJECT_IS_BUSY", "SPELL_FAILED_CASTER_DEAD" }

    local panel, nudge
    local picked, failed = {}, {}   -- bag:slot:itemID -> Pick Lock worked / times the game refused it
    local noLock = {}               -- item IDs whose tooltip shows no lock: never read again
    local choice, target, lastClick
    local seen, nudgeCount, nudgeHidden
    local queued, later = false, false
    local scanTip

    local function combat() return InCombatLockdown and InCombatLockdown() end
    local function slotKey(d) return d.bag .. ":" .. d.slot .. ":" .. d.id end

    -- Gilded Ledger has the same window: use its, so there is only one
    function Lockbox.Deferred()
        local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
        return loaded and Safe(loaded, "GildedLedger") and true or false
    end

    function Lockbox.Mode()
        local m = db.lockbox.mode
        return MODES[m] and m or "button"
    end

    local function spellName(id)
        if C_Spell and C_Spell.GetSpellName then return Safe(C_Spell.GetSpellName, id) end
        if GetSpellInfo then return (Safe(GetSpellInfo, id)) end
    end

    local function knows(id)
        return (IsPlayerSpell and Safe(IsPlayerSpell, id)) or (IsSpellKnown and Safe(IsSpellKnown, id)) or false
    end

    -- Pick Lock by spell ID, by its name, or simply being a rogue (the ID may differ on Forever)
    local function canPick()
        if knows(PICK_LOCK) then return true end
        local name = spellName(PICK_LOCK) or "Pick Lock"
        if C_Spell and C_Spell.GetSpellInfo and Safe(C_Spell.GetSpellInfo, name) then return true end
        if GetSpellInfo and Safe(GetSpellInfo, name) then return true end
        return IsRogue()
    end
    Lockbox.CanPick = canPick

    local function lastBag()
        local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or ((NUM_BAG_SLOTS or 4) + (NUM_REAGENTBAG_SLOTS or 0))
        local E = Enum and Enum.BagIndex
        if E and type(E.ReagentBag) == "number" and E.ReagentBag > last then last = E.ReagentBag end
        return last
    end

    local function bagSlots()
        local out, CC = {}, C_Container
        if not (CC and CC.GetContainerNumSlots) then return out end
        for bag = 0, lastBag() do
            for slot = 1, Safe(CC.GetContainerNumSlots, bag) or 0 do
                local info = Safe(CC.GetContainerItemInfo, bag, slot)
                if info and info.itemID then out[#out + 1] = { bag = bag, slot = slot, info = info } end
            end
        end
        return out
    end

    local function tipLines(bag, slot)
        local lines = {}
        if C_TooltipInfo and C_TooltipInfo.GetBagItem then
            local data = Safe(C_TooltipInfo.GetBagItem, bag, slot)
            for _, l in ipairs(data and data.lines or {}) do lines[#lines + 1] = l.leftText or "" end
            return lines
        end
        if not scanTip then
            scanTip = CreateFrame("GameTooltip", "GrabbyHandsScanTip", nil, "GameTooltipTemplate")
            scanTip:SetOwner(WorldFrame, "ANCHOR_NONE")
        end
        scanTip:ClearLines()
        scanTip:SetBagItem(bag, slot)
        for i = 1, scanTip:NumLines() or 0 do
            local fs = _G["GrabbyHandsScanTipTextLeft" .. i]
            lines[#lines + 1] = fs and fs:GetText() or ""
        end
        return lines
    end

    local function plainText(s)
        if type(s) ~= "string" or IsSecret(s) then return "" end
        return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
    end

    -- Your Lockpicking: from the game, else the last value it told you in chat, kept per character
    local function charKey() return Safe(UnitGUID, "player") or "me" end
    function Lockbox.Skill()
        local rank
        if C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID then
            local t = Safe(C_SkillInfo.GetSkillLineInfoByID, LOCK_SKILL_LINE)
            if type(t) == "table" and not IsSecret(t.rank) then rank = tonumber(t.rank) end
        end
        if not rank and C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetSkillLineInfo then
            for i = 1, Safe(C_SkillInfo.GetNumSkillLines) or 0 do
                local t = Safe(C_SkillInfo.GetSkillLineInfo, i)
                if type(t) == "table" and type(t.name) == "string" and not IsSecret(t.name)
                    and t.name:lower():find("lockpick", 1, true) and not IsSecret(t.rank) then
                    rank = tonumber(t.rank)
                    break
                end
            end
        end
        if not rank and GetNumSkillLines and GetSkillLineInfo then
            for i = 1, Safe(GetNumSkillLines) or 0 do
                local name, _, _, r = Safe(GetSkillLineInfo, i)
                if type(name) == "string" and not IsSecret(name) and name:lower():find("lockpick", 1, true) then
                    rank = tonumber(r)
                    break
                end
            end
        end
        local saved = db.lockbox.skill
        if rank and rank > 0 then
            saved[charKey()] = rank
            return rank
        end
        return saved[charKey()]
    end

    local function itemName(id, info)
        local getter = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        local n = getter and Safe(getter, id)
        if type(n) == "string" and not IsSecret(n) then return n end
        return (info and info.hyperlink and info.hyperlink:match("%[(.-)%]")) or ("item " .. id)
    end

    function Lockbox.Scan()
        local locked, unlocked, learned = {}, {}, db.lockbox.learned
        local word = LOCKED or "Locked"
        for _, s in ipairs(bagSlots()) do
            local id, info = s.info.itemID, s.info
            if not noLock[id] then
                local lines = tipLines(s.bag, s.slot)
                local isLocked, need, readable = false, nil, #lines > 0
                for _, l in ipairs(lines) do
                    local p = plainText(l)
                    if p == word or p:find("^%s*" .. word .. "%s*$") then isLocked = true end
                    local n = p:match("Lockpicking%D*(%d+)")
                    if n then need = tonumber(n) end
                end
                if isLocked or need ~= nil or BOXES[id] or learned[id] then
                    learned[id] = true
                    local d = { bag = s.bag, slot = s.slot, id = id, link = info.hyperlink, icon = info.iconFileID,
                        quality = info.quality, count = info.stackCount, name = itemName(id, info), need = need }
                    -- Unlocked only when your Pick Lock worked on it, or its tooltip shows neither "Locked"
                    -- nor a Lockpicking requirement. Anything uncertain counts as locked.
                    if picked[slotKey(d)] or (readable and not isLocked and need == nil) then
                        unlocked[#unlocked + 1] = d
                    else
                        d.locked = true
                        locked[#locked + 1] = d
                    end
                elseif #lines > 1 then
                    noLock[id] = true
                end
            end
        end
        table.sort(locked, function(a, b)
            if (a.need or 1000) ~= (b.need or 1000) then return (a.need or 1000) < (b.need or 1000) end
            return a.bag * 100 + a.slot < b.bag * 100 + b.slot
        end)
        local skill = Lockbox.Skill()
        for _, d in ipairs(locked) do d.tooHard = skill and d.need and d.need > skill end
        return locked, unlocked, skill
    end

    -- point the secure button at a macro (only possible outside combat)
    local function aim(macro, label)
        if combat() then return false end
        panel.action:SetAttribute("macrotext", macro or "")
        panel.action.label:SetText(label)
        panel.action.ready = macro ~= nil
        panel.action:Paint()
        return true
    end

    local function build()
        local p = CreateFrame("Frame", "GrabbyHandsLockboxes", UIParent, "BackdropTemplate")
        panel = p
        p:SetSize(330, 330)
        p:SetFrameStrata("HIGH")
        p:SetClampedToScreen(true)
        Skin(p, BG, BORDER)
        p:EnableMouse(true)
        p:SetMovable(true)
        p:RegisterForDrag("LeftButton")
        SafeScript(p, "OnDragStart", p.StartMoving)
        SafeScript(p, "OnDragStop", function(self)
            self:StopMovingOrSizing()
            local a, _, ra, x, y = self:GetPoint()
            db.lockbox.pos = { a, ra, x, y }
        end)
        local pos = db.lockbox.pos
        if pos then p:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else p:SetPoint("CENTER", -220, 60) end

        local bar = p:CreateTexture(nil, "BACKGROUND", nil, 1)
        bar:SetPoint("TOPLEFT", 1, -1)
        bar:SetPoint("TOPRIGHT", -1, -1)
        bar:SetHeight(44)
        bar:SetColorTexture(0.11, 0.1, 0.08, 1)
        local line = p:CreateTexture(nil, "ARTWORK")
        line:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.45)
        line:SetHeight(1)
        line:SetPoint("TOPLEFT", bar, "BOTTOMLEFT")
        line:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT")
        local ic = p:CreateTexture(nil, "ARTWORK")
        ic:SetSize(28, 28)
        ic:SetPoint("TOPLEFT", 9, -8)
        ic:SetTexture("Interface\\Icons\\INV_Misc_Bag_10_Black")
        ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        p.title = Text(p, "GameFontNormalLarge", ACCENT[1], ACCENT[2], ACCENT[3])
        p.title:SetPoint("TOPLEFT", 44, -9)
        p.title:SetShadowOffset(1, -1)
        p.title:SetText("Lockboxes")
        p.sub = Text(p, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
        p.sub:SetPoint("TOPLEFT", p.title, "BOTTOMLEFT", 0, -3)
        local close = CreateFrame("Button", nil, p)
        close:SetSize(24, 24)
        close:SetPoint("TOPRIGHT", -6, -10)
        local cx = Text(close, "GameFontHighlightLarge", MUTED[1], MUTED[2], MUTED[3])
        cx:SetPoint("CENTER", 0, 1)
        cx:SetText("x")
        SafeScript(close, "OnClick", function() p:Hide() end)
        SafeScript(close, "OnEnter", function() cx:SetTextColor(1, 0.35, 0.35) end)
        SafeScript(close, "OnLeave", function() cx:SetTextColor(MUTED[1], MUTED[2], MUTED[3]) end)

        p.rows = {}
        for i = 1, 7 do
            local r = CreateFrame("Button", nil, p)
            r:SetSize(310, 24)
            r:SetPoint("TOPLEFT", 10, -52 - (i - 1) * 24)
            r:RegisterForClicks("AnyUp")
            if i % 2 == 0 then
                local st = r:CreateTexture(nil, "BACKGROUND")
                st:SetAllPoints()
                st:SetColorTexture(1, 1, 1, 0.025)
            end
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.09)
            r.icon = r:CreateTexture(nil, "ARTWORK")
            r.icon:SetSize(16, 16)
            r.icon:SetPoint("LEFT", 4, 0)
            r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.name = Text(r, "GameFontHighlightSmall")
            r.name:SetPoint("LEFT", 26, 0)
            r.name:SetWidth(170)
            r.name:SetJustifyH("LEFT")
            r.info = Text(r, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
            r.info:SetPoint("RIGHT", -6, 0)
            r.info:SetWidth(110)
            r.info:SetJustifyH("RIGHT")
            SafeScript(r, "OnEnter", function(self)
                if not self.d then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetBagItem(self.d.bag, self.d.slot)
                GameTooltip:AddLine("Click to do this one next.", ACCENT[1], ACCENT[2], ACCENT[3])
                GameTooltip:Show()
            end)
            SafeScript(r, "OnLeave", function() GameTooltip:Hide() end)
            SafeScript(r, "OnClick", function(self)
                if self.d and not combat() then choice = slotKey(self.d); Lockbox.Update() end
            end)
            p.rows[i] = r
        end
        p.more = Text(p, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
        p.more:SetPoint("TOPLEFT", 14, -52 - 7 * 24 - 2)

        -- The secure button: its click is the cast. It is NOT a child of the window (a window holding a
        -- secure button becomes protected and can't move or close in combat). It sits over the window out of
        -- combat and steps aside when combat starts; it can't cast in combat anyway.
        local b = CreateFrame("Button", "GrabbyHandsPickButton", UIParent, "SecureActionButtonTemplate,BackdropTemplate")
        b:SetSize(310, 36)
        b:SetFrameStrata("HIGH")
        b:SetFrameLevel(p:GetFrameLevel() + 10)
        Skin(b, { 1, 1, 1, 0.05 }, BORDER)
        b.label = Text(b, "GameFontHighlight")
        b.label:SetPoint("CENTER")
        b.label:SetWidth(296)
        b.Paint = function(self)
            if not self.SetBackdropColor then return end
            if self.ready then
                self:SetBackdropColor(ACCENT[1], ACCENT[2], ACCENT[3], self.hover and 0.34 or 0.22)
                self:SetBackdropBorderColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)
                self.label:SetTextColor(1, 1, 1)
            else
                self:SetBackdropColor(1, 1, 1, 0.04)
                self:SetBackdropBorderColor(BORDER[1], BORDER[2], BORDER[3], 1)
                self.label:SetTextColor(MUTED[1], MUTED[2], MUTED[3])
            end
        end
        function b:Dock()
            if combat() then return end
            self:ClearAllPoints()
            self:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 10, 40)
            self:SetShown(p:IsShown())
        end
        function b:Undock()
            self:Hide()
            self:ClearAllPoints()
            self:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        end
        b:RegisterForClicks("AnyUp", "AnyDown")
        b:SetAttribute("type", "macro")
        b:HookScript("OnEnter", Guard(function(self)
            self.hover = true
            self:Paint()
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Pick or open the next lockbox")
            GameTooltip:AddLine("Click once per box. You can also set a key for this under Key Bindings > AddOns > Grabby Hands.", 1, 1, 1, true)
            GameTooltip:Show()
        end))
        b:HookScript("OnLeave", Guard(function(self) self.hover = false; self:Paint(); GameTooltip:Hide() end))
        b:HookScript("PreClick", Guard(function()
            -- a click while still casting (or looting) is just early, not a refusal
            -- hidden answers count as "not busy", so a refusal can still be noticed
            local busy = Truthy(UnitCastingInfo, "player") or Truthy(UnitChannelInfo, "player")
            lastClick = { t = GetTime(), busy = busy and true or false }
        end))
        p.action = b
        p:HookScript("OnShow", Guard(function() b:Dock() end))
        p:HookScript("OnHide", Guard(function()
            if not combat() then b:Hide() end
            C_Timer.After(0, Guard(Lockbox.RefreshNudge))
        end))

        p.wait = Text(p, "GameFontHighlight", MUTED[1], MUTED[2], MUTED[3])
        p.wait:SetPoint("BOTTOMLEFT", 10, 50)
        p.wait:SetWidth(310)
        p.wait:SetText("In combat: the button comes back when it ends")
        p.wait:Hide()
        p.status = Text(p, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
        p.status:SetPoint("BOTTOMLEFT", 12, 24)
        p.status:SetWidth(210)
        p.status:SetJustifyH("LEFT")
        p.foot = Text(p, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
        p.foot:SetPoint("BOTTOMLEFT", 12, 10)
        p.foot:SetWidth(210)
        p.foot:SetJustifyH("LEFT")
        local mode = FlatButton(p, "", { "Small button", "What happens when you have lockboxes: a small button to click, the window opening by itself, or nothing." })
        mode:SetSize(64, 20)
        mode:SetPoint("BOTTOMRIGHT", -10, 10)
        SafeScript(mode, "OnClick", function()
            db.lockbox.mode = MODES[Lockbox.Mode()][2]
            Lockbox.Update()
            Lockbox.RefreshNudge()
        end)
        p.modeBtn = mode
        p:Hide()
        b:Hide()
    end

    local function describe(d)
        if (failed[slotKey(d)] or 0) >= 2 then return "|cfff26b6bcouldn't, skipped|r" end
        if not d.locked then return "|cff73e68cunlocked: open it|r" end
        if d.tooHard then return ("|cfff26b6bneeds %d|r"):format(d.need) end
        return d.need and ("skill %d"):format(d.need) or "locked"
    end

    -- (also while the window is closed, so the key binding always aims at the next box)
    function Lockbox.Update()
        if not panel then return end
        local locked, unlocked, skill = Lockbox.Scan()
        local list = {}
        for _, d in ipairs(locked) do list[#list + 1] = d end
        for _, d in ipairs(unlocked) do list[#list + 1] = d end
        for i, r in ipairs(panel.rows) do
            local d = list[i]
            r.d = d
            r:SetShown(d ~= nil)
            if d then
                local c = QualityColor(d.quality or 1)
                r.icon:SetTexture(d.icon or 134400)
                r.name:SetText(d.name .. (((d.count or 1) > 1) and ("  x" .. d.count) or ""))
                r.name:SetTextColor(c.r, c.g, c.b)
                r.info:SetText(describe(d))
            end
        end
        panel.more:SetText(#list > #panel.rows and ("and %d more"):format(#list - #panel.rows) or "")
        panel.sub:SetText(("%d locked, %d ready to open%s"):format(#locked, #unlocked,
            skill and (", Lockpicking " .. skill) or ""))
        panel.modeBtn:SetText(MODES[Lockbox.Mode()][1])
        panel.modeBtn:SetWidth(Lockbox.Mode() == "window" and 104 or (Lockbox.Mode() == "off" and 40 or 84))

        local name = spellName(PICK_LOCK) or "Pick Lock"
        local nextLocked
        for _, d in ipairs(locked) do
            if not d.tooHard and (failed[slotKey(d)] or 0) < 2 then nextLocked = d break end
        end
        if choice then
            for _, d in ipairs(list) do
                if slotKey(d) == choice then
                    if d.locked then nextLocked = d else nextLocked = nil; unlocked = { d } end
                end
            end
        end
        if combat() then
            panel.status:SetText("|cfffab84dIn combat: you can still move or close this window.|r")
            panel.wait:Show()
            return
        end
        target = nil
        if nextLocked and canPick() then
            target = slotKey(nextLocked)
            aim(("/cast %s\n/use %d %d"):format(name, nextLocked.bag, nextLocked.slot),
                ("%s: %s  (%d left)"):format(name, nextLocked.name, #locked))
        else
            local u
            for _, d in ipairs(unlocked) do if (failed[slotKey(d)] or 0) < 2 then u = d break end end
            if u then
                target = slotKey(u)
                aim(("/use %d %d"):format(u.bag, u.slot), ("Open: %s  (%d left)"):format(u.name, #unlocked))
            elseif unlocked[1] then
                aim(nil, "These boxes couldn't be opened")
            else
                aim(nil, #locked > 0 and "Your Lockpicking is too low for these" or "No lockboxes in your bags")
            end
        end
        panel.status:SetText(target and "Click once per box, or bind a key." or "")
        panel.foot:SetText(canPick() and "Click a box to do it next." or "No Pick Lock: opens unlocked boxes only.")
    end

    function Lockbox.Show()
        if Lockbox.Deferred() then
            local GLns = rawget(_G, "GildedLedger")
            if GLns and GLns.Actions and GLns.Actions.Pick and GLns.Actions.Pick.Show then
                GLns.Actions.Pick:Show()
            else
                print("|cff88ccffGrabby Hands:|r Gilded Ledger is loaded, so its lockbox window is used instead (/gl pl).")
            end
            return
        end
        if not panel and combat() then
            Lockbox.wantShow = true
            print("|cff88ccffGrabby Hands:|r you're in combat; the lockbox window opens when it ends.")
            return
        end
        if not panel then build() end
        wipe(failed) -- reopening the window tries skipped boxes again
        panel:Show()
        Lockbox.RefreshNudge()
        panel.wait:SetShown(combat() and true or false)
        Lockbox.Update()
    end

    function Lockbox.Toggle()
        if panel and panel:IsShown() then panel:Hide() else Lockbox.Show() end
    end

    local function buildNudge()
        local b = CreateFrame("Button", "GrabbyHandsLockboxNudge", UIParent)
        nudge = b
        b:SetSize(38, 38)
        b:SetFrameStrata("MEDIUM")
        b:SetClampedToScreen(true)
        b:SetMovable(true)
        b:RegisterForDrag("LeftButton")
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local border = b:CreateTexture(nil, "BACKGROUND")
        border:SetPoint("TOPLEFT", -2, 2)
        border:SetPoint("BOTTOMRIGHT", 2, -2)
        border:SetColorTexture(ACCENT[1], ACCENT[2], ACCENT[3], 0.9)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.icon:SetTexture("Interface\\Icons\\INV_Misc_Bag_10_Black")
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        b.count:SetPoint("BOTTOMRIGHT", -2, 2)
        local pos = db.lockbox.nudgePos
        if pos then b:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else b:SetPoint("CENTER", UIParent, "CENTER", 300, -120) end
        SafeScript(b, "OnDragStart", b.StartMoving)
        SafeScript(b, "OnDragStop", function(self)
            self:StopMovingOrSizing()
            local a, _, ra, x, y = self:GetPoint()
            db.lockbox.nudgePos = { a, ra, x, y }
        end)
        SafeScript(b, "OnClick", function(self, mouse)
            if mouse == "RightButton" then nudgeHidden = nudgeCount; self:Hide() return end
            Lockbox.Show()
            self:Hide()
        end)
        SafeScript(b, "OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:AddLine(("%d lockbox%s to open"):format(nudgeCount or 0, (nudgeCount or 0) == 1 and "" or "es"),
                ACCENT[1], ACCENT[2], ACCENT[3])
            GameTooltip:AddLine("Click: open the window.  Right-click: hide until more come.  Drag: move.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        SafeScript(b, "OnLeave", function() GameTooltip:Hide() end)
        b:Hide()
    end

    -- the small button: shown while there are boxes, the window is closed and the mode is "button"
    function Lockbox.RefreshNudge()
        local n = nudgeCount or 0
        local want = not Lockbox.Deferred() and Lockbox.Mode() == "button" and n > 0
            and not (panel and panel:IsShown()) and not (nudgeHidden and n <= nudgeHidden)
        if want then
            if not nudge then buildNudge() end
            nudge.count:SetText(n)
            nudge:Show()
        elseif nudge then
            nudge:Hide()
        end
        if n == 0 then nudgeHidden = nil end
    end

    local function refresh()
        if queued or not db or Lockbox.Deferred() then return end
        local open = panel and panel:IsShown()
        if combat() then later = true; if not open then return end end
        if not canPick() and not open and not nudge then return end
        if not panel and not combat() then build() end
        queued = true
        C_Timer.After(0.3, Guard(function()
            queued = false
            Lockbox.Update()
            if combat() then later = true return end
            nudgeCount = canPick() and #Lockbox.Scan() or 0
            Lockbox.RefreshNudge()
            -- open by itself when new boxes turn up (only if you chose that)
            if Lockbox.Mode() == "window" and canPick() and not (panel and panel:IsShown()) then
                if seen ~= nil and nudgeCount > seen then Lockbox.Show() end
            end
            seen = nudgeCount
        end))
    end
    Lockbox.Refresh = refresh

    local function notNow(message)
        for _, g in ipairs(NOT_NOW) do if rawget(_G, g) == message then return true end end
        return false
    end

    -- the game refused the click within a few seconds: count it against that box
    local function refused(message)
        local c = lastClick
        if not c or c.counted or c.busy or GetTime() - c.t > 3 then return end
        if message and notNow(message) then return end
        c.counted = true
        if not target then return end
        failed[target] = (failed[target] or 0) + 1
        refresh()
    end

    local lv = CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "BAG_UPDATE_DELAYED", "ITEM_LOCK_CHANGED", "LOOT_CLOSED",
        "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UI_ERROR_MESSAGE", "PLAYER_REGEN_DISABLED",
        "PLAYER_REGEN_ENABLED", "CHAT_MSG_SKILL" }) do
        lv:RegisterEvent(e)
    end
    SafeScript(lv, "OnEvent", function(_, event, a1, a2, a3)
        if not db or Lockbox.Deferred() then return end
        if event == "PLAYER_ENTERING_WORLD" then
            seen = nil
            -- build the (hidden) window now so the key binding works without opening it
            if not panel and not combat() and canPick() then build() end
            refresh()
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            if a1 ~= "player" then return end
            local spellID = a3
            local isPick = spellID ~= nil and not IsSecret(spellID) and (spellID == PICK_LOCK
                or spellName(spellID) == (spellName(PICK_LOCK) or "Pick Lock"))
            if isPick and target then
                picked[target] = true
                choice = nil
            end
            if lastClick then lastClick.counted = true end -- it worked
            if isPick or (lastClick and GetTime() - lastClick.t < 5) then refresh() end
        elseif event == "UNIT_SPELLCAST_FAILED" then
            if a1 == "player" then refused() end
        elseif event == "UI_ERROR_MESSAGE" then
            refused(not IsSecret(a2) and a2 or nil)
        elseif event == "PLAYER_REGEN_DISABLED" then
            if panel then panel.action:Undock(); panel.wait:SetShown(panel:IsShown()) end
        elseif event == "PLAYER_REGEN_ENABLED" then
            if panel then panel.wait:Hide(); panel.action:Dock() end
            if Lockbox.wantShow then Lockbox.wantShow = false; Lockbox.Show() end
            later = false
            refresh()
        elseif event == "CHAT_MSG_SKILL" then
            -- "Your skill in Lockpicking has increased to 85."
            if type(a1) == "string" and not IsSecret(a1) then
                local n = a1:match("[Ll]ockpicking.-(%d+)")
                if n then db.lockbox.skill[charKey()] = tonumber(n) end
            end
        else
            refresh()
        end
    end)
end

---------------------------------------------------------------------------
-- Pick marks: a timer on the nameplate of every mob you've picked, counting
-- down to when its pockets refill. Addons can only draw over a mob on its
-- nameplate, so enemy nameplates must be on. In the open world a mark stays
-- with the mob by its ID; inside dungeons the game hides which mob is which,
-- so there the mark sits on the nameplate and lasts while it stays up.
-- Also counts every Pick Pocket: with loot, empty, or no pockets at all.
---------------------------------------------------------------------------
do
    local picked, plates = {}, {}           -- guid -> GetTime() of the pick; nameplate -> { t, guid }
    local own = setmetatable({}, { __mode = "k" })  -- our badge per nameplate (nothing stored on the game's frames)
    local sent = { name = nil, t = 0, done = true }
    local onScreen = {}                      -- nameplate unit tokens showing now (from NAME_PLATE_UNIT_ADDED/REMOVED)
    local pend                               -- a successful cast waiting to see whether a loot window opens

    local function plain(v) if v == nil or IsSecret(v) then return nil end return v end
    local function call(fn, ...) if not fn then return nil end local ok, a = pcall(fn, ...); if ok then return plain(a) end end
    local function guidOf(unit) local g = call(UnitGUID, unit); return type(g) == "string" and g or nil end
    local function plateOf(unit)
        local NP = rawget(_G, "C_NamePlate")
        if not (NP and NP.GetNamePlateForUnit) then return nil end
        local ok, p = pcall(NP.GetNamePlateForUnit, unit)
        return ok and p or nil
    end
    local function refill() return math.max(1, tonumber(db.marks.refill) or 10) * 60 end

    -- Gilded Ledger draws the same marks: let it, so a mob doesn't get two
    function Marks.Deferred()
        local GLns = rawget(_G, "GildedLedger")
        return type(GLns) == "table" and GLns.PickMarks ~= nil and type(GLns.settings) == "table"
            and GLns.settings.pickMarks ~= false or false
    end
    local function drawing() return db.marks.on ~= false and not Marks.Deferred() end

    -- the unit you meant: the cast's target name matched against mouseover, target and soft target
    local function intended()
        local first
        for _, u in ipairs({ "mouseover", "target", "softenemy" }) do
            local n = call(UnitName, u)
            if n or plateOf(u) then
                if sent.name and n == sent.name then return u, n end
                if not first then first = u end
            end
        end
        return first, first and call(UnitName, first)
    end

    function Marks.When(unit)
        local g = guidOf(unit)
        if g and picked[g] then return picked[g] end
        local p = plateOf(unit)
        local e = p and plates[p]
        if e and (not e.guid or e.guid == g) then return e.t end
    end

    local function badge(plate)
        local b = own[plate]
        if b then return b end
        b = CreateFrame("Frame", nil, plate)
        b:SetSize(16, 16)
        b:SetFrameLevel(((plate.GetFrameLevel and plate:GetFrameLevel()) or 1) + 31)
        b.icon = b:CreateTexture(nil, "OVERLAY")
        b.icon:SetAllPoints()
        b.icon:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("RIGHT", b, "LEFT", -2, 0)
        local font = b.text.GetFont and b.text:GetFont()
        if font then b.text:SetFont(font, 10, "OUTLINE") end
        b:Hide()
        own[plate] = b
        return b
    end

    local function place(b, plate)
        b:ClearAllPoints()
        local uf = plate.UnitFrame
        local bar = type(uf) == "table" and (uf.healthBar or uf.HealthBar) or nil
        if not (type(bar) == "table" and pcall(b.SetPoint, b, "RIGHT", bar, "LEFT", -4, 0)) then
            b:SetPoint("CENTER", plate, "CENTER", -70, 0)
        end
    end

    local function fmt(s)
        s = math.max(0, math.floor(s))
        return ("%d:%02d"):format(math.floor(s / 60), s % 60)
    end

    function Marks.Left(unit)
        local when = Marks.When(unit)
        if not when then return nil end
        local left = refill() - (GetTime() - when)
        return left > 0 and left or nil
    end

    function Marks.UpdateUnit(unit)
        local plate = plateOf(unit)
        if not plate then return end
        local left = drawing() and Marks.Left(unit)
        if left and call(UnitIsDead, unit) then left = nil end
        if not left then
            if own[plate] then own[plate]:Hide() end
            return
        end
        local b = badge(plate)
        place(b, plate)
        b.text:SetText(fmt(left))
        -- green while fresh, gold in the last minute
        if left <= 60 then b.text:SetTextColor(ACCENT[1], ACCENT[2], ACCENT[3]) else b.text:SetTextColor(0.55, 0.95, 0.55) end
        b:Show()
    end

    function Marks.UpdateAll()
        if not next(picked) and not next(plates) then
            for _, b in pairs(own) do b:Hide() end
            return
        end
        -- by the units we were told about, not by reading Blizzard's nameplate frames (their fields differ by client)
        for unit in pairs(onScreen) do Marks.UpdateUnit(unit) end
    end

    function Marks.Remember(unit, when)
        when = when or GetTime()
        local g = guidOf(unit)
        if g then picked[g] = when end
        local p = plateOf(unit)
        if p then plates[p] = { t = when, guid = g } end
        Marks.UpdateUnit(unit)
    end

    function Marks.Counts()
        local n, m = 0, 0
        for _ in pairs(picked) do n = n + 1 end
        for _ in pairs(plates) do m = m + 1 end
        return n, m
    end

    -- ---------------------------------------------------------------- counting picks
    -- outcome: "loot" (a loot window with something in it), "empty" (nothing), "nopockets"
    local function count(name, outcome)
        name = name or "Unknown"
        BothData(function(d)
            local t = d.tries
            local m = d.mobs[name]
            if not m then m = { casts = 0, loot = 0, empty = 0, nopockets = 0 }; d.mobs[name] = m end
            if outcome == "nopockets" then
                t.nopockets = t.nopockets + 1
                m.nopockets = m.nopockets + 1
            else
                t.casts = t.casts + 1
                m.casts = m.casts + 1
                t[outcome] = t[outcome] + 1
                m[outcome] = m[outcome] + 1
            end
        end)
        Log("  " .. name .. ": " .. (outcome == "loot" and "had loot" or outcome == "empty" and "empty pockets" or "no pockets"))
        if Refresh then Refresh() end
    end

    local function settle()
        if not pend or pend.done then return end
        pend.done = true
        count(pend.name, "empty")
    end

    -- called by the loot tracker when a pickpocket loot window opens (n = items and coin in it)
    function Marks.OnPocketLoot(n)
        local name
        if pend and not pend.done and GetTime() - pend.t < 3 then
            pend.done = true
            name = pend.name
        else
            -- no cast event seen (the stealth check caught it): count it from your target
            local u, nm = intended()
            name = nm
            if u and drawing() then Marks.Remember(u) end
        end
        count(name, n > 0 and "loot" or "empty")
    end

    local function picksucceeded()
        if sent.done or GetTime() - sent.t > 4 then return end
        sent.done = true
        local u, n = intended()
        u = u or sent.unit
        n = n or sent.name
        if u then Marks.Remember(u)
        elseif sent.plate then plates[sent.plate] = { t = GetTime() } end
        -- a quick second pick: the first one's loot window would have opened by now, so it was empty
        settle()
        pend = { name = n, t = GetTime(), done = false }
        local mine = pend
        C_Timer.After(2.5, Guard(function() if pend == mine then settle() end end))
    end

    local function errorName(message)
        for _, g in ipairs({ "ERR_ALREADY_PICKPOCKETED", "SPELL_FAILED_TARGET_NO_POCKETS" }) do
            if rawget(_G, g) and rawget(_G, g) == message then return g end
        end
        if type(message) == "string" then
            if message:find("already had its pockets picked", 1, true) then return "ERR_ALREADY_PICKPOCKETED" end
            if message:lower():find("no pockets", 1, true) then return "SPELL_FAILED_TARGET_NO_POCKETS" end
        end
    end

    local mv = CreateFrame("Frame", nil, UIParent)
    for _, e in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UI_ERROR_MESSAGE",
        "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED" }) do
        mv:RegisterEvent(e)
    end
    SafeScript(mv, "OnEvent", function(_, event, a1, a2, a3, a4)
        if not db then return end
        if event == "UNIT_SPELLCAST_SENT" then
            if a1 ~= "player" or not IsPickPocketSpell(a4) then return end
            sent.name, sent.t, sent.done = plain(a2), GetTime(), false
            sent.unit = intended()
            sent.plate = sent.unit and plateOf(sent.unit)
        elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
            if a1 == "player" and IsPickPocketSpell(a3) then picksucceeded() end
        elseif event == "UI_ERROR_MESSAGE" then
            if GetTime() - sent.t > 3 then return end
            local which = errorName(plain(a2))
            if not which then return end
            sent.done = true
            if pend and not pend.done then pend.done = true end -- the game said why: not an empty pick
            local u, n = intended()
            if which == "ERR_ALREADY_PICKPOCKETED" then
                -- picked before (by you, or before you got there): time it from now
                if u and not Marks.When(u) and drawing() then Marks.Remember(u) end
            else
                count(n or sent.name, "nopockets")
            end
        elseif event == "NAME_PLATE_UNIT_ADDED" then
            if type(a1) == "string" and not IsSecret(a1) then onScreen[a1] = true end
            Marks.UpdateUnit(a1)
        elseif event == "NAME_PLATE_UNIT_REMOVED" then
            if type(a1) == "string" and not IsSecret(a1) then onScreen[a1] = nil end
            local p = plateOf(a1)
            if not p then return end
            if own[p] then own[p]:Hide() end
            plates[p] = nil -- the game reuses nameplates: a mark kept only on the plate goes with it
        end
    end)

    -- the countdowns tick; forget picks long refilled
    local t, prune = 0, 0
    SafeScript(mv, "OnUpdate", function(_, e)
        t = t + e
        if t < 0.5 then return end
        prune = prune + t
        t = 0
        if not db then return end
        Marks.UpdateAll()
        if prune > 60 then
            prune = 0
            local now = GetTime()
            for g, w in pairs(picked) do if now - w > refill() + 300 then picked[g] = nil end end
        end
    end)
end

---------------------------------------------------------------------------
-- Rare loot alert: a sound and a message on screen when you pick (or open
-- from a box) something green or better, or worth more than you set.
---------------------------------------------------------------------------
do
    local NAMES = { off = 99, green = 2, uncommon = 2, blue = 3, rare = 3, purple = 4, epic = 4 }
    local LABEL = { [2] = "green", [3] = "blue", [4] = "purple", [99] = "off" }

    function Alerts.Describe()
        local a = db.alerts
        local parts = { "quality " .. (LABEL[a.quality] or tostring(a.quality)) }
        parts[#parts + 1] = "value " .. ((a.value or 0) > 0 and CoinText(a.value) or "off")
        parts[#parts + 1] = "sound " .. (a.sound ~= false and "on" or "off")
        return table.concat(parts, ", ")
    end

    -- "1g50s", "75s", "2g", "30c" -> copper
    function Alerts.ParseMoney(s)
        if type(s) ~= "string" then return nil end
        s = s:lower():gsub("%s", "")
        if s == "" then return nil end
        local total, matched = 0, false
        for n, unit in s:gmatch("(%d+)([gsc])") do
            matched = true
            total = total + tonumber(n) * (unit == "g" and 10000 or unit == "s" and 100 or 1)
        end
        if not matched and s:match("^%d+$") then return tonumber(s) * 10000 end -- plain number = gold
        return matched and total or nil
    end

    function Alerts.SetQuality(word)
        local q = NAMES[word]
        if not q then return false end
        db.alerts.quality = q
        return true
    end

    function Alerts.Check(kind, p)
        local a = db.alerts
        local q = tonumber(p.quality) or 1
        local worth
        local e = { link = p.link, name = p.name, count = p.qty }
        local unit = AHPrice and AHPrice(e) or nil
        unit = unit or (VendorPrice and VendorPrice(e)) or 0
        worth = unit * (p.qty or 1)
        local byQuality = q >= (a.quality or 2)
        local byValue = (a.value or 0) > 0 and worth >= a.value
        if not (byQuality or byValue) then return end
        local what = p.link or p.name
        local msg = ("Grabby Hands: %s%s%s"):format(what, (p.qty or 1) > 1 and (" x" .. p.qty) or "",
            worth > 0 and ("  (" .. CoinText(worth) .. ")") or "")
        if kind == "box" then msg = msg .. "  from a box" end
        local shown = false
        if RaidNotice_AddMessage and RaidWarningFrame and ChatTypeInfo and ChatTypeInfo.RAID_WARNING then
            shown = pcall(RaidNotice_AddMessage, RaidWarningFrame, msg, ChatTypeInfo.RAID_WARNING)
        end
        if not shown and UIErrorsFrame and UIErrorsFrame.AddMessage then
            pcall(UIErrorsFrame.AddMessage, UIErrorsFrame, msg, ACCENT[1], ACCENT[2], ACCENT[3])
        end
        if a.sound ~= false and PlaySound then
            local kit = SOUNDKIT and (SOUNDKIT.RAID_WARNING or SOUNDKIT.READY_CHECK)
            pcall(PlaySound, kit or 8959, "Master")
        end
        Log("  alert: " .. tostring(p.name))
    end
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

-- Worth of everything in a data set (pockets and box contents): auction
-- price where known, else vendor price, plus coin.
local function Worth(d)
    local w = d.money + d.box.money
    for _, e in pairs(ViewEntries(d, "both")) do
        w = w + (AHPrice(e) or VendorPrice(e) or 0) * e.count
    end
    return w
end

local function SummaryTooltip(owner, anchor)
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_LEFT")
    GameTooltip:SetText("Grabby Hands", ACCENT[1], ACCENT[2], ACCENT[3])
    local function block(title, d, perHour)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(title, MUTED[1], MUTED[2], MUTED[3])
        GameTooltip:AddDoubleLine("Pockets picked", d.picks, 0.8, 0.8, 0.8, 1, 1, 1)
        GameTooltip:AddDoubleLine("Boxes opened", d.box.opened, 0.8, 0.8, 0.8, 1, 1, 1)
        local w = Worth(d)
        GameTooltip:AddDoubleLine("Worth", Coin(w), 0.8, 0.8, 0.8, 1, 1, 1)
        if perHour then
            local secs = time() - d.since
            GameTooltip:AddDoubleLine("Per hour", secs >= 300 and Coin(w * 3600 / secs) or "-", 0.8, 0.8, 0.8, 1, 1, 1)
        end
    end
    block("This session", db.session, true)
    block("All time", db.data, false)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click to open the list.", 0.55, 0.57, 0.62)
    GameTooltip:Show()
end

local function BuildMinimapButton()
    if minimapBtn or not Minimap then return end
    local b = CreateFrame("Button", "GrabbyHandsMinimapButton", Minimap)
    minimapBtn = b
    -- the game's standard round minimap button, like Gilded Ledger's and the rest
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local back = b:CreateTexture(nil, "BACKGROUND")
    back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    back:SetSize(20, 20)
    back:SetPoint("TOPLEFT", 7, -5)
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetTexture(LOGO_SMALL)
    icon:SetSize(19, 19)
    icon:SetPoint("TOPLEFT", 6, -5)
    -- zoom past the logo's own gold ring so it doesn't sit inside a second ring
    icon:SetTexCoord(0.1, 0.9, 0.1, 0.9)
    local ring = b:CreateTexture(nil, "OVERLAY")
    ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    ring:SetSize(53, 53)
    ring:SetPoint("TOPLEFT")

    SafeScript(b, "OnClick", function() Toggle() end)
    SafeScript(b, "OnDragStart", function(self)
        SafeScript(self, "OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            db.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            PlaceMinimapButton()
        end)
    end)
    SafeScript(b, "OnDragStop", function(self) SafeScript(self, "OnUpdate", nil) end)
    SafeScript(b, "OnEnter", function(self)
        SummaryTooltip(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("Drag to move.", 0.55, 0.57, 0.62)
        GameTooltip:Show()
    end)
    SafeScript(b, "OnLeave", function() GameTooltip:Hide() end)

    PlaceMinimapButton()
    if db.minimap.hide then b:Hide() end
end

---------------------------------------------------------------------------
-- /gh report: a copy window with what Grabby Hands saw, to paste when
-- something looks wrong. Nothing is printed to chat.
---------------------------------------------------------------------------
local reportFrame

local function Meta(field)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and Safe(get, ADDON, field) or "?"
end

local function ReportText()
    local out = {}
    local function add(...) out[#out + 1] = table.concat({ ... }, "") end
    local ver, build, _, iface = "?", "?", nil, "?"
    if GetBuildInfo then ver, build, _, iface = GetBuildInfo() end
    add("Grabby Hands ", tostring(Meta("Version")), "  |  client ", tostring(ver), " (", tostring(build), "), interface ", tostring(iface))
    add("Data version ", tostring(db.schema), "  |  TSM ", TSMLoaded() and "yes" or "no",
        "  |  Auctionator ", (Auctionator and "yes" or "no"), "  |  auction source ", db.tsmAH or DEFAULT_TSM_AH)
    add("Showing ", db.view.scope, " / ", db.view.src, "  |  sort ", db.sort)
    local byId, byPlate = Marks.Counts()
    add("Mob timers: ", db.marks.on ~= false and "on" or "off", Marks.Deferred() and " (Gilded Ledger draws them)" or "",
        ", refill ", db.marks.refill or 10, " min, marked now ", byId, " by ID + ", byPlate, " on nameplates",
        "  |  Loot alert: ", Alerts.Describe())
    local t = db.data.tries
    add("Picks: ", t.casts, " cast, ", t.loot, " with loot, ", t.empty, " empty, ", t.nopockets, " no pockets")
    add("Lockboxes: ", Lockbox.Deferred() and "using Gilded Ledger's window" or ("mode " .. Lockbox.Mode()),
        "  |  Pick Lock ", Lockbox.CanPick() and "yes" or "no", "  |  Lockpicking ", tostring(Lockbox.Skill()))
    for _, pair in ipairs({ { "All time", db.data }, { "Session", db.session } }) do
        local d = pair[2]
        local n, bn = 0, 0
        for _ in pairs(d.items) do n = n + 1 end
        for _ in pairs(d.box.items) do bn = bn + 1 end
        add(pair[1], ": ", d.picks, " picks, ", n, " item types, ", d.money, "c coin | ",
            d.box.opened, " boxes, ", bn, " item types, ", d.box.money, "c coin | since ", date("%Y-%m-%d %H:%M", d.since))
    end
    add("")
    add("Recent activity:")
    if #LOG == 0 then add("  (nothing yet this login)") end
    for _, line in ipairs(LOG) do add("  ", line) end
    add("")
    add("Errors:")
    if #db.errors == 0 then add("  none") end
    for _, e in ipairs(db.errors) do
        add("  ", date("%Y-%m-%d %H:%M", e.t), "  x", e.n or 1, "  ", e.msg)
    end
    return table.concat(out, "\n")
end

ShowReport = function()
    if not reportFrame then
        local f = CreateFrame("Frame", "GrabbyHandsReport", UIParent, "BackdropTemplate")
        reportFrame = f
        f:SetSize(520, 360)
        f:SetPoint("CENTER")
        f:SetFrameStrata("DIALOG")
        Skin(f, BG, BORDER)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        SafeScript(f, "OnDragStart", f.StartMoving)
        SafeScript(f, "OnDragStop", f.StopMovingOrSizing)

        local title = Text(f, "GameFontNormal", ACCENT[1], ACCENT[2], ACCENT[3])
        title:SetPoint("TOPLEFT", 12, -10)
        title:SetText("Grabby Hands report")
        local hint = Text(f, "GameFontHighlightSmall", MUTED[1], MUTED[2], MUTED[3])
        hint:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
        hint:SetText("Press Ctrl+C to copy, then paste it to Claude.")

        local close = FlatButton(f, "Close")
        close:SetWidth(60)
        close:SetPoint("TOPRIGHT", -10, -10)
        SafeScript(close, "OnClick", function() f:Hide() end)

        local scroll = CreateFrame("ScrollFrame", "GrabbyHandsReportScroll", f, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 12, -46)
        scroll:SetPoint("BOTTOMRIGHT", -30, 12)
        local box = CreateFrame("EditBox", nil, scroll)
        box:SetMultiLine(true)
        box:SetAutoFocus(false)
        box:SetFontObject("GameFontHighlightSmall")
        box:SetWidth(470)
        scroll:SetScrollChild(box)
        SafeScript(box, "OnEscapePressed", function(self) self:ClearFocus() end)
        -- keep the text as it is if someone types in it
        SafeScript(box, "OnTextChanged", function(self, user)
            if user then self:SetText(f.text or ""); self:HighlightText() end
        end)
        f.box = box
    end
    reportFrame.text = ReportText()
    reportFrame:Show()
    reportFrame.box:SetText(reportFrame.text)
    reportFrame.box:SetFocus()
    reportFrame.box:HighlightText()
end

---------------------------------------------------------------------------
-- The game's AddOns menu by the minimap (named in GrabbyHands.toc)
---------------------------------------------------------------------------
function GrabbyHands_OnAddonCompartmentClick()
    Guard(Toggle)()
end

function GrabbyHands_OnAddonCompartmentEnter(_, button)
    Guard(function() if db then SummaryTooltip(button or UIParent, "ANCHOR_LEFT") end end)()
end

function GrabbyHands_OnAddonCompartmentLeave()
    GameTooltip:Hide()
end

---------------------------------------------------------------------------
-- Reset confirmation
---------------------------------------------------------------------------
StaticPopupDialogs["GRABBYHANDS_RESET"] = {
    text = "Clear your Grabby Hands list? This clears all time and this session. Saved prices are kept.",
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
SlashCmdList["GRABBYHANDS"] = Guard(function(msg)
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
    elseif msg == "newsession" then
        NewSession()
        print("|cff88ccffGrabby Hands:|r started a new session.")
    elseif msg == "report" then
        ShowReport()
    elseif msg == "print" then
        local list = SortedItems()
        local d = ScopeData()
        print(string.format("|cff88ccffGrabby Hands:|r %s, %s: %d pockets picked, %d boxes opened, %s coin",
            db.view.scope == "session" and "this session" or "all time", db.view.src,
            d.picks, d.box.opened, CoinText(ViewCoin(d))))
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
    elseif msg == "lockbox" or msg == "lockboxes" or msg == "pl" then
        Lockbox.Toggle()
    elseif msg == "marks" or (cmd and cmd:lower() == "marks") then
        local a = (arg or ""):lower()
        if a == "on" or a == "off" then
            db.marks.on = (a == "on")
        elseif tonumber(a) and tonumber(a) >= 1 and tonumber(a) <= 60 then
            db.marks.refill = math.floor(tonumber(a))
        elseif msg == "marks" then
            db.marks.on = db.marks.on == false
        end
        print(("|cff88ccffGrabby Hands:|r mob timers %s, pockets refill after %d min%s"):format(
            db.marks.on ~= false and "on" or "off", db.marks.refill or 10,
            Marks.Deferred() and " (Gilded Ledger's marks are on, so it draws them)" or ""))
    elseif msg == "alert" or (cmd and cmd:lower() == "alert") then
        local a = (arg or ""):lower()
        local what, val = a:match("^(%S+)%s*(.*)$")
        if what == "value" then
            db.alerts.value = (val == "off" or val == "0") and 0 or (Alerts.ParseMoney(val) or db.alerts.value)
        elseif what == "sound" then
            db.alerts.sound = val ~= "off"
        elseif what and not Alerts.SetQuality(what) then
            print("|cff88ccffGrabby Hands:|r /gh alert green|blue|purple|off   /gh alert value 1g50s|off   /gh alert sound on|off")
        end
        print("|cff88ccffGrabby Hands:|r loot alert: " .. Alerts.Describe())
    elseif msg == "scan" then
        StartScan()
    elseif msg == "help" then
        print("|cff88ccffGrabby Hands:|r /gh  open list   /gh reset  clear list   /gh newsession   /gh pl  lockboxes   /gh marks on|off|<minutes>   /gh alert green|blue|purple|off|value 1g   /gh print  list in chat   /gh scan  AH prices   /gh report   /gh scale 0.8   /gh resetwindow   /gh minimap   /gh source <TSM price>  e.g. DBMinBuyout")
    else
        Toggle()
    end
end)

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "UNIT_SPELLCAST_SENT",
    "UNIT_SPELLCAST_SUCCEEDED", "LOOT_READY", "LOOT_OPENED", "LOOT_SLOT_CLEARED", "LOOT_CLOSED",
    "PLAYER_MONEY" }) do
    ev:RegisterEvent(e)
end

local hooked = false
local function HookItemUse()
    if hooked or not hooksecurefunc then return end
    hooked = true
    if C_Container and C_Container.UseContainerItem then
        hooksecurefunc(C_Container, "UseContainerItem", Guard(NoteUsedBagSlot))
    end
    if UseContainerItem then hooksecurefunc("UseContainerItem", Guard(NoteUsedBagSlot)) end
    if UseItemByName then hooksecurefunc("UseItemByName", Guard(NoteUsedItemByName)) end
    if C_Item and C_Item.UseItemByName then hooksecurefunc(C_Item, "UseItemByName", Guard(NoteUsedItemByName)) end
end

SafeScript(ev, "OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON then InitDB() end
    elseif event == "PLAYER_LOGIN" then
        if not db then InitDB() end
        PICK_POCKET_NAME = SpellName(PICK_POCKET_ID)
        lastMoney = GetMoney()
        HookItemUse()
        Guard(BuildMinimapButton)()
        Log("logged in")
    elseif not db then
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        local isInitialLogin = ...
        if isInitialLogin == true then NewSession() end
        lastMoney = GetMoney()
    elseif event == "UNIT_SPELLCAST_SENT" then
        local unit, _, _, spellID = ...
        if unit == "player" and IsPickPocketSpell(spellID) then pendingUntil = GetTime() + 3; castEventsSeen = true end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        local unit, _, spellID = ...
        if unit == "player" and IsPickPocketSpell(spellID) then pendingUntil = GetTime() + 3; castEventsSeen = true end
    elseif event == "LOOT_READY" then
        RecordLoot()
    elseif event == "LOOT_OPENED" then
        local _, isFromItem = ...
        RecordLoot(isFromItem)
    elseif event == "LOOT_SLOT_CLEARED" then
        OnSlotCleared(...)
    elseif event == "LOOT_CLOSED" then
        OnLootClosed()
    elseif event == "PLAYER_MONEY" then
        OnMoney()
    end
end)
