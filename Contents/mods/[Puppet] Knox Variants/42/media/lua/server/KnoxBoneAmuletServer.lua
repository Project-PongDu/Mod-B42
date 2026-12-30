-- KnoxBoneAmuletServer.lua : 뼈 부적 목걸이 (스콜피아 처치 보상, 아이템 KnoxVariants.KnoxBoneAmulet0~2) (서버/SP)
--
-- [효과] 착용 중일 때만
--   일반 골절  : 새 골절을 지우고 송곳니 1개 소모 (한 번에 여러 곳이 부러져도 1개). 이미 있던 골절은 안 고친다.
--   추락       : 골절이 생기거나 죽을(부활 모드면 다운될) 피해면 그 추락을 통째로 무효로 하고,
--                남은 개수와 상관없이 부적이 부서진다. 체력과 부상이 떨어지기 직전 그대로 남는다.
--                골절도 죽을 피해도 아니면 쓰지 않고, 추락 피해도 그대로 받는다.
--
-- [추락 처리 순서] IsoGameCharacter.handleLandingImpact (MP 는 서버에서만 돈다)
--   체력 감소 -> BodyDamage.Update -> setKilledByFall -> OnPlayerGetDamage "FALLDOWN" -> 골절·깊은 상처 굴림
--   사망 처리(die)는 이 함수가 끝난 뒤라 이벤트 안에서 체력을 되돌리면 죽지 않는다.
--   부상은 이벤트보다 늦게 정해지므로, 다음 OnTick 에서 판정하고 마저 되돌린다.
--   긁힘(fallenOnKnees)과 체력 감소는 이벤트보다 먼저라, 되돌릴 기준은 이벤트 때가 아니라 지난 틱에 적어 둔 상태다.
--
-- [부활 모드] REVIVAL(JaxeRevival)은 체력이 IncapacitatedHealth(기본 25)보다 낮으면 다음 틱에 행동불능으로 만든다.
--   켜져 있으면 그 값을 죽는 체력으로 본다. 되돌리는 내용은 부활 모드가 있든 없든 같다.
--
-- [소리·혼잣말] 발동하면 client/KnoxVariants/bone_amulet.lua 가 낸다. MP 는 "Proc" 방송, SP 는 직접 호출.
--
-- [일반 골절] 골절을 알리는 이벤트가 없어 착용자의 부위별 골절 시간을 매 틱 비교한다 (0 -> 양수 = 새 골절).

if isClient() then return end

local LOG = "[KnoxVariants][BoneAmulet] "

local STAGES = {
    "KnoxVariants.KnoxBoneAmulet0",   -- 송곳니 3개
    "KnoxVariants.KnoxBoneAmulet1",   -- 2개
    "KnoxVariants.KnoxBoneAmulet2",   -- 1개
}
local STAGE_OF = {}
for i = 1, #STAGES do STAGE_OF[STAGES[i]] = i end

local SYNC_ALL = 0xFFFFFFFFFFF

local tracked = {}       -- 플레이어 키 -> 지난 틱 부위 상태 (착용자만)
local pendingFalls = {}  -- 이번 틱에 떨어진 착용자

-- 이 체력보다 낮으면 쓰러진다. 부활 모드가 없으면 0 (= 사망)
local function downHealth()
    if JaxeRevival and SandboxVars.JaxeRevival then return SandboxVars.JaxeRevival.IncapacitatedHealth end
    return 0
end

local function isIncapacitated(player)
    return JaxeRevival ~= nil and player:getModData().JaxeRevival_Incapacitated ~= nil
end

local function wornAmulet(player)
    local item = player:getWornItem(ItemBodyLocation.NECKLACE)
    if item and STAGE_OF[item:getFullType()] then return item end
    return nil
end

local function keyOf(player)
    return tostring(player:getUsername()) .. ":" .. tostring(player:getPlayerNum())
end

local function snapshot(player)
    local parts = player:getBodyDamage():getBodyParts()
    local s = {}
    for i = 0, parts:size() - 1 do
        local p = parts:get(i)
        s[i] = {
            health = p:getHealth(), stiffness = p:getStiffness(), fracture = p:getFractureTime(),
            deep = p:isDeepWounded(), deepTime = p:getDeepWoundTime(),
            scratched = p:scratched(), scratchTime = p:getScratchTime(),
            stitched = p:stitched(), stitchTime = p:getStitchTime(),
            bleeding = p:bleeding(), bleedingTime = p:getBleedingTime(),
            bandaged = p:bandaged(), bandageLife = p:getBandageLife(), bandageType = p:getBandageType(),
            plantain = p:getPlantainFactor(), comfrey = p:getComfreyFactor(), garlic = p:getGarlicFactor(),
        }
    end
    return s
end

-- 추락이 건드릴 수 있는 값을 전부 before 로 되돌린다.
-- 상태 setter 들이 시간 값을 같이 바꾸므로 상태를 먼저, 시간을 나중에 넣는다.
local function restoreBody(player, before)
    local bd = player:getBodyDamage()
    local parts = bd:getBodyParts()
    for i = 0, parts:size() - 1 do
        local p = parts:get(i)
        local b = before[i]
        if b.bandaged then
            -- 붕대를 감은 부위는 상처 표시가 꺼지고 시간만 남는 것이 바닐라 상태다
            if not p:bandaged() then
                local alcoholic = b.bandageType ~= nil and string.find(b.bandageType, "Alcohol", 1, true) ~= nil
                p:setBandaged(true, b.bandageLife, alcoholic, b.bandageType)
                p:setPlantainFactor(b.plantain)
                p:setComfreyFactor(b.comfrey)
                p:setGarlicFactor(b.garlic)
            end
        else
            if p:scratched() and not b.scratched then p:setScratched(false, true) end
            if p:isDeepWounded() and not b.deep then p:setDeepWounded(false) end
            if b.stitched and not p:stitched() then p:setStitched(true) end
        end
        p:setScratchTime(b.scratchTime)
        p:setDeepWoundTime(b.deepTime)
        p:setStitchTime(b.stitchTime)
        p:setBleedingTime(b.bleedingTime)
        p:setBleeding(b.bleeding)
        p:setFractureTime(b.fracture)
        p:setStiffness(b.stiffness)
        p:SetHealth(b.health)
        if isServer() then syncBodyPart(p, SYNC_ALL) end
    end
    bd:calculateOverallHealth()
end

local function hasFallFracture(player, before)
    local parts = player:getBodyDamage():getBodyParts()
    for i = 0, parts:size() - 1 do
        if parts:get(i):getFractureTime() > before[i].fracture then return true end
    end
    return false
end

-- before 이후에 생긴 골절을 지우고 지운 개수를 돌려준다
local function clearNewFractures(player, before)
    local parts = player:getBodyDamage():getBodyParts()
    local n = 0
    for i = 0, parts:size() - 1 do
        local p = parts:get(i)
        if before[i].fracture <= 0 and p:getFractureTime() > 0 then
            p:setFractureTime(0)
            if isServer() then syncBodyPart(p, SYNC_ALL) end
            n = n + 1
        end
    end
    return n
end

-- 발동을 화면 쪽에 알린다. kind: "fracture" / "fall", left: 남은 송곳니 수
local function notify(player, kind, left)
    if isServer() then
        sendServerCommand("KnoxBoneAmulet", "Proc", { id = player:getOnlineID(), kind = kind, left = left })
    elseif KnoxBoneAmuletFx then
        KnoxBoneAmuletFx.play(player, kind, left)
    end
end

-- 입고 있던 부적을 다음 단계로 바꾼다. shatter 거나 마지막 단계면 없앤다.
local function spend(player, item, shatter, why)
    local inv = player:getInventory()
    local stage = STAGE_OF[item:getFullType()]
    local nextType = nil
    if not shatter then nextType = STAGES[stage + 1] end
    local newItem = nil
    if nextType then
        newItem = instanceItem(nextType)
        if newItem then
            copyClothingItem(item, newItem)
        else
            print(LOG .. "next stage item missing type=" .. nextType)
        end
    end

    player:removeWornItem(item, false)
    inv:Remove(item)
    sendRemoveItemFromContainer(inv, item)
    if newItem then
        inv:AddItem(newItem)
        sendAddItemToContainer(inv, newItem)
        player:setWornItem(newItem:getBodyLocation(), newItem)
        sendClothing(player, newItem:getBodyLocation(), newItem)
    end
    syncVisuals(player)
    triggerEvent("OnClothingUpdated", player)
    local left = newItem and (#STAGES - stage) or 0
    notify(player, shatter and "fall" or "fracture", left)
    print(LOG .. "spent player=" .. tostring(player:getUsername()) .. " why=" .. why
        .. " fangs=" .. (#STAGES + 1 - stage) .. "->" .. left)
end

Events.OnPlayerGetDamage.Add(function(player, damageType, damage)
    if damageType ~= "FALLDOWN" then return end
    if not instanceof(player, "IsoPlayer") or instanceof(player, "IsoAnimal") then return end
    local item = wornAmulet(player)
    if not item then return end

    if isIncapacitated(player) then return end

    local who = tostring(player:getUsername())
    local before = tracked[keyOf(player)]
    if not before then
        print(LOG .. "fall ignored (amulet put on this tick) player=" .. who)
        return
    end

    local down = downHealth()
    local bd = player:getBodyDamage()
    local lethal = false
    if player:isDead() or bd:getOverallBodyHealth() < down then
        if player:isDead() and not player:isKilledByFall() then return end   -- 떨어지기 전에 이미 죽어 있었다
        restoreBody(player, before)
        lethal = not player:isDead()   -- 수면제 과다 등 추락이 아닌 원인이면 그대로 죽는다
        print(LOG .. "lethal fall player=" .. who .. " damage=" .. tostring(damage) .. " downHealth=" .. tostring(down)
            .. " saved=" .. tostring(lethal) .. " health=" .. tostring(bd:getOverallBodyHealth()))
        if not lethal then return end
        player:setKilledByFall(false)
    end
    pendingFalls[#pendingFalls + 1] = { player = player, item = item, before = before, lethal = lethal }
end)

local function resolveFall(f)
    local player = f.player
    local who = tostring(player:getUsername())
    if player:isDead() then
        print(LOG .. "fall skipped (dead) player=" .. who)
        return
    end
    if not f.lethal and not hasFallFracture(player, f.before) then return end
    restoreBody(player, f.before)
    print(LOG .. "fall nullified player=" .. who .. " lethal=" .. tostring(f.lethal)
        .. " health=" .. tostring(player:getBodyDamage():getOverallBodyHealth()))
    if wornAmulet(player) == f.item then spend(player, f.item, true, "fall") end
end

local function trackPlayer(player, seen)
    if not player or player:isDead() then return end
    local item = wornAmulet(player)
    if not item then return end
    local key = keyOf(player)
    local before = tracked[key]
    if before then
        local fractures = clearNewFractures(player, before)
        if fractures > 0 then spend(player, item, false, "fracture x" .. fractures) end
    end
    seen[key] = snapshot(player)
end

Events.OnTick.Add(function()
    -- 추락을 먼저 처리해야 추락 골절이 일반 골절로 세어지지 않는다
    if #pendingFalls > 0 then
        local falls = pendingFalls
        pendingFalls = {}
        for i = 1, #falls do resolveFall(falls[i]) end
    end

    local seen = {}
    if isServer() then
        local players = getOnlinePlayers()
        for i = 0, players:size() - 1 do trackPlayer(players:get(i), seen) end
    else
        for i = 0, getNumActivePlayers() - 1 do trackPlayer(getSpecificPlayer(i), seen) end
    end
    tracked = seen
end)

print(LOG .. "loaded")
