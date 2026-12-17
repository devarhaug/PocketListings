local addonName, ns = ...

local Tracker = {}
ns.Tracker = Tracker

local isAHOpen = false
local isMailOpen = false
local pendingOwnedQuery = false
local remoteSaleSeq = 0
local hooksInstalled = false

-- Build localized Lua patterns from WoW global strings once
local function EscapePattern(str)
    return (string.gsub(str, "([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

local function BuildGlobalPattern(globalStr, defaultStr)
    local fmt = type(globalStr) == "string" and globalStr or defaultStr
    local escaped = EscapePattern(fmt)
    local pat = "^" .. string.gsub(escaped, "%%%%s", "(.+)") .. "$"
    return pat
end

local function GetSoldPattern()
    return BuildGlobalPattern(_G and _G.ERR_AUCTION_SOLD_S, "A buyer has been found for your auction of %s.")
end

local function GetExpiredMailPattern()
    return BuildGlobalPattern(_G and _G.AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s")
end

local function GetRemovedMailPattern()
    return BuildGlobalPattern(_G and _G.AUCTION_REMOVED_MAIL_SUBJECT, "Auction cancelled: %s")
end

local function GetSoldMailPattern()
    return BuildGlobalPattern(_G and _G.AUCTION_SOLD_MAIL_SUBJECT, "Auction successful: %s")
end

local function GetPendingMailPattern()
    return BuildGlobalPattern(_G and _G.AUCTION_INVOICE_MAIL_SUBJECT, "Sale Pending: %s")
end

local function ParseItemNameAndQty(rawText)
    local itemID
    if type(rawText) == "string" then
        local idStr = string.match(rawText, "item:(%d+)")
        if idStr then
            itemID = tonumber(idStr)
        end
    end

    local clean = ns.StripItemName(rawText)
    -- Some clients append " (N)" or " xN" on multi-item notices
    local baseName, parenQty = string.match(clean, "^(.-)%s*%((%d+)%)$")
    if baseName and parenQty then
        return baseName, tonumber(parenQty), itemID
    end
    local baseX, xQty = string.match(clean, "^(.-)%s+[xX](%d+)$")
    if baseX and xQty then
        return baseX, tonumber(xQty), itemID
    end
    return clean, nil, itemID
end

-- Record recent post deposit/cut so remote sale estimates stay accurate
local function RecordDeposit(itemLoc, duration, quantity, isCommodity)
    local db = ns.GetDB()
    if not db or not itemLoc or not C_AuctionHouse then
        return
    end

    local itemID
    if C_Item and type(C_Item.GetItemID) == "function" then
        local ok, id = pcall(C_Item.GetItemID, itemLoc)
        if ok and id then
            itemID = id
        end
    end
    if not itemID then
        return
    end

    local deposit = 0
    if isCommodity and type(C_AuctionHouse.CalculateCommodityDeposit) == "function" then
        local ok, dep = pcall(C_AuctionHouse.CalculateCommodityDeposit, itemID, duration, quantity)
        if ok and type(dep) == "number" then
            deposit = dep
        end
    elseif not isCommodity and type(C_AuctionHouse.CalculateItemDeposit) == "function" then
        local ok, dep = pcall(C_AuctionHouse.CalculateItemDeposit, itemLoc, duration, quantity)
        if ok and type(dep) == "number" then
            deposit = dep
        end
    end

    local list = db.knownDeposits[tostring(itemID)]
    if type(list) ~= "table" then
        list = {}
        db.knownDeposits[tostring(itemID)] = list
    end
    table.insert(list, {
        quantity = quantity or 1,
        deposit = deposit or 0,
        ahCut = ns.GetCurrentAHCut(),
        timestamp = ns.Now(),
    })
    -- Keep list bounded
    while #list > 25 do
        table.remove(list, 1)
    end
end

local function ConsumeKnownDeposit(itemID, quantity)
    local db = ns.GetDB()
    if not db or not itemID then
        return 0, ns.GetCurrentAHCut()
    end
    local list = db.knownDeposits[tostring(itemID)]
    if type(list) ~= "table" or #list == 0 then
        return 0, ns.GetCurrentAHCut()
    end
    for idx = #list, 1, -1 do
        local rec = list[idx]
        if rec.quantity == (quantity or 1) then
            table.remove(list, idx)
            return rec.deposit or 0, rec.ahCut or 0.05
        end
    end
    return 0, list[#list].ahCut or 0.05
end

function Tracker.RequestOwnedAuctions()
    if not isAHOpen or not C_AuctionHouse then
        return
    end
    if type(C_AuctionHouse.IsThrottledMessageSystemReady) == "function" then
        local ok, ready = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
        if ok and not ready then
            pendingOwnedQuery = true
            return
        end
    end
    if type(C_AuctionHouse.QueryOwnedAuctions) == "function" then
        pendingOwnedQuery = false
        pcall(C_AuctionHouse.QueryOwnedAuctions, {})
    end
end

function Tracker.CollectOwnedAuctions(nowOverride)
    if not C_AuctionHouse or type(C_AuctionHouse.GetNumOwnedAuctions) ~= "function" then
        return
    end
    local db = ns.GetDB()
    local now = nowOverride or ns.Now()

    local soldStatus = (Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold) or 1
    local activeStatus = (Enum and Enum.AuctionStatus and Enum.AuctionStatus.Active) or 0

    local prevActive = db.activeListings or {}
    local prevSold = db.ahSoldPending or {}

    local newActive = {}
    local newSold = {}
    local ahCutNow = ns.GetCurrentAHCut()

    local count = C_AuctionHouse.GetNumOwnedAuctions() or 0
    for i = 1, count do
        local info = C_AuctionHouse.GetOwnedAuctionInfo(i)
        if type(info) == "table" and info.auctionID then
            local aKey = tostring(info.auctionID)
            local itemID = info.itemKey and info.itemKey.itemID
            local qty = info.quantity or 1

            local keyInfo
            if info.itemKey and type(C_AuctionHouse.GetItemKeyInfo) == "function" then
                local ok, ki = pcall(C_AuctionHouse.GetItemKeyInfo, info.itemKey)
                if ok and type(ki) == "table" then
                    keyInfo = ki
                end
            end

            local isCommodity = false
            if keyInfo and keyInfo.isCommodity ~= nil then
                isCommodity = keyInfo.isCommodity == true
            elseif qty > 1 then
                isCommodity = true
            end

            local buyout = info.buyoutAmount or 0
            local bid = info.bidAmount or 0
            local unitPrice, grossTotal
            if isCommodity then
                unitPrice = buyout
                grossTotal = buyout * qty
            else
                grossTotal = (buyout > 0) and buyout or bid
                unitPrice = grossTotal
            end

            local prev = prevActive[aKey] or prevSold[aKey]
            local fetchedName, fetchedLink, fetchedQuality, fetchedIcon = ns.FetchItemMeta(itemID, info.itemKey)
            local itemLink = info.itemLink or fetchedLink or (prev and prev.itemLink)
            local itemName = fetchedName or (itemLink and ns.StripItemName(itemLink)) or (prev and prev.itemName) or ("Item #" .. tostring(itemID or "?"))
            local quality = fetchedQuality or (prev and prev.quality) or 1
            local icon = fetchedIcon or (prev and prev.icon)

            if info.status == soldStatus then
                local prevS = prevSold[aKey]
                local prevA = prevActive[aKey]
                local cut = (prevS and prevS.ahCut) or (prevA and prevA.ahCut) or ahCutNow
                local deposit = (prevS and prevS.deposit) or (prevA and prevA.deposit) or 0
                if deposit == 0 and not prevS and not prevA then
                    local recDep, recCut = ConsumeKnownDeposit(itemID, qty)
                    deposit = recDep
                    cut = recCut or cut
                end
                local eta
                if info.timeLeftSeconds and info.timeLeftSeconds > 0 then
                    eta = now + info.timeLeftSeconds
                elseif prevS and prevS.eta then
                    eta = prevS.eta
                else
                    eta = now + ns.ONE_HOUR_SECONDS
                end
                local estPayout = math.floor(grossTotal * (1 - cut) + 0.5) + deposit

                newSold[aKey] = {
                    auctionID = info.auctionID,
                    itemID = itemID,
                    itemLink = itemLink,
                    itemName = itemName,
                    quality = quality,
                    icon = icon,
                    quantity = qty,
                    isCommodity = isCommodity,
                    unitPrice = unitPrice,
                    grossTotal = grossTotal,
                    estPayout = estPayout,
                    deposit = deposit,
                    ahCut = cut,
                    soldAt = (prevS and prevS.soldAt) or now,
                    eta = eta,
                }
            elseif info.status == activeStatus or info.status == nil then
                local prevA = prevActive[aKey]
                local deposit = prevA and prevA.deposit or 0
                local cut = prevA and prevA.ahCut or ahCutNow
                if not prevA then
                    local recDep, recCut = ConsumeKnownDeposit(itemID, qty)
                    deposit = recDep
                    cut = recCut or cut
                end
                local tl = info.timeLeftSeconds
                if not tl or tl <= 0 then
                    tl = (info.timeLeft and ns.TIME_BAND_FALLBACK_SECONDS[info.timeLeft]) or 86400
                end
                newActive[aKey] = {
                    auctionID = info.auctionID,
                    itemID = itemID,
                    itemLink = itemLink,
                    itemName = itemName,
                    quality = quality,
                    icon = icon,
                    quantity = qty,
                    isCommodity = isCommodity,
                    unitPrice = unitPrice,
                    grossTotal = grossTotal,
                    bidAmount = bid,
                    bidder = (info.bidder and not ns.IsSecret(info.bidder)) and info.bidder or nil,
                    deposit = deposit,
                    ahCut = cut,
                    listedAt = (prevA and prevA.listedAt) or now,
                    expiresAt = now + tl,
                }
            end
        end
    end

    -- Preserve items that expired since last AH snapshot (if not yet cleared by mail)
    for aKey, prev in pairs(prevActive) do
        if not newActive[aKey] and not newSold[aKey] then
            if prev.expiresAt and prev.expiresAt <= now then
                db.expiredListings[aKey] = {
                    auctionID = prev.auctionID,
                    itemID = prev.itemID,
                    itemLink = prev.itemLink,
                    itemName = prev.itemName,
                    quality = prev.quality,
                    icon = prev.icon,
                    quantity = prev.quantity,
                    grossTotal = prev.grossTotal,
                    expiredAt = prev.expiresAt,
                }
            end
        elseif newActive[aKey] then
            db.expiredListings[aKey] = nil
        end
    end

    db.activeListings = newActive
    db.ahSoldPending = newSold
    -- AH snapshot supersedes older remote estimates
    db.remoteSales = {}
    db.unreconciledNotices = {}
    db.lastAHSync = now

    ns.NotifyListeners()
end

function Tracker.HandleSystemMessage(msg, nowOverride)
    if ns.IsSecret(msg) or type(msg) ~= "string" then
        return false
    end

    local rawItem = string.match(msg, GetSoldPattern())
    if not rawItem then
        return false
    end

    local db = ns.GetDB()
    local now = nowOverride or ns.Now()
    local itemName, parsedQty, parsedItemID = ParseItemNameAndQty(rawItem)
    local lowerTarget = string.lower(itemName)

    local matches = {}
    for aKey, listing in pairs(db.activeListings) do
        if not listing.expiresAt or listing.expiresAt > now then
            local matchById = parsedItemID and listing.itemID and parsedItemID == listing.itemID
            local matchByName = listing.itemName and string.lower(listing.itemName) == lowerTarget
            if matchById or matchByName then
                table.insert(matches, { key = aKey, entry = listing })
            end
        end
    end

    if #matches == 1 then
        local m = matches[1]
        local entry = m.entry
        if entry.quantity == 1 or (parsedQty and parsedQty == entry.quantity) then
            db.activeListings[m.key] = nil
            remoteSaleSeq = remoteSaleSeq + 1
            local cut = entry.ahCut or 0.05
            local estPayout = math.floor(entry.grossTotal * (1 - cut) + 0.5) + (entry.deposit or 0)
            table.insert(db.remoteSales, {
                id = "rs_" .. tostring(now) .. "_" .. tostring(remoteSaleSeq),
                itemID = entry.itemID,
                itemLink = entry.itemLink,
                itemName = entry.itemName,
                quality = entry.quality,
                icon = entry.icon,
                quantity = entry.quantity,
                grossTotal = entry.grossTotal,
                estPayout = estPayout,
                soldAt = now,
                eta = now + ns.ONE_HOUR_SECONDS,
                estimated = true,
            })
            ns.NotifyListeners()
            return true
        end
    end

    -- Ambiguous or partial commodity sale: keep active stack intact and log an unverified notice
    local refUnitPrice = 0
    local refMeta = matches[1] and matches[1].entry
    for _, m in ipairs(matches) do
        if refUnitPrice == 0 or (m.entry.unitPrice and m.entry.unitPrice < refUnitPrice) then
            refUnitPrice = m.entry.unitPrice or 0
            refMeta = m.entry
        end
    end

    local noticeKey = lowerTarget ~= "" and lowerTarget or tostring(parsedItemID or rawItem)
    local existing = db.unreconciledNotices[noticeKey]
    if existing then
        existing.count = (existing.count or 1) + 1
        existing.soldAt = now
        if parsedQty and parsedQty > 0 then
            existing.estMinTotal = (existing.estMinTotal or 0) + (refUnitPrice * parsedQty)
        else
            existing.estMinTotal = (existing.estMinTotal or 0) + refUnitPrice
        end
    else
        local qtyFactor = (parsedQty and parsedQty > 0) and parsedQty or 1
        local fallbackIcon = (refMeta and refMeta.icon) or (parsedItemID and C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(parsedItemID))
        db.unreconciledNotices[noticeKey] = {
            itemName = (refMeta and refMeta.itemName) or itemName,
            itemID = (refMeta and refMeta.itemID) or parsedItemID,
            itemLink = refMeta and refMeta.itemLink,
            quality = (refMeta and refMeta.quality) or 1,
            icon = fallbackIcon,
            count = 1,
            estMinTotal = refUnitPrice * qtyFactor,
            soldAt = now,
        }
    end

    ns.NotifyListeners()
    return true
end

local function ConsumeMatchingExpiredOrActive(db, itemName, itemID, qty)
    local targetLower = itemName and string.lower(itemName) or ""
    -- Remove one matching locally-predicted expired entry first, else matching active entry
    for key, exp in pairs(db.expiredListings) do
        local sameId = itemID and exp.itemID and itemID == exp.itemID
        local sameName = targetLower ~= "" and exp.itemName and string.lower(exp.itemName) == targetLower
        if (sameId or sameName) and (not qty or not exp.quantity or exp.quantity == qty) then
            db.expiredListings[key] = nil
            return
        end
    end
    for key, act in pairs(db.activeListings) do
        local sameId = itemID and act.itemID and itemID == act.itemID
        local sameName = targetLower ~= "" and act.itemName and string.lower(act.itemName) == targetLower
        if (sameId or sameName) and (not qty or not act.quantity or act.quantity == qty) then
            db.activeListings[key] = nil
            return
        end
    end
end

function Tracker.ScanMailbox(nowOverride)
    if type(GetInboxNumItems) ~= "function" then
        return
    end
    local db = ns.GetDB()
    local now = nowOverride or ns.Now()

    local newMailPending = {}
    local newMailReady = {}
    local newMailExpired = {}

    local expiredPat = GetExpiredMailPattern()
    local removedPat = GetRemovedMailPattern()
    local soldPat = GetSoldMailPattern()
    local pendingPat = GetPendingMailPattern()

    local numMails = GetInboxNumItems() or 0
    for i = 1, numMails do
        local _, _, _, subject, money, _, daysLeft, hasItem = GetInboxHeaderInfo(i)
        if not ns.IsSecret(subject) and type(subject) == "string" then
            local invoiceType, invItemName, _, bid, buyout, deposit, consignment, moneyDelay, _, _, invCount
            if type(GetInboxInvoiceInfo) == "function" then
                invoiceType, invItemName, _, bid, buyout, deposit, consignment, moneyDelay, _, _, invCount = GetInboxInvoiceInfo(i)
            end

            if invoiceType == "seller_temp_invoice" then
                local qty = (invCount and invCount > 0) and invCount or 1
                local gross = (bid and bid > 0) and bid or (buyout or 0)
                local payout = gross + (deposit or 0) - (consignment or 0)
                local eta
                if daysLeft and daysLeft > 0 and daysLeft <= 0.06 then
                    eta = now + math.floor(daysLeft * 86400)
                elseif moneyDelay and moneyDelay > 0 then
                    eta = now + (moneyDelay * 60)
                else
                    eta = now + ns.ONE_HOUR_SECONDS
                end
                local name = invItemName or string.match(subject, pendingPat) or subject
                table.insert(newMailPending, {
                    mailIndex = i,
                    itemName = name,
                    quantity = qty,
                    grossTotal = gross,
                    payout = payout,
                    deposit = deposit or 0,
                    consignment = consignment or 0,
                    eta = eta,
                    syncedAt = now,
                })
            elseif invoiceType == "seller" then
                local qty = (invCount and invCount > 0) and invCount or 1
                local safeMoney = (money and not ns.IsSecret(money)) and money or 0
                local gross = (bid and bid > 0) and bid or (buyout or safeMoney)
                local payout = (safeMoney > 0) and safeMoney or (gross + (deposit or 0) - (consignment or 0))
                local name = invItemName or string.match(subject, soldPat) or subject
                if payout > 0 then
                    table.insert(newMailReady, {
                        mailIndex = i,
                        itemName = name,
                        quantity = qty,
                        grossTotal = gross,
                        payout = payout,
                        deposit = deposit or 0,
                        consignment = consignment or 0,
                        daysLeft = daysLeft,
                        syncedAt = now,
                    })
                end
            else
                local expRaw = string.match(subject, expiredPat)
                local remRaw = not expRaw and string.match(subject, removedPat)
                if expRaw or remRaw then
                    local attName, attItemID, attIcon, attCount, attQuality
                    if hasItem and hasItem > 0 and type(GetInboxItem) == "function" then
                        attName, attItemID, attIcon, attCount, attQuality = GetInboxItem(i, 1)
                    end
                    local attLink = type(GetInboxItemLink) == "function" and GetInboxItemLink(i, 1) or nil
                    local cleanName = attName or ns.StripItemName(expRaw or remRaw)
                    local qty = (attCount and attCount > 0) and attCount or 1

                    if expRaw then
                        table.insert(newMailExpired, {
                            mailIndex = i,
                            itemID = attItemID,
                            itemLink = attLink,
                            itemName = cleanName,
                            icon = attIcon,
                            quality = attQuality or 1,
                            quantity = qty,
                            daysLeft = daysLeft,
                            fromMail = true,
                        })
                    end
                    ConsumeMatchingExpiredOrActive(db, cleanName, attItemID, qty)
                end
            end
        end
    end

    db.mailPending = newMailPending
    db.mailReady = newMailReady
    db.expiredListings = {} -- reconciled against mailbox reality
    for idx, exp in ipairs(newMailExpired) do
        db.expiredListings["mail_" .. tostring(idx)] = exp
    end

    -- Mailbox snapshot replaces older AH pending sold rows and remote chat estimates
    db.ahSoldPending = {}
    db.remoteSales = {}
    db.unreconciledNotices = {}
    db.lastMailSync = now

    ns.NotifyListeners()
end

function Tracker.ClearExpired()
    local db = ns.GetDB()
    local now = ns.Now()
    db.expiredListings = {}
    for aKey, listing in pairs(db.activeListings) do
        if listing.expiresAt and listing.expiresAt <= now then
            db.activeListings[aKey] = nil
        end
    end
    ns.NotifyListeners()
end

-- Helper to resolve missing icon/link on mail rows from active/cached item data
local function EnrichItemVisuals(row, activeByName)
    if (not row.itemLink or not row.icon) and row.itemName then
        local cached = activeByName[string.lower(row.itemName)]
        if cached then
            row.itemID = row.itemID or cached.itemID
            row.itemLink = row.itemLink or cached.itemLink
            row.icon = row.icon or cached.icon
            row.quality = row.quality or cached.quality
        end
    end
    if row.itemID and (not row.itemLink or not row.icon) then
        local name, link, quality, icon = ns.FetchItemMeta(row.itemID)
        row.itemLink = row.itemLink or link
        row.icon = row.icon or icon
        if quality and (not row.quality or row.quality == 1) then
            row.quality = quality
        end
        if name and not row.itemName then
            row.itemName = name
        end
    end
end

function Tracker.GetSnapshotView(nowOverride)
    local db = ns.GetDB()
    local now = nowOverride or ns.Now()

    local listed = {}
    local listedTotal = 0
    local activeByName = {}

    for _, listing in pairs(db.activeListings) do
        if listing.itemName then
            activeByName[string.lower(listing.itemName)] = listing
        end
        if not listing.expiresAt or listing.expiresAt > now then
            local tl = listing.expiresAt and math.max(0, listing.expiresAt - now) or nil
            local row = {
                kind = "listed",
                auctionID = listing.auctionID,
                itemID = listing.itemID,
                itemLink = listing.itemLink,
                itemName = listing.itemName or "Unknown Item",
                quality = listing.quality or 1,
                icon = listing.icon,
                quantity = listing.quantity or 1,
                unitPrice = listing.unitPrice or listing.grossTotal or 0,
                amount = listing.grossTotal or 0,
                timeLeft = tl,
                expiresAt = listing.expiresAt,
                bidder = listing.bidder,
            }
            EnrichItemVisuals(row, activeByName)
            table.insert(listed, row)
            listedTotal = listedTotal + row.amount
        end
    end

    table.sort(listed, function(a, b)
        if (a.timeLeft or 999999) ~= (b.timeLeft or 999999) then
            return (a.timeLeft or 999999) < (b.timeLeft or 999999)
        end
        return (a.amount or 0) > (b.amount or 0)
    end)

    local expired = {}
    for _, listing in pairs(db.activeListings) do
        if listing.expiresAt and listing.expiresAt <= now then
            local row = {
                kind = "expired",
                itemID = listing.itemID,
                itemLink = listing.itemLink,
                itemName = listing.itemName or "Unknown Item",
                quality = listing.quality or 1,
                icon = listing.icon,
                quantity = listing.quantity or 1,
                amount = listing.grossTotal or 0,
                estimated = true,
            }
            EnrichItemVisuals(row, activeByName)
            table.insert(expired, row)
        end
    end
    for _, exp in pairs(db.expiredListings) do
        local row = {
            kind = "expired",
            itemID = exp.itemID,
            itemLink = exp.itemLink,
            itemName = exp.itemName or "Unknown Item",
            quality = exp.quality or 1,
            icon = exp.icon,
            quantity = exp.quantity or 1,
            amount = exp.grossTotal or 0,
            fromMail = exp.fromMail,
        }
        EnrichItemVisuals(row, activeByName)
        table.insert(expired, row)
    end

    local sold = {}
    local inTransitTotal = 0
    local inMailTotal = 0
    local hasEstimates = false
    local unreconciledCount = 0

    -- Ready in mailbox (already arrived, waiting to be looted)
    for _, m in ipairs(db.mailReady) do
        local row = {
            kind = "sold",
            subKind = "in_mail",
            itemID = m.itemID,
            itemLink = m.itemLink,
            itemName = m.itemName or "Auction Sale",
            quality = m.quality or 1,
            icon = m.icon,
            quantity = m.quantity or 1,
            grossTotal = m.grossTotal or m.payout or 0,
            amount = m.payout or 0,
            ready = true,
            timeLeft = 0,
        }
        EnrichItemVisuals(row, activeByName)
        table.insert(sold, row)
        inMailTotal = inMailTotal + row.amount
    end

    -- Pending (in transit) from whichever snapshot is fresher: Mailbox or AH
    local latestSync = math.max(db.lastAHSync or 0, db.lastMailSync or 0)
    if (db.lastMailSync or 0) >= (db.lastAHSync or 0) then
        for _, m in ipairs(db.mailPending) do
            local rem = m.eta and (m.eta - now) or 0
            local arrived = rem <= 0
            local row = {
                kind = "sold",
                subKind = arrived and "in_mail" or "in_transit",
                itemID = m.itemID,
                itemLink = m.itemLink,
                itemName = m.itemName or "Pending Sale",
                quality = m.quality or 1,
                icon = m.icon,
                quantity = m.quantity or 1,
                grossTotal = m.grossTotal or m.payout or 0,
                amount = m.payout or 0,
                ready = arrived,
                timeLeft = math.max(0, rem),
                estimated = arrived, -- arrived estimate until mailbox opened
            }
            EnrichItemVisuals(row, activeByName)
            table.insert(sold, row)
            if arrived then
                inMailTotal = inMailTotal + row.amount
            else
                inTransitTotal = inTransitTotal + row.amount
            end
        end
    else
        for _, s in pairs(db.ahSoldPending) do
            local rem = s.eta and (s.eta - now) or 0
            local arrived = rem <= 0
            local row = {
                kind = "sold",
                subKind = arrived and "in_mail" or "in_transit",
                itemID = s.itemID,
                itemLink = s.itemLink,
                itemName = s.itemName or "Pending Sale",
                quality = s.quality or 1,
                icon = s.icon,
                quantity = s.quantity or 1,
                grossTotal = s.grossTotal or 0,
                amount = s.estPayout or s.grossTotal or 0,
                ready = arrived,
                timeLeft = math.max(0, rem),
                estimated = (s.deposit or 0) == 0 or arrived,
            }
            if row.estimated then
                hasEstimates = true
            end
            EnrichItemVisuals(row, activeByName)
            table.insert(sold, row)
            if arrived then
                inMailTotal = inMailTotal + row.amount
            else
                inTransitTotal = inTransitTotal + row.amount
            end
        end
    end

    -- Remote single-item sales detected via CHAT_MSG_SYSTEM since latest sync
    for _, r in ipairs(db.remoteSales) do
        if (r.soldAt or 0) >= latestSync then
            local rem = r.eta and (r.eta - now) or 0
            local arrived = rem <= 0
            hasEstimates = true
            local row = {
                kind = "sold",
                subKind = arrived and "in_mail" or "in_transit",
                itemID = r.itemID,
                itemLink = r.itemLink,
                itemName = r.itemName or "Remote Sale",
                quality = r.quality or 1,
                icon = r.icon,
                quantity = r.quantity or 1,
                grossTotal = r.grossTotal or 0,
                amount = r.estPayout or r.grossTotal or 0,
                ready = arrived,
                timeLeft = math.max(0, rem),
                estimated = true,
            }
            EnrichItemVisuals(row, activeByName)
            table.insert(sold, row)
            if arrived then
                inMailTotal = inMailTotal + row.amount
            else
                inTransitTotal = inTransitTotal + row.amount
            end
        end
    end

    -- Ambiguous / partial commodity sale notices since latest sync
    for _, n in pairs(db.unreconciledNotices) do
        if (n.soldAt or 0) >= latestSync then
            hasEstimates = true
            unreconciledCount = unreconciledCount + (n.count or 1)
            local estAmt = math.floor((n.estMinTotal or 0) * 0.95 + 0.5)
            local row = {
                kind = "sold",
                subKind = "unreconciled",
                itemID = n.itemID,
                itemLink = n.itemLink,
                itemName = n.itemName or "Commodity Sale",
                quality = n.quality or 1,
                icon = n.icon,
                quantity = n.count or 1,
                amount = estAmt,
                noticeCount = n.count or 1,
                estimated = true,
                unreconciled = true,
            }
            EnrichItemVisuals(row, activeByName)
            table.insert(sold, row)
            inTransitTotal = inTransitTotal + estAmt
        end
    end

    table.sort(sold, function(a, b)
        if a.ready ~= b.ready then
            return a.ready == true
        end
        if (a.timeLeft or 999999) ~= (b.timeLeft or 999999) then
            return (a.timeLeft or 999999) < (b.timeLeft or 999999)
        end
        return (a.amount or 0) > (b.amount or 0)
    end)

    return {
        listed = listed,
        listedCount = #listed,
        listedTotal = listedTotal,
        sold = sold,
        soldCount = #sold,
        inTransitTotal = inTransitTotal,
        inMailTotal = inMailTotal,
        onTheWayTotal = inTransitTotal + inMailTotal,
        expired = expired,
        expiredCount = #expired,
        hasEstimates = hasEstimates,
        unreconciledCount = unreconciledCount,
        lastAHSync = db.lastAHSync or 0,
        lastMailSync = db.lastMailSync or 0,
    }
end

local function RefreshItemCacheEntry(itemID)
    if not itemID then
        return
    end
    local db = ns.GetDB()
    local changed = false
    for _, entry in pairs(db.activeListings) do
        if entry.itemID == itemID then
            local name, link, quality, icon = ns.FetchItemMeta(itemID)
            if name and entry.itemName ~= name then
                entry.itemName = name
                changed = true
            end
            if link and not entry.itemLink then
                entry.itemLink = link
                changed = true
            end
            if quality and entry.quality ~= quality then
                entry.quality = quality
                changed = true
            end
            if icon and not entry.icon then
                entry.icon = icon
                changed = true
            end
        end
    end
    if changed then
        ns.NotifyListeners()
    end
end

function Tracker.Init()
    if hooksInstalled then
        return
    end
    hooksInstalled = true

    if type(hooksecurefunc) == "function" and C_AuctionHouse then
        if type(C_AuctionHouse.PostItem) == "function" then
            hooksecurefunc(C_AuctionHouse, "PostItem", function(itemLoc, duration, quantity)
                RecordDeposit(itemLoc, duration, quantity, false)
            end)
        end
        if type(C_AuctionHouse.PostCommodity) == "function" then
            hooksecurefunc(C_AuctionHouse, "PostCommodity", function(itemLoc, duration, quantity)
                RecordDeposit(itemLoc, duration, quantity, true)
            end)
        end
    end
end

-- Event driver frame (only created inside WoW client where CreateFrame exists)
if type(CreateFrame) == "function" then
    local eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("ADDON_LOADED")
    eventFrame:RegisterEvent("PLAYER_LOGIN")
    eventFrame:RegisterEvent("AUCTION_HOUSE_SHOW")
    eventFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
    eventFrame:RegisterEvent("OWNED_AUCTIONS_UPDATED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_AUCTION_CREATED")
    eventFrame:RegisterEvent("AUCTION_CANCELED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_AUCTIONS_EXPIRED")
    eventFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    eventFrame:RegisterEvent("CHAT_MSG_SYSTEM")
    eventFrame:RegisterEvent("MAIL_SHOW")
    eventFrame:RegisterEvent("MAIL_INBOX_UPDATE")
    eventFrame:RegisterEvent("MAIL_CLOSED")
    eventFrame:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    eventFrame:RegisterEvent("ITEM_KEY_ITEM_INFO_RECEIVED")

    eventFrame:SetScript("OnEvent", function(_, event, arg1, arg2)
        if event == "ADDON_LOADED" then
            if arg1 == addonName then
                ns.InitDB()
                Tracker.Init()
                ns.NotifyListeners()
            end
        elseif event == "PLAYER_LOGIN" then
            ns.InitDB()
            Tracker.Init()
            ns.NotifyListeners()
        elseif event == "AUCTION_HOUSE_SHOW" then
            isAHOpen = true
            C_Timer.After(0.15, function()
                if isAHOpen then
                    Tracker.RequestOwnedAuctions()
                end
            end)
        elseif event == "AUCTION_HOUSE_CLOSED" then
            isAHOpen = false
            pendingOwnedQuery = false
        elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
            if isAHOpen and pendingOwnedQuery then
                Tracker.RequestOwnedAuctions()
            end
        elseif event == "OWNED_AUCTIONS_UPDATED" then
            Tracker.CollectOwnedAuctions()
        elseif event == "AUCTION_HOUSE_AUCTION_CREATED"
            or event == "AUCTION_CANCELED"
            or event == "AUCTION_HOUSE_AUCTIONS_EXPIRED" then
            if isAHOpen then
                C_Timer.After(0.25, function()
                    if isAHOpen then
                        Tracker.RequestOwnedAuctions()
                    end
                end)
            end
        elseif event == "CHAT_MSG_SYSTEM" then
            Tracker.HandleSystemMessage(arg1)
        elseif event == "MAIL_SHOW" then
            isMailOpen = true
            C_Timer.After(0.15, function()
                if isMailOpen then
                    Tracker.ScanMailbox()
                end
            end)
        elseif event == "MAIL_INBOX_UPDATE" then
            if isMailOpen or (MailFrame and MailFrame:IsShown()) then
                Tracker.ScanMailbox()
            end
        elseif event == "MAIL_CLOSED" then
            isMailOpen = false
        elseif event == "ITEM_DATA_LOAD_RESULT" then
            if arg2 then
                RefreshItemCacheEntry(arg1)
            end
        elseif event == "ITEM_KEY_ITEM_INFO_RECEIVED" then
            RefreshItemCacheEntry(arg1)
        end
    end)
end
