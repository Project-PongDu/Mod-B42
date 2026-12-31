-- KnoxPlagueRatServer: 역병생쥐 소환과 AI (MP 서버 + SP). 규칙·수치는 shared/KnoxPlagueRat.lua 머리 주석.
--
-- 흐름: S.nirvana(자리, 터질 시각) -> P.SPAWN_LEAD_MS 전에 소환해 묶어 둠(hold) -> 터질 때 Scatter 방송 + fly -> 착지하면 AI
-- 클라에 보내는 명령: Scatter { rats = { { id, x, y, dx, dy, d }, ... }, x, y, z, lim0, lim1 } / Attack { id, dx, dy, ms } / Bitten {}
-- MP 에서 동물의 이동·AI 는 서버가 한다. 클라는 1초쯤 간격으로 좌표를 받아 따라 걷는다.
if isClient() then return end

require "KnoxClock"
require "KnoxPlagueRat"
require "KnoxCultist"
require "KnoxCultistThrow"
local P = KnoxPlagueRat
local C = KnoxCultist

local S = {}
KnoxPlagueRatServer = S

local MP  = isServer()
local LOG = "[KnoxVariants][PlagueRatServer] "
local function log(msg) print(LOG .. tostring(msg)) end

local ADOPT_MS = 5000   -- 기록에 없는 역병생쥐(재시작·청크 재로드)를 찾는 간격

local _rats  = {}   -- [IsoAnimal] = r
local _litters = {}  -- 실제 시체를 만드는 중인 무더기: { x, y, z, lim0, lim1, start, n }
local _corpseItem = nil   -- 시체 원본 (아이템에 저장된 시체). 여기서 복제한다
local _bursts = {}   -- 터지기를 기다리는 목록
local _nextAdopt = 0
local _tick = 0      -- 쿨타임·후퇴는 틱으로 센다 (r.cool, r.back)

local function now() return KnoxClock.now() end

local function send(cmd, args, player)
    if MP then
        if player then sendServerCommand(player, P.NET, cmd, args) else sendServerCommand(P.NET, cmd, args) end
    elseif P.onServerCommand then
        P.onServerCommand(cmd, args)
    end
end

local function playerList()
    if MP then return getOnlinePlayers() end
    return IsoPlayer.getPlayers()
end

local function dist(ax, ay, bx, by)
    local dx, dy = ax - bx, ay - by
    return math.sqrt(dx * dx + dy * dy)
end

-- ── 움직임 ──────────────────────────────────────────────────────────────────
-- 그 자리에 세운다. 바닐라 행동이 끼어들지 못하게 매 틱 부른다
local function hold(a)
    a:getPathFindBehavior2():cancel()
    a:stopAllMovementNow()
    a:clearVariable("animalRunning")
    a:setIgnoreMovement(true)
    a:getBehavior():setBlockMovement(true)
end

local function unhold(a)
    a:setIgnoreMovement(false)
    a:getBehavior():setBlockMovement(false)
end

local function run(r, x, y, z)
    local a = r.a
    unhold(a)
    a:getBehavior():resetBehaviorAction()
    a:clearVariable("idleAction")
    a:setVariable("animalRunning", true)
    a:pathToLocation(math.floor(x), math.floor(y), math.floor(z))
end

local function chase(r, p)
    if MP then
        run(r, p:getX(), p:getY(), p:getZ())
    else
        local a = r.a
        unhold(a)
        a:setVariable("animalRunning", true)
        a:pathToCharacter(p)
    end
end

-- ── 소환·흩뿌리기 ───────────────────────────────────────────────────────────
local function track(a, t, mode)
    local r = { a = a, mode = mode, repath = 0, cool = 0, hp = a:getHealth() }
    _rats[a] = r
    return r
end

local function spawnOne(x, y, z, t)
    local cell = getCell()
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), z)
    if not sq then return nil end
    local a = IsoAnimal.new(cell, sq:getX(), sq:getY(), z, P.TYPE, P.BREED)
    a:setWild(false)
    a:setX(x)
    a:setY(y)
    a:addToWorld()
    hold(a)
    if MP then a:sendImmediateToClients() end
    return track(a, t, "hold")
end

local function spawnBurst(e, t)
    e.rats = {}
    for _ = 1, P.COUNT do
        local ok, r = pcall(spawnOne, e.x + ZombRandFloat(-0.06, 0.06), e.y + ZombRandFloat(-0.06, 0.06), e.z, t)
        if ok and r then
            e.rats[#e.rats + 1] = r
        else
            log("ERROR rat spawn: " .. tostring(ok and "square not loaded" or r))
            break
        end
    end
    log("nirvana rats ready n=" .. #e.rats .. "/" .. P.COUNT .. string.format(" at %.1f,%.1f,%d", e.x, e.y, e.z) .. " why=" .. e.why)
end

-- ── 시체 흩뿌리기 ───────────────────────────────────────────────────────────
-- 열여섯 방향으로 벽·바닥 끝까지의 거리를 재서 두 수에 담는다. 방향마다 세 갈래 중 가장 짧은 값
local function corpseLimits(x, y, z)
    local lim, low = { 0, 0 }, 7
    for k = 0, 15 do
        local d = P.CORPSE_R
        for j = -1, 1 do
            local a = (k + 0.5 + j * 0.35) * math.pi / 8
            local far = KnoxCultistThrow.limit(x, y, z, math.cos(a), -math.sin(a), P.CORPSE_R)   -- 값을 두 개 돌려준다
            d = math.min(d, far)
        end
        local lv = math.floor(d / P.CORPSE_R * 7 + 0.001)
        low = math.min(low, lv)
        local n = k < 8 and 1 or 2
        lim[n] = lim[n] + lv * 8 ^ (k - (n - 1) * 8)
    end
    return lim[1], lim[2], low
end

-- 시체 원본: 역병생쥐 하나를 시체로 만들어 아이템에 담아 둔다. 복제는 바닐라가 시체 아이템을 내려놓을 때와 같은 방법이다.
-- 크기와 방향(8방향)이 전부 같아야 클라가 시체 그림을 돌려 쓴다 (각도 16가지 = 그림 16장)
local function corpseItem(sq)
    if _corpseItem then return _corpseItem end
    local a = IsoAnimal.new(getCell(), sq:getX(), sq:getY(), sq:getZ(), P.TYPE, P.BREED)
    a:setDir(IsoDirections.S)
    a:getData():setSizeForced(P.CORPSE_SIZE)   -- 유전자로 뽑힌 크기는 그림 쥐보다 작다
    a:setHealth(0)
    local body = IsoDeadBody.new(a, true, false)
    _corpseItem = body:getItem()
    log("corpse template ready type=" .. tostring(body:getAnimalType()) .. string.format(" size=%.2f weight=%.2f", body:getAnimalSize(), body:getWeight()))
    return _corpseItem
end

local function placeCorpse(l, n, late)
    local dx, dy, ang = P.corpseSpot(n, l.lim0, l.lim1)
    local x, y = l.x + dx, l.y + dy
    local cell = getCell()
    local sq = cell:getGridSquare(math.floor(x), math.floor(y), l.z)
    if not sq then
        x, y = l.x, l.y
        sq = cell:getGridSquare(math.floor(x), math.floor(y), l.z)
        if not sq then return false end
    end
    -- 미뤄 둔 칸(l.hold)에 떨어질 시체는 나중에 놓는다. 이유는 S.nirvana 주석
    local h = l.hold
    if h and not late and now() < h.untilMs and sq:getX() == h.sx and sq:getY() == h.sy then
        l.late = l.late or {}
        l.late[#l.late + 1] = n
        return true
    end
    local item = corpseItem(sq)
    item:setAge(0)
    local body = item:loadCorpseFromByteData(nil)
    body:setX(x)
    body:setY(y)
    body:setZ(sq:getApparentZ(x - sq:getX(), y - sq:getY()))
    body:setSquare(sq)
    body:setCurrent(sq)
    body:setForwardDirectionAngle(ang)
    sq:addCorpse(body)
    if MP then sendCorpse(body) end
    return true
end

--- (x, y, z) 에서 시체 P.CORPSES 구를 흩뿌린다. rats = 같이 튀어나가는 살아있는 쥐 (없으면 시체만)
function S.litter(x, y, z, why, rats, hold)
    z = math.floor(z)
    local lim0, lim1, low = corpseLimits(x, y, z)
    _litters[#_litters + 1] = { x = x, y = y, z = z, lim0 = lim0, lim1 = lim1, start = now() + P.CORPSE_START_MS, n = 0, hold = hold }
    if hold then log("corpse litter holds square " .. tostring(hold.sx) .. "," .. tostring(hold.sy) .. " for " .. tostring(hold.untilMs - now()) .. "ms") end
    send("Scatter", { rats = rats or {}, x = x, y = y, z = z, lim0 = lim0, lim1 = lim1 })
    log("corpse litter start n=" .. P.CORPSES .. string.format(" at %.1f,%.1f,%d", x, y, z) .. " shortestReach=" .. low .. "/7 why=" .. tostring(why))
end

local function stepLitters(t)
    local keep = {}
    for i = 1, #_litters do
        local l = _litters[i]
        local want = math.min(P.CORPSES, math.floor((t - l.start) * P.CORPSE_PER_SEC / 1000))
        want = math.min(want, l.n + 12)   -- 서버가 밀려도 한 틱에 몰아서 만들지 않는다
        local failed = nil
        while l.n < want and not failed do
            local ok, res = pcall(placeCorpse, l, l.n + 1)
            if ok and res then l.n = l.n + 1 else failed = ok and "square not loaded" or tostring(res) end
        end
        if failed then
            log("ERROR corpse litter stopped at " .. l.n .. "/" .. P.CORPSES .. ": " .. failed)
        elseif l.n >= P.CORPSES and l.late and #l.late > 0 and t < l.hold.untilMs then
            keep[#keep + 1] = l   -- 미뤄 둔 시체가 남았다
        elseif l.n >= P.CORPSES then
            local held = 0
            if l.late then
                for j = 1, #l.late do
                    local ok, res = pcall(placeCorpse, l, l.late[j], true)
                    if ok and res then held = held + 1 else log("ERROR held corpse not placed: " .. tostring(res)) end
                end
            end
            log("corpse litter done n=" .. l.n .. string.format(" at %.1f,%.1f,%d", l.x, l.y, l.z) .. " heldThenPlaced=" .. held)
        else
            keep[#keep + 1] = l
        end
    end
    _litters = keep
end

--- 둘레 10칸의 역병생쥐 시체를 치운다 (client/KnoxSpawnMenu.lua 의 관리자 메뉴)
function S.sweep(x, y, z)
    local n = 0
    for ix = math.floor(x) - 10, math.floor(x) + 10 do
        for iy = math.floor(y) - 10, math.floor(y) + 10 do
            local sq = getCell():getGridSquare(ix, iy, math.floor(z))
            local list = sq and sq:getDeadBodys()
            for i = (list and list:size() or 0) - 1, 0, -1 do
                local b = list:get(i)
                if b:getAnimalType() == P.TYPE then
                    sq:removeCorpse(b, false)
                    n = n + 1
                end
            end
        end
    end
    log("sweep removed corpses=" .. n .. string.format(" around %.0f,%.0f,%d", x, y, math.floor(z)))
end

--- 반경 안의 살아있는 역병생쥐를 전부 없앤다 (죽이지 않고 지움 -> 시체가 안 남는다).
--- 퐁듀 강령술(server.lua RiseUp)이 부른다. 시체는 부르는 쪽이 치운다. 지운 수를 돌려준다.
function S.purgeLive(x, y, radius, why)
    local objs = getCell():getObjectListForLua()
    local r2 = radius * radius
    local gone = {}
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoAnimal") and o:getAnimalType() == P.TYPE and not o:isDead() then
            local dx, dy = o:getX() - x, o:getY() - y
            if dx * dx + dy * dy < r2 then gone[#gone + 1] = o end
        end
    end
    local n, failed = 0, 0
    for i = 1, #gone do
        local a = gone[i]
        _rats[a] = nil
        local ok, err = pcall(function() a:remove() end)
        if ok then
            n = n + 1
        else
            failed = failed + 1
            if failed == 1 then log("ERROR purgeLive remove: " .. tostring(err)) end
        end
    end
    log("purgeLive removed rats=" .. n .. " failed=" .. failed .. " why=" .. tostring(why)
        .. string.format(" around %.0f,%.0f r=%.0f", x, y, radius))
    return n
end

local function burst(e, t)
    local base = ZombRand(360)
    local list, short = {}, 0
    for i = 1, #e.rats do
        local r = e.rats[i]
        if _rats[r.a] == r and not r.a:isDead() then
            local ang = math.rad(base + (i - 1) * 360 / P.COUNT)
            local dx, dy = math.cos(ang), math.sin(ang)
            local x, y = r.a:getX(), r.a:getY()
            local want = ZombRandFloat(P.FLY_MIN, P.FLY_MAX)
            local d = KnoxCultistThrow.limit(x, y, e.z, dx, dy, want)
            if d < want then short = short + 1 end
            r.mode = "fly"
            r.fly = { t0 = t, x = x, y = y, dx = dx, dy = dy, d = d }
            r.a:setTargetAndCurrentDirection(dx, dy)
            local m = { id = r.a:getOnlineID(), x = x, y = y, dx = dx, dy = dy, d = d }
            if not MP then m.obj = r.a end
            list[#list + 1] = m
        end
    end
    S.litter(e.x, e.y, e.z, e.why, list, e.hold)
    log("nirvana burst rats=" .. #list .. " blockedByWall=" .. short .. " why=" .. e.why)
end

--- 너바나: (x, y, z) 에서 at 시각에 쥐가 튀어나간다. why = 로그용. 반환: 취소·당기기에 쓰는 표
--- hold = { sx, sy, untilMs } (없어도 된다): 그 칸에 떨어질 쥐 시체는 untilMs 뒤에 놓는다.
--- 한 방에 죽은 컬티스트는 서버에선 바로 시체가 되지만 클라는 너바나 동작이 끝난 뒤에야 그 시체를 만든다. 클라는 서버가 알려 준
--- 칸 안 순번이 자기 칸의 시체 수와 같을 때만 시체를 만들므로(NetworkCharacterAI.PostponedPacket.isNextServerSquareIndex),
--- 그 사이 같은 칸에 쥐 시체가 먼저 들어오면 컬티스트 시체가 영영 안 생긴다 (2027-01-01 영상: 단검 즉사 2회 시체 증발)
function S.nirvana(x, y, z, at, why, hold)
    local e = { x = x, y = y, z = math.floor(z), at = at, why = tostring(why), hold = hold }
    _bursts[#_bursts + 1] = e
    return e
end

local function stepBursts(t)
    local keep = {}
    for i = 1, #_bursts do
        local e = _bursts[i]
        if not e.rats and t >= e.at - P.SPAWN_LEAD_MS then
            spawnBurst(e, t)
            -- 늦게 예약됐어도(즉사) 클라가 동물을 만들 시간은 준다
            e.at = math.max(e.at, t + (MP and P.SPAWN_LEAD_MS or 0))
        end
        if e.rats and t >= e.at then burst(e, t) else keep[#keep + 1] = e end
    end
    _bursts = keep
end

-- ── 공격 ────────────────────────────────────────────────────────────────────
local function nearest(a)
    local list = playerList()
    if not list then return nil end
    local best, bd = nil, P.DETECT
    local h = math.floor(a:getZ())
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if C.validPlayer(p) and math.floor(p:getZ()) == h then
            local d = dist(a:getX(), a:getY(), p:getX(), p:getY())
            if d <= bd then best, bd = p, d end
        end
    end
    return best, bd
end

local function beginAttack(r, p, t)
    local a = r.a
    local d = dist(a:getX(), a:getY(), p:getX(), p:getY())
    local dx, dy = 0, 1
    if d > 0.001 then dx, dy = (p:getX() - a:getX()) / d, (p:getY() - a:getY()) / d end
    r.atk = { p = p, dx = dx, dy = dy, hitAt = t + P.WINDUP_MS, endAt = t + P.WINDUP_MS + P.RECOVER_MS }
    hold(a)
    a:setTargetAndCurrentDirection(dx, dy)
    if MP then send("Attack", { id = a:getOnlineID(), dx = dx, dy = dy, ms = P.WINDUP_MS + P.RECOVER_MS }) end
end

local function endAttack(r)
    r.atk = nil
    r.cool = _tick + P.COOLDOWN_TICKS
    r.repath = 0
    unhold(r.a)
end

local function hit(r)
    local a, k = r.a, r.atk
    local p = k.p
    if not C.validPlayer(p) or p:getVehicle() ~= nil or math.floor(p:getZ()) ~= math.floor(a:getZ()) then return "gone" end
    local dx, dy = p:getX() - a:getX(), p:getY() - a:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    if d > P.REACH + (MP and P.REACH_MP or 0) then return "out of reach" end
    if d > 0.001 and (dx * k.dx + dy * k.dy) / d < P.FACING then return "sidestepped" end
    if not C.lineOpen(a:getX(), a:getY(), a:getZ(), p:getX(), p:getY(), p:getZ()) then return "wall" end
    if (p:isGodMod() or KnoxProtect.safe(p)) then return "god mode" end
    local b = { p = p, blocked = 0, scratches = 0, health = 0, dmg = a:calcDamage() }
    KnoxCultistServer.biteOnce(b)
    if MP then p:syncVisuals() end
    send("Bitten", (not MP) and { pobj = p } or {}, p)
    return string.format("bite healthLoss=%.2f blocked=%d scratched=%d", b.health, b.blocked, b.scratches)
end

--- 맞았다: 공격을 끊고 물러난다
local function retreat(r, far)
    if r.mode ~= "ai" then return end
    if r.atk then endAttack(r) end
    r.cool = math.max(r.cool, _tick + P.RETREAT_TICKS)
    r.back = _tick + P.RETREAT_TICKS
    local a = r.a
    a:getBehavior():resetBehaviorAction()
    local p, d = nearest(a)
    if not p then return end
    local ux, uy = 0, 1
    if d > 0.01 then ux, uy = (a:getX() - p:getX()) / d, (a:getY() - p:getY()) / d end
    run(r, a:getX() + ux * far, a:getY() + uy * far, a:getZ())
end

-- ── 한 마리 ─────────────────────────────────────────────────────────────────
local function forget(r, why)
    _rats[r.a] = nil
    log("rat gone id=" .. tostring(r.a:getOnlineID()) .. " why=" .. why .. " bites=" .. (r.bites or 0) .. " misses=" .. (r.misses or 0))
end

local function step(r, t)
    local a = r.a
    if a:isDead() then
        forget(r, "dead")
        return
    end
    if r.mode == "ai" and not a:isExistInTheWorld() then
        forget(r, "unloaded")
        return
    end
    if r.mode == "hold" then
        hold(a)
        return
    end
    if r.mode == "fly" then
        local f = r.fly
        local u = P.fly(t - f.t0)
        a:setX(f.x + f.dx * f.d * u)
        a:setY(f.y + f.dy * f.d * u)
        hold(a)
        if u >= 1 then
            r.mode, r.fly = "ai", nil
            unhold(a)
            if MP then a:sendImmediateToClients() end
        end
        return
    end
    local hp = a:getHealth()
    if hp < r.hp - 0.001 then retreat(r, P.RETREAT_HIT) end
    r.hp = hp
    if r.atk then
        hold(a)
        local k = r.atk
        if not k.done and t >= k.hitAt then
            k.done = true
            local res = hit(r)
            if string.find(res, "bite", 1, true) then r.bites = (r.bites or 0) + 1 else r.misses = (r.misses or 0) + 1 end
            if (r.bites or 0) + (r.misses or 0) <= 3 then log("attack id=" .. tostring(a:getOnlineID()) .. " player=" .. tostring(k.p:getUsername()) .. " -> " .. res) end   -- 마리당 세 번까지만 남긴다
        end
        if t >= k.endAt then endAttack(r) end
        return
    end
    if _tick < (r.back or 0) then return end
    local p, d = nearest(a)
    if not p then
        if r.hunting then
            r.hunting = false
            a:clearVariable("animalRunning")
        end
        return
    end
    r.hunting = true
    if d <= P.START_DIST and _tick >= r.cool and p:getVehicle() == nil
        and C.lineOpen(a:getX(), a:getY(), a:getZ(), p:getX(), p:getY(), p:getZ()) then
        beginAttack(r, p, t)
    elseif t >= r.repath then
        r.repath = t + P.REPATH_MS
        chase(r, p)
    end
end

local function adopt(t)
    local objs = getCell():getObjectListForLua()
    local n = 0
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if instanceof(o, "IsoAnimal") and not _rats[o] and o:getAnimalType() == P.TYPE and not o:isDead() then
            unhold(o)
            track(o, t, "ai")
            n = n + 1
        end
    end
    if n > 0 then log("adopted rats already in the world n=" .. n) end
end

Events.OnTick.Add(function()
    _tick = _tick + 1
    local t = now()
    if #_bursts > 0 then stepBursts(t) end
    if #_litters > 0 then stepLitters(t) end
    if t >= _nextAdopt then
        _nextAdopt = t + ADOPT_MS
        adopt(t)
    end
    local list = nil
    for _, r in pairs(_rats) do
        list = list or {}
        list[#list + 1] = r
    end
    if not list then return end
    for i = 1, #list do
        local ok, err = pcall(step, list[i], t)
        if not ok then
            log("ERROR rat step: " .. tostring(err))
            _rats[list[i].a] = nil
        end
    end
end)

-- ── 맨손 밀치기·밟기 ────────────────────────────────────────────────────────
function S.shoved(a, player)
    local r = a and _rats[a]
    if not r or r.mode ~= "ai" or a:isDead() or player:isDead() then return end
    if dist(a:getX(), a:getY(), player:getX(), player:getY()) > 3 then
        log("shove ignored: too far player=" .. tostring(player:getUsername()))
        return
    end
    a:setAttackedBy(player)
    a:setHealth(math.max(0, a:getHealth() - P.SHOVE_DAMAGE))
    r.hp = a:getHealth()
    log("shoved id=" .. tostring(a:getOnlineID()) .. string.format(" hp=%.2f", r.hp) .. " player=" .. tostring(player:getUsername()))
    if not a:isDead() then retreat(r, P.RETREAT_SHOVE) end
end

if MP then
    Events.OnClientCommand.Add(function(module, command, player, args)
        if module ~= P.NET or not player then return end
        if command == "Sweep" then
            local role = player:getRole()
            if not role or not role:hasCapability(Capability.UseDebugContextMenu) then
                log("sweep refused: no permission player=" .. tostring(player:getUsername()))
            else
                local x, y, z = tonumber(args and args["x"]), tonumber(args and args["y"]), tonumber(args and args["z"])
                if x and y and z then S.sweep(x, y, z) end
            end
            return
        end
        if command ~= "Shove" then return end
        local id = tonumber(args and args["id"])
        if id then S.shoved(getAnimal(id), player) end
    end)
end
