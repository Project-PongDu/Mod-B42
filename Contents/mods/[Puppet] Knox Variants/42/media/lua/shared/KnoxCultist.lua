--- KnoxCultist -- 컬티스트(쥐를 부리는 역병의사) 공용 상수 (B42)
---
--- [지금 있는 것] 동작 클립 4개와 그 노드, 쥐 모형(숨김 의류), 연출 확인용 시험 재생(client/KnoxVariants/cultist.lua).
--- [아직 없는 것] 릴리즈·버로우·랫스웜 스킬 로직과 진짜 쥐 소환. 서버 권위·중계도 스킬을 만들 때 넣는다.
---
--- [클립] media/anims_X/Zombie/Zombie_KnoxCultist_<이름>.x (60fps)
---   PrayStart  손 모으기 1.60초
---   PrayLoop   기도 2.00초 (첫·끝 자세가 같아 이어 붙는다). 쥐가 몸을 타고 내려오는 연출이 들어 있다
---   PrayEnd    손 내리기 1.53초
---   Ground     땅 짚기 2.70초 (랫스웜 동작)
---
--- [쥐 모형] 숨김 의류 KnoxVariants.KnoxCultistRats (models_X/Skinned/Clothes/Knox_CultistRats.x).
---   쥐 6마리를 1/1000 크기로 만들어 빈 뼈 Bip01_Prop1·Bip01_Prop2·Bip01_BackPack 에 앞뒤로 2마리씩 실었다.
---   기도 2초 동안 50마리가 약 0.035초 간격으로 한 마리씩 바닥에 닿는다 (0.255초 ~ 1.955초).
---   그중 32마리는 코트 겉을 타고 내려오고, 18마리는 코트 안쪽 밑단에서 진짜 쥐가 바로 나온다(모형 없음).
---   PrayLoop 만 그 뼈들의 크기 키를 1000 으로 올린다 -> 그 클립이 재생될 때만 쥐가 보인다.
---   다른 모든 클립은 뼈 크기가 1 이라 쥐가 점으로 줄어 안 보인다.
---
--- [노드] AnimSets/zombie/<상태>/KnoxCultist_<이름>.xml. 조건 VAR_ANIM(STRING) == 클립 이름.
---   재생 위치는 클립마다 따로 둔 변수(progressVar)에 0~1 로 넣는다 (m_TrackTimeToVariable).
---   변수를 하나로 쓰면 다음 클립으로 넘어갈 때 빠져나가는 노드가 새 진행도(0 근처)를 따라가 자세가 튄다.

KnoxCultist = KnoxCultist or {}
local C = KnoxCultist

C.KIND = "cultist"

C.VAR_ANIM = "KnoxCultistAnim"   -- 노드 조건 (STRING): "" | PrayStart | PrayLoop | PrayEnd | Ground

-- 클립 길이 (ms)
C.CLIP_MS = {
    PrayStart = 1600,
    PrayLoop  = 2000,
    PrayEnd   = 1533,
    Ground    = 2700,
}

-- 재생 순서
C.SEQ = {
    release = { "PrayStart", "PrayLoop", "PrayEnd" },   -- 릴리즈: 기도로 쥐를 푼다
    swarm   = { "Ground" },                             -- 랫스웜: 땅을 짚어 쥐를 보낸다
}

-- 제자리에 고정하고 동작을 틀 수 있는 애니메이션 상태 (밴시 포효와 같다)
C.HOLD_STATES = { walktoward = true, lunge = true, idle = true, ["face-target"] = true }

--- 클립 이름 -> 재생 위치 변수 이름
function C.progressVar(clip)
    return "KnoxCultist" .. tostring(clip) .. "T"
end

function C.isCultist(zombie)
    return zombie ~= nil and KnoxVariantId ~= nil and KnoxVariantId.kindOf(zombie) == C.KIND
end
