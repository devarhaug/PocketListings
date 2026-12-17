local addonName, ns = ...

local Window = {}
ns.Window = Window

local FRAME_WIDTH = 396
local FRAME_HEIGHT = 452
local ROW_HEIGHT = 38

local activeFilter = "all"
local mainFrame
local elapsedSinceRefresh = 0
local rowPool = {}

local FILTER_DEFS = {
    { key = "all",     label = "All" },
    { key = "listed",  label = "Listed" },
    { key = "sold",    label = "Sold" },
    { key = "expired", label = "Expired" },
}

-- Builds flattened display rows for a given snapshot view and tab filter.
-- Exported on ns.Window for headless unit testing.
function Window.BuildDisplayRows(view, filterKey)
    local rows = {}
    if not view then
        return rows
    end

    filterKey = filterKey or "all"

    if filterKey == "all" or filterKey == "sold" then
        for _, r in ipairs(view.sold or {}) do
            table.insert(rows, r)
        end
    end

    if filterKey == "all" or filterKey == "listed" then
        for _, r in ipairs(view.listed or {}) do
            table.insert(rows, r)
        end
    end

    if filterKey == "all" or filterKey == "expired" then
        for _, r in ipairs(view.expired or {}) do
            table.insert(rows, r)
        end
    end

    return rows
end

function Window.FormatRowStatus(row)
    if not row then
        return ""
    end

    if row.kind == "listed" then
        local prefix = row.bidder and "|cff66ff88Active Bid|r" or "|cff88ccffListed|r"
        if row.timeLeft then
            local dur = ns.FormatDuration(row.timeLeft)
            local timeColor = (row.timeLeft <= 1800) and "|cffff9944" or "|cffb0b6c2"
            return prefix .. "  " .. timeColor .. "· " .. dur .. "|r"
        end
        return prefix
    end

    if row.kind == "sold" then
        if row.subKind == "unreconciled" then
            local stacks = row.noticeCount or row.quantity or 1
            return string.format("|cffff9944Sold Notice (%d)|r  |cff9ea4b0· Sync at AH/Mail|r", stacks)
        elseif row.subKind == "in_mail" or row.ready then
            if row.estimated then
                return "|cffffd100Ready in Mail (Est.)|r  |cff9ea4b0· Open mail to verify|r"
            end
            return "|cff55ff77Ready in Mailbox|r"
        else
            local dur = ns.FormatDuration(row.timeLeft or 0)
            local estTag = row.estimated and " (Est.)" or ""
            return string.format("|cffffd100In Transit%s|r  |cffb0b6c2· %s|r", estTag, dur)
        end
    end

    if row.kind == "expired" then
        if row.fromMail then
            return "|cffff6666Expired|r  |cffb0b6c2· In Mailbox|r"
        end
        return "|cffff6666Expired|r  |cff9ea4b0· Check Mailbox|r"
    end

    return ""
end

local function ApplyBackdrop(frame, bgR, bgG, bgB, bgA, bdR, bdG, bdB, bdA, edgeSize)
    if not frame or not frame.SetBackdrop then
        return
    end
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true,
        tileSize = 16,
        edgeSize = edgeSize or 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    frame:SetBackdropColor(bgR, bgG, bgB, bgA)
    frame:SetBackdropBorderColor(bdR, bdG, bdB, bdA)
end

local function SaveWindowPosition()
    if not mainFrame then
        return
    end
    local point, _, relativePoint, x, y = mainFrame:GetPoint(1)
    if point then
        local db = ns.GetDB()
        db.windowPos = {
            point = point,
            relativePoint = relativePoint or point,
            x = x or 0,
            y = y or 0,
        }
    end
end

function Window.ResetPosition()
    local db = ns.GetDB()
    db.windowPos = nil
    if mainFrame then
        mainFrame:ClearAllPoints()
        mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end
end

local function ShowRowTooltip(rowButton)
    local data = rowButton.rowData
    if not data or not GameTooltip then
        return
    end

    GameTooltip:SetOwner(rowButton, "ANCHOR_RIGHT")
    local shownItem = false

    if data.itemLink and type(data.itemLink) == "string" and string.find(data.itemLink, "|H") then
        local ok = pcall(GameTooltip.SetHyperlink, GameTooltip, data.itemLink)
        if ok then
            shownItem = true
        end
    end

    if not shownItem and data.itemID and type(GameTooltip.SetItemByID) == "function" then
        local ok = pcall(GameTooltip.SetItemByID, GameTooltip, data.itemID)
        if ok then
            shownItem = true
        end
    end

    if not shownItem then
        local r, g, b = ns.GetQualityColor(data.quality)
        GameTooltip:SetText(data.itemName or "Auction Item", r, g, b)
    end

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff00d1ffPocketListings|r", 1, 1, 1)
    GameTooltip:AddDoubleLine("Quantity", tostring(data.quantity or 1), 0.75, 0.75, 0.75, 1, 1, 1)

    if data.kind == "listed" then
        if data.unitPrice and (data.quantity or 1) > 1 then
            GameTooltip:AddDoubleLine("Unit Price", ns.FormatMoney(data.unitPrice), 0.75, 0.75, 0.75, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("Gross Listed", ns.FormatMoney(data.amount or 0), 0.75, 0.75, 0.75, 1, 0.85, 0.2)
        if data.timeLeft then
            GameTooltip:AddDoubleLine("Time Remaining", ns.FormatDuration(data.timeLeft), 0.75, 0.75, 0.75, 0.9, 0.9, 0.9)
        end
        if data.bidder then
            GameTooltip:AddDoubleLine("Bid Status", "Has active bidder", 0.75, 0.75, 0.75, 0.4, 1, 0.5)
        end
    elseif data.kind == "sold" then
        if data.grossTotal and data.grossTotal > 0 and data.subKind ~= "unreconciled" then
            GameTooltip:AddDoubleLine("Gross Sale", ns.FormatMoney(data.grossTotal), 0.75, 0.75, 0.75, 1, 1, 1)
        end
        local label = data.estimated and "Est. Incoming Gold" or "Incoming Gold"
        GameTooltip:AddDoubleLine(
            label,
            (data.estimated and "~" or "") .. ns.FormatMoney(data.amount or 0),
            0.75, 0.75, 0.75,
            0.35, 1, 0.45
        )
        if data.ready or data.subKind == "in_mail" then
            GameTooltip:AddDoubleLine("Delivery", "Ready in Mailbox", 0.75, 0.75, 0.75, 0.35, 1, 0.45)
        elseif data.subKind == "in_transit" then
            GameTooltip:AddDoubleLine("Delivery ETA", ns.FormatDuration(data.timeLeft or 0), 0.75, 0.75, 0.75, 1, 0.85, 0.4)
        elseif data.subKind == "unreconciled" then
            GameTooltip:AddLine("Exact gold settles when AH or Mailbox syncs.", 0.85, 0.75, 0.45, true)
        end
    elseif data.kind == "expired" then
        if (data.amount or 0) > 0 then
            GameTooltip:AddDoubleLine("Prior Listing Price", ns.FormatMoney(data.amount), 0.75, 0.75, 0.75, 0.85, 0.85, 0.85)
        end
        GameTooltip:AddDoubleLine("Status", data.fromMail and "Waiting in Mailbox" or "Expired (check Mailbox)", 0.75, 0.75, 0.75, 1, 0.45, 0.45)
    end

    if data.itemLink then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff00ff00Shift-Click:|r Link item", 0.75, 0.75, 0.75)
    end

    GameTooltip:Show()
end

local function AcquireRow(index, parent)
    local row = rowPool[index]
    if row then
        return row
    end

    row = CreateFrame("Button", nil, parent)
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp")

    local bg = row:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(1, 1, 1, (index % 2 == 0) and 0.04 or 0.015)
    row.bg = bg

    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(0.35, 0.65, 1, 0.14)

    local icon = row:CreateTexture(nil, "ARTWORK")
    icon:SetSize(26, 26)
    icon:SetPoint("LEFT", 8, 0)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon = icon

    local valueText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    valueText:SetPoint("TOPRIGHT", row, "TOPRIGHT", -8, -6)
    valueText:SetJustifyH("RIGHT")
    row.valueText = valueText

    local nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    nameText:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, 2)
    nameText:SetPoint("RIGHT", valueText, "LEFT", -8, 0)
    nameText:SetJustifyH("LEFT")
    nameText:SetWordWrap(false)
    row.nameText = nameText

    local statusText = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    statusText:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 8, -1)
    statusText:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    statusText:SetJustifyH("LEFT")
    statusText:SetWordWrap(false)
    row.statusText = statusText

    local divider = row:CreateTexture(nil, "BORDER")
    divider:SetHeight(1)
    divider:SetPoint("BOTTOMLEFT", 6, 0)
    divider:SetPoint("BOTTOMRIGHT", -6, 0)
    divider:SetColorTexture(1, 1, 1, 0.05)

    row:SetScript("OnEnter", function(self)
        ShowRowTooltip(self)
    end)

    row:SetScript("OnLeave", function()
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end)

    row:SetScript("OnClick", function(self)
        local data = self.rowData
        if not data or not data.itemLink then
            return
        end
        local shiftClick = (type(IsModifiedClick) == "function" and IsModifiedClick("CHATLINK"))
            or (type(IsShiftKeyDown) == "function" and IsShiftKeyDown())
        if shiftClick and type(HandleModifiedItemClick) == "function" then
            HandleModifiedItemClick(data.itemLink)
        end
    end)

    rowPool[index] = row
    return row
end

local function CreateSummaryCard(parent, width, title, titleR, titleG, titleB, bdR, bdG, bdB)
    local card = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    card:SetSize(width, 60)
    ApplyBackdrop(card, 0.09, 0.11, 0.14, 0.95, bdR, bdG, bdB, 0.85, 10)

    local label = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", 10, -8)
    label:SetPoint("TOPRIGHT", -10, -8)
    label:SetJustifyH("LEFT")
    label:SetText(title)
    label:SetTextColor(titleR, titleG, titleB)
    card.label = label

    local value = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    value:SetPoint("TOPLEFT", 10, -22)
    value:SetPoint("TOPRIGHT", -10, -22)
    value:SetJustifyH("LEFT")
    value:SetWordWrap(false)
    card.value = value

    local sub = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sub:SetPoint("BOTTOMLEFT", 10, 7)
    sub:SetPoint("BOTTOMRIGHT", -10, 7)
    sub:SetJustifyH("LEFT")
    sub:SetWordWrap(false)
    sub:SetTextColor(0.68, 0.72, 0.78)
    card.sub = sub

    return card
end

local function CreateWindowFrame()
    if mainFrame or type(CreateFrame) ~= "function" then
        return mainFrame
    end

    local f = CreateFrame("Frame", "PocketListingsFrame", UIParent, "BackdropTemplate")
    f:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    ApplyBackdrop(f, 0.05, 0.06, 0.08, 0.96, 0.35, 0.37, 0.42, 0.95, 14)

    local db = ns.GetDB()
    if db.windowPos and db.windowPos.point then
        f:SetPoint(
            db.windowPos.point,
            UIParent,
            db.windowPos.relativePoint or db.windowPos.point,
            db.windowPos.x or 0,
            db.windowPos.y or 0
        )
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
    end

    f:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)

    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        SaveWindowPosition()
    end)

    f:SetScript("OnShow", function()
        elapsedSinceRefresh = 0
        ns.RefreshWindow()
    end)

    f:SetScript("OnUpdate", function(_, elapsed)
        elapsedSinceRefresh = elapsedSinceRefresh + elapsed
        if elapsedSinceRefresh >= 1.0 then
            elapsedSinceRefresh = 0
            ns.RefreshWindow()
        end
    end)

    if type(UISpecialFrames) == "table" then
        table.insert(UISpecialFrames, "PocketListingsFrame")
    end

    -- Title Bar
    local titleIcon = f:CreateTexture(nil, "ARTWORK")
    titleIcon:SetSize(18, 18)
    titleIcon:SetPoint("TOPLEFT", 12, -10)
    titleIcon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
    titleIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    local titleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    titleText:SetPoint("LEFT", titleIcon, "RIGHT", 7, 0)
    titleText:SetText("|cffffd100PocketListings|r")

    local charText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    charText:SetPoint("LEFT", titleText, "RIGHT", 8, 0)
    charText:SetTextColor(0.68, 0.78, 0.92)
    f.charText = charText

    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -3, -3)
    closeBtn:SetScript("OnClick", function()
        ns.HideWindow()
    end)

    local headerLine = f:CreateTexture(nil, "BORDER")
    headerLine:SetHeight(1)
    headerLine:SetPoint("TOPLEFT", 10, -34)
    headerLine:SetPoint("TOPRIGHT", -10, -34)
    headerLine:SetColorTexture(1, 0.82, 0.25, 0.22)

    -- Two Summary Cards
    local cardWidth = math.floor((FRAME_WIDTH - 24 - 8) / 2)
    local listedCard = CreateSummaryCard(f, cardWidth, "LISTED (GROSS)", 1, 0.82, 0.25, 0.55, 0.44, 0.16)
    listedCard:SetPoint("TOPLEFT", 12, -42)
    f.listedCard = listedCard

    local wayCard = CreateSummaryCard(f, cardWidth, "GOLD ON THE WAY", 0.4, 0.92, 0.52, 0.20, 0.52, 0.30)
    wayCard:SetPoint("TOPLEFT", listedCard, "TOPRIGHT", 8, 0)
    f.wayCard = wayCard

    -- Filter Tabs
    local tabs = {}
    local tabWidth = math.floor((FRAME_WIDTH - 24 - (3 * 5)) / 4)
    for i, def in ipairs(FILTER_DEFS) do
        local tab = CreateFrame("Button", nil, f, "BackdropTemplate")
        tab:SetSize(tabWidth, 24)
        if i == 1 then
            tab:SetPoint("TOPLEFT", 12, -110)
        else
            tab:SetPoint("LEFT", tabs[i - 1], "RIGHT", 5, 0)
        end
        ApplyBackdrop(tab, 0.09, 0.10, 0.13, 0.95, 0.28, 0.30, 0.35, 0.85, 8)

        local label = tab:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("CENTER", 0, 0)
        label:SetWordWrap(false)
        tab.label = label
        tab.filterKey = def.key
        tab.baseLabel = def.label

        tab:SetScript("OnClick", function(self)
            activeFilter = self.filterKey
            if f.scrollFrame and f.scrollFrame.SetVerticalScroll then
                f.scrollFrame:SetVerticalScroll(0)
            end
            ns.RefreshWindow()
        end)

        tabs[i] = tab
    end
    f.tabs = tabs

    -- Scrollable List Container
    local listBox = CreateFrame("Frame", nil, f, "BackdropTemplate")
    listBox:SetPoint("TOPLEFT", 12, -140)
    listBox:SetPoint("BOTTOMRIGHT", -12, 36)
    ApplyBackdrop(listBox, 0.03, 0.04, 0.06, 0.95, 0.24, 0.26, 0.31, 0.9, 10)
    f.listBox = listBox

    local scrollFrame = CreateFrame("ScrollFrame", "PocketListingsScrollFrame", listBox, "UIPanelScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 4, -5)
    scrollFrame:SetPoint("BOTTOMRIGHT", -26, 5)
    scrollFrame:EnableMouseWheel(true)
    f.scrollFrame = scrollFrame

    local scrollChild = CreateFrame("Frame", nil, scrollFrame)
    scrollChild:SetSize(FRAME_WIDTH - 54, 1)
    scrollFrame:SetScrollChild(scrollChild)
    f.scrollChild = scrollChild

    local emptyText = listBox:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    emptyText:SetPoint("CENTER", -8, 0)
    emptyText:SetWidth(FRAME_WIDTH - 76)
    emptyText:SetJustifyH("CENTER")
    emptyText:Hide()
    f.emptyText = emptyText

    -- Footer Bar
    local syncText = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    syncText:SetPoint("BOTTOMLEFT", 14, 12)
    syncText:SetJustifyH("LEFT")
    syncText:SetTextColor(0.62, 0.66, 0.72)
    f.syncText = syncText

    local clearBtn = CreateFrame("Button", nil, f, "BackdropTemplate")
    clearBtn:SetSize(92, 22)
    clearBtn:SetPoint("BOTTOMRIGHT", -12, 8)
    ApplyBackdrop(clearBtn, 0.14, 0.11, 0.12, 0.95, 0.42, 0.26, 0.28, 0.9, 8)

    local clearLabel = clearBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    clearLabel:SetPoint("CENTER", 0, 0)
    clearLabel:SetText("Clear Expired")
    clearBtn.label = clearLabel

    clearBtn:SetScript("OnClick", function()
        if ns.Tracker and ns.Tracker.ClearExpired then
            ns.Tracker.ClearExpired()
            ns.RefreshWindow()
        end
    end)
    f.clearBtn = clearBtn

    f:Hide()
    mainFrame = f
    return f
end

function ns.RefreshWindow()
    if not mainFrame then
        return
    end

    local view = ns.Tracker and ns.Tracker.GetSnapshotView and ns.Tracker.GetSnapshotView()
    if not view then
        return
    end

    local now = ns.Now()
    mainFrame.charText:SetText(ns.GetCharacterDisplayName())

    -- Summary Cards
    mainFrame.listedCard.value:SetText(ns.FormatMoney(view.listedTotal))
    if view.listedCount == 0 then
        mainFrame.listedCard.sub:SetText("No active listings")
    else
        mainFrame.listedCard.sub:SetText(
            string.format("%d active listing%s", view.listedCount, view.listedCount == 1 and "" or "s")
        )
    end

    local wayPrefix = view.hasEstimates and "|cffffd100~|r" or ""
    mainFrame.wayCard.value:SetText(wayPrefix .. ns.FormatMoney(view.onTheWayTotal))
    if view.inTransitTotal > 0 and view.inMailTotal > 0 then
        mainFrame.wayCard.sub:SetText(
            string.format("Pending: %s  |  Ready: %s", ns.FormatMoney(view.inTransitTotal), ns.FormatMoney(view.inMailTotal))
        )
    elseif view.inMailTotal > 0 then
        mainFrame.wayCard.sub:SetText("Ready in Mailbox")
    elseif view.inTransitTotal > 0 then
        if view.unreconciledCount > 0 then
            mainFrame.wayCard.sub:SetText(string.format("In transit (%d unverified)", view.unreconciledCount))
        else
            mainFrame.wayCard.sub:SetText("Pending 1h AH mail delay")
        end
    else
        mainFrame.wayCard.sub:SetText("Nothing incoming")
    end

    -- Filter Tabs
    local counts = {
        all = view.listedCount + view.soldCount + view.expiredCount,
        listed = view.listedCount,
        sold = view.soldCount,
        expired = view.expiredCount,
    }
    for _, tab in ipairs(mainFrame.tabs) do
        local count = counts[tab.filterKey] or 0
        tab.label:SetText(string.format("%s (%d)", tab.baseLabel, count))
        if tab.filterKey == activeFilter then
            if tab.SetBackdropColor then
                tab:SetBackdropColor(0.20, 0.22, 0.28, 1)
                tab:SetBackdropBorderColor(0.95, 0.78, 0.25, 0.95)
            end
            tab.label:SetTextColor(1, 0.85, 0.25)
        else
            if tab.SetBackdropColor then
                tab:SetBackdropColor(0.09, 0.10, 0.13, 0.95)
                tab:SetBackdropBorderColor(0.26, 0.28, 0.34, 0.85)
            end
            tab.label:SetTextColor(0.75, 0.78, 0.84)
        end
    end

    -- Rows
    local displayRows = Window.BuildDisplayRows(view, activeFilter)
    local rowWidth = math.max(260, (mainFrame.scrollFrame:GetWidth() or (FRAME_WIDTH - 54)) - 2)
    mainFrame.scrollChild:SetWidth(rowWidth)

    for i, item in ipairs(displayRows) do
        local row = AcquireRow(i, mainFrame.scrollChild)
        row.rowData = item
        row:SetWidth(rowWidth)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", mainFrame.scrollChild, "TOPLEFT", 0, -((i - 1) * ROW_HEIGHT))

        row.icon:SetTexture(item.icon or "Interface\\Icons\\INV_Misc_QuestionMark")

        local r, g, b = ns.GetQualityColor(item.quality)
        local qtySuffix = (item.quantity and item.quantity > 1)
            and string.format(" |cffb8bec9x%d|r", item.quantity)
            or ""
        row.nameText:SetText(string.format("|cff%02x%02x%02x%s|r%s", math.floor(r * 255), math.floor(g * 255), math.floor(b * 255), item.itemName or "Unknown Item", qtySuffix))
        row.statusText:SetText(Window.FormatRowStatus(item))

        if item.kind == "expired" and (item.amount or 0) <= 0 then
            row.valueText:SetText("|cff9ea4b0Check Mail|r")
        else
            local estPrefix = item.estimated and "|cffffd100~|r" or ""
            row.valueText:SetText(estPrefix .. ns.FormatMoney(item.amount or 0))
        end

        row:Show()
    end

    for i = #displayRows + 1, #rowPool do
        rowPool[i]:Hide()
        rowPool[i].rowData = nil
    end

    mainFrame.scrollChild:SetHeight(math.max(1, #displayRows * ROW_HEIGHT))

    if #displayRows == 0 then
        if view.lastAHSync == 0 and view.lastMailSync == 0 then
            mainFrame.emptyText:SetText("No auction data cached yet.\nOpen the Auction House or Mailbox once to sync.")
        elseif activeFilter == "listed" then
            mainFrame.emptyText:SetText("No active auctions currently listed.")
        elseif activeFilter == "sold" then
            mainFrame.emptyText:SetText("No pending or mailbox auction gold.")
        elseif activeFilter == "expired" then
            mainFrame.emptyText:SetText("No expired auctions waiting.")
        else
            mainFrame.emptyText:SetText("No active, incoming, or expired auctions.")
        end
        mainFrame.emptyText:Show()
    else
        mainFrame.emptyText:Hide()
    end

    -- Footer
    mainFrame.syncText:SetText(
        string.format("AH: %s  |  Mail: %s",
            ns.FormatRelativeTime(view.lastAHSync, now),
            ns.FormatRelativeTime(view.lastMailSync, now))
    )

    if view.expiredCount > 0 then
        mainFrame.clearBtn:Enable()
        mainFrame.clearBtn.label:SetTextColor(1, 0.72, 0.72)
        if mainFrame.clearBtn.SetBackdropBorderColor then
            mainFrame.clearBtn:SetBackdropBorderColor(0.65, 0.30, 0.32, 0.95)
        end
    else
        mainFrame.clearBtn:Disable()
        mainFrame.clearBtn.label:SetTextColor(0.42, 0.44, 0.48)
        if mainFrame.clearBtn.SetBackdropBorderColor then
            mainFrame.clearBtn:SetBackdropBorderColor(0.22, 0.24, 0.28, 0.65)
        end
    end
end

function ns.ShowWindow()
    ns.InitDB()
    local f = CreateWindowFrame()
    if f then
        f:Show()
        ns.RefreshWindow()
    end
end

function ns.HideWindow()
    if mainFrame then
        mainFrame:Hide()
    end
end

function ns.ToggleWindow()
    local f = CreateWindowFrame()
    if not f then
        return
    end
    if f:IsShown() then
        ns.HideWindow()
        if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_CLOSE then
            pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
        end
    else
        ns.ShowWindow()
        if type(PlaySound) == "function" and SOUNDKIT and SOUNDKIT.IG_CHARACTER_INFO_OPEN then
            pcall(PlaySound, SOUNDKIT.IG_CHARACTER_INFO_OPEN)
        end
    end
end

if type(CreateFrame) == "function" then
    ns.RegisterUpdateListener(function()
        if mainFrame and mainFrame:IsShown() then
            ns.RefreshWindow()
        end
    end)

    SLASH_POCKETLISTINGS1 = "/plist"
    SLASH_POCKETLISTINGS2 = "/pocketlistings"
    if type(SlashCmdList) == "table" then
        SlashCmdList["POCKETLISTINGS"] = function(msg)
            local cmd = string.lower((msg or ""):match("^%s*(.-)%s*$"))
            if cmd == "" or cmd == "toggle" then
                ns.ToggleWindow()
            elseif cmd == "show" then
                ns.ShowWindow()
            elseif cmd == "hide" then
                ns.HideWindow()
            elseif cmd == "clear" then
                if ns.Tracker and ns.Tracker.ClearExpired then
                    ns.Tracker.ClearExpired()
                    print("|cff00d1ffPocketListings:|r Cleared expired entries.")
                end
            elseif cmd == "reset" then
                Window.ResetPosition()
                if ns.MinimapButton and ns.MinimapButton.ResetPosition then
                    ns.MinimapButton.ResetPosition()
                end
                print("|cff00d1ffPocketListings:|r Reset window and minimap button positions.")
            else
                print("|cff00d1ffPocketListings commands:|r /plist (toggle), /plist show, /plist hide, /plist clear, /plist reset")
            end
        end
    end
end
