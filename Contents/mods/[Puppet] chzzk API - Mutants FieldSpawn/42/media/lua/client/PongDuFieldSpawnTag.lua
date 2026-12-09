-- ═══════════════════════════════════════════════════════════════════════════
--  퐁듀 애드온: 특수좀비 필드 스폰 - 이름표
--
--  필드 스폰 특좀은 후원자가 없다(옷 ID 변형 번호 = PongDuMutantId.NO_DONOR).
--  이런 특좀의 이름표는 이 애드온의 PongDuFieldSpawn.NameTag 를 따르고, 표기는 종류 이름만
--  ("브루트") 나온다(퐁듀 tagText: 후원자 없으면 이름만).
--  후원자 있는 특좀은 nil 을 돌려 퐁듀 PongDu.Mutant_NameTag 를 그대로 따른다.
--  퐁듀 client/features/mutantspawn.lua 의 nameTagEnabled(zombie) 가 PongDuMutantTag.allow 를 먼저 본다.
--  참고: 후원자 없이 소환된 특좀(관리자·테스트 소환)도 같은 규칙을 탄다 — 옷 ID 로는 구분할 수 없다.
-- ═══════════════════════════════════════════════════════════════════════════
PongDuMutantTag = PongDuMutantTag or {}

PongDuMutantTag.allow = function(zombie)
    if not zombie or not PongDuMutantId or not PongDuMutantId.variantOf then return nil end
    local v = PongDuMutantId.variantOf(zombie:getPersistentOutfitID())
    if v ~= PongDuMutantId.NO_DONOR then return nil end
    local sv = SandboxVars and SandboxVars.PongDuFieldSpawn
    if not sv or sv.NameTag == nil then return nil end
    return sv.NameTag == true
end

print("[PongDu][FieldSpawnTag] name tag rule installed")
