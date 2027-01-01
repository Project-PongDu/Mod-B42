-- KnoxSlammerServer: 슬래머 돌진의 단계 결정·피해·장애물 파괴 (서버, SP 겸용).
-- 설계는 shared/KnoxSlammer.lua 머리 주석 참고.
--
-- [흐름]
--   2초마다 셀 좀비 목록에서 슬래머(modData KVVariant == "slammer")를 모으고,
--   0.1초마다 슬래머별 단계를 진행한다.
--     none     : 쿨다운이 끝났고 대상 플레이어가 0~S.TRIGGER_MAX칸(8), 같은 층, 사이가 트여 있고, 차에 타지 않았고
--                슬래머가 고정 가능한 애니메이션 상태(S.START_STATES)면 warn
--     warn     : 1.5초. 클라가 대상을 계속 바라본다. 끝나면 sprint (방향은 이때 대상 쪽으로 한 번 잡는다)
--     sprint   : 소유 클라 Arrive 보고(자기 쪽 위치로 S.CHARGE_DISTANCE 칸 도달)나 4초가 지나면 recovery.
--                서버 위치로도 재지만 소유 클라 패킷이 늦어 예비용이다(실측 18~26칸에서야 걸렸다)
--                피격자 클라 Hit 보고 -> 그 플레이어에게 피해. 돌진은 계속된다(여러 명 관통)
--                소유 클라 Crash 보고(부딪힌 칸 + 방향 [+ 차량 id]) -> 그 면의 장애물 전부 파괴(건물 벽·창문 제외)
--                + 차량이면 바닐라 crash() 피해 + crash(슬래머 넘어짐)
--     recovery : 0.833초 뒤 none (돌진 끝 직후 늦게 도착한 Hit 도 이 단계까지 받는다)
--     crash    : 1틱 뒤 none (넘어짐 이후는 바닐라 넉다운이 처리)
--     ground   : [12-09] 그라운드슬램. none 에서 대상(좀비 target -> 최근 대상 -> 3칸 안 바닥 플레이어)이 바닥 상태
--                (클라 PState 보고), 0~3칸, 같은 층, 사이 트임, 차량 아님, 그라운드 쿨타임 끝, 슬래머가
--                S.GROUND_START_STATES 면 시작. 대쉬슬램보다 먼저 본다(바닥 대상은 대쉬슬램에서 뺀다).
--                S.GROUND_CLIP_MS 뒤 none. 착지 명중은 대상 클라 GroundHit 보고 -> 상태별 확률 굴림.
--                소유 클라 GroundLand(길 막힘) -> 착지 반경 안 해머링으로 부술 수 있는 것 전부 파괴.
--   도어슬램: none 중 대상 클라 DoorHit 보고(바닐라 물기 관문 통과) -> 옆 밀치기 75% -> Knock 방송 ->
--     바닐라 무상처 굴림(①) -> 슬램 부상(옷 방어 ④ 포함). 바닐라 물기는 noTeeth 로 꺼져 있다.
--   취소: 단계 중 슬래머가 넘어졌거나, 예고 중 대상이 사라졌거나,
--   슬래머 애니메이션 상태가 그 단계 표(S.HOLD_STATES)에 없으면(울타리 넘기 등) none 으로 끊고
--   S.CANCEL_RETRY_MS 뒤 다시 시도한다.
--
-- [보고 검증] seq(돌진마다 증가)가 다르면 지난 돌진의 늦은 보고로 보고 버린다.
--   Hit 은 보낸 본인에게만 피해를 준다(다른 플레이어를 지정할 수 없다).
--   Crash 는 보낸 플레이어가 슬래머 40칸 안이고 부딪힌 칸이 슬래머와 같은 층일 때만 받는다
--   (원본 resolveClaimFace 와 같이 층만 본다. 서버 슬래머 위치는 늦게 따라와 가로 거리로 거르면
--   정상 충돌도 버려진다 -> 이전 'impact square too far' 로 파괴 0).
--   Arrive 는 sprint 중일 때만 받는다.

if isClient() then return end

require "KnoxSlammer"
require "KnoxBody"
require "KnoxClock"

local S  = KnoxSlammer
local PH = S.PH
local LOG = "[KnoxVariants][SlammerServer] "

local SCAN_MS        = 2000
local TICK_MS        = 100
local SPAWN_GRACE_MS = 2000    -- 처음 발견한 슬래머는 이만큼 기다린 뒤 돌진 후보
local CLAIM_RANGE    = 40      -- Crash 보고자와 슬래머의 최대 거리 (칸)
local THUMP_BIG      = 30000   -- IsoObject:Thump 이벤트 수 (short 범위 안)
local MAX_DESTROY_PASSES = 32  -- 한 면에 겹친 장애물(바리케이드+문 등)을 차례로 벗기는 최대 횟수
local SCRAP_SKILL_LEVEL = 0    -- 강제 제거한 가구의 재료 드롭 확률을 정하는 가상 분해 기술 레벨 (바닐라 10+레벨×10+baseChance %)


local _st        = {}   -- [zombie] = { phase, seq, untilMs, cooldownUntil, dx, dy, sx, sy, hit, groundCooldownUntil, ... }
local _pstate    = {}   -- [IsoPlayer] = { st = "floor"|"getup"|"standing", t }  클라 PState 보고 (MP)
local step   -- 아래에서 정의 (DoorEnd 처리에서 바로 부른다)
local LAST_TARGET_MS = 15000   -- 바닐라가 바닥 대상을 버려도(getShouldAttack) 그라운드슬램 대상으로 기억하는 시간
local GROUND_HIT_GRACE_MS = 1500  -- 그라운드슬램이 끝난 뒤에도 늦게 온 GroundHit·GroundLand 를 받는 시간
local _byZid     = {}   -- [onlineID] = zombie (MP 보고 매칭용)
local _seq       = 0
local _lastScan  = 0
local _lastTick  = 0

local function now() return KnoxClock.now() end

local function zidOf(z) return z:getOnlineID() end

local function norm(dx, dy)
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 0.0001 then return nil, nil end
    return dx / len, dy / len
end

-- 플레이어 슬램 상태: SP 는 직접, MP 서버는 클라가 보낸 마지막 PState (없으면 standing)
local function pstateOf(p)
    if not isServer() then return S.slamStateOf(p) end
    local r = _pstate[p]
    return r and r.st or "standing"
end

local function allPlayers()
    local list = {}
    if isServer() then
        local ps = getOnlinePlayers()
        if ps then
            for i = 0, ps:size() - 1 do list[#list + 1] = ps:get(i) end
        end
    else
        for i = 0, 3 do
            local p = getSpecificPlayer(i)
            if p then list[#list + 1] = p end
        end
    end
    return list
end

local function send(z, st, phase, reason)
    st.phase = phase
    local t = st.target
    S.sendPhase({
        ["zid"] = zidOf(z),
        ["ph"]  = phase,
        ["seq"] = st.seq,
        ["dx"]  = st.dx or 0,
        ["dy"]  = st.dy or 0,
        ["tid"] = t and t:getOnlineID() or -1,   -- 예고 중 바라볼 대상 (원본 TRACK_TARGET)
    }, z)
    print(LOG .. "phase zid=" .. tostring(zidOf(z)) .. " seq=" .. tostring(st.seq)
        .. " -> " .. phase .. " reason=" .. tostring(reason)
        .. " at " .. string.format("%.1f,%.1f", z:getX(), z:getY()))
end

-- 쓰러져 있는지: 서버는 소유 클라가 보낸 애니 상태(realState)로 판단한다.
-- 서버의 원격 좀비 isOnFloor 는 네트워크로 갱신되지 않는다 (NetworkZombieVariables.setBooleanVariables 는
-- isReanimatedPlayer 일 때만 setOnFloor). 강령술로 일어난 좀비는 서버 사본이 IsoDeadBody.reanimate 의
-- setOnFloor(true) 로 생겨 일어난 뒤에도 서버에선 계속 누운 것으로 남아, 돌진을 한 번도 시작하지 못했다.
local DOWN_STATES = { onground = true, falldown = true, getup = true, getdown = true,
                      fakedead = true, falling = true }
local function isDown(z)
    local st = S.stateOf(z)
    if st then return DOWN_STATES[st] == true end
    return z:isOnFloor() or z:isKnockedDown()
end

-- 돌진 대상: 좀비가 노리는 플레이어. 같은 층, 거리 범위, 사이가 트여 있어야 한다.
local function chargeTarget(z)
    local t = z:getTarget()
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() or KnoxProtect.safe(t) then return nil end
    local zz = math.floor(z:getZ())
    if math.floor(t:getZ()) ~= zz then return nil end
    local dx, dy = t:getX() - z:getX(), t:getY() - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    if d < S.TRIGGER_MIN or d > S.TRIGGER_MAX then return nil end
    if t:getVehicle() then return nil end
    if S.isDown(pstateOf(t)) then return nil end   -- 바닥·기상 중 대상은 그라운드슬램 몫
    -- lineClearCollide 는 막혀 있으면 true (LosUtil.java:191)
    if LosUtil.lineClearCollide(math.floor(z:getX()), math.floor(z:getY()), zz,
                                math.floor(t:getX()), math.floor(t:getY()), zz, false) then
        return nil
    end
    return t
end

local function startWarn(z, st, t, tnow)
    _seq = _seq + 1
    st.seq = _seq
    st.dx, st.dy = norm(t:getX() - z:getX(), t:getY() - z:getY())
    st.untilMs = tnow + S.WARN_MS
    st.hit = {}
    st.target = t
    send(z, st, PH.WARN, "target=" .. tostring(t:getUsername()) .. " state=" .. tostring(S.stateOf(z)))
end

local function startSprint(z, st, tnow)
    local t = st.target
    if t and not t:isDead() then
        local dx, dy = norm(t:getX() - z:getX(), t:getY() - z:getY())
        if dx then st.dx, st.dy = dx, dy end
    end
    st.target = nil
    st.sx, st.sy = z:getX(), z:getY()
    st.tx, st.ty = st.sx, st.sy   -- 식생 짓밟기 훑기 시작점
    st.untilMs = tnow + S.SPRINT_MAX_MS
    st.cooldownUntil = tnow + S.COOLDOWN_MS
    send(z, st, PH.SPRINT, "warn done")
end

local function toPhase(z, st, phase, ms, tnow, reason)
    st.untilMs = tnow + ms
    send(z, st, phase, reason)
end

local function toNone(z, st, reason)
    st.untilMs = nil
    st.target = nil
    send(z, st, PH.NONE, reason)
end

-- 중간 취소: none + CANCEL_RETRY 만큼 뒤 재시도
local function cancel(z, st, tnow, reason)
    st.cooldownUntil = math.max(st.cooldownUntil or 0, tnow + S.CANCEL_RETRY_MS)
    toNone(z, st, "cancel " .. reason)
end


-- ── 그라운드슬램 시작 ──────────────────────────────────────────────────────────
-- 대상 후보: 좀비 target -> 최근 대상(LAST_TARGET_MS 안, 바닐라 getShouldAttack 이 바닥 대상을 버리므로 자체 유지)
--   -> S.GROUND_TRIGGER_MAX 칸 안의 바닥 상태 플레이어 중 가장 가까운 것.
-- 반환: 대상, 거리, 막힌 이유(로그용)
local function groundOk(z, t)
    if not t or not instanceof(t, "IsoPlayer") or t:isDead() then return nil, "no target" end
    if KnoxProtect.safe(t) then return nil, "zombies dont attack option" end
    local zz = math.floor(z:getZ())
    if math.floor(t:getZ()) ~= zz then return nil, "other floor" end
    if t:getVehicle() then return nil, "vehicle" end
    local ps = pstateOf(t)
    if not S.isDown(ps) then return nil, "state " .. tostring(ps) end
    local dx, dy = t:getX() - z:getX(), t:getY() - z:getY()
    local d = math.sqrt(dx * dx + dy * dy)
    if d > S.GROUND_TRIGGER_MAX then return nil, string.format("dist %.1f", d) end
    if LosUtil.lineClearCollide(math.floor(z:getX()), math.floor(z:getY()), zz,
                                math.floor(t:getX()), math.floor(t:getY()), zz, false) then
        return nil, "blocked"
    end
    return d, nil
end

local function groundTarget(z, st, tnow)
    local cands = {}
    local t = z:getTarget()
    if t and instanceof(t, "IsoPlayer") then cands[#cands + 1] = t end
    if st.lastTarget and tnow - (st.lastTargetAt or 0) < LAST_TARGET_MS then cands[#cands + 1] = st.lastTarget end
    local near, nearD = nil, S.GROUND_TRIGGER_MAX + 1
    for _, p in ipairs(allPlayers()) do
        if S.isDown(pstateOf(p)) and not KnoxProtect.safe(p) then
            local d = z:DistTo(p)
            if d < nearD then near, nearD = p, d end
        end
    end
    if near then cands[#cands + 1] = near end
    local why = nil
    for _, c in ipairs(cands) do
        local d, w = groundOk(z, c)
        if d then return c, d, nil end
        why = why or w
    end
    return nil, nil, why
end

local function startGround(z, st, t, d, tnow)
    _seq = _seq + 1
    st.seq = _seq
    local dx, dy = nil, nil
    if d >= S.GROUND_HAND_REACH then dx, dy = norm(t:getX() - z:getX(), t:getY() - z:getY()) end
    if not dx then
        local f = z:getForwardDirection()
        dx, dy = norm(f:getX(), f:getY())
    end
    st.dx, st.dy = dx or 0, dy or 0
    st.gdx, st.gdy = st.dx, st.dy   -- 날아가는 방향 기준선 (발동 순간 슬래머 -> 대상)
    st.target = t
    st.lastTarget, st.lastTargetAt = t, tnow
    st.untilMs = tnow + S.GROUND_CLIP_MS
    st.groundHits = {}
    st.groundBroke = false
    st.groundCooldownUntil = st.untilMs + S.GROUND_COOLDOWN_MS
    send(z, st, PH.GROUND, "target=" .. tostring(t:getUsername()) .. " dist=" .. string.format("%.2f", d)
        .. " tstate=" .. tostring(pstateOf(t)) .. " state=" .. tostring(S.stateOf(z)))
end

-- ── 피해 ─────────────────────────────────────────────────────────────────────
-- 전체 체력(100)에서 S.HIT_DAMAGE 만큼 깎는다: BodyDamage:ReduceGeneralHealth(20).
--   전체 체력 = 100 - Σ(부위 손실 × 부위 가중치)(BodyDamage.java:2458). 가중치가 손 0.1 ~ 목 0.7 이라
--   한 부위에 AddDamage(20) 을 하면 전체 체력은 2~14 만 깎인다(이전 구현의 "이상한 수치").
--   ReduceGeneralHealth 는 20/17 을 부위마다 가중치로 나눠 깎아 합이 정확히 20 이 된다(BodyDamage.java:1060).
-- 부상: 전 부위(머리·목·사타구니 포함)에서 무작위 1~2곳, 같은 부위 중복 가능. 부위마다 부상 1개 + 통증:
--   목·사타구니 -> 깊은 상처 (바닐라 차량 충돌도 이 두 곳의 골절을 깊은 상처로 바꾼다)
--   그 외       -> S.FRACTURE_CHANCE % 골절, 나머지 깊은 상처
--                  바닐라 골절이 꺼진 서버(SandboxVars.BoneFracture=false)면 항상 깊은 상처
--   깊은 상처는 이후 바닐라 출혈 피해가 따로 계속 들어간다(지혈 전까지).
-- 서버에서 바꾸고 전 부위 syncBodyPart.
local function applyHit(player)
    if (player:isGodMod() or KnoxProtect.safe(player)) or player:isInvincible() then
        print(LOG .. "hit skipped (god/invincible) player=" .. tostring(player:getUsername()))
        return
    end
    local bd = player:getBodyDamage()
    if not bd then return end
    local before = bd:getOverallBodyHealth()
    local fracChance = S.FRACTURE_CHANCE
    local allowFracture = SandboxVars.BoneFracture
    local first = BodyPartType.ToIndex(BodyPartType.Hand_L)
    local last = BodyPartType.ToIndex(BodyPartType.MAX)   -- 미포함

    bd:ReduceGeneralHealth(S.HIT_DAMAGE)

    local count = ZombRand(1, 3)   -- 1~2
    local log = {}
    for _ = 1, count do
        local bpt = BodyPartType.FromIndex(ZombRand(first, last))
        local part = bpt and bd:getBodyPart(bpt)
        if part then
            part:setAdditionalPain(60)
            local injury
            if bpt == BodyPartType.Neck or bpt == BodyPartType.Groin then
                injury = "deep"
            elseif allowFracture and ZombRand(100) < fracChance then
                injury = "fracture"
            else
                injury = "deep"
            end
            if injury == "fracture" then
                part:setFractureTime(ZombRand(30, 51))
            else
                part:generateDeepWound()
            end
            log[#log + 1] = tostring(BodyPartType.ToString(bpt)) .. ":" .. injury
        end
    end
    for i = first, last - 1 do
        KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i)))
    end
    bd:calculateOverallHealth()
    print(LOG .. "hit applied player=" .. tostring(player:getUsername())
        .. " parts=" .. table.concat(log, ",") .. " health " .. string.format("%.1f -> %.1f", before, bd:getOverallBodyHealth()))
end


-- ── 슬램 부상 (그라운드슬램·도어슬램 공통, 12-09 기획) ─────────────────────────────
-- 전신 무작위 한 부위 -> 그 부위 옷의 긁힘 방어값(getBodyPartClothingDefense(part, false, false)) 확률로 막힘
--   막히면 옷에 구멍만(바닐라 막힘 처리와 같은 addHoleFromZombieAttacks), 피해·체력·통증 없음
--   안 막히면 addHole + 종류(S.SLAM_TYPES 긁힘 50 / 찢어짐 20 / 깊은 상처 15 / 골절 15) + 전체 체력 -S.SLAM_HEALTH + 통증 S.SLAM_PAIN
--   골절 예외: 바닐라 골절 꺼짐(SandboxVars.BoneFracture=false)이거나 목·사타구니면 깊은 상처 (대쉬슬램과 같음)
--   긁힘·찢어짐은 감염 없음(setScratched(true, true), setCut(true) 는 forceNoInfection 기본 true). 물림은 없다.
-- 반환: 로그 조각
local function slamInjury(player)
    if (player:isGodMod() or KnoxProtect.safe(player)) or player:isInvincible() then return "def=- part=- type=skip(god)" end
    local bd = player:getBodyDamage()
    if not bd then return "def=- part=- type=skip(no body)" end
    local first = BodyPartType.ToIndex(BodyPartType.Hand_L)
    local last = BodyPartType.ToIndex(BodyPartType.MAX)   -- 미포함
    local idx = ZombRand(first, last)
    local bpt = BodyPartType.FromIndex(idx)
    local part = bpt and bd:getBodyPart(bpt)
    if not part then return "def=- part=" .. tostring(idx) .. " type=skip(no part)" end
    local pname = tostring(BodyPartType.ToString(bpt))
    local defense = player:getBodyPartClothingDefense(idx, false, false)
    local droll = ZombRand(100)
    local defLog = "def=" .. droll .. "/" .. string.format("%.0f", defense)
    local blood = BloodBodyPartType.FromIndex(idx)
    if droll < defense then
        player:addHoleFromZombieAttacks(blood, true)
        pcall(function() player:syncVisuals() end)
        return defLog .. " part=" .. pname .. " type=blocked"
    end
    player:addHole(blood, true)
    local before = bd:getOverallBodyHealth()
    local troll = ZombRand(100)
    local kind = "scratch"
    for _, tt in ipairs(S.SLAM_TYPES) do
        if troll < tt[2] then kind = tt[1]; break end
    end
    local shown = kind
    if kind == "fracture" and (not SandboxVars.BoneFracture or bpt == BodyPartType.Neck or bpt == BodyPartType.Groin) then
        kind = "deep"
        shown = "fracture->deep"
    end
    if kind == "scratch" then
        part:setScratched(true, true)
    elseif kind == "cut" then
        part:setCut(true)
    elseif kind == "deep" then
        part:generateDeepWound()
    else
        part:setFractureTime(ZombRand(30, 51))
    end
    bd:ReduceGeneralHealth(S.SLAM_HEALTH)
    if part:getAdditionalPain() < S.SLAM_PAIN then part:setAdditionalPain(S.SLAM_PAIN) end
    for i = first, last - 1 do
        KnoxBody.syncPart(bd:getBodyPart(BodyPartType.FromIndex(i)))
    end
    bd:calculateOverallHealth()
    pcall(function() player:syncVisuals() end)
    return defLog .. " part=" .. pname .. " type=" .. shown .. " roll=" .. troll
        .. string.format(" health %.1f -> %.1f", before, bd:getOverallBodyHealth())
end

-- Java (int) 형변환과 같은 0 쪽 버림
local function trunc(v)
    if v >= 0 then return math.floor(v) end
    return -math.floor(-v)
end

-- 도어슬램 ① 다칠지 말지: 바닐라 BodyDamage.AddRandomDamageFromZombie(B42.22.2 BodyDamage.java:1256~)의 무상처 굴림만.
--   baseChance = 15 + 근접 보정 - (주변 공격 좀비 수 - 1) * 10, 두꺼운 피부 x1.3 / 얇은 피부 /1.3,
--   뒤 -15 (RearVulnerability 낮음 +15 / 보통 +7), 옆 -30 (낮음 +30 / 보통 +15). 굴림 > baseChance 면 다침.
--   바닐라의 끌려 쓰러짐(EndDeath)·② 긁힘/찢어짐·③ 물림 굴림은 하지 않는다.
local function injureChance(player, z)
    local base = 15 + player:getMeleeCombatMod()
    local side = player:testDotSide(z)
    local n = 1
    local ok, v = pcall(function() return player:getSurroundingAttackingZombies() end)
    if ok and v and v > 1 then n = v end
    base = base - (n - 1) * 10
    if player:hasTrait(CharacterTrait.THICK_SKINNED) then base = trunc(base * 1.3) end
    if player:hasTrait(CharacterTrait.THIN_SKINNED) then base = trunc(base / 1.3) end
    local rear = SandboxVars.RearVulnerability
    if side == "BEHIND" then
        base = base - 15
        if rear == 1 then base = base + 15 elseif rear == 2 then base = base + 7 end
    elseif side == "LEFT" or side == "RIGHT" then
        base = base - 30
        if rear == 1 then base = base + 30 elseif rear == 2 then base = base + 15 end
    end
    return base, side, n
end

-- ── 장애물 파괴 ───────────────────────────────────────────────────────────────
-- isCollidedN 등 중 돌진 방향과 가장 맞는 것)을 보고하면 그 칸의 그 면을 부순다.
--   PZ 는 북·서 면 오브젝트를 자기 칸에, 남·동 면 오브젝트를 이웃 칸에 둔다 -> boundary 칸.
--   후보: 문·창문·창문 바리케이드·넘을 수 있는 울타리·면 위의 모든 오브젝트·건너편 칸의 고체 오브젝트.
--   휘는 울타리(BentFences, 바닐라 server/Items/BentFences.lua 에 등록된 철망·철제·나무 울타리 등)는
--   같은 방향으로 bendFence 를 거듭 불러 단계를 올리고, 마지막 단계에서 바닐라 swapTiles 가 무너뜨린다(collapse).
--   [12-07] 한 번 충돌에 다 무너질 때까지 휜다(이전: 한 단계만). 해머링도 12-31 부터 같다. [12-07] smashFence(obj, dir) 는 쓰지 않는다: index -1 로 부르면 휜 스프라이트가
--   기본 단계 목록에 없어 getTileIndex 가 -1 -> resetFence 로 울타리를 원상복구하고 엉뚱한 칸을 본다(BentFences.java:459).
--   반대편에서 휜 울타리는 그쪽 방향으로 마저 휜다(같은 방향 엔트리가 없으면 bendFence 가 아무것도 안 한다).
--   그 밖에는 getThumpableFor 가 고른 것(바리케이드가 있으면 바리케이드 먼저)을 부수고 다음 것을 다시 고른다.
--   문은 setHealth(0) + Thump, 나머지는 Thump(30000).
--   부서지는 울타리(BrokenFences, 바닐라 server/Items/BrokenFences.lua: 낮은 검은 철제·흰 나무·철망·
--   나무 울타리, 높은 콘크리트·철망·철제·나무 담장 등) 중 위 두 경로에 안 걸리는 맵 기본 오브젝트는
--   destroyFence 로 부순다. [원본과 다름] 바닐라에선 걷는 좀비의 getThumpableFor 가 이걸 nil 로 줘서
--   (기어가는 좀비만 대상, IsoObject.java:6057) 차량 충돌·기는 좀비와 같은 함수라
--   부서진 스프라이트·잔해·옆 칸 손상·소리·전송까지 바닐라가 처리한다(BrokenFences.java:169).
-- BentFences 의 휘기·무너뜨리기는 자체적으로 transmitUpdatedSprite/transmitRemoveItemFromSquare 한다.
local DIRS = {
    N = { name = "N", dx = 0,  dy = -1, north = true,  iso = IsoDirections.N, edge = GridSquareEdgeFacingDirection.NORTH_SOUTH },
    S = { name = "S", dx = 0,  dy = 1,  north = true,  iso = IsoDirections.S, edge = GridSquareEdgeFacingDirection.NORTH_SOUTH },
    E = { name = "E", dx = 1,  dy = 0,  north = false, iso = IsoDirections.E, edge = GridSquareEdgeFacingDirection.EAST_WEST },
    W = { name = "W", dx = -1, dy = 0,  north = false, iso = IsoDirections.W, edge = GridSquareEdgeFacingDirection.EAST_WEST },
}

local function spriteOf(o)
    local spr = o and o:getSprite()
    return spr and spr:getName() or tostring(o and o:getObjectName())
end

local function onFace(o, north)
    local pr = o:getProperties()
    if not pr then return false end
    if north then
        return pr:has(IsoFlagType.collideN) or pr:has(IsoFlagType.HoppableN) or pr:has(IsoFlagType.TallHoppableN)
    end
    return pr:has(IsoFlagType.collideW) or pr:has(IsoFlagType.HoppableW) or pr:has(IsoFlagType.TallHoppableW)
end

-- 바닥과 물은 "길을 막는 물체"가 아니다: 부수지도 지우지도 않는다.
-- 물 타일은 바닥 오브젝트 자체가 solidtrans 를 갖고 있다 (엔진 IsoGridSquare.RecalcProperties 가 물 스프라이트의 solidtrans 를 다른 물체의 것과
-- 따로 세고, 물 위에 다른 바닥이 깔리면 칸에서 그 플래그를 뗀다. hasFloorOverWater = water 이면서 solidtrans 가 아님).
-- 이걸 가구로 보고 강제 제거하면 물 바닥이 통째로 지워져 그 칸이 검은 구멍으로 남고 저장된다.
-- [2027-01-01 사고] 컬티스트 랫스웜이 물가를 지날 때마다 파도가 덮은 칸의 옆 칸에서 연못 타일이 지워졌다 (아래 collect 가 맞은편 칸의 solidTile 을 모은다)
local function isGround(o, pr)
    return pr:has(IsoFlagType.water) or pr:has(IsoFlagType.solidfloor) or (instanceof(o, "IsoThumpable") and o:isFloor())
end

local _groundLogged = false

local function solidTile(o)
    local pr = o:getProperties()
    if not pr then return false end
    if isGround(o, pr) then
        if not _groundLogged and (pr:has(IsoFlagType.solid) or pr:has(IsoFlagType.solidtrans)) then
            _groundLogged = true
            local sq = o:getSquare()
            print(LOG .. "ground tile kept: water or floor is not an obstacle obj=" .. spriteOf(o)
                .. (sq and (" at " .. sq:getX() .. "," .. sq:getY() .. "," .. sq:getZ()) or "") .. " (logged once per session)")
        end
        return false
    end
    return pr:has(IsoFlagType.solid) or pr:has(IsoFlagType.solidtrans) or o:isMovedThumpable()
end

-- ── 강제 제거 (사용자 지시 12-07: 돌진 경로의 무적 가구·담장·울타리는 전부 파괴) ─────────────
-- 바닐라 경로(휘기·부서짐·Thump)로 안 부서지거나 진전이 없으면 칸에서 지운다.
-- 제외: 건물 벽(벽 플래그가 있고 양쪽 칸 중 하나가 건물 안) — 집에 구멍은 내지 않는다(사용자 결정).
--       바닥·물(isGround) — 길을 막는 물체가 아니다. 지우면 검은 구멍이 남는다.
--       창문(IsoWindow) — Thump 로 깨지는 것까지만. 지우면 건물 벽에 빈 창틀만 남는다.
-- 플레이어 건축물(IsoThumpable)은 건물 안이라도 제외하지 않는다(해머링과 같이 즉시 파괴).
local function isBuildingWall(o, face)
    if instanceof(o, "IsoThumpable") then return false end
    local pr = o:getProperties()
    if not pr then return false end
    local wall = o:getType() == IsoObjectType.wall
        or pr:has(IsoFlagType.WallN) or pr:has(IsoFlagType.WallW) or pr:has(IsoFlagType.WallNW)
        or pr:has(IsoFlagType.WallNTrans) or pr:has(IsoFlagType.WallWTrans)
    if not wall then return false end
    return face.sq:getBuilding() ~= nil or face.op:getBuilding() ~= nil
end

local function forceable(o, face)
    if instanceof(o, "IsoWindow") then return false end
    local pr = o:getProperties()
    if pr and isGround(o, pr) then return false end   -- 바닥·물은 어느 경로로 후보가 됐든 지우지 않는다
    return not isBuildingWall(o, face)
end

-- 길을 막는 것만 강제 제거 대상 (다 무너진 울타리처럼 지나갈 수 있는 잔해는 남긴다)
local function blocks(o, face)
    local pr = o:getProperties()
    if not pr then return false end
    if solidTile(o) then return true end
    if face.dir.north then
        return pr:has(IsoFlagType.collideN) or pr:has(IsoFlagType.HoppableN) or pr:has(IsoFlagType.TallHoppableN)
    end
    return pr:has(IsoFlagType.collideW) or pr:has(IsoFlagType.HoppableW) or pr:has(IsoFlagType.TallHoppableW)
end

-- 지우기 전에 컨테이너(가구 서랍 등) 안 아이템을 바닥에 쏟는다
local function dropContents(o, sq)
    local n = 0
    local cc = o:getContainerCount()
    for ci = 0, cc - 1 do
        local cont = o:getContainerByIndex(ci)
        if cont then
            local items = cont:getItems()
            local list = {}
            for i = 0, items:size() - 1 do list[#list + 1] = items:get(i) end
            for _, it in ipairs(list) do
                cont:Remove(it)
                sq:AddWorldInventoryItem(it, ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9), 0)
                n = n + 1
            end
        end
    end
    return n
end

-- 울타리류 ThumpSound -> 바닐라 붕괴음 (BentFences.bendFence 마지막 단계 / BrokenFences.destroyFence 와 같은 이름)
local FENCE_COLLAPSE_SOUND = {
    ZombieThumpChainlinkFence = "ZombieThumpChainlinkFenceDamageCollapse",
    ZombieThumpMetalPoleFence = "ZombieThumpMetalPoleFenceDamageCollapse",
    ZombieThumpWood           = "ZombieThumpWoodCollapse",
}

-- [12-08] getBreakSound 는 IsoThumpable·IsoDoor 에만 있다(B42 디컴파일 확인). 맵 가구·담장 같은 일반 IsoObject 는
-- 이전 pcall 이 실패해 무음이었다. 순서: getBreakSound(해당 타입만) -> 울타리 붕괴음(ThumpSound) ->
-- IsoThumpable.GetBreakFurnitureSound(스프라이트 재질별, 바닐라 Lua 도 쓰는 static) -> BreakObject.
local function breakSoundOf(t)
    if instanceof(t, "IsoThumpable") or instanceof(t, "IsoDoor") then
        local name = t:getBreakSound()
        if name and name ~= "" then return name end
    end
    local props = t:getProperties()
    local thump = props and props:get("ThumpSound")
    if thump and FENCE_COLLAPSE_SOUND[thump] then return FENCE_COLLAPSE_SOUND[thump] end
    local spr = t:getSprite()
    if spr and IsoThumpable and IsoThumpable.GetBreakFurnitureSound then
        local name = IsoThumpable.GetBreakFurnitureSound(spr)
        if name and name ~= "" then return name end
    end
    return "BreakObject"
end

-- 반환: 재생한 소리 이름 (로그용, 못 틀면 nil)
local function playBreakSound(t, sq)
    if not sq then return nil end
    local name = breakSoundOf(t)
    if isServer() then
        playServerSound(name, sq)
    else
        getSoundManager():PlayWorldSound(name, sq, 0.2, 20.0, 1.0, true)
    end
    return name
end

-- getHealth 는 아래 타입에만 있다(B42 디컴파일 확인). 울타리 같은 일반 IsoObject 에 부르면 예외가 나고,
-- pcall 로 잡아도 Kahlua 가 스택 트레이스를 로그에 덤프하므로 타입을 먼저 본다.
local function hpOf(o)
    if instanceof(o, "IsoBarricade") or instanceof(o, "IsoDoor") or instanceof(o, "IsoThumpable")
        or instanceof(o, "IsoWindow") then
        return o:getHealth()
    end
    return nil
end

-- [12-09] 강제 제거하는 맵 가구·담장은 바닐라 분해(Disassemble) 재료를 바닥에 떨군다.
-- 바닐라 ISMoveableSpriteProps:getScrapItemsList(재질 Material/2/3별 ISMoveableDefinitions 스크랩 정의)로 목록을 만들고
-- addAllScrapItemsToSquare 로 떨군다. 확률은 원래 분해하는 캐릭터의 기술(getChanceByDef)인데 슬래머엔 캐릭터가 없으므로
-- 인스턴스에서 getChanceByDef 를 덮어 SCRAP_SKILL_LEVEL 기준 같은 공식을 쓴다. 다 실패하면 바닐라처럼 unusableItem(못 쓰는 나무 등).
-- 분해 불가(CanScrap 없음) 타일은 떨구지 않는다. IsoThumpable(플레이어 건축물)은 destroy() 가 바닐라 onDestroy 로
-- 건축 재료 절반을 떨구고, 문은 IsoDoor.destroy 가, 나무는 toppleTree 가, 부서지는 울타리는 destroyFence 가 각자 떨군다.
-- 반환: 떨군 개수(usable, unusable), 실패 이유
local function dropScrap(o, sq)
    if not ISMoveableSpriteProps or not ISMoveableDefinitions then return 0, 0, "no-moveables" end
    local props = ISMoveableSpriteProps.fromObject(o)
    if not props or not props.canScrap then return 0, 0, "no-scrap" end
    props.getChanceByDef = function(_, def)
        local c = 10 + SCRAP_SKILL_LEVEL * 10 + ((def and def.baseChance) or 0)
        if c < 0 then c = 0 end
        if c > 100 then c = 100 end
        return c
    end
    local list = props:getScrapItemsList(nil)
    if not list then return 0, 0, "no-material" end
    local nu, nx = #list.usable, #list.unusable
    if nu + nx == 0 then return 0, 0, "empty" end
    props:addAllScrapItemsToSquare(sq, list)
    return nu, nx, nil
end

-- 반환: 결과 종류 (로그용)
local function forceRemove(o)
    local sq = o:getSquare()
    if not sq then return "force-no-square" end
    local snd = " snd=" .. tostring(playBreakSound(o, sq))
    if instanceof(o, "IsoThumpable") then
        o:destroy()
        return "force-destroy" .. snd
    end
    local dropped = dropContents(o, sq)
    local ok, nu, nx, why = pcall(dropScrap, o, sq)
    local scrap
    if not ok then
        scrap = " scrap=error(" .. tostring(nu) .. ")"
    elseif why then
        scrap = " scrap=" .. why
    else
        scrap = " scrap=" .. nu .. "+" .. nx .. "junk"
    end
    sq:transmitRemoveItemFromSquare(o)
    return (dropped > 0 and ("force-remove(drop " .. dropped .. ")") or "force-remove") .. snd .. scrap
end

local function collect(face)
    local list, seen = {}, {}
    local function add(o)
        if o and not seen[o] then
            seen[o] = true
            list[#list + 1] = o
        end
    end
    local sq, op, bd, north = face.sq, face.op, face.bd, face.dir.north
    add(sq:getDoorTo(op))
    add(sq:getWindowTo(op))
    add(sq:getWindowThumpableTo(op))
    add(sq:getHoppableThumpableTo(op))
    add(sq:getHoppableTo(op))
    add(bd:getThumpable(north))
    add(bd:getThumpableWall(north))
    add(bd:getHoppableWall(north))
    local objs = bd:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if onFace(o, north) then add(o) end
    end
    objs = op:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if solidTile(o) then add(o) end
    end
    return list
end

-- 이번 패스에 부술 것. 반환: 대상, 후보 목록
local function topTarget(face, z, skip)
    local bf = BentFences.getInstance()
    local cands = collect(face)
    for _, c in ipairs(cands) do
        if c:getObjectIndex() ~= -1 and not (skip and skip[c]) then
            if bf:isUnbentObject(c, face.dir.edge) then   -- 기본~마지막 직전 단계. 다 무너진 것은 대상 아님
                return c, cands
            end
            local t = c:getThumpableFor(z)
            if t then return t, cands end
            if BrokenFences.getInstance():isBreakableObject(c) then return c, cands end
        end
    end
    return nil, cands
end

local OPPOSITE = { N = "S", S = "N", E = "W", W = "E" }

local function destroyOne(t, z, dir)
    local bf = BentFences.getInstance()
    if bf:isUnbentObject(t, dir.edge) then
        local before = spriteOf(t)
        bf:bendFence(t, dir.iso)
        if t:getObjectIndex() ~= -1 and spriteOf(t) == before then
            -- 반대편에서 휜 울타리: 같은 방향 엔트리가 없어 그대로다. 휜 방향으로 마저 휜다
            local back = DIRS[OPPOSITE[dir.name]]
            bf:bendFence(t, back.iso)
            if t:getObjectIndex() ~= -1 and spriteOf(t) == before then
                return "bend-fence-stuck"
            end
            return "bend-fence-back"
        end
        return "bend-fence"
    end
    if instanceof(t, "IsoDoor") then
        t:setHealth(0)
        t:Thump(z, 1)
        return "door"
    end
    if not instanceof(t, "IsoThumpable") and BrokenFences.getInstance():isBreakableObject(t) then
        BrokenFences.getInstance():destroyFence(t, dir.iso)
        return "break-fence"
    end
    t:Thump(z, THUMP_BIG)
    return "thump"
end

-- 반환: 부순 수
-- [12-07 전부 파괴] 휘는 울타리도 충돌 1번에 다 무너질 때까지 휜다(이전: 1단계). 바닐라 경로가 진전이 없으면
-- (같은 오브젝트·같은 스프라이트·체력 그대로) forceRemove. 바닐라 대상이 더 없으면 남은 후보 중
-- 길을 막는 것(blocks)을 강제 제거한다. 건물 벽·창문은 강제 제거하지 않는다(forceable).
local function breakObstacles(z, hx, hy, dirName, quiet)
    local dir = DIRS[dirName or ""]
    local fz = math.floor(z:getZ())
    if not dir then
        print(LOG .. "break skipped: no wall face dir=" .. tostring(dirName) .. " (vehicle or corner)")
        return 0
    end
    local cell = getCell()
    local sq = cell:getGridSquare(hx, hy, fz)
    local op = cell:getGridSquare(hx + dir.dx, hy + dir.dy, fz)
    if not sq or not op then
        print(LOG .. "break skipped: square not loaded at " .. tostring(hx) .. "," .. tostring(hy) .. " dir=" .. dirName)
        return 0
    end
    local face = { sq = sq, op = op, bd = (dirName == "S" or dirName == "E") and op or sq, dir = dir }

    local done, skip = {}, {}
    local broken = 0
    local names = {}
    for _, c in ipairs(collect(face)) do names[#names + 1] = spriteOf(c) end   -- 부수기 전 이름

    for _ = 1, MAX_DESTROY_PASSES do
        local t = topTarget(face, z, skip)
        if t then
            local spr, hp = spriteOf(t), hpOf(t)
            local ok, kind = pcall(destroyOne, t, z, dir)
            if not ok then
                print(LOG .. "break failed obj=" .. tostring(spr) .. " err=" .. tostring(kind))
                kind = "error"
            end
            local stuck = t:getObjectIndex() ~= -1 and spriteOf(t) == spr
            if stuck and hp then
                local h1 = hpOf(t)
                if h1 and h1 < hp then stuck = false end   -- 바리케이드 판자가 빠지는 중
            end
            if stuck then
                if forceable(t, face) then
                    kind = tostring(kind) .. "+" .. forceRemove(t)
                else
                    skip[t] = true
                    kind = tostring(kind) .. "+kept"
                end
            end
            broken = broken + 1
            done[#done + 1] = tostring(kind) .. ":" .. tostring(spr)
        else
            -- 바닐라 대상 없음: 남은 후보 중 길을 막는 것을 강제 제거
            local left = nil
            for _, c in ipairs(collect(face)) do
                if c:getObjectIndex() ~= -1 and not skip[c] and blocks(c, face) then
                    if forceable(c, face) then
                        left = c
                        break
                    end
                    skip[c] = true
                end
            end
            if not left then break end
            local spr = spriteOf(left)
            local ok, kind = pcall(forceRemove, left)
            if not ok then
                print(LOG .. "force remove failed obj=" .. tostring(spr) .. " err=" .. tostring(kind))
                skip[left] = true
                kind = "force-error"
            end
            broken = broken + 1
            done[#done + 1] = tostring(kind) .. ":" .. tostring(spr)
        end
    end

    local kept = {}
    for o, _ in pairs(skip) do kept[#kept + 1] = spriteOf(o) end
    if quiet and broken == 0 then return 0 end   -- 컬티스트 랫스웜이 칸마다 부른다: 부순 게 없으면 로그를 안 남긴다
    print(LOG .. "break at " .. hx .. "," .. hy .. "," .. fz .. " dir=" .. dirName
        .. " candidates=" .. #names .. " [" .. table.concat(names, ",") .. "]"
        .. " broken=" .. broken .. " [" .. table.concat(done, ",") .. "]"
        .. " kept=" .. #kept .. " [" .. table.concat(kept, ",") .. "]")
    return broken
end
-- 럼블러 폭발(server/KnoxRumblerServer.lua)이 막던 면을 부술 때, 컬티스트(server/KnoxCultistServer.lua)의 랫스웜·스파우트가 같이 쓴다
S.breakObstacles = breakObstacles

-- ── 차량 충돌 ────────────────────────────────────────────────────────────────
-- 바닐라 BaseVehicle:crash(amount, front) 재활용(사용자 결정 12-07). 서버에서 부르면 앞/뒤 부품 피해·
-- 탑승자 피해·충돌음을 바닐라가 처리하고 부품 상태도 전송한다(VehiclePart.damage -> transmitPartCondition).
-- 앞/뒤: 슬래머가 차의 로컬 좌표에서 앞(+z)에 있으면 front. 옆면 개념은 바닐라에 없다.
-- 바닐라 crash 는 뒤쪽일 때 배율로 한 번 더 나눈다(BaseVehicle.java:4765) -> 뒤쪽은 배율을 곱해 앞과 같게 맞춘다.
local CRASH_MODIFIER = { 1.9, 1.6, 1.3, 1.1, 0.9 }   -- 샌드박스 CarDamageOnImpact 1~5 (BaseVehicle.crash 의 switch)

local function crashVehicle(z, vid)
    local v = vid and vid >= 0 and getVehicleById(vid) or nil
    if not v then
        print(LOG .. "vehicle crash skipped: no vehicle vid=" .. tostring(vid))
        return false
    end
    local d = z:DistTo(v)
    if d > S.VEHICLE_CLAIM_RANGE then
        print(LOG .. "vehicle crash skipped: too far vid=" .. tostring(vid) .. " dist=" .. string.format("%.1f", d))
        return false
    end
    local lp = v:getLocalPos(z:getX(), z:getY(), z:getZ(), Vector3f.new())
    local front = lp:z() >= 0
    local amount = S.VEHICLE_CRASH
    if not front then
        local opt = SandboxVars.CarDamageOnImpact or 3
        amount = amount * (CRASH_MODIFIER[opt] or 1.3)
    end
    v:crash(amount, front)
    print(LOG .. "vehicle crash vid=" .. tostring(vid) .. " script=" .. tostring(v:getScriptName())
        .. " front=" .. tostring(front) .. " amount=" .. string.format("%.1f", amount)
        .. " localZ=" .. string.format("%.2f", lp:z()) .. " dist=" .. string.format("%.1f", d))
    return true
end

-- ── 돌진 경로 식생 짓밟기 ─────────────────────────────────────────────────────
-- [12-08 사용자 결정] 돌진(SPRINT) 중 지나간 칸의 "전력질주 불가 타일"을 전부 없앤다. 판정은 바닐라
-- IsoGameCharacter.isInTrees2 + IsoPlayer 의 무너진 울타리 검사와 같은 대상:
--   나무(IsoTree, 크기 무관) -> toppleTree(슬래머): FallingTree 소리·통나무 드롭·점보 그루터기까지 바닐라가 처리
--   덤불(isBush: f_bushes_1 타일셋 또는 Bush 속성) + canBeCut 식생 -> 칸에서 제거 + BreakPlant
--   생울타리(오브젝트 속성 Movement=HedgeLow/HedgeHigh) -> 칸에서 제거 + BreakPlant
--   무너진 울타리(BentFences:getCollapsedFence) -> 칸에서 제거 + breakSoundOf
-- 서버 좀비 위치는 소유 클라보다 늦게 따라오므로 TICK_MS 마다 지난 위치~현재 위치 선분을 TRAMPLE_STEP 간격으로 훑는다.
local TRAMPLE_STEP = 0.25
local TRAMPLE_PLANT_SOUND = "BreakPlant"

local function isHedge(o)
    local mv = o:getProperties():get("Movement")
    return mv ~= nil and (string.lower(mv) == "hedgelow" or string.lower(mv) == "hedgehigh")
end

local function playNamed(name, sq)
    if isServer() then
        playServerSound(name, sq)
    else
        getSoundManager():PlayWorldSound(name, sq, 0.2, 20.0, 1.0, true)
    end
end

-- 반환: 지운 것 목록 (로그용 문자열 배열)
local function trampleSquare(sq, z)
    local done = {}
    local tree = sq:getTree()
    if tree then
        local spr = spriteOf(tree)
        -- owner 를 넘겨야 SP(GameServer.server=false)에서도 FallingTree 가 난다. 서버에선 owner 무시하고 월드 소리
        local ok, err = pcall(function() tree:toppleTree(z) end)
        done[#done + 1] = (ok and "tree:" or ("tree-error(" .. tostring(err) .. "):")) .. tostring(spr)
    end
    local collapsed = BentFences.getInstance():getCollapsedFence(sq)
    local list = {}
    local objs = sq:getObjects()
    for i = 0, objs:size() - 1 do
        local o = objs:get(i)
        if o and o ~= tree then
            if o == collapsed then
                list[#list + 1] = { o, "collapsed-fence" }
            elseif o:isBush() or o:getProperties():has(IsoFlagType.canBeCut) then
                list[#list + 1] = { o, "bush" }
            elseif isHedge(o) then
                list[#list + 1] = { o, "hedge" }
            end
        end
    end
    for _, e in ipairs(list) do
        local o, kind = e[1], e[2]
        if o:getObjectIndex() ~= -1 then
            local spr = spriteOf(o)
            local snd = kind == "collapsed-fence" and breakSoundOf(o) or TRAMPLE_PLANT_SOUND
            playNamed(snd, sq)
            sq:transmitRemoveItemFromSquare(o)
            local drop = ""
            if kind ~= "collapsed-fence" then
                -- [12-09] 바닐라 덤불 베기(ISRemoveBush:complete)와 같은 드롭: 나뭇가지 50%, 잔가지 100%
                local n = 1
                sq:AddWorldInventoryItem("Base.Twigs", ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9), 0)
                if ZombRand(2) == 0 then
                    sq:AddWorldInventoryItem("Base.TreeBranch2", ZombRandFloat(0.1, 0.9), ZombRandFloat(0.1, 0.9), 0)
                    n = n + 1
                end
                drop = "(drop " .. n .. ")"
            end
            done[#done + 1] = kind .. drop .. ":" .. tostring(spr)
        end
    end
    return done
end

-- st.tx, st.ty: 지난번까지 훑은 위치 (startSprint 에서 시작점으로 둔다)
local function trampleSweep(z, st)
    local x1, y1 = z:getX(), z:getY()
    local x0, y0 = st.tx or x1, st.ty or y1
    st.tx, st.ty = x1, y1
    local fz = math.floor(z:getZ())
    local dx, dy = x1 - x0, y1 - y0
    local len = math.sqrt(dx * dx + dy * dy)
    local n = math.max(1, math.ceil(len / TRAMPLE_STEP))
    local cell = getCell()
    local seen = {}
    for i = 0, n do
        local px, py = math.floor(x0 + dx * i / n), math.floor(y0 + dy * i / n)
        local key = px .. "," .. py
        if not seen[key] then
            seen[key] = true
            local sq = cell:getGridSquare(px, py, fz)
            if sq then
                local ok, done = pcall(trampleSquare, sq, z)
                if not ok then
                    print(LOG .. "trample failed at " .. key .. "," .. fz .. " err=" .. tostring(done))
                elseif #done > 0 then
                    print(LOG .. "trample zid=" .. tostring(zidOf(z)) .. " at " .. key .. "," .. fz
                        .. " removed=" .. #done .. " [" .. table.concat(done, ",") .. "]")
                end
            end
        end
    end
end

-- ── 문 두드리기 해머링: 확정 즉시 파괴 ──────────────────────────────────────────
-- 슬래머가 thump 상태(문·바리케이드·창문·건축물에 막혀 두드림)면 해머링 클립(AnimSets/zombie/thump/
-- KnoxSlammer_Thump.xml)이 돈다. 소유 클라가 주먹이 닿는 시각마다 ThumpHit 를 보내고(client/KnoxVariants/slammer.lua),
-- 서버는 받는 즉시 대상을 부순다(사용자 지시 12-07: 확률 없음). 부서지면 모든 클라에 ThumpBroken(꼬리 클립).
--   검증: 돌진 단계가 아님, 보고자가 CLAIM_RANGE 안, 같은 슬래머 보고 간격 S.THUMP_HIT_MIN_GAP_MS 이상.
--   서버의 thump 상태(getRealState)는 소유 클라 패킷보다 늦어서 조건으로 쓰지 않는다.
--   대상 찾기: 서버 좀비의 getThumpTarget 은 비어 있을 수 있다(ThumpPacket.processServer 는 중계만 하고
--   서버 사본에 대상을 세우지 않는다). 그래서 슬래머가 선 칸의 네 면을 바라보는 방향 순으로 보고
--   돌진 파괴와 같은 topTarget(바리케이드 먼저)으로 첫 대상을 고른다.
--   부수기: 돌진 파괴와 같은 breakObstacles 로 그 면을 한 번에 다 부순다(바리케이드 + 문 등. 사용자 지시 12-31. 전에는 맨 앞 대상 하나만).
--   하나만 부수는 쪽(breakThumpTarget)은 그라운드슬램과 스콜피아의 벽 내려찍기(S.breakFront)가 쓴다: 그 대상 하나를 끝까지 부순다
--   (바리케이드는 판자를 전부, 그 뒤의 문은 남긴다). 바리케이드처럼 체력이 줄며 남아 있으면 다시 친다.
--   건축물(IsoThumpable)은 샌드박스 ThumpOnConstruction 이 꺼져 있으면 Thump 가 아무것도 안 하므로
--   직접 destroy() 하고 부서지는 소리를 낸다(사용자 지시: 건축물도 즉시 파괴).
local THUMP_FACES = { "N", "S", "E", "W" }


-- 좀비가 선 칸의 네 면. 바라보는 방향과 가까운 면부터. (vx, vy) 를 주면 서버가 아는 방향 대신 그 방향으로 본다
local function thumpFaces(z, vx, vy)
    local sq = z:getCurrentSquare()
    if not sq then return {} end
    local cell = getCell()
    local fz = sq:getZ()
    local fwd = z:getForwardDirection()
    local fx, fy = vx or fwd:getX(), vy or fwd:getY()
    local list = {}
    for _, name in ipairs(THUMP_FACES) do
        local dir = DIRS[name]
        local op = cell:getGridSquare(sq:getX() + dir.dx, sq:getY() + dir.dy, fz)
        if op then
            list[#list + 1] = { sq = sq, op = op, bd = (name == "S" or name == "E") and op or sq, dir = dir,
                                name = name, dot = fx * dir.dx + fy * dir.dy }
        end
    end
    table.sort(list, function(a, b) return a.dot > b.dot end)
    return list
end

-- 대상 하나를 끝까지 부순다. 반환: 결과 문자열
local function breakThumpTarget(face, t0, z)
    local t = t0
    local done = {}
    for _ = 1, MAX_DESTROY_PASSES do
        local h0 = hpOf(t)
        local ok, kind = pcall(destroyOne, t, z, face.dir)
        if not ok then
            done[#done + 1] = "error:" .. tostring(kind)
            break
        end
        done[#done + 1] = tostring(kind)
        if kind == "bend-fence-stuck" then break end          -- 휘기 진전 없음
        if t:getObjectIndex() == -1 then break end            -- 칸에서 빠짐(문·바리케이드·건축물)
        local nt = topTarget(face, z)
        if string.sub(tostring(kind), 1, 10) == "bend-fence" then
            -- 휜 울타리는 같은 오브젝트가 스프라이트만 바뀐다. 아직 대상이면 다음 단계, 아니면 다 무너진 것
            if nt ~= t then break end
        elseif nt ~= t then
            break                                             -- 대상이 바뀜(창문 깨짐·다음 장애물) -> 끝
        else
            local h1 = hpOf(t)
            if h0 and h1 and h1 < h0 then
                -- 바리케이드: 판자 한 장씩 빠진다. 계속 친다
            elseif instanceof(t, "IsoThumpable") then
                local sq = t:getSquare()
                t:destroy()
                playBreakSound(t, sq)
                done[#done + 1] = "thumpable-destroy"
                break
            else
                done[#done + 1] = "no-progress"
                break
            end
        end
    end
    return table.concat(done, ",")
end

-- 반환: 결과 문자열 (로그용)
local function thumpBreak(z)
    local faces = thumpFaces(z)
    local tt = z:getThumpTarget()
    for _, face in ipairs(faces) do
        local t = topTarget(face, z)
        if t then
            local spr = spriteOf(t)
            local res = "broken=" .. breakObstacles(z, face.sq:getX(), face.sq:getY(), face.name)
            -- 부서짐 = 대상이 칸에서 빠졌거나 그 면의 맨 앞 장애물이 바뀜(창문 깨짐·바리케이드 다 벗김)
            local gone = t:getObjectIndex() == -1 or topTarget(face, z) ~= t
            return "face=" .. face.name .. string.format(" dot=%.2f", face.dot) .. " obj=" .. tostring(spr)
                .. " result=" .. res .. " gone=" .. tostring(gone) .. " thumpTarget=" .. tostring(tt and spriteOf(tt)), gone
        end
    end
    return "no target faces=" .. #faces .. " thumpTarget=" .. tostring(tt and spriteOf(tt))
        .. string.format(" at %.2f,%.2f", z:getX(), z:getY()), false
end

-- 스콜피아의 벽 내려찍기(server/KnoxScorpiaServer.lua): (dx, dy) 쪽 면의 맨 앞 장애물 하나만 부순다 (사용자 지시 12-31).
-- 비스듬히 보고 있으면 둘째 면까지 본다. 반환: 결과 문자열 (로그용)
function S.breakFront(z, dx, dy)
    for _, face in ipairs(thumpFaces(z, dx, dy)) do
        if face.dot <= 0.35 then break end
        local t = topTarget(face, z)
        if t then
            local spr = spriteOf(t)
            return "face=" .. face.name .. " obj=" .. tostring(spr) .. " result=" .. breakThumpTarget(face, t, z)
        end
    end
    return "no target"
end

-- 소유 클라의 ThumpHit 보고 하나 = 주먹이 대상에 닿은 순간 하나.
local function thumpHit(z, st, player, args, who)
    local tnow = now()
    local zid = zidOf(z)
    local n = tostring(args["n"])
    if st.phase ~= PH.NONE then
        print(LOG .. "ThumpHit ignored: phase=" .. tostring(st.phase) .. " zid=" .. tostring(zid) .. " n=" .. n .. " from=" .. who)
        return
    end
    if player and player:DistTo(z) > CLAIM_RANGE then
        print(LOG .. "ThumpHit ignored: reporter too far zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    if st.thumpLastHit and tnow - st.thumpLastHit < S.THUMP_HIT_MIN_GAP_MS then
        print(LOG .. "ThumpHit ignored: too soon " .. tostring(tnow - st.thumpLastHit) .. "ms zid=" .. tostring(zid)
            .. " n=" .. n .. " from=" .. who)
        return
    end
    st.thumpLastHit = tnow
    local ok, res, gone = pcall(thumpBreak, z)
    print(LOG .. "thump hit zid=" .. tostring(zid) .. " n=" .. n .. " -> break "
        .. (ok and tostring(res) or ("error " .. tostring(res))) .. " from=" .. who)
    if ok and gone then
        S.sendThumpBroken({ ["zid"] = zid }, z)
        print(LOG .. "thump broken sent zid=" .. tostring(zid))
    end
end


-- ── 그라운드슬램 착지 파괴 (길이 막혀 멈췄을 때만, 12-08 기획) ───────────────────────────
-- 착지점(두 손 가운데) 반경 S.GROUND_HIT_RADIUS 안에 걸친 칸 경계면마다 해머링과 같은 topTarget·breakThumpTarget 로
--   부술 수 있는 것을 전부 부순다(바리케이드 -> 문·창문 순으로 벗겨 낸다). 면은 각 칸의 북·서 면으로만 센다
--   (남·동 면 = 이웃 칸의 북·서 면). 면까지 거리 = 착지점에서 그 면 선분까지 거리.
local function segDist(px, py, ax, ay, bx, by)
    local vx, vy = bx - ax, by - ay
    local l2 = vx * vx + vy * vy
    local t = 0
    if l2 > 0 then t = ((px - ax) * vx + (py - ay) * vy) / l2 end
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = ax + vx * t - px, ay + vy * t - py
    return math.sqrt(qx * qx + qy * qy)
end

local function groundBreak(z, lx, ly, lz)
    local cell = getCell()
    local r = S.GROUND_HIT_RADIUS
    local done, faces = {}, 0
    local bx0, by0 = math.floor(lx) - 1, math.floor(ly) - 1
    for sx = bx0, bx0 + 3 do
        for sy = by0, by0 + 3 do
            local sq = cell:getGridSquare(sx, sy, lz)
            if sq then
                local list = {
                    { dir = DIRS.N, op = cell:getGridSquare(sx, sy - 1, lz), d = segDist(lx, ly, sx, sy, sx + 1, sy) },
                    { dir = DIRS.W, op = cell:getGridSquare(sx - 1, sy, lz), d = segDist(lx, ly, sx, sy, sx, sy + 1) },
                }
                for _, f in ipairs(list) do
                    if f.op and f.d <= r then
                        faces = faces + 1
                        local face = { sq = sq, op = f.op, bd = sq, dir = f.dir }
                        local last = nil
                        for _ = 1, MAX_DESTROY_PASSES do
                            local t = topTarget(face, z)
                            if not t or t == last then break end
                            last = t
                            local spr = spriteOf(t)
                            local ok, res = pcall(breakThumpTarget, face, t, z)
                            done[#done + 1] = f.dir.name .. "@" .. sx .. "," .. sy .. ":" .. tostring(spr) .. "="
                                .. (ok and tostring(res) or ("error " .. tostring(res)))
                            if not ok then break end
                            if t:getObjectIndex() ~= -1 and topTarget(face, z) == t then break end   -- 진전 없음
                        end
                    end
                end
            end
        end
    end
    print(LOG .. "ground break zid=" .. tostring(zidOf(z)) .. string.format(" land=%.2f,%.2f,%d", lx, ly, lz)
        .. " faces=" .. faces .. " broken=" .. #done .. " [" .. table.concat(done, " ; ") .. "]")
    return #done
end

-- ── 도어슬램 타격 (대상 클라 DoorHit: 바닐라 물기 관문 통과) ─────────────────────────────
-- 재검사: 돌진·그라운드 단계 아님, 클라가 보낸 좌표로 잰 거리 <= S.DOOR_CLAIM_MAX, 같은 층, 같은 슬래머 간격.
--   보낸 클라 = 맞는 플레이어(클라는 자기 로컬 플레이어만 판정해 그 플레이어로 보낸다). 서버 위치는 로그용.
-- 굴림: 옆 밀치기면 S.DOOR_SHOVE_PASS % 통과(실패 = 헛스윙) -> 넘어뜨림 방송 -> ① 무상처 굴림 -> 슬램 부상.
local function doorHit(z, st, player, args, who)
    local tnow = now()
    local zid = zidOf(z)
    if not player then return end
    if st.phase ~= PH.NONE then
        print(LOG .. "DoorHit ignored: phase=" .. tostring(st.phase) .. " zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    local ds = player:DistTo(z)
    local zx, zy = tonumber(args["zx"]), tonumber(args["zy"])
    local px, py = tonumber(args["px"]), tonumber(args["py"])
    local d = ds
    if zx and zy and px and py then
        d = math.sqrt((px - zx) * (px - zx) + (py - zy) * (py - zy))
    end
    if d > S.DOOR_CLAIM_MAX or math.floor(player:getZ()) ~= math.floor(z:getZ()) then
        print(LOG .. "DoorHit ignored: too far claim=" .. string.format("%.2f", d) .. " server=" .. string.format("%.2f", ds)
            .. " client=" .. tostring(args["d"]) .. " zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    if st.doorLastHit and tnow - st.doorLastHit < S.DOOR_HIT_MIN_GAP_MS then
        print(LOG .. "DoorHit ignored: too soon " .. tostring(tnow - st.doorLastHit) .. "ms zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    st.doorLastHit = tnow
    if args["shove"] == "side" then
        local roll = ZombRand(100)
        if roll > S.DOOR_SHOVE_PASS then
            print(LOG .. "doorslam hit zid=" .. tostring(zid) .. " victim=" .. who .. " gate=shove-side roll=" .. roll
                .. "/" .. S.DOOR_SHOVE_PASS .. " -> whiff")
            return
        end
    end
    st.lastTarget, st.lastTargetAt = player, tnow
    S.sendKnock({ ["pid"] = player:getOnlineID(), ["src"] = "door", ["zid"] = zid }, player, z)
    local chance, side, n = injureChance(player, z)
    local iroll = ZombRand(100)
    local injLog
    if iroll > chance then
        injLog = slamInjury(player)
    else
        injLog = "def=- part=- type=none"
    end
    print(LOG .. "doorslam hit zid=" .. tostring(zid) .. " victim=" .. who .. " gate=ok shove=" .. tostring(args["shove"])
        .. " side=" .. tostring(side) .. " attackers=" .. tostring(n)
        .. " injure=" .. iroll .. "/" .. tostring(chance) .. " " .. injLog
        .. " dist=" .. string.format("%.2f", d) .. " server=" .. string.format("%.2f", ds) .. " client=" .. tostring(args["d"]))
end

-- ── 그라운드슬램 착지 명중 (대상 클라 GroundHit: 자기 화면 착지점 반경 안 + 자기 상태) ─────────────
local function groundClaimOk(st, tnow)
    if st.phase == PH.GROUND then return true end
    return st.groundEndAt ~= nil and tnow - st.groundEndAt < GROUND_HIT_GRACE_MS
end

local function groundHit(z, st, player, args, who, tnow)
    local zid = zidOf(z)
    if not player then return end
    if not groundClaimOk(st, tnow) then
        print(LOG .. "GroundHit ignored: phase=" .. tostring(st.phase) .. " zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    local key = player:getOnlineID()
    st.groundHits = st.groundHits or {}
    if st.groundHits[key] then return end
    st.groundHits[key] = true
    -- 서버 위치 재검사: 점프 최대 거리 + 착지 반경 + 서버 좀비 위치 지연 여유
    local d = player:DistTo(z)
    local slack = S.GROUND_TRIGGER_MAX + S.GROUND_HIT_RADIUS + 1.5
    if d > slack or math.floor(player:getZ()) ~= math.floor(z:getZ()) or player:getVehicle() then
        print(LOG .. "GroundHit ignored: server dist=" .. string.format("%.2f", d) .. " zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    local stt = tostring(args["st"])
    local chance = S.GROUND_HIT_CHANCE[stt]
    if not chance then stt, chance = "standing", S.GROUND_HIT_CHANCE.standing end
    local roll = ZombRand(100)
    local hit = roll < chance
    st.lastTarget, st.lastTargetAt = player, tnow
    S.sendKnock({ ["pid"] = key, ["src"] = "ground", ["zid"] = zid, ["bx"] = st.gdx or 0, ["by"] = st.gdy or 0 }, player, z)
    local injLog = hit and slamInjury(player) or "def=- part=- type=none"
    print(LOG .. "ground hit zid=" .. tostring(zid) .. " seq=" .. tostring(st.seq) .. " victim=" .. who
        .. " state=" .. stt .. " dist=" .. tostring(args["d"]) .. " roll=" .. roll .. "/" .. chance
        .. " result=" .. (hit and "hit" or "miss") .. " " .. injLog)
end

-- 소유 클라 GroundLand: 길이 막혀 멈춘 착지점. 반경 안 파괴는 그라운드슬램 한 번에 1번.
local function groundLandClaim(z, st, player, args, who, tnow)
    local zid = zidOf(z)
    if not groundClaimOk(st, tnow) then
        print(LOG .. "GroundLand ignored: phase=" .. tostring(st.phase) .. " zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    if st.groundBroke then return end
    if player and player:DistTo(z) > CLAIM_RANGE then
        print(LOG .. "GroundLand ignored: reporter too far zid=" .. tostring(zid) .. " from=" .. who)
        return
    end
    local lx, ly, lz = tonumber(args["lx"]), tonumber(args["ly"]), tonumber(args["lz"])
    if not lx or not ly or not lz then return end
    local dx, dy = lx - z:getX(), ly - z:getY()
    if lz ~= math.floor(z:getZ()) or math.sqrt(dx * dx + dy * dy) > S.GROUND_TRIGGER_MAX + 2 then
        print(LOG .. "GroundLand ignored: landing " .. string.format("%.2f,%.2f,%d", lx, ly, lz) .. " far from slammer "
            .. string.format("%.2f,%.2f", z:getX(), z:getY()) .. " from=" .. who)
        return
    end
    st.groundBroke = true
    local ok, n = pcall(groundBreak, z, lx, ly, lz)
    if not ok then print(LOG .. "ground break failed zid=" .. tostring(zid) .. " err=" .. tostring(n)) end
end

-- ── 보고 처리 ────────────────────────────────────────────────────────────────
S.serverHandler = function(command, player, args, zombieObj)
    args = args or {}
    if command == "PState" then   -- 슬래머와 무관: 보낸 플레이어 자신의 슬램 상태
        if player then
            local stt = tostring(args["st"])
            if stt ~= "floor" and stt ~= "getup" and stt ~= "standing" then stt = "standing" end
            _pstate[player] = { st = stt, t = now() }
            print(LOG .. "pstate player=" .. tostring(player:getUsername()) .. " st=" .. stt)
        end
        return
    end
    local z = zombieObj
    if not z then
        local zid = tonumber(args["zid"])
        z = zid and _byZid[zid]
    end
    local st = z and _st[z]
    local who = player and player:getUsername() or "nil"
    if not st then
        print(LOG .. command .. " ignored: unknown slammer zid=" .. tostring(args["zid"]) .. " from=" .. who)
        return
    end
    if command == "ThumpHit" then   -- 돌진 seq 와 무관 (돌진이 아닐 때의 해머링)
        thumpHit(z, st, player, args, who)
        return
    end
    if command == "DoorHit" then    -- 돌진 seq 와 무관 (돌진이 아닐 때의 공격)
        doorHit(z, st, player, args, who)
        return
    end
    if command == "DoorStart" then  -- 소유 클라: 도어슬램 시작. 그동안 대쉬슬램 예고 금지 (S.DOOR_BLOCK_MS)
        st.doorUntil = now() + S.DOOR_BLOCK_MS
        st.doorSwingAt = now()   -- 이 내려치기가 끝날 때까지(DoorEnd) 그라운드슬램도 시작하지 않는다
        print(LOG .. "door start zid=" .. tostring(zidOf(z)) .. " phase=" .. tostring(st.phase) .. " from=" .. who)
        return
    end
    if command == "DoorEnd" then    -- 소유 클라: 도어슬램 한 번이 끝남 -> 기다리던 그라운드슬램을 바로 검사
        local held = st.doorSwingAt and (now() - st.doorSwingAt) or -1
        st.doorSwingAt = nil
        st.doorWaitLogged = nil
        print(LOG .. "door end zid=" .. tostring(zidOf(z)) .. " phase=" .. tostring(st.phase) .. " ms=" .. tostring(held)
            .. " from=" .. who)
        if st.phase == PH.NONE then step(z, st, now()) end
        return
    end
    if tonumber(args["seq"]) ~= st.seq then
        print(LOG .. command .. " ignored: stale seq=" .. tostring(args["seq"]) .. " cur=" .. tostring(st.seq)
            .. " from=" .. who)
        return
    end
    local tnow = now()

    if command == "Hit" then
        if st.phase ~= PH.SPRINT and st.phase ~= PH.RECOVERY and st.phase ~= PH.CRASH then
            print(LOG .. "Hit ignored: phase=" .. tostring(st.phase) .. " from=" .. who)
            return
        end
        local key = player and player:getOnlineID() or who
        if st.hit[key] then return end
        st.hit[key] = true
        print(LOG .. "hit zid=" .. tostring(zidOf(z)) .. " seq=" .. tostring(st.seq) .. " victim=" .. who
            .. " phase=" .. tostring(st.phase))
        if player then
            st.lastTarget, st.lastTargetAt = player, tnow
            S.sendKnock({ ["pid"] = player:getOnlineID(), ["src"] = "charge", ["zid"] = zidOf(z),
                          ["bx"] = st.dx or 0, ["by"] = st.dy or 0 }, player, z)
            applyHit(player)
        end
    elseif command == "Crash" then
        if st.phase ~= PH.SPRINT then
            print(LOG .. "Crash ignored: phase=" .. tostring(st.phase) .. " from=" .. who)
            return
        end
        if player and player:DistTo(z) > CLAIM_RANGE then
            print(LOG .. "Crash ignored: reporter too far from=" .. who)
            return
        end
        local hx, hy = tonumber(args["hx"]), tonumber(args["hy"])
        local hz = tonumber(args["hz"]) or math.floor(z:getZ())
        local climb = args["climb"] == "1"
        local vid = tonumber(args["vid"]) or -1
        if vid >= 0 then
            local ok, err = pcall(crashVehicle, z, vid)
            if not ok then print(LOG .. "vehicle crash failed vid=" .. tostring(vid) .. " err=" .. tostring(err)) end
        end
        local broken = 0
        if (args["dir"] or "") == "" and vid >= 0 then
            -- 차만 부딪힘: 벽 면 파괴는 건너뛴다
        elseif hx and hy and hz == math.floor(z:getZ()) then
            broken = breakObstacles(z, hx, hy, args["dir"])
        else
            print(LOG .. "break skipped: impact square " .. tostring(hx) .. "," .. tostring(hy) .. "," .. tostring(hz)
                .. " not on slammer level " .. string.format("%.1f,%.1f,%d", z:getX(), z:getY(), math.floor(z:getZ())))
        end
        -- 넘기에서 온 충돌도 부순 게 있든 없든 다른 충돌과 같이 crash (모든 충돌에 같은 넘어짐)
        toPhase(z, st, PH.CRASH, S.CRASH_MS, tnow, (climb and "climb-crash " or "crash ") .. who)
    elseif command == "Reject" then
        -- 소유 클라가 도어슬램 중이라 예고를 거절했다: 예고만 취소 (쿨다운은 돌진 시작에 걸리므로 소모 없음)
        if st.phase ~= PH.WARN then
            print(LOG .. "Reject ignored: phase=" .. tostring(st.phase) .. " from=" .. who)
            return
        end
        st.doorUntil = tnow + S.DOOR_BLOCK_MS
        cancel(z, st, tnow, "rejected " .. tostring(args["why"]) .. " by " .. who)
    elseif command == "GroundHit" then
        groundHit(z, st, player, args, who, tnow)
    elseif command == "GroundLand" then
        groundLandClaim(z, st, player, args, who, tnow)
    elseif command == "Arrive" then
        if st.phase ~= PH.SPRINT then
            print(LOG .. "Arrive ignored: phase=" .. tostring(st.phase) .. " from=" .. who)
            return
        end
        local dx, dy = z:getX() - st.sx, z:getY() - st.sy
        toPhase(z, st, PH.RECOVERY, S.RECOVERY_MS, tnow, "distance owner=" .. tostring(args["d"])
            .. " server=" .. string.format("%.1f", math.sqrt(dx * dx + dy * dy)) .. " from=" .. who)
    else
        print(LOG .. "unknown command " .. tostring(command) .. " from=" .. who)
    end
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= S.NET then return end
    S.serverHandler(command, player, args, nil)
end)

-- ── 스캔·단계 진행 ───────────────────────────────────────────────────────────
local function scan(tnow)
    local cell = getCell()
    if not cell then return end
    local zeds = cell:getZombieList()
    if not zeds then return end
    local seen = {}
    local byZid = {}
    for i = 0, zeds:size() - 1 do
        local z = zeds:get(i)
        if z and not z:isDead() and S.isSlammer(z) then
            seen[z] = true
            byZid[zidOf(z)] = z
            -- 고정 피부(회색): 서버 HumanVisual 에도 넣어야 서버가 만든 시체·저장본이 같은 피부다.
            -- 옷을 다시 입으면 이름이 지워지므로 스캔마다 확인한다 (같으면 아무것도 안 함).
            if KnoxVariantId.applyFixedSkin(z, S.KIND) then
                print(LOG .. "fixed skin set zid=" .. tostring(zidOf(z)) .. " skin=" .. tostring(z:getHumanVisual():getSkinTexture()))
            end
            -- 물기 폐지 (client/KnoxVariants/variants.lua initVariant). SP 는 같은 객체, MP 서버 사본은 안전용.
            if not z:isNoTeeth() then z:setNoTeeth(true) end
            if not _st[z] then
                _st[z] = { phase = PH.NONE, seq = 0, cooldownUntil = tnow + SPAWN_GRACE_MS, hit = {},
                           groundCooldownUntil = tnow + SPAWN_GRACE_MS }
                print(LOG .. "tracking slammer zid=" .. tostring(zidOf(z)) .. " state=" .. tostring(S.stateOf(z))
                    .. " onFloor=" .. tostring(z:isOnFloor()) .. " crawling=" .. tostring(z:isCrawling()))
            end
        end
    end
    for z, _ in pairs(_st) do
        if not seen[z] then
            _st[z] = nil
            print(LOG .. "untracked slammer zid=" .. tostring(zidOf(z)) .. " (dead or unloaded)")
        end
    end
    _byZid = byZid
end

function step(z, st, tnow)
    local ph = st.phase
    local zt = z:getTarget()
    if zt and instanceof(zt, "IsoPlayer") and not zt:isDead() then
        st.lastTarget, st.lastTargetAt = zt, tnow
        -- 어드민 "좀비가 공격하지 않음": 대쉬슬램·그라운드슬램을 시작하지 않고 바닐라로 쫓기만 한다 (chargeTarget, groundOk)
        local off = KnoxProtect.safe(zt)
        if off ~= (st.optOff == true) then
            st.optOff = off
            print(LOG .. "zombies dont attack option " .. (off and "on" or "off") .. " zid=" .. tostring(zidOf(z)) .. " target=" .. tostring(zt:getUsername()))
        end
    end
    if ph == PH.NONE then
        if isDown(z) or z:isCrawling() then return end
        -- 그라운드슬램이 먼저 (바닥 대상은 대쉬슬램 대상에서 빠진다)
        -- 단, 이미 시작한 도어슬램은 끝까지 친다: 내려치는 중이면 DoorEnd 때 다시 검사한다
        local swinging = st.doorSwingAt ~= nil and tnow - st.doorSwingAt < S.DOOR_SWING_MAX_MS
        if swinging and tnow >= (st.groundCooldownUntil or 0) then
            if not st.doorWaitLogged then
                st.doorWaitLogged = true
                print(LOG .. "ground waits doorslam zid=" .. tostring(zidOf(z)) .. " swing=" .. tostring(tnow - st.doorSwingAt) .. "ms")
            end
        elseif tnow >= (st.groundCooldownUntil or 0) then
            local gt, gd, gwhy = groundTarget(z, st, tnow)
            if gt then
                local state = S.stateOf(z)
                if S.GROUND_START_STATES[state or ""] then
                    st.groundWait = nil
                    startGround(z, st, gt, gd, tnow)
                    return
                elseif st.groundWait ~= state then
                    st.groundWait = state
                    print(LOG .. "ground waits zid=" .. tostring(zidOf(z)) .. " state=" .. tostring(state)
                        .. " target=" .. tostring(gt:getUsername()))
                end
            end
        end
        if tnow < st.cooldownUntil then return end
        local t = chargeTarget(z)
        if not t then return end
        -- 도어슬램 중엔 대쉬슬램 예고를 시작하지 않는다 (소유 클라 DoorStart, S.DOOR_BLOCK_MS)
        if tnow < (st.doorUntil or 0) then
            if not st.doorBlockLogged then
                st.doorBlockLogged = true
                print(LOG .. "charge blocked: doorslam zid=" .. tostring(zidOf(z)) .. " left=" .. tostring(st.doorUntil - tnow) .. "ms")
            end
            return
        end
        st.doorBlockLogged = nil
        -- 울타리 넘기·피격 경직 등 바닐라 상태 중엔 시작하지 않는다 (그 상태를 끊으면 굳는다)
        local state = S.stateOf(z)
        if not S.START_STATES[state or ""] then
            if st.blockedState ~= state then
                st.blockedState = state
                print(LOG .. "charge waits zid=" .. tostring(zidOf(z)) .. " state=" .. tostring(state))
            end
            return
        end
        st.blockedState = nil
        startWarn(z, st, t, tnow)
        return
    end

    if ph == PH.CRASH then
        if tnow >= st.untilMs then toNone(z, st, "crash done") end
        return
    end

    if isDown(z) then
        cancel(z, st, tnow, "down")
        return
    end
    if ph == PH.WARN then
        local t = st.target
        if not t or t:isDead() or KnoxProtect.safe(t) or not t:getCurrentSquare() then
            cancel(z, st, tnow, "target lost")
            return
        end
    end
    -- 단계 표에 없는 애니메이션 상태(울타리 넘기 등)면 취소하고 바닐라에 맡긴다.
    -- 서버는 표에 있으면(hold·suppress 모두) 계속 간다.
    local state = S.stateOf(z)
    local tbl = S.HOLD_STATES[ph]
    if tbl and not tbl[state or ""] then
        cancel(z, st, tnow, "state " .. tostring(state))
        return
    end

    if ph == PH.GROUND then
        if tnow >= st.untilMs then
            st.groundEndAt = tnow
            toNone(z, st, "ground done")
        end
        return
    end
    if ph == PH.WARN then
        if tnow >= st.untilMs then startSprint(z, st, tnow) end
    elseif ph == PH.SPRINT then
        trampleSweep(z, st)   -- 단계 전환 전에 마지막 구간까지 훑는다
        local dx, dy = z:getX() - st.sx, z:getY() - st.sy
        local traveled = math.sqrt(dx * dx + dy * dy)
        if traveled >= S.CHARGE_DISTANCE then
            toPhase(z, st, PH.RECOVERY, S.RECOVERY_MS, tnow, "distance " .. string.format("%.1f", traveled))
        elseif tnow >= st.untilMs then
            toPhase(z, st, PH.RECOVERY, S.RECOVERY_MS, tnow, "timeout traveled=" .. string.format("%.1f", traveled))
        end
    elseif ph == PH.RECOVERY then
        if tnow >= st.untilMs then toNone(z, st, "recovery done") end
    end
end

Events.OnTick.Add(function()
    local tnow = now()
    if tnow - _lastScan >= SCAN_MS then
        _lastScan = tnow
        scan(tnow)
    end
    if tnow - _lastTick < TICK_MS then return end
    _lastTick = tnow
    for z, st in pairs(_st) do
        if z:isDead() then
            _st[z] = nil
        else
            step(z, st, tnow)
        end
    end
end)

-- ── 루팅용 바닐라 방독면 ────────────────────────────────────────────────────
-- 슬래머 방독면은 상체 1.1배 셰이더용 숨김 장식(KnoxSlammerGasMask)이라 루팅창에 안 보인다.
-- 죽을 때 장식을 입고 있으면 바닐라 Base.Hat_GasMask 를 인벤토리에 넣고 표식(modData)을 단다. 청바지는 바닐라를 그대로 입으므로 손대지 않는다.
-- IsoZombie.onKilled (서버/SP): DoZombieInventory(입은 옷 -> 인벤토리) -> OnZombieDead -> DoDeath(시체로 이동).
-- MP 에선 서버 시체 인벤토리가 DeadZombiePacket 으로 클라에 간다.
local LOOT_MASK = "Base.Hat_GasMask"
local COSMETIC_MASK = "KnoxVariants.KnoxSlammerGasMask"
local LOOT_TAG = "KnoxSlammerLoot"

Events.OnZombieDead.Add(function(z)
    if not z or not S.isSlammer(z) then return end
    local inv = z:getInventory()
    if not inv then
        print(LOG .. "loot skipped (no inventory) zid=" .. tostring(zidOf(z)))
        return
    end
    -- 장식을 입고 죽을 때 1번. 강령술로 일어난 슬래머는 부활 아웃핏에 남은 방독면 장식이 있으면 다시 1번 받는다
    -- (일어날 때 짝 바닐라 방독면은 지워진다, KnoxVariantRisenServer.lua). 장식을 가져갔으면 장식이 없어 안 준다.
    if not inv:containsType(COSMETIC_MASK) then
        print(LOG .. "loot skipped (cosmetic not worn) zid=" .. tostring(zidOf(z)))
        return
    end
    local items = inv:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it and it:getFullType() == LOOT_MASK and it:getModData()[LOOT_TAG] ~= nil then
            print(LOG .. "loot skipped (already in inventory) zid=" .. tostring(zidOf(z)))
            return
        end
    end
    local mask = inv:AddItem(LOOT_MASK)
    if mask then mask:getModData()[LOOT_TAG] = "mask" end
    print(LOG .. "loot added zid=" .. tostring(zidOf(z)) .. " mask=" .. tostring(mask ~= nil))
end)

-- ── 시체에서 방독면을 벗기는 연출 ─────────────────────────────────────────────
-- 바닐라는 시체 인벤토리에서 착용 아이템이 빠지면 ItemContainer.DoRemoveItem -> IsoDeadBody.checkClothing 으로
-- 착용 슬롯에서도 빼 다시 그린다. 루팅되는 건 바닐라 방독면이고 시체가 입은 건 장식이라,
-- 표식 달린 바닐라 방독면이 시체에서 나가면 같은 시체의 장식도 같이 뺀다.
-- ISTransferAction.transferItem 은 SP 에서만 돈다. MP 는 서버 자바 트랜잭션이 이동을 처리하므로 아래 MaskLooted 명령으로 처리한다.
local function removeCosmeticMask(container)
    local items = container:getItems()
    for i = items:size() - 1, 0, -1 do
        local it = items:get(i)
        if it and it:getFullType() == COSMETIC_MASK then
            container:DoRemoveItem(it)
            if isServer() then sendRemoveItemFromContainer(container, it) end
            return true
        end
    end
    return false
end

if ISTransferAction and ISTransferAction.transferItem then
    local origTransferItem = ISTransferAction.transferItem
    ISTransferAction.transferItem = function(self, character, item, srcContainer, destContainer, dropSquare)
        local result = origTransferItem(self, character, item, srcContainer, destContainer, dropSquare)
        local body = srcContainer and srcContainer:getParent()
        if item and body and instanceof(body, "IsoDeadBody") then
            local md = item:getModData()
            if md[LOOT_TAG] == "mask" then
                md[LOOT_TAG] = nil
                local removed = removeCosmeticMask(srcContainer)
                print(LOG .. "corpse mask looted cosmeticRemoved=" .. tostring(removed)
                    .. " by=" .. tostring(character and character:getUsername()))
            end
        end
        return result
    end
    print(LOG .. "transfer hook installed")
else
    print(LOG .. "transfer hook skipped (ISTransferAction missing)")
end

-- ── MP: 클라가 알려 준 시체 방독면 루팅 ───────────────────────────────────────
-- MP 의 아이템 이동은 서버 자바(Transaction.updateItem)가 처리해 위 ISTransferAction 훅을 거치지 않는다.
-- 클라가 시체에서 바닐라 방독면을 옮긴 뒤 칸 좌표를 보내면(KnoxVariantLootClient.lua),
-- 그 칸의 시체 중 장식 방독면은 있는데 표식 달린 바닐라 방독면이 더는 없는 시체의 장식을 뺀다.
local LOOT_NET = "KnoxSlammerLoot"

local function hasMarkedMask(container)
    local items = container:getItems()
    for i = 0, items:size() - 1 do
        local it = items:get(i)
        if it and it:getFullType() == LOOT_MASK and it:getModData()[LOOT_TAG] == "mask" then return true end
    end
    return false
end

Events.OnClientCommand.Add(function(module, command, player, args)
    if module ~= LOOT_NET or command ~= "MaskLooted" then return end
    local who = player and player:getUsername() or "?"
    local x = tonumber(args and args["x"])
    local y = tonumber(args and args["y"])
    local zz = tonumber(args and args["z"])
    if not x or not y or not zz then
        print(LOG .. "MaskLooted ignored: bad args from=" .. who)
        return
    end
    if player and (math.abs(player:getX() - x) > 4 or math.abs(player:getY() - y) > 4) then
        print(LOG .. "MaskLooted ignored: reporter too far from=" .. who)
        return
    end
    local cell = getCell()
    local sq = cell and cell:getGridSquare(x, y, zz)
    if not sq then
        print(LOG .. "MaskLooted ignored: no square " .. x .. "," .. y .. "," .. zz .. " from=" .. who)
        return
    end
    local bodies = sq:getDeadBodys()
    local n, removed = 0, 0
    for i = 0, bodies:size() - 1 do
        local b = bodies:get(i)
        local c = b and b:getContainer()
        if c then
            n = n + 1
            if not hasMarkedMask(c) and removeCosmeticMask(c) then removed = removed + 1 end
        end
    end
    print(LOG .. "MaskLooted at " .. x .. "," .. y .. "," .. zz .. " bodies=" .. n .. " cosmeticRemoved=" .. removed
        .. " by=" .. who)
end)
