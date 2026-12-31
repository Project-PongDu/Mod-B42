-- KnoxProtect: 특좀이 공격하면 안 되는 플레이어 판정 (Knox Variants 공용)
--
-- K.safe(p) 가 참이면 그 플레이어에게는 특좀 스킬을 시작하지 않고 피해·넘어뜨리기도 넣지 않는다 (바닐라처럼 쫓기만 한다).
--   1) 어드민 "좀비가 공격하지 않음" (isZombiesDontAttack)
--   2) 접속 보호 중: SafeUserLogin 모드(워크샵 3232993626)가 접속 직후 걸어 주는 보호.
--      그 모드는 플레이어에게 아무것도 걸지 않고, 물려는(bAttack) 바닐라 좀비만 클라에서 멈춘다. 특좀은 멀리서 스킬을 쓰고
--      피해를 서버가 넣어서 그 보호에 안 걸렸다 (2027-01-01 영상: 보호 중 스콜피아·컬티스트에게 계속 맞음).
--      보호 중인지는 그 클라만 안다(SafeUserLogin_mod.Utils.getTextBar). 그래서 클라가 2초마다 서버에 알리고,
--      서버는 마지막 알림 뒤 TTL 동안만 보호 중으로 본다 (접속이 끊기면 저절로 풀린다). 서버는 그 상태를 전 클라에 방송한다.
--
-- 특좀 코드는 isZombiesDontAttack 을 직접 부르지 말고 KnoxProtect.safe(p) 를 쓴다.
-- 로그: [KnoxVariants][Protect] login protection on/off player=..., beat ...

KnoxProtect = KnoxProtect or {}
local K = KnoxProtect

local LOG = "[KnoxVariants][Protect] "
local NET = "KnoxProtect"
K.BEAT_MS = 2000   -- 클라가 서버에 알리는 간격
K.TTL_MS = 6000    -- 마지막 알림 뒤 이만큼 지나면 보호가 풀린 것으로 본다

local _until = {}  -- [onlineID] = 보호가 끝나는 시각 (getTimestampMs). 서버: 클라 알림 / 클라: 서버 방송

-- 이 클라의 플레이어가 SafeUserLogin 보호 중인가 (클라·싱글 전용)
local function loginBar(p)
    local m = SafeUserLogin_mod
    local u = m and m.Utils
    if not u or not u.getTextBar then return false end
    return u.getTextBar(p) ~= nil
end

--- 특좀이 이 플레이어를 공격하면 안 되는가
function K.safe(p)
    if p == nil then return false end
    if p:isZombiesDontAttack() then return true end
    if not instanceof(p, "IsoPlayer") or instanceof(p, "IsoAnimal") then return false end
    if not isServer() and p:isLocalPlayer() then return loginBar(p) end
    local u = _until[p:getOnlineID()]
    return u ~= nil and getTimestampMs() < u
end

if isServer() then
    -- ── 서버: 클라 알림을 받아 기록하고 방송 ────────────────────────────────
    Events.OnClientCommand.Add(function(module, command, player, args)
        if module ~= NET or not player then return end
        local id = player:getOnlineID()
        local t = getTimestampMs()
        if command == "Beat" then
            local was = _until[id] ~= nil and t < _until[id]
            _until[id] = t + K.TTL_MS
            sendServerCommand(NET, "State", { id = id, ms = K.TTL_MS })
            if not was then print(LOG .. "login protection on player=" .. tostring(player:getUsername()) .. " id=" .. tostring(id)) end
        elseif command == "Off" then
            if _until[id] ~= nil then print(LOG .. "login protection off player=" .. tostring(player:getUsername()) .. " id=" .. tostring(id)) end
            _until[id] = nil
            sendServerCommand(NET, "State", { id = id, ms = 0 })
        end
    end)
else
    -- ── 클라·싱글: 내 보호 상태를 서버에 알리고, 다른 사람 상태를 받는다 ─────
    local _on, _nextBeat, _told = false, 0, false

    Events.OnTick.Add(function()
        local p = getSpecificPlayer(0)
        if not p then return end
        if not _told then
            _told = true
            print(LOG .. "SafeUserLogin " .. ((SafeUserLogin_mod and SafeUserLogin_mod.Utils and SafeUserLogin_mod.Utils.getTextBar) and "found" or "not present")
                .. " mp=" .. tostring(isClient()))
        end
        local on = loginBar(p)
        local t = getTimestampMs()
        if on ~= _on then
            _on = on
            print(LOG .. "login protection " .. (on and "on" or "off") .. " player=" .. tostring(p:getUsername()))
            if isClient() and not on then sendClientCommand(p, NET, "Off", {}) end
            _nextBeat = 0
        end
        if on and isClient() and t >= _nextBeat then
            _nextBeat = t + K.BEAT_MS
            sendClientCommand(p, NET, "Beat", {})
        end
    end)

    Events.OnServerCommand.Add(function(module, command, args)
        if module ~= NET or command ~= "State" or not args then return end
        local id = tonumber(args.id)
        if not id then return end
        local ms = tonumber(args.ms) or 0
        if ms > 0 then _until[id] = getTimestampMs() + ms else _until[id] = nil end
    end)
end
