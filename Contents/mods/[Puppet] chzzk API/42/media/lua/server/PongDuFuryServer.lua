-- PongDuFuryServer.lua : 남성 브루트가 죽으면 그 자리에서 퓨리(브루트 진화형)로 일으킨다 (서버/SP)
--
-- [규칙] (기획: 프로젝트 문서 퐁듀_퓨리_브루트진화_기획_20261210)
--   · 처음 소환된 브루트(슬롯 02/07) 중 남성만 진화한다. 여성·강령술 부활 브루트(R02)는 진화하지 않는다.
--   · 퓨리는 다시 진화하지 않는다(브루트가 아니므로). 강령술로 일어난 퓨리는 R08 (PongDuMutantRisenServer).
--   · 상의 장비(PongDuMutantId.FURY_DROP)는 찢겨서 낮은 내구도로 바닥에 떨어진다. 하체·장갑·허리띠·진압봉은 그대로.
--
-- [순서]
--   IsoZombie.onKilled: DoZombieInventory -> OnZombieDead -> DoDeath(여기서 시체 생성).
--   OnZombieDead 시점엔 시체가 없으므로 위치·옷 ID 만 적어 두고, 다음 틱에 시체를 찾아 일으킨다.
--   시체 식별 = 죽을 때 modData 에 적힌 원래 옷 ID(PongDuMutantId.recordedPidOf)가 같은 브루트 시체.
--
-- [일으키기] 강령술(server.lua RiseUp)과 같은 fakeDead 경로:
--   markFakeDead -> body:reanimate() -> 같은 Lua 호출 안에서 옷 ID 를 퓨리 슬롯으로 바꾼다
--   (클라는 첫 좀비 패킷의 옷 ID 로만 입힌다). fakeDead 좀비라 서버는 시체의 실제 착용 목록을 그대로 쓰고,
--   MP 에선 PongDuRisenOutfitServer 가 그 목록을 클라에 보내 클라 외형도 같아진다(떨군 상의가 빠진 모습).

if isClient() then return end

PongDuFury = PongDuFury or {}
local F = PongDuFury
local M = PongDuMutantId

local LOG = "[PongDu][Fury] "
local FIND_RADIUS   = 1        -- 시체를 찾을 칸 반경 (죽는 순간 미끄러진 경우)
local MAX_TRIES     = 30       -- 시체를 못 찾으면 이 틱 수 뒤에 포기
local DROP_CONDITION = 0.2     -- 떨어지는 상의 내구도 비율 (찢긴 상태)
local DONE_KEY      = "PongDuFuryEvolved"

local _pending = {}

local function toSet(list)
    local s = {}
    for i = 1, #list do s[list[i]] = true end
    return s
end
local DROP_SET = toSet(M.FURY_DROP)

-- server.lua markFakeDead 와 같은 우회 (샌드박스 DisableFakeDead==3 이면 setFakeDead 가 무시된다)
local function markFakeDead(body)
    local so = getSandboxOptions()
    local opt = so:getOptionByName("ZombieLore.DisableFakeDead")
    local orig = opt and opt:getValue()
    if orig == 3 then so:set("ZombieLore.DisableFakeDead", 1) end
    body:setFakeDead(true)
    if orig == 3 then so:set("ZombieLore.DisableFakeDead", orig) end
    return body:isFakeDead()
end

Events.OnZombieDead.Add(function(z)
    if not z then return end
    local pid = z:getPersistentOutfitID()
    local slot = M.slotOfPid(pid)
    local target = slot and M.FURY_FROM[slot]
    if not target then return end
    local zid = tostring(z:getOnlineID())
    if z:isFemale() then
        print(LOG .. "brute died female, no evolve zid=" .. zid .. " slot=" .. tostring(slot))
        return
    end
    _pending[#_pending + 1] = {
        x = math.floor(z:getX()), y = math.floor(z:getY()), z = math.floor(z:getZ()),
        pid = pid, slot = slot, target = target, zid = zid, tries = 0,
    }
    print(LOG .. "male brute died zid=" .. zid .. " slot=" .. slot .. " -> " .. target
        .. " pid=" .. tostring(pid) .. " at " .. math.floor(z:getX()) .. "," .. math.floor(z:getY()) .. "," .. math.floor(z:getZ()))
end)

local function findBody(p)
    local cell = getCell()
    if not cell then return nil end
    for dy = -FIND_RADIUS, FIND_RADIUS do
        for dx = -FIND_RADIUS, FIND_RADIUS do
            local sq = cell:getGridSquare(p.x + dx, p.y + dy, p.z)
            if sq then
                local smo = sq:getStaticMovingObjects()
                for i = 0, smo:size() - 1 do
                    local o = smo:get(i)
                    if instanceof(o, "IsoDeadBody") and M.recordedPidOf(o) == p.pid
                        and not o:getModData()[DONE_KEY] then
                        return o, sq
                    end
                end
            end
        end
    end
    return nil
end

-- 상의 장비를 벗겨 낮은 내구도로 바닥에 떨군다. 반환: 떨군 개수, 이름 목록
local function dropUpper(zed, sq)
    local worn = zed:getWornItems()
    local inv = zed:getInventory()
    local items, names = {}, {}
    if worn then
        for i = 0, worn:size() - 1 do
            local it = worn:getItemByIndex(i)
            if it and DROP_SET[it:getFullType()] then items[#items + 1] = it end
        end
    end
    for _, it in ipairs(items) do
        worn:remove(it)
        if inv then inv:Remove(it) end
        local maxC = it:getConditionMax()
        if maxC and maxC > 0 then
            it:setCondition(math.max(1, math.floor(maxC * DROP_CONDITION)))
        end
        sq:AddWorldInventoryItem(it, ZombRand(100) / 100.0, ZombRand(100) / 100.0, 0)
        names[#names + 1] = it:getFullType() .. "(" .. tostring(it:getCondition()) .. ")"
    end
    return #items, names
end

local function evolve(p, body, sq)
    body:getModData()[DONE_KEY] = true
    if not markFakeDead(body) then
        print(LOG .. "WARN setFakeDead blocked zid=" .. p.zid .. " -> fury may rise naked")
    end
    local zed = body:reanimate()
    if not zed or not instanceof(zed, "IsoZombie") then
        print(LOG .. "FAILED reanimate zid=" .. p.zid .. " result=" .. tostring(zed))
        return
    end
    local variant = M.variantOf(p.pid) or M.NO_DONOR
    local newPid = M.pidForSlot(p.target, false, variant)
    if not newPid then
        print(LOG .. "FAILED no outfit index slot=" .. p.target .. " (clothing.xml PongDuMutant_" .. p.target .. " missing?)")
        return
    end
    local before = zed:getPersistentOutfitID()
    zed:setPersistentOutfitID(newPid, true)
    local n, names = dropUpper(zed, zed:getCurrentSquare() or sq)
    pcall(function() zed:onWornItemsChanged() end)
    local skin = M.applyFixedSkin(zed, "fury")
    print(LOG .. "evolved zid=" .. p.zid .. " -> newZid=" .. tostring(zed:getOnlineID())
        .. " pid " .. tostring(before) .. " -> " .. tostring(zed:getPersistentOutfitID())
        .. " kind=" .. tostring(M.kindOf(zed)) .. " donorSlot=" .. tostring(variant)
        .. " dropped=" .. n .. (n > 0 and (" [" .. table.concat(names, ",") .. "]") or "")
        .. " skin=" .. tostring(skin) .. " tries=" .. p.tries)
end

Events.OnTick.Add(function()
    if #_pending == 0 then return end
    local keep = {}
    for _, p in ipairs(_pending) do
        p.tries = p.tries + 1
        local body, sq = findBody(p)
        if body then
            local ok, err = pcall(evolve, p, body, sq)
            if not ok then print(LOG .. "ERROR evolve zid=" .. p.zid .. " err=" .. tostring(err)) end
        elseif p.tries >= MAX_TRIES then
            print(LOG .. "GAVE UP no corpse found zid=" .. p.zid .. " at " .. p.x .. "," .. p.y .. "," .. p.z)
        else
            keep[#keep + 1] = p
        end
    end
    _pending = keep
end)
