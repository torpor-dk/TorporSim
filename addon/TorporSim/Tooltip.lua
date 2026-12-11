-- Tooltip.lua: the one TorporSim block on item tooltips (hooked by Market.lua's addTip): gold "TorporSim" header, then
-- where it drops (guild data: instance + boss + drop %, or observed drops), our AH scan, TSM market/historical, vendor price.
-- Shift adds Market's extra lines. Own data only (TorporSim_Guild, our scans, GetItemInfo).
local _, ns = ...
local TT = {}
ns.Tooltip = TT

local GOLD, GREY = "|cffF0B938", "|cff9AA0AD"
local function opt(k) local S = ns.Settings; if S and S.Get then return S.Get(k) end; return true end
local function pct(p)
    p = tonumber(p) or 0
    if p >= 10 then return string.format("%d%%", math.floor(p + 0.5)) end
    return (string.format("%.1f", p):gsub("%.0$", "")) .. "%"
end
local function guildData()
    local GD = ns.GD
    if not (GD and GD.Data) then return nil end
    local ok, d = pcall(GD.Data)
    return ok and type(d) == "table" and d or nil
end

-- item id -> {{inst, lv, boss, p}} over d.inst; built once per guild data table (a reload gives a new table)
local index, indexOf
function TT.Sources(id, d)
    d = d or guildData()
    if not d then return nil end
    if indexOf ~= d then
        index, indexOf = {}, d
        for _, i in ipairs(d.inst or {}) do
            for _, b in ipairs(i.b or {}) do
                for _, l in ipairs(b.l or {}) do
                    if l.id then
                        local t = index[l.id] or {}
                        index[l.id] = t
                        t[#t + 1] = { inst = i.n, lv = i.lv, boss = b.n, p = l.p }
                    end
                end
            end
        end
    end
    return index[tonumber(id)]
end

local function vendor(id)
    local sell = tonumber((select(11, ns.Compat.ItemInfo(id))))
    return sell and sell > 0 and sell or nil
end

-- lines of the block, header first; {} when we know nothing about the item. Max 7 lines without shift.
function TT.Block(id, shift)
    id = tonumber(id)
    local out = {}
    if not id then return out end
    local M = ns.Market
    if opt("guildDrops") then
        local src = TT.Sources(id)
        if src and src[1] then
            local s = src[1]
            out[#out + 1] = "Dungeon: " .. tostring(s.inst) .. (s.lv and (" (" .. s.lv .. ")") or "")
            out[#out + 1] = "Boss: " .. tostring(s.boss) .. (s.p and ("  " .. pct(s.p)) or "")
            if src[2] then
                local t = src[2]
                out[#out + 1] = "Also: " .. tostring(t.inst) .. " - " .. tostring(t.boss) .. (#src > 2 and string.format("  +%d more", #src - 2) or "")
            end
        else
            local GD = ns.GD
            local line = GD and GD.DropLine and GD.DropLine(id)
            if line then out[#out + 1] = line end
        end
    end
    local st = M and M.Stats(M.Series(id))
    -- both auction houses scanned (faction + neutral): their newest market values side by side
    local A = ns.AH
    local fac, neu = A and A.Latest and A.Mine and A.Latest(A.Mine()), A and A.Latest and A.Latest("Neutral")
    local function lastOf(x)
        local h = type(x) == "table" and type(x.hist) == "table" and x.hist[id]
        local p = type(h) == "table" and h[#h]
        return type(p) == "table" and (tonumber(p[5]) or tonumber(p[3])) or nil
    end
    local a, n = lastOf(fac), lastOf(neu)
    if M and a and n then out[#out + 1] = string.format("Market (%s): %s · (Neutral): %s", tostring(fac.ah or fac.faction), M.Coin(a), M.Coin(n))
    elseif st then out[#out + 1] = "Market (our scan): " .. M.Coin(st.last) .. (M.Trend(st.change7) and ("  " .. M.Trend(st.change7)) or "") end
    local tsm = M and M.TSM(id)
    if tsm and (tsm.market or tsm.historical) then
        local p = {}
        if tsm.market then p[#p + 1] = "TSM market " .. M.Coin(tsm.market) end
        if tsm.historical then p[#p + 1] = "historical " .. M.Coin(tsm.historical) end
        out[#out + 1] = table.concat(p, " · ")
    end
    local v = vendor(id)
    if v and M then out[#out + 1] = "Vendor: " .. M.Coin(v) end
    if shift and M then
        local extra = M.TipLines(id, true)
        for i = 2, #extra do out[#out + 1] = extra[i] end -- [1] is the market line already shown
    end
    if #out == 0 then return out end
    for i, l in ipairs(out) do out[i] = GREY .. l .. "|r" end
    table.insert(out, 1, GOLD .. "TorporSim|r")
    return out
end
