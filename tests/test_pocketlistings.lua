-- Comprehensive Lua 5.1 test harness for PocketListings
-- Tests Core.lua, Tracker.lua, MinimapButton.lua, and Window.lua

local scriptDir = (arg and arg[0] and string.match(arg[0], "^(.*)[/\\][^/\\]+$")) or "."
local ADDON_DIR = (scriptDir == "." or scriptDir == "tests") and "." or (scriptDir .. "/..")
if string.match(scriptDir, "tests$") then
    ADDON_DIR = scriptDir:gsub("/tests$", "")
    if ADDON_DIR == "tests" then ADDON_DIR = "." end
end
local passed, failed = 0, 0

local function assertEq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("ASSERTION FAILED (%s): expected [%s], got [%s]", msg or "", tostring(expected), tostring(actual)), 2)
    end
end

local function assertTrue(cond, msg)
    if not cond then
        error("ASSERTION FAILED: " .. (msg or "expected truthy"), 2)
    end
end

local function runTest(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print(string.format("[PASS] %s", name))
    else
        failed = failed + 1
        print(string.format("[FAIL] %s -> %s", name, tostring(err)))
    end
end

local function loadAddon(env)
    local ns = {}
    local files = { "Core.lua", "Tracker.lua", "MinimapButton.lua", "Window.lua" }
    for _, file in ipairs(files) do
        local chunk, err = loadfile(ADDON_DIR .. "/" .. file)
        if not chunk then
            error("Load error in " .. file .. ": " .. tostring(err))
        end
        if env then
            setfenv(chunk, env)
        end
        chunk("PocketListings", ns)
    end
    return ns
end

-- Helper to build rich mocked WoW Forever 16001 environment
local function makeEnv(initialState)
    local state = initialState or {}
    local now = state.now or 1700000000
    local env
    local registeredFrames = {}

    local function makeMockWidget(frameType, name, parent, template)
        local scripts = {}
        local events = {}
        local points = {}
        local shown = true
        local width, height = 300, 300
        local widget = {
            _type = frameType,
            _name = name,
            _parent = parent,
            _template = template,
            _events = events,
            _scripts = scripts,
            _children = {},
            _text = "",
        }
        function widget:SetSize(w, h) width, height = w, h end
        function widget:SetWidth(w) width = w end
        function widget:SetHeight(h) height = h end
        function widget:GetWidth() return width end
        function widget:GetHeight() return height end
        function widget:SetFrameStrata() end
        function widget:SetFrameLevel() end
        function widget:EnableMouse() end
        function widget:SetMovable() end
        function widget:SetClampedToScreen() end
        function widget:RegisterForClicks() end
        function widget:RegisterForDrag() end
        function widget:SetPoint(...) table.insert(points, { ... }) end
        function widget:GetPoint(idx)
            local p = points[idx or 1]
            if not p then return "CENTER", nil, "CENTER", 0, 0 end
            if type(p[2]) == "table" then
                return p[1], p[2], p[3], p[4] or 0, p[5] or 0
            end
            return p[1], nil, p[1], p[2] or 0, p[3] or 0
        end
        function widget:ClearAllPoints() points = {} end
        function widget:GetCenter() return 950, 900 end
        function widget:GetEffectiveScale() return 1 end
        function widget:Show()
            local was = shown
            shown = true
            if not was and scripts.OnShow then scripts.OnShow(self) end
        end
        function widget:Hide()
            local was = shown
            shown = false
            if was and scripts.OnHide then scripts.OnHide(self) end
        end
        function widget:IsShown() return shown end
        function widget:Enable() self._enabled = true end
        function widget:Disable() self._enabled = false end
        function widget:StartMoving() self._moving = true end
        function widget:StopMovingOrSizing() self._moving = false end
        function widget:SetBackdrop(bd) self._backdrop = bd end
        function widget:SetBackdropColor(...) self._bgColor = { ... } end
        function widget:SetBackdropBorderColor(...) self._bdColor = { ... } end
        function widget:SetHighlightTexture() end
        function widget:EnableMouseWheel() end
        function widget:SetScrollChild(c) self._scrollChild = c end
        function widget:SetVerticalScroll(v) self._scroll = v end
        function widget:RegisterEvent(ev) events[ev] = true end
        function widget:SetScript(ev, fn) scripts[ev] = fn end
        function widget:GetScript(ev) return scripts[ev] end
        function widget:FireEvent(ev, ...)
            if events[ev] and scripts.OnEvent then
                scripts.OnEvent(self, ev, ...)
            end
        end
        function widget:CreateTexture()
            local tex = {
                SetSize = function() end,
                SetHeight = function() end,
                SetPoint = function() end,
                SetAllPoints = function() end,
                SetTexture = function(t, path) t._path = path end,
                SetTexCoord = function() end,
                SetMask = function() end,
                SetVertexColor = function() end,
                SetColorTexture = function() end,
            }
            return tex
        end
        function widget:CreateFontString()
            local fs = {
                _text = "",
                SetPoint = function() end,
                SetWidth = function() end,
                SetJustifyH = function() end,
                SetWordWrap = function() end,
                SetText = function(f, s) f._text = s or "" end,
                GetText = function(f) return f._text end,
                SetTextColor = function(f, r, g, b) f._color = { r, g, b } end,
                Show = function(f) f._shown = true end,
                Hide = function(f) f._shown = false end,
            }
            return fs
        end
        if name then
            env[name] = widget
        end
        table.insert(registeredFrames, widget)
        return widget
    end

    local secretMarkers = {}
    local function markSecret(v)
        local t = { _secret = true }
        secretMarkers[t] = true
        return t
    end

    env = {
        -- Standard Lua 5.1 globals
        assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
        pcall = pcall, xpcall = xpcall, print = function() end, select = select,
        tonumber = tonumber, tostring = tostring, type = type, unpack = unpack,
        math = math, string = string, table = table, time = function() return now end,
        date = os.date,

        -- Mocked WoW Forever globals
        PocketListingsDB = nil,
        UISpecialFrames = {},
        SlashCmdList = {},
        SOUNDKIT = { IG_CHARACTER_INFO_OPEN = 839, IG_CHARACTER_INFO_CLOSE = 840 },
        PlaySound = function(id) table.insert(state.sounds, id) end,
        issecretvalue = function(v) return secretMarkers[v] == true end,
        GetServerTime = function() return now end,
        UnitFullName = function()
            return state.firstName or "Lyra", state.surname or "Dawnstar"
        end,
        UnitName = function() return state.firstName or "Lyra" end,
        UnitFactionGroup = function() return state.faction or "Alliance" end,
        C_GameRules = {
            GetCurrentGameModeRecordID = function() return state.modeId or 101 end,
        },
        GetZoneText = function() return state.zone or "Stormwind City" end,
        GetSubZoneText = function() return state.subzone or "" end,
        GetMinimapShape = function() return state.minimapShape or "ROUND" end,
        GetCursorPosition = function() return state.cursorX or 900, state.cursorY or 850 end,
        IsShiftKeyDown = function() return state.shift == true end,
        IsModifiedClick = function(which) return which == "CHATLINK" and state.shift == true end,
        HandleModifiedItemClick = function(link) table.insert(state.linked, link) end,
        CreateFrame = makeMockWidget,
        hooksecurefunc = function(tbl, method, hook)
            local orig = tbl[method]
            tbl[method] = function(...)
                if orig then orig(...) end
                hook(...)
            end
        end,
        C_Timer = {
            After = function(_, fn) fn() end,
        },
        GetItemQualityColor = function(q)
            if q == 2 then return 0.12, 1, 0 end
            if q == 3 then return 0, 0.44, 0.87 end
            if q == 4 then return 0.64, 0.21, 0.93 end
            return 1, 1, 1
        end,
        Enum = {
            AuctionStatus = { Active = 0, Sold = 1 },
        },
        ERR_AUCTION_SOLD_S = "Your auction of %s has sold.",
        AUCTION_EXPIRED_MAIL_SUBJECT = "Auction expired: %s",
        AUCTION_REMOVED_MAIL_SUBJECT = "Auction cancelled: %s",
        AUCTION_SOLD_MAIL_SUBJECT = "Auction successful: %s",
        AUCTION_INVOICE_MAIL_SUBJECT = "Sale Pending: %s",
        C_Item = {
            GetItemInfo = function(id)
                local item = state.items[id]
                if not item then return nil end
                return item.name, item.link, item.quality or 1, 1, 1, "", "", 20, "", item.icon or "Icon_" .. tostring(id)
            end,
            GetItemIconByID = function(id)
                local item = state.items[id]
                return item and (item.icon or ("Icon_" .. tostring(id))) or nil
            end,
            RequestLoadItemDataByID = function() end,
        },
        C_AuctionHouse = {
            QueryOwnedAuctions = function() state.queriedAH = (state.queriedAH or 0) + 1 end,
            GetNumOwnedAuctions = function() return #(state.ownedAuctions or {}) end,
            GetOwnedAuctionInfo = function(i) return (state.ownedAuctions or {})[i] end,
            GetItemKeyInfo = function(key)
                if not key then return nil end
                local item = state.items[key.itemID]
                if not item then return nil end
                return {
                    itemName = item.name,
                    quality = item.quality or 1,
                    iconFileID = item.icon or ("Icon_" .. tostring(key.itemID)),
                    isCommodity = item.isCommodity == true,
                }
            end,
            PostItem = function() end,
            PostCommodity = function() end,
            CalculateItemDeposit = function() return state.nextDeposit or 0 end,
            CalculateCommodityDeposit = function() return state.nextDeposit or 0 end,
        },
        GetInboxNumItems = function() return #(state.inbox or {}) end,
        GetInboxHeaderInfo = function(i)
            local m = state.inbox[i]
            if not m then return nil end
            return nil, nil, m.sender or "Auction House", m.subject, m.money or 0, 0, m.daysLeft or 30, m.hasItem or 0
        end,
        GetInboxInvoiceInfo = function(i)
            local m = state.inbox[i]
            if not m or not m.invoice then return nil end
            local inv = m.invoice
            return inv.invoiceType, inv.itemName, inv.playerName, inv.bid or 0, inv.buyout or 0,
                   inv.deposit or 0, inv.consignment or 0, inv.moneyDelay or 60, 0, 0, inv.count or 1
        end,
        GetInboxItem = function(i, att)
            local m = state.inbox[i]
            if not m or not m.attachment then return nil end
            local a = m.attachment
            return a.name, a.itemID, a.icon, a.count or 1, a.quality or 1
        end,
        GetInboxItemLink = function(i, att)
            local m = state.inbox[i]
            return m and m.attachment and m.attachment.link or nil
        end,
    }

    state.sounds = state.sounds or {}
    state.linked = state.linked or {}
    state.items = state.items or {}
    state.inbox = state.inbox or {}
    state.ownedAuctions = state.ownedAuctions or {}

    env.UIParent = makeMockWidget("Frame", "UIParent")
    env.UIParent:SetSize(1920, 1080)
    env.Minimap = makeMockWidget("Frame", "Minimap")
    env.Minimap:SetSize(198, 198)
    env.MailFrame = makeMockWidget("Frame", "MailFrame")
    env.MailFrame:Hide()

    local tooltip = { _lines = {}, _owned = nil }
    function tooltip:SetOwner(owner) self._owned = owner; self._lines = {} end
    function tooltip:IsOwned(owner) return self._owned == owner end
    function tooltip:ClearLines() self._lines = {} end
    function tooltip:AddLine(txt) table.insert(self._lines, txt) end
    function tooltip:AddDoubleLine(l, r) table.insert(self._lines, tostring(l) .. " | " .. tostring(r)) end
    function tooltip:SetHyperlink(link) table.insert(self._lines, "HYPERLINK:" .. link) end
    function tooltip:SetItemByID(id) table.insert(self._lines, "ITEMID:" .. tostring(id)) end
    function tooltip:SetText(t) table.insert(self._lines, "TEXT:" .. tostring(t)) end
    function tooltip:Show() self._shown = true end
    function tooltip:Hide() self._shown = false; self._owned = nil end
    env.GameTooltip = tooltip

    env._G = env
    local ctrl = {
        state = state,
        env = env,
        frames = registeredFrames,
        markSecret = markSecret,
        setNow = function(t) now = t end,
        advance = function(dt) now = now + dt end,
        fireAll = function(event, ...)
            for _, fr in ipairs(registeredFrames) do
                fr:FireEvent(event, ...)
            end
        end,
    }
    return env, ctrl
end

-- 1. Headless Load Check (CreateFrame == nil)
runTest("Headless Lua 5.1 load without WoW UI globals", function()
    local env = {
        assert = assert, error = error, ipairs = ipairs, pairs = pairs, next = next,
        pcall = pcall, print = function() end, select = select,
        tonumber = tonumber, tostring = tostring, type = type, unpack = unpack,
        math = math, string = string, table = table, time = os.time,
    }
    local ns = loadAddon(env)
    ns.InitDB()
    assertEq(ns.FormatMoney(1234567, false), "123g 45s 67c", "FormatMoney copper formatting")
    assertEq(ns.FormatMoney(123456789, false), "12,345g 67s 89c", "FormatMoney comma separator")
    assertEq(ns.FormatDuration(30), "<1m", "Duration <1m")
    assertEq(ns.FormatDuration(0), "0m", "Duration 0m")
    assertEq(ns.FormatDuration(2520), "42m", "Duration minutes")
    assertEq(ns.FormatDuration(7260), "2h 1m", "Duration hours")
    assertEq(ns.FormatDuration(93600), "1d 2h", "Duration days")
    assertEq(ns.StripItemName("|cff9d9d9d|Hitem:2770::::::::1:|h[Copper Ore]|h|r"), "Copper Ore", "StripItemName hyperlink")
    assertEq(ns.StripItemName("|cff9d9d9d|Hitem:2770::::::::1:|h[Copper Ore]|h|r x20"), "Copper Ore x20", "StripItemName preserves stack suffix")
end)

-- 2. Forever "First Surname" character keying & secret value guard
runTest("Forever First Surname character keying and secret guard", function()
    local env, ctrl = makeEnv({ firstName = "Lyra", surname = "Dawnstar", modeId = 101, faction = "Alliance" })
    local ns = loadAddon(env)
    ctrl.fireAll("ADDON_LOADED", "PocketListings")
    ctrl.fireAll("PLAYER_LOGIN")

    assertEq(ns.GetCharacterKey(), "Lyra Dawnstar|101|Alliance", "Character key")
    assertEq(ns.GetCharacterDisplayName(), "Lyra Dawnstar", "Display name")

    local db1 = ns.GetDB()
    db1.lastAHSync = 999

    -- Switch character (UI reloads / PLAYER_LOGIN runs InitDB) -> isolated DB
    ctrl.state.firstName = "Kael"
    ctrl.state.surname = "Ironhammer"
    local db2 = ns.InitDB()
    assertEq(db2.lastAHSync, 0, "Different character has separate DB")
    assertEq(env.PocketListingsDB.characters["Lyra Dawnstar|101|Alliance"].lastAHSync, 999, "Original char DB preserved")

    -- Secret values handled cleanly
    local secret = ctrl.markSecret()
    assertTrue(ns.IsSecret(secret), "Detects secret value")
    assertEq(ns.SafeString(secret, "fallback"), "fallback", "SafeString replaces secret value")
    ns.Tracker.HandleSystemMessage(secret)
end)

-- 3. AH Snapshot Collection: Commodity vs Item Gross Math + Neutral/Faction Cut
runTest("AH Snapshot Gross Math (Commodity buyout*qty vs Item buyout) and AH Sold Pending", function()
    local env, ctrl = makeEnv({
        now = 1000000,
        items = {
            [2770] = { name = "Copper Ore", quality = 1, isCommodity = true, link = "|cff9d9d9d|Hitem:2770::::::::1:|h[Copper Ore]|h|r" },
            [4306] = { name = "Silk Shirt", quality = 2, isCommodity = false, link = "|cff1eff00|Hitem:4306::::::::1:|h[Silk Shirt]|h|r" },
            [7005] = { name = "Skinning Knife", quality = 1, isCommodity = false },
        },
        ownedAuctions = {
            -- Commodity: 20 stacks @ 1g 50s each = 30g gross (300000c)
            { auctionID = 101, itemKey = { itemID = 2770 }, quantity = 20, buyoutAmount = 15000, status = 0, timeLeftSeconds = 43200 },
            -- Regular item: 1 @ 50g buyout = 50g gross (500000c)
            { auctionID = 102, itemKey = { itemID = 4306 }, quantity = 1, buyoutAmount = 500000, status = 0, timeLeft = 2 },
            -- Sold item at AH (status = 1), 100g gross (1000000c) -> 5% cut = 950000c estPayout
            { auctionID = 103, itemKey = { itemID = 7005 }, quantity = 1, buyoutAmount = 1000000, status = 1, timeLeftSeconds = 2400 },
        },
    })
    local ns = loadAddon(env)
    ctrl.fireAll("ADDON_LOADED", "PocketListings")
    ctrl.fireAll("PLAYER_LOGIN")

    ctrl.fireAll("AUCTION_HOUSE_SHOW")
    assertEq(ctrl.state.queriedAH, 1, "Queries owned auctions on AH show")
    ctrl.fireAll("OWNED_AUCTIONS_UPDATED")

    local view = ns.Tracker.GetSnapshotView()
    assertEq(view.listedCount, 2, "2 active listed")
    assertEq(view.listedTotal, 800000, "Gross total = 30g + 50g = 800000c")
    assertEq(view.soldCount, 1, "1 pending sold from AH snapshot")
    assertEq(view.inTransitTotal, 950000, "Est net payout = 95g (5% AH cut)")
    assertEq(view.inMailTotal, 0, "Nothing in mail yet")
    assertEq(view.onTheWayTotal, 950000, "On the way total matches")
    assertTrue(view.hasEstimates, "AH sold without captured deposit flagged as estimate")

    -- Neutral AH zone (Booty Bay) applies 15% cut on remote/AH sold items
    ctrl.state.zone = "Booty Bay"
    assertEq(ns.GetCurrentAHCut(), 0.15, "Neutral AH cut is 15%")
    ctrl.state.zone = "Orgrimmar"
    assertEq(ns.GetCurrentAHCut(), 0.05, "Faction AH cut is 5%")
end)

-- 4. Remote CHAT_MSG_SYSTEM sale, ambiguous partial commodity notice, and expiry transition
runTest("Remote chat sale deduction, partial commodity ambiguity, and time-based expiry", function()
    local env, ctrl = makeEnv({
        now = 2000000,
        items = {
            [4306] = { name = "Silk Shirt", quality = 2, isCommodity = false, link = "|cff1eff00|Hitem:4306|h[Silk Shirt]|h|r" },
            [2770] = { name = "Copper Ore", quality = 1, isCommodity = true },
        },
        ownedAuctions = {
            { auctionID = 201, itemKey = { itemID = 4306 }, quantity = 1, buyoutAmount = 400000, status = 0, timeLeftSeconds = 1800 },
            { auctionID = 202, itemKey = { itemID = 2770 }, quantity = 20, buyoutAmount = 10000, status = 0, timeLeftSeconds = 7200 },
        },
    })
    local ns = loadAddon(env)
    ctrl.fireAll("ADDON_LOADED", "PocketListings")
    ctrl.fireAll("PLAYER_LOGIN")
    ctrl.fireAll("OWNED_AUCTIONS_UPDATED")

    -- Single-item exact remote sale via CHAT_MSG_SYSTEM
    ctrl.advance(60)
    ctrl.fireAll("CHAT_MSG_SYSTEM", "Your auction of Silk Shirt has sold.")
    local v1 = ns.Tracker.GetSnapshotView()
    assertEq(v1.listedCount, 1, "Silk Shirt removed from active listings on remote sale")
    assertEq(v1.listedTotal, 200000, "Only Copper Ore (20g) left listed")
    assertEq(v1.soldCount, 1, "Remote sale visible in Sold")
    assertEq(v1.inTransitTotal, 380000, "Est net of 40g after 5% cut = 38g")

    -- Commodity notice -> should NOT delete the active 20x listing (could be partial stack)
    ctrl.advance(10)
    ctrl.fireAll("CHAT_MSG_SYSTEM", "Your auction of Copper Ore has sold.")
    local v2 = ns.Tracker.GetSnapshotView()
    assertEq(v2.listedCount, 1, "Commodity remains in listed until AH/Mail reconciles")
    assertEq(v2.unreconciledCount, 1, "Records 1 unreconciled commodity sale notice")
    assertTrue(v2.inTransitTotal > 380000, "Includes conservative min estimate for 1 stack")

    -- Advance 30 minutes: Silk Shirt sale arrives (3600s ETA not passed yet -> still in transit at 1870s)
    ctrl.advance(3600)
    local v3 = ns.Tracker.GetSnapshotView()
    assertEq(v3.sold[1].ready, true, "Remote sale transitions to ready-in-mail after 1h")
    assertTrue(v3.inMailTotal >= 380000, "Moved from inTransitTotal to inMailTotal")

    -- Advance past Copper Ore expiry (listed at t=2000000 with 7200s -> expires at 2007200)
    ctrl.setNow(2008000)
    local v4 = ns.Tracker.GetSnapshotView()
    assertEq(v4.listedCount, 0, "Expired listing leaves active listed")
    assertEq(v4.listedTotal, 0, "Listed gold drops to 0")
    assertEq(v4.expiredCount, 1, "Moves automatically to expired")
end)

-- 5. Mailbox invoice reconciliation & ClearExpired without double counting
runTest("Mailbox invoice reconciliation (pending, ready, expired) prevents double counting", function()
    local env, ctrl = makeEnv({
        now = 3000000,
        items = {
            [4306] = { name = "Silk Shirt", quality = 2, isCommodity = false },
            [2770] = { name = "Copper Ore", quality = 1, isCommodity = true },
        },
        ownedAuctions = {
            { auctionID = 301, itemKey = { itemID = 4306 }, quantity = 1, buyoutAmount = 400000, status = 0, timeLeftSeconds = 1800 },
        },
    })
    local ns = loadAddon(env)
    ctrl.fireAll("ADDON_LOADED", "PocketListings")
    ctrl.fireAll("PLAYER_LOGIN")
    ctrl.fireAll("OWNED_AUCTIONS_UPDATED")

    -- Simulate remote sale first
    ctrl.advance(30)
    ctrl.fireAll("CHAT_MSG_SYSTEM", "Your auction of Silk Shirt has sold.")

    -- Now player opens Mailbox 10 minutes later:
    -- Mail 1: Pending sale invoice for Silk Shirt (exact deposit refunded + 5% cut)
    -- Mail 2: Ready gold from earlier Copper Ore sale
    -- Mail 3: Expired auction item (Linen Cloth x10)
    ctrl.advance(600)
    ctrl.state.inbox = {
        {
            subject = "Sale Pending: Silk Shirt",
            money = 0,
            daysLeft = 0.0347222, -- ~50 minutes (50 * 60 / 86400)
            invoice = {
                invoiceType = "seller_temp_invoice",
                itemName = "Silk Shirt",
                bid = 400000,
                buyout = 400000,
                deposit = 1200,
                consignment = 20000,
                count = 1,
            },
        },
        {
            subject = "Auction successful: Copper Ore (10)",
            money = 96500,
            daysLeft = 29.9,
            invoice = {
                invoiceType = "seller",
                itemName = "Copper Ore",
                bid = 100000,
                buyout = 100000,
                deposit = 1500,
                consignment = 5000,
                count = 10,
            },
        },
        {
            subject = "Auction expired: Linen Cloth (10)",
            money = 0,
            daysLeft = 29.5,
            hasItem = 1,
            attachment = {
                name = "Linen Cloth",
                itemID = 2589,
                icon = "Interface\\Icons\\INV_Fabric_Linen_01",
                count = 10,
                quality = 1,
                link = "|cffffffff|Hitem:2589|h[Linen Cloth]|h|r",
            },
        },
    }
    ctrl.fireAll("MAIL_SHOW")
    ctrl.fireAll("MAIL_INBOX_UPDATE")

    local view = ns.Tracker.GetSnapshotView()
    -- Must NOT double-count Silk Shirt (remoteSale replaced by exact mailPending!)
    assertEq(view.soldCount, 2, "Only 2 sold rows (1 pending + 1 ready, no double-count)")
    assertEq(view.inTransitTotal, 381200, "Exact mail pending payout = 400000 + 1200 - 20000")
    assertEq(view.inMailTotal, 96500, "Exact mail ready gold")
    assertEq(view.onTheWayTotal, 477700, "Combined exact incoming gold")
    assertEq(view.hasEstimates, false, "Exact invoices clear hasEstimates flag")
    assertEq(view.expiredCount, 1, "1 expired item reconciled from mailbox")
    assertEq(view.expired[1].itemName, "Linen Cloth", "Expired item name")
    assertEq(view.expired[1].quantity, 10, "Expired stack size")

    -- Test ClearExpired
    ns.Tracker.ClearExpired()
    local viewAfterClear = ns.Tracker.GetSnapshotView()
    assertEq(viewAfterClear.expiredCount, 0, "ClearExpired empties expired list")
end)

-- 6. Minimap geometry, Window UI, Slash commands, Tooltips, Shift-click, Row Pool
runTest("MinimapButton shapes, Window UI tabs/row pool/tooltips/clicks/slash commands", function()
    local env, ctrl = makeEnv({
        now = 4000000,
        items = {
            [4306] = { name = "Silk Shirt", quality = 2, isCommodity = false, link = "|cff1eff00|Hitem:4306|h[Silk Shirt]|h|r" },
        },
        ownedAuctions = {
            { auctionID = 401, itemKey = { itemID = 4306 }, quantity = 1, buyoutAmount = 500000, status = 0, timeLeftSeconds = 3600 },
        },
    })
    local ns = loadAddon(env)
    ctrl.fireAll("ADDON_LOADED", "PocketListings")
    ctrl.fireAll("PLAYER_LOGIN")
    ctrl.fireAll("OWNED_AUCTIONS_UPDATED")

    -- Geometry check (ROUND vs SQUARE)
    local rx, ry = ns.ComputeMinimapOffset(0, 198, 198, "ROUND")
    assertEq(math.floor(rx + 0.5), 105, "ROUND 0 deg x = (198/2)+6 = 105")
    assertEq(math.floor(ry + 0.5), 0, "ROUND 0 deg y = 0")

    local sx, sy = ns.ComputeMinimapOffset(45, 198, 198, "SQUARE")
    assertEq(math.floor(sx + 0.5), 105, "SQUARE 45 deg corner x = 105")
    assertEq(math.floor(sy + 0.5), 105, "SQUARE 45 deg corner y = 105")

    -- One-click toggle via MinimapButton & Compartment & Slash command
    assertTrue(env.PocketListingsMinimapButton ~= nil, "Minimap button created")
    local onEnter = env.PocketListingsMinimapButton:GetScript("OnEnter")
    onEnter(env.PocketListingsMinimapButton)
    assertTrue(env.GameTooltip._shown and #env.GameTooltip._lines >= 5, "Minimap tooltip rendered summary")

    -- Toggle window via Addon Compartment click (opens window)
    env.PocketListings_OnCompartmentClick("PocketListings", "LeftButton")
    assertTrue(env.PocketListingsFrame and env.PocketListingsFrame:IsShown(), "Compartment click opens window")

    -- Verify 4 filter tabs & DisplayRows builder
    local view = ns.Tracker.GetSnapshotView()
    assertEq(#ns.Window.BuildDisplayRows(view, "all"), 1, "All tab shows 1 row")
    assertEq(#ns.Window.BuildDisplayRows(view, "listed"), 1, "Listed tab shows 1 row")
    assertEq(#ns.Window.BuildDisplayRows(view, "sold"), 0, "Sold tab shows 0 rows")

    -- Shift-click links item
    local rowBtn = env.PocketListingsFrame.scrollChild
    -- Find row child via slash or created row button
    local firstRowBtn
    for _, f in ipairs(ctrl.frames) do
        if f._type == "Button" and f.rowData and f.rowData.itemName == "Silk Shirt" then
            firstRowBtn = f
            break
        end
    end
    assertTrue(firstRowBtn ~= nil, "Pooled row button populated with Silk Shirt")

    -- Row tooltip
    firstRowBtn:GetScript("OnEnter")(firstRowBtn)
    assertTrue(env.GameTooltip._lines[1] == "HYPERLINK:|cff1eff00|Hitem:4306|h[Silk Shirt]|h|r", "Row tooltip uses hyperlink")

    -- Shift-click row
    ctrl.state.shift = true
    firstRowBtn:GetScript("OnClick")(firstRowBtn)
    assertEq(ctrl.state.linked[1], "|cff1eff00|Hitem:4306|h[Silk Shirt]|h|r", "Shift-click calls HandleModifiedItemClick")

    -- Slash commands
    assertTrue(type(env.SlashCmdList["POCKETLISTINGS"]) == "function", "/plist slash handler registered")
    env.SlashCmdList["POCKETLISTINGS"]("hide")
    assertTrue(not env.PocketListingsFrame:IsShown(), "/plist hide closes window")
    env.SlashCmdList["POCKETLISTINGS"]("show")
    assertTrue(env.PocketListingsFrame:IsShown(), "/plist show opens window")
    env.SlashCmdList["POCKETLISTINGS"]("reset")
    assertEq(ns.GetDB().minimap.angle, 225, "/plist reset restores minimap angle")
    assertEq(ns.GetDB().windowPos, nil, "/plist reset clears saved window position")

    -- Right click minimap toggles lock
    ctrl.state.shift = false
    env.PocketListingsMinimapButton:GetScript("OnClick")(env.PocketListingsMinimapButton, "RightButton")
    assertEq(ns.GetDB().minimap.locked, true, "Right-click locks minimap button")
    env.PocketListingsMinimapButton:GetScript("OnClick")(env.PocketListingsMinimapButton, "RightButton")
    assertEq(ns.GetDB().minimap.locked, false, "Second right-click unlocks minimap button")

    -- Verify UISpecialFrames contains PocketListingsFrame for Escape closing
    local foundEsc = false
    for _, n in ipairs(env.UISpecialFrames) do
        if n == "PocketListingsFrame" then foundEsc = true end
    end
    assertTrue(foundEsc, "PocketListingsFrame registered in UISpecialFrames for Escape close")
end)

print(string.format("\nSummary: %d passed, %d failed", passed, failed))
if failed > 0 then
    os.exit(1)
end
