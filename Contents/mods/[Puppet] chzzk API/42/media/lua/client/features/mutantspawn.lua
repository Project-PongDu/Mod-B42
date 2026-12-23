local _a = {}

local zone = require("utils/zone")

-- ═══════════════════════════════════════════════════════════════════════════
--  특수좀비 소환 (mutant_spawn): 허용된 종류 중 1마리를 골라 서버에 소환을 요청한다.
--
--  특수좀비 자체(외형·행동·체력·이름표)는 별도 모드 Knox Variants(id PuppetKnoxVariants)가 맡는다.
--  그 모드가 꺼져 있으면 이 후원은 금액표에서 빠지고(ConnectionChecker), 들어와도 아무 일도 하지 않는다.
--  여기서는 종류 뽑기 + 서버 요청 + 발동자 외침만 한다. 서버 쪽은 server.lua 의 MutantSpawn 핸들러.
-- ═══════════════════════════════════════════════════════════════════════════

local KINDS = { "banshee", "brute", "roach", "tracer", "slammer", "rumbler" }

-- 샌드박스 종류 필터: PongDu.Mutant_<종류> 가 켜진 것만 후보. 전부 꺼져 있으면 스프린터 1마리.
local KIND_OPTION = {
    banshee = "Mutant_Banshee",
    brute   = "Mutant_Brute",
    roach   = "Mutant_Roach",
    tracer  = "Mutant_Tracer",
    slammer = "Mutant_Slammer",
    rumbler = "Mutant_Rumbler",
}

-- 외침: 감탄사 + 종류 이름 + 마무리 3파트를 무작위로 잇는다. 예) "젠장, 로치 출현!"
local SWEAR_COUNT = 10
local ENDMENT_COUNT = 7

function _a.available()
    return KnoxVariantId ~= nil
end

local function pickKind()
    local sv = SandboxVars.PongDu
    local pool = {}
    for _, k in ipairs(KINDS) do
        if sv[KIND_OPTION[k]] then
            pool[#pool + 1] = k
        end
    end
    if #pool == 0 then return "sprinter" end
    return pool[ZombRand(#pool) + 1]
end

-- 후원 발동 진입점 (rewardManager 가 안전지대 대기까지 끝낸 뒤 호출).
function _a.a(sender)
    local player = getPlayer()
    if not player then return end
    local kind = pickKind()
    print("[PongDu][MutantSpawn] request kind=" .. tostring(kind))
    sendClientCommand("PongDuMutant", "MutantSpawn", {
        ["ZedX"]   = player:getX() + zone.b(),
        ["ZedY"]   = player:getY() + zone.b(),
        ["ZedZ"]   = player:getZ(),
        ["kind"]   = kind,
        ["sender"] = sender or "",
    })
    local swear   = getText("IGUI_mutant_swear_" .. (ZombRand(SWEAR_COUNT) + 1))
    local endment = getText("IGUI_mutant_endment_" .. (ZombRand(ENDMENT_COUNT) + 1))
    processShoutMessage(swear .. ", " .. getText("IGUI_KnoxVariants_name_" .. kind) .. endment)
    addSound(player, player:getX(), player:getY(), player:getZ(), 30, 30)
end

return _a
