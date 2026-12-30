-- ═══════════════════════════════════════════════════════════════════════════
--  특수좀비 필드 스폰 (서버 / SP 전용)
--
--  [규칙]
--   · 바닐라 "무작위 스프린터 비율"(ZombieLore.SprinterPercentage, 번역은 "특수좀비 스폰율")
--     = 좀비가 특수좀비 풀(일반 스프린터 포함)에 들어갈 확률(%). 이동 속도가 무작위(4)일 때만.
--   · 풀에 들어간 좀비는 종류별 비중(SandboxVars.KnoxVariants.Weight_*)으로 한 번 더 뽑는다.
--     일반 스프린터 -> speedType 1 로만 맞춘다. 특좀 -> 이 모드 전용 아웃핏으로 갈아입힌다
--     (이 모드는 옷 ID 의 아웃핏 번호로 종류를 알아낸다: shared/KnoxVariantId.lua).
--   · 풀 밖 좀비는 speedType 2/3(반반, 바닐라 determineZombieSpeed 와 같은 비율)으로 맞춘다.
--     바닐라가 따로 굴린 스프린터가 남으면 일반 스프린터 비율이 설정보다 커지기 때문.
--
--  [왜 결정론적 굴림인가]
--   OnZombieCreate 는 가상 인구 좀비가 실체화될 때마다(청크 로드마다) 발동한다
--   (VirtualZombieManager.createRealZombieAlways). 그때마다 Rand 로 굴리면 같은 좀비가 로드될
--   때마다 다시 특좀 굴림을 받아 실제 비율이 계속 올라간다. modData 로 "굴렸음"을 남겨도
--   가상화에서 사라진다. 그래서 가상화·재시작을 통과하는 옷 ID(persistentOutfitID)와 월드별
--   소금값을 해시해서 굴린다 -> 같은 좀비는 몇 번 로드돼도 같은 결과.
--   특좀으로 바뀐 좀비는 옷 ID 가 특좀 아웃핏이 되어 다음 로드부터 대상에서 빠진다.
--
--  [옷 갈아입히기 시점]
--   클라는 처음 받은 ZombiePacket 의 outfitId 로만 옷을 입힌다(KnoxVariantId.applySummoner 주석).
--   OnZombieCreate 는 좀비가 목록에 들어가기 전(createRealZombieAlways)이라 아직 패킷이 안 나갔다.
--   speedType/walkType 도 같은 이유로 여기서 정해야 첫 패킷의 walkType 에 실린다.
--
--  [스크립트 소환 제외]
--   다른 모드나 호드 매니저의 스크립트 소환도 같은 이벤트를 탄다. 전역
--   addZombiesInOutfit / addZombiesInOutfitArea 를 감싸 그 호출 안에서 생긴 좀비는 건드리지 않는다.
-- ═══════════════════════════════════════════════════════════════════════════
if isClient() then return end

local LOG = "[KnoxVariants][FieldSpawn] "
local MODDATA_KEY = "KnoxFieldSpawn"
local SUMMARY_MS = 60000

-- 비중 순서 = 샌드박스 화면 순서. kind = KnoxVariantId 종류 이름 ("sprinter" 는 일반 뛰좀, 옷은 안 바꿈)
local KINDS = {
    { kind = "sprinter", key = "Weight_Sprinter" },
    { kind = "banshee",  key = "Weight_Banshee" },
    { kind = "brute",    key = "Weight_Brute" },
    { kind = "roach",    key = "Weight_Roach" },
    { kind = "tracer",   key = "Weight_Tracer" },
    { kind = "slammer",  key = "Weight_Slammer" },
    { kind = "rumbler",  key = "Weight_Rumbler" },
    { kind = "cultist",  key = "Weight_Cultist" },
    { kind = "scorpia",  key = "Weight_Scorpia" },
}

local _scriptDepth = 0
local _salt = nil
local _warned = {}
local _stat = { seen = 0, skipScript = 0, skipOther = 0, toSlow = 0, toSprint = 0, special = 0, failed = 0 }
local _statKind = {}
local _lastSummary = 0

local function warnOnce(key, msg)
    if _warned[key] then return end
    _warned[key] = true
    print(LOG .. msg)
end

-- ── 스크립트 소환 감싸기 ──────────────────────────────────────────────────────
local function wrapSpawn(orig, name)
    if type(orig) ~= "function" then
        print(LOG .. "spawn wrap skipped: " .. name .. " not found")
        return orig
    end
    print(LOG .. "spawn wrap installed: " .. name)
    return function(...)
        _scriptDepth = _scriptDepth + 1
        local ok, res = pcall(orig, ...)
        _scriptDepth = _scriptDepth - 1
        if not ok then error(res) end
        return res
    end
end
addZombiesInOutfit = wrapSpawn(addZombiesInOutfit, "addZombiesInOutfit")
addZombiesInOutfitArea = wrapSpawn(addZombiesInOutfitArea, "addZombiesInOutfitArea")

-- ── 결정론적 해시 ────────────────────────────────────────────────────────────
-- Kahlua 는 비트 연산이 없고 큰 정수 곱은 double 정밀도(2^53)를 넘으면 깨지므로
-- 소수 P 안에서만 곱한다 (x < P, a < 2^16 -> 곱 < 2^36).
local P = 999983
local function step(x)
    x = x - math.floor(x / P) * P
    return (x * 48271 + 11) - math.floor((x * 48271 + 11) / P) * P
end

local function saltValue()
    if _salt then return _salt end
    local md = ModData.getOrCreate(MODDATA_KEY)
    if not md.salt then
        md.salt = ZombRand(1, P)
        print(LOG .. "new world salt=" .. tostring(md.salt))
    end
    _salt = md.salt
    return _salt
end

-- 반환: 0~99 (풀 굴림), 0~P-1 (종류 굴림)
local function rollsFor(pid)
    local v = pid
    if v < 0 then v = v + 4294967296 end   -- 성별 비트(0x80000000)로 음수인 옷 ID
    local a = step(step(v + saltValue()))
    local b = step(a + 7919)
    return a - math.floor(a / 100) * 100, b
end

-- ── 설정 ────────────────────────────────────────────────────────────────────
local function sandboxRate()
    local zl = SandboxVars and SandboxVars.ZombieLore
    if not zl then return nil, "no ZombieLore" end
    if tonumber(zl.Speed) ~= 4 then return nil, "speed=" .. tostring(zl.Speed) end
    return tonumber(zl.SprinterPercentage) or 0
end

local function pickKind(roll)
    local sv = SandboxVars and SandboxVars.KnoxVariants or {}
    local total = 0
    for i = 1, #KINDS do
        local w = math.floor(tonumber(sv[KINDS[i].key]) or 0)
        if w > 0 then total = total + w end
    end
    if total <= 0 then return "sprinter" end
    local r = roll - math.floor(roll / total) * total
    for i = 1, #KINDS do
        local w = math.floor(tonumber(sv[KINDS[i].key]) or 0)
        if w > 0 then
            if r < w then return KINDS[i].kind end
            r = r - w
        end
    end
    return "sprinter"
end

-- ── 변환 ────────────────────────────────────────────────────────────────────
local function slotOfKind(kind)
    local name = KnoxVariantId.outfitOf(kind)   -- 브루트는 SWAT 모드 없으면 폴백 슬롯
    if not name then return nil end
    return string.sub(name, string.len(KnoxVariantId.OUTFIT_PREFIX) + 1)
end

local function makeSpecial(z, kind)
    local slot = slotOfKind(kind)
    if not slot then return false, "no slot" end
    local female = ZombRand(100) < KnoxVariantId.femaleChance(kind)
    local pid = KnoxVariantId.pidForSlot(slot, female, nil)
    if not pid then return false, "outfit table not ready" end
    if z:isFemale() ~= female then z:setFemaleEtc(female) end
    z:dressInPersistentOutfitID(pid)
    if KnoxVariantId.kindOf(z) ~= kind then
        return false, "kind check failed outfit=" .. tostring(z:getOutfitName())
    end
    return true, slot
end

local function inactivePhase()
    local gt = getGameTime()
    return gt ~= nil and gt:isZombieInactivityPhase()
end

local function summary()
    local now = getTimestampMs()
    if now - _lastSummary < SUMMARY_MS then return end
    _lastSummary = now
    local kinds = ""
    for k, n in pairs(_statKind) do kinds = kinds .. " " .. k .. "=" .. n end
    print(LOG .. "summary seen=" .. _stat.seen .. " skipScript=" .. _stat.skipScript
        .. " skipOther=" .. _stat.skipOther .. " toSlow=" .. _stat.toSlow .. " toSprint=" .. _stat.toSprint
        .. " special=" .. _stat.special .. " failed=" .. _stat.failed .. " kinds:" .. kinds)
end

local function onZombieCreate(z)
    if not z then return end
    if not KnoxVariantId or not KnoxVariantId.pidForSlot then
        warnOnce("noknox", "Knox (KnoxVariantId) not loaded - field spawn disabled")
        return
    end
    _stat.seen = _stat.seen + 1
    if _scriptDepth > 0 then _stat.skipScript = _stat.skipScript + 1 return end

    local rate, why = sandboxRate()
    if not rate then
        warnOnce("rate", "field spawn idle: " .. tostring(why) .. " (needs Zombie Speed = Random)")
        return
    end
    if z:isDead() or z:isCrawling() or z:isFakeDead() or z:isReanimatedPlayer()
        or KnoxVariantId.kindOf(z) then
        _stat.skipOther = _stat.skipOther + 1
        return
    end
    local pid = z:getPersistentOutfitID()
    if not pid or pid == 0 then
        _stat.skipOther = _stat.skipOther + 1
        return
    end

    local poolRoll, kindRoll = rollsFor(pid)
    if poolRoll >= rate then
        -- 풀 밖: 바닐라가 스프린터로 굴렸으면 느린 쪽으로 (2/3 반반, 해시로 고정)
        if z:getSpeedType() == 1 then
            local slow = (kindRoll - math.floor(kindRoll / 2) * 2 == 0) and 2 or 3
            z:doZombieSpeed(slow)
            _stat.toSlow = _stat.toSlow + 1
        end
        summary()
        return
    end

    local kind = pickKind(kindRoll)
    _statKind[kind] = (_statKind[kind] or 0) + 1
    if kind == "sprinter" then
        if z:getSpeedType() ~= 1 and not inactivePhase() then
            z:doSprinter()
            _stat.toSprint = _stat.toSprint + 1
        end
        summary()
        return
    end

    local ok, info = makeSpecial(z, kind)
    if ok then
        _stat.special = _stat.special + 1
        print(LOG .. "special kind=" .. kind .. " slot=" .. tostring(info) .. " oldPid=" .. tostring(pid)
            .. " newPid=" .. tostring(z:getPersistentOutfitID()) .. " roll=" .. poolRoll .. "/" .. rate
            .. string.format(" at %.0f,%.0f,%d", z:getX(), z:getY(), math.floor(z:getZ())))
    else
        _stat.failed = _stat.failed + 1
        print(LOG .. "special FAILED kind=" .. kind .. " why=" .. tostring(info) .. " pid=" .. tostring(pid))
    end
    summary()
end

Events.OnZombieCreate.Add(onZombieCreate)
Events.OnInitGlobalModData.Add(function()
    _salt = nil
    saltValue()
end)
print(LOG .. "loaded")
