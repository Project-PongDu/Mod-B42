-- 컬티스트 클라 로직 (B42). 규칙·클립·쥐 모형 설명은 shared/KnoxCultist.lua 머리 주석.
--
-- 지금은 연출 확인용 시험 재생만 있다 (스킬 로직은 아직 없다):
--   M.play(z, "release" | "swarm") : 동작 클립을 순서대로 재생한다. 이 클라 화면에서만 보인다(중계 없음).
--   M.update(z)                    : variants.lua applyVariant 가 컬티스트마다 매 좀비 업데이트에 부른다.
--   우클릭 메뉴 "[KV Test] Cultist" : 디버그 모드(SP) 또는 디버그 메뉴 권한(MP)일 때만 나온다.
require "KnoxCultist"
require "KnoxSlammer"
local C    = KnoxCultist
local SLAM = KnoxSlammer
local LOG  = "[KnoxVariants][Cultist] "

local M = {}

local _seq = {}   -- [키] = { z, name, list, i, t0, held }  재생 중인 동작

local TEST_RANGE = 20   -- 시험 메뉴가 컬티스트를 찾는 거리 (칸)

local function zkey(z)
    if isClient() or isServer() then return z:getOnlineID() end
    return z
end

local function isOwner(z)
    if isClient() then return not z:isRemoteZombie() end
    return true
end

local function stateOf(z)
    return SLAM.normState(z:getCurrentActionContextStateName())
end

local function clearAnim(z)
    z:setVariable(C.VAR_ANIM, "")
end

local function finish(k, e, why)
    _seq[k] = nil
    local z = e.z
    if z then clearAnim(z) end
    local how = "-"
    if e.held and z and not z:isDead() and not z:isOnFloor() and not z:isKnockedDown() and SLAM.resumeVanilla then
        local raw, h = SLAM.resumeVanilla(z)
        how = tostring(raw) .. " -> " .. tostring(h)
    end
    print(LOG .. "play end zid=" .. tostring(z and z:getOnlineID()) .. " seq=" .. tostring(e.name)
        .. " why=" .. tostring(why) .. " held=" .. tostring(e.held) .. " resume=" .. how)
end

--- 동작 재생을 시작한다. 반환: 시작했으면 true
function M.play(z, name)
    local list = C.SEQ[name]
    if not z or not list then
        print(LOG .. "play rejected: unknown seq=" .. tostring(name))
        return false
    end
    local k = zkey(z)
    if _seq[k] then
        print(LOG .. "play rejected: busy zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(_seq[k].name))
        return false
    end
    local st = stateOf(z)
    if z:isDead() or z:isOnFloor() or z:isKnockedDown() or not C.HOLD_STATES[st or ""] then
        print(LOG .. "play rejected: state=" .. tostring(st) .. " onFloor=" .. tostring(z:isOnFloor())
            .. " zid=" .. tostring(z:getOnlineID()))
        return false
    end
    _seq[k] = { z = z, name = name, list = list, i = 1, t0 = getTimestampMs(), held = false }
    z:setVariable(C.progressVar(list[1]), 0)
    z:setVariable(C.VAR_ANIM, list[1])
    print(LOG .. "play start zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(name)
        .. " clip=" .. tostring(list[1]) .. " state=" .. tostring(st) .. " owner=" .. tostring(isOwner(z))
        .. " female=" .. tostring(z:isFemale()) .. " outfit=" .. tostring(z:getOutfitName()))
    return true
end

local function tick(z, k)
    local e = _seq[k]
    if not e then return end
    e.z = z
    local clip = e.list[e.i]
    local len = C.CLIP_MS[clip]
    local el = getTimestampMs() - e.t0
    while el >= len do
        -- 끝난 클립은 끝 자세에 세워 둔다 (빠져나가는 노드가 처음 자세로 튀지 않게)
        z:setVariable(C.progressVar(clip), 1)
        e.i = e.i + 1
        e.t0 = e.t0 + len
        el = el - len
        clip = e.list[e.i]
        if not clip then
            finish(k, e, "done")
            return
        end
        len = C.CLIP_MS[clip]
        z:setVariable(C.progressVar(clip), 0)
        print(LOG .. "clip zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(e.name) .. " -> " .. tostring(clip))
    end
    -- 애니 변수는 다른 코드나 좀비 재로드로 지워질 수 있어 계속 세운다
    z:setVariable(C.progressVar(clip), el / len)
    if z:getVariableString(C.VAR_ANIM) ~= clip then z:setVariable(C.VAR_ANIM, clip) end
    if not isOwner(z) then
        e.held = false   -- 남의 소유 좀비는 고정하지 못한다 (모션만 보인다)
        return
    end
    local st = stateOf(z)
    if z:isOnFloor() or z:isKnockedDown() or not C.HOLD_STATES[st or ""] then
        -- 맞아서 비틀거리거나 넘어짐 등 다른 상태로 넘어감: 바닐라가 끝내게 손을 뗀다
        e.held = false
        finish(k, e, "interrupted state=" .. tostring(st))
        return
    end
    if SLAM.holdAI and SLAM.holdAI(z) then
        e.held = true
    elseif not e.holdFailLogged then
        e.holdFailLogged = true
        print(LOG .. "hold unavailable zid=" .. tostring(z:getOnlineID()))
    end
end

function M.update(z)
    tick(z, zkey(z))
end

-- 다른 종류로 (재)초기화될 때 남은 컬티스트 변수를 지운다 (variants.lua initVariant)
function M.clearVars(z)
    clearAnim(z)
end

Events.OnZombieDead.Add(function(z)
    local k = zkey(z)
    local e = _seq[k]
    if not e then return end
    _seq[k] = nil
    print(LOG .. "play dropped (dead) zid=" .. tostring(z:getOnlineID()) .. " seq=" .. tostring(e.name))
end)

-- ── 시험 메뉴 ────────────────────────────────────────────────────────────────
-- 바닐라 디버그 메뉴와 같은 조건(DebugContextMenu.doDebugMenu)으로만 나온다.
-- 플레이어에게서 TEST_RANGE 칸 안의 가장 가까운 컬티스트에 동작을 건다.
local function nearestCultist(p)
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if not list then return nil end
    local best, bestD2 = nil, TEST_RANGE * TEST_RANGE
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and not z:isDead() and C.isCultist(z) then
            local dx, dy = z:getX() - p:getX(), z:getY() - p:getY()
            local d2 = dx * dx + dy * dy
            if d2 <= bestD2 then best, bestD2 = z, d2 end
        end
    end
    return best, math.sqrt(bestD2)
end

local function onTestPlay(z, name)
    local ok = M.play(z, name)
    print(LOG .. "test menu seq=" .. tostring(name) .. " started=" .. tostring(ok))
end

local function onTestSpawn(sq)
    if not sq then return end
    local z = KnoxVariantId.spawn(sq:getX(), sq:getY(), sq:getZ(), C.KIND, nil)
    print(LOG .. "test spawn at " .. tostring(sq:getX()) .. "," .. tostring(sq:getY()) .. "," .. tostring(sq:getZ())
        .. " ok=" .. tostring(z ~= nil) .. " outfit=" .. tostring(KnoxVariantId.outfitOf(C.KIND)))
end

local function onFillMenu(player, context, worldobjects, test)
    local playerObj = getSpecificPlayer(player)
    if not playerObj then return end
    if isClient() then
        local role = playerObj:getRole()
        if not role or not role:hasCapability(Capability.UseDebugContextMenu) then return end
    elseif not isDebugEnabled() then
        return
    end
    if test and ISWorldObjectContextMenu.Test then return true end
    local opt = context:addOption("[KV Test] Cultist", worldobjects, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(opt, sub)
    if not isClient() then
        -- SP 는 여기서 바로 소환한다. MP 는 서버 소환이 필요해 호드 매니저(아웃핏 KnoxVariant_09, 여성 100)를 쓴다
        local sq = nil
        for _, v in ipairs(worldobjects) do
            sq = v:getSquare()
            break
        end
        if sq then sub:addOption("Spawn cultist here", sq, onTestSpawn) end
    end
    local z, d = nearestCultist(playerObj)
    if z then
        local tail = string.format(" (%.1f tiles away)", d)
        sub:addOption("Play: Release - pray, rats climb down" .. tail, z, onTestPlay, "release")
        sub:addOption("Play: Rat Swarm - hand on ground" .. tail, z, onTestPlay, "swarm")
    else
        local o = sub:addOption("No cultist within " .. tostring(TEST_RANGE) .. " tiles", nil, nil)
        o.notAvailable = true
    end
end
Events.OnFillWorldObjectContextMenu.Add(onFillMenu)

return M
