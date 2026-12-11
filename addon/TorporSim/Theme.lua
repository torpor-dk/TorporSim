-- TorporSim theme: the aggro.torpor.dk guild-hub look (site/guild/theme.css) in one place: colours, fonts, text helpers and the
-- small factories every tab uses (panel, heading, section header, button, progress bar, accent edge). Dark flat panels, crimson
-- for what is active, gold for headings and numbers. The look (left page list with live counts) is inspired by WarlordsForever;
-- no code or assets from it. Headings use Cinzel (SIL OFL 1.1, Fonts/OFL.txt); body text stays in the game's default font.
-- Loaded first (after Json): pure helpers work without CreateFrame, so tests can load this file alone.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local T = {}
ns.Theme = T

local function rgb(hex) return { tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255, hex = hex } end
-- site tokens: --bg --card --card2 --line --fg --mut --gold --aggro
T.C = { bg = rgb("0D0E12"), panel = rgb("181A20"), panel2 = rgb("20232B"), border = rgb("3A2E20"), text = rgb("E2E4E9"),
    muted = rgb("9AA0AD"), gold = rgb("F0B938"), red = rgb("D92B2B"), green = rgb("4CC26A"), white = rgb("FFFFFF") }
T.FONT_HEAD = "Interface\\AddOns\\TorporSim\\Fonts\\Cinzel-Bold.ttf"
T.WHITE8 = "Interface\\Buttons\\WHITE8X8"

---------------------------------------------------------------- pure text helpers
-- UTF-8 punctuation the default game fonts do not draw (they render as boxes) -> ASCII; any other character above U+00FF is
-- dropped. Latin-1 letters and the middle dot stay: the fonts have them.
local MAP = { ["\226\128\147"] = "-", ["\226\128\148"] = "-", ["\226\128\152"] = "'", ["\226\128\153"] = "'",
    ["\226\128\156"] = '"', ["\226\128\157"] = '"', ["\226\128\166"] = "...", ["\226\134\146"] = ">", ["\226\134\144"] = "<",
    ["\226\128\162"] = "*", ["\194\160"] = " " }
function T.Plain(s)
    if type(s) ~= "string" then return s end
    if not s:find("[\196-\244]") and not s:find("\194\160", 1, true) then return s end
    s = s:gsub("[\192-\244][\128-\191]*", function(c)
        if MAP[c] then return MAP[c] end
        local b = c:byte(1)
        if b == 194 or b == 195 then return c end -- U+0080..U+00FF
        return ""
    end)
    return s
end
ns.Plain = T.Plain

-- true when every character of s is ASCII or a 2-byte UTF-8 sequence for U+0080..U+00FF (what the fonts draw)
function T.IsLatin1(s)
    if type(s) ~= "string" then return true end
    local i, n = 1, #s
    while i <= n do
        local b = s:byte(i)
        if b < 128 then i = i + 1
        elseif (b == 194 or b == 195) and i < n and s:byte(i + 1) >= 128 and s:byte(i + 1) < 192 then i = i + 2
        else return false end
    end
    return true
end

-- number of characters (UTF-8 aware) and "first n characters ..." when longer
local function chars(s) local t = {} for c in s:gmatch("[%z\1-\127\192-\247][\128-\191]*") do t[#t + 1] = c end return t end
function T.Fit(s, n)
    if type(s) ~= "string" or not n or n < 1 then return s or "" end
    local c = chars(s)
    if #c <= n then return s end
    if n <= 3 then return table.concat(c, "", 1, n) end
    return (table.concat(c, "", 1, n - 3):gsub("%s+$", "")) .. "..."
end

-- greedy word wrap into lines of at most n characters (a longer word gets its own line, cut by T.Fit)
function T.Wrap(s, n)
    local out, line = {}, ""
    for word in tostring(s or ""):gmatch("%S+") do
        if line == "" then line = word
        elseif #chars(line) + 1 + #chars(word) <= n then line = line .. " " .. word
        else out[#out + 1] = T.Fit(line, n); line = word end
    end
    if line ~= "" then out[#out + 1] = T.Fit(line, n) end
    return out
end

-- "|cffRRGGBBtext|r" in a theme colour (c: a T.C entry or its name)
function T.Hex(c, text)
    c = type(c) == "string" and T.C[c] or c
    return "|cff" .. c.hex .. tostring(text) .. "|r"
end

-- class colour {r, g, b} for an English class token or name ("SHAMAN", "shaman", "Shaman"); white when unknown
local CLASS = { WARRIOR = "C69B6D", PALADIN = "F48CBA", HUNTER = "AAD372", ROGUE = "FFF468", PRIEST = "FFFFFF", SHAMAN = "0070DD",
    MAGE = "3FC7EB", WARLOCK = "8788EE", DRUID = "FF7C0A" }
function T.ClassColor(cls)
    local k = type(cls) == "string" and cls:upper() or ""
    local rc = _G.RAID_CLASS_COLORS and _G.RAID_CLASS_COLORS[k]
    if type(rc) == "table" and rc.r then
        return { rc.r, rc.g, rc.b, hex = string.format("%02X%02X%02X", rc.r * 255 + 0.5, rc.g * 255 + 0.5, rc.b * 255 + 0.5) }
    end
    return rgb(CLASS[k] or "FFFFFF")
end

---------------------------------------------------------------- frame factories (need CreateFrame)
local function color(fs, c) c = type(c) == "string" and T.C[c] or c or T.C.text; fs:SetTextColor(c[1], c[2], c[3]) end
T.SetColor = color

-- a page render that never runs inside itself. The game can fire OnSizeChanged while a render reads a size (a card's GetWidth):
-- the hook's render then ran mid-render, both drew from the same pools, and the outer one's frames at the old width stayed as a
-- second copy of every card (columns 2-3 shifted). A call during the render now reruns it at the end with the last args.
function T.Serial(fn)
    local busy, again
    return function(...)
        if busy then again = { n = select("#", ...), ... }; return end
        busy = true
        local args, ok, err, runs = { n = select("#", ...), ... }, true, nil, 0
        repeat -- ponytail: at most 3 runs per call, a render that always resizes its pane stops there
            again, runs = nil, runs + 1
            ok, err = pcall(fn, unpack(args, 1, args.n))
            args = again or args
        until not (ok and again) or runs >= 3
        busy = false
        if not ok then error(err, 0) end
        return err
    end
end

-- flat backdrop: 1 px edge. The frame must inherit "BackdropTemplate" (or be a pre-9.0 frame with SetBackdrop).
function T.Backdrop(f, bg, edge)
    if not (f and f.SetBackdrop) then return f end
    f:SetBackdrop({ bgFile = T.WHITE8, edgeFile = T.WHITE8, edgeSize = 1 })
    bg, edge = bg or T.C.panel, edge or T.C.border
    f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
    f:SetBackdropBorderColor(edge[1], edge[2], edge[3], 1)
    return f
end

function T.Panel(parent, bg, edge, kind)
    local f = CreateFrame(kind or "Frame", nil, parent, "BackdropTemplate")
    return T.Backdrop(f, bg, edge)
end

-- a solid texture (lines, accent edges, bar fills)
function T.Fill(parent, c, layer)
    local t = parent:CreateTexture(nil, layer or "ARTWORK")
    t:SetTexture(T.WHITE8)
    c = type(c) == "string" and T.C[c] or c
    t:SetVertexColor(c[1], c[2], c[3], c[4] or 1)
    return t
end

-- Cinzel heading in gold; falls back to the game font when the TTF cannot load
function T.Heading(parent, text, size)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    local ok, set = pcall(fs.SetFont, fs, T.FONT_HEAD, size or 14, "")
    if not ok or set == false then fs:SetFontObject("GameFontNormalLarge") end
    color(fs, T.C.gold)
    fs:SetJustifyH("LEFT")
    if text then fs:SetText(text) end
    return fs
end

-- body text: small (default) or normal size, theme text colour or `c`
function T.Text(parent, text, c, big)
    local fs = parent:CreateFontString(nil, "OVERLAY", big and "GameFontHighlight" or "GameFontHighlightSmall")
    color(fs, c)
    fs:SetJustifyH("LEFT")
    if text then fs:SetText(text) end
    return fs
end

-- small section header: Cinzel gold label with a thin border-coloured rule to the right edge of `parent`
function T.Section(parent, text, x, y)
    local h = T.Heading(parent, text, 11)
    h:SetPoint("TOPLEFT", x or 0, y or 0)
    local line = T.Fill(parent, T.C.border)
    line:SetHeight(1)
    line:SetPoint("LEFT", h, "RIGHT", 6, 0); line:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    h.line = line
    return h
end

-- flat button; primary = red fill with a gold edge and white text (the site's .primary), else card2 with a border edge
T.isLabelSetter = setmetatable({}, { __mode = "k" })
function T.Button(parent, label, w, onClick, primary, h)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(w or 100, h or 22)
    T.Backdrop(b, primary and T.C.red or T.C.panel2, primary and T.C.gold or T.C.border)
    local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("CENTER"); color(fs, primary and T.C.white or T.C.text)
    b:SetFontString(fs)
    -- the label always on our font string too (owner 2026-12-09: pooled List buttons showed as blank red boxes): a button whose
    -- state changes can drop the native text, so SetText writes both and the state hooks put it back
    local native = b.SetText
    if T.isLabelSetter[native] then native = nil end -- a fake frame that shares its methods: no second wrap
    local function setText(self, t) b._label = t or ""; if native then pcall(native, self, b._label) end; if fs ~= b then fs:SetText(b._label); fs:Show() end end
    T.isLabelSetter[setText] = true
    b.SetText = setText
    function b.GetText() return b._label end
    b:SetText(label or "")
    local hl = T.Fill(b, { 1, 1, 1, 0.08 }, "HIGHLIGHT"); hl:SetAllPoints()
    b:SetScript("OnEnter", function(self)
        if self.tip and _G.GameTooltip then
            _G.GameTooltip:SetOwner(self, "ANCHOR_TOP"); for line in tostring(self.tip):gmatch("[^\n]+") do _G.GameTooltip:AddLine(line, 1, 1, 1, true) end; _G.GameTooltip:Show() -- a "\n" tip: one line each
        end
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    if onClick then b:SetScript("OnClick", onClick) end
    -- dim when disabled (SetEnabled/Disable are native; the text colour follows)
    if b.HookScript then
        b:HookScript("OnDisable", function() color(fs, T.C.muted); if fs ~= b then fs:SetText(b._label or ""); fs:Show() end end)
        b:HookScript("OnEnable", function() color(fs, primary and T.C.white or T.C.text); if fs ~= b then fs:SetText(b._label or ""); fs:Show() end end)
    end
    return b
end

-- thin progress bar: card2 track, gold fill (green when complete); bar:Set(have, total)
function T.Bar(parent, w, h)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(w or 60, h or 4)
    local track = T.Fill(f, T.C.panel2, "BACKGROUND"); track:SetAllPoints()
    local fill = T.Fill(f, T.C.gold); fill:SetPoint("TOPLEFT"); fill:SetPoint("BOTTOMLEFT")
    function f.Set(_, have, total)
        local frac = (tonumber(total) or 0) > 0 and math.max(0, math.min(1, (tonumber(have) or 0) / total)) or 0
        local fw = (tonumber(f:GetWidth()) or w or 60) * frac
        if fw < 0.5 then fill:Hide() else fill:Show(); fill:SetWidth(fw) end
        local c = frac >= 1 and T.C.green or T.C.gold
        fill:SetVertexColor(c[1], c[2], c[3], 1)
    end
    return f
end

-- THE money formatter (owner 2026-12-09: gold, silver and copper colours on every price). Each part coloured whole:
-- "|cffF0B93855g|r |cffC7C7CF43s|r |cffC8834B85c|r". Plain text (chat lines, edit boxes) stays with Orders.Money.
T.COIN = { g = "F0B938", s = "C7C7CF", c = "C8834B" }
local function part(n, k) return "|cff" .. T.COIN[k] .. n .. k .. "|r" end
-- 554385 -> "55g 43s 85c"; zero parts are left out
function T.Coin(c)
    c = math.floor(tonumber(c) or 0)
    local neg = c < 0
    if neg then c = -c end
    local g, s, k = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
    local t = {}
    if g > 0 then t[#t + 1] = part(g, "g") end
    if g >= 10 then k = 0 end -- owner 2026-12-11: from 10g the copper is noise
    if s > 0 or (g > 0 and k > 0) then t[#t + 1] = part(s, "s") end
    if k > 0 or #t == 0 then t[#t + 1] = part(k, "c") end
    return (neg and "-" or "") .. table.concat(t, " ")
end
-- short form for tables and labels: 484000 -> "48.4g" (from 100g: "123g"), 1400 -> "14s", 86 -> "86c"
function T.CoinShort(c)
    c = math.floor(tonumber(c) or 0)
    local neg = c < 0
    if neg then c = -c end
    local t
    if c >= 1000000 then t = part(math.floor(c / 10000 + 0.5), "g")
    elseif c >= 10000 then t = part(string.format("%.1f", c / 10000), "g")
    elseif c >= 1000 or c % 100 < 10 then t = part(math.floor(c / 100), "s")
    elseif c >= 100 then t = part(string.format("%.1f", math.floor(c / 10) / 10), "s") -- 150 -> "1.5s", not "1s" (owner: Vendor 1s vs 1s 50c)
    else t = part(c, "c") end
    return (neg and "-" or "") .. t
end

-- a 2-3 px crimson edge on one side of a frame (active page marker, card top edge)
function T.Accent(frame, side, size)
    local t = T.Fill(frame, T.C.red, "OVERLAY")
    size = size or 3
    if side == "TOP" then t:SetPoint("TOPLEFT"); t:SetPoint("TOPRIGHT"); t:SetHeight(size)
    else t:SetPoint("TOPLEFT"); t:SetPoint("BOTTOMLEFT"); t:SetWidth(size) end
    return t
end


---------------------------------------------------------------- spacing, font objects, icons, rows, toast (docs/addon-ui-guide.md sections 2 and 12)
T.SP = { 2, 4, 8, 12, 16, 24 } -- the 4 px grid; window padding 12, card padding 8, gap 8
T.C.blue, T.C.warn = rgb("3FA7FF"), rgb("FF9F1C")
local QUALITY = { [0] = "9D9D9D", "FFFFFF", "1EFF00", "0070DD", "A335EE", "FF8000", "E6CC80", "00CCFF" }
function T.QualityColor(q)
    q = tonumber(q)
    local f = _G.C_Item and _G.C_Item.GetItemQualityColor
    if q and type(f) == "function" then
        local ok, r, g, b, hex = pcall(f, q)
        if ok and type(r) == "number" then return { r, g, b, hex = type(hex) == "string" and hex:sub(-6) or string.format("%02X%02X%02X", r * 255 + 0.5, g * 255 + 0.5, b * 255 + 0.5) } end
    end
    return rgb(QUALITY[q or 1] or "FFFFFF")
end

-- font objects, created once; fontScale (90/100/115/130 %) resizes the objects, not the frames
local FONTS = { { "TorporHead", 14, "head" }, { "TorporSection", 11, "head" }, { "TorporBody", 10, "GameFontHighlightSmall" }, { "TorporBodyBig", 12, "GameFontHighlight" },
    { "TorporBodyLarge", 14, "GameFontHighlight" },
    { "TorporNum", 10, "GameFontHighlightSmall", "gold" }, { "TorporMuted", 10, "GameFontHighlightSmall", "muted" } }
function T.ApplyFontScale(pct)
    local k = (tonumber(pct) or 100) / 100
    if not _G.CreateFont then return end
    for _, f in ipairs(FONTS) do
        pcall(function()
            local o = _G[f[1]] or _G.CreateFont(f[1])
            local base = f[3] == "head" and _G.GameFontNormalLarge or _G[f[3]]
            if base and o.CopyFontObject then o:CopyFontObject(base) end
            local path, _, flags = o:GetFont()
            if f[3] == "head" then path = T.FONT_HEAD end
            if path then
                local ok = pcall(o.SetFont, o, path, f[2] * k, flags or "")
                if not ok and base then o:CopyFontObject(base) end
            end
            local c = f[4] and T.C[f[4]]
            if c then o:SetTextColor(c[1], c[2], c[3]) end
        end)
    end
end
if _G.CreateFont then T.ApplyFontScale(100) end

-- icon (default 20) with a 1 px quality-coloured edge: ic.tex, ic:SetItem(texture, quality)
function T.Icon(parent, size)
    size = size or 20
    local f = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    f:SetSize(size, size)
    T.Backdrop(f, T.C.bg, T.C.border)
    f.tex = f:CreateTexture(nil, "ARTWORK")
    f.tex:SetPoint("TOPLEFT", 1, -1); f.tex:SetPoint("BOTTOMRIGHT", -1, 1)
    f.tex:SetTexCoord(.08, .92, .08, .92)
    function f.SetItem(self, texture, quality)
        self.tex:SetTexture(texture or "Interface\\Icons\\INV_Misc_QuestionMark")
        local c = quality and T.QualityColor(quality) or T.C.border
        if self.SetBackdropBorderColor then self:SetBackdropBorderColor(c[1], c[2], c[3], 1) end
    end
    return f
end

-- list row (22 px): icon 16, name, muted detail, right-aligned number; zebra via row.zebra; row:Bind(spec) draws one spec
function T.Row(parent, h)
    h = h or 22
    local r = CreateFrame("Button", nil, parent)
    r:SetHeight(h)
    r.bg = T.Fill(r, { T.C.panel2[1], T.C.panel2[2], T.C.panel2[3], 0.4 }, "BACKGROUND"); r.bg:SetAllPoints(); r.bg:Hide()
    local hl = T.Fill(r, { 1, 1, 1, 0.06 }, "HIGHLIGHT"); hl:SetAllPoints()
    r.icon = T.Icon(r, 16); r.icon:SetPoint("LEFT", 8, 0)
    r.val = r:CreateFontString(nil, "OVERLAY", "TorporNum"); r.val:SetPoint("RIGHT", -8, 0); r.val:SetJustifyH("RIGHT"); r.val:SetWidth(96)
    r.name = r:CreateFontString(nil, "OVERLAY", "TorporBody"); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
    r.sub = r:CreateFontString(nil, "OVERLAY", "TorporMuted"); r.sub:SetJustifyH("LEFT"); r.sub:SetWordWrap(false)
    r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.name:SetWidth(210)
    r.sub:SetPoint("LEFT", r.name, "RIGHT", 6, 0); r.sub:SetPoint("RIGHT", r.val, "LEFT", -6, 0)
    r:SetScript("OnEnter", function(self)
        if self.tip and _G.GameTooltip then
            _G.GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            for i, l in ipairs(self.tip) do if l and l ~= "" then if i == 1 then _G.GameTooltip:AddLine(l, 1, 1, 1, true) else _G.GameTooltip:AddLine(l, 0.6, 0.63, 0.68, true) end end end
            _G.GameTooltip:Show()
        end
    end)
    r:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return r
end

-- resizable frame with a bottom-right grip (the game moves the edge, no OnUpdate of ours). SetResizeBounds on the current clients,
-- SetMinResize/SetMaxResize on older ones; onDone(w, h) after a resize. Returns the grip, or nil when frames cannot be resized.
function T.SizeGrip(f, minW, minH, maxW, maxH, onDone)
    if not (f and f.SetResizable) then return nil end
    pcall(f.SetResizable, f, true)
    if f.SetResizeBounds then pcall(f.SetResizeBounds, f, minW, minH, maxW, maxH)
    else
        if f.SetMinResize then pcall(f.SetMinResize, f, minW, minH) end
        if f.SetMaxResize then pcall(f.SetMaxResize, f, maxW, maxH) end
    end
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetScript("OnMouseDown", function() pcall(f.StartSizing, f, "BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        pcall(f.StopMovingOrSizing, f)
        local w, h = tonumber(f:GetWidth()), tonumber(f:GetHeight())
        if w and h and onDone then onDone(math.floor(w + 0.5), math.floor(h + 0.5)) end
    end)
    return grip
end

-- window open: alpha 0 -> 1 in 0.15 s (AnimationGroup, no OnUpdate); nothing when reduce-motion is on
function T.FadeIn(f, reduce)
    if reduce or not f.CreateAnimationGroup then return end
    if not f.fadeAG then
        local ag = f:CreateAnimationGroup()
        local a = ag:CreateAnimation("Alpha"); a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.15); a:SetOrder(1)
        f.fadeAG = ag
    end
    f.fadeAG:Stop(); f.fadeAG:Play()
end

---------------------------------------------------------------- owner art: page and role icons
T.MEDIA = "Interface\\AddOns\\TorporSim\\Media\\"
-- tab key -> Media/page_<name>.tga; a key without an entry (or an unknown one) has no icon. guild* keys not listed use the guild icon.
local PAGE_ICON = { where = "map", map = "map", guildmap = "map", trail = "map", journey = "journey", settings = "settings",
    gear = "gear", level = "gear", ["liste"] = "droplist", io = "importexport", talents = "talents",
    gdungeons = "dungeons", gtalents = "talents", glevel = "levelling", gchallenges = "challenges", gachievements = "achievements",
    gcalendar = "calendar", guild = "guild", gchat = "guild", market = "market", orders = "orders", chars = "characters", attune = "attunements", bis = "bis",
    gsets = "gear", sets = "bis", rep = "achievements", squests = "journey" }
function T.PageIcon(key)
    key = tostring(key or "")
    local n = PAGE_ICON[key] or (key:find("^guild") and "guild")
    return n and (T.MEDIA .. "page_" .. n .. ".tga") or nil
end

-- UnitGroupRolesAssigned value -> Media/role_<name>.tga; "NONE" and anything else -> nil
local ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "dps", DPS = "dps" }
function T.RoleIcon(role) local n = ROLE[tostring(role or ""):upper()]; return n and (T.MEDIA .. "role_" .. n .. ".tga") or nil end
-- inline texture escape for text lines ("" when the role is unknown)
function T.RoleTag(role, size) local p = T.RoleIcon(role); return p and ("|T" .. p .. ":" .. (size or 14) .. "|t ") or "" end

---------------------------------------------------------------- toasts: stacked top centre, max 3, gone after 6 s, click dismisses
T.TOAST_MAX, T.TOAST_SECS, T.TOAST_W, T.TOAST_H, T.TOAST_ICON = 3, 6, 320, 80, 26
T.toasts, T.toastFrames = {}, {}
local function toastLayout()
    for i, e in ipairs(T.toasts) do
        if e.frame then e.frame:ClearAllPoints(); e.frame:SetPoint("TOP", _G.UIParent, "TOP", 0, -120 - (i - 1) * (T.TOAST_H + 4)) end
    end
end
function T.ToastRemove(e)
    for i, x in ipairs(T.toasts) do
        if x == e then
            table.remove(T.toasts, i)
            if e.frame then e.frame:Hide(); e.frame.entry = nil end
            toastLayout()
            return true
        end
    end
    return false
end
local function toastFrame()
    for _, f in ipairs(T.toastFrames) do if not f.entry then return f end end
    local f = _G.CreateFrame("Button", nil, _G.UIParent)
    f:SetSize(T.TOAST_W, T.TOAST_H); f:SetFrameStrata("DIALOG")
    f.bg = f:CreateTexture(nil, "BACKGROUND"); f.bg:SetAllPoints(); f.bg:SetTexture(T.MEDIA .. "toast_bg.tga")
    -- toast_bg.tga has its icon ring centred at 76,64 of 512x128 (inner ~50 px): the icon sits in its middle, text right of the ring
    f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(T.TOAST_ICON, T.TOAST_ICON)
    f.icon:SetPoint("CENTER", f, "LEFT", math.floor(T.TOAST_W * 76 / 512 + 0.5), 0)
    local tx = math.floor(T.TOAST_W * 118 / 512 + 0.5)
    f.title = T.Heading(f, "", 12); f.title:SetPoint("TOPLEFT", tx, -18); f.title:SetPoint("RIGHT", -16, 0); f.title:SetJustifyH("LEFT")
    f.text = T.Text(f, "", T.C.white); f.text:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4); f.text:SetPoint("RIGHT", -16, 0)
    f.text:SetJustifyH("LEFT"); f.text:SetWordWrap(true)
    f:SetScript("OnClick", function(self) if self.entry then T.ToastRemove(self.entry) end end)
    if f.CreateAnimationGroup then
        local ag = f:CreateAnimationGroup()
        local a1 = ag:CreateAnimation("Alpha"); a1:SetFromAlpha(0); a1:SetToAlpha(1); a1:SetDuration(0.2); a1:SetOrder(1)
        local a2 = ag:CreateAnimation("Alpha"); a2:SetFromAlpha(1); a2:SetToAlpha(0); a2:SetStartDelay(T.TOAST_SECS - 0.6); a2:SetDuration(0.4); a2:SetOrder(2)
        f.ag = ag
    end
    T.toastFrames[#T.toastFrames + 1] = f
    return f
end
-- shows a toast (title, text, reduce-motion, icon texture path); newest at the top of the stack, the 4th oldest goes. -> entry | nil without frames
function T.Toast(title, text, reduce, icon)
    if not (_G.CreateFrame and _G.UIParent) then return end
    while #T.toasts >= T.TOAST_MAX do T.ToastRemove(T.toasts[#T.toasts]) end
    local f = toastFrame()
    local e = { title = title or "", text = text or "", icon = icon, frame = f }
    f.entry = e
    f.title:SetText(e.title); f.text:SetText(e.text)
    if icon then f.icon:SetTexture(icon); f.icon:Show() else f.icon:Hide() end
    f:SetAlpha(1); f:Show()
    table.insert(T.toasts, 1, e)
    toastLayout()
    if f.ag then f.ag:Stop(); if not reduce then f.ag:Play() end end
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(T.TOAST_SECS, function() T.ToastRemove(e) end) end
    return e
end
-- a transient notice: a toast, or a chat line when the "toasts" setting is off (or no frames exist)
function T.Notice(title, text, icon)
    local S = _G.TorporSim and _G.TorporSim.Settings
    local get = S and S.Get
    if (not get or get("toasts")) and T.Toast(title, text, get and get("reduceMotion"), icon) then return true end
    pcall(print, "|cffF0B938TorporSim:|r " .. tostring(title or "") .. (text and text ~= "" and (": " .. text) or ""))
    return false
end

return T
