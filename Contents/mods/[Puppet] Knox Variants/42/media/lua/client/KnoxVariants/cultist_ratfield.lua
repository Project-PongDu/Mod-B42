-- 컬티스트 쥐 장판 (B42, 클라 전용 화면 연출). 실제 동물 개체가 아니다.
--
-- 쥐 200마리가 든 정적 메시 하나(아이템 Base.KnoxCultistRatField)를 Render3DItem 으로 매 프레임 한 번 그린다.
-- 쥐를 움직이는 건 전용 셰이더 media/shaders/knox_ratfield_static.vert 이고, 여기서는 아이템 색 값으로 시간과 방향만 넘긴다:
--   빨강 = -T      T = 기도 반복(PrayLoop) 시작 뒤 초. 0.26~1.96초에 쥐가 한 마리씩 풀려 나선으로 퍼지고, 그 뒤 컬티스트 둘레를 돈다
--   초록 = -S      S = 랫스웜 시작 뒤 초. 0~1.5초 회수(달려와 뛰어오름), 2.03~2.70초에 손끝에서 나와 10칸 돌진. 랫스웜이 아니면 1
--   파랑 = 방향/pi  랫스웜에서 컬티스트가 보는 방향. 모델 좌표 (x, z) = 타일 (x, -y) / 1.5
-- 색 값은 엔진이 1 보다 큰 값만 자르므로(ImmutableColor) 음수로 넘긴다.
--
--   F.onPlay(z, seq, opts)  : cultist.lua M.play 가 동작 클립을 시작할 때 부른다
--        release = 쥐 풀기 / swarm = 회수 + 돌진 / recall = 회수만 하고 장판을 끈다 / swarmOnly = 코트 속 쥐를 바로 돌진시킨다
--   F.stop(z)               : 그 컬티스트의 장판을 끈다
--   우클릭 메뉴 "[KV Test] Rat field" : 컬티스트 없이 내 발밑에 장판만 띄워 본다 (디버그 모드 또는 디버그 메뉴 권한)
require "KnoxCultist"
KnoxCultistRatField = KnoxCultistRatField or {}
local F   = KnoxCultistRatField
local C   = KnoxCultist
local LOG = "[KnoxVariants][RatField] "

local ITEM_TYPE   = "Base.KnoxCultistRatField"
local SWARM_END_S = 5.2      -- 마지막 쥐가 2.70초에 나와 10칸을 달리면 약 4.4초. 그 뒤 장판을 지운다
local RECALL_END_S = 1.55    -- 회수만 할 때: 마지막 쥐가 1.47초에 코트 속으로 들어간 뒤 장판을 지운다 (2.03초부터는 돌진이라 그 전에 꺼야 한다)
local SWARM_ONLY_S0 = 1.37   -- 스웜 단독(Ground 클립, 0.65초에 손이 닿음)을 셰이더 시간(손이 닿는 때 = 2.02초)에 맞추는 값
local SWARM_ONLY_MIN = 1.48  -- 그 전까지는 쥐가 전부 코트 속이어야 한다
local MAX_LIFE_S  = 180      -- 꺼 주는 코드가 없을 때를 대비한 수명 (임시)

local _fields = {}   -- [키] = { z = 좀비 | nil, x, y, h, t0, s0, ang }
local _item = nil
local _itemFailed = false
local _warned3d = false

local function keyOf(z)
    if isClient() then return "z" .. tostring(z:getOnlineID()) end
    return z
end

local function getItem()
    if _item or _itemFailed then return _item end
    _item = instanceItem(ITEM_TYPE)
    if not _item then
        _itemFailed = true
        print(LOG .. "ERROR item not found type=" .. ITEM_TYPE)
    else
        print(LOG .. "item ready type=" .. ITEM_TYPE .. " worldStaticModel=" .. tostring(_item:getWorldStaticItem()))
    end
    return _item
end

-- 타일 방향 (dx, dy) -> 셰이더에 넘길 각 (모델 좌표는 y 가 뒤집힌다)
local function angleOf(dx, dy)
    return math.atan2(-dy, dx)
end

local function drop(k, why)
    local f = _fields[k]
    if not f then return end
    _fields[k] = nil
    print(LOG .. "field off why=" .. tostring(why) .. " zid=" .. tostring(f.zid))
end

--- 장판을 켠다. delayMs 뒤에 쥐가 풀리기 시작한다(기도 반복이 시작하는 때). delayMs 가 음수면 이미 다 풀려 도는 상태로 시작
function F.release(k, z, x, y, h, delayMs)
    _fields[k] = { z = z, zid = z and z:getOnlineID() or -1, x = x, y = y, h = h,
        t0 = getTimestampMs() + delayMs, s0 = nil, ang = 0, born = getTimestampMs() }
    print(LOG .. "field on zid=" .. tostring(_fields[k].zid) .. string.format(" x=%.2f y=%.2f z=%.2f delayMs=%d", x, y, h, delayMs))
end

--- 랫스웜: 도는 쥐를 회수했다가 (dx, dy) 방향으로 돌진시킨다. 끝나면 장판이 꺼진다
function F.swarm(k, dx, dy)
    local f = _fields[k]
    if not f then return false end
    f.s0 = getTimestampMs()
    f.ang = angleOf(dx, dy)
    print(LOG .. "swarm zid=" .. tostring(f.zid) .. string.format(" dx=%.2f dy=%.2f ang=%.2f", dx, dy, f.ang))
    return true
end

function F.stop(z)
    drop(keyOf(z), "stop")
end

function F.onPlay(z, seq, opts)
    local k = keyOf(z)
    if seq == "release" then
        F.release(k, z, z:getX(), z:getY(), z:getZ(), C.CLIP_MS.PrayStart)
    elseif seq == "swarm" or seq == "recall" or seq == "swarmOnly" then
        if not _fields[k] then
            -- 릴리즈 없이 랫스웜만 재생한 경우(시험): 이미 돌고 있던 것으로 본다
            F.release(k, z, z:getX(), z:getY(), z:getZ(), -60000)
        end
        local dx, dy = opts and tonumber(opts.dx), opts and tonumber(opts.dy)
        if not dx or not dy then
            local v = z:getForwardDirection()
            dx, dy = v:getX(), v:getY()
        end
        F.swarm(k, dx, dy)
        local f = _fields[k]
        if seq == "recall" then
            f.recall = true
        elseif seq == "swarmOnly" then
            f.s0 = f.s0 - SWARM_ONLY_S0 * 1000
            f.sMin = SWARM_ONLY_MIN
        end
        print(LOG .. "seq=" .. tostring(seq) .. " zid=" .. tostring(f.zid))
    end
end

local function render()
    local now = getTimestampMs()
    for k, f in pairs(_fields) do
        local gone = nil
        local z = f.z
        if z then
            if z:isDead() then
                gone = "cultist dead"
            elseif not z:getCurrentSquare() then
                gone = "cultist unloaded"
            else
                f.x, f.y, f.h = z:getX(), z:getY(), z:getZ()
            end
        end
        local T = (now - f.t0) / 1000
        local S = -1
        if f.s0 then
            S = (now - f.s0) / 1000
            if f.sMin and S < f.sMin then S = f.sMin end
            if f.recall and S > RECALL_END_S then
                gone = "recalled"
            elseif S > SWARM_END_S then
                gone = "swarm done"
            end
        end
        if not gone and (now - f.born) / 1000 > MAX_LIFE_S then gone = "max life" end
        if gone then
            drop(k, gone)
        else
            local item = getItem()
            local sq = getCell():getGridSquare(math.floor(f.x), math.floor(f.y), math.floor(f.h))
            if item and sq then
                if not getCore():isOption3DGroundItem() then
                    if not _warned3d then
                        _warned3d = true
                        print(LOG .. "skipped: display option '3D ground items' is off")
                    end
                else
                    item:setColorRed(-T)
                    item:setColorGreen(-S)
                    item:setColorBlue(f.ang / math.pi)
                    Render3DItem(item, sq, f.x, f.y, f.h, 0)
                    if not f.drawn then
                        f.drawn = true
                        print(LOG .. "first draw zid=" .. tostring(f.zid) .. string.format(" T=%.2f S=%.2f", T, S))
                    end
                end
            end
        end
    end
end
Events.RenderOpaqueObjectsInWorld.Add(render)

-- ───────── 시험 메뉴 ─────────

local TEST_KEY = "test"

local function onTestField(playerObj, mode)
    local x, y, h = playerObj:getX(), playerObj:getY(), playerObj:getZ()
    if mode == "orbit" then
        F.release(TEST_KEY, nil, x, y, h, -60000)
    elseif mode == "release" then
        F.release(TEST_KEY, nil, x, y, h, 0)
    elseif mode == "swarm" then
        if not _fields[TEST_KEY] then F.release(TEST_KEY, nil, x, y, h, -60000) end
        local v = playerObj:getForwardDirection()
        F.swarm(TEST_KEY, v:getX(), v:getY())
    elseif mode == "off" then
        drop(TEST_KEY, "test off")
    end
    print(LOG .. "test mode=" .. tostring(mode))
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
    local opt = context:addOption("[KV Test] Rat field", worldobjects, nil)
    local sub = ISContextMenu:getNew(context)
    context:addSubMenu(opt, sub)
    sub:addOption("At my feet: rats circling", playerObj, onTestField, "orbit")
    sub:addOption("At my feet: release (rats pour out, then circle)", playerObj, onTestField, "release")
    sub:addOption("At my feet: rat swarm (gather, then dash where I face)", playerObj, onTestField, "swarm")
    sub:addOption("Remove test field", playerObj, onTestField, "off")
end
Events.OnFillWorldObjectContextMenu.Add(onFillMenu)
