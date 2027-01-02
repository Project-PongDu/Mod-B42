--- KnoxCultist -- 컬티스트(쥐를 부리는 역병의사) 공용 상수 (B42)
---
--- [스킬] (2026-12-25 사용자 결정. "임시값" 표시가 있는 수치는 아직 확정 아님. 인게임 미검증)
---   경계   : 플레이어를 표적으로 잡았거나 소리에 끌린 상태.
---   릴리즈 : 경계에 들어가는 순간 바닐라의 두리번거리는 동작(turnalerted) 대신 바로 기도해 쥐 장판(300마리, 반경 5칸)을 깐다 (12-26 사용자).
---            장판은 표적을 잃을 때까지 계속 켜져 있다. 다른 스킬이 끄지 않는다. 피해는 없다. (PrayStart -> PrayLoop -> PrayEnd)
---            장판이 깔린 동안 감각이 늘어난다: 5칸 안은 벽·방향·어둠과 상관없이 무조건 발견, 26칸까지는 시선이 안 막히면 발견(뒤쪽 사각 없음).
---   랫스웜 : 두 팔을 벌렸다가(Retrieve) 땅을 짚어(Swarm) 쥐 파도를 돌진시킨다. 10칸, 끝 폭 5칸. 준비하는 동안 표적을 따라보다가 쥐가 나가는 순간 방향을 정한다 (12-26 사용자). 장판은 그대로 돈다 (12-26 사용자).
---            맞은 플레이어는 파도에 치여 넘어진 채 실려 가 컬티스트에게서 11칸 자리에 떨어진다 (shared/KnoxCultistThrow.lua).
---            파도가 지나간 칸의 내구도 있는 오브젝트(문·창문·바리케이드·플레이어 건축물)도 깎는다. 문을 두드리는 중이면 시선이 막혀도, C.SWARM_MIN_DIST 칸 안이어도 쏜다.
---   즉발 스웜 : 랫스웜이 쿨타임일 때 팔 벌리기 없이 바로 땅을 짚어 쏘는 약한 파도(30마리, 물림 5회). 거리·폭·조준은 랫스웜과 같다.
---            쿨타임은 따로 돈다. 앞 파도가 다 사라진 뒤에만 쏜다 (12-26 사용자: 복구).
---   랫 스파우트 : 근접 공격. 바닐라 물기를 대체한다 (슬래머의 도어슬램과 같다). 쿨타임 없음 (12-26 사용자).
---            C.SPOUT_RANGE 칸 안의 플레이어에게 쓰고, 물기 상태(attack)에 들어가면 상대가 누워 있어도 물기 대신 이 동작을 한다.
---            발밑에서 쥐기둥이 솟아 3칸 날려 보낸다.
---            시작 0.3초에 자리를 잡고 0.78초에 그 자리에 있는 사람이 맞는다. 그 전에 밀치기나 근접 무기로 때리면 취소된다 (12-26 사용자).
---   피해   : 랫스웜·랫 스파우트에 맞으면 맞은 순간부터 그 스킬이 끝날 때까지 같은 간격으로 C.BITES_* 번 쥐에게 물린다 (12-26 사용자).
---            한 번 무는 판정은 KE WildLifes 감염된 쥐와 같다. 컬티스트가 죽으면 그 자리에서 멈춘다.
---   배니시 : 순간이동. 쥐에 덮이며 땅속으로 잠기고(VanishCollapse) 바로 목적지에서 쥐탑과 함께 나타난다(VanishRise).
---            표적이 C.VANISH_FAR 칸보다 멀 때, 또는 다른 층에 있을 때 쓴다. 전 구간 무적. 장판은 유지된다.
---            플레이어가 C.VANISH_NEAR 칸 안으로 다가와도 쓴다 (스파우트보다 먼저). 도착 자리는 언제나 상대에게서 약 5칸 (12-26 사용자).
---            밀치기나 근접 무기에 맞으면 쿨타임이 아닐 때 하던 스킬을 끊고 바로 쓴다. 장판이 없어도 된다. 이미 넘어져 있었으면 일어나자마자.
---            비틀거리거나 넘어지는 동작은 아예 나오지 않는다: 그 자리를 배니시가 대신한다. 피해는 그대로 들어간다 (12-26 사용자).
---            배니시가 쿨타임이거나 갈 자리가 없으면 바닐라 추적 그대로 둔다 (12-26 사용자). 차에 탄 표적에는 스킬을 쓰지 않는다.
---   너바나 : 체력이 다하면 한쪽 무릎을 꿇고 손을 모았다가(Death) 1.9초에 팔을 벌리며 역병생쥐 3마리와 죽은 쥐 297마리를 사방으로 흩뿌리고 고꾸라진다.
---            역병생쥐는 실제 동물이다 (shared/KnoxPlagueRat.lua). 그동안 무적이고, 하던 스킬과 물림은 바로 멈춘다. 깔린 장판은 몸속으로 돌아온다.
---            엔진 체력을 "설정 체력 + C.HP_BUFFER" 로 두고, 서버가 C.HP_BUFFER 이하를 보면 죽은 것으로 친다 (럼블러와 같은 방식).
---            넘어져 있을 때 체력이 다하면 맞지 않는 채로 바닐라가 일으켜 세우길 기다렸다가 같은 동작을 한다 (12-30 사용자).
---            C.DEATH_GETUP_MS 안에 못 일어나거나 여유분까지 넘겨 즉사하면(차 등) 동작 없이 몸에서 바로 쥐가 튀어나온다.
---   리콜   : 경계가 풀리면 쥐를 회수하고 대기로 돌아온다(Retrieve -> RetrieveEnd).
---
--- [쥐] 실제 동물 개체가 아니라 화면 연출이다 (client/KnoxVariants/cultist_ratfield.lua). 서버는 쥐를 모른다.
---
--- [권위 분리]
---   * 스킬 발동·목적지·돌진 피해는 서버(server/KnoxCultistServer.lua, SP 에서도 돈다).
---   * 명중 판정은 맞는 사람의 클라가 자기 화면의 쥐와 자기 위치로 하고(client/KnoxVariants/cultist_ratfield.lua), 바로 날아간다. 서버는 확인하고 물림 피해를 넣는다.
---     서버가 아는 플레이어·좀비 좌표는 마지막 패킷 값이라 뛰거나 걷는 동안 2칸 넘게 뒤처진다 (12-26 녹화에서 확인).
---   * 동작 클립·쥐 장판·감각·좀비 좌표는 클라(client/KnoxVariants/cultist.lua). 좀비 좌표와 표적은 소유 클라가 정한다.
---   * SP 는 sendServerCommand 가 안 되므로 서버가 C.onServerCommand 를 직접 부르고, 클라는 KnoxCultistServer 를 직접 부른다.
---
--- [클립] media/anims_X/Zombie/Zombie_KnoxCultist_<이름>.x (60fps)
---   PrayStart 1.60초 / PrayLoop 2.00초(쥐 뼈 모형이 코트를 타고 내려옴) / PrayEnd 1.53초
---   Retrieve  1.50초 : 아이들 -> 양팔을 옆으로 벌리고 손바닥을 하늘로, 허리·목을 젖힘, 발을 끌어 모음
---   Swarm     2.00초 : Retrieve 끝 자세 -> 오른팔을 휘둘러 0.52초에 땅을 짚음 -> 1.2초까지 유지 -> 일어나 아이들
---                      0.53~1.17초에 쥐 뼈 모형이 오른팔을 타고 손끝으로 내려간다(5번 x 2마리)
---   RetrieveEnd 0.95초 : Retrieve 끝 자세 -> 팔을 내리고 아이들 (Retrieve 앞부분을 거꾸로)
---   Ground    2.13초 : 스웜 단독. 아이들 -> 0.65초에 땅을 짚음 -> 1.33초까지 유지 -> 일어나 아이들. 0.67~1.30초에 쥐 뼈 모형이 팔을 탄다
---   Strike    2.03초 : 랫 스파우트. 0.42초까지 웅크려 준비 -> 0.7~0.93초에 오른손을 아래에서 위로 휘두름 -> 1.95초에 아이들
---   VanishCollapse 3.05초 : 아이들 -> 뒤로 젖히며 발목을 축으로 등속으로 눕고(2.4초에 90도) 2.05초부터 바닥 아래로 잠긴다
---   VanishRise     3.80초 : 바닥 아래에서 뒤로 젖힌 자세로 0.95~1.75초에 올라옴(쥐탑에 가려짐) -> 2.85초까지 유지 -> 3.75초에 아이들
---                      두 클립의 시간·자세 값은 셰이더 knox_ratfield_static.vert 에도 들어 있다. 클립을 바꾸면 셰이더도 같이 맞출 것
---
---   Death     3.68초 : 0.84초에 왼무릎이 닿음(오른발은 앞에 디딤) -> 웅크리며 손을 모음 -> 1.9초에 상체를 젖히며 팔을 벌림
---                      -> 힘이 풀려 두 무릎 -> 3.3초에 앞으로 고꾸라짐. 끝 자세 = 바닐라 엎드린 시체(Zombie_Idle_FloorOnFront)
---                      노드는 맞아서 비틀거리는 상태 등에서도 이어지게 상태 폴더 AnimSets/zombie/ 26곳에 있다
---
--- [쥐 뼈 모형] 숨김 의류 KnoxVariants.KnoxCultistRats (models_X/Skinned/Clothes/Knox_CultistRats.x).
---   쥐 6마리를 1/1000 크기로 만들어 빈 뼈 Bip01_Prop1·Bip01_Prop2·Bip01_BackPack 에 앞뒤로 2마리씩 실었다.
---   PrayLoop·Swarm·Ground 만 그 뼈들의 크기 키를 1000 으로 올린다 -> 그 클립이 재생될 때만 보인다. 다른 클립에서는 점.
---
--- [노드] AnimSets/zombie/<상태>/KnoxCultist_<이름>.xml. 조건 VAR_ANIM(STRING) == 클립 이름.
---   상태 폴더 10개: attack, attack-network, face-target, idle, lunge, lunge-network, pathfind, thump, walktoward, walktoward-network
---   재생 위치는 클립마다 따로 둔 변수(progressVar)에 0~1 로 넣는다 (m_TrackTimeToVariable).

KnoxCultist = KnoxCultist or {}
local C = KnoxCultist

C.NET  = "KnoxCultist"
C.KIND = "cultist"

-- 노드 조건 (STRING): "" 또는 C.CLIP_MS 의 클립 이름
C.VAR_ANIM = "KnoxCultistAnim"

-- 클립 길이 (ms)
-- 랫 스파우트 빠르기 (12-27 사용자: 1.2배속). 동작 길이·자리 잡는 때·맞는 때가 같이 당겨지고,
-- cultist_ratfield.lua 가 쥐기둥 셰이더에 넘기는 시간에도 곱한다 (셰이더 안의 쥐기둥 시간표는 1배속 기준 그대로)
C.SPOUT_SPEED = 1.2
C.CLIP_MS = {
    PrayStart = 1600,
    PrayLoop  = 2000,
    PrayEnd   = 1533,
    Retrieve  = 1500,
    RetrieveEnd = 950,
    Swarm     = 2000,
    Ground    = 2133,
    Strike    = math.floor(2033 / C.SPOUT_SPEED + 0.5),   -- 1배속 2.03초
    VanishCollapse = 3050,
    VanishRise     = 3800,
    Death     = 3683,
}

-- 재생 순서
C.SEQ = {
    release = { "PrayStart", "PrayLoop", "PrayEnd" },
    swarm   = { "Retrieve", "Swarm" },             -- 랫스웜 전체: 회수하고 바로 돌진
    recall  = { "Retrieve", "RetrieveEnd" },       -- 리트리브만: 쥐를 회수하고 대기로 돌아온다 (경계 해제)
    strike  = { "Strike" },                        -- 랫 스파우트: 오른손을 아래에서 위로 휘두른다
    swarmOnly = { "Ground" },                      -- 즉발 스웜: 대기 자세에서 바로 땅을 짚어 쥐를 돌진시킨다
    vanish  = { "VanishCollapse", "VanishRise" },  -- 배니시 전체. 두 클립 사이에 순간이동한다 (목적지가 없으면 제자리)
    death   = { "Death" },                         -- 너바나. 끝나면 서버가 죽인다
}

--- 재생 순서 전체 길이 (ms)
function C.seqMs(name)
    local n = 0
    local list = C.SEQ[name]
    for i = 1, #list do n = n + C.CLIP_MS[list[i]] end
    return n
end

-- 제자리에 고정하고 동작을 틀 수 있는 애니메이션 상태 (밴시 포효와 같다)
-- pathfind(장애물을 돌아 쫓는 중)·attack(물기)·thump(문 두드리기)에서도 시작한다. 노드가 그 상태 폴더에도 있어야 한다
-- turnalerted = 소리를 듣고 두리번거리는 상태. cultist.lua 가 이 상태를 바로 끝내고 기도로 바꾼다
C.HOLD_STATES = { walktoward = true, lunge = true, idle = true, ["face-target"] = true,
                  pathfind = true, attack = true, thump = true, turnalerted = true }

-- ── 감각 (장판이 깔린 동안) ─────────────────────────────────────────────────
C.SENSE_NEAR   = 5      -- 이 칸 안은 무조건 발견 (장판 반경)
C.SENSE_FAR    = 26     -- 시선이 안 막히면 발견 (매의 눈 실질 20칸 x 1.3)
C.SENSE_MS     = 500    -- 판정 간격
C.LOSE_MS      = 8000   -- 위 감각으로 찾은 표적이 안 보이게 된 뒤에도 이만큼은 쫓는다 (바닐라 기억 시간 보통 = 500틱과 같은 길이)
C.CALM_MS      = 1500   -- 표적과 소리를 다 놓치고 이만큼 이어지면 쥐를 회수한다. 그 전까지 장판은 꺼지지 않는다

-- ── 랫스웜 ──────────────────────────────────────────────────────────────────
C.SWARM_MIN_DIST = 3            -- 표적과의 거리 (칸). 이보다 가까우면 스파우트
C.SWARM_MAX_DIST = 10
C.SWARM_COOLDOWN_MS = 10000     -- 동작이 끝난 뒤부터 (12-26 사용자)
C.SWARM_AFTER_RELEASE_MS = 2000 -- 릴리즈가 끝나고 랫스웜까지 최소 간격 (12-26 사용자)
-- 즉발 스웜: 앞의 준비 동작을 건너뛰고 바로 쏜다. 랫스웜(차지 스웜)이 쿨타임일 때 쓴다. 돌진은 더 짧고 빠르다 (아래 SNAP_TILES·SNAP_SPEED)
C.SNAP_COOLDOWN_MS = 10000      -- 동작이 끝난 뒤부터 (12-26 사용자)
C.SNAP_SKIP_S    = 1.37         -- 건너뛰는 시간. 즉발 시작 뒤 0.66초에 첫 쥐가 나온다 (C.DASH_OUT_A_S - 이 값)
C.DASH_TILES     = 10           -- 차지 스웜(회수하고 쏘는 랫스웜)의 돌진 거리 (칸)
C.DASH_FAN_DEG   = 14.04        -- 좌우로 퍼지는 각 (도). 10칸 끝에서 폭 5칸 (12-26 사용자). 셰이더의 FAN(라디안)과 같은 값
C.DASH_HALF_W    = 0.45         -- 손끝에서의 반폭 (칸, 플레이어 몸 두께 포함)
C.DASH_OUT_A_S   = 2.03         -- 랫스웜 시작 뒤 첫 쥐가 손끝에서 나오는 시각 (초). 셰이더와 같은 값
C.DASH_SPEED     = 1.0          -- 차지 스웜의 돌진 속도 배율 (12-26 사용자: 1.5 -> 1.0 -> 0.8, 12-27: 0.7 -> 1.0). 셰이더의 DSH 와 같은 값. 최고 속도 = 7.2 x 이 값 (칸/초)
C.DASH_OUT_B_S   = 2.03 + 0.67 / C.DASH_SPEED   -- 마지막 쥐가 나오는 시각 (1배속: 2.70초)
C.DASH_END_S     = 2.03 + 2.37 / C.DASH_SPEED   -- 마지막 쥐가 땅속으로 사라지는 시각 (1배속: 4.40초)
-- 즉발 스웜의 돌진 (12-27 사용자): 사거리 6칸, 속도 1.2배. 맞으면 컬티스트에게서 11칸 자리까지가 아니라 맞은 자리에서 3칸만 밀린다
C.SNAP_TILES     = 6            -- 셰이더의 FAR_S 와 짝이다 (3.76 = 6 / 1.5 - 0.24)
C.SNAP_SPEED     = 1.5          -- 셰이더의 DSH_S 와 같은 값
C.SNAP_OUT_B_S   = 2.03 + 0.67 / C.SNAP_SPEED   -- 마지막 쥐가 나오는 시각
C.SNAP_END_S     = 2.03 + 1.80 / C.SNAP_SPEED   -- 마지막 쥐가 땅속으로 사라지는 시각
C.SNAP_PUSH      = 3            -- 맞은 자리에서 밀려나는 거리 (칸)
C.DASH_GNAW_MS   = 100          -- 파도가 덮은 오브젝트를 이 간격으로 훑는다 (01-02: 250 에서 줄임. 막던 것이 부서진 뒤 쥐가 이어지기까지의 공백을 줄인다)
                                -- 창문은 한 번에 깨지고, 판자 바리케이드는 한 번에 한 장씩 떨어진다

-- ── 랫 스파우트 (2026-12-25 사용자 확정) ────────────────────────────────────
C.SPOUT_RANGE = 3               -- 이 칸 안의 플레이어에게 쓴다
C.SPOUT_AIM_MS  = math.floor(300 / C.SPOUT_SPEED + 0.5)   -- (1배속 0.30초)        -- 이때 서 있던 자리로 정해진다. 쥐가 발밑에 모이기 시작한다
C.SPOUT_HIT_MS  = math.floor(780 / C.SPOUT_SPEED + 0.5)   -- (1배속 0.78초)        -- 이때 그 자리에 있으면 맞는다
C.SPOUT_BREAK_MS = 450          -- 솟기 전에 밀치기나 근접 무기에 맞으면 취소되고, 이만큼은 다시 쓰지 못한다 (12-26 사용자). 비틀거리는 시간과 비슷하게: 길면 바닐라 물기 동작이 보인다
C.SPOUT_RADIUS  = 0.8           -- 맞는 반경 (칸)
C.HIT_LEAD_MS   = 100           -- MP: 랫스웜 방향을 이만큼 먼저 정해 알린다 (다른 클라에 전해질 때까지의 지연)
C.SPOUT_AIM_MAX = 4.5           -- 자리를 잡는 순간 표적이 이보다 멀어졌으면 이 거리에 솟는다

-- ── 쥐에게 물리기 (2026-12-26 사용자 확정) ─────────────────────────────────
-- 맞은 순간부터 스킬이 끝날 때까지 물리는 횟수 (스파우트 = Strike 클립 끝, 랫스웜 = C.DASH_END_S)
C.BITES_SPOUT = 3
C.BITES_SWARM = 10              -- 장판을 회수해 쏘는 랫스웜
C.BITES_SNAP  = 5               -- 즉발 스웜
C.BITE_DAMAGE = 1.2             -- x 쥐의 힘(보통 0.2~0.6). KE 감염된 쥐: 0.06 x DamageMultiplier 20

-- ── 너바나 (2026-12-26 사용자 결정) ─────────────────────────────────
C.HP_BUFFER = 20                -- 엔진 체력에 얹는 여유분
C.DEATH_BURST_MS = 1900         -- Death 클립에서 쥐가 튀어나가는 때
C.DEATH_WAIT_MS  = 3000         -- 담장·창문을 넘는 중이면 끝날 때까지 이만큼 기다린다
C.DEATH_GETUP_MS = 8000         -- 넘어져 있으면 일어날 때까지 이만큼 기다린다. 바닐라는 1~3초 누워 있다가 2초에 걸쳐 일어난다

-- ── 배니시 (2026-12-25 사용자 확정) ─────────────────────────────────────────
C.VANISH_FAR  = 10              -- 표적이 이보다 멀면 다가간다 (칸)
C.VANISH_NEAR = 2               -- 플레이어가 이 안으로 다가오면 물러난다 (칸, 12-26 사용자). 쿨타임이면 스파우트
C.VANISH_GOAL = 5               -- 도착 자리의 표적까지 거리 (칸)
C.VANISH_GOAL_MIN = 4
C.VANISH_GOAL_MAX = 6.5
C.VANISH_GOAL_MIN_FLOOR = 3     -- 표적이 다른 층일 때는 이만큼만 떨어져도 된다 (위층은 좁다)
C.VANISH_RANGE = 25             -- 원래 자리에서 최대 이동 거리 (칸). 12-26 사용자 확정 (15 -> 35 -> 25)
C.VANISH_MIN_MOVE = 4.5         -- 최소 이동 거리 (칸). 다른 클라는 3칸 넘게 떨어져야 좌표를 바로 옮긴다 (NetworkZombieAI.parse)
C.VANISH_COOLDOWN_MS = 10000    -- 배니시가 끝난 뒤부터 (12-25 사용자: 일단 10초)
C.BUSY_PAD_MS = 250            -- 클라의 동작이 통신 지연만큼 늦게 끝나므로 다음 스킬까지 두는 여유
C.STRUCK_PIN_MS = 700           -- 맞은 배니시: MP 는 엔진이 맞은 좀비를 0.6초 동안 뒤로 민다(HitReactionNetworkAI). 그동안 자리를 붙잡는다
C.VANISH_RETRY_MS = 3000        -- 갈 자리를 못 찾았을 때 다시 찾기까지
C.STRUCK_KEEP_MS = 8000         -- 맞고 넘어졌을 때, 일어나서 배니시하려고 기억하는 시간
C.VANISH_LEAD_S  = 2.0          -- 도착 자리를 정한 뒤 모습이 드러날 때까지 (초). 그동안 상대가 움직일 거리를 미리 셈한다
C.VANISH_LEAD_MAX = 12          -- 미리 셈하는 거리의 한도 (칸)
C.VANISH_LATE_MS = 400          -- 라이즈가 이만큼 지날 때까지는 늦게 온 도착 자리로 옮긴다 (쥐탑이 아직 안 보인다)

-- 맞아서 비틀거리는 상태. 맞은 배니시만 이 상태에서 시작한다 (cultist.lua 가 상태를 바로 끝낸다)
C.STAGGER_STATES = { staggerback = true, hitreaction = true, ["hitreaction-hit"] = true, bumped = true }

--- 배니시 도착 자리를 고른다 (서버: 시작할 때, 소유 클라: 잠기는 순간 마지막으로).
--- (ox, oy, oz) = 컬티스트, (tx, ty, tz) = 상대가 지금 있는 자리, (px, py) = 모습이 드러날 때 상대가 있을 자리 (안 움직이면 지금 자리와 같다).
--- 두 자리 모두에서 C.VANISH_GOAL 칸에 가까운 칸을 고른다: 계속 뛰어도, 갑자기 멈춰도 거리가 맞는다.
--- 같은 층이면 원래 자리에서, 다른 층이면 상대의 칸에서 걸어갈 수 있는 칸만 본다 (벽·닫힌 문·창문은 못 넘는다). 같은 층인데 상대가 담장 너머면 상대 쪽 건물 밖 칸으로 간다. 그만큼 가까운 칸이 없으면 갈 수 있는 데까지 다가간다.
--- 반환: { x, y, z }(칸 가운데) 또는 nil, 훑은 칸 수
local STEPS = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }
function C.pickDest(ox, oy, oz, tx, ty, tz, px, py)
    ox, oy, oz, tz = math.floor(ox), math.floor(oy), math.floor(oz), math.floor(tz)
    local cross = tz ~= oz
    local cell = getCell()
    local function len(ax, ay, bx, by) return math.sqrt((ax - bx) * (ax - bx) + (ay - by) * (ay - by)) end
    local tfx, tfy = math.floor(tx), math.floor(ty)
    local goalMin = cross and C.VANISH_GOAL_MIN_FLOOR or C.VANISH_GOAL_MIN
    local before = len(ox + 0.5, oy + 0.5, tx, ty)
    -- 훑는 범위: 두 점(원래 자리, 드러날 때 상대 자리)을 잇는 길쭉한 타원. 넓은 원을 다 훑으면 한 프레임이 끊긴다
    local wide = len(ox, oy, px, py) + 14
    local function keyOf(x, y) return (x - ox + 100) * 1000 + (y - oy + 100) end
    -- (sx, sy) 에서 걸어갈 수 있는 칸을 훑는다. 반환: 후보 목록, 가 본 칸 표, 훑은 칸 수
    local function sweep(sx, sy)
        local start = cell:getGridSquare(sx, sy, tz)
        if not start or len(sx, sy, ox, oy) > C.VANISH_RANGE then return {}, {}, 0 end
        local seen = { [keyOf(sx, sy)] = true }
        local queue = { { start, sx, sy } }
        local head, cand = 1, {}
        while head <= #queue do
            local q = queue[head]
            head = head + 1
            local sq, qx, qy = q[1], q[2], q[3]
            if len(qx, qy, ox, oy) >= C.VANISH_MIN_MOVE then
                local d0, d1 = len(qx + 0.5, qy + 0.5, tx, ty), len(qx + 0.5, qy + 0.5, px, py)
                if d0 >= goalMin and d1 >= goalMin and (d0 <= C.VANISH_GOAL_MAX or d0 < before - 3) then
                    cand[#cand + 1] = { x = qx, y = qy, sq = sq, s = math.abs(d0 - C.VANISH_GOAL) + math.abs(d1 - C.VANISH_GOAL) + ZombRandFloat(0, 0.5) }
                end
            end
            for i = 1, 4 do
                local nx, ny = qx + STEPS[i][1], qy + STEPS[i][2]
                local key = keyOf(nx, ny)
                local d = len(nx, ny, ox, oy)
                if not seen[key] and d <= C.VANISH_RANGE and d + len(nx, ny, px, py) <= wide then
                    local to = cell:getGridSquare(nx, ny, tz)
                    if to and to:TreatAsSolidFloor() and to:isFree(false) and not to:isVehicleIntersecting()
                        and not sq:isBlockedTo(to) and not sq:isWindowTo(to) then
                        seen[key] = true
                        queue[#queue + 1] = { to, nx, ny }
                    end
                end
            end
        end
        return cand, seen, #queue
    end
    local cand, seen, n
    if cross then
        cand, seen, n = sweep(tfx, tfy)
    else
        cand, seen, n = sweep(ox, oy)
        -- 담장·울타리 너머 (12-27 사용자: 배니시는 담장을 넘어올 수 있어야 한다).
        -- 상대가 걸어서 닿지 않는 곳에 있으면 상대 쪽에서 다시 훑고, 그쪽의 건물 밖 칸으로 간다.
        -- 건물 안 칸은 안 고른다: 문을 잠근 집 안으로는 순간이동하지 않는다 (그때는 전처럼 이쪽에서 가장 가까운 칸)
        if not seen[keyOf(tfx, tfy)] then
            local far, _, m = sweep(tfx, tfy)
            n = n + m
            local out = {}
            for i = 1, #far do
                if far[i].sq:getRoom() == nil then out[#out + 1] = far[i] end
            end
            if #out > 0 then cand = out end
        end
    end
    if #cand == 0 then return nil, n end
    table.sort(cand, function(a, b) return a.s < b.s end)
    local best = cand[1]
    for i = 1, math.min(#cand, 12) do
        if cand[i].s > cand[1].s + 2 then break end
        if C.lineOpen(cand[i].x, cand[i].y, tz, tx, ty, tz) then
            best = cand[i]
            break
        end
    end
    return { x = best.x + 0.5, y = best.y + 0.5, z = tz }, n
end

--- 클립 이름 -> 재생 위치 변수 이름
function C.progressVar(clip)
    return "KnoxCultist" .. tostring(clip) .. "T"
end

--- 컬티스트의 스킬을 끊는 공격인지: 플레이어의 밀치기(맨손)나 근접 무기. 총·폭발은 아니다
function C.isMeleeHit(attacker, weapon)
    return weapon ~= nil and not weapon:isRanged() and not weapon:isExplosive() and instanceof(attacker, "IsoPlayer")
end

function C.isCultist(zombie)
    return zombie ~= nil and KnoxVariantId ~= nil and KnoxVariantId.kindOf(zombie) == C.KIND
end

--- 컬티스트가 노릴 수 있는 플레이어인지
function C.validPlayer(p)
    return p ~= nil and not p:isDead() and not p:isInvisible() and not KnoxProtect.safe(p)
end

---- 파도 종류별 값. snap = 즉발 스웜. 반환: 돌진 거리(칸), 마지막 쥐가 나오는 시각, 마지막 쥐가 사라지는 시각 (초, 랫스웜 시작 기준)
function C.dashOf(snap)
    if snap then return C.SNAP_TILES, C.SNAP_OUT_B_S, C.SNAP_END_S end
    return C.DASH_TILES, C.DASH_OUT_B_S, C.DASH_END_S
end

-- 손끝을 떠난 지 s 초 된 돌진 쥐가 컬티스트에게서 떨어진 거리 (칸). 셰이더의 돌진 식 x 1.5. snap = 즉발 스웜
function C.dashReach(s, snap)
    if s <= 0 then return 0 end
    s = s * (snap and C.SNAP_SPEED or C.DASH_SPEED)
    local d
    if s < 0.35 then d = 2.25 * s + 2.55 * s * s / 0.7 else d = 1.23375 + 4.8 * (s - 0.35) end
    if snap then
        -- 즉발 스웜은 6칸 중 뒤쪽 3.6칸이 마지막 도약(느린 구간)이라 그 구간까지 셈한다. 차지 스웜은 부르는 쪽이 DASH_TILES 로 자른다
        local d0 = C.SNAP_TILES / 1.5 - 0.24 - 1.35   -- 도약을 시작하는 거리 (셰이더 D0 의 가장 먼 값)
        local s0 = 0.35 + (d0 - 1.23375) / 4.8
        if s > s0 then d = d0 + math.min((s - s0) / 0.4, 1.30) end
    end
    return (0.24 + d) * 1.5
end

--- 두 칸 사이 시선이 트였는지 (창문·열린 문은 통과, 벽·닫힌 문은 막힘)
function C.lineOpen(x0, y0, z0, x1, y1, z1)
    local r = tostring(LosUtil.lineClear(getCell(), math.floor(x0), math.floor(y0), math.floor(z0),
        math.floor(x1), math.floor(y1), math.floor(z1), false))
    return r ~= "Blocked" and r ~= "ClearThroughClosedDoor"
end

-- 이웃한 두 칸(가로·세로) 사이를 무언가 막고 있는지. 엔진 IsoGridSquare.isBlockedTo:
-- 벽·담장·울타리(collide 면, 낮은 것·철망 포함), 깨지지도 열리지도 않은 창문, 닫힌 문, 판자 친 문·창문, 계단 옆면.
-- 깨진 창문·열린 문·다 무너진 울타리는 안 막는다. 칸이 없으면(안 불러옴) 안 막는 것으로 친다 (LosUtil 과 같다)
local function edgeShut(cell, ax, ay, bx, by, z, memo)
    local key
    if memo then
        key = (math.min(ax, bx) * 100000 + math.min(ay, by)) * 2 + (ax == bx and 1 or 0)
        local v = memo[key]
        if v ~= nil then return v end
    end
    local a, b = cell:getGridSquare(ax, ay, z), cell:getGridSquare(bx, by, z)
    local shut = a ~= nil and b ~= nil and a:isBlockedTo(b) == true
    if memo then memo[key] = shut end
    return shut
end

--- 랫스웜이 (x0, y0) 칸에서 (x1, y1) 칸까지 닿는지 (같은 층). 맞는 판정·쥐 그리기·서버의 오브젝트 피해가 전부 이 함수 하나를 쓴다.
--- 규칙 (01-02 사용자): 막고 있는 것은 부서져야 지나간다. 시선(C.lineOpen)이 트여 있고, 가는 길의 칸 경계마다 막는 것이 없어야 한다.
---   건물 벽은 안 부서지므로 끝까지 막는다. 담장·철망·낮은 울타리·닫힌 문·멀쩡한 창문은 서버가 부순 뒤에 지나간다.
--- 길은 LosUtil.lineClear 와 같은 칸 걸음이다. 대각선 걸음은 모서리를 도는 두 길 중 하나라도 막히면 막힌 것으로 친다 (엔진 시선과 같다).
--- memo: 같은 시각에 여러 칸을 잴 때 넘기는 빈 표 (칸 경계 결과를 다시 쓴다)
function C.swarmOpen(x0, y0, z0, x1, y1, z1, memo)
    x0, y0, z0, x1, y1, z1 = math.floor(x0), math.floor(y0), math.floor(z0), math.floor(x1), math.floor(y1), math.floor(z1)
    if not C.lineOpen(x0, y0, z0, x1, y1, z1) then return false end
    if z0 ~= z1 then return true end
    local cell = getCell()
    local dx, dy = x1 - x0, y1 - y0
    local bx, by, t = x0, y0, 0.5
    local wide = math.abs(dx) > math.abs(dy)
    if not wide and dy == 0 then return true end
    local n = wide and math.abs(dx) or math.abs(dy)
    local sx, sy = dx < 0 and -1 or 1, dy < 0 and -1 or 1
    local m = wide and (dy / dx * sx) or (dx / dy * sy)
    t = t + (wide and y0 or x0)
    for i = 1, n do
        t = t + m
        local ax, ay
        if wide then ax, ay = x0 + sx * i, math.floor(t) else ax, ay = math.floor(t), y0 + sy * i end
        if ax ~= bx and ay ~= by then
            if edgeShut(cell, bx, by, ax, by, z0, memo) or edgeShut(cell, ax, by, ax, ay, z0, memo)
                or edgeShut(cell, bx, by, bx, ay, z0, memo) or edgeShut(cell, bx, ay, ax, ay, z0, memo) then return false end
        elseif edgeShut(cell, bx, by, ax, ay, z0, memo) then
            return false
        end
        bx, by = ax, ay
    end
    return true
end

--- 배니시 동안 맞지 않게 한다. 매 틱 불러야 한다: setAvoidDamage 는 한 번 맞으면 풀리고(IsoGameCharacter.Hit),
--- 원격 총격은 Hit 보다 먼저 맞은 반응을 세운다(network Hit.process -> CombatManager.processHit)
function C.keepImmune(z)
    z:setInvulnerable(true)
    z:setAvoidDamage(true)
    z:setStaggerBack(false)
    if z:isKnockedDown() then z:setKnockedDown(false) end
    local hr = z:getHitReaction()
    if hr ~= nil and hr ~= "" then z:setHitReaction("") end
end

--- 너바나를 앞두고 일어나길 기다리는 동안 맞지 않게만 한다 (매 틱). keepImmune 과 달리 넘어짐·맞은 반응은 건드리지 않는다:
--- 바닐라가 일으켜 세워야 한다
function C.holdImmune(z)
    z:setInvulnerable(true)
    z:setAvoidDamage(true)
end

--- 기어다니는 좀비나 죽은 척하는 좀비로 바뀌지 않게 한다 (매 업데이트). 무기에 맞을 때마다 1/30, 차에 치이면 높은 확률로
--- becomeCrawler 가 서고(IsoZombie.shouldBecomeCrawler, postHitByVehicleUpdateStance) 눕는 순간 기어다니는 좀비가 된다.
--- 컬티스트는 물지 못하고 기는 상태에서는 스킬도 못 쓴다. 반환: 막은 것이 있으면 그 이름
function C.keepStanding(z)
    local what = nil
    if z:isBecomeCrawler() then
        z:setBecomeCrawler(false)
        what = "crawler"
    end
    if z:isFakeDead() then
        z:setFakeDead(false)
        what = "fakeDead"
    end
    if not z:isCrawling() and (not z:isCanWalk() or z:getCrawlerType() ~= 0) then
        z:setCanWalk(true)
        z:setCrawlerType(0)
        what = what or "cannotWalk"
    end
    return what
end

function C.endImmune(z)
    z:setInvulnerable(false)
    z:setAvoidDamage(false)
end
