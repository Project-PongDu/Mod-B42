-- 역병생쥐 클라 (B42). 규칙은 shared/KnoxPlagueRat.lua 머리 주석.
--   Scatter : 터질 때 쥐가 포물선으로 날아가는 모습. 좌표를 매 틱 직접 넣는다 (서버도 같은 식으로 옮긴다)
--   Attack  : 무는 동안 그 자리에 세우고 노린 쪽을 보게 한다 (MP. 동물 좌표는 1초쯤 간격으로만 온다)
--   Bitten  : 물린 사람의 신음
-- 맨손으로 밀치거나 밟으면 서버에 Shove 를 보낸다.
if isServer() then return end

require "KnoxClock"
require "KnoxPlagueRat"
local P = KnoxPlagueRat
local LOG = "[KnoxVariants][PlagueRat] "

local _fly = {}   -- { id, obj, x, y, dx, dy, d, z, t0 }
local _atk = {}   -- { id, dx, dy, untilMs }

local function animalOf(e)
    if e.obj then return e.obj end
    local a = getAnimal(e.id)
    if a and a:getAnimalType() == P.TYPE then return a end
    return nil
end

local function onScatter(args)
    local t = KnoxClock.now()
    local seen = 0
    for _, m in pairs(args.rats or {}) do
        local e = { id = tonumber(m.id), obj = m.obj, x = tonumber(m.x), y = tonumber(m.y), dx = tonumber(m.dx), dy = tonumber(m.dy),
            d = tonumber(m.d), z = tonumber(args.z), t0 = t }
        if animalOf(e) then seen = seen + 1 end
        _fly[#_fly + 1] = e
    end
    KnoxCultistRatField.nirvana(tonumber(args.x), tonumber(args.y), tonumber(args.z), tonumber(args.lim0), tonumber(args.lim1))   -- 같이 튀어나오는 시체 297마리
    print(LOG .. "scatter n=" .. #_fly .. " loadedHere=" .. seen)
end

local function onAttack(args)
    _atk[#_atk + 1] = { id = tonumber(args.id), dx = tonumber(args.dx), dy = tonumber(args.dy), untilMs = KnoxClock.now() + tonumber(args.ms) }
end

local function tickFly(t)
    local keep = {}
    for i = 1, #_fly do
        local e = _fly[i]
        local a = animalOf(e)
        local u, h = P.fly(t - e.t0)
        if a and not a:isDead() then
            local x, y = e.x + e.dx * e.d * u, e.y + e.dy * e.d * u
            a:setX(x)
            a:setY(y)
            a:setLastX(x)
            a:setLastY(y)
            a:setZ(e.z + h)
            a:setLastFallSpeed(0)
            a:setTargetAndCurrentDirection(e.dx, e.dy)
        end
        if u < 1 then keep[#keep + 1] = e end
    end
    _fly = keep
end

local function tickAttack(t)
    local keep = {}
    for i = 1, #_atk do
        local e = _atk[i]
        local a = animalOf(e)
        if a and not a:isDead() then
            if t < e.untilMs then
                a:getPathFindBehavior2():cancel()
                a:stopAllMovementNow()
                a:setIgnoreMovement(true)
                a:setTargetAndCurrentDirection(e.dx, e.dy)
                keep[#keep + 1] = e
            else
                a:setIgnoreMovement(false)
            end
        end
    end
    _atk = keep
end

Events.OnTick.Add(function()
    if #_fly == 0 and #_atk == 0 then return end
    local t = KnoxClock.now()
    if #_fly > 0 then tickFly(t) end
    if #_atk > 0 then tickAttack(t) end
end)

function P.onServerCommand(cmd, args)
    args = args or {}
    local ok, err = true, nil
    if cmd == "Scatter" then ok, err = pcall(onScatter, args)
    elseif cmd == "Attack" then ok, err = pcall(onAttack, args)
    elseif cmd == "Bitten" then
        local p = args.pobj or getPlayer()
        if p then p:playerVoiceSound("PainFromHitBlunt") end
    end
    if not ok then print(LOG .. "ERROR command " .. tostring(cmd) .. ": " .. tostring(err)) end
end

Events.OnServerCommand.Add(function(module, command, args)
    if module == P.NET then P.onServerCommand(command, args) end
end)

Events.OnWeaponHitXp.Add(function(owner, weapon, target, _damage, _count)
    if not owner or not weapon or not target or not instanceof(target, "IsoAnimal") then return end
    if weapon:getType() ~= "BareHands" or target:getAnimalType() ~= P.TYPE then return end
    if isClient() then
        sendClientCommand(owner, P.NET, "Shove", { id = target:getOnlineID() })
    elseif KnoxPlagueRatServer then
        KnoxPlagueRatServer.shoved(target, owner)
    end
end)
