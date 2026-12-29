--- KnoxScorpia -- 스콜피아(등에서 스파이크가 자란 특수좀비) 공용 상수 (B42)
---
--- [동작] (2026-12-29 사용자 결정. "임시값" 표시가 있는 수치는 아직 확정 아님. 인게임 미검증)
---   걷기     : 평소에는 짧은 걷기로만 다닌다. 초당 약 1.0칸 (AnimSets walktoward/KnoxScorpia_Walk.xml).
---   스트라이드 : 어그로가 끌려 플레이어나 소리 쪽으로 갈 때만 쓴다. 스파이크를 앞 땅에 꽂고 그네 타듯 매달려
---              한 번에 8칸을 1.5초에 넘어간다. 쿨타임 6초는 동작이 끝난 뒤부터 센다.
---              목표가 C.STRIDE_MIN_GOAL 칸 안이거나 앞길이 막혔으면 쓰지 않고 걷는다 (목표를 지나치거나 벽을 뚫지 않게).
---              하는 중에 맞아서 비틀거리면 끊긴다.
---   버티기   : 넘어지지 않는 좀비. 넘어질 판정이 나면 스파이크를 땅에 박고 버틴 뒤 다시 선다 (밀치기·무기·느린 차).
---              뒤에서 맞으면 BraceFront(앞으로 쏠림), 그 밖에는 BraceBack(뒤로 쏠림).
---              버티는 동안 맞은 피해는 다 들어가고, 끝날 때까지 다시 비틀거리지 않는다.
---              넘어질 판정이 아닌 비틀거림은 바닐라 그대로다.
---   반격     : 정면에서 밀치면 넘어질 판정이 아니어도 나온다. 뒤로 버티면서 왼팔 하박으로 얼굴을 막고, 민 사람 쪽으로
---              오른팔 뼈날을 목 높이로 내지른다 (다 뻗는 때 C.COUNTER_HIT_MS). 정면에서 무기로 때리는 것은 그대로 맞는다.
---              다 뻗은 순간 날이 닿는 자리에 있으면 누구든 맞는다 (민 사람이 아니어도). 그 전에 물러나거나 비키면 빗나간다.
---              피해: 전체 체력 -C.COUNTER_HEALTH + 상처 한 곳(C.COUNTER_DEEP % 깊은 상처, 나머지 찢어진 상처) + 비틀거림.
---              좀비 감염 없음. 옷 방어 없음.
---   차       : 부딪힌 속도가 C.CAR_FALL_SPEED 이상이면 바닐라대로 날아가 넘어지고, 느리면 버틴다.
---   기어가기 : 다리를 못 쓰게 되면(바닐라 판정) 그때는 넘어져서 긴다. 왼손과 스파이크로 기며 일반 크롤러의 두 배 속도다
---              (AnimSets/zombie-crawler/*/KnoxScorpia_Crawl*.xml).
---   물기     : 바닐라 그대로 (스파이크 찌르기가 생기기 전까지).
---
--- [권위 분리]
---   * 스트라이드 판단·이동·버티는 동안의 이동 고정은 소유 클라 (client/KnoxVariants/scorpia.lua).
---   * 넘어짐 막기와 동작 클립은 모든 클라가 각자 한다. 넘어짐 판정은 피격 패킷으로 모든 클라에 온다.
---   * 밀치기는 때린 사람의 클라가 넘어짐 판정을 끄므로 그 클라가 버티기나 반격을 시작하고 서버에 알린다.
---   * 반격에 맞았는지는 각 클라가 자기 플레이어만 자기 화면 기준으로 판정하고(비틀거림도 그 자리에서) 서버에 알린다.
---   * 서버(server/KnoxScorpiaServer.lua)는 시작 알림을 다른 클라에 전하고, 반격 피해를 넣는다. SP 는 피해만 같은 파일을 직접 부른다.
---
--- [클립] media/anims_X/Zombie/Zombie_KnoxScorpia_<이름>.x
---   Idle 6.0초 / Walk 1.0초 / StrideL·StrideR 1.5초 / BraceBack 1.9초 / BraceFront 1.8초 / BraceCounter 1.6초
---   Crawl 0.7초 / CrawlIdle / CrawlTurnL·R / CrawlLungeStart·Success·Fail
---   엔진은 뼈 크기 키를 적용하지 않는다(AnimationPlayer 가 위치·회전만 섞는다). 그래서 셰이더에 보내는 신호는 빈 뼈의 높이로 넣었다:
---     Bip01_Prop1 높이 2 -> 10 : 스파이크를 Bip01_BackPack 자리로 직접 조종하는 세기 0 -> 1 (평소 0 이면 서 있는 모양으로 흔들린다)
---     Bip01_Prop2 높이 2 -> 10 : 턱을 다무는 정도 0 -> 1 (평소 20도 벌림)
---   바닐라 클립에서 두 뼈는 높이 1 아래라 신호가 0 이다.
---   셰이더: knox_scorpiaspike.vert(스파이크), knox_scorpiabody.vert(턱·뼈날), aim_outline_solid.vert(조준 윤곽선. 퐁듀 모드의 같은 파일과 내용이 같아야 한다)
---
--- [노드] AnimSets/zombie/<상태>/KnoxScorpia_<이름>.xml. 스트라이드·버티기의 조건은 C.VAR_ANIM(STRING) == 클립 이름,
---   재생 위치는 C.progressVar(클립) 에 0~1 로 넣는다 (m_TrackTimeToVariable). 나머지는 C.VAR_KIND(BOOL) 조건이다.

require "KnoxVariantId"

KnoxScorpia = KnoxScorpia or {}
local C = KnoxScorpia

C.NET  = "KnoxScorpia"
C.KIND = "scorpia"

C.VAR_KIND = "KVScorpia"         -- BOOL. 걷기·서기·기어가기 노드의 조건
C.VAR_ANIM = "KnoxScorpiaAnim"   -- STRING. "" 또는 C.CLIP_MS 의 클립 이름

-- 클립 길이 (ms)
C.CLIP_MS = {
    StrideL    = 1500,
    StrideR    = 1500,
    BraceBack  = 1900,
    BraceFront = 1800,
    BraceCounter = 1600,
}

-- 스트라이드
C.STRIDE_TILES       = 8      -- 클립이 나아가는 거리 (칸)
C.STRIDE_COOLDOWN_MS = 6000   -- 끝난 뒤부터
C.STRIDE_MIN_GOAL    = 9      -- 목표가 이 칸 안이면 걷는다 (임시값)
C.STRIDE_CLEAR       = 8.5    -- 앞으로 이만큼 트여 있어야 한다 (칸, 임시값)
C.STRIDE_HALF_WIDTH  = 0.3    -- 앞길을 볼 때 몸 중심에서 양옆으로 (칸, 임시값)
C.STRIDE_FACE_DOT    = 0.5    -- 목표 쪽을 이만큼은 보고 있어야 한다 (cos 60도, 임시값)
C.STRIDE_CHECK_MS    = 300    -- 판단 간격

-- 반격
C.COUNTER_FRONT_DOT  = 0.5    -- 민 사람이 정면 60도 안에 있어야 한다 (임시값)
C.COUNTER_HIT_MS     = 560    -- 뼈날을 다 뻗는 때. 날 끝은 몸 앞 약 1.2칸, 목 높이
C.COUNTER_REACH      = 1.5    -- 찌르는 방향으로 닿는 거리 (칸). 날 끝 1.2 + 맞는 사람 몸 반지름 0.3 (임시값)
C.COUNTER_HALF_WIDTH = 0.5    -- 찌르는 선에서 양옆으로 (칸, 임시값)
C.COUNTER_HEALTH     = 15     -- 전체 체력(100)에서 깎는 양. 상처의 출혈은 따로 들어간다
C.COUNTER_DEEP       = 10     -- % 깊은 상처. 나머지는 찢어진 상처
C.COUNTER_PARTS      = { "Torso_Upper", "Torso_Lower", "UpperArm_L", "UpperArm_R" }   -- 이 중 무작위 한 곳

-- 차에 부딪힌 속도 (m/s). 바닐라는 5부터 넘어질 수 있고 9.8 부터 무조건 넘어진다 (임시값: 10 = 약 36km/h)
C.CAR_FALL_SPEED  = 10
C.CAR_FORCE_SCALE = 0.15      -- 엔진이 hitForce 에 넣는 배율 (IsoGameCharacter.onHitByVehicle)

function C.progressVar(clip)
    return "KnoxScorpia" .. clip .. "T"
end

function C.isStride(clip)
    return clip == "StrideL" or clip == "StrideR"
end

function C.isScorpia(z)
    return z ~= nil and KnoxVariantId.kindOf(z) == C.KIND
end

-- 클라 -> 서버: Stab { zid }  반격에 맞았다 (맞은 본인). SP 는 좀비 onlineID 가 전부 -1 이라 객체를 같이 넘긴다
function C.sendStab(player, z)
    if isClient() then
        sendClientCommand(player, C.NET, "Stab", { zid = z:getOnlineID() })
    else
        C.onStab(player, z:getOnlineID(), z)
    end
end

-- ── 앞길 ────────────────────────────────────────────────────────────────────
-- 칸 하나에 발을 들일 수 있는지
local function squareOpen(sq)
    if not sq then return false, "not loaded" end
    if sq:isSolid() or sq:isSolidTrans() then return false, "solid" end
    if not sq:TreatAsSolidFloor() then return false, "no floor" end
    if sq:isWaterSquare() then return false, "water" end
    if sq:HasStairs() then return false, "stairs" end
    if sq:HasTree() then return false, "tree" end
    if sq:isVehicleIntersecting() then return false, "vehicle" end
    return true, nil
end

-- 칸 경계 한 면: 벽·닫힌 문·창문·넘는 담장이면 막힘
local function edgeOpen(a, b)
    local ok, why = squareOpen(b)
    if not ok then return false, why end
    if a:isBlockedTo(b) then return false, "wall" end
    if a:isWindowTo(b) then return false, "window" end
    if a:getHoppableTo(b) or a:getHoppableThumpableTo(b) then return false, "fence" end
    return true, nil
end

-- (x0, y0) 에서 (dx, dy) 방향으로 dist 칸이 트였는지. 대각선으로 칸을 넘을 때는 양쪽 갈래가 다 트여 있어야 한다
local function lineOpen(x0, y0, fz, dx, dy, dist)
    local cell = getCell()
    local px, py = math.floor(x0), math.floor(y0)
    local a = cell:getGridSquare(px, py, fz)
    if not a then return false, "not loaded" end
    local n = math.ceil(dist / 0.25)
    for i = 1, n do
        local d = dist * i / n
        local qx, qy = math.floor(x0 + dx * d), math.floor(y0 + dy * d)
        if qx ~= px or qy ~= py then
            local b = cell:getGridSquare(qx, qy, fz)
            if qx ~= px and qy ~= py then
                local m1, m2 = cell:getGridSquare(qx, py, fz), cell:getGridSquare(px, qy, fz)
                local ok, why = edgeOpen(a, m1)
                if ok then ok, why = edgeOpen(m1, b) end
                if ok then ok, why = edgeOpen(a, m2) end
                if ok then ok, why = edgeOpen(m2, b) end
                if not ok then return false, why, d end
            else
                local ok, why = edgeOpen(a, b)
                if not ok then return false, why, d end
            end
            a, px, py = b, qx, qy
        end
    end
    return true, nil
end

--- 스트라이드 앞길 검사. 몸 너비만큼 벌린 두 줄을 본다. 반환: 트였으면 true, 막힌 이유, 막힌 거리
function C.strideClear(z, dx, dy)
    local x, y, fz = z:getX(), z:getY(), math.floor(z:getZ())
    local w = C.STRIDE_HALF_WIDTH
    for s = -1, 1, 2 do
        local ok, why, d = lineOpen(x - dy * w * s, y + dx * w * s, fz, dx, dy, C.STRIDE_CLEAR)
        if not ok then return false, why, d end
    end
    return true, nil
end

return C
