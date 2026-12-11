-- TorporSim: a short golden burst (owner art levelup_burst.tga) with the new level in the centre on PLAYER_LEVEL_UP.
-- Scale + fade over ~1.5 s through an AnimationGroup (no OnUpdate); reduce motion = shown still, hidden by a timer. Setting "levelBurst" (default on).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local LU = {}
ns.LevelUp = LU
LU.SECS = 1.5

function LU.Enabled()
    local S = ns.Settings
    return not (S and S.Get) or S.Get("levelBurst") ~= false
end

local frame
local function build()
    local T = ns.Theme
    if frame or not (T and _G.CreateFrame and _G.UIParent) then return frame end
    local f = _G.CreateFrame("Frame", nil, _G.UIParent)
    f:SetSize(256, 256); f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 120); f:SetFrameStrata("FULLSCREEN_DIALOG"); f:EnableMouse(false)
    f.art = f:CreateTexture(nil, "BACKGROUND"); f.art:SetAllPoints(); f.art:SetTexture(T.MEDIA .. "levelup_burst.tga")
    f.num = T.Heading(f, "", 44); f.num:SetPoint("CENTER"); f.num:SetJustifyH("CENTER")
    if f.CreateAnimationGroup then
        local ag = f:CreateAnimationGroup()
        local sc = ag:CreateAnimation("Scale"); sc:SetDuration(LU.SECS); sc:SetOrder(1)
        if sc.SetScaleFrom then sc:SetScaleFrom(0.6, 0.6); sc:SetScaleTo(1.2, 1.2) elseif sc.SetScale then sc:SetScale(2, 2) end
        local al = ag:CreateAnimation("Alpha"); al:SetFromAlpha(1); al:SetToAlpha(0); al:SetDuration(LU.SECS); al:SetOrder(1)
        ag:SetScript("OnFinished", function() f:Hide() end)
        f.ag = ag
    end
    frame = f
    return f
end

-- -> true when the burst was shown
function LU.OnLevel(level)
    if not LU.Enabled() then return false end
    local f = build()
    if not f then return false end
    f.gen = (f.gen or 0) + 1
    local gen = f.gen
    f.num:SetText(tostring(tonumber(level) or ""))
    f:SetAlpha(1); f:Show()
    local reduce = ns.Settings and ns.Settings.Get and ns.Settings.Get("reduceMotion")
    if f.ag then f.ag:Stop() end
    if f.ag and not reduce then f.ag:Play()
    elseif _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(LU.SECS, function() if f.gen == gen then f:Hide() end end) end
    return true
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("PLAYER_LEVEL_UP")
        f:SetScript("OnEvent", function(_, _, lv) pcall(LU.OnLevel, lv) end)
        LU.frame = f
    end)
end
return LU
