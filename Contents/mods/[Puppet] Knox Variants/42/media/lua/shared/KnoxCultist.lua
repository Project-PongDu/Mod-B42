--- KnoxCultist -- 컬티스트(쥐를 부리는 역병의사) 공용 상수 (B42)
---
--- [스킬] (2026-12-25 사용자 결정. 수치는 임시값이고 인게임 미검증)
---   릴리즈 : 표적이 생겼는데(경계) 쥐가 없으면 기도(PrayStart -> PrayLoop -> PrayEnd)로 쥐를 푼다.
---            기도 반복 2초 동안 쥐가 코트를 타고 내려오고(뼈 모형), 바닥에 닿는 시각에 서버가 진짜 쥐를 소환한다.
---   랫스웜 : 1페이즈 리트리브(Retrieve 1.5초) = 풀린 쥐가 달려와 뛰어올라 회수된다.
---            2페이즈 스웜(Swarm 2.0초)       = 땅을 짚으면 쥐가 오른팔을 타고 내려와(뼈 모형) 손끝에서 한 방향으로 돌진한다.
---   배니시 : 이동 스킬. 1페이즈 콜랩스(VanishCollapse 3.05초) = 쥐에 덮이며 뒤로 누워 땅속으로 잠긴다.
---            2페이즈 라이즈(VanishRise 3.8초) = 쥐탑이 쌓였다 흩어지며 그 자리에 나타난다. 지금은 클립과 화면 연출만 있고 이동 로직은 없다.
---
--- [권위 분리]
---   * 스킬 발동·쥐 소환·쥐 AI·물기 피해는 서버(server/KnoxCultistServer.lua, SP 에서도 돈다).
---   * 동작 클립 재생, 도약 높이 보정, 쥐 돌진 속도 노드는 각 클라(client/KnoxVariants/cultist.lua).
---     서버가 Play / RatDash / Alert / Bitten 을 방송한다. SP 는 sendServerCommand 가 안 되므로 C.onServerCommand 를 직접 부른다.
---
--- [쥐] 전용 동물 knoxcultistrat (shared/Definitions/animal/KnoxCultistRatDefinitions.lua, 애니셋 AnimSets/knoxcultistrat).
---   바닐라 쥐를 복사해 야생·사람 회피·좀비 회피를 끈 것. 서버가 경로 명령으로 움직인다:
---     wander   컬티스트 반경 C.RADIUS 칸 안을 걸어서 계속 돈다
---     chase    C.RAT_DETECT 칸 안의 플레이어를 쫓아가 문다 (자율 공격). 물기 시작하면 컬티스트에게 표적을 알린다
---     retrieve 컬티스트에게 달려온다. C.LEAP_RANGE 칸 안에 들면 C.LEAP_MS 뒤 서버가 지운다 (그동안 클라가 높이를 올려 도약으로 보인다)
---     dash     손끝에서 나와 C.DASH_TILES 칸 앞으로 달린다. 끝나면 chase / wander 로 돌아간다
---   retrieve·dash 중에는 애니 변수 C.VAR_RAT_DASH 가 켜져 빠른 달리기 노드(dash*.xml)가 재생된다.
---   애니 변수는 네트워크로 안 가서 서버가 RatDash { on = {id..}, off = {id..} } 로 알리고 각 클라가 자기 사본에 세운다.
---
--- [클립] media/anims_X/Zombie/Zombie_KnoxCultist_<이름>.x (60fps)
---   PrayStart 1.60초 / PrayLoop 2.00초(쥐 뼈 모형이 코트를 타고 내려옴) / PrayEnd 1.53초
---   Retrieve  1.50초 : 아이들 -> 양팔을 옆으로 벌리고 손바닥을 하늘로, 허리·목을 젖힘, 발을 끌어 모음
---   Swarm     2.00초 : Retrieve 끝 자세 -> 오른팔을 휘둘러 0.52초에 땅을 짚음 -> 1.2초까지 유지 -> 일어나 아이들
---                      0.53~1.17초에 쥐 뼈 모형이 오른팔을 타고 손끝으로 내려간다(5번 x 2마리)
---   RetrieveEnd 0.95초 : Retrieve 끝 자세 -> 팔을 내리고 아이들 (Retrieve 앞부분을 거꾸로)
---   Ground    2.13초 : 스웜 단독. 아이들 -> 0.65초에 땅을 짚음 -> 1.33초까지 유지 -> 일어나 아이들. 0.67~1.30초에 쥐 뼈 모형이 팔을 탄다
---   VanishCollapse 3.05초 : 아이들 -> 뒤로 젖히며 발목을 축으로 등속으로 눕고(2.4초에 90도) 2.05초부터 바닥 아래로 잠긴다
---   VanishRise     3.80초 : 바닥 아래에서 뒤로 젖힌 자세로 0.95~1.75초에 올라옴(쥐탑에 가려짐) -> 2.85초까지 유지 -> 3.75초에 아이들
---                      두 클립의 시간·자세 값은 셰이더 knox_ratfield_static.vert 에도 들어 있다. 클립을 바꾸면 셰이더도 같이 맞출 것
---
--- [쥐 뼈 모형] 숨김 의류 KnoxVariants.KnoxCultistRats (models_X/Skinned/Clothes/Knox_CultistRats.x).
---   쥐 6마리를 1/1000 크기로 만들어 빈 뼈 Bip01_Prop1·Bip01_Prop2·Bip01_BackPack 에 앞뒤로 2마리씩 실었다.
---   PrayLoop·Swarm 만 그 뼈들의 크기 키를 1000 으로 올린다 -> 그 클립이 재생될 때만 보인다. 다른 클립에서는 점.
---
--- [노드] AnimSets/zombie/<상태>/KnoxCultist_<이름>.xml. 조건 VAR_ANIM(STRING) == 클립 이름.
---   재생 위치는 클립마다 따로 둔 변수(progressVar)에 0~1 로 넣는다 (m_TrackTimeToVariable).

KnoxCultist = KnoxCultist or {}
local C = KnoxCultist

C.NET  = "KnoxCultist"
C.KIND = "cultist"

C.VAR_ANIM     = "KnoxCultistAnim"   -- 노드 조건 (STRING): "" | PrayStart | PrayLoop | PrayEnd | Retrieve | RetrieveEnd | Swarm | Ground | VanishCollapse | VanishRise
C.VAR_RAT_DASH = "KnoxRatDash"       -- 쥐 빠른 달리기 노드 조건 (BOOL)

C.RAT_TYPE   = "knoxcultistrat"
C.RAT_BREED  = "grey"
C.RAT_MODKEY = "KnoxCultistRat"      -- 쥐 modData 표식

-- 클립 길이 (ms)
C.CLIP_MS = {
    PrayStart = 1600,
    PrayLoop  = 2000,
    PrayEnd   = 1533,
    Retrieve  = 1500,
    RetrieveEnd = 950,
    Swarm     = 2000,
    Ground    = 2133,
    VanishCollapse = 3050,
    VanishRise     = 3800,
}

-- 재생 순서
C.SEQ = {
    release = { "PrayStart", "PrayLoop", "PrayEnd" },
    swarm   = { "Retrieve", "Swarm" },          -- 랫스웜 전체: 회수하고 바로 돌진
    recall  = { "Retrieve", "RetrieveEnd" },    -- 리트리브만: 쥐를 회수하고 대기로 돌아온다 (경계 해제)
    swarmOnly = { "Ground" },                  -- 스웜만: 대기 자세에서 바로 땅을 짚어 쥐를 돌진시킨다
    collapse = { "VanishCollapse" },            -- 배니시 1페이즈: 땅속으로 잠긴다 (끝나면 몸이 바닥 아래에 있다)
    rise     = { "VanishRise" },                -- 배니시 2페이즈: 쥐탑에서 나타난다
    vanish   = { "VanishCollapse", "VanishRise" }, -- 제자리에서 둘을 이어 재생 (시험용)
}

-- 제자리에 고정하고 동작을 틀 수 있는 애니메이션 상태 (밴시 포효와 같다)
C.HOLD_STATES = { walktoward = true, lunge = true, idle = true, ["face-target"] = true }

-- ── 스킬 수치 (전부 임시값) ─────────────────────────────────────────────────
C.RADIUS              = 3       -- 풀린 쥐가 도는 반경 (칸)
C.RELEASE_COOLDOWN_MS = 20000   -- 릴리즈를 다시 쓸 수 있을 때까지
C.CALM_MS             = 30000   -- 표적 없이 이만큼 지나면 쥐를 거둔다 (경계 해제)
C.SWARM_MIN_RATS      = 10      -- 살아 있는 쥐가 이보다 적으면 랫스웜을 안 쓴다
C.SWARM_MIN_DIST      = 4       -- 표적과의 거리 (칸)
C.SWARM_MAX_DIST      = 14
C.SWARM_COOLDOWN_MS   = 20000
C.SWARM_AFTER_RELEASE_MS = 3000 -- 릴리즈가 끝나고 랫스웜까지 최소 간격

C.LEAP_RANGE = 0.9              -- 이 거리(칸) 안에 들면 도약 시작
C.LEAP_MS    = 300              -- 도약 시간. 지나면 서버가 쥐를 지운다
C.LEAP_TOP_MIN = 0.15           -- 코트에 파고드는 높이 (층 단위, 1층 = 모델 2.449 단위)
C.LEAP_TOP_MAX = 0.27
C.LEAP_ARC     = 0.05           -- 포물선 추가 높이 (층)

C.SWARM_OUT_A_MS = 530          -- Swarm 클립 시작 뒤 첫 쥐가 손끝에서 나오는 시각
C.SWARM_OUT_B_MS = 1200         -- 마지막 쥐
C.HAND_FWD   = 0.37             -- 땅을 짚은 손끝 위치: 컬티스트 앞으로 (칸)
C.HAND_RIGHT = 0.11             -- 오른쪽으로 (칸)
C.DASH_TILES   = 10             -- 돌진 거리 (칸)
C.DASH_FAN_DEG = 8.53           -- 좌우로 퍼지는 각 (도). 10칸 끝에서 폭 3칸
C.DASH_MAX_MS  = 4000           -- 이 시간이 지나면 못 닿아도 돌진을 끝낸다

C.RAT_DETECT       = 6          -- 쥐가 플레이어를 알아채는 거리 (칸)
C.RAT_LEASH        = 14         -- 컬티스트에게서 이보다 먼 플레이어는 쫓지 않는다 (칸)
C.BITE_RANGE       = 0.75       -- 무는 거리 (칸)
C.BITE_COOLDOWN_MS = 1500
C.BITE_DAMAGE      = 2          -- 발·정강이 한 부위에 주는 피해 (BodyPart.AddDamage). 전체 체력으로는 약 0.4
C.BITE_SCRATCH_PCT = 25         -- 긁힌 상처가 남을 확률 (%). 좀비 감염은 없다

-- 릴리즈: 쥐가 바닥에 닿는 시각과 자리. { PrayLoop 시작 뒤 ms, 앞(칸), 오른쪽(칸) }. 뼈 모형 연출(swarm.py)에서 뽑은 값
C.RELEASE_DROPS = {
    {  255, -0.276, -0.329 },
    {  290,  0.173,  0.021 },
    {  324, -0.261, -0.312 },
    {  359, -0.041,  0.282 },
    {  394,  0.159, -0.124 },
    {  428, -0.044,  0.280 },
    {  463, -0.348,  0.083 },
    {  498,  0.032, -0.206 },
    {  533, -0.358,  0.084 },
    {  567,  0.298, -0.280 },
    {  602, -0.114, -0.159 },
    {  637,  0.294, -0.279 },
    {  671, -0.088,  0.280 },
    {  706, -0.170, -0.019 },
    {  741, -0.093,  0.273 },
    {  775,  0.222, -0.330 },
    {  810, -0.098,  0.102 },
    {  845,  0.206, -0.318 },
    {  880,  0.273,  0.197 },
    {  914,  0.039,  0.111 },
    {  949,  0.277,  0.206 },
    {  984, -0.211, -0.352 },
    { 1018,  0.126,  0.002 },
    { 1053, -0.214, -0.351 },
    { 1088,  0.120,  0.312 },
    { 1122,  0.091, -0.143 },
    { 1157,  0.099,  0.270 },
    { 1192,  0.201, -0.377 },
    { 1226, -0.041, -0.209 },
    { 1261,  0.195, -0.367 },
    { 1296, -0.310,  0.181 },
    { 1330, -0.173, -0.146 },
    { 1365, -0.294,  0.168 },
    { 1400,  0.087, -0.419 },
    { 1435, -0.201, -0.003 },
    { 1469,  0.081, -0.401 },
    { 1504,  0.188,  0.270 },
    { 1539, -0.104,  0.106 },
    { 1573,  0.191,  0.270 },
    { 1608, -0.156, -0.377 },
    { 1643,  0.051,  0.099 },
    { 1677, -0.144, -0.372 },
    { 1712,  0.030,  0.270 },
    { 1747,  0.152, -0.021 },
    { 1782,  0.045,  0.271 },
    { 1816,  0.247, -0.279 },
    { 1851,  0.129, -0.158 },
    { 1886,  0.243, -0.259 },
    { 1920,  0.149,  0.066 },
    { 1955,  0.005, -0.204 },
}

--- 클립 이름 -> 재생 위치 변수 이름
function C.progressVar(clip)
    return "KnoxCultist" .. tostring(clip) .. "T"
end

function C.isCultist(zombie)
    return zombie ~= nil and KnoxVariantId ~= nil and KnoxVariantId.kindOf(zombie) == C.KIND
end

--- 정면 (fx, fy) 기준 "앞 fwd 칸, 오른쪽 right 칸" 을 월드 좌표 차로 바꾼다. 오른쪽 = (-fy, fx)
function C.offset(fx, fy, fwd, right)
    return fx * fwd - fy * right, fy * fwd + fx * right
end

--- 쥐인지 (종류 이름으로 본다. modData 는 클라에 안 올 수 있다)
function C.isRat(animal)
    return animal ~= nil and animal:getAnimalType() == C.RAT_TYPE
end
