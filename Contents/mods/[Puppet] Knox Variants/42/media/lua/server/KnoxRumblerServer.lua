-- KnoxRumblerServer: 럼블러 단계 결정·들이받기 피해·폭발 (서버, SP 겸용).
-- 설계는 shared/KnoxRumbler.lua 머리 주석 참고.
--
-- [단계]
--   none  : 표적이 생기면 roll
--   roll  : 표적을 R.LOSE_TARGET_MS 잃으면 none. Ram 보고 -> 피해 + over.
--           소유 클라 Stuck 보고(R.STUCK_MS 동안 못 움직였고 앞에 구조물·차) -> swell(막힘).
--           서버의 좀비 위치는 몇 칸씩 늦어서(12-23 실측 4~8칸) 서버 좌표로는 막힘을 못 잰다
--   over  : 소유 클라 OverEnd 보고나 R.OVER_MAX_MS -> down
--   down  : 소유 클라 GotUp 보고나 R.DOWN_MAX_MS -> none
--   swell : 시간이 다 되면 폭발. 체력 0 도 막힘과 같은 시간. 부풀던 중 체력이 다해도 남은 시간 그대로 터진다
--   어느 단계든 체력이 R.HP_BUFFER 이하로 내려가면 swell(체력 0)
-- [폭발 순서] 피해 대상 판정(벽이 있을 때) -> 막던 면 부수기 -> 칸 태우기 -> 피해 -> 로치 -> 방송 -> 사망·시체 제거

if isClient() then return end

require "KnoxRumbler"
require "KnoxBody"
require "KnoxClock"

local R   = KnoxRumbler
local S   = KnoxSlammer
local PH  = R.PH
local LOG = "[KnoxVariants][RumblerServer] "

local SCAN_MS   = 1000
local TICK_MS   = 100
local RESEND_MS = 2000      -- 늦게 스트리밍된 클라를 위해 진행 중인 단계를 다시 보낸다
local DROPS_PER_TICK = 25   -- 보관함 아이템을 바닥에 떨구는 틱당 개수

local _st     = {}   -- [zombie] = { ph, seq, untilMs, armed, ax, ay, at, lostAt, ... }
local _byZid  = {}
local _dead   = {}   -- 즉사한 럼블러 폭발 예약 { at, x, y, z, fx, fy, zid, zombie, tag }
local _drops  = {}   -- 바닥에 떨굴 아이템 { item, sq }
local _seq, _boom = 0, 0
local _lastScan, _lastTick = 0, 0

local function now() return KnoxClock.now() end
local function zidOf(z) return z:getOnlineID() end

local function unit(x, y)
    if not x or not y then return nil, nil end
    local l = math.sqrt(x * x + y * y)
    if l < 0.0001 then return nil, nil end
    return x / l, y / l
end

local function allPlayers()
    local list = {}
    if isServer() then
        local ps = getOnlinePlayers()
        for i = 0, ps:size() - 1 do list[#list + 1] = ps:get(i) end
    else
        for i = 0, 3 do
            local p = getSpecificPlayer(i)
            if p then list[#list + 1] = p end
        end
    end
    return list
end

local function send(z, st)
    R.sendAll("Phase", { ["zid"] = zidOf(z), ["ph"] = st.ph, ["seq"] = st.seq,
        ["dx"] = st.dx or 0, ["dy"] = st.dy or 0, ["ms"] = st.ms or 0 }, z)
    st.sentAt = now()
end

local function setPhase(z, st, ph, ms, reason)
    _seq = _seq + 1
    st.ph, st.seq, st.ms = ph, _seq, ms
    st.since = now()
    st.untilMs = ms and (st.since + ms) or nil
    st.ax, st.ay, st.at = z:getX(), z:getY(), st.since
    st.bx, st.by = nil, nil
    st.lostAt = nil
    print(LOG .. "phase zid=" .. tostring(zidOf(z)) .. " seq=" .. tostring(st.seq) .. " -> " .. ph
        .. " ms=" .. tostring(ms) .. " reason=" .. tostring(reason) .. " hp=" .. string.format("%.2f", z:getHealth())
        .. string.format(" at %.1f,%.1f,%d", z:getX(), z:getY(), math.floor(z:getZ())))
    send(z, st)
end

local DOWN_STATES = { onground = true, falldown = true, ["staggerback-knockeddown"] = true, getup = true,
                      ["getup-fromonback"] = true, ["getup-fromonfront"] = true, getdown = true, falling = true }
local function isDown(z)
    local s = S.stateOf(z)
    if s then return DOWN_STATES[s] == true end
    return z:isOnFloor() or z:isKnockedDown()
end

-- 어드민 "좀비가 공격하지 않음"을 켠 사람은 표적으로 치지 않는다: 구르지 않고 바닐라 걷기로 쫓기만 한다
local function targetOf(z)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() then return nil end
    local st, off = _st[z], KnoxProtect.safe(t)
    if st and off ~= (st.optOff == true) then
        st.optOff = off
        print(LOG .. "zombies dont attack option " .. (off and "on" or "off") .. " zid=" .. tostring(zidOf(z)) .. " target=" .. tostring(t:getUsername()))
    end
    if off then return nil end
    return t
end

-- ── 피해 ────────────────────────────────────────────────────────────────────
local function untouchable(p)
    return (p:isGodMod() or KnoxProtect.safe(p)) or p:isInvincible()
end

local LIMBS = { "Foot_L", "Foot_R", "LowerLeg_L", "LowerLeg_R", "UpperLeg_L", "UpperLeg_R" }
local BODY  = { "Hand_L", "Hand_R", "ForeArm_L", "ForeArm_R", "UpperArm_L", "UpperArm_R",
                "Torso_Upper", "Torso_Lower", "UpperLeg_L", "UpperLeg_R", "LowerLeg_L", "LowerLeg_R", "Foot_L", "Foot_R" }

local function pick(pool, n)
    local copy, out = {}, {}
    for i = 1, #pool do copy[i] = pool[i] end
    for _ = 1, n do
        if #copy == 0 then break end
        out[#out + 1] = table.remove(copy, ZombRand(#copy) + 1)
    end
    return out
end

local function inHazmat(p)
    local worn = p:getWornItems()
    for i = 0, worn:size() - 1 do
        local it = worn:getItemByIndex(i)
        if it and it:getFullType() == "Base.HazmatSuit" then return true end
    end
    return false
end

local function ramHurt(p)
    if untouchable(p) then
        print(LOG .. "ram hurt skipped (god) player=" .. tostring(p:getUsername()))
        return
    end
    local bd = p:getBodyDamage()
    local before = bd:getOverallBodyHealth()
    bd:ReduceGeneralHealth(R.RAM_HEALTH)
    local inj = "none"
    if ZombRand(100) < R.RAM_SCRATCH then
        local name = pick(BODY, 1)[1]
        bd:getBodyPart(BodyPartType[name]):setScratched(true, true)
        inj = "scratch:" .. name
    end
    local last = BodyPartType.ToIndex(BodyPartType.MAX)
    for i = 0, last - 1 do KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i))) end
    bd:calculateOverallHealth()
    print(LOG .. "ram hurt player=" .. tostring(p:getUsername()) .. " injury=" .. inj
        .. string.format(" health %.1f -> %.1f", before, bd:getOverallBodyHealth()))
end

-- 화상 세기는 바닐라 setBurned() 의 절반. 다리·발부터 뽑는다
local function burn(bd, n, log)
    for _, name in ipairs(pick(LIMBS, n)) do
        local part = bd:getBodyPart(BodyPartType[name])
        part:setBurned()
        part:setBurnTime(part:getBurnTime() * 0.5)
        log[#log + 1] = "burn:" .. name
    end
end

local function blastHurt(p, d)
    if untouchable(p) then
        print(LOG .. "blast hurt skipped (god) player=" .. tostring(p:getUsername()))
        return
    end
    local bd = p:getBodyDamage()
    local near = d <= R.BLAST_NEAR
    local before = bd:getOverallBodyHealth()
    local want = near and R.BLAST_NEAR_HP or R.BLAST_FAR_HP
    local cut = math.min(want, math.max(0, before - R.BLAST_MIN_HP))
    if cut > 0 then bd:ReduceGeneralHealth(cut) end
    local log = {}
    local suit = inHazmat(p)
    if not suit then burn(bd, near and 3 or 1, log) end
    if not near then
        if ZombRand(100) < 50 then
            for _, name in ipairs(pick(BODY, 2)) do
                bd:getBodyPart(BodyPartType[name]):setScratched(true, true)
                log[#log + 1] = "scratch:" .. name
            end
        else
            local name = pick(BODY, 1)[1]
            bd:getBodyPart(BodyPartType[name]):setCut(true, true)
            log[#log + 1] = "cut:" .. name
        end
    end
    local last = BodyPartType.ToIndex(BodyPartType.MAX)
    for i = 0, last - 1 do KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i))) end
    bd:calculateOverallHealth()
    print(LOG .. "blast hurt player=" .. tostring(p:getUsername()) .. string.format(" d=%.2f", d) .. " hazmat=" .. tostring(suit)
        .. " injuries=" .. table.concat(log, ",") .. string.format(" health %.1f -> %.1f", before, bd:getOverallBodyHealth()))
end

-- ── 구조물 연소 ───────────────────────────────────────────────────────────────
-- 세이프하우스에서 불이 꺼진 서버는 BurnWalls 가 스스로 아무것도 안 한다. 직접 부수는 쪽도 같은 조건을 본다.
local function fireAllowed(sq)
    if not isServer() then return true end
    if not SafeHouse.isSafeHouse(sq, nil, false) then return true end
    local so = getServerOptions()
    return so:getBoolean("SafehouseAllowFire") and not so:getBoolean("NoFire")
end

-- 바닐라 연소는 보관함 안 아이템을 전부 지운다. 태우기 전에 목록을 적어 두고, 보관함이 타 없어졌으면 바닥에 떨군다.
-- 바닐라 dumpContentsInSquare 는 앞에서부터 지우면서 번호를 올려 한 개씩 건너뛰므로 쓰지 않는다.
-- 재 타일(floors_burnt_01_1)은 깔지 않는다 (12-24 사용자 지시: 부식이라 태우기만 하고 탄 흔적 타일은 없이).
local function burnSquare(sq)
    local boxes = {}
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        for ci = 0, o:getContainerCount() - 1 do
            local c = o:getContainerByIndex(ci)
            local items = c and c:getItems()
            if items and items:size() > 0 and not instanceof(o, "IsoWorldInventoryObject") then
                local list = {}
                for k = 0, items:size() - 1 do list[#list + 1] = items:get(k) end
                boxes[#boxes + 1] = { o = o, c = c, list = list }
            end
        end
    end
    sq:BurnWalls(false, false)
    local n = 0
    for _, b in ipairs(boxes) do
        if b.o:getObjectIndex() == -1 or b.c:getItems():size() == 0 then
            for _, it in ipairs(b.list) do
                _drops[#_drops + 1] = { item = it, sq = sq }
                n = n + 1
            end
        end
    end
    return #boxes, n
end

local function burnAround(cx, cy, cz)
    local cell, r = getCell(), R.BLAST_R
    local ix, iy = math.floor(cx), math.floor(cy)
    local squares, boxes, items, bad = 0, 0, 0, 0
    for dy = -r, r do
        for dx = -r, r do
            local d = math.sqrt(dx * dx + dy * dy)
            local sq = d <= r and cell:getGridSquare(ix + dx, iy + dy, cz) or nil
            if sq then
                local ok, b, n = pcall(burnSquare, sq)
                if ok then
                    squares, boxes, items = squares + 1, boxes + b, items + n
                else
                    bad = bad + 1
                    print(LOG .. "burn failed at " .. (ix + dx) .. "," .. (iy + dy) .. " err=" .. tostring(b))
                end
            end
        end
    end
    print(LOG .. "burned squares=" .. squares .. " containers=" .. boxes .. " itemsToDrop=" .. items .. " errors=" .. bad)
end

local function dropTick()
    if #_drops == 0 then return end
    local n = math.min(DROPS_PER_TICK, #_drops)
    for _ = 1, n do
        local d = table.remove(_drops)
        d.sq:AddWorldInventoryItem(d.item, ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9), 0)
    end
    if #_drops == 0 then print(LOG .. "container items dropped (queue empty)") end
end

-- ── 로치 ────────────────────────────────────────────────────────────────────
-- 셋 다 폭발 칸에 소환하고 날려 보낸다. 첫 방향은 무작위, 나머지는 120도 간격. 비행 클립은 셋이 서로 다르다.
-- 날아가는 이동은 로치의 소유 클라가 한다 (client/KnoxVariants/rumbler.lua roachUpdate).
local function spawnRoaches(cx, cy, cz)
    local home = getCell():getGridSquare(math.floor(cx), math.floor(cy), cz)
    if not home then return end
    local base, first = ZombRand(360), ZombRand(#R.LAUNCH_CLIPS)
    local ids = {}
    for i = 0, 2 do
        local deg = (base + i * 120) % 360
        local a = math.rad(deg)
        local dx, dy = math.cos(a), math.sin(a)
        local clip = R.LAUNCH_CLIPS[(first + i) % #R.LAUNCH_CLIPS + 1]
        local zeds = addZombiesInOutfit(home:getX(), home:getY(), cz, 1, R.ROACH_OUTFIT, 0)
        local z = zeds and zeds:size() > 0 and zeds:get(0) or nil
        if z then
            z:DoZombieStats()
            z:makeInactive(true)
            z:makeInactive(false)
            z:setForwardDirection(dx, dy)
            R.sendAll("Launch", { ["zid"] = zidOf(z), ["dx"] = dx, ["dy"] = dy, ["clip"] = clip }, z)
        end
        ids[#ids + 1] = deg .. "deg/" .. clip .. "=" .. tostring(z and zidOf(z))
    end
    print(LOG .. "roaches launched " .. table.concat(ids, " "))
end

-- ── 시체 제거 ─────────────────────────────────────────────────────────────────
local function removeBody(cx, cy, cz, tag)
    local cell = getCell()
    local ix, iy = math.floor(cx), math.floor(cy)
    for dy = -2, 2 do
        for dx = -2, 2 do
            local sq = cell:getGridSquare(ix + dx, iy + dy, cz)
            local list = sq and sq:getDeadBodys()
            if list then
                for i = 0, list:size() - 1 do
                    local b = list:get(i)
                    if b:getModData()[R.BOOM_KEY] == tag then
                        sq:removeCorpse(b, false)
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- ── 폭발 ────────────────────────────────────────────────────────────────────
local function explode(o)
    local cx, cy, cz = o.x, o.y, o.z
    local home = getCell():getGridSquare(math.floor(cx), math.floor(cy), cz)
    if not home then
        print(LOG .. "blast cancelled (square not loaded) zid=" .. tostring(o.zid))
        return
    end
    print(LOG .. "blast zid=" .. tostring(o.zid) .. " why=" .. tostring(o.why) .. string.format(" at %.1f,%.1f,%d", cx, cy, cz)
        .. " face=" .. tostring(o.face) .. "/" .. tostring(o.what))
    -- 1) 피해 대상: 태우면 문·창문이 사라지므로 먼저 판정한다
    local victims = {}
    for _, p in ipairs(allPlayers()) do
        if not p:isDead() and not p:getVehicle() and not KnoxProtect.safe(p) and math.floor(p:getZ()) == cz then
            local dx, dy = p:getX() - cx, p:getY() - cy
            local d = math.sqrt(dx * dx + dy * dy)
            if d <= R.BLAST_R then
                local walled = LosUtil.lineClearCollide(home:getX(), home:getY(), cz, math.floor(p:getX()), math.floor(p:getY()), cz, false)
                print(LOG .. "blast candidate player=" .. tostring(p:getUsername()) .. string.format(" d=%.2f", d) .. " walled=" .. tostring(walled))
                if not walled then victims[#victims + 1] = { p = p, d = d, dx = dx, dy = dy } end
            end
        end
    end
    -- 2) 막던 면 부수기 (태우기만 하면 탄 창틀·담장이 남아 길이 안 뚫린다)
    if o.face and o.zombie and o.what ~= "vehicle" then
        if not fireAllowed(home) then
            print(LOG .. "face kept (safehouse without fire)")
        elseif S.breakObstacles then
            local ok, err = pcall(S.breakObstacles, o.zombie, home:getX(), home:getY(), o.face)
            if not ok then print(LOG .. "face break failed err=" .. tostring(err)) end
        end
    end
    -- 3) 연소
    burnAround(cx, cy, cz)
    -- 4) 피해 + 자세 (슬래머 그라운드슬램과 같은 경로)
    for _, v in ipairs(victims) do
        local bx, by = unit(v.dx, v.dy)
        S.sendKnock({ ["pid"] = v.p:getOnlineID(), ["src"] = "ground", ["zid"] = o.zid,
                      ["bx"] = bx or o.fx, ["by"] = by or o.fy }, v.p, o.zombie)
        blastHurt(v.p, v.d)
    end
    -- 5) 로치, 소음
    local ok, err = pcall(spawnRoaches, cx, cy, cz)
    if not ok then print(LOG .. "roach spawn failed err=" .. tostring(err)) end
    addSound(nil, math.floor(cx), math.floor(cy), cz, R.NOISE_R, R.NOISE_R)
    -- 6) 연출
    R.sendAll("Burst", { ["zid"] = o.zid, ["x"] = cx, ["y"] = cy, ["z"] = cz }, o.zombie)
end

local function facing(z)
    local f = z:getForwardDirection()
    local fx, fy = unit(f:getX(), f:getY())
    return fx or 0, fy or 1
end

-- 부풀기가 끝난 살아 있는 럼블러
local function detonate(z, st)
    local x, y, zf = z:getX(), z:getY(), math.floor(z:getZ())
    local fx, fy = facing(z)
    _st[z] = nil
    _boom = _boom + 1
    local tag = _boom
    z:getModData()[R.BOOM_KEY] = tag
    -- 폭발 중심은 소유 클라가 알려 준 자리 (서버 좌표는 몇 칸 늦다). 시체는 서버 좌표 쪽에 생기므로 x, y 로 찾는다
    local bx, by = st.bx or x, st.by or y
    if st.bx then print(LOG .. string.format("blast centre from owner %.1f,%.1f (server %.1f,%.1f)", bx, by, x, y)) end
    local ok, err = pcall(explode, { x = bx, y = by, z = zf, fx = fx, fy = fy, zid = zidOf(z), zombie = z,
                                     why = st.why, face = st.face, what = st.what })
    if not ok then print(LOG .. "blast failed err=" .. tostring(err)) end
    if not z:isOnKillDone() then z:Kill(z:getAttackedBy()) end
    z:die()
    print(LOG .. "body removed=" .. tostring(removeBody(x, y, zf, tag)) .. " tag=" .. tag)
end

-- 즉사 대역 (12-24): 한 방에 죽으면 시체만 남아 부풀기를 보여 줄 수 없다. 같은 자리에 새 럼블러를 세워
-- 부풀기 단계로 바로 넣고, 그 대역이 평소처럼 터진다. 원래 시체는 클라가 숨기고 서버가 폭발 시각에 지운다.
-- 대역은 체력 감시를 하지 않는다(armed·spent). 대역마저 즉사하면 예전 방식(시체 자리에서 터짐)으로 끝낸다.
local function spawnStandIn(z, x, y, zf, fx, fy, ms, old)
    local z2 = KnoxVariantId.spawn(math.floor(x), math.floor(y), zf, R.KIND, nil)
    if not z2 then return nil end
    z2:setX(x)
    z2:setY(y)
    z2:setForwardDirection(fx, fy)
    z2:setNoTeeth(true)
    z2:getModData()[R.BOOM_KEY] = nil
    local st = { ph = PH.NONE, seq = 0, armed = true, spent = true, standin = true }
    _st[z2] = st
    _byZid[zidOf(z2)] = z2
    st.why = "killed outright"
    setPhase(z2, st, PH.SWELL, ms, "stand-in for zid=" .. tostring(zidOf(z)))
    st.bx, st.by = x, y
    st.face, st.what = old and old.face or nil, old and old.what or nil
    return z2
end

-- 즉사 (여유분까지 넘김): DEATH_SWELL_MS 뒤 폭발. 이미 부풀던 중이면 남은 시간만 기다린다
Events.OnZombieDead.Add(function(z)
    if not z or not R.isRumbler(z) or z:getModData()[R.BOOM_KEY] ~= nil then return end
    local st, ms = _st[z], R.DEATH_SWELL_MS
    if st and st.ph == PH.SWELL and st.untilMs then ms = math.max(0, math.min(ms, st.untilMs - now())) end
    _st[z] = nil
    _boom = _boom + 1
    z:getModData()[R.BOOM_KEY] = _boom
    local fx, fy = facing(z)
    local x, y, zf = z:getX(), z:getY(), math.floor(z:getZ())
    local sub = nil
    if not (st and st.standin) and ms >= R.STANDIN_MIN_MS then
        local ok, r = pcall(spawnStandIn, z, x, y, zf, fx, fy, ms, st)
        if ok then sub = r else print(LOG .. "stand-in spawn failed err=" .. tostring(r)) end
    end
    _dead[#_dead + 1] = { at = now() + ms, x = x, y = y, z = zf,
                          fx = fx, fy = fy, zid = zidOf(z), obj = z, tag = _boom, noBlast = sub ~= nil }
    print(LOG .. "killed outright, blast in " .. ms .. "ms zid=" .. tostring(zidOf(z)) .. " tag=" .. _boom
        .. " standIn=" .. tostring(sub and zidOf(sub)) .. " wasStandIn=" .. tostring(st ~= nil and st.standin == true))
    if sub then
        local args = { ["zid"] = zidOf(z), ["nz"] = zidOf(sub), ["x"] = x, ["y"] = y, ["z"] = zf, ["ms"] = ms, ["seq"] = _st[sub].seq }
        if not isServer() then args["nzObj"] = sub end   -- SP 는 onlineID 가 전부 -1 이라 객체로 넘긴다
        R.sendAll("DeadSwap", args, z)
    else
        R.sendAll("DeadSwell", { ["zid"] = zidOf(z), ["x"] = x, ["y"] = y, ["z"] = zf, ["ms"] = ms }, z)
    end
end)

local function deadTick(tnow)
    for i = #_dead, 1, -1 do
        local d = _dead[i]
        if tnow >= d.at then
            table.remove(_dead, i)
            d.why = "killed outright"
            if not d.noBlast then   -- 대역이 있으면 폭발은 대역이 한다. 여기서는 원래 시체만 지운다
                local ok, err = pcall(explode, d)
                if not ok then print(LOG .. "blast failed err=" .. tostring(err)) end
            end
            -- SP 는 쓰러지는 동작이 끝나야 시체가 생긴다. 아직이면 여기서 끝낸다 (표식으로 같은 좀비인지 확인)
            local z = d.obj
            if not isServer() and z:isDead() and z:getModData()[R.BOOM_KEY] == d.tag and not z:isOnDeathDone() then z:die() end
            print(LOG .. "body removed=" .. tostring(removeBody(d.x, d.y, d.z, d.tag)) .. " tag=" .. d.tag)
            return   -- 틱당 한 건
        end
    end
end

-- ── 보고 처리 ────────────────────────────────────────────────────────────────
R.serverHandler = function(command, player, args, zobj)
    args = args or {}
    local z = zobj or _byZid[tonumber(args["zid"]) or -1]
    local st = z and _st[z]
    local who = player and tostring(player:getUsername()) or "nil"
    if not st then
        print(LOG .. command .. " ignored: unknown rumbler zid=" .. tostring(args["zid"]) .. " from=" .. who)
        return
    end
    if tonumber(args["seq"]) ~= st.seq then
        print(LOG .. command .. " ignored: stale seq=" .. tostring(args["seq"]) .. " cur=" .. tostring(st.seq) .. " from=" .. who)
        return
    end
    if command == "Ram" then
        if st.ph ~= PH.ROLL or not player or player:isDead() or player:getVehicle() then return end
        local d = player:DistTo(z)   -- 기록용. 서버의 좀비 위치는 늦으므로 거리로 거절하지 않는다 (클라 판정을 믿는다)
        local dx, dy = unit(tonumber(args["dx"]), tonumber(args["dy"]))
        if not dx then dx, dy = facing(z) end
        st.dx, st.dy = dx, dy
        print(LOG .. "ram zid=" .. tostring(zidOf(z)) .. " victim=" .. who .. string.format(" serverDist=%.2f", d))
        setPhase(z, st, PH.OVER, R.OVER_MAX_MS, "ram " .. who)
        ramHurt(player)
    elseif command == "OverEnd" then
        if st.ph ~= PH.OVER then return end
        setPhase(z, st, PH.DOWN, R.DOWN_MAX_MS, "over end d=" .. tostring(args["d"]) .. " why=" .. tostring(args["why"]))
    elseif command == "Stuck" then
        if st.ph ~= PH.ROLL then return end
        local face, what = tostring(args["face"]), tostring(args["what"])
        if face ~= "N" and face ~= "S" and face ~= "E" and face ~= "W" then
            print(LOG .. "Stuck ignored: bad face=" .. face .. " from=" .. who)
            return
        end
        st.face, st.what, st.why = face, what, "stuck"
        setPhase(z, st, PH.SWELL, R.STUCK_SWELL_MS, "stuck face=" .. face .. " what=" .. what .. " by=" .. who)
    elseif command == "At" then
        if st.ph ~= PH.SWELL then return end
        local ax, ay = tonumber(args["x"]), tonumber(args["y"])
        if not ax or not ay then return end
        local ddx, ddy = ax - z:getX(), ay - z:getY()
        if ddx * ddx + ddy * ddy > R.RAM_CLAIM_MAX * R.RAM_CLAIM_MAX then
            print(LOG .. "At ignored: too far from server position from=" .. who)
            return
        end
        st.bx, st.by = ax, ay
    elseif command == "GotUp" then
        if st.ph ~= PH.DOWN then return end
        setPhase(z, st, PH.NONE, nil, "got up")
    else
        print(LOG .. "unknown command " .. tostring(command) .. " from=" .. who)
    end
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= R.NET then return end
    R.serverHandler(command, player, args, nil)
end)

-- ── 스캔·단계 진행 ───────────────────────────────────────────────────────────
local function scan(tnow)
    local cell = getCell()
    local zeds = cell and cell:getZombieList()
    if not zeds then return end
    local seen, byZid = {}, {}
    for i = 0, zeds:size() - 1 do
        local z = zeds:get(i)
        if z and not z:isDead() and R.isRumbler(z) then
            seen[z] = true
            byZid[zidOf(z)] = z
            if not z:isNoTeeth() then z:setNoTeeth(true) end
            if not _st[z] then
                _st[z] = { ph = PH.NONE, seq = 0, armed = false }
                -- 재사용된 좀비 객체에 지난 폭발 표식이 남아 있으면 지운다
                z:getModData()[R.BOOM_KEY] = nil
                print(LOG .. "tracking rumbler zid=" .. tostring(zidOf(z)) .. " hp=" .. string.format("%.2f", z:getHealth())
                    .. " state=" .. tostring(S.stateOf(z)))
            end
        end
    end
    for z, _ in pairs(_st) do
        if not seen[z] then
            _st[z] = nil
            print(LOG .. "untracked rumbler zid=" .. tostring(zidOf(z)) .. " (dead or unloaded)")
        end
    end
    _byZid = byZid
end

local function step(z, st, tnow)
    -- 체력: 클라 적용기가 "설정 + 여유분"을 넣은 걸 본 뒤부터 감시한다 (그 전엔 바닐라 체력이라 0 으로 오인한다)
    local hp = z:getHealth()
    if not st.armed then
        if hp > R.HP_BUFFER + 0.01 then
            st.armed = true
            print(LOG .. "armed zid=" .. tostring(zidOf(z)) .. " hp=" .. string.format("%.2f", hp - R.HP_BUFFER))
        end
    elseif not st.spent and hp <= R.HP_BUFFER then
        st.spent = true
        if st.ph == PH.SWELL then
            local left = math.min(st.untilMs - tnow, R.DEATH_SWELL_MS)
            st.untilMs = tnow + left
            print(LOG .. "health spent while swelling zid=" .. tostring(zidOf(z)) .. " left=" .. left .. "ms")
        else
            st.why = "health spent"
            setPhase(z, st, PH.SWELL, R.DEATH_SWELL_MS, st.why)
        end
        return
    end

    local ph = st.ph
    if ph ~= PH.NONE and tnow - (st.sentAt or 0) >= RESEND_MS then send(z, st) end

    if ph == PH.NONE then
        if st.armed and targetOf(z) and not isDown(z) then setPhase(z, st, PH.ROLL, nil, "target " .. tostring(targetOf(z):getUsername())) end
    elseif ph == PH.ROLL then
        local t = targetOf(z)
        if t then
            st.lostAt = nil
        else
            st.lostAt = st.lostAt or tnow
            if tnow - st.lostAt >= R.LOSE_TARGET_MS then
                setPhase(z, st, PH.NONE, nil, "target lost")
                return
            end
        end
    elseif ph == PH.OVER then
        if tnow >= st.untilMs then setPhase(z, st, PH.DOWN, R.DOWN_MAX_MS, "over timeout") end
    elseif ph == PH.DOWN then
        if tnow >= st.untilMs then
            setPhase(z, st, PH.NONE, nil, "down timeout")
        end
    elseif ph == PH.SWELL then
        if tnow >= st.untilMs then
            detonate(z, st)
            return true
        end
    end
end

Events.OnTick.Add(function()
    local tnow = now()
    dropTick()
    if tnow - _lastScan >= SCAN_MS then
        _lastScan = tnow
        scan(tnow)
    end
    if tnow - _lastTick < TICK_MS then return end
    _lastTick = tnow
    deadTick(tnow)
    -- 폭발이 _st 를 바꾸므로 목록을 먼저 뜬다. 폭발은 틱당 한 건.
    local list = {}
    for z, st in pairs(_st) do list[#list + 1] = { z, st } end
    for _, e in ipairs(list) do
        local z, st = e[1], e[2]
        if _st[z] == st then
            if z:isDead() then _st[z] = nil
            elseif step(z, st, tnow) then return end
        end
    end
end)
