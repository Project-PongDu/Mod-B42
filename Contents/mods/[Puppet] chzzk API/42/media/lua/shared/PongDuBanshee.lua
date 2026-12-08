-- PongDuBanshee: 밴시(비명 특수좀비) 공용 상수와 통신 경로 (B42).
--
-- [동작] (2026-12-07 사용자 결정, 2026-12-08 근접 주기 포효로 재설계. 스크리머 시절엔 표적이 있으면 15초마다 비명)
--   느리게 달리는 뛰좀(AnimSets/zombie/*/PongDuBanshee_Sprint*.xml, 바닐라 뛰좀의 약 0.7배)이고
--   아래 순간에만 비명을 지른다. 모두 표적 플레이어가 있을 때만(단말마 제외).
--     spot  : 표적이 없다가 플레이어를 잡은 순간 (첫 발견)
--     near  : 표적이 같은 층 NEAR_RADIUS 칸 이내이고 마지막 비명(종류 무관) 뒤 NEAR_ROAR_MIN~MAX_MS 경과
--             (2026-12-08 추가. 이벤트만으로는 근접전 내내 조용하던 구멍 메우기)
--     flee  : 쫓는 중 표적이 멀어지는 중이거나(FLEE_DIST 칸 이상이고 직전 표본보다 멀어짐) 시야에서 사라진 순간
--     chase : NEAR_RADIUS 칸 밖에서 CHASE_WINDOW_MS 동안 거리가 CHASE_CLOSE 칸 이상 줄지 않았을 때
--             (거리를 일정하게 유지하며 도망치면 flee 가 안 걸리던 구멍 메우기). NEAR_RADIUS 안에서는 기준점을 계속
--             다시 잡아 near 와 겹치지 않는다. 어떤 비명이든 지르면 기준점을 다시 잡는다
--     death : 죽을 때 (하스스톤 죽음의 메아리처럼, 쿨다운 무시)
--   일시 차단(포효 중·공격 동작(attack)·쓰러짐·넉다운·죽은척) 중에는 지르지 않는다. 버리지 않고:
--     near        = 차단이 풀리는 즉시 지른다 (기한 없음)
--     spot / flee = PENDING_MS 동안 보류했다가 풀리면 지르고, 넘으면 버린다
--   (예전의 "NEAR_DIST(2칸) 이내면 금지" 규칙은 2026-12-08 삭제. 근접은 near 가 맡는다)
--
-- [MP 소유권 이전] 트리거 상태는 소유 클라 메모리에 있다. 서버 중계를 받은 클라도 그 밴시의 마지막 비명 시각과
--   발견 여부를 기록해 두어, 소유권을 넘겨받으면 이어서 판정한다. 중계를 한 번도 못 받은 채 표적이 이미 있는
--   밴시를 넘겨받으면 spot 없이 상태만 잡는다(소유권이 오갈 때마다 spot 이 다시 나던 구멍, 2026-12-08).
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

-- 포효: 밴시 전용 클립 Zombie_PongDuBanshee_Roar(41프레임 1.33초, 프레임 0~40).
--   슬래머 예고 클립 앞 40프레임을 고친 것(무릎 더 낮게, 허리 더 젖힘. AnimSets/zombie/*/PongDuBanshee_Roar.xml 주석)
-- 시간 곡선 (2026-12-08 사용자 결정, 포효 뷰어 아티팩트의 구간 편집기로 맞춤): {클립 프레임, 시작부터 ms}.
--   점 사이는 직선으로 잇는다. 같은 ms 에 두 점이 있으면 그 구간은 건너뛴다(지금은 준비 구간 0~7 생략).
--   구간: 0~7 준비 / 7~18 웅크림 / 18~26 멈춤 / 26~32 일어섬 / 32~40 젖힘. 이전 값은 1.5초 균등.
B.ROAR_CURVE    = { {0, 0}, {7, 0}, {18, 270}, {26, 1040}, {32, 1560}, {40, 2620} }
B.ROAR_HOLD_MS  = 0       -- 곡선이 끝난 뒤 마지막 자세(프레임 40)로 멈춰 있는 시간
B.ROAR_MS       = 2620    -- 포효 전체 길이 = 곡선 끝 + ROAR_HOLD_MS. 제자리 고정도 이 시간 동안
B.ROAR_FRAMES   = 40      -- 클립 마지막 프레임 번호 (PongDuBansheeProgress 1.0 = 프레임 40)

-- 포효 시작부터 ms 가 지났을 때 클립 진행도(0~1)
function B.roarProgress(ms)
    local c = B.ROAR_CURVE
    if ms <= c[1][2] then return c[1][1] / B.ROAR_FRAMES end
    for i = 2, #c do
        local f0, t0 = c[i - 1][1], c[i - 1][2]
        local f1, t1 = c[i][1], c[i][2]
        if ms < t1 then
            local a = 0
            if t1 > t0 then a = (ms - t0) / (t1 - t0) end
            return (f0 + (f1 - f0) * a) / B.ROAR_FRAMES
        end
    end
    return c[#c][1] / B.ROAR_FRAMES
end

-- 비명 소리: Inhuman_banshee_shri_1 (sound/mutant_scream1.wav, 2026-12-07 교체. 음량은 옛 스크리머 음원 평균에 맞춰 파일에 반영,
--   2026-12-08 파일 음량 1.5배(+3.5dB, 최고 -4.5dB). 3.000초 48kHz 스테레오)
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
B.CHASE_WINDOW_MS   = 8000    -- chase: 이 시간 동안
B.CHASE_CLOSE       = 3       -- chase: 이 거리(칸) 이상 좁히지 못하면 포효
B.NEAR_ROAR_MIN_MS  = 9000    -- near: 마지막 비명 뒤 이 범위에서 무작위로 (2026-12-08 사용자 결정 10초 ±1)
B.NEAR_ROAR_MAX_MS  = 11000
B.PENDING_MS        = 3000    -- spot/flee 가 일시 차단에 걸렸을 때 보류하는 최대 시간

-- 포효 중 소유 클라가 이동을 고정해도 되는 애니메이션 상태 (정규화 이름, 슬래머 예고와 같다)
B.HOLD_STATES = { walktoward = true, lunge = true, idle = true, ["face-target"] = true }

-- 서버 중계 최소 간격 (같은 좀비, 지연 흔들림 허용)
B.RELAY_MIN_GAP_MS = 4000

-- 포효 근접 피해 (2026-12-07 사용자 결정): 비명(단말마 포함)을 지른 순간 밴시에서 HIT_RADIUS 칸 안·같은 층의 플레이어는
--   HIT_MS 동안 달리기·전력질주 불가(setAllowRun(false) + setAllowSprint(false) + 바닐라 CantSprint 무들, 2026-12-08 달리기 추가), 통증을 HIT_PAIN 으로 올리고,
--   상체만 귀를 막는다(AnimSets/player/maskingright|maskingleft/PongDuEarCover.xml). 걷기만 된다.
--   판정은 비명을 재생하는 각 클라가 자기 화면의 밴시 위치로 한다(소유 클라는 직접, 나머지는 서버 중계 Scream 수신 시).
--   통증은 서버 권위라 맞은 클라가 RoarPain 을 보내고 서버가 다시 넣어 syncPlayerStats 로 내려준다.
--   통증 곡선 (2026-12-08): HIT_MS 동안 HIT_PAIN 유지 -> HIT_PAIN_FALL_MS 동안 맞기 전 통증까지 직선으로 내림.
--   바닐라 BodyDamage.Update(b42.22.2 :2353~2378)는 painEffect 가 0 이면 매 틱 통증을 부상 합계로 바로 되돌리고,
--   0 보다 크면 30FPS 프레임당 0.0233 씩만 깎는다. 예전엔 painEffect 만 걸어 놔서 3초 동안 100 -> 98 정도만 내려가다
--   painEffect 가 0 이 되는 순간 부상 합계(보통 0)로 뚝 떨어졌다. 이제 곡선이 끝날 때까지 매 틱 통증을 직접 넣고
--   painEffect 를 HIT_PAIN_EFFECT(30FPS 프레임 수)로 계속 채워 바닐라 되돌리기를 막는다. 끝나면 painEffect 를 0 으로.
--   SP 는 클라(banshee.lua hitTick), MP 는 통증이 서버 권위라 서버(PongDuBansheeServer.lua)가 같은 곡선을 돌린다.
--   신음: 바닐라 통증 무들 신음(Moodle.java PainMoodle)은 120 업데이트마다만 검사해서 짧은 통증엔 안 나올 수 있어
--   첫 피격 때 맞은 플레이어가 직접 HIT_VOICE 음성을 낸다(transmitPlayerVoiceSound, MP 면 주변에도 들림).
--   통증이 50 을 넘으면 바닐라 무들도 PainMoodle 을 낼 수 있어서 겹치지 않게 다른 소리를 쓴다.
B.HIT_RADIUS      = 5       -- (2026-12-08) 3 -> 5
B.HIT_MS          = 3000    -- (2026-12-08) 2000 -> 3000
B.HIT_PAIN        = 100
B.HIT_PAIN_FALL_MS = 5000   -- 유지 뒤 맞기 전 통증까지 내려가는 시간 (2026-12-08)
B.HIT_PAIN_EFFECT = 30      -- 곡선 중 매 틱 다시 채우는 painEffect (30FPS 프레임, 바닐라 되돌리기 막기용 여유)
B.HIT_VOICE       = "PainFromBite" -- 피격 신음 (playerVoiceSound 접미사, 2026-12-08 PainMoodle -> PainFromBite. 무들 신음과 안 겹치고 길고 강해서 비명에 덜 묻힘)
B.HIT_ON_DEATH    = true    -- 단말마에도 적용
-- 스턴 면역 (2026-12-08 사용자 결정): 한 번 맞으면 맞은 순간부터 HIT_IMMUNE_MS 동안 다른 포효(다른 밴시 포함)가
--   디버프·통증 곡선을 다시 걸거나 늘리지 않는다. 밴시 여러 마리가 겹쳐도 디버프가 끊기지 않고 이어지지 않게 한다.
B.HIT_IMMUNE_MS   = 4000
-- near 판정 반경 = 포효 피해 반경 (둘이 늘 같이 움직이게 같은 값을 쓴다)
B.NEAR_RADIUS     = B.HIT_RADIUS
B.EAR_MASK        = "PongDuEarCover"   -- RightHandMask/LeftHandMask 값 = 귀막기 노드 조건

-- 통증 곡선 값. e = { t0 = 마지막 피격 시각(ms), floor = 첫 피격 직전 통증 }. 끝났으면 nil.
function B.painTarget(e, now)
    local el = now - e.t0
    if el < B.HIT_MS then return B.HIT_PAIN end
    el = el - B.HIT_MS
    if el >= B.HIT_PAIN_FALL_MS then return nil end
    return B.HIT_PAIN - (B.HIT_PAIN - e.floor) * (el / B.HIT_PAIN_FALL_MS)
end

-- 피격 시 곡선 상태 갱신. 이미 곡선 중이면 floor(맞기 전 통증)는 그대로 두고 시작만 다시 잡는다.
function B.painStart(e, now, curPain)
    if not e then
        local floor = curPain or 0
        if floor > B.HIT_PAIN then floor = B.HIT_PAIN end
        e = { floor = floor }
    end
    e.t0 = now
    return e
end

function B.log(msg)
    print("[PongDu][Banshee] " .. msg)
end

function B.isBanshee(zombie)
    return zombie ~= nil and PongDuMutantId ~= nil and PongDuMutantId.kindOf(zombie) == B.KIND
end

return B
