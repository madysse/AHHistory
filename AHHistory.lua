-- AH History : historique des prix de l'hôtel des ventes (scan manuel)
-- Commandes : /ahh add [lien] | remove [lien] | list | scan | stop | compact | keep <jours>
-- Le scan est silencieux : l'état (sablier, progression, "dernier refresh")
-- s'affiche dans l'onglet AHH de l'hôtel des ventes.

local PREFIX = "|cff33ff99AH History|r : "
local function Print(msg) print(PREFIX .. msg) end

local ITEM_TIMEOUT = 5      -- secondes sans réponse avant de passer à l'objet suivant
local TICK = 0.1            -- fréquence de la boucle de scan (secondes)

local db
local queue, scanning = {}, false
local currentID, sentAt = nil, 0
local total, done, failed = 0, 0, 0

local f = CreateFrame("Frame")

local function ItemName(id)
    local name
    if C_Item and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(id) end
    if not name and GetItemInfo then name = GetItemInfo(id) end
    return name
end

-- retire les caractères qui casseraient le format du fichier
local function Clean(s) return (tostring(s):gsub('[|"\\]', "")) end

-- Catégorie de l'objet (classe d'objet, telle que nommée par le client)
-- stockée dans db.meta[id] = "classID|subClassID|Type|SousType|qualité"
local function UpdateMeta(id)
    if db.meta[id] then return end
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not getInfo then return end
    local _, _, quality, _, _, typeName, subTypeName, _, _, _, _, classID, subClassID = getInfo(id)
    if typeName then
        db.meta[id] = string.format("%d|%d|%s|%s|%d",
            classID or 0, subClassID or 0, Clean(typeName), Clean(subTypeName or ""), quality or 1)
    end
end

local function RequestItemData(id)
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
end

---------------------------------------------------------------------
-- Interface avec l'onglet (AHHistoryUI.lua)
---------------------------------------------------------------------
local function Notify()
    if AHHistoryUI_ScanState then AHHistoryUI_ScanState() end
end

-- renvoie : scan en cours ?, objets traités, objets à traiter au total
function AHHistory_ScanState()
    return scanning, done, total
end

---------------------------------------------------------------------
-- Enregistrement d'un relevé
---------------------------------------------------------------------
local function Record(id, rows)
    UpdateMeta(id)
    local name = ItemName(id) or db.names[id] or ("item" .. id)
    db.names[id] = name
    if #rows == 0 then return end   -- aucune offre : rien à enregistrer
    table.sort(rows, function(a, b) return a[1] < b[1] end)
    local totalQty = 0
    for _, r in ipairs(rows) do totalQty = totalQty + r[2] end
    local half, acc, median = totalQty / 2, 0, rows[1][1]
    for _, r in ipairs(rows) do
        acc = acc + r[2]
        if acc >= half then
            median = r[1]
            break
        end
    end
    local now = time()
    table.insert(db.log, string.format("%d|%s|%d|%d|%d|%d", id, Clean(name), now, rows[1][1], median, totalQty))
    db.lastScan = { t = now }   -- heure du dernier relevé (affichée dans l'onglet)
end

---------------------------------------------------------------------
-- Moteur de scan
---------------------------------------------------------------------
local driver = CreateFrame("Frame")
driver:Hide()

local function Finish()
    scanning = false
    currentID = nil
    driver:Hide()
    db.lastScan = { t = time(), n = total, failed = failed }
    Notify()
    if AHHistoryUI_Refresh then AHHistoryUI_Refresh() end
end

local function Abort()
    scanning, queue, currentID = false, {}, nil
    driver:Hide()
    Notify()
    if AHHistoryUI_Refresh then AHHistoryUI_Refresh() end
end

-- envoie la requête suivante dès que le système de requêtes le permet
local function SendNext()
    if not scanning or currentID then return end
    if #queue == 0 then
        Finish()
        return
    end
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
    currentID = table.remove(queue, 1)
    sentAt = GetTime()
    C_AuctionHouse.SendSearchQuery(C_AuctionHouse.MakeItemKey(currentID), {}, true)
end

local function ItemDone(ok)
    currentID = nil
    done = done + 1
    if not ok then failed = failed + 1 end
    Notify()
    SendNext()   -- sans attendre : si le système n'est pas prêt, la boucle réessaie dans 0,1 s
end

local acc = 0
driver:SetScript("OnUpdate", function(_, dt)
    acc = acc + dt
    if acc < TICK then return end
    acc = 0
    if not scanning then
        driver:Hide()
        return
    end
    if currentID then
        if GetTime() - sentAt > ITEM_TIMEOUT then
            ItemDone(false)     -- pas de réponse : on passe au suivant, sans message
        end
        return
    end
    SendNext()
end)

local function StartScan()
    if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) then
        Print("Ouvre d'abord l'hôtel des ventes.")
        return
    end
    if scanning then return end
    if #db.watch == 0 then
        Print("Liste vide. Ajoute des objets avec /ahh add [lien de l'objet].")
        return
    end
    queue = {}
    for _, id in ipairs(db.watch) do
        queue[#queue + 1] = id
        if not db.meta[id] then RequestItemData(id) end
    end
    total, done, failed = #queue, 0, 0
    currentID = nil
    scanning = true
    driver:Show()
    Notify()
    SendNext()
end

local function OnCommodity(itemID)
    if not scanning or itemID ~= currentID then return end
    local rows = {}
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
        local info = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
        if info and info.unitPrice then rows[#rows + 1] = { info.unitPrice, info.quantity or 1 } end
    end
    Record(itemID, rows)
    ItemDone(true)
end

local function OnItem(itemKey)
    if not scanning or not itemKey or itemKey.itemID ~= currentID then return end
    local rows = {}
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
        local info = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
        if info and info.buyoutAmount then rows[#rows + 1] = { info.buyoutAmount, info.quantity or 1 } end
    end
    Record(itemKey.itemID, rows)
    ItemDone(true)
end

---------------------------------------------------------------------
-- Compaction : au-delà de db.keepDays jours, on ne garde qu'un relevé par jour
-- et par objet (moyenne du min, de la médiane et de la quantité).
---------------------------------------------------------------------
local DAY = 86400
local DEFAULT_KEEP = 30

local function Round(x) return math.floor(x + 0.5) end

local function Compact(silent)
    local keep = db.keepDays or DEFAULT_KEEP
    local limit = time() - keep * DAY
    local out, groups = {}, {}
    local before = #db.log

    for _, line in ipairs(db.log) do
        local id, name, ts, mn, md, qty = line:match("^(%d+)|([^|]*)|(%d+)|(%d+)|(%d+)|(%d+)$")
        ts = tonumber(ts)
        if not id or ts >= limit then
            out[#out + 1] = line
        else
            local key = id .. ":" .. math.floor(ts / DAY)
            local g = groups[key]
            if not g then
                g = { id = id, name = name, ts = ts, min = 0, med = 0, qty = 0, n = 0 }
                groups[key] = g
                out[#out + 1] = g
            end
            g.min = g.min + tonumber(mn)
            g.med = g.med + tonumber(md)
            g.qty = g.qty + tonumber(qty)
            g.n = g.n + 1
        end
    end

    local result = {}
    for _, e in ipairs(out) do
        if type(e) == "table" then
            result[#result + 1] = string.format("%s|%s|%d|%d|%d|%d",
                e.id, e.name, e.ts, Round(e.min / e.n), Round(e.med / e.n), Round(e.qty / e.n))
        else
            result[#result + 1] = e
        end
    end
    db.log = result

    local removed = before - #result
    if removed > 0 then
        Print(string.format("Compaction : %d relevés fusionnés (%d restants, relevés détaillés gardés %d jours).", removed, #result, keep))
    elseif not silent then
        Print("Rien à compacter.")
    end
end

f:RegisterEvent("ADDON_LOADED")
f:RegisterEvent("AUCTION_HOUSE_CLOSED")
f:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
f:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
f:RegisterEvent("ITEM_SEARCH_RESULTS_UPDATED")

f:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 ~= "AHHistory" then return end
        AHHistoryDB = AHHistoryDB or {}
        db = AHHistoryDB
        db.watch = db.watch or {}
        db.names = db.names or {}
        db.log = db.log or {}
        db.meta = db.meta or {}
        db.keepDays = db.keepDays or DEFAULT_KEEP
        Compact(true)
        return
    end
    if not db then return end
    if event == "AUCTION_HOUSE_CLOSED" then
        if scanning then Abort() end
    elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
        SendNext()
    elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then
        OnCommodity(arg1)
    elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then
        OnItem(arg1)
    end
end)

local function ParseID(s)
    return tonumber(s:match("item:(%d+)")) or tonumber(s)
end

SLASH_AHHISTORY1 = "/ahh"
SlashCmdList["AHHISTORY"] = function(msg)
    if not db then return end
    local cmd, rest = msg:match("^(%S*)%s*(.-)$")
    cmd = (cmd or ""):lower()

    if cmd == "add" then
        local id = ParseID(rest)
        if not id then Print("Usage : /ahh add [lien de l'objet] ou /ahh add <itemID>") return end
        for _, v in ipairs(db.watch) do
            if v == id then Print("Déjà dans la liste.") return end
        end
        table.insert(db.watch, id)
        RequestItemData(id)
        UpdateMeta(id)
        db.names[id] = ItemName(id) or db.names[id]
        Print("Ajouté : " .. (db.names[id] or ("item " .. id)))
    elseif cmd == "remove" then
        local id = ParseID(rest)
        for i, v in ipairs(db.watch) do
            if v == id then
                table.remove(db.watch, i)
                Print("Retiré : " .. (db.names[id] or id))
                return
            end
        end
        Print("Objet introuvable dans la liste.")
    elseif cmd == "list" then
        if #db.watch == 0 then Print("Liste vide.") return end
        for _, id in ipairs(db.watch) do
            Print(string.format("%d : %s", id, db.names[id] or "?"))
        end
        Print(#db.log .. " relevés enregistrés.")
    elseif cmd == "scan" then
        StartScan()
    elseif cmd == "stop" then
        if scanning then Abort() end
    elseif cmd == "compact" then
        Compact(false)
    elseif cmd == "keep" then
        local d = tonumber(rest)
        if not d or d < 1 then
            Print(string.format("Relevés détaillés gardés %d jours. Usage : /ahh keep <jours>", db.keepDays or DEFAULT_KEEP))
            return
        end
        db.keepDays = math.floor(d)
        Print(string.format("Relevés détaillés gardés %d jours (appliqué à la prochaine compaction).", db.keepDays))
    else
        Print("Commandes : /ahh add [lien] | remove [lien] | list | scan | stop | compact | keep <jours>")
    end
end
