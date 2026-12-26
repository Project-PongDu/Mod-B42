--- KnoxPlagueRat -- 역병생쥐: 컬티스트가 죽을 때 흩뿌리는 실제 동물 (서버·클라 공용, B42)
---
--- [너바나] (2026-12-26 사용자 결정. 인게임 미검증)
---   컬티스트가 죽을 때 몸에서 P.COUNT 마리가 사방으로 튀어나가고, 땅에 닿으면 바로 사람을 쫓아 문다.
---   마리 사이 각도는 고르게(360도 / P.COUNT), 첫 방향과 거리는 무작위. 벽에 막히면 그 앞에 떨어진다.
---   터지기 P.SPAWN_LEAD_MS 전에 코트 밑에 미리 소환해 둔다. MP 클라가 동물을 만들 시간을 번다.
---
---   같은 순간에 죽은 쥐 P.CORPSES 마리도 3칸 안에 흩뿌려진다. 실제 동물 시체다 (12-26 사용자: 시체 악취를 노린 것).
---   날아가 떨어지는 동안만 클라가 메시 하나로 그리고(client/KnoxVariants/cultist_ratfield.lua F.nirvana), 다 떨어지면
---   서버가 같은 자리에 실제 시체를 만든다. 클라는 만들어진 수만큼 그림을 지운다 (P.corpseSpot 의 순서가 셰이더와 같다).
---   바닐라 악취: 사람이 있는 청크와 둘레 8청크, 같은 층, 같은 건물(또는 둘 다 실외)의 시체 수로 센다. 6구부터 시작해 25구에서 최대.
---
--- [AI] KE WildLifes 감염된 쥐의 스킨만 바꾼 버전이다 (12-26 사용자). 같은 규칙을 새로 짜서 그 모드 없이 돈다.
---   감지 P.DETECT 칸 -> 달려서 추격 -> 닿으면 멈춰 P.WINDUP_MS 동안 노림 -> 그때도 정면 가까이 있으면 문다 -> P.RECOVER_MS 뒤 다시 추격
---   쿨타임·후퇴는 KE 처럼 틱으로 센다. 70틱 = 60fps 싱글 1.2초, 초당 10틱 전용 서버 7초.
---   명중 판정은 서버가 한다 (KE MP 는 맞은 클라가 알린다).
---   무는 피해는 컬티스트 스킬의 물림과 같은 함수다 (KnoxCultistServer.biteOnce).
---   맞으면 하던 공격이 끊기고 물러난다. 맨손 밀치기·밟기는 체력 P.SHOVE_DAMAGE (세 번이면 죽는다).
---
--- [시체] 도축·뼈 채취·갈고리 걸기 불가. 줍기만 된다 (12-26 사용자). 수명 제한은 없다: 직접 잡아야 없어진다.
---
--- [파일] 동물 등록 shared/Definitions/animal/KnoxPlagueRatDefinitions.lua
---        소환·AI   server/KnoxPlagueRatServer.lua (SP 에서도 돈다)
---        날아가는 모습·밀치기 알림 client/KnoxVariants/plague_rat.lua
---        도축 차단 shared/KnoxPlagueRatCorpse.lua, 시체 메뉴 client/KnoxVariants/plague_rat_corpse.lua

KnoxPlagueRat = KnoxPlagueRat or {}
local P = KnoxPlagueRat

P.NET   = "KnoxPlagueRat"
P.TYPE  = "knoxplaguerat"
P.BREED = "knoxplague"

P.COUNT = 3              -- 12-26 사용자 (10 -> 3). P.CORPSES 와 합쳐 300
P.SPAWN_LEAD_MS = 500
P.FLY_MS   = 850       -- 높이 뛰었다가 가까이 떨어진다 (12-26 사용자)
P.FLY_MIN  = 1.7       -- 날아가는 거리 (칸)
P.FLY_MAX  = 2.0       -- 흩뿌려지는 반경 (12-26 사용자)
P.FLY_H    = 0.60      -- 가장 높을 때 (층. 1층 = 2.45m). 1 을 넘기면 위층 칸으로 넘어간다
P.FLY_H0   = 0.20      -- 나오는 높이

P.DETECT     = 20
P.START_DIST = 1.3     -- 이만큼 붙으면 노린다
P.WINDUP_MS  = 650
P.RECOVER_MS = 300
P.REACH      = 1.35
P.REACH_MP   = 0.35    -- MP 지연 여유
P.FACING     = 0.35    -- 노린 방향과의 내적이 이보다 작으면 빗나간다 (옆으로 비키면 피한다)
P.COOLDOWN_TICKS = 70  -- 공격이 끝난 뒤부터
P.REPATH_MS      = 1000
P.RETREAT_TICKS  = 30  -- 맞은 뒤 물러나는 시간
P.RETREAT_HIT   = 2.5  -- 물러나는 거리 (칸): 무기
P.RETREAT_SHOVE = 0.5  --                    맨손
P.SHOVE_DAMAGE  = 0.34

P.CORPSES          = 297    -- 12-26 사용자 (290 -> 297). 메시의 쥐 300마리 중 살아있는 P.COUNT 마리 몫은 그리지 않는다.
                            -- 바꾸면 아래 corpseSpot 의 99 와 셰이더 nirvana() 의 hide 줄(100, 92)도 같이
P.CORPSE_R         = 3      -- 흩뿌려지는 반경 (칸)
P.CORPSE_SIZE      = 0.83   -- 날아가는 그림 쥐(메시 0.7~1.0 배)의 평균 크기. 다르면 실제 시체로 바뀔 때 크기가 튄다
P.CORPSE_START_MS  = 1350   -- 터진 뒤 이때부터 실제 시체로 바꾼다 (마지막 쥐가 1.28초에 멈춘다)
P.CORPSE_PER_SEC   = 60     -- 한꺼번에 만들면 서버가 끊긴다

local function fract(v) return v - math.floor(v) end

--- n 번째(1부터) 시체의 자리와 방향: dx, dy (칸), 각(라디안). lim0, lim1 = 열여섯 방향의 닿는 거리 (방향마다 3비트, 7 = 끝까지)
--- 셰이더 knox_ratfield_static.vert 의 nirvana() 와 같은 식이다. 한쪽만 고치지 말 것
function P.corpseSpot(n, lim0, lim1)
    local i = n - 1
    if i >= 7 then i = i + math.floor((i - 7) / 99) + 1 end
    local tau = 2 * math.pi
    local an = i * 2.3999632 + 0.5 * (fract(i * 0.7548777) - 0.5) + tau
    an = an - math.floor(an / tau) * tau
    local q = 0.02 + 0.98 * (i + 0.5 + 24 * (fract(i * 0.5698403) - 0.5)) / 300
    local r = 1.82 * 1.5 * math.sqrt(math.max(0.02, math.min(q, 1)))
    local k = math.min(math.floor(an / tau * 16), 15)
    local v = k < 8 and lim0 or lim1
    for _ = 1, (k < 8 and k or k - 8) do v = math.floor(v / 8) end
    r = r * (v - 8 * math.floor(v / 8)) / 7
    local ps = tau * math.floor(fract(i * 0.8191725) * 16) / 16
    return r * math.cos(an), -r * math.sin(an), math.atan2(-math.sin(ps), math.cos(ps))
end

--- 날아가기 시작한 지 el 밀리초일 때 (나아간 비율, 바닥에서 높이(층))
function P.fly(el)
    local u = math.max(0, math.min(el / P.FLY_MS, 1))
    return u, P.FLY_H0 * (1 - u) + 4 * (P.FLY_H - P.FLY_H0 * 0.5) * u * (1 - u)
end
