-- TorporSim: Guild > Chat. Guild chat history, roster (online first), message of the day and guild information in one page.
-- History: the client's guild club stream (C_Club) when its text is readable, merged with CHAT_MSG_GUILD / CHAT_MSG_OFFICER lines recorded
-- from login on (officer lines only arrive when the player may read them). Protected club text (|K...|k tokens, secret values) is never
-- kept. PRIVACY: the lines stay on this computer: TorporSimDB.guildChat (2,000 lines / 14 days), never in an export string, never sent
-- or synced; the "Keep guild chat history" setting off keeps them for the session only. Sending is only ever the player's own Enter.
-- Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local GC = {}
ns.GuildChat = GC

local CAP, DAYS, DAY, DUP = 2000, 14, 86400, 90 -- lines kept, days kept, the dedupe window (s) between client history and recorded lines
GC.CAP, GC.DAYS = CAP, DAYS
local NS = ns.NoSecret or function(v) return v end
local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d) end end
local session = {} -- the lines while "Keep guild chat history" is off

local function keep() local S = ns.Settings; return not (S and S.Get and S.Get("keepGuildChat") == false) end
-- the line list: TorporSimDB.guildChat when kept (dropped from the DB as soon as the setting is off), else the session list
function GC.Lines()
    local db = _G.TorporSimDB
    if not keep() then
        if type(db) == "table" and db.guildChat then for _, l in ipairs(db.guildChat) do session[#session + 1] = l end; db.guildChat = nil end
        return session
    end
    if type(db) ~= "table" then return session end
    if type(db.guildChat) ~= "table" then db.guildChat = {} end
    if #session > 0 then GC.Merge(db.guildChat, session); session = {} end
    return db.guildChat
end
function GC.Clear()
    session = {}
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.guildChat = nil end
    if GC.changed then GC.changed() end
end

-- text safe to keep and show: nil for secret values / non-strings, protected-string tokens dropped (nil when nothing else is left)
function GC.Clean(m)
    if type(NS(m)) ~= "string" then return nil end
    local s = m:gsub("|K.-|k", "")
    if s:find("^%s*$") then return nil end
    return s
end
local function short(n) n = type(NS(n)) == "string" and n or ""; return (n:gsub("%-.*$", "")) end

-- merge lines {t, n (name), m (text), c = "g"|"o"} into list, oldest first; a line with the same name and text within DUP seconds of
-- one already there is the same message (client history vs. recorded event). Returns how many were added.
function GC.Merge(list, lines)
    local seen = {}
    for _, l in ipairs(list) do local k = l.c .. "\0" .. l.n .. "\0" .. l.m; seen[k] = seen[k] or {}; table.insert(seen[k], l.t) end
    local added = 0
    for _, x in ipairs(lines) do
        local m, n, t = GC.Clean(x.m), short(x.n), tonumber(x.t)
        if m and n ~= "" and t then
            local k = (x.c or "g") .. "\0" .. n .. "\0" .. m
            local dup = false
            for _, t0 in ipairs(seen[k] or {}) do if math.abs(t0 - t) <= DUP then dup = true; break end end
            if not dup then
                list[#list + 1] = { t = t, n = n, m = m, c = x.c or "g" }
                seen[k] = seen[k] or {}; table.insert(seen[k], t); added = added + 1
            end
        end
    end
    if added > 0 then table.sort(list, function(a, b) return a.t < b.t end) end
    return added
end
-- drop lines older than DAYS, then keep the newest CAP
function GC.Prune(list, t)
    local cut, out = (t or now()) - DAYS * DAY, {}
    for _, l in ipairs(list) do if l.t >= cut then out[#out + 1] = l end end
    local from = math.max(1, #out - CAP + 1)
    for i = 1, #list do list[i] = nil end
    for i = from, #out do list[#list + 1] = out[i] end
    return list
end
function GC.Add(lines)
    local list = GC.Lines()
    local n = GC.Merge(list, lines)
    GC.Prune(list)
    if n > 0 and GC.changed then GC.changed() end
    return n
end

---------------------------------------------------------------- the client's guild club stream (when Forever gives readable text)
local function guildStream()
    local C = _G.C_Club
    if type(C) ~= "table" then return nil end
    local club = pc(C.GetGuildClubId)
    if not club then return nil end
    local streams = pc(C.GetStreams, club)
    for _, s in ipairs(type(streams) == "table" and streams or {}) do
        if type(s) == "table" and (s.streamType == 1 or s.name == "Guild") then return club, s.streamId end -- Enum.ClubStreamType.Guild = 1
    end
    return nil
end
-- client messages ({ messageId = { epoch (us) }, author = { name }, content }) -> lines
function GC.FromClub(msgs)
    local out = {}
    for _, m in ipairs(type(msgs) == "table" and msgs or {}) do
        if type(m) == "table" and not m.destroyed and type(m.messageId) == "table" and tonumber(NS(m.messageId.epoch)) then
            out[#out + 1] = { t = math.floor(m.messageId.epoch / 1e6), n = m.author and m.author.name, m = m.content, c = "g" }
        end
    end
    return out
end
function GC.Pull()
    local C, club, stream = _G.C_Club, guildStream()
    if not club then return 0 end
    local n = 0
    local ranges = pc(C.GetMessageRanges, club, stream)
    for _, r in ipairs(type(ranges) == "table" and ranges or {}) do
        if type(r) == "table" and r.oldestMessageId and r.newestMessageId then
            n = n + GC.Add(GC.FromClub(pc(C.GetMessagesInRange, club, stream, r.oldestMessageId, r.newestMessageId)))
            GC.oldest = GC.oldest or r.oldestMessageId
        end
    end
    return n
end
-- scrolled to the top: ask the client for older stream messages (they arrive with CLUB_MESSAGE_HISTORY_RECEIVED)
function GC.LoadOlder()
    local C, club, stream = _G.C_Club, guildStream()
    if not (club and GC.oldest) then return false end
    pc(C.RequestMoreMessagesBefore, club, stream, GC.oldest, 50)
    return true
end

---------------------------------------------------------------- roster
local function lastOnline(i)
    local y, mo, d, h = pc(_G.GetGuildRosterLastOnline, i)
    y, mo, d, h = tonumber(y), tonumber(mo), tonumber(d), tonumber(h)
    if (y or 0) > 0 then return y .. "y" elseif (mo or 0) > 0 then return mo .. "mo" elseif (d or 0) > 0 then return d .. "d" elseif (h or 0) > 0 then return h .. "h" end
    return y and "<1h" or "?"
end
-- online first, then rank (0 = guild master), level high to low, name
function GC.SortRoster(list)
    table.sort(list, function(a, b)
        if (a.online and 1 or 0) ~= (b.online and 1 or 0) then return a.online and true or false end
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.level ~= b.level then return a.level > b.level end
        return a.name < b.name
    end)
    return list
end
-- -> members {name, rank, rankName, level, class, zone, note, online, last}, online count, total
function GC.Roster(showOffline)
    local list, on = {}, 0
    local was = pc(_G.GetGuildRosterShowOffline)
    if was == false then pc(_G.SetGuildRosterShowOffline, true) end -- read everyone; the game's own setting is put back
    local total = tonumber((pc(_G.GetNumGuildMembers))) or 0
    for i = 1, math.min(total, 1000) do
        local ok, full, rankName, rankIndex, level, _, zone, note, _, online, _, classFile = pcall(_G.GetGuildRosterInfo, i)
        full = ok and NS(full)
        if type(full) == "string" and full ~= "" then
            local m = { name = short(full), full = full, rank = tonumber(NS(rankIndex)) or 9, rankName = NS(rankName), level = tonumber(NS(level)) or 0,
                class = NS(classFile), zone = NS(zone), note = NS(note), online = NS(online) and true or false }
            if m.online then on = on + 1 else m.last = lastOnline(i) end
            if m.online or showOffline then list[#list + 1] = m end
        end
    end
    if was == false then pc(_G.SetGuildRosterShowOffline, false) end
    return GC.SortRoster(list), on, total
end

-- one chat line for the message frame: "[19:30] [Name]: text" (date in front on another day), the name a class-coloured player link
function GC.Format(l, classOf, t)
    local T = ns.Theme
    local d = (_G.date or os.date)
    local stamp = d("%Y%m%d", l.t) == d("%Y%m%d", t or now()) and d("%H:%M", l.t) or d("%d %b %H:%M", l.t)
    local hex = T and T.ClassColor and classOf and classOf[l.n] and T.ClassColor(classOf[l.n]).hex or "40FF40"
    local tag = l.c == "o" and "|cff40c040[Officer]|r " or ""
    return string.format("|cff808080[%s]|r %s|Hplayer:%s|h|cff%s[%s]|r|h: %s", stamp, tag, l.n, hex, l.n, l.m)
end

---------------------------------------------------------------- events
function GC.OnEvent(e, msg, author)
    if e == "CHAT_MSG_GUILD" or e == "CHAT_MSG_OFFICER" then GC.Add({ { t = now(), n = author, m = msg, c = e == "CHAT_MSG_OFFICER" and "o" or "g" } })
    elseif e == "CLUB_MESSAGE_HISTORY_RECEIVED" or e == "INITIAL_CLUBS_LOADED" then GC.Pull()
    elseif e == "GUILD_ROSTER_UPDATE" or e == "GUILD_MOTD" then if GC.rosterChanged then GC.rosterChanged() end end
end
local ef = _G.CreateFrame and _G.CreateFrame("Frame")
if ef then
    for _, e in ipairs({ "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CLUB_MESSAGE_HISTORY_RECEIVED", "INITIAL_CLUBS_LOADED", "GUILD_ROSTER_UPDATE", "GUILD_MOTD" }) do
        pcall(ef.RegisterEvent, ef, e)
    end
    ef:SetScript("OnEvent", (ns.Guard or function(_, f) return f end)("guildchat", function(_, e, ...) GC.OnEvent(e, ...) end))
end

---------------------------------------------------------------- the page
local ROSTERW, ROWH = 220, 20
local function build(pane)
    local T, P = ns.Theme, ns.Panels
    local v = { off = false, open = false }
    GC.view = v
    -- top strip: message of the day, guild information behind "Info"
    v.motd = T.Text(pane, "", T.C.gold); v.motd:SetPoint("TOPLEFT", 0, -4); v.motd:SetPoint("RIGHT", pane, "RIGHT", -70, 0)
    v.motd:SetJustifyH("LEFT"); v.motd:SetJustifyV("TOP")
    v.info = T.Text(pane, "", T.C.text); v.info:SetPoint("TOPLEFT", v.motd, "BOTTOMLEFT", 0, -4); v.info:SetPoint("RIGHT", pane, "RIGHT", -70, 0)
    v.info:SetJustifyH("LEFT"); v.info:SetJustifyV("TOP")
    v.more = T.Button(pane, "Info", 60, function() v.open = not v.open; GC.Refresh() end, false, 18); v.more:SetPoint("TOPRIGHT", 0, -2)
    v.more.tip = "Message of the day in full and the guild information"
    v.body = _G.CreateFrame("Frame", nil, pane); v.body:SetPoint("BOTTOMRIGHT", 0, 0)
    -- right: roster
    v.count = T.Text(v.body, "", T.C.gold); v.count:SetPoint("TOPLEFT", v.body, "TOPRIGHT", -ROSTERW, -2)
    v.offB = T.Button(v.body, "Show offline", 84, function() v.off = not v.off; v.list.scrollTo(0); GC.Refresh() end, false, 18)
    v.offB:SetPoint("TOPRIGHT", v.body, "TOPRIGHT", 0, 0)
    v.rbox = _G.CreateFrame("Frame", nil, v.body); v.rbox:SetPoint("TOPLEFT", v.body, "TOPRIGHT", -ROSTERW, -22); v.rbox:SetPoint("BOTTOMRIGHT", 0, 0)
    v.list = P.NewList(v.rbox, "TorporSimGuildChatRoster", 10, ROWH, function(p)
        local r = T.Row(p, ROWH)
        r.name:SetWidth(92); r.val:SetWidth(22)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn) -- left: whisper (opens the chat box), right: invite to group
            local m = self.m
            if not m then return end
            if btn == "RightButton" then
                local inv = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
                pc(inv, m.full)
            else pc(_G.ChatFrame_SendTell, m.full) end
        end)
        return r
    end, function(r, i)
        local m = v.roster[i]
        r.m = m
        r.bg:SetShown(i % 2 == 0)
        local tc = _G.CLASS_ICON_TCOORDS and m.class and _G.CLASS_ICON_TCOORDS[m.class]
        if tc then r.icon.tex:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"); r.icon.tex:SetTexCoord(tc[1], tc[2], tc[3], tc[4]); r.icon:Show()
        else r.icon:Hide() end
        r.icon:SetAlpha(m.online and 1 or 0.4)
        r.name:SetText(m.name); T.SetColor(r.name, m.online and T.ClassColor(m.class) or T.C.muted)
        r.sub:SetText(m.online and (m.zone or "") or ("last on " .. (m.last or "?")))
        r.val:SetText(tostring(m.level))
        r.tip = { m.full, string.format("Level %d %s - %s", m.level, tostring(m.class or ""):lower(), tostring(m.rankName or "")),
            m.online and m.zone or ("Last online " .. (m.last or "?") .. " ago"), (m.note and m.note ~= "") and ("Note: " .. m.note) or nil,
            "Click: whisper - right-click: invite" }
    end, 0, 0, ROSTERW - 22).fill(22, 0)
    -- left: the chat history (mouse wheel; at the top it asks the client for older lines) and the input box
    v.chat = _G.CreateFrame("ScrollingMessageFrame", nil, v.body)
    v.chat:SetPoint("TOPLEFT", 0, 0); v.chat:SetPoint("BOTTOMRIGHT", v.body, "BOTTOMRIGHT", -(ROSTERW + 10), 28)
    pcall(function()
        v.chat:SetFontObject("GameFontHighlightSmall"); v.chat:SetJustifyH("LEFT"); v.chat:SetFading(false); v.chat:SetMaxLines(CAP + 100)
        v.chat:SetHyperlinksEnabled(true); v.chat:EnableMouseWheel(true)
    end)
    v.chat:SetScript("OnMouseWheel", function(self, delta)
        if delta > 0 then
            if self.AtTop and self:AtTop() then GC.LoadOlder() end
            self:ScrollUp()
        else self:ScrollDown() end
    end)
    v.chat:SetScript("OnHyperlinkClick", function(_, link)
        local name = type(link) == "string" and link:match("^player:([^:]+)")
        if name then pc(_G.ChatFrame_SendTell, name) end
    end)
    local bg = T.Fill(v.chat, { 0, 0, 0, 0.25 }, "BACKGROUND"); bg:SetAllPoints()
    local ok, eb = pcall(_G.CreateFrame, "EditBox", "TorporSimGuildChatInput", v.body, "InputBoxTemplate")
    if not ok then eb = _G.CreateFrame("EditBox", nil, v.body) end
    eb:SetHeight(20); eb:SetPoint("BOTTOMLEFT", 6, 2); eb:SetPoint("RIGHT", v.chat, "RIGHT", 0, 0); eb:SetAutoFocus(false)
    pcall(eb.SetMaxLetters, eb, 255)
    eb:SetScript("OnEnterPressed", function(self) -- only ever the player's own Enter sends
        local s = self:GetText() or ""
        if not s:find("^%s*$") then pc(_G.SendChatMessage, s, "GUILD") end
        self:SetText(""); self:ClearFocus()
    end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    v.input = eb
    GC.changed = function() if pane:IsShown() then GC.Refresh() end end
    GC.rosterChanged = GC.changed
    local G = _G.C_GuildInfo
    pc(G and G.GuildRoster or _G.GuildRoster) -- a fresh roster (the server answers at most every 10 s)
    local C, club, stream = _G.C_Club, guildStream()
    if club then pc(C.FocusStream, club, stream) end
    GC.Pull()
    GC.Refresh()
end

function GC.Refresh()
    local v = GC.view
    if not v then return end
    local motd = GC.Clean(pc(_G.GetGuildRosterMOTD)) or ""
    local info = GC.Clean(pc(_G.GetGuildInfoText)) or ""
    v.motd:SetText(motd ~= "" and ("Message of the day: " .. motd) or "No message of the day")
    v.motd:SetWordWrap(v.open); v.info:SetText(v.open and info or ""); v.info:SetShown(v.open and info ~= "")
    v.more:SetText(v.open and "Less" or "Info")
    local top = v.open and math.min(150, 26 + (tonumber(v.motd:GetStringHeight()) or 12) + (info ~= "" and (tonumber(v.info:GetStringHeight()) or 0) or 0)) or 22
    v.body:ClearAllPoints(); v.body:SetPoint("TOPLEFT", 0, -top); v.body:SetPoint("BOTTOMRIGHT", 0, 0)
    -- roster
    local list, on, total = GC.Roster(v.off)
    v.roster = list
    local classOf = {}
    for _, m in ipairs(list) do classOf[m.name] = m.class end
    if v.off == false then -- offline members' colours for old lines too
        for _, m in ipairs((GC.Roster(true))) do classOf[m.name] = classOf[m.name] or m.class end
    end
    v.count:SetText(total > 0 and string.format("%d/%d online", on, total) or "Not in a guild")
    v.offB:SetText(v.off and "Hide offline" or "Show offline")
    v.list.update(#list)
    -- chat (rebuilt from the kept lines; the frame stays at the bottom unless the player scrolled up)
    local lines, t = GC.Lines(), now()
    v.chat:Clear()
    for _, l in ipairs(lines) do v.chat:AddMessage(GC.Format(l, classOf, t)) end
    if #lines == 0 then v.chat:AddMessage("|cff808080No guild chat yet. Lines are kept from now on (14 days, this computer only).|r") end
end

local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then
    U.AddTab("gchat", L["Chat"], build, function() GC.Refresh() end)
end
return GC
