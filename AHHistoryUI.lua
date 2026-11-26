-- AH History : onglet "Historique" dans la fenêtre de l'hôtel des ventes
-- Liste des objets (par catégorie) à gauche, graphique à droite.

local DAY = 86400
local ROW_H = 22
local MAX_ROWS = 40
local LIST_W = 240
local NONE = "Non classé"

local QCOL = {
    [0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 },
    [4] = { 0.64, 0.21, 0.93 }, [5] = { 1, 0.5, 0 }, [6] = { 0.9, 0.8, 0.5 }, [7] = { 0, 0.8, 1 },
}
local function QRGB(q) local c = QCOL[q] or QCOL[1]; return c[1], c[2], c[3] end
local function FmtGold(c) return string.format("%.4f po", c / 10000) end

local built = false
local panel, tab, listFrame, chart, hover, searchBox
local items, cachedCount = nil, -1
local rowsData, offset, maxOffset = {}, 0, 0
local rowBtns = {}
local linePool, dotPool, labelPool = {}, {}, {}
local usedLines, usedDots, usedLabels = 0, 0, 0
local plotted = {}
local selected, search = nil, ""
local periodBtns = {}

-- Périodes proposées (en secondes ; 0 = tout l'historique)
local PERIODS = {
    { 3600, "1h" }, { 28800, "8h" }, { 86400, "1j" }, { 259200, "3j" },
    { 604800, "7j" }, { 1296000, "15j" }, { 2592000, "30j" }, { 0, "All" },
}
local function ValidPeriod(p)
    for _, d in ipairs(PERIODS) do
        if d[1] == p then return true end
    end
    return false
end

local function UI()
    local db = AHHistoryDB
    db.ui = db.ui or {}
    local ui = db.ui
    -- migration : l'ancien réglage était en jours (ui.days)
    if ui.period == nil and ui.days ~= nil then ui.period = ui.days * DAY end
    if ui.period == 900 then ui.period = 3600 end   -- le filtre 15min n'existe plus
    if not ValidPeriod(ui.period) then ui.period = 30 * DAY end
    ui.closed = ui.closed or {}
    return ui
end

---------------------------------------------------------------------
-- Données
---------------------------------------------------------------------
-- Noms de catégories tels qu'affichés par l'HV (chaînes globales du client,
-- donc dans ta langue). À défaut, on garde le nom de classe d'objet.
local CAT_GLOBALS = {
    [0] = "AUCTION_CATEGORY_CONSUMABLES", [1] = "AUCTION_CATEGORY_CONTAINERS",
    [2] = "AUCTION_CATEGORY_WEAPONS", [3] = "AUCTION_CATEGORY_GEMS", [4] = "AUCTION_CATEGORY_ARMOR",
    [7] = "AUCTION_CATEGORY_TRADE_GOODS", [8] = "AUCTION_CATEGORY_ITEM_ENHANCEMENT",
    [9] = "AUCTION_CATEGORY_RECIPES", [12] = "AUCTION_CATEGORY_QUEST_ITEMS",
    [15] = "AUCTION_CATEGORY_MISCELLANEOUS", [16] = "AUCTION_CATEGORY_GLYPHS",
    [17] = "AUCTION_CATEGORY_BATTLE_PETS", [19] = "AUCTION_CATEGORY_PROFESSION_EQUIPMENT",
}
-- Ordre d'affichage, calqué sur l'HV : Armes, Armure, Conteneurs, Consommables, Artisanat...
local CAT_ORDER = {
    [2] = 1, [4] = 2, [1] = 3, [0] = 4, [3] = 5, [8] = 6, [16] = 7,
    [7] = 8, [6] = 9, [9] = 10, [12] = 11, [15] = 12, [17] = 13, [19] = 14,
}
local function AHCategoryName(cls, fallback)
    local g = cls and CAT_GLOBALS[cls]
    local name = g and _G[g]
    if type(name) == "string" and name ~= "" then return name end
    if fallback and fallback ~= "" then return fallback end
    return NONE
end

local function BuildData()
    local db = AHHistoryDB
    if not db or not db.log then return end
    if items and cachedCount == #db.log then return end
    items = {}
    for _, line in ipairs(db.log) do
        local id, name, ts, mn, md, qty = line:match("^(%d+)|([^|]*)|(%d+)|(%d+)|(%d+)|(%d+)$")
        if id then
            id = tonumber(id)
            local it = items[id]
            if not it then
                it = { id = id, name = name, pts = {}, cat = NONE, catOrder = 99, sub = "", subOrder = 0, q = 1 }
                items[id] = it
            end
            it.name = name
            it.pts[#it.pts + 1] = { t = tonumber(ts), min = tonumber(mn), med = tonumber(md), qty = tonumber(qty) }
        end
    end
    for id, it in pairs(items) do
        table.sort(it.pts, function(a, b) return a.t < b.t end)
        local meta = db.meta and db.meta[id]
        if meta then
            local cls, sub, t, st, q = strsplit("|", meta)
            cls, sub = tonumber(cls), tonumber(sub)
            it.cat = AHCategoryName(cls, t)
            it.catOrder = (cls and CAT_ORDER[cls]) or 50
            it.sub = (st and st ~= "") and st or "Autre"
            it.subOrder = sub or 99
            it.q = tonumber(q) or 1
        end
    end
    cachedCount = #db.log
end

local function BuildRows()
    rowsData = {}
    if not items then return end
    local ui = UI()
    local tree, cats = {}, {}
    for _, it in pairs(items) do
        if search == "" or it.name:lower():find(search, 1, true) then
            local c = tree[it.cat]
            if not c then
                c = { name = it.cat, order = it.catOrder, subs = {}, subList = {}, count = 0 }
                tree[it.cat] = c
                cats[#cats + 1] = c
            end
            local s = c.subs[it.sub]
            if not s then
                s = { name = it.sub, order = it.subOrder, list = {} }
                c.subs[it.sub] = s
                c.subList[#c.subList + 1] = s
            end
            s.list[#s.list + 1] = it
            c.count = c.count + 1
        end
    end
    local function byOrder(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.name < b.name
    end
    table.sort(cats, byOrder)
    for _, c in ipairs(cats) do
        rowsData[#rowsData + 1] = { header = true, level = 1, key = c.name, label = c.name, count = c.count }
        if search ~= "" or not ui.closed[c.name] then
            table.sort(c.subList, byOrder)
            for _, s in ipairs(c.subList) do
                local hasSub = s.name ~= ""
                local open = true
                if hasSub then
                    local key = c.name .. "/" .. s.name
                    rowsData[#rowsData + 1] = { header = true, level = 2, key = key, label = s.name, count = #s.list }
                    open = search ~= "" or not ui.closed[key]
                end
                if open then
                    table.sort(s.list, function(a, b) return a.name:lower() < b.name:lower() end)
                    for _, it in ipairs(s.list) do
                        rowsData[#rowsData + 1] = { item = it, level = hasSub and 3 or 2 }
                    end
                end
            end
        end
    end
end

---------------------------------------------------------------------
-- Liste (panneau latéral)
---------------------------------------------------------------------
local function IconFor(id)
    if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
    if GetItemIcon then return GetItemIcon(id) end
end

local DrawChart

local function UpdateRows()
    local visible = math.min(MAX_ROWS, math.floor(listFrame:GetHeight() / ROW_H))
    if visible < 1 then visible = 1 end
    maxOffset = math.max(0, #rowsData - visible)
    if offset > maxOffset then offset = maxOffset end
    if offset < 0 then offset = 0 end
    for i = 1, MAX_ROWS do
        local b = rowBtns[i]
        local d = rowsData[offset + i]
        if i <= visible and d then
            b.data = d
            if d.header then
                b.icon:Hide()
                b.price:SetText("")
                b.text:ClearAllPoints()
                b.text:SetPoint("LEFT", b, "LEFT", d.level == 1 and 6 or 18, 0)
                b.text:SetPoint("RIGHT", b, "RIGHT", -4, 0)
                local closed = UI().closed[d.key] and search == ""
                b.text:SetText((closed and "+ " or "- ") .. d.label .. " (" .. d.count .. ")")
                if d.level == 1 then
                    b.text:SetTextColor(1, 0.82, 0)
                else
                    b.text:SetTextColor(0.85, 0.85, 0.85)
                end
                b.sel:Hide()
            else
                local it = d.item
                b.icon:ClearAllPoints()
                b.icon:SetPoint("LEFT", b, "LEFT", d.level == 3 and 30 or 18, 0)
                b.icon:SetTexture(IconFor(it.id))
                b.icon:Show()
                local last = it.pts[#it.pts]
                b.price:SetText(last and string.format("%.4f", last.min / 10000) or "")
                b.text:ClearAllPoints()
                b.text:SetPoint("LEFT", b.icon, "RIGHT", 5, 0)
                b.text:SetPoint("RIGHT", b.price, "LEFT", -4, 0)
                b.text:SetText(it.name)
                b.text:SetTextColor(QRGB(it.q))
                b.sel:SetShown(it.id == selected)
            end
            b:Show()
        else
            b.data = nil
            b:Hide()
        end
    end
    -- indicateur de position
    if #rowsData > visible then
        local h = listFrame:GetHeight()
        local th = math.max(16, h * visible / #rowsData)
        local y = (h - th) * (maxOffset > 0 and offset / maxOffset or 0)
        panel.thumb:ClearAllPoints()
        panel.thumb:SetPoint("TOPRIGHT", listFrame, "TOPRIGHT", 0, -y)
        panel.thumb:SetSize(4, th)
        panel.thumb:Show()
    else
        panel.thumb:Hide()
    end
end

local function RebuildList()
    BuildData()
    BuildRows()
    UpdateRows()
end

---------------------------------------------------------------------
-- Graphique
---------------------------------------------------------------------
local function NewLine(x1, y1, x2, y2, thick, r, g, b, a)
    usedLines = usedLines + 1
    local l = linePool[usedLines]
    if not l then
        l = chart:CreateLine(nil, "ARTWORK")
        linePool[usedLines] = l
    end
    l:SetThickness(thick)
    l:SetColorTexture(r, g, b, a)
    l:SetStartPoint("BOTTOMLEFT", chart, x1, y1)
    l:SetEndPoint("BOTTOMLEFT", chart, x2, y2)
    l:Show()
end

local function NewDot(x, y, r, g, b, size)
    usedDots = usedDots + 1
    local d = dotPool[usedDots]
    if not d then
        d = chart:CreateTexture(nil, "OVERLAY")
        dotPool[usedDots] = d
    end
    d:SetColorTexture(r, g, b, 1)
    d:SetSize(size or 5, size or 5)
    d:ClearAllPoints()
    d:SetPoint("CENTER", chart, "BOTTOMLEFT", x, y)
    d:Show()
end

local function NewLabel(text, point, x, y, r, g, b)
    usedLabels = usedLabels + 1
    local f = labelPool[usedLabels]
    if not f then
        f = chart:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        labelPool[usedLabels] = f
    end
    f:SetText(text)
    f:SetTextColor(r or 0.6, g or 0.62, b or 0.66)
    f:ClearAllPoints()
    f:SetPoint(point, chart, "BOTTOMLEFT", x, y)
    f:Show()
end

DrawChart = function()
    if not chart then return end
    for i = 1, #linePool do linePool[i]:Hide() end
    for i = 1, #dotPool do dotPool[i]:Hide() end
    for i = 1, #labelPool do labelPool[i]:Hide() end
    usedLines, usedDots, usedLabels = 0, 0, 0
    plotted = {}
    hover:Hide()

    local ui = UI()
    local it = selected and items and items[selected]
    if not it then
        panel.title:SetText("Sélectionne un objet dans la liste")
        panel.title:SetTextColor(1, 0.82, 0)
        panel.sub:SetText("")
        panel.range:SetText("")
        return
    end
    panel.title:SetText(it.name)
    panel.title:SetTextColor(QRGB(it.q))

    local period = ui.period
    local now = time()
    local since = period > 0 and (now - period) or 0
    local pts = {}
    for _, p in ipairs(it.pts) do
        if p.t >= since then pts[#pts + 1] = p end
    end
    if #pts == 0 then
        panel.sub:SetText("Aucun relevé sur cette période.")
        panel.range:SetText("")
        return
    end
    local first, last = pts[1], pts[#pts]
    local change = first.min > 0 and (last.min - first.min) / first.min * 100 or 0
    local sub = "Actuel " .. FmtGold(last.min)
    sub = sub .. string.format("   %d en vente   %+.1f %%   (%d relevés)", last.qty, change, #pts)
    panel.sub:SetText(sub)

    -- prix de vente le plus bas / le plus haut sur la période sélectionnée
    local lo, hi = last.min, last.min
    for _, p in ipairs(pts) do
        if p.min < lo then lo = p.min end
        if p.min > hi then hi = p.min end
    end
    panel.range:SetText("|cff6fdc8cPlus bas|r " .. FmtGold(lo) .. "    |cffff7a7aPlus haut|r " .. FmtGold(hi))

    local W, H = chart:GetWidth(), chart:GetHeight()
    if W < 80 or H < 80 then return end
    local ML, MB, MT, MR = 70, 26, 10, (ui.qty and 56 or 14)
    local pw, ph = W - ML - MR, H - MB - MT

    -- fenêtre fixe [maintenant - période, maintenant] ; pour "All", de 1er au dernier relevé
    local minT, maxT
    if period > 0 then
        minT, maxT = now - period, now
    else
        minT, maxT = pts[1].t, pts[#pts].t
        if maxT - minT < 3600 then
            minT = minT - 1800
            maxT = maxT + 1800
        end
    end
    local fmtX = "%d/%m"
    if maxT - minT <= DAY then fmtX = "%H:%M" end
    local minY, maxY = math.huge, 0
    for _, p in ipairs(pts) do
        minY = math.min(minY, p.min)
        maxY = math.max(maxY, p.min)
    end
    if maxY == minY then
        minY = minY * 0.9
        maxY = maxY * 1.1 + 1
    end
    local pad = (maxY - minY) * 0.08
    minY = math.max(0, minY - pad)
    maxY = maxY + pad

    -- axe des quantités (à droite, démarre à 0)
    local maxQ = 1
    if ui.qty then
        for _, p in ipairs(pts) do
            if p.qty > maxQ then maxQ = p.qty end
        end
        maxQ = maxQ * 1.08
    end

    local function X(t) return ML + (t - minT) / (maxT - minT) * pw end
    local function Y(v) return MB + (v - minY) / (maxY - minY) * ph end
    local function YQ(v) return MB + v / maxQ * ph end

    -- grille + axes
    for i = 0, 4 do
        local v = minY + (maxY - minY) * i / 4
        local y = Y(v)
        NewLine(ML, y, ML + pw, y, 1, 1, 1, 1, 0.12)
        NewLabel(string.format("%.4f", v / 10000), "RIGHT", ML - 6, y)
    end
    for i = 0, 4 do
        local t = minT + (maxT - minT) * i / 4
        NewLabel(date(fmtX, t), "TOP", X(t), MB - 6)
    end
    if ui.qty then
        for i = 0, 4 do
            local v = maxQ * i / 4
            NewLabel(string.format("%d", math.floor(v + 0.5)), "LEFT", ML + pw + 6, YQ(v), 0.5, 0.62, 0.85)
        end
    end

    -- séries
    local function Series(field, scaleY, r, g, b, thick, dot)
        local px, py
        for _, p in ipairs(pts) do
            local x, y = X(p.t), scaleY(p[field])
            if px then NewLine(px, py, x, y, thick, r, g, b, 1) end
            NewDot(x, y, r, g, b, dot)
            px, py = x, y
        end
    end
    -- la quantité est dessinée en premier, donc derrière la courbe des prix
    if ui.qty then Series("qty", YQ, 0.5, 0.62, 0.85, 1.2, 3) end
    Series("min", Y, 0.96, 0.77, 0.32, 1.6, 5)

    for _, p in ipairs(pts) do
        plotted[#plotted + 1] = { x = X(p.t), y = Y(p.min), p = p }
    end
end

local lastHover
local function OnChartUpdate(self)
    if #plotted == 0 then return end
    local cx = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
    local best, bd
    for _, e in ipairs(plotted) do
        local d = math.abs(e.x - cx)
        if not bd or d < bd then best, bd = e, d end
    end
    if best and bd < 40 then
        if best ~= lastHover then
            lastHover = best
            hover:ClearAllPoints()
            hover:SetPoint("CENTER", self, "BOTTOMLEFT", best.x, best.y)
            hover:Show()
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:ClearLines()
            GameTooltip:AddLine(date("%d/%m/%Y %H:%M", best.p.t), 1, 1, 1)
            GameTooltip:AddDoubleLine("Prix min", FmtGold(best.p.min), 0.8, 0.8, 0.8, 0.96, 0.77, 0.32)
            GameTooltip:AddDoubleLine("En vente", tostring(best.p.qty), 0.8, 0.8, 0.8, 0.5, 0.62, 0.85)
            GameTooltip:Show()
        end
    else
        lastHover = nil
        hover:Hide()
        GameTooltip:Hide()
    end
end

---------------------------------------------------------------------
-- Construction de l'interface
---------------------------------------------------------------------
local function UpdatePeriodButtons()
    local period = UI().period
    for _, b in ipairs(periodBtns) do b:SetEnabled(b.period ~= period) end
end

-- "il y a 3 min", "il y a 2 h"...
local function Ago(s)
    if s < 60 then return "à l'instant" end
    local m = math.floor(s / 60)
    if m < 60 then return "il y a " .. m .. " min" end
    local h = math.floor(m / 60)
    if h < 24 then return "il y a " .. h .. " h" end
    return "il y a " .. math.floor(h / 24) .. " j"
end

-- icône de sablier : on prend la première qui existe dans le client
local HOURGLASS = {
    "Interface\\Icons\\Spell_Holy_BorrowedTime",
    "Interface\\Icons\\Spell_Nature_TimeStop",
    "Interface\\Icons\\INV_Misc_PocketWatch_01",
}
local function PickHourglass()
    for _, path in ipairs(HOURGLASS) do
        if not (C_Texture and C_Texture.GetFileIDFromPath) or C_Texture.GetFileIDFromPath(path) then
            return path
        end
    end
end

local function UpdateStatus()
    if not panel or not panel.status then return end
    local scanning, done, total = false, 0, 0
    if AHHistory_ScanState then scanning, done, total = AHHistory_ScanState() end
    if scanning then
        panel.status:SetText(string.format("Scan en cours… %d/%d", done, total))
        panel.status:SetTextColor(1, 0.82, 0)
        if panel.hourglass then panel.hourglass:Show() end
        if not panel.busyAnim:IsPlaying() then panel.busyAnim:Play() end
        panel.scanBtn:SetText("Arrêter")
    else
        local last = AHHistoryDB and AHHistoryDB.lastScan
        if last and last.t then
            panel.status:SetText("Dernier refresh : " .. Ago(time() - last.t))
        else
            panel.status:SetText("Aucun scan pour l'instant")
        end
        panel.status:SetTextColor(0.55, 0.57, 0.62)
        if panel.hourglass then panel.hourglass:Hide() end
        if panel.busyAnim:IsPlaying() then panel.busyAnim:Stop() end
        panel.scanBtn:SetText("Scanner la liste")
    end
end

-- appelée par AHHistory.lua à chaque changement d'état du scan
function AHHistoryUI_ScanState()
    UpdateStatus()
end

local function Refresh()
    if not panel or not panel:IsShown() then return end
    RebuildList()
    if not selected or not (items and items[selected]) then
        local ui = UI()
        selected = ui.selected
        if not (selected and items and items[selected]) then
            selected = nil
            local best = -1
            for id, it in pairs(items or {}) do
                if #it.pts > best then best, selected = #it.pts, id end
            end
        end
    end
    UpdateRows()
    DrawChart()
end

function AHHistoryUI_Refresh()
    cachedCount = -1
    Refresh()
end

local function BuildUI()
    if built or not AuctionHouseFrame or not AHHistoryDB then return end
    built = true
    local ui = UI()
    selected = ui.selected

    -- panneau principal (recouvre la zone de contenu de l'HV)
    panel = CreateFrame("Frame", "AHHistoryPanel", AuctionHouseFrame)
    panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", 6, -64)
    panel:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -6, 30)
    panel:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 50)
    panel:EnableMouse(true)
    panel:Hide()
    panel.bg = panel:CreateTexture(nil, "BACKGROUND")
    panel.bg:SetAllPoints()
    panel.bg:SetColorTexture(0.06, 0.06, 0.08, 1)

    -- séparateur vertical
    local sep = panel:CreateTexture(nil, "ARTWORK")
    sep:SetColorTexture(1, 1, 1, 0.1)
    sep:SetWidth(1)
    sep:SetPoint("TOPLEFT", panel, "TOPLEFT", LIST_W + 10, -6)
    sep:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", LIST_W + 10, 6)

    -- recherche
    searchBox = CreateFrame("EditBox", nil, panel, "InputBoxTemplate")
    searchBox:SetSize(LIST_W - 14, 20)
    searchBox:SetPoint("TOPLEFT", panel, "TOPLEFT", 16, -10)
    searchBox:SetAutoFocus(false)
    searchBox:SetScript("OnEscapePressed", searchBox.ClearFocus)
    searchBox:SetScript("OnTextChanged", function(self)
        search = (self:GetText() or ""):lower()
        offset = 0
        RebuildList()
    end)
    local hint = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("LEFT", searchBox, "LEFT", 4, 0)
    hint:SetText("Rechercher…")
    searchBox:HookScript("OnEditFocusGained", function() hint:Hide() end)
    searchBox:HookScript("OnEditFocusLost", function(self) hint:SetShown(self:GetText() == "") end)

    -- liste
    listFrame = CreateFrame("Frame", nil, panel)
    listFrame:SetPoint("TOPLEFT", panel, "TOPLEFT", 8, -36)
    listFrame:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 8, 8)
    listFrame:SetWidth(LIST_W)
    listFrame:EnableMouseWheel(true)
    listFrame:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 3
        UpdateRows()
    end)
    listFrame:SetScript("OnSizeChanged", function() if panel:IsShown() then UpdateRows() end end)

    panel.thumb = listFrame:CreateTexture(nil, "OVERLAY")
    panel.thumb:SetColorTexture(1, 1, 1, 0.25)

    for i = 1, MAX_ROWS do
        local b = CreateFrame("Button", nil, listFrame)
        b:SetHeight(ROW_H)
        b:SetPoint("TOPLEFT", listFrame, "TOPLEFT", 0, -(i - 1) * ROW_H)
        b:SetPoint("RIGHT", listFrame, "RIGHT", -6, 0)
        b.sel = b:CreateTexture(nil, "BACKGROUND")
        b.sel:SetAllPoints()
        b.sel:SetColorTexture(1, 0.82, 0, 0.18)
        b.sel:Hide()
        b.hl = b:CreateTexture(nil, "BACKGROUND")
        b.hl:SetAllPoints()
        b.hl:SetColorTexture(1, 1, 1, 0.08)
        b.hl:Hide()
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(18, 18)
        b.icon:SetPoint("LEFT", b, "LEFT", 4, 0)
        b.price = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        b.price:SetPoint("RIGHT", b, "RIGHT", -4, 0)
        b.price:SetJustifyH("RIGHT")
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        b.text:SetJustifyH("LEFT")
        b.text:SetWordWrap(false)
        b:SetScript("OnEnter", function(self) self.hl:Show() end)
        b:SetScript("OnLeave", function(self) self.hl:Hide() end)
        b:SetScript("OnClick", function(self)
            local d = self.data
            if not d then return end
            if d.header then
                local u = UI()
                u.closed[d.key] = (not u.closed[d.key]) or nil
                RebuildList()
            else
                selected = d.item.id
                UI().selected = selected
                UpdateRows()
                DrawChart()
            end
        end)
        b:Hide()
        rowBtns[i] = b
    end

    -- zone droite : titre, infos, contrôles
    local RX = LIST_W + 22
    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.title:SetPoint("TOPLEFT", panel, "TOPLEFT", RX, -12)
    panel.title:SetJustifyH("LEFT")
    panel.sub = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.sub:SetPoint("TOPLEFT", panel.title, "BOTTOMLEFT", 0, -6)
    panel.sub:SetJustifyH("LEFT")

    -- prix le plus bas / le plus haut, à droite du titre
    panel.range = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.range:SetPoint("LEFT", panel.title, "RIGHT", 16, 0)
    panel.range:SetJustifyH("LEFT")

    -- état du scan : sablier + "dernier refresh" (discret, à droite de la 2e ligne)
    panel.busy = CreateFrame("Frame", nil, panel)
    panel.busy:SetSize(240, 18)
    panel.busy:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -38)
    panel.status = panel.busy:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.status:SetPoint("RIGHT", panel.busy, "RIGHT", 0, 0)
    panel.status:SetJustifyH("RIGHT")
    local hg = PickHourglass()
    if hg then
        panel.hourglass = panel.busy:CreateTexture(nil, "OVERLAY")
        panel.hourglass:SetSize(16, 16)
        panel.hourglass:SetTexture(hg)
        panel.hourglass:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        panel.hourglass:SetPoint("RIGHT", panel.status, "LEFT", -5, 0)
        panel.hourglass:Hide()
    end
    -- le sablier (et le texte) pulsent pendant le scan
    panel.busyAnim = panel.busy:CreateAnimationGroup()
    panel.busyAnim:SetLooping("BOUNCE")
    local pulse = panel.busyAnim:CreateAnimation("Alpha")
    pulse:SetFromAlpha(1)
    pulse:SetToAlpha(0.3)
    pulse:SetDuration(0.7)

    local periodFont = {
        normal = _G.GameFontNormalSmall, highlight = _G.GameFontHighlightSmall, disabled = _G.GameFontDisableSmall,
    }
    for i, d in ipairs(PERIODS) do
        local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        b:SetSize(40, 22)
        b:SetPoint("TOPLEFT", panel, "TOPLEFT", RX + (i - 1) * 42, -62)
        b:SetText(d[2])
        if periodFont.normal then b:SetNormalFontObject(periodFont.normal) end
        if periodFont.highlight then b:SetHighlightFontObject(periodFont.highlight) end
        if periodFont.disabled then b:SetDisabledFontObject(periodFont.disabled) end
        b.period = d[1]
        b:SetScript("OnClick", function()
            UI().period = d[1]
            UpdatePeriodButtons()
            DrawChart()
        end)
        periodBtns[i] = b
    end

    local cb = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    cb:SetSize(24, 24)
    cb:SetPoint("LEFT", periodBtns[#periodBtns], "RIGHT", 10, 0)
    cb:SetChecked(ui.qty and true or false)
    cb:SetScript("OnClick", function(self)
        UI().qty = self:GetChecked() and true or false
        DrawChart()
    end)
    local cbText = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cbText:SetPoint("LEFT", cb, "RIGHT", 2, 0)
    cbText:SetText("Quantité")

    local scan = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    scan:SetSize(110, 22)
    scan:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -12, -62)
    scan:SetText("Scanner la liste")
    scan:SetScript("OnClick", function()
        if not (SlashCmdList and SlashCmdList["AHHISTORY"]) then return end
        local scanning = AHHistory_ScanState and AHHistory_ScanState()
        SlashCmdList["AHHISTORY"](scanning and "stop" or "scan")
    end)
    panel.scanBtn = scan

    -- graphique
    chart = CreateFrame("Frame", nil, panel)
    chart:SetPoint("TOPLEFT", panel, "TOPLEFT", RX, -92)
    chart:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -12, 10)
    chart:SetClipsChildren(true)
    chart:EnableMouse(true)
    chart.bg = chart:CreateTexture(nil, "BACKGROUND")
    chart.bg:SetAllPoints()
    chart.bg:SetColorTexture(0.1, 0.11, 0.14, 1)
    hover = chart:CreateTexture(nil, "OVERLAY", nil, 7)
    hover:SetColorTexture(1, 1, 1, 0.9)
    hover:SetSize(9, 9)
    hover:Hide()
    chart:SetScript("OnSizeChanged", function() if panel:IsShown() then DrawChart() end end)
    chart:SetScript("OnEnter", function(self) self:SetScript("OnUpdate", OnChartUpdate) end)
    chart:SetScript("OnLeave", function(self)
        self:SetScript("OnUpdate", nil)
        lastHover = nil
        hover:Hide()
        GameTooltip:Hide()
    end)

    -- Onglet : créé avec LibAHTab (la bibliothèque d'Auctionator pour les onglets
    -- de l'HV). Elle utilise le vrai modèle d'onglet de Blizzard, chaîne les onglets
    -- ajoutés par d'autres addons et évite le "taint". Un repli simple existe au cas
    -- où elle échouerait sur ce client.
    local libOK, libErr = pcall(function()
        local LibAHTab = LibStub("LibAHTab-1-0")
        LibAHTab:CreateTab("AHHistory", panel, "AHH", "AH History - Historique des prix")
        tab = LibAHTab:GetButton("AHHistory")
    end)

    if not libOK or not tab then
        print("|cff33ff99AH History|r : LibAHTab indisponible (" .. tostring(libErr) .. "), onglet simplifié utilisé.")
        tab = CreateFrame("Button", "AHHistoryTab", AuctionHouseFrame)
        tab:SetSize(70, 28)
        tab.bg = tab:CreateTexture(nil, "BACKGROUND")
        tab.bg:SetAllPoints()
        tab.bg:SetColorTexture(0.08, 0.08, 0.1, 0.95)
        tab.text = tab:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        tab.text:SetPoint("CENTER")
        tab.text:SetText("AHH")
        local last = AuctionHouseFrame.Tabs and AuctionHouseFrame.Tabs[#AuctionHouseFrame.Tabs]
        if last then
            tab:SetPoint("TOPLEFT", last, "TOPRIGHT", 3, 0)
        else
            tab:SetPoint("TOPRIGHT", AuctionHouseFrame, "BOTTOMRIGHT", -12, 2)
        end
        tab:SetScript("OnClick", function()
            panel:SetShown(not panel:IsShown())
        end)
        -- un clic sur un autre onglet de l'HV referme notre panneau
        pcall(hooksecurefunc, AuctionHouseFrame, "SetDisplayMode", function()
            if panel:IsShown() then panel:Hide() end
        end)
    end

    -- Anti-chevauchement : si un autre addon (TSM...) a posé son onglet au même
    -- endroit sans passer par LibAHTab, on se décale à droite de cet onglet.
    local function Rect(f)
        local l, b, w, h = f:GetRect()
        if not l then return nil end
        local s = f:GetEffectiveScale()
        return l * s, b * s, (l + w) * s, (b + h) * s
    end

    local function AvoidOverlap()
        for _ = 1, 4 do
            if not tab or not tab:IsVisible() then return end
            local tl, tb, tr, tt = Rect(tab)
            if not tl then return end
            local best, bestRight
            local f = EnumerateFrames()
            while f do
                if f ~= tab and f ~= panel and f ~= tab:GetParent() and f:GetParent() ~= tab
                    and f:IsVisible() and f:GetHeight() < 60 and f:GetWidth() < 250 then
                    local l, b, r, t = Rect(f)
                    if l and (math.min(t, tt) - math.max(b, tb)) > 8 and (math.min(r, tr) - math.max(l, tl)) > 6 then
                        if not bestRight or r > bestRight then best, bestRight = f, r end
                    end
                end
                f = EnumerateFrames(f)
            end
            if not best then return end
            tab:ClearAllPoints()
            tab:SetPoint("TOPLEFT", best, "TOPRIGHT", 3, 0)
        end
    end
    local function SafeAvoid() pcall(AvoidOverlap) end
    -- les autres addons créent leur onglet après nous : on revérifie à l'ouverture
    for _, delay in ipairs({ 1, 3, 6 }) do C_Timer.After(delay, SafeAvoid) end
    AuctionHouseFrame:HookScript("OnShow", function() C_Timer.After(0.5, SafeAvoid) end)

    panel:SetScript("OnShow", function()
        UpdatePeriodButtons()
        UpdateStatus()
        Refresh()
    end)
    local clock = 0
    panel:SetScript("OnUpdate", function(_, dt)
        clock = clock + dt
        if clock >= 1 then
            clock = 0
            UpdateStatus()
        end
    end)
    panel:SetScript("OnHide", function()
        GameTooltip:Hide()
    end)

    UpdatePeriodButtons()
    UpdateStatus()
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 ~= "Blizzard_AuctionHouseUI" then return end
    if built then return end
    -- laisse le temps à l'interface de Blizzard de finir de se construire
    C_Timer.After(0, function()
        local ok, err = pcall(BuildUI)
        if not ok then
            built = false
            print("|cff33ff99AH History|r : erreur lors de la création de l'onglet : " .. tostring(err))
        end
    end)
end)
