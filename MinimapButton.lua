local addonName, ns = ...

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local atan2 = math.atan2 or math.atan

local MINIMAP_SHAPES = {
    ["ROUND"]                 = { true,  true,  true,  true  },
    ["SQUARE"]                = { false, false, false, false },
    ["CORNER-TOPLEFT"]        = { false, false, false, true  },
    ["CORNER-TOPRIGHT"]       = { false, false, true,  false },
    ["CORNER-BOTTOMLEFT"]     = { false, true,  false, false },
    ["CORNER-BOTTOMRIGHT"]    = { true,  false, false, false },
    ["SIDE-LEFT"]             = { false, true,  false, true  },
    ["SIDE-RIGHT"]            = { true,  false, true,  false },
    ["SIDE-TOP"]              = { false, false, true,  true  },
    ["SIDE-BOTTOM"]           = { true,  true,  false, false },
    ["TRICORNER-TOPLEFT"]     = { false, true,  true,  true  },
    ["TRICORNER-TOPRIGHT"]    = { true,  false, true,  true  },
    ["TRICORNER-BOTTOMLEFT"]  = { true,  true,  false, true  },
    ["TRICORNER-BOTTOMRIGHT"] = { true,  true,  true,  false },
}

local function NormalizeAngle(deg)
    local angle = tonumber(deg) or 225
    angle = angle % 360
    if angle < 0 then
        angle = angle + 360
    end
    return angle
end

-- Computes the button center offset (x, y) relative to Minimap CENTER for both
-- circular and square/cornered minimaps.
function ns.ComputeMinimapOffset(angleDeg, width, height, shapeName)
    local angle = math.rad(NormalizeAngle(angleDeg))
    local cos = math.cos(angle)
    local sin = math.sin(angle)

    local w = (type(width) == "number" and width > 0) and width or 140
    local h = (type(height) == "number" and height > 0) and height or 140

    local halfW = (w / 2) + 6
    local halfH = (h / 2) + 6

    local q = 1
    if cos < 0 then
        q = q + 1
    end
    if sin > 0 then
        q = q + 2
    end

    local shapeKey = (type(shapeName) == "string" and MINIMAP_SHAPES[shapeName]) and shapeName or "ROUND"
    local isRound = MINIMAP_SHAPES[shapeKey][q]

    if isRound then
        return cos * halfW, sin * halfH
    end

    local diagW = halfW * 1.41421356237
    local diagH = halfH * 1.41421356237
    local x = math.max(-halfW, math.min(cos * diagW, halfW))
    local y = math.max(-halfH, math.min(sin * diagH, halfH))
    return x, y
end

function MinimapButton.UpdatePosition()
    local btn = MinimapButton.button
    if not btn or not Minimap then
        return
    end

    local db = ns.GetDB()
    local angle = (db.minimap and db.minimap.angle) or 225
    local shape = (type(GetMinimapShape) == "function" and GetMinimapShape()) or "ROUND"
    local w = Minimap.GetWidth and Minimap:GetWidth() or 140
    local h = Minimap.GetHeight and Minimap:GetHeight() or 140
    local x, y = ns.ComputeMinimapOffset(angle, w, h, shape)

    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

function MinimapButton.ResetPosition()
    local db = ns.GetDB()
    db.minimap = db.minimap or {}
    db.minimap.angle = 225
    db.minimap.locked = false
    MinimapButton.UpdatePosition()
end

function MinimapButton.RefreshTooltip(btn)
    btn = btn or MinimapButton.button
    if not btn or not GameTooltip or not GameTooltip.IsOwned or not GameTooltip:IsOwned(btn) then
        return
    end

    local view = ns.Tracker and ns.Tracker.GetSnapshotView and ns.Tracker.GetSnapshotView()
    if not view then
        return
    end

    local db = ns.GetDB()
    local locked = db.minimap and db.minimap.locked

    GameTooltip:ClearLines()
    GameTooltip:AddDoubleLine("PocketListings", ns.GetCharacterDisplayName(), 1, 0.82, 0, 0.75, 0.85, 1)
    GameTooltip:AddLine(" ")

    local listedText = ns.FormatMoney(view.listedTotal)
    GameTooltip:AddDoubleLine(
        string.format("Listed (Gross, %d)", view.listedCount),
        listedText,
        0.9, 0.9, 0.9,
        1, 1, 1
    )

    local wayPrefix = view.hasEstimates and "|cffffd100~|r" or ""
    local wayText = wayPrefix .. ns.FormatMoney(view.onTheWayTotal)
    GameTooltip:AddDoubleLine(
        string.format("Gold on the Way (%d)", view.soldCount),
        wayText,
        0.9, 0.9, 0.9,
        0.35, 1, 0.45
    )

    if view.inTransitTotal > 0 then
        GameTooltip:AddDoubleLine(
            "  Pending Sale Delay",
            (view.hasEstimates and "~" or "") .. ns.FormatMoney(view.inTransitTotal),
            0.7, 0.7, 0.7,
            1, 0.85, 0.4
        )
    end
    if view.inMailTotal > 0 then
        GameTooltip:AddDoubleLine(
            "  Ready in Mailbox",
            ns.FormatMoney(view.inMailTotal),
            0.7, 0.7, 0.7,
            0.35, 1, 0.45
        )
    end
    if view.expiredCount > 0 then
        GameTooltip:AddDoubleLine(
            "Expired Listings",
            tostring(view.expiredCount),
            0.9, 0.45, 0.45,
            1, 0.45, 0.45
        )
    end

    GameTooltip:AddLine(" ")
    local now = ns.Now()
    GameTooltip:AddDoubleLine("AH Synced", ns.FormatRelativeTime(view.lastAHSync, now), 0.65, 0.65, 0.65, 0.85, 0.85, 0.85)
    GameTooltip:AddDoubleLine("Mail Synced", ns.FormatRelativeTime(view.lastMailSync, now), 0.65, 0.65, 0.65, 0.85, 0.85, 0.85)

    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cff00ff00Left-Click:|r Toggle PocketListings window", 0.8, 0.8, 0.8)
    GameTooltip:AddLine(
        string.format("|cff00ff00Right-Click:|r %s minimap button", locked and "Unlock" or "Lock"),
        0.8, 0.8, 0.8
    )
    if not locked then
        GameTooltip:AddLine("|cff00ff00Drag:|r Move around minimap", 0.8, 0.8, 0.8)
    end
    GameTooltip:Show()
end

local function CreateButton()
    if MinimapButton.button or type(CreateFrame) ~= "function" or not Minimap then
        return MinimapButton.button
    end

    local btn = CreateFrame("Button", "PocketListingsMinimapButton", Minimap)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:EnableMouse(true)
    btn:SetMovable(true)
    btn:SetClampedToScreen(true)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")

    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(24, 24)
    bg:SetPoint("CENTER", 0, 0)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetVertexColor(0, 0, 0, 0.65)

    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(18, 18)
    icon:SetPoint("CENTER", 0, 0)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02")
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    if icon.SetMask then
        icon:SetMask("Interface\\CharacterFrame\\TempPortraitAlphaMask")
    end
    btn.icon = icon

    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetPoint("TOPLEFT", 0, 0)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local function OnDragUpdate()
        if not Minimap or type(GetCursorPosition) ~= "function" then
            return
        end
        local mx, my = Minimap:GetCenter()
        local cx, cy = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale()
        if not mx or not my or not scale or scale == 0 then
            return
        end
        cx = cx / scale
        cy = cy / scale
        local angle = math.deg(atan2(cy - my, cx - mx))
        local db = ns.GetDB()
        db.minimap = db.minimap or {}
        db.minimap.angle = NormalizeAngle(angle)
        MinimapButton.UpdatePosition()
    end

    btn:SetScript("OnMouseDown", function(self, mouseButton)
        if mouseButton == "LeftButton" then
            icon:SetPoint("CENTER", 1, -1)
        end
    end)

    btn:SetScript("OnMouseUp", function()
        icon:SetPoint("CENTER", 0, 0)
    end)

    btn:SetScript("OnDragStart", function(self)
        local db = ns.GetDB()
        if db.minimap and db.minimap.locked then
            return
        end
        self.isDragging = true
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
        self:SetScript("OnUpdate", OnDragUpdate)
    end)

    btn:SetScript("OnDragStop", function(self)
        self.isDragging = nil
        self:SetScript("OnUpdate", nil)
        icon:SetPoint("CENTER", 0, 0)
        MinimapButton.UpdatePosition()
    end)

    btn:SetScript("OnClick", function(self, mouseButton)
        if mouseButton == "RightButton" then
            if type(IsShiftKeyDown) == "function" and IsShiftKeyDown() then
                MinimapButton.ResetPosition()
                print("|cff00d1ffPocketListings:|r Minimap button position reset.")
            else
                local db = ns.GetDB()
                db.minimap = db.minimap or {}
                db.minimap.locked = not db.minimap.locked
                print(string.format("|cff00d1ffPocketListings:|r Minimap button %s.", db.minimap.locked and "locked" or "unlocked"))
            end
            MinimapButton.RefreshTooltip(self)
            return
        end

        if ns.ToggleWindow then
            ns.ToggleWindow()
        end
    end)

    btn:SetScript("OnEnter", function(self)
        if self.isDragging or not GameTooltip then
            return
        end
        local anchor = "ANCHOR_LEFT"
        local cx = self:GetCenter()
        if cx and UIParent and UIParent.GetWidth and cx < (UIParent:GetWidth() * 0.35) then
            anchor = "ANCHOR_RIGHT"
        end
        GameTooltip:SetOwner(self, anchor)
        MinimapButton.RefreshTooltip(self)
    end)

    btn:SetScript("OnLeave", function()
        if GameTooltip and GameTooltip.Hide then
            GameTooltip:Hide()
        end
    end)

    MinimapButton.button = btn
    MinimapButton.UpdatePosition()
    return btn
end

function MinimapButton.Init()
    CreateButton()
    MinimapButton.UpdatePosition()
end

if type(CreateFrame) == "function" then
    local hookFrame = CreateFrame("Frame")
    hookFrame:RegisterEvent("PLAYER_LOGIN")
    hookFrame:RegisterEvent("UI_SCALE_CHANGED")
    hookFrame:RegisterEvent("DISPLAY_SIZE_CHANGED")
    hookFrame:SetScript("OnEvent", function(_, event)
        if event == "PLAYER_LOGIN" then
            ns.InitDB()
            MinimapButton.Init()
        else
            MinimapButton.UpdatePosition()
        end
    end)

    ns.RegisterUpdateListener(function()
        MinimapButton.RefreshTooltip()
    end)
end

-- Addon Compartment button handler (WoW 10.1+ / Forever 16001)
function PocketListings_OnCompartmentClick(_, mouseButton)
    if mouseButton == "RightButton" and type(IsShiftKeyDown) == "function" and IsShiftKeyDown() then
        MinimapButton.ResetPosition()
        return
    end
    if ns.ToggleWindow then
        ns.ToggleWindow()
    end
end
