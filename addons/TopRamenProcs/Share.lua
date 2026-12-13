-- Top Ramen Procs: sharing proc counts with the guild master.
--
-- Each player opts in (Share with guild in /trp). The guild master clicks Collect from guild: a request goes
-- out on the guild addon channel, and every member who shares answers with a whisper holding the counts the
-- launcher worked out for them (TopRamenProcsResults.share: per item hits, procs, exposure, cooldown and
-- Cat/Bear counts; nothing else). The guild master's copy keeps one entry per member (a newer one replaces it);
-- after a /reload the guild master's launcher pools them on its Proc Records tab.
--
-- Rules: only a request from the guild's leader (rank 0 in the roster) is answered; nothing is sent from inside
-- an instance or during combat (a request that arrives in combat is answered when combat ends).
local _, ns = ...

local PREFIX = "TRProcs"
local CHUNK = 230 -- addon messages carry at most 255 bytes
local WAIT = 30   -- seconds the guild master listens after asking

local registered = false
local function register()
  if registered then return true end
  if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
    registered = C_ChatInfo.RegisterAddonMessagePrefix(PREFIX) and true or false
  end
  return registered
end

local function send(text, channel, target)
  if C_ChatInfo and C_ChatInfo.SendAddonMessage then
    C_ChatInfo.SendAddonMessage(PREFIX, text, channel, target)
  end
end

local function db() return TopRamenProcsDB end
local function inInstance() local i = IsInInstance and IsInInstance(); return i and true or false end
local function inCombat() return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) end
local function plain(name) return (Ambiguate and Ambiguate(name or "", "none")) or (name or "") end

function ns.Sharing() local d = db(); return d and d.share and true or false end
function ns.SetSharing(on)
  local d = db(); if not d then return end
  d.share = on and true or nil
  ns.say(on and "sharing with your guild master is on: they can collect your measured proc counts (per item hits and procs, nothing else)."
    or "sharing with your guild master is off.")
end
function ns.IsGuildMaster() return IsInGuild and IsInGuild() and IsGuildLeader and IsGuildLeader() and true or false end

-- the guild's leader from the roster (nil while the roster isn't loaded)
local function leaderName()
  if not (GetNumGuildMembers and GetGuildRosterInfo) then return nil end
  for i = 1, (GetNumGuildMembers() or 0) do
    local name, _, rankIndex = GetGuildRosterInfo(i)
    if rankIndex == 0 and name then return name end
  end
  return nil
end

---------------------------------------------------------------------------
-- what a member sends: one text, split into numbered pieces
--   v1;class;resultsAt;enemy;recordings~item~item...   item = id,kind,secs,hits,procs,x,xp,icd,rh,cw,cp,bw,bp,name
---------------------------------------------------------------------------
local function clean(s) return (tostring(s or ""):gsub("[,;~:|]", " ")) end
local function num(v) if type(v) ~= "number" then return "0" end; return (string.format("%.2f", v):gsub("%.?0+$", "")) end

function ns.SharePayload()
  local r = TopRamenProcsResults
  if type(r) ~= "table" or type(r.share) ~= "table" or #r.share == 0 then return nil end
  local _, class = UnitClass("player")
  local parts = { table.concat({ "v1", clean(class), num(r.at), num(r.enemy), num(r.sessions) }, ";") }
  for _, it in ipairs(r.share) do
    parts[#parts + 1] = table.concat({ num(it.id), clean(it.kind), num(it.secs), num(it.hits), num(it.procs), num(it.x), num(it.xp),
      num(it.icd), num(it.rh), num(it.cw), num(it.cp), num(it.bw), num(it.bp), clean(it.name) }, ",")
  end
  return table.concat(parts, "~")
end

function ns.ParsePayload(text)
  local parts = {}
  for p in (text .. "~"):gmatch("(.-)~") do parts[#parts + 1] = p end
  local head = {}
  for f in ((parts[1] or "") .. ";"):gmatch("(.-);") do head[#head + 1] = f end
  if head[1] ~= "v1" then return nil end
  local out = { class = head[2], resultsAt = tonumber(head[3]), enemy = tonumber(head[4]), recordings = tonumber(head[5]), items = {} }
  for i = 2, #parts do
    local f = {}
    for v in (parts[i] .. ","):gmatch("(.-),") do f[#f + 1] = v end
    local id = tonumber(f[1])
    if id and id > 0 then
      out.items[#out.items + 1] = { id = id, kind = f[2], secs = tonumber(f[3]), hits = tonumber(f[4]), procs = tonumber(f[5]),
        x = tonumber(f[6]), xp = tonumber(f[7]), icd = tonumber(f[8]), rh = tonumber(f[9]), cw = tonumber(f[10]),
        cp = tonumber(f[11]), bw = tonumber(f[12]), bp = tonumber(f[13]), name = f[14] }
    end
  end
  return out
end

local function sendPayload(target)
  local payload = ns.SharePayload()
  if not payload then send("E", "WHISPER", target); return end
  local n = math.ceil(#payload / CHUNK)
  for i = 1, n do
    local piece = "D:" .. i .. ":" .. n .. ":" .. payload:sub((i - 1) * CHUNK + 1, i * CHUNK)
    C_Timer.After((i - 1) * 0.2, function() send(piece, "WHISPER", target) end)
  end
end

---------------------------------------------------------------------------
-- a member answering
---------------------------------------------------------------------------
local pendingFor -- a request that arrived in combat: answered when it ends

local function answer(sender, retried)
  if not ns.Sharing() or inInstance() then return end
  if inCombat() then pendingFor = sender; return end
  local leader = leaderName()
  if not leader then
    -- the roster isn't loaded yet: ask for it and try once more
    if not retried and C_GuildInfo and C_GuildInfo.GuildRoster then
      C_GuildInfo.GuildRoster()
      C_Timer.After(3, function() answer(sender, true) end)
    end
    return
  end
  if plain(leader) ~= plain(sender) then return end
  sendPayload(sender)
end

function ns.ShareAfterCombat()
  if pendingFor then local s = pendingFor; pendingFor = nil; answer(s) end
end

---------------------------------------------------------------------------
-- the guild master collecting
---------------------------------------------------------------------------
local pieces = {}  -- sender -> { n = total, got = count, [i] = text }
local listening    -- time() the request went out
local heard        -- senders answered this time

function ns.Collect()
  if not ns.IsGuildMaster() then ns.say("only your guild's guild master can collect proc data."); return end
  if inInstance() then ns.say("collecting works outside instances: try again in a city or out in the world."); return end
  if inCombat() then ns.say("collecting waits until you're out of combat."); return end
  if not register() then ns.say("couldn't open the addon channel, so nothing was asked."); return end
  pieces, heard, listening = {}, {}, time()
  send("Q:1", "GUILD")
  ns.say("asked your guild for their proc data. Members who share answer within a few seconds.")
  C_Timer.After(WAIT, function()
    local n = 0
    for _ in pairs(heard) do n = n + 1 end
    listening = nil
    ns.say(n == 0 and "no answers: members need Top Ramen Procs with Share with guild on, and to be online outside instances."
      or ("got proc data from " .. n .. (n == 1 and " member" or " members") .. ". Type /reload, then open Proc Records in the Top Ramen launcher to see everyone's numbers pooled."))
    if ns.Refresh then ns.Refresh() end
  end)
  if ns.Refresh then ns.Refresh() end
end
function ns.Collecting() return listening ~= nil end

local function store(sender, data)
  local d = db(); if not d then return end
  d.guild = d.guild or {}
  local key = plain(sender)
  if data then
    data.at = time()
    d.guild[key] = data
  else
    d.guild[key] = { at = time(), items = {}, empty = true }
  end
  heard[key] = true
  if ns.Refresh then ns.Refresh() end
end

function ns.GuildData() local d = db(); return d and d.guild or nil end

local function onMessage(text, channel, sender)
  if type(text) ~= "string" or (issecretvalue and (issecretvalue(text) or issecretvalue(sender))) then return end
  if text:sub(1, 2) == "Q:" then
    if channel == "GUILD" and plain(sender) ~= plain(UnitName("player")) then answer(sender) end
    return
  end
  if channel ~= "WHISPER" or not listening or not ns.IsGuildMaster() then return end
  if text == "E" then store(sender, nil); return end
  local i, n, body = text:match("^D:(%d+):(%d+):(.*)$")
  i, n = tonumber(i), tonumber(n)
  if not (i and n and n >= 1 and n <= 60 and i <= n) then return end
  local p = pieces[sender]
  if not p or p.n ~= n then p = { n = n, got = 0 }; pieces[sender] = p end
  if not p[i] then p[i] = body; p.got = p.got + 1 end
  if p.got == n then
    pieces[sender] = nil
    local data = ns.ParsePayload(table.concat(p, "", 1, n))
    if data then store(sender, data) end
  end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("CHAT_MSG_ADDON")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, event, prefix, text, channel, sender)
  if event == "PLAYER_LOGIN" then
    register()
    if IsInGuild and IsInGuild() and C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() end
  elseif event == "PLAYER_REGEN_ENABLED" then
    ns.ShareAfterCombat()
  elseif prefix == PREFIX then
    onMessage(text, channel, sender)
  end
end)
