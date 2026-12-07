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
