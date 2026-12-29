-- KnoxScorpiaServer: 스콜피아 동작 시작 알림을 다른 클라에 전한다 (MP 서버 전용). 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--   클라가 보내는 것 : Start { zid, clip, dx, dy }  스트라이드(소유 클라)·버티기(소유 클라 또는 밀친 사람)·반격(밀친 사람)을 시작했다
--   클라에 보내는 것 : Play  { zid, clip, dx, dy }  모든 클라. 이미 재생 중인 클라는 무시한다
-- 판단은 클라가 한다. 서버는 그 좀비가 스콜피아인지, 보낸 사람이 가까이 있는지만 확인한다.
require "KnoxClock"
require "KnoxScorpia"
local C   = KnoxScorpia
local LOG = "[KnoxVariants][ScorpiaServer] "

if not isServer() then return end

local MAX_DIST  = 100    -- 보낸 사람과 좀비 사이 (칸). 좀비가 클라에 로드되는 범위보다 넉넉하게
local REPEAT_MS = 700    -- 같은 좀비의 같은 동작 알림이 겹쳐 오면(소유 클라와 밀친 사람이 둘 다 보냄) 한 번만 전한다
local _last = {}         -- [zid] = { clip, t }

local function findZombie(zid)
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if not list then return nil end
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and z:getOnlineID() == zid then return z end
    end
    return nil
end

local function onStart(player, args)
    local zid, clip = tonumber(args["zid"]), tostring(args["clip"])
    local dx, dy = tonumber(args["dx"]), tonumber(args["dy"])
    if not zid or not C.CLIP_MS[clip] or not dx or not dy then
        print(LOG .. "start rejected: bad args zid=" .. tostring(args["zid"]) .. " clip=" .. clip)
        return
    end
    local z = findZombie(zid)
    if not C.isScorpia(z) or z:isDead() then
        print(LOG .. "start rejected: not a live scorpia zid=" .. tostring(zid) .. " clip=" .. clip)
        return
    end
    local ddx, ddy = z:getX() - player:getX(), z:getY() - player:getY()
    if ddx * ddx + ddy * ddy > MAX_DIST * MAX_DIST then
        print(LOG .. "start rejected: too far zid=" .. tostring(zid) .. " by=" .. tostring(player:getUsername()))
        return
    end
    local t, last = KnoxClock.now(), _last[zid]
    if last and last.clip == clip and t - last.t < REPEAT_MS then return end
    _last[zid] = { clip = clip, t = t }
    sendServerCommand(C.NET, "Play", { zid = zid, clip = clip, dx = dx, dy = dy })
    print(LOG .. "play zid=" .. tostring(zid) .. " clip=" .. clip .. " by=" .. tostring(player:getUsername())
        .. string.format(" at=%.1f,%.1f dir=%.2f,%.2f", z:getX(), z:getY(), dx, dy))
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= C.NET or command ~= "Start" or not player or not args then return end
    onStart(player, args)
end)

Events.OnZombieDead.Add(function(z)
    _last[z:getOnlineID()] = nil
end)
