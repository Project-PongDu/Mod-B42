-- PongDuBansheeServer: 밴시 비명 중계 + 단말마 월드사운드 (MP 서버 전용). 동작 설명은 shared/PongDuBanshee.lua.
if not isServer() then return end

require "PongDuBanshee"
local B = PongDuBanshee

local _lastRelay = {}   -- [zid] = 마지막 중계 시각(ms)

-- 소유 클라 -> 서버: Scream { zid, why, tid, motion }. 보낸 클라를 뺀 모든 클라에 그대로 중계한다.
-- 소유 클라는 이미 자기 쪽에서 질렀다.
Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= B.NET or command ~= "Scream" then return end
    local who = player and player:getUsername() or "?"
    local zid = tonumber(args and args["zid"])
    if not zid then
        B.log("Scream ignored: bad args from=" .. who)
        return
    end
    local now = getTimestampMs()
    if _lastRelay[zid] and now - _lastRelay[zid] < B.RELAY_MIN_GAP_MS then
        B.log("Scream ignored: too soon zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    _lastRelay[zid] = now
    local players = getOnlinePlayers()
    local sent = 0
    if players then
        for i = 0, players:size() - 1 do
            local p = players:get(i)
            if p and p ~= player then
                sendServerCommand(p, B.NET, "Scream", args)
                sent = sent + 1
            end
        end
    end
    B.log("Scream relay zid=" .. tostring(zid) .. " why=" .. tostring(args["why"])
        .. " motion=" .. tostring(args["motion"]) .. " from=" .. who .. " to=" .. tostring(sent))
end)

-- 포효 근접 통증: 맞은 클라 -> 서버 RoarPain {}. 판정은 클라(client/features/banshee.lua roarHit)가 했다.
-- 통증은 서버 권위라 서버에서 다시 넣고 그 플레이어에게 내려준다. painEffect 를 같이 걸어야
-- BodyDamage.Update 가 다음 틱에 부상 합계로 되돌리지 않는다(shared HIT_PAIN_EFFECT 주석).
-- 보낸 사람 자신에게만 불리한 명령이라 따로 검증하지 않는다.
local _painMask = nil
local function painMask()
    if _painMask == nil then
        local ok, v = pcall(function() return SyncPlayerStatsPacket.getBitMaskForStat(CharacterStat.PAIN) end)
        _painMask = (ok and v) or 0
        if not ok then B.log("pain mask lookup failed: " .. tostring(v)) end
    end
    return _painMask
end
Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= B.NET or command ~= "RoarPain" then return end
    if not player or player:isDead() then return end
    local before = player:getStats():get(CharacterStat.PAIN)
    player:getStats():set(CharacterStat.PAIN, B.HIT_PAIN)
    player:setPainEffect(B.HIT_PAIN_EFFECT)
    local mask = painMask()
    if mask ~= 0 then syncPlayerStats(player, mask) end
    B.log("RoarPain player=" .. tostring(player:getUsername()) .. string.format(" pain %.1f -> %.1f", before, B.HIT_PAIN)
        .. " mask=" .. tostring(mask))
end)

-- 단말마 월드사운드: 표적 플레이어가 있으면 그 좌표, 없으면 죽은 자리. 소리 재생은 각 클라(banshee.lua).
Events.OnZombieDead.Add(function(z)
    if not B.isBanshee(z) then return end
    _lastRelay[z:getOnlineID()] = nil
    local t = z:getTarget()
    local src, at = z, "corpse"
    if t and instanceof(t, "IsoPlayer") and not t:isDead() then
        src, at = t, "target"
    end
    addSound(nil, math.floor(src:getX()), math.floor(src:getY()), math.floor(src:getZ()), B.SCREAM_RADIUS, B.SCREAM_VOLUME)
    B.log("death scream world sound zid=" .. tostring(z:getOnlineID()) .. " at=" .. at
        .. " " .. tostring(math.floor(src:getX())) .. "," .. tostring(math.floor(src:getY())))
end)
