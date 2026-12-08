-- PongDuBanshee: 밴시(비명 특수좀비) 공용 상수와 통신 경로 (B42).
--
-- [동작] (2026-12-07 사용자 결정. 스크리머 시절엔 표적이 있으면 15초마다 비명)
--   느리게 달리는 뛰좀(AnimSets/zombie/*/PongDuBanshee_Sprint*.xml, 바닐라 뛰좀의 약 0.7배)이고
--   아래 순간에만 비명을 지른다.
--     spot  : 표적이 없다가 플레이어를 잡은 순간 (첫 발견)
--     flee  : 쫓는 중 표적이 멀어지는 중이거나(FLEE_DIST 칸 이상이고 직전 표본보다 멀어짐) 시야에서 사라진 순간
--     chase : 쫓는 중 CHASE_WINDOW_MS 동안 거리가 CHASE_CLOSE 칸 이상 줄지 않았을 때 (2026-12-07 추가.
--             거리를 일정하게 유지하며 도망치면 flee 가 안 걸리던 구멍 메우기). 어떤 비명이든 지르면 기준점을 다시 잡는다
--     death : 죽을 때 (하스스톤 죽음의 메아리처럼, 쿨다운 무시)
--   근접(공격 중이거나 NEAR_DIST 칸 이내)·쓰러짐 중에는 spot/flee/chase 를 지르지 않는다.
--   비명 = 소리(mutant_scream1/2) + 들은 좀비에게 표적 위치 전달(aggro.nudgeOnce) + 표적 좌표에 월드사운드
--          + 근처 플레이어 포효 피해(달리기·전력질주 불가·통증·귀막기, 아래 HIT_* 상수).
--   포효 모션(전용 클립 Zombie_PongDuBanshee_Roar, AnimSets/zombie/*/PongDuBanshee_Roar.xml)은 고정 가능한
--   애니메이션 상태(HOLD_STATES)일 때만 하고, 그동안 소유 클라가 제자리에 고정한다. 경로탐색(pathfind) 등
--   다른 상태면 모션 없이 소리·전달만 한다(움직이면서 제자리 클립을 틀면 미끄러진다).
--
-- [권위 분리]
--   * 비명 결정은 그 밴시를 맡은 소유 클라 한 곳(client/features/banshee.lua). 각 클라가 각자 판단하면
--     타이밍이 갈린다(애니메이션 변수는 네트워크로 안 간다).
--   * 소유 클라가 자기 쪽에서 바로 지르고 Scream 을 서버에 보낸다. 서버(server/PongDuBansheeServer.lua)는
--     보낸 클라를 뺀 모든 클라에 중계한다. 받은 클라는 소리·모션·자기 소유 좀비 전달을 한다.
--   * 단말마는 각 클라가 OnZombieDead 에서 소리만 내고, 월드사운드는 MP 서버(OnZombieDead)가 낸다.
--     서버 addSound 는 가상 좀비에 적용하고 범위 안 클라에 중계한다(WorldSoundManager.addSound -> GameServer.sendWorldSound).
--
-- [SP] 서버·클라 Lua 가 한 VM 이고 sendServerCommand 가 동작하지 않는다. 소유 클라 = 자기 자신이라 중계가 필요 없다.

PongDuBanshee = PongDuBanshee or {}
local B = PongDuBanshee

B.NET  = "PongDuBanshee"
B.KIND = "banshee"

-- 애니메이션 변수
B.VAR_SELF     = "PuppetBanshee"          -- 느린 달리기 노드 조건 (BOOL)
B.VAR_SPEED    = "BansheeSpeed"           -- 달리기·경로탐색 노드 m_SpeedScale
B.VAR_LUNGE    = "BansheeLungeSpeed"      -- 덮치기 노드 m_SpeedScale
B.VAR_ROAR     = "PongDuBansheeRoar"      -- 포효 노드 조건 (BOOL)
B.VAR_PROGRESS = "PongDuBansheeProgress"  -- 포효 클립 재생 위치 (0~1, m_TrackTimeToVariable)

-- 속도: Slower Sprinters(워크샵 2716710487) -43% 버전과 같은 값. 바닐라 뛰좀 달리기 0.80, 덮치기 0.90.
B.SPEED       = 0.57
B.LUNGE_SPEED = 0.57

-- 포효: 밴시 전용 클립 Zombie_PongDuBanshee_Roar(41프레임 1.33초)를 1.5초에 끝까지.
--   슬래머 예고 클립 앞 40프레임을 고친 것(무릎 더 낮게, 허리 더 젖힘. AnimSets/zombie/*/PongDuBanshee_Roar.xml 주석)
B.ROAR_MS       = 1500
B.ROAR_CLIP_END = 1.0

-- 비명 소리: Inhuman_banshee_shri_1 (sound/mutant_scream1.wav, 2026-12-07 교체. 음량은 옛 스크리머 음원 평균에 맞춰 파일에 반영)
-- 월드사운드 반경·세기는 스크리머 시절 값 그대로
B.SOUNDS        = { "mutant_scream1" }
B.SCREAM_RADIUS = 50
B.SCREAM_VOLUME = 50

-- 트리거 수치
B.MIN_GAP_MS        = 7000    -- 어떤 비명이든 다음 비명까지 최소 간격 (단말마 제외)
B.FLEE_COOLDOWN_MIN = 15000   -- flee 끼리의 간격 (무작위 MIN~MAX)
B.FLEE_COOLDOWN_MAX = 25000
B.FLEE_DIST         = 8       -- 이 거리(칸) 이상에서 멀어지는 중이면 flee
B.FLEE_GROW         = 0.3     -- 표본 간격 동안 이만큼(칸) 넘게 멀어져야 "멀어지는 중"
B.SAMPLE_MS         = 1000    -- 거리·시야 표본 간격
B.NEAR_DIST         = 2       -- 이 거리(칸) 이내면 spot/flee/chase 를 지르지 않는다
B.CHASE_WINDOW_MS   = 8000    -- chase: 이 시간 동안
B.CHASE_CLOSE       = 3       -- chase: 이 거리(칸) 이상 좁히지 못하면 포효

-- 포효 중 소유 클라가 이동을 고정해도 되는 애니메이션 상태 (정규화 이름, 슬래머 예고와 같다)
B.HOLD_STATES = { walktoward = true, lunge = true, idle = true, ["face-target"] = true }

-- 서버 중계 최소 간격 (같은 좀비, 지연 흔들림 허용)
B.RELAY_MIN_GAP_MS = 4000

-- 포효 근접 피해 (2026-12-07 사용자 결정): 비명(단말마 포함)을 지른 순간 밴시에서 HIT_RADIUS 칸 안·같은 층의 플레이어는
--   HIT_MS 동안 달리기·전력질주 불가(setAllowRun(false) + setAllowSprint(false) + 바닐라 CantSprint 무들, 2026-12-08 달리기 추가), 통증을 HIT_PAIN 으로 올리고,
--   상체만 귀를 막는다(AnimSets/player/maskingright|maskingleft/PongDuEarCover.xml). 걷기만 된다.
--   판정은 비명을 재생하는 각 클라가 자기 화면의 밴시 위치로 한다(소유 클라는 직접, 나머지는 서버 중계 Scream 수신 시).
--   통증은 서버 권위라 맞은 클라가 RoarPain 을 보내고 서버가 다시 넣어 syncPlayerStats 로 내려준다.
--   통증 유지: 바닐라 BodyDamage.Update 는 painEffect 가 0 이면 통증을 부상 합계로 바로 되돌리고(:2357~2368),
--   0 보다 크면 30FPS 프레임당 0.0233 씩만 깎는다(:2353). HIT_PAIN_EFFECT(30FPS 프레임 수)만큼 100 근처로 버틴다.
B.HIT_RADIUS      = 5       -- (2026-12-08) 3 -> 5
B.HIT_MS          = 3000    -- (2026-12-08) 2000 -> 3000
B.HIT_PAIN        = 100
B.HIT_PAIN_EFFECT = 90      -- 30FPS 기준 3초 (HIT_MS 와 맞춤, 2026-12-08 60 -> 90)
B.HIT_ON_DEATH    = true    -- 단말마에도 적용
B.EAR_MASK        = "PongDuEarCover"   -- RightHandMask/LeftHandMask 값 = 귀막기 노드 조건

function B.log(msg)
    print("[PongDu][Banshee] " .. msg)
end

function B.isBanshee(zombie)
    return zombie ~= nil and PongDuMutantId ~= nil and PongDuMutantId.kindOf(zombie) == B.KIND
end

return B
