local addonName, ns = ...

ns.ADDON_NAME = addonName
ns.VERSION = "0.1.0"
ns.ONE_HOUR_SECONDS = 3600

-- TimeLeft band fallbacks for WoW: Forever (2h / 8h / 24h durations)
ns.TIME_BAND_FALLBACK_SECONDS = {
    [0] = 1800,  -- Short: up to 30m
    [1] = 7200,  -- Medium: up to 2h
    [2] = 28800, -- Long: up to 8h / 12h
    [3] = 86400, -- VeryLong: up to 24h on Forever
}

-- Neutral / Blackwater Auction Houses carry a 15% consignment cut instead of 5%
local NEUTRAL_AH_ZONES = {
    ["Booty Bay"] = true,
    ["The Salty Sailor Tavern"] = true,
    ["Gadgetzan"] = true,
    ["Everlook"] = true,
    ["Ratchet"] = true,
    ["Three Corners"] = true,
}

function ns.IsSecret(value)
    return type(issecretvalue) == "function" and issecretvalue(value)
end

function ns.SafeString(value, fallback)
    if value == nil or ns.IsSecret(value) then
        return fallback
    end
    return tostring(value)
end

function ns.Now()
    if type(GetServerTime) == "function" then
        local t = GetServerTime()
        if t and not ns.IsSecret(t) then
            return t
        end
    end
    return time()
end

-- WoW: Forever uses "First Surname" without meaningful GetRealmName() across shards.
-- Keying account-wide SavedVariables by full name + game mode isolates the current character cleanly.
function ns.GetCharacterKey()
    local first, surname
    if type(UnitFullName) == "function" then
        first, surname = UnitFullName("player")
    elseif type(UnitName) == "function" then
        first, surname = UnitName("player")
    end

    first = ns.SafeString(first, "Unknown")
    surname = ns.SafeString(surname, "")

    local fullName = (surname ~= "") and (first .. " " .. surname) or first
    local modeId = "0"
    if C_GameRules and type(C_GameRules.GetCurrentGameModeRecordID) == "function" then
        local ok, id = pcall(C_GameRules.GetCurrentGameModeRecordID)
        if ok and id and not ns.IsSecret(id) then
            modeId = tostring(id)
        end
    end

    local faction = "Neutral"
    if type(UnitFactionGroup) == "function" then
        local f = UnitFactionGroup("player")
        faction = ns.SafeString(f, "Neutral")
    end

    return fullName .. "|" .. modeId .. "|" .. faction
end

function ns.GetCharacterDisplayName()
    local first, surname
    if type(UnitFullName) == "function" then
        first, surname = UnitFullName("player")
    elseif type(UnitName) == "function" then
        first, surname = UnitName("player")
    end
    first = ns.SafeString(first, "Player")
    surname = ns.SafeString(surname, "")
    return (surname ~= "") and (first .. " " .. surname) or first
end

function ns.GetCurrentAHCut()
    local subzone = type(GetSubZoneText) == "function" and ns.SafeString(GetSubZoneText(), "") or ""
    local zone = type(GetZoneText) == "function" and ns.SafeString(GetZoneText(), "") or ""
    if NEUTRAL_AH_ZONES[subzone] or NEUTRAL_AH_ZONES[zone] then
        return 0.15
    end
    return 0.05
end

local function EnsureCharDefaults(charDB)
    if type(charDB.minimap) ~= "table" then
        charDB.minimap = { angle = 225 }
    elseif type(charDB.minimap.angle) ~= "number" then
        charDB.minimap.angle = 225
    end
    if type(charDB.windowPos) ~= "table" then
        charDB.windowPos = nil
    end
    if type(charDB.activeListings) ~= "table" then
        charDB.activeListings = {}
    end
    if type(charDB.ahSoldPending) ~= "table" then
        charDB.ahSoldPending = {}
    end
    if type(charDB.remoteSales) ~= "table" then
        charDB.remoteSales = {}
    end
    if type(charDB.unreconciledNotices) ~= "table" then
        charDB.unreconciledNotices = {}
    end
    if type(charDB.mailPending) ~= "table" then
        charDB.mailPending = {}
    end
    if type(charDB.mailReady) ~= "table" then
        charDB.mailReady = {}
    end
    if type(charDB.expiredListings) ~= "table" then
        charDB.expiredListings = {}
    end
    if type(charDB.knownDeposits) ~= "table" then
        charDB.knownDeposits = {}
    end
    if type(charDB.lastAHSync) ~= "number" then
        charDB.lastAHSync = 0
    end
    if type(charDB.lastMailSync) ~= "number" then
        charDB.lastMailSync = 0
    end
    return charDB
end

function ns.InitDB()
    if type(PocketListingsDB) ~= "table" then
        PocketListingsDB = {}
    end
    PocketListingsDB.version = 1
    if type(PocketListingsDB.characters) ~= "table" then
        PocketListingsDB.characters = {}
    end

    local key = ns.GetCharacterKey()
    ns.charKey = key
    if type(PocketListingsDB.characters[key]) ~= "table" then
        PocketListingsDB.characters[key] = {}
    end
    ns.db = EnsureCharDefaults(PocketListingsDB.characters[key])
    return ns.db
end

function ns.GetDB()
    if not ns.db then
        return ns.InitDB()
    end
    return ns.db
end

local function FormatThousands(num)
    if type(BreakUpLargeNumbers) == "function" then
        local ok, formatted = pcall(BreakUpLargeNumbers, num)
        if ok and formatted then
            return formatted
        end
    end
    local s = tostring(math.floor(num))
    local left, digits, right = string.match(s, "^([^%d]*%d)(%d*)(.-)$")
    if not left then
        return s
    end
    return left .. string.reverse(string.gsub(string.reverse(digits), "(%d%d%d)", "%1,")) .. right
end

function ns.FormatMoney(copper, useTextures)
    copper = math.floor(tonumber(copper) or 0)
    if copper < 0 then
        copper = 0
    end

    local gold = math.floor(copper / 10000)
    local silver = math.floor((copper % 10000) / 100)
    local cop = copper % 100

    if useTextures == nil then
        useTextures = true
    end

    if useTextures then
        local gIcon = "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:2:0|t"
        local sIcon = "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:2:0|t"
        local cIcon = "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:2:0|t"

        if gold > 0 then
            if cop > 0 then
                return string.format("%s%s %02d%s %02d%s", FormatThousands(gold), gIcon, silver, sIcon, cop, cIcon)
            elseif silver > 0 then
                return string.format("%s%s %02d%s", FormatThousands(gold), gIcon, silver, sIcon)
            else
                return string.format("%s%s", FormatThousands(gold), gIcon)
            end
        elseif silver > 0 then
            if cop > 0 then
                return string.format("%d%s %02d%s", silver, sIcon, cop, cIcon)
            else
                return string.format("%d%s", silver, sIcon)
            end
        else
            return string.format("%d%s", cop, cIcon)
        end
    else
        if gold > 0 then
            return string.format("%sg %02ds %02dc", FormatThousands(gold), silver, cop)
        elseif silver > 0 then
            return string.format("%ds %02dc", silver, cop)
        else
            return string.format("%dc", cop)
        end
    end
end

function ns.FormatDuration(seconds)
    seconds = math.floor(tonumber(seconds) or 0)
    if seconds <= 0 then
        return "0m"
    end
    local hours = math.floor(seconds / 3600)
    local mins = math.floor((seconds % 3600) / 60)
    if hours >= 24 then
        local days = math.floor(hours / 24)
        local remH = hours % 24
        return string.format("%dd %dh", days, remH)
    elseif hours > 0 then
        return string.format("%dh %dm", hours, mins)
    elseif mins > 0 then
        return string.format("%dm", mins)
    else
        return "<1m"
    end
end

function ns.FormatRelativeTime(timestamp, now)
    if not timestamp or timestamp <= 0 then
        return "Never"
    end
    now = now or ns.Now()
    local diff = math.max(0, math.floor(now - timestamp))
    if diff < 60 then
        return "Just now"
    elseif diff < 3600 then
        return string.format("%dm ago", math.floor(diff / 60))
    elseif diff < 86400 then
        return string.format("%dh ago", math.floor(diff / 3600))
    else
        return string.format("%dd ago", math.floor(diff / 86400))
    end
end

function ns.GetQualityColor(quality)
    if C_Item and type(C_Item.GetItemQualityColor) == "function" and quality ~= nil then
        local ok, r, g, b = pcall(C_Item.GetItemQualityColor, quality)
        if ok and r and g and b then
            return r, g, b
        end
    end
    if type(ITEM_QUALITY_COLORS) == "table" and quality ~= nil and ITEM_QUALITY_COLORS[quality] then
        local c = ITEM_QUALITY_COLORS[quality]
        return c.r or 1, c.g or 1, c.b or 1
    end
    return 1, 1, 1
end

function ns.FetchItemMeta(itemID, itemKey)
    local name, link, quality, icon
    if C_AuctionHouse and type(C_AuctionHouse.GetItemKeyInfo) == "function" and itemKey then
        local ok, keyInfo = pcall(C_AuctionHouse.GetItemKeyInfo, itemKey)
        if ok and type(keyInfo) == "table" then
            name = keyInfo.itemName
            quality = keyInfo.quality
            icon = keyInfo.iconFileID
            if keyInfo.battlePetLink then
                link = keyInfo.battlePetLink
            end
        end
    end

    if itemID and C_Item then
        if type(C_Item.GetItemInfo) == "function" then
            local ok, iName, iLink, iQuality, _, _, _, _, _, _, iTexture = pcall(C_Item.GetItemInfo, itemID)
            if ok and iName then
                name = name or iName
                link = link or iLink
                quality = quality or iQuality
                icon = icon or iTexture
            elseif type(C_Item.RequestLoadItemDataByID) == "function" then
                pcall(C_Item.RequestLoadItemDataByID, itemID)
            end
        end
        if not icon and type(C_Item.GetItemIconByID) == "function" then
            local ok, tex = pcall(C_Item.GetItemIconByID, itemID)
            if ok and tex then
                icon = tex
            end
        end
    end

    return name, link, quality, icon
end

function ns.StripItemName(text)
    if type(text) ~= "string" then
        return ""
    end
    -- Replace WoW hyperlink |H...|h[Item Name]|h with Item Name while preserving any trailing " x20" or " (20)"
    text = string.gsub(text, "|H.-|h%[(.-)%]|h", "%1")
    -- Strip any remaining color codes
    text = string.gsub(text, "|c%x%x%x%x%x%x%x%x", "")
    text = string.gsub(text, "|r", "")
    text = string.gsub(text, "^%s+", "")
    text = string.gsub(text, "%s+$", "")
    return text
end

-- Simple callback registry so UI refreshes cleanly when Tracker state changes
ns.listeners = {}

function ns.RegisterUpdateListener(fn)
    if type(fn) == "function" then
        table.insert(ns.listeners, fn)
    end
end

function ns.NotifyListeners()
    for _, fn in ipairs(ns.listeners) do
        pcall(fn)
    end
end
