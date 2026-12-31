-- KnoxSlammer: 슬래머(돌진 특수좀비) 공용 상수와 통신 경로 (B42).
--
-- [동작]
--   대상 플레이어가 TRIGGER_MIN~TRIGGER_MAX 칸 안이고 사이가 트여 있으면
--   예고(warn) -> 돌진(sprint) -> 회복(recovery) 순서로 진행한다.
--   돌진 중 닿은 플레이어는 넘어지고 피해를 입으며, 돌진은 멈추지 않고 계속된다(여러 명 관통).
--   돌진 중 벽·문·창문·울타리에 막히면 충돌(crash): 앞을 막은 문·창문·바리케이드를 부수고
--   휘는 울타리는 휘거나(첫 충돌) 무너뜨린다(이미 휜 것). 슬래머는 넘어진다.
--   [12-09 공격 체계 개편] 바닐라 물기는 없다(setNoTeeth(true), client/KnoxVariants/variants.lua initVariant).
--   슬래머의 공격은 타격기 셋뿐이고 감염(물림)은 없다.
--     대쉬슬램(돌진)  : 위 돌진. 맞으면 넘어짐 + 기존 피해(applyHit)
--     도어슬램        : 바닐라가 물려던 순간(AttackState) 해머링 ZAttack 으로 내려친다. 바닐라 물기 관문을 재현해
--                       통과하면 넘어뜨리고 바닐라 무상처 굴림(①) 뒤 슬램 부상. 실패면 헛스윙(아무 일 없음)
--     그라운드슬램    : 바닥 상태(넘어짐·앉기 포함) 대상에게 0~5칸 거리 맞춤 점프 후 내려찍기. 착지 반경 1칸,
--                       바닥 100% / 일어나는 중 70% / 서 있음 30% 명중. 명중이면 슬램 부상, 빗나감은 넘어뜨리기만
--   확률 굴림은 전부 서버. 클라는 보고하고(관문·착지 위치·자기 상태), 서버가 재검사 후 넘어뜨림(Knock)을 방송한다.
--   기획: 프로젝트 문서 이 모드_슬래머_쓰러진플레이어공격_바닐라판정_20261208.md
--   돌진 거리 12칸은 소유 클라가 자기 쪽 위치로 잰다(서버 위치는 소유 클라 패킷이라 늦게 따라온다.
--   서버만 재면 실측 18~26칸을 가서야 멈췄다). 소유 클라가 Arrive 를 보내고 바로 회복으로 넘어간다.
--
--   클립은 원본 것을 그대로 쓰고(예고음은 이 모드 자체 제작으로 교체, 아래 S.WARN_SOUND. anims_X/Zombie/Zombie_KnoxSlammer_*.glb. 버전 폴더(42/)의
--   anims_X 는 common/media/anims_X 가 없으면 Zombie·Bob·Kate 같은 메시 폴더만 읽힌다(ModelManager.java:1838~1865),
--   sound/KnoxSlammer_ChargeWarn.ogg), 시간·거리·방향·파괴·취소 규칙도 원본 값을 따른다.
--   원본과 다른 점은 요청으로 바꾼 것뿐이다: 랜덤 외형(원본 남자 고정),
--   피해(원본 차량충돌 공식 -> 전체 체력 20 + 부위 부상), 체력 샌드박스, 돌진 거리 12칸 상한, 발동 거리 8칸(원본 5),
--   돌진 속도 2배(m_SpeedScale 1.40 -> 2.80), 맞은 플레이어 넘어짐 클립, 돌진 후 헛공격 방지(client/KnoxVariants/slammer.lua resumeVanilla).
--
-- [바닐라 상태와의 공존]
--   이동 고정은 AI 상태만 무동작 상태로 바꾸고 애니메이션 상태(ActionContext)는 그대로 둔다.
--   그래서 고정해도 되는 애니메이션 상태에서만 고정하고(HOLD_STATES), 그 밖의 상태
--   (climbfence·climbwindow·hitreaction·staggerback 등)에서는 손을 떼 바닐라가 끝내게 둔다.
--   풀 때는 애니메이션 상태 이름에 맞는 바닐라 AI 상태로 되돌린다(어긋나면 그 자리에 굳는다).
--
-- [권위 분리]
--   * 단계 결정·피해·장애물 파괴는 서버(server/KnoxSlammerServer.lua). 좀비 표식
--     modData["KVVariant"] 가 서버 좀비에도 있고, 서버 좀비의 target 은 소유 클라 패킷으로
--     채워진다(NetworkZombieAI.java:238~245).
--   * 좀비 이동·자세는 소유 클라(client/KnoxVariants/slammer.lua). 좀비 위치는 소유 클라가 시뮬레이션해
--     서버로 올린다. 돌진 이동은 돌진 클립의 루트모션으로 한다(doDeferredMovement 는 AI 상태와
--     무관하게 적용, IsoGameCharacter.java:1602).
--   * 애니메이션 변수는 네트워크로 안 간다(ZombiePacket 에 커스텀 변수 필드 없음). 서버가 단계를
--     방송하고 모든 클라가 자기 쪽 좀비 객체에 VAR_PHASE 를 세운다. AnimSets 노드는 좀비가 어느
--     상태(소유 클라의 walktoward/attack, 비소유 클라의 *-network 등)에 있든 덮어쓰도록 상태마다 깔려 있다.
--   * 명중 판정은 피격자 클라(자기 몸을 넘어뜨리는 건 그 클라 몫), 피해는 서버(BodyPart 서버 권위).
--
-- [SP] 서버·클라 Lua 가 한 VM 이고 sendServerCommand 가 동작하지 않으므로 핸들러를 직접 부른다.
--   SP 좀비 onlineID 는 전부 -1 이라 좀비 객체를 같이 넘긴다.

KnoxSlammer = KnoxSlammer or {}
local S = KnoxSlammer

S.NET  = "KnoxSlammer"
S.KIND = "slammer"

-- 애니메이션 단계 변수 (AnimSets/zombie/*/KnoxSlammer_*.xml 의 STRING 조건)
S.VAR_PHASE = "KnoxSlammerPhase"
-- 예고 클립 재생 위치 (0~1). 예고 노드가 m_TrackTimeToVariable 로 읽는다 (원본 ActionProgress)
S.VAR_PROGRESS = "KnoxSlammerProgress"
-- 예고 클립 (12-22): Zombie_KnoxSlammer_RoarLean 1.5초 전체. 발 구르기 -> 정면 포효(~1.1초) -> 뒤로 젖힘(~1.5초).
-- 예고 1.5초(S.WARN_MS) 동안 재생 위치를 0 -> 0.999 로 보낸다. 1.0 이면 트랙이 끝난 것으로 처리되므로
-- (AnimationTrack.isFinished: 현재 시간 >= 클립 길이) 끝에 닿기 직전에서 멈춘다.
-- 이전 클립 Zombie_KnoxSlammer_Warn(퓨커 젖히기 0~40프레임)으로 되돌릴 때는 40 / 90.
S.WARN_CLIP_END = 0.999
-- 맞은 플레이어 변수 (STRING). 값에 맞는 피격 노드가 바닐라 넘어짐 대신 튼다.
--   AnimSets/player/bumped/KnoxSlammer*.xml   : 서 있거나 이미 넘어지는 중(bumped)
--   AnimSets/player/knockeddown/KnoxSlammer*.xml: 일어나는 중·앉기·가구 앉기 (bumped 전이가 없어 knockeddown 으로 넣는다)
--   같은 상태에서 다시 맞으면 값에 "_r" 을 붙였다 뗐다 해서 노드를 바꿔 클립을 처음부터 다시 튼다(같은 클립 노드 두 벌).
S.VAR_PLAYER_FALL = "KnoxSlammerFall"
S.FALL_KIND = {
    charge_front = "Bob_Knox_SlammerChargeHit",       -- 대쉬슬램 앞 (뒤로 5칸, 등으로 누움)
    charge_back  = "Bob_ValultOver_SprintFail",         -- 대쉬슬램 뒤 (앞으로 약 5칸, 엎어짐)
    ground_front = "Bob_Knox_SlammerGroundHitFront",  -- 그라운드·도어슬램 앞 (뒤로 3칸, 등으로 누움)
    ground_back  = "Bob_Knox_SlammerGroundHitBack",   -- 그라운드·도어슬램 뒤 (앞으로 3칸, 엎어짐)
}
-- 피격 클립별 넉백 거리(칸) = 클립 Translation_Data 끝값 x MotionScale 1.6
S.KNOCK_DIST = { charge_front = 5.0, charge_back = 5.04, ground_front = 3.0, ground_back = 3.0 }
-- knockeddown 경로 전용 넉백 곡선. 엔진은 PlayerKnockedDown 상태에서 클립 루트모션을 버린다
-- (IsoGameCharacter.doDeferredMovement: isCurrentState(PlayerKnockedDown) -> resetDeferredMovementAccum).
-- 그래서 일어나는 중·앉은 채로 맞으면 클립만 돌고 제자리에 남는다(12/19 인게임). 그 경로에서는
-- client/KnoxVariants/slammer.lua knockPush 가 이 곡선대로 직접 민다. bumped 경로는 엔진 루트모션 그대로.
--   ms = 클립 길이, f = 클립 Translation_Data 누적 이동 비율(0~1)을 길이 16등분 지점에서 뽑은 값(17개).
--   charge_back 은 바닐라 클립(Bob_ValultOver_SprintFail)이라 곡선을 못 뽑아 charge_front 값을 쓴다(근사).
--   클립을 바꾸면 이 표도 다시 뽑을 것.
S.KNOCK_CURVE = {
    ground_front = { ms = 1600, f = { 0.0, 0.161, 0.205, 0.209, 0.319, 0.491, 0.69, 0.796, 0.886, 0.976, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0 } },
    ground_back  = { ms = 2400, f = { 0.0, 0.169, 0.353, 0.519, 0.649, 0.765, 0.848, 0.944, 0.991, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0 } },
    charge_front = { ms = 1400, f = { 0.0, 0.158, 0.382, 0.554, 0.668, 0.75, 0.817, 0.871, 0.919, 0.958, 0.975, 0.988, 1.0, 1.0, 1.0, 1.0, 1.0 } },
    charge_back  = { ms = 1400, f = { 0.0, 0.158, 0.382, 0.554, 0.668, 0.75, 0.817, 0.871, 0.919, 0.958, 0.975, 0.988, 1.0, 1.0, 1.0, 1.0, 1.0 } },
}
-- 피격 뒤 ms 가 지났을 때의 누적 이동 비율(0~1). 표 사이는 직선 보간
function S.knockFrac(kind, ms)
    local c = S.KNOCK_CURVE[kind]
    if not c then return 1 end
    if ms <= 0 then return 0 end
    if ms >= c.ms then return 1 end
    local n = #c.f - 1
    local pos = ms / c.ms * n
    local i = math.floor(pos)
    local a = c.f[i + 1]
    local b = c.f[i + 2] or a
    return a + (b - a) * (pos - i)
end
-- 콤보 조준: 넘어뜨린 뒤 이 시간 안에 그라운드슬램이 발동하면 지금 위치가 아니라 날아가서 멈출 지점
-- (넘어진 순간 위치 + 날아가는 방향 x KNOCK_DIST)을 찍는다. 도어슬램 -> 즉시 그라운드슬램 콤보가
-- 날아가기 전 거리로 뛰어 빗나가던 문제(12/09 인게임). 벽에 막혀 덜 날아가면 슬래머도 그 벽에서 멈춘다.
S.GROUND_PREDICT_MS = 2500
-- 날아가는 방향 (세 공격 공통, client/KnoxVariants/slammer.lua knockDir):
--   앞뒤 = 플레이어가 보는 방향 기준 슬래머가 앞 반쪽이면 앞, 정확히 옆(90°) 포함 나머지는 뒤.
--   후보 = 앞 피격이면 플레이어 등 뒤쪽, 뒤 피격이면 정면 쪽. 기준선(아래) ±KNOCK_MAX_DEG 안으로 맞춘다.
--   기준선: 대쉬슬램 = 돌진 방향, 그라운드슬램 = 발동 때 슬래머 -> 대상(서버가 잼), 도어슬램 = 슬래머가 보는 방향.
S.KNOCK_MAX_DEG = 30

S.PH = {
    NONE     = "none",
    WARN     = "warn",
    SPRINT   = "sprint",
    RECOVERY = "recovery",
    CRASH    = "crash",
    GROUND   = "ground",
}

-- ── 그라운드슬램 (AnimSets/zombie/*/KnoxSlammer_GroundSlam.xml, anims_X/Zombie/Zombie_KnoxSlammer_GroundSlam.x) ──
-- 클립: 제자리 내려찍기(Bip01 전진·좌우 드리프트 제거). 3.70초 = 111프레임(30fps), 노드 속도 1.0.
--   도약 프레임 16, 두 손 착지 프레임 51(1.70초). 착지 손(두 손 가운데)은 루트 앞 GROUND_HAND_REACH 칸.
-- 전진은 소유 클라가 좌표를 밀어서 낸다: 전진량 = 발동 순간 잰 대상 거리 - GROUND_HAND_REACH (음수면 뒤로 미끄러짐).
--   미는 모양 = 원본 클립 Bip01 전진 곡선(GROUND_CURVE)을 착지 프레임에서 1이 되게 정규화. 길이 막히면 멈춘다.
S.GROUND_TRIGGER_MAX = 5        -- 발동 거리 0~5칸 (12-09 사용자 지시: 3 -> 5)
S.GROUND_COOLDOWN_MS = 5000     -- 그라운드슬램이 끝난 뒤 다음 그라운드슬램까지 (슬래머별)
S.GROUND_CLIP_MS     = 3700
S.GROUND_FPS         = 30
S.GROUND_LAND_FRAME  = 51
S.GROUND_LAND_MS     = 1700
S.GROUND_HAND_REACH  = 0.333
S.GROUND_HIT_RADIUS  = 1.0      -- 착지점 ~ 대상 골반. 밖이면 아무 일 없음. 길이 막혔을 때 파괴 반경도 같다
S.GROUND_HIT_CHANCE  = { floor = 100, getup = 70, standing = 30 }
--   파일 앞 0.65초는 도약 뒤 공중에서 깔리는 저음 상승이고, 0.65초에 충격이 온다. 그래서 착지(GROUND_LAND_MS)보다
--   GROUND_SOUND_LEAD_MS 먼저 재생해 충격이 두 손 착지 프레임에 맞게 한다. 모든 클라가 자기 시계로 낸다.
--   파일을 바꾸면 LEAD 도 새 파일의 충격 위치로 바꿀 것.
S.GROUND_SOUND         = "KnoxSlammer_GroundSlam"
S.GROUND_SOUND_LEAD_MS = 650
-- 기합 (12-09): 해머링 기합과 같은 방식(바닐라 JL 성우 음성 x warn 포효 교차 합성)으로 만든 두 소리. 좀비 목소리 채널(playVocals).
--   흡(sound/KnoxSlammer_GroundHup.ogg, 0.79초, 최대 0.41초): 발동 순간 낸다 -> 도약(프레임 16 = 0.53초) 직전에 가장 커진다.
--   챠(sound/KnoxSlammer_GroundCha.ogg, 0.31초, 최대 0.12초): GROUND_CHA_AT_MS 에 낸다 -> 착지(1.70초) 0.05초 전에 가장 커진다.
S.GROUND_HUP_SOUND = "KnoxSlammer_GroundHup"
S.GROUND_CHA_SOUND = "KnoxSlammer_GroundCha"
S.GROUND_CHA_AT_MS = 1530
S.GROUND_START_STATES = { walktoward = true, lunge = true, idle = true, ["face-target"] = true, attack = true,
                          pathfind = true }
-- 원본 전진 곡선 (프레임 0~111, 칸). 착지 51 = 0.825
S.GROUND_CURVE = {
    0.000,0.000,0.001,0.001,0.001,0.002,0.002,0.003,0.007,0.015,0.023,0.033,0.043,0.051,0.057,0.059,0.105,0.148,0.188,0.226,
    0.261,0.293,0.325,0.356,0.386,0.416,0.445,0.475,0.504,0.532,0.559,0.584,0.608,0.629,0.649,0.670,0.691,0.712,0.734,0.752,
    0.766,0.775,0.780,0.784,0.789,0.792,0.797,0.797,0.801,0.810,0.816,0.825,
}

-- ── 도어슬램 (AnimSets/zombie/attack(-network)/KnoxSlammer_DoorSlam.xml) ──
-- 바닐라가 물기를 시작하는 AttackState 에서 ZAttack(해머링과 같은 클립·속도 0.80)을 튼다. 끝에 ZombieBiteDone 을 세워
-- 바닐라처럼 attack -> idle 로 한 번씩 끊긴다. 타격 = attack 진입 + S.THUMP_HIT_MS (해머링 첫 타격과 같은 프레임 41/72).
-- 관문(바닐라 AttackState.triggerPlayerReaction 과 같음)은 대상 플레이어의 클라가 자기 화면 기준으로 검사한다.
S.DOOR_REACH        = 1.0       -- 바닐라 물기 거리
S.DOOR_HEIGHT       = 0.2       -- 바닐라 높이차 상한 (미만이어야 통과)
S.DOOR_SHOVE_PASS   = 75        -- 옆에서 밀치는 중이면 이 % 로 통과 (바닐라 Rand.Next(100) <= 75)
-- 서버 재검사 상한: 대상 클라가 DoorHit 에 실어 보낸 자기 화면 좌표(슬래머·플레이어)로 잰 거리.
-- 바닐라 ZombieHitPlayerPacket 과 같은 방식이다: 서버는 위치를 다시 재지 않고, 패킷 좌표로
-- AntiCheatHitShortDistance(10칸)만 본다. 서버 위치로 재면 걸어와서 첫 타격 때 서버 좀비 위치가
-- 늦게 따라와 클라에서 맞은 타격을 버렸다(12/09 인게임).
S.DOOR_CLAIM_MAX    = 10.0
-- 속도 (12-09 사용자 지시): 플레이어를 노리는 도어슬램은 문 부수는 해머링보다 1.3배 빠르다.
--   노드 m_SpeedScale 0.80 x 1.3 = 1.04 (AnimSets/zombie/attack(-network)/KnoxSlammer_DoorSlam.xml).
--   한 번 = 2.40초 / 1.04 = 2.31초, 타격 = 프레임 41/72 = 1.32초. 노드 속도를 바꾸면 아래 셋도 같이 바꿀 것.
S.DOOR_PERIOD_MS      = 2308    -- THUMP_PERIOD_MS / 1.3
S.DOOR_HIT_MS         = 1315    -- THUMP_HIT_MS / 1.3 (관문 검사·기합 시각의 기준)
S.DOOR_HIT_MIN_GAP_MS = 1500    -- 서버: 같은 슬래머의 DoorHit 최소 간격 (주기 2.31초, 지연 흔들림 허용)
-- 도어슬램 중 차지 금지 (12-09): 소유 클라가 도어슬램(attack) 진입마다 DoorStart 를 보내면 서버가 이 시간 동안
--   대쉬슬램 예고를 시작하지 않는다. 그 사이 이미 나간 예고는 소유 클라가 Reject 로 돌려보내고 서버가 취소한다.
S.DOOR_BLOCK_MS       = 2500    -- 도어슬램 한 번(2.31초) + 여유
-- 서버: 도어슬램 한 번이 끝날 때까지(소유 클라 DoorStart ~ DoorEnd) 그라운드슬램을 시작하지 않는다.
--   DoorEnd 를 못 받았을 때 이 시간이 지나면 끝난 것으로 본다.
S.DOOR_SWING_MAX_MS   = 3000

-- ── 슬램 부상 (그라운드슬램·도어슬램 공통, server/KnoxSlammerServer.lua slamInjury) ──
S.SLAM_HEALTH = 10              -- 전체 체력에서 깎는 양 (옷이 막으면 없음)
S.SLAM_PAIN   = 20
-- 종류 누적 %: 긁힘 50 / 찢어진 상처 20 / 깊은 상처 15 / 골절 15
S.SLAM_TYPES  = { { "scratch", 50 }, { "cut", 70 }, { "deep", 85 }, { "fracture", 100 } }

-- 플레이어 슬램 상태 분류 (그라운드슬램 발동·명중 확률)
--   floor   : 넘어지기 시작한 순간(isBumped + isBumpFall)부터 일어나기 전까지, isOnFloor, 넘어짐(knockeddown),
--             바닥에 앉기(isSitOnGround, sitonground*), 가구에 앉기(isSittingOnFurniture)
--   getup   : 일어나는 중 (getup 상태. 앉기에서 일어나는 것도 포함)
--   standing: 그 밖
function S.slamStateOf(p)
    local st = S.normState(p:getCurrentActionContextStateName()) or ""
    if st == "getup" then return "getup" end
    if (p:isBumped() and p:isBumpFall()) or st == "knockeddown" or p:isOnFloor() or p:isSitOnGround()
        or p:isSittingOnFurniture() or st == "sitonfurniture" or string.sub(st, 1, 11) == "sitonground" then
        return "floor"
    end
    return "standing"
end

-- 쓰러진 뒤 완전히 일어나 조작이 돌아오기 전까지(floor + getup)는 바닥으로 친다.
-- 대쉬슬램 대상 제외·그라운드슬램 발동이 쓴다. 명중 확률은 slamStateOf 3단계를 그대로 쓴다.
-- 도어슬램은 바닥 대상도 때린다(그라운드슬램이 우선이라 실제로는 그라운드슬램 쿨타임 중에만 들어간다).
function S.isDown(st)
    return st == "floor" or st == "getup"
end

-- 단계 길이 (ms). 원본 틱 값(60틱 = 1초)을 그대로 옮겼다.
S.WARN_MS        = 1500    -- 원본 90틱 (예고 클립 1.5초)
S.SPRINT_MAX_MS  = 4000    -- 원본 240틱
S.RECOVERY_MS    = 833     -- 원본 50틱 (회복 클립 0.833초)
S.CRASH_MS       = 17      -- 원본 1틱. 바로 바닐라 넉다운에 넘긴다
S.COOLDOWN_MS    = 10000   -- 원본 600틱. 돌진(sprint) 시작부터 다음 돌진 가능까지
S.CANCEL_RETRY_MS = 1000   -- 원본 60틱. 돌진이 중간에 취소되면 이만큼 뒤 다시 시도

-- 발동 거리 (칸). 붙어 있어도 돌진한다 (원본 TRIGGER_MIN_DISTANCE = 0).
S.TRIGGER_MIN = 0
S.TRIGGER_MAX = 8       -- 12-09 사용자 지시: 5 -> 8

-- 돌진 수치 (하드코딩)
S.CHARGE_DISTANCE = 12    -- 한 번 돌진의 최대 거리 (칸). 12-09 사용자 지시: 10 -> 12. 원본은 검사 안 함. 소유 클라가 재서 Arrive 로 알린다
S.HIT_DAMAGE      = 20    -- 전체 체력(100) 기준으로 깎는 양
-- 차량 충돌: 바닐라 BaseVehicle:crash(amount, front) 에 넘기는 값. 바닐라는 amount / CarDamageOnImpact 배율
-- (기본 1.3)을 부품 피해로 쓴다 -> 80 이면 앞 범퍼 쪽 부품(후드·앞유리·엔진 등)이 한 번에 약 60 깎인다.
-- 탑승자 피해(damagePlayers)·충돌음도 바닐라가 같이 처리한다.
S.VEHICLE_CRASH       = 80
S.VEHICLE_FIND_RANGE  = 4     -- 소유 클라: 차량 충돌 시 이 거리(칸) 안의 가장 가까운 차를 부딪힌 차로 본다
S.VEHICLE_CLAIM_RANGE = 15    -- 서버: 보고된 차와 서버 슬래머 위치의 최대 거리 (서버 위치가 늦게 따라와 넉넉히)
S.FRACTURE_CHANCE = 30    -- 부상 부위마다 골절 확률 (%), 나머지는 깊은 상처

-- 예고음: 이 모드 자체 제작 중성적 울음(sound/KnoxSlammer_ChargeWarn.ogg, 모노 1.5초, 음량은 파일에 반영 -
-- 평균 약 -24 dB, 스크립트 volume 1.0). 원본 파일은 거의 최대 음량이라 다른 소리보다 약 25 dB 컸다.
-- 거리·범주 설정은 원본과 같다(scripts/knox_variant_sounds.txt).
-- 재생도 원본과 같이 좀비 목소리 채널(getEmitter():playVocals)로 내고, 예고 동안 바닐라 좀비 울음은 끈다.
S.WARN_SOUND = "KnoxSlammer_ChargeWarn"

-- 문 두드리기(thump) 전용 해머링 (AnimSets/zombie/thump/KnoxSlammer_Thump.xml, anims_X/Zombie/Zombie_KnoxSlammer_ZAttack.x).
--   문·바리케이드·창문·건축물에 막혀 thump 상태가 되면 바닐라 두드리기 대신 해머링 클립을 튼다.
--   VAR_THUMP 는 모든 클라가 슬래머에 true 로 세운다(client/KnoxVariants/variants.lua initVariant). 노드 조건이다.
--   주먹이 닿으면 그 면의 장애물(바리케이드 + 문 등)을 확정으로 한 번에 다 부순다(사용자 지시 12-07: 확률 없음, 12-31: 한 번에 전부. 서버 server/KnoxSlammerServer.lua).
--     바닐라 IsoDoor.Thump 는 1.5칸 안 좀비가 2마리 이상일 때만 피해를 줘서 슬래머 혼자서는 문을 못 부순다.
--   판정 시각은 애니메이션을 직접 돌리는 소유 클라가 정한다(client/KnoxVariants/slammer.lua clientBlockThumpUpdate).
--     thump 상태에 들어간 순간 해머링 클립이 0프레임부터 돌므로, 그 시각 + THUMP_HIT_MS(주먹이 닿는 프레임 41/72),
--     그 뒤 THUMP_PERIOD_MS 마다 서버에 ThumpHit 를 보내고 서버가 받는 즉시 부순다(못 부순 경우에만 다음 타격이 온다).
--     [이전] 서버가 자기 시계로 굴렸다. 서버는 소유 클라 패킷이 와야 thump 를 알아채(getRealState) 타격보다 늦게 부서졌다.
--   부서지면 서버가 모든 클라에 ThumpBroken 을 보내고, 각 클라가 VAR_THUMP_TAIL 을 THUMP_TAIL_MS 동안 세워
--     꼬리 클립(Zombie_KnoxSlammer_ZAttackTail = ZAttack 프레임 41~72, AnimSets/zombie/*/KnoxSlammer_ThumpTail.xml)을
--     끝까지 튼다. 바닐라는 대상이 사라지면 bThump 가 거짓이 돼 thump 상태를 바로 떠나 해머링이 타격 지점에서 끊긴다.
--     소유 클라는 그동안 제자리에 고정하고(바라보는 방향 유지) 끝나면 바닐라 AI 로 되돌린다(사용자 지시).
--   클립 길이·노드 속도·ThumpFrame 위치를 바꾸면 아래 값도 같이 바꿀 것.
--   타격음: 바닐라는 ThumpType 이 DoorClaw 고 대상이 나무문·판자면 손톱 긁는 소리(ZombieClawWood)를 낸다
--   (ZombieThumpManager.getThumpSound). 주먹질에 안 맞아 슬래머는 ThumpType 을 THUMP_TYPE 으로 고정한다(클라).
S.VAR_THUMP         = "KnoxSlammerThump"
S.THUMP_PERIOD_MS   = 3000     -- 클립 2.40초 / 노드 m_SpeedScale 0.80
S.THUMP_HIT_PC      = 0.57     -- 노드 ThumpFrame (양 주먹이 문에 닿는 프레임 41/72)
-- 기합: 모든 클라가 내려칠 때마다 슬래머 목소리 채널로 낸다(client/KnoxVariants/slammer.lua clientThumpShoutUpdate).
--   해머링(thump)과 도어슬램(attack, 12-09) 둘 다. 클립은 같고 도어슬램이 1.3배 빨라 DOOR_HIT_MS·DOOR_PERIOD_MS 로 맞춘다.
--   소리(sound/KnoxSlammer_ThumpShout.ogg, 0.90초)는 바닐라 남자 기합 JL_MalePlayer_MeleeHeavySlow_06 을
--   warn 포효의 거친 성대로 교차 합성하고 낮춘 것. 최대 음량이 0.15초에 오므로 주먹이 닿기 THUMP_SHOUT_LEAD_MS 전에 시작한다.
S.THUMP_SHOUT_SOUND   = "KnoxSlammer_ThumpShout"
S.THUMP_SHOUT_LEAD_MS = 120    -- 첫 기합 = thump 진입 + THUMP_HIT_MS - 이 값 (소리 최대가 타격 순간에 오게)
S.THUMP_HIT_MS      = 1710     -- thump 진입부터 첫 타격까지 = THUMP_PERIOD_MS * THUMP_HIT_PC
S.THUMP_HIT_MIN_GAP_MS = 2000  -- 서버: 같은 슬래머의 ThumpHit 최소 간격 (주기 3.0초, 지연 흔들림 허용)
S.VAR_THUMP_TAIL    = "KnoxSlammerThumpTail"
S.THUMP_TAIL_MS     = 1300     -- 꼬리 클립 31프레임 / 30fps = 1.033초 / 노드 m_SpeedScale 0.80 = 1.29초
S.THUMP_TYPE        = "DoorBang"

-- 소유 클라가 AI 이동을 멈출 때 빌리는 바닐라 상태. IsoZombie 가 이 이름을
-- GenericDefaultState(enter/execute/exit 없음)로 등록한다(IsoZombie.java:657).
S.HOLD_STATE = "attackvehicle-network"

-- 단계별로 이동 고정을 허용하는 애니메이션 상태 (이름은 normState 로 정규화한 것).
--   "hold"     : 고정한다
--   "suppress" : 돌진 중 부딪혀 bumped 에 들어가면 바로 끝내고 돌진을 잇는다
--   "crash"    : 돌진 중 낮은 울타리에 닿아 바닐라가 넘기(climbfence)를 걸면 그 울타리 충돌로 본다.
--                소유 클라가 Crash(climb) 를 보내고 서버가 울타리를 부순다. 부술 수 있든 없든 다른 충돌과
--                똑같이 넘어진다(사용자 지시: 모든 충돌에 같은 넘어짐). [원본과 다름: 원본은 넘어간다]
--                바닐라는 좀비 AI 가 Attack/StaggerBack/ClimbOverFence/ClimbThroughWindow 가 아니면
--                벽 충돌 때 넘기를 건다(IsoMovingObject.checkHitHoppable). 고정 상태(GenericDefaultState)는
--                여기 안 걸려 돌진 중에도 넘기가 시작된다.
--   (없음)     : 손을 뗀다. 바닐라 상태가 끝날 때까지 기다린다. 충돌 판정도 하지 않는다.
local HOLD_COMMON = { walktoward = "hold", lunge = "hold", idle = "hold", ["face-target"] = "hold", attack = "hold" }
S.HOLD_STATES = {
    warn     = HOLD_COMMON,
    sprint   = { walktoward = "hold", lunge = "hold", idle = "hold", ["face-target"] = "hold", attack = "hold",
                 thump = "hold", bumped = "suppress", climbfence = "crash" },
    recovery = { walktoward = "hold", lunge = "hold", idle = "hold", ["face-target"] = "hold", attack = "hold",
                 thump = "hold" },
    ground   = { walktoward = "hold", lunge = "hold", idle = "hold", ["face-target"] = "hold", attack = "hold",
                 thump = "hold", pathfind = "hold" },
}
-- attack·idle 에서 시작하면 돌진이 끝날 때 애니메이션이 attack 에 남아 헛공격 모션이 나온다.
S.START_STATES = { walktoward = true, lunge = true }


S.clientHandler = nil   -- function(args, zombie)                  : client/KnoxVariants/slammer.lua
S.clientThumpBroken = nil -- function(args, zombie)                : client/KnoxVariants/slammer.lua
S.clientKnock   = nil   -- function(args, player, zombie)          : client/KnoxVariants/slammer.lua
S.serverHandler = nil   -- function(command, player, args, zombie) : server/KnoxSlammerServer.lua

function S.log(msg)
    print("[KnoxVariants][Slammer] " .. msg)
end

-- 슬래머 판별은 전용 아웃핏으로 한다 (shared/KnoxVariantId.lua). 서버도 같은 방법이라
-- 청크를 나갔다 온 슬래머(modData 가 버려짐)도 그대로 알아본다.
function S.isSlammer(zombie)
    return zombie ~= nil and KnoxVariantId.kindOf(zombie) == S.KIND
end

-- 애니메이션 상태 이름 정규화: 소문자, 경로 앞부분 제거, "-network" 꼬리 제거.
function S.normState(name)
    if type(name) ~= "string" or name == "" then return nil end
    local n = string.lower(name)
    n = string.gsub(n, "\\", "/")
    n = string.match(n, "([^/]+)$")
    if not n or n == "" then return nil end
    n = string.gsub(n, "%-network$", "")
    return n
end

-- 어깨빵 상태(bumped)를 이번 업데이트에 끝낸다. 반환: bumped 였으면 true
-- 이 상태를 나가는 조건은 BumpAnimFinished 하나뿐이고 (바닐라 actiongroups/zombie/bumped/to_idle.xml 등), 바닐라 어깨빵 클립의
-- 끝 이벤트만 그 값을 켠다. 우리 동작 노드가 대신 나오거나 BumpType 을 지우면 그 클립이 안 돌아 상태에 갇혀 굳는다
-- (12-31 영상: 스콜피아가 48초 동안 멈춤). BumpDone 과 ActiveAnimFinishing 은 좀비의 bumped 전이가 보지 않는다.
-- 값은 BumpedState.exit 가 지운다. bumped 가 아닐 때 켜 두면 다음 어깨빵이 바로 끝나므로 상태를 보고 켠다
function S.finishBump(z)
    if S.normState(z:getCurrentActionContextStateName()) ~= "bumped" then return false end
    z:setVariable("BumpAnimFinished", true)
    return true
end

-- 좀비의 현재 애니메이션 상태 (정규화).
--   MP 서버: 소유 클라가 올려 보낸 realState (NetworkZombieAI.java:180, 256)
--   그 외  : 자기 ActionContext 상태
function S.stateOf(zombie)
    if not zombie then return nil end
    if isServer() then
        local rs = S.normState(zombie:getRealState())
        if rs then return rs end
    end
    return S.normState(zombie:getCurrentActionContextStateName())
end

-- 서버 -> 모든 클라: 단계 통지. args = { zid, ph, seq, dx, dy }
function S.sendPhase(args, zombie)
    if isServer() then
        sendServerCommand(S.NET, "Phase", args)
    elseif S.clientHandler then
        S.clientHandler(args, zombie)
    end
end

-- 클라 -> 서버: 명중(Hit)·충돌(Crash)·돌진 거리 도달(Arrive)·해머링 타격(ThumpHit)·도어슬램 타격(DoorHit)·
--   그라운드슬램 착지 명중(GroundHit)·착지 파괴(GroundLand)·자기 슬램 상태(PState) 보고. args = { zid, seq, ... }
-- 서버 -> 모든 클라: 이 플레이어가 맞아 넘어진다. args = { pid, src = charge|door|ground, zid, bx, by }
--   맞은 클라는 직접 넘어지고(대쉬슬램은 이미 넘어졌으므로 무시), 다른 클라는 피격 클립 변수만 세운다.
--   SP 는 플레이어·좀비 객체를 같이 넘긴다.
function S.sendKnock(args, player, zombie)
    if isServer() then
        sendServerCommand(S.NET, "Knock", args)
    elseif S.clientKnock then
        S.clientKnock(args, player, zombie)
    end
end

-- 서버 -> 모든 클라: 해머링으로 대상이 부서졌다 (꼬리 클립 재생). args = { zid }
function S.sendThumpBroken(args, zombie)
    if isServer() then
        sendServerCommand(S.NET, "ThumpBroken", args)
    elseif S.clientThumpBroken then
        S.clientThumpBroken(args, zombie)
    end
end

function S.sendClaim(player, command, args, zombie)
    if isClient() then
        sendClientCommand(player, S.NET, command, args)
    elseif S.serverHandler then
        S.serverHandler(command, player, args, zombie)
    end
end

return S
