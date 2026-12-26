-- KnoxHolyWater.lua : 이교도의 성수 (컬티스트 처치 보상, 아이템 KnoxVariants.KnoxHereticHolyWater)
--
-- 좀비 감염이 진행 중인 사람이 마시면 완치(퐁듀 Zomboxivir 앰퓰과 같은 처리), 멀쩡한 사람이 마시면 감염된다.
--
-- 음식이 아니라 일반 아이템 + 전용 동작이다(퐁듀 주사기와 같은 방식). 음식이면 바닐라 먹기 동작이 배부름 3단계부터 막는다.
-- 우클릭 메뉴는 client/KnoxVariants/holy_water.lua.
--
-- [효과는 complete() 에서 한 번만]
--   complete() 는 SP 면 로컬, MP 면 서버에서만 돈다. 지금 상태를 뒤집는 효과라 두 번 처리하면 결과가 어긋난다.
--   MP 클라의 BodyDamage.Update 는 살아 있는 플레이어면 바로 끝나 감염 진행·사망 계산이 서버에서만 돌므로
--   서버 값만 바꾸고, 화면에 쓰이는 부위 플래그와 스탯은 서버가 내려보낸다.

require "TimedActions/ISBaseTimedAction"

local LOG = "[KnoxVariants][HolyWater] "

-- 샌드박스 ZombieLore: 감염 자체가 없는 설정
local TRANSMISSION_NONE = 4
local MORTALITY_NEVER = 7

-- 방금 물려 전체 플래그가 아직 안 선 틱이 있어 부위도 본다
local function isInfected(bd)
    if bd:isInfected() then return true end
    local parts = bd:getBodyParts()
    for i = 0, parts:size() - 1 do
        if parts:get(i):IsInfected() then return true end
    end
    return false
end

local function syncInfectionStat(player)
    if isServer() then
        syncPlayerStats(player, SyncPlayerStatsPacket.getBitMaskForStat(CharacterStat.ZOMBIE_INFECTION))
    end
end

local function cure(player, bd)
    bd:setInfected(false)
    bd:setInfectionMortalityDuration(-1)
    bd:setInfectionTime(-1)
    -- 부위 플래그가 남으면 BodyDamage.Update 가 전체 플래그를 다시 켠다
    local parts = bd:getBodyParts()
    for i = 0, parts:size() - 1 do
        local part = parts:get(i)
        part:SetInfected(false)
        if isServer() then syncBodyPart(part, 0xFFFFFFFFFFF) end
    end
    player:getStats():set(CharacterStat.ZOMBIE_INFECTION, 0)
    syncInfectionStat(player)
end

-- 시각·남은 시간을 -1 로 두면 다음 BodyDamage.Update 가 지금 시각과 샌드박스 사망 시간(특성 포함)으로 채운다.
-- 상처는 만들지 않는다.
local function infect(player, bd)
    bd:setInfectionTime(-1)
    bd:setInfectionMortalityDuration(-1)
    bd:setIsFakeInfected(false)
    bd:setInfected(true)
end

local function applyEffect(player)
    local bd = player and player:getBodyDamage()
    if not bd then
        print(LOG .. "aborted: no bodyDamage")
        return
    end
    local who = tostring(player:getUsername())
    if isInfected(bd) then
        cure(player, bd)
        print(LOG .. "drunk by=" .. who .. " result=cured infected=" .. tostring(isInfected(bd)))
        return
    end
    local lore = SandboxVars.ZombieLore
    if lore.Transmission == TRANSMISSION_NONE or lore.Mortality == MORTALITY_NEVER then
        print(LOG .. "drunk by=" .. who .. " result=nothing (infection disabled) transmission="
            .. tostring(lore.Transmission) .. " mortality=" .. tostring(lore.Mortality))
        return
    end
    infect(player, bd)
    print(LOG .. "drunk by=" .. who .. " result=infected mortality=" .. tostring(lore.Mortality))
end

-- ── 마시는 동작 ──────────────────────────────────────────────────────────────
KnoxHolyWaterAction = ISBaseTimedAction:derive("KnoxHolyWaterAction")

function KnoxHolyWaterAction:isValid()
    local inv = self.character:getInventory()
    if isClient() then return inv:containsID(self.item:getID()) end
    return inv:contains(self.item)
end

function KnoxHolyWaterAction:start()
    if isClient() then self.item = self.character:getInventory():getItemById(self.item:getID()) end
    self.sound = self.character:getEmitter():playSound("DrinkingFromBottleGlass")
    self.item:setJobType(getText("ContextMenu_Drink"))
    self.item:setJobDelta(0.0)
    self:setActionAnim(CharacterActionAnims.Drink)
    self:setAnimVariable("FoodType", "popcan")
    self:setOverrideHandModels(nil, self.item)
end

function KnoxHolyWaterAction:update()
    self.item:setJobDelta(self:getJobDelta())
end

function KnoxHolyWaterAction:finish()
    if self.sound and self.sound ~= 0 and self.character:getEmitter():isPlaying(self.sound) then
        self.character:stopOrTriggerSound(self.sound)
    end
    self.item:setJobDelta(0.0)
end

function KnoxHolyWaterAction:stop()
    self:finish()
    ISBaseTimedAction.stop(self)
end

function KnoxHolyWaterAction:perform()
    self:finish()
    ISBaseTimedAction.perform(self)
end

function KnoxHolyWaterAction:complete()
    local container = self.item and self.item:getContainer()
    if not container then
        print(LOG .. "aborted: item has no container")
        return false
    end
    container:Remove(self.item)
    sendRemoveItemFromContainer(container, self.item)
    applyEffect(self.character)
    return true
end

-- MP 서버가 인자 이름으로 액션 필드를 읽어 다시 만든다. 인자 이름과 필드 이름이 같아야 한다.
function KnoxHolyWaterAction:new(character, item)
    local o = ISBaseTimedAction.new(self, character)
    o.character = character
    o.item = item
    o.stopOnWalk = false
    o.stopOnAim = false
    o.ignoreHandsWounds = true
    o.maxTime = 160
    if character:isTimedActionInstant() then o.maxTime = 1 end
    return o
end
