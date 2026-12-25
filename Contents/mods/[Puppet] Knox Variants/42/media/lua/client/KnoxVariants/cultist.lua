-- 컬티스트 클라 로직 (B42). 규칙·클립·쥐 모형 설명은 shared/KnoxCultist.lua 머리 주석.
--
-- 스킬 판단·쥐 소환·쥐 AI 는 서버(server/KnoxCultistServer.lua)가 하고, 이 파일은 서버 방송을 받아 화면에 보이는 것만 한다:
--   Play    { zid, seq, dx, dy, x, y, z, rats } : 동작 클립 재생. seq = swarm 이면 (dx, dy) 를 보고 서고, rats 의 도약을 맡는다
--   RatDash { on = {id..}, off = {id..} }       : 쥐 사본에 빠른 달리기 변수(C.VAR_RAT_DASH)를 세우거나 지운다
--   Alert   { zid, pid }                        : 쥐가 문 플레이어를 컬티스트 표적으로 넣는다 (소유 클라만)
--   Bitten  {}                                  : 물린 플레이어가 신음한다
-- SP 는 서버 코드가 C.onServerCommand 를 직접 부른다.
--   M.play(z, "release" | "swarm", opts) : 동작 클립을 순서대로 재생한다
--   M.update(z)                          : variants.lua applyVariant 가 컬티스트마다 매 좀비 업데이트에 부른다
--   우클릭 메뉴 "[KV Test] Cultist"       : 디버그 모드(SP) 또는 디버그 메뉴 권한(MP)일 때만 나온다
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

--- 동작 재생을 시작한다. opts.dx, opts.dy = 재생하는 동안 볼 방향(랫스웜). 반환: 시작했으면 true
function M.play(z, name, opts)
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
    _seq[k] = { z = z, name = name, list = list, i = 1, t0 = getTimestampMs(), held = false,
        dx = opts and tonumber(opts.dx), dy = opts and tonumber(opts.dy) }
    local e = _seq[k]
    if (name == "collapse" or name == "rise" or name == "vanish") and not (e.dx and e.dy) then
        -- 배니시: 쥐가 몸 모양에 맞춰 붙으므로 재생하는 동안 보는 방향이 바뀌면 안 된다
        local v = z:getForwardDirection()
        e.dx, e.dy = v:getX(), v:getY()
    end
    z:setVariable(C.progressVar(list[1]), 0)
    z:setVariable(C.VAR_ANIM, list[1])
    -- 바닥을 달리는 쥐 장판 (화면 연출, cultist_ratfield.lua)
    if KnoxCultistRatField then KnoxCultistRatField.onPlay(z, name, { dx = e.dx, dy = e.dy }) end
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
        if e.dx and e.dy then z:setForwardDirection(e.dx, e.dy) end   -- 랫스웜: 쥐를 보낼 방향을 본다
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

-- ── 서버 방송 처리 ──────────────────────────────────────────────────────────
local function findZombie(zid)
    local cell = getCell()
    local list = cell and cell:getZombieList()
    if not list then return nil end
    for i = 0, list:size() - 1 do
        local z = list:get(i)
        if z and z:getOnlineID() == zid then return z end
    end
    return nil
end

-- 도약: 서버가 불러들이는 쥐가 컬티스트 가까이 오면 이 클라 화면에서 높이만 올린다.
-- 높이는 낙하 물리로만 정해지므로(IsoGameCharacter.updateFalling) 매 틱 높이를 다시 넣고 낙하 속도를 0 으로 둔다.
-- 서버는 C.LEAP_RANGE 안에 든 뒤 C.LEAP_MS 가 지나면 쥐를 지운다.
local _leaps = {}   -- { rats = {IsoAnimal 또는 id}, t0 = {}, x, y, z, untilMs }

local function leapTick(now)
    for i = #_leaps, 1, -1 do
        local e = _leaps[i]
        if now > e.untilMs then
            table.remove(_leaps, i)
            print(LOG .. "leap watch end lifted=" .. tostring(e.lifted) .. "/" .. tostring(#e.rats))
        else
            for j = 1, #e.rats do
                local a = e.rats[j]
                if type(a) == "number" then a = getAnimal(a) end
                if a and not a:isDead() and a:getCurrentSquare() ~= nil then
                    local dx, dy = a:getX() - e.x, a:getY() - e.y
                    local d = math.sqrt(dx * dx + dy * dy)
                    if not e.t0[j] and d < C.LEAP_RANGE then
                        e.t0[j] = now
                        e.lifted = e.lifted + 1
                    end
                    if e.t0[j] then
                        local u = math.max(1 - d / C.LEAP_RANGE, (now - e.t0[j]) / C.LEAP_MS)
                        if u > 1 then u = 1 end
                        local top = C.LEAP_TOP_MIN + (C.LEAP_TOP_MAX - C.LEAP_TOP_MIN) * (((j * 37) % 100) / 100)
                        a:setZ(e.z + top * u + 4 * C.LEAP_ARC * u * (1 - u))
                        a:setLastFallSpeed(0)
                    end
                end
            end
        end
    end
end

-- 빠른 달리기 변수: 쥐 사본이 아직 이 클라에 없으면 잠깐 기다렸다 세운다
local _dashWait = {}   -- [id] = { on, untilMs }

local function setRatDash(a, on)
    if on then a:setVariable(C.VAR_RAT_DASH, true) else a:clearVariable(C.VAR_RAT_DASH) end
end

local function dashTick(now)
    for id, w in pairs(_dashWait) do
        local a = getAnimal(id)
        if a then
            setRatDash(a, w.on)
            _dashWait[id] = nil
        elseif now > w.untilMs then
            _dashWait[id] = nil
        end
    end
end

local function onRatDash(args)
    local now = getTimestampMs()
    local n, late = 0, 0
    for _, key in ipairs({ "on", "off" }) do
        local list = args[key]
        if type(list) == "table" then
            for _, id in pairs(list) do
                id = tonumber(id)
                if id then
                    n = n + 1
                    local a = getAnimal(id)
                    if a then
                        setRatDash(a, key == "on")
                        _dashWait[id] = nil
                    else
                        late = late + 1
                        _dashWait[id] = { on = key == "on", untilMs = now + 4000 }
                    end
                end
            end
        end
    end
    if late > 0 then print(LOG .. "rat dash flags=" .. tostring(n) .. " waiting=" .. tostring(late)) end
end

local function onPlay(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    if not z then
        print(LOG .. "play ignored: cultist not loaded here zid=" .. tostring(args.zid))
        return
    end
    local seq = tostring(args.seq)
    M.play(z, seq, args)
    if seq == "swarm" then
        local rats = args.ratObjs
        if not rats then
            rats = {}
            if type(args.rats) == "table" then
                for _, id in pairs(args.rats) do rats[#rats + 1] = tonumber(id) end
            end
        end
        _leaps[#_leaps + 1] = { rats = rats, t0 = {}, lifted = 0, x = tonumber(args.x) or z:getX(), y = tonumber(args.y) or z:getY(),
            z = tonumber(args.z) or math.floor(z:getZ()), untilMs = getTimestampMs() + C.CLIP_MS.Retrieve + 400 }
        print(LOG .. "leap watch start zid=" .. tostring(z:getOnlineID()) .. " rats=" .. tostring(#rats))
    end
end

local function onAlert(args)
    local z = args.zobj or findZombie(tonumber(args.zid))
    local p = args.pobj or (args.pid and getPlayerByOnlineID(tonumber(args.pid)))
    if not z or not p or z:isDead() or not isOwner(z) then return end
    local tg = z:getTarget()
    if tg and instanceof(tg, "IsoPlayer") and not tg:isDead() then return end
    z:spotted(p, true)
    if z:getTarget() == nil then z:setTarget(p) end
    print(LOG .. "alerted by rats zid=" .. tostring(z:getOnlineID()) .. " target=" .. tostring(z:getTarget() ~= nil))
end

local function onBitten()
    local p = getPlayer()
    if p and not p:isDead() then p:playerVoiceSound("PainFromHitBlunt") end
end

function C.onServerCommand(cmd, args)
    args = args or {}
    local ok, err = true, nil
    if cmd == "Play" then ok, err = pcall(onPlay, args)
    elseif cmd == "RatDash" then ok, err = pcall(onRatDash, args)
    elseif cmd == "Alert" then ok, err = pcall(onAlert, args)
    elseif cmd == "Bitten" then ok, err = pcall(onBitten)
    end
    if not ok then print(LOG .. "ERROR command " .. tostring(cmd) .. ": " .. tostring(err)) end
end

Events.OnServerCommand.Add(function(module, command, args)
    if module == C.NET then C.onServerCommand(command, args) end
end)

Events.OnTick.Add(function()
    local now = getTimestampMs()
    if #_leaps > 0 then
        local ok, err = pcall(leapTick, now)
        if not ok then
            print(LOG .. "ERROR leap: " .. tostring(err))
            _leaps = {}
        end
    end
    dashTick(now)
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
    print(LOG .. "test menu clip only seq=" .. tostring(name) .. " started=" .. tostring(ok))
end

-- 서버에 스킬을 걸어 달라고 한다 (조건·쿨다운 무시). what = "release" | "swarm" | "clear"
local function onTestSkill(z, what, playerObj)
    print(LOG .. "test menu skill=" .. tostring(what) .. " zid=" .. tostring(z:getOnlineID()))
    if isClient() then
        sendClientCommand(playerObj, C.NET, "Test", { zid = z:getOnlineID(), what = what })
    elseif KnoxCultistServer then
        KnoxCultistServer.test(z, what, playerObj)
    end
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
        sub:addOption("Skill: Release - pray, spawn rats" .. tail, z, onTestSkill, "release", playerObj)
        sub:addOption("Skill: Rat Swarm - retrieve, dash toward me" .. tail, z, onTestSkill, "swarm", playerObj)
        sub:addOption("Remove rats, reset cooldowns" .. tail, z, onTestSkill, "clear", playerObj)
        sub:addOption("Clip only: Release" .. tail, z, onTestPlay, "release")
        sub:addOption("Clip only: Rat Swarm (retrieve + swarm)" .. tail, z, onTestPlay, "swarm")
        sub:addOption("Clip only: Retrieve only (recall rats, back to idle)" .. tail, z, onTestPlay, "recall")
        sub:addOption("Clip only: Swarm only (from idle)" .. tail, z, onTestPlay, "swarmOnly")
        sub:addOption("Clip only: Vanish (collapse + rise in place)" .. tail, z, onTestPlay, "vanish")
        sub:addOption("Clip only: Vanish 1 collapse" .. tail, z, onTestPlay, "collapse")
        sub:addOption("Clip only: Vanish 2 rise" .. tail, z, onTestPlay, "rise")
    else
        local o = sub:addOption("No cultist within " .. tostring(TEST_RANGE) .. " tiles", nil, nil)
        o.notAvailable = true
    end
end
Events.OnFillWorldObjectContextMenu.Add(onFillMenu)

return M
