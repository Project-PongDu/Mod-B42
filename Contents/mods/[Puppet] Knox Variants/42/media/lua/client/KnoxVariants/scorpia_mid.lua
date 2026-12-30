-- 스콜피아 중거리 공격 (B42, 클라): 올려치기(Lash)와 내려찍기(Slam)의 자리 고정과 판정. 규칙·수치는 shared/KnoxScorpia.lua 머리 주석.
--
--   M.step(z, e, el, owner) : 매 업데이트. 자리를 정하고, 맞는 때가 되면 내 플레이어를 판정한다. 반환: 거리 섞기 값
--   M.onAim(z, e, a)        : 소유 클라가 칠 자리를 정했다 (서버 방송)
--   M.onHit(a)              : 다른 사람이 맞았다 (서버 방송). 반환: 맞은 플레이어
--
-- 기록 e 에 붙는 값: dx·dy = 치는 방향, d = 치는 거리, aimed = 칠 자리가 정해졌다, struck = 판정이 끝났다, victim = 맞은 플레이어 (콤보 표적),
--   wall = 두드리기 대신 쓴 내려찍기 (소유 클라만). 표적을 따라보지 않고 바로 앞을 치며, 닿는 때에 서버가 맨 앞 장애물 하나를 부순다
-- 재생·고정·끊김은 scorpia.lua 가 다른 동작과 같이 다룬다.
require "KnoxScorpia"
local sting = require("KnoxVariants/scorpia_sting")
local C    = KnoxScorpia
local LOG  = "[KnoxVariants][Scorpia] "

local AIM_WAIT_MS = 300   -- 맞는 때가 됐는데 소유 클라가 정한 자리가 아직 안 왔으면 이만큼 더 기다린다 (자리 고정에서 타격까지가 짧다)

local M = {}

-- (x0, y0) 에서 (x1, y1) 까지의 거리와 방향
local function toward(x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    local d = math.max(math.sqrt(dx * dx + dy * dy), 0.01)
    return d, dx / d, dy / d
end

-- 소유 클라: 표적을 따라본다. 표적을 잃으면 마지막으로 본 자리를 친다
local function track(z, e)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() or math.floor(t:getZ()) ~= math.floor(z:getZ()) then return end
    local d, dx, dy = toward(z:getX(), z:getY(), t:getX(), t:getY())
    e.d, e.dx, e.dy = math.min(d, C.MID_MAX), dx, dy
end

local function aimAt(z, e, dx, dy, d)
    e.aimed, e.dx, e.dy, e.d = true, dx, dy, d
    print(LOG .. string.lower(e.clip) .. " aim zid=" .. tostring(z:getOnlineID()) .. string.format(" dir=%.2f,%.2f d=%.2f", dx, dy, d))
end

-- 소유 클라: 칠 자리를 정하고 알린다
local function aim(z, e)
    local reach = e.wall and e.d or C.spikeReach(z:getX(), z:getY(), z:getZ(), e.dx, e.dy, e.d)   -- 부수러 치는 것은 막힌 자리에서 멈추지 않는다
    if reach < e.d then print(LOG .. string.lower(e.clip) .. " blocked zid=" .. tostring(z:getOnlineID()) .. string.format(" at %.1f of %.1f tiles", reach, e.d)) end
    aimAt(z, e, e.dx, e.dy, reach)
    if isClient() then
        C.sendSting(getPlayer(), "MidAim", { zid = z:getOnlineID(), clip = e.clip, dx = e.dx, dy = e.dy, d = e.d })
    end
end

-- 음원은 시작하자마자 타격이다
local function hitSound(p)
    return p:getEmitter():playSoundImpl("KnoxScorpia_StingStab", nil)
end

-- 친 자리에 있는 내 플레이어를 맞힌다. 이 클라의 플레이어만 판정하고 피해는 서버에 맡긴다
local function strike(z, e)
    local tx, ty = z:getX() + e.dx * e.d, z:getY() + e.dy * e.d
    for i = 0, getNumActivePlayers() - 1 do
        local p = getSpecificPlayer(i)
        if p then
            local off = math.sqrt((p:getX() - tx) ^ 2 + (p:getY() - ty) ^ 2)
            local ok, why = sting.canBeHit(p, z)
            if ok and off > C.MID_RADIUS then ok, why = false, "not there" end
            if ok or off < 4 then
                print(LOG .. string.lower(e.clip) .. " strike zid=" .. tostring(z:getOnlineID()) .. " player=" .. tostring(p:getUsername())
                    .. " result=" .. (ok and "hit" or why) .. string.format(" at=%.2f,%.2f off=%.2f", tx, ty, off))
            end
            if ok then
                hitSound(p)
                local d, dx, dy = toward(z:getX(), z:getY(), p:getX(), p:getY())
                local x, y, dist = p:getX(), p:getY(), math.max(C.MID_THROW, C.MID_THROW_TO - d)
                e.victim = p
                sting.knock(p, z:getOnlineID(), true, x, y, dx, dy, dist)
                C.sendSting(p, "MidHit", { zid = z:getOnlineID(), clip = e.clip, x = x, y = y, dx = dx, dy = dy, dist = dist })
            end
        end
    end
end

function M.step(z, e, el, owner)
    if owner and not e.aimed then
        if not e.wall then track(z, e) end
        if el >= C.MID_AIM_MS then aim(z, e) end
    end
    if el >= C.MID_HIT_MS and not e.struck then
        if e.aimed then
            e.struck = true
            strike(z, e)   -- 아직 안 부서진 때라 벽·문 너머에 있는 사람은 안 맞는다
            if e.wall then C.sendWall(getPlayer(), z, e.dx, e.dy) end
        elseif el >= C.MID_HIT_MS + AIM_WAIT_MS then
            e.struck = true
            print(LOG .. string.lower(e.clip) .. " no aim from owner zid=" .. tostring(z:getOnlineID()))
        end
    end
    return C.midReach(e.d)
end

function M.onAim(z, e, a)
    local dx, dy, d = tonumber(a.dx), tonumber(a.dy), tonumber(a.d)
    if e.aimed or not dx or not dy or not d then return end
    aimAt(z, e, dx, dy, d)
end

function M.onHit(a)
    local p = getPlayerByOnlineID(tonumber(a.pid))
    if not p or p:isLocalPlayer() then return p end   -- 내 플레이어는 맞은 순간 이미 했다
    hitSound(p)
    local x, y, dx, dy, dist = tonumber(a.x), tonumber(a.y), tonumber(a.dx), tonumber(a.dy), tonumber(a.dist)
    if x and y and dx and dy and dist then sting.knock(p, tonumber(a.zid), false, x, y, dx, dy, dist) end
    return p
end

return M
