-- ═══════════════════════════════════════════════════════════════════════════
--  서버 전용 OnTick 등록 헬퍼
--
--  모드의 media/lua/server/ 는 MP 클라이언트에서도 로드된다 (41.78.19 확인 --
--  MP 클라 console.txt 에 "Loading: .../media/lua/server/server.lua" 가 찍힌다).
--  바닐라 media/lua 와 달리 모드는 client/server/shared 분리가 강제되지 않는다.
--
--  이 파일의 OnTick 핸들러는 전부 서버 전용 job/레지스트리 테이블을 다루는데,
--  클라에서는 OnClientCommand 가 발생하지 않아 그 테이블들이 영구히 비어 있다.
--  그래서 클라에서 돌면 오작동한다. 실제로 관측된 사고:
--    orphanSweepTick -> 클라의 빈 _droneJobs/_heliJobs 때문에 isTrackedVehicle()
--    이 항상 false -> 살아있는 화력지원 차량을 10초마다 permanentlyRemove().
--    클라에서 이건 removeFromWorld()+removeFromSquare() 라 로컬에서 실제로
--    사라지고, 파일럿이 "vehicle not streamed yet" 만 계속 뱉었다.
--    (로그 근거: [PongDu][Orphan] removed vid=255 직후 12ms 뒤 pilot tick 실패,
--     10초 주기로 반복)
--  (예전 staleSweep 도 같은 이유로 서버 전용이었다 -- 지금은 제거됨.)
--
--  SP 는 isClient()/isServer() 둘 다 false 이므로 not isClient() 로 걸러야
--  서버 + SP 에서만 돌고 MP 클라에서만 빠진다.
-- ═══════════════════════════════════════════════════════════════════════════
local function addServerTick(fn)
    if isClient() then return end
    Events.OnTick.Add(fn)
end

-- ── 재활용 좀비의 묵은 소유권 제거 (특수좀비 소환 씹힘 수정) ──────────────────
-- B42 MP 엔진 버그 우회. 클라가 좀비를 죽이면 서버 좀비 객체에 owner(소유 클라)가 남은 채로
-- 재활용 풀에 들어간다:
--   * NetworkZombieManager.moveZombie 는 죽은 좀비의 owner 를 realState == OnGround 일 때만 지운다
--   * IsoZombie.resetForReuse / VirtualZombieManager.createZombieOutsideWorld 는 owner 를 안 지운다
-- 그 객체로 새 좀비를 만들면 updateAuth -> moveZombie(z, 같은 연결) 이 "이미 그 클라 소유"로 보고
-- 아무것도 안 해서, 그 연결의 소유 목록(owns)에 안 들어간다 -> ZombieList 에 안 실린다 ->
-- 클라는 그 좀비를 영영 모른다. 서버 getOwnerPlayer() 는 그 클라를 가리켜서 정상처럼 보인다.
-- 재접속하면 clearTargetAuth 가 owner 를 지워서 그때 보인다.
-- (2026-10-27 멀티 실측: 사살 13 -> 다음 소환 13건 클라 미생성, 14번째부터 정상)
-- 새로 만들어진 좀비는 소유자가 없어야 정상이므로 생성 즉시 지운다. updateAuth 가 다음 틱에
-- 정상 경로(moveZombie -> owns 등록 -> ZombieList)로 다시 배정한다. 퐁듀 소환뿐 아니라 바닐라
-- 인구 스폰도 같은 경로(createRealZombieAlways -> OnZombieCreate)라 전부 적용된다.
local _ownerFixCount, _ownerFixLogAt = 0, 0
Events.OnZombieCreate.Add(function(z)
    if not isServer() or not z then return end
    if z:getOwner() == nil and z:getOwnerPlayer() == nil then return end
    local op = z:getOwnerPlayer()
    z:setOwner(nil)
    z:setOwnerPlayer(nil)
    _ownerFixCount = _ownerFixCount + 1
    local now = getTimestampMs()
    if now - _ownerFixLogAt >= 5000 then
        _ownerFixLogAt = now
        print(string.format("[PongDu][OwnerFix] cleared stale owner on new zombie obj=%s staleOwner=%s total=%d",
            tostring(z:getID()), op and tostring(op:getUsername()) or "conn", _ownerFixCount))
    end
end)

-- ── 특수좀비 정체성 ──────────────────────────────────────────────────────────
-- 특좀 종류·후원자는 좀비가 입은 전용 아웃핏과 옷 ID 변형 번호로
-- 정해진다 (Knox Variants 모드의 shared/KnoxVariantId.lua). 그 모드가 꺼져 있으면 KnoxVariantId 는 nil 이다. modData 표식·영속 레지스트리·분실 추적은 쓰지 않는다.

-- Spawn zombies at (x,y,z), with optional sprinter/sender settings.
local function spawnZombies(x, y, z, amount, useHighStats, sprint, sender)
    amount       = amount or 1
    useHighStats = useHighStats ~= false
    sprint       = sprint or false
    local spawnedIds = {}   -- 어그로 스코프용: 이번 도네가 만든 좀비 onlineID

    local highCognition = 4
    local highMemory    = 5
    local highHearing   = 4

    local origCognition = getSandboxOptions():getOptionByName("ZombieLore.Cognition"):getValue()
    local origMemory    = getSandboxOptions():getOptionByName("ZombieLore.Memory"):getValue()
    local origHearing   = getSandboxOptions():getOptionByName("ZombieLore.Hearing"):getValue()
    local lastSpawned   = nil

    for n = 0, amount - 1 do
        if useHighStats then
            getSandboxOptions():set("ZombieLore.Cognition", highCognition)
            getSandboxOptions():set("ZombieLore.Memory",    highMemory)
            getSandboxOptions():set("ZombieLore.Hearing",   highHearing)
        end
        -- 스프린터는 Knox Variants 의 스프린터 전용 아웃핏으로 소환한다 (모드가 없으면 일반 복장 뛰좀).
        if sprint and KnoxVariantId then
            lastSpawned = addZombiesInOutfit(x, y, z, 1, KnoxVariantId.outfitOf("sprinter"),
                KnoxVariantId.femaleChance("sprinter"))
        else
            lastSpawned = addZombiesInOutfit(x, y, z, 1, nil, nil)
        end
        if lastSpawned and lastSpawned:size() > 0 then
            lastSpawned:get(0):DoZombieStats()
            lastSpawned:get(0):makeInactive(true)
            lastSpawned:get(0):makeInactive(false)
        end
        if useHighStats then
            getSandboxOptions():set("ZombieLore.Cognition", origCognition)
            getSandboxOptions():set("ZombieLore.Memory",    origMemory)
            getSandboxOptions():set("ZombieLore.Hearing",   origHearing)
        end
        if lastSpawned and lastSpawned:size() > 0 then
            spawnedIds[#spawnedIds + 1] = lastSpawned:get(0):getOnlineID()
            if sprint then
                local zsp = lastSpawned:get(0)
                zsp:setWalkType("sprint4")
                -- 후원자 번호를 옷 ID 변형 번호에 넣는다 (같은 호출 안 -> 첫 패킷에 실림).
                -- 종류·이름표·부활 유지는 아웃핏이 담당하므로 modData 표식·MutantMark 는 없다.
                local idx = KnoxVariantId and KnoxVariantId.applySummoner(zsp, sender) or nil
                print("[PongDuServer] sprinter spawned zid=" .. tostring(zsp:getOnlineID())
                    .. " outfit=" .. tostring(zsp:getOutfitName()) .. " donorSlot=" .. tostring(idx))
            else
                -- "walk" 는 바닐라 walkType 이 아니다. 바닐라 걸음 노드 조건은 1~5 / slow1~3 /
                -- sprint1~5 뿐이라(AnimSets/zombie/walktoward) "walk" 면 애니메이션 없는
                -- defaultWalktoward 만 걸려 좀비가 제자리에 굳는다. B41 은 히트맨 AnimSets 의
                -- zombieWalkType=Walk 노드(ZSWalk, 비교는 equalsIgnoreCase)가 이걸 받아주고
                -- 있었고 B42 에서 히트맨 자산을 빼면서 드러났다.
                -- 엔진이 샌드박스 속도로 정한 걸음을 그대로 두고, 스프린터면 빠른 걸음
                -- (speedType 2 = "1"~"5", IsoZombie.doZombieSpeedInternal2)으로만 낮춘다.
                local zw = lastSpawned:get(0)
                local wt = tostring(zw:getWalkType() or "")
                if wt == "" or luautils.stringStarts(wt, "sprint") then
                    zw:setWalkType(tostring(ZombRand(5) + 1))
                    zw:setSpeedTypeFromWalkType()
                    print("[PongDuServer] spawnZombies walkType " .. wt .. " -> " .. tostring(zw:getWalkType()))
                end
            end
            if sender and sender ~= "" then
                lastSpawned:get(0):getModData()["_cs"] = sender .. getText("IGUI_donation_zombie_owner")
                lastSpawned:get(0):transmitModData()
            end
        end
    end
    return spawnedIds
end

-- ── 뮤턴트 소환 (mutant_spawn) ────────────────────────────────────────────────
-- 서버는 종류별 전용 아웃핏으로 소환하고 후원자 번호만 박는다. 스탯·행동(HP/스프린트/괴력/
-- 비명/밀치기/3배속 크롤)은 Knox Variants 모드의 클라이언트 적용기(OnZombieUpdate)가
-- 아웃핏으로 종류를 알아내 처리한다 (좀비 클라 권한).
local function spawnSpecialZombie(x, y, z, kind, sender)
    if not KnoxVariantId then
        print("[PongDuServer] mutant spawn skipped: Knox Variants mod is not enabled")
        return false
    end
    local zed = KnoxVariantId.spawn(x, y, z, kind, sender)
    if not zed then return false end
    zed:DoZombieStats()
    zed:makeInactive(true)
    zed:makeInactive(false)
    -- 후원자 번호를 옷 ID 변형 번호에 넣고 다시 입힌다. 소환과 같은 Lua 호출 안에서 해야
    -- 클라가 받는 첫 ZombiePacket 에 새 옷 ID 가 실린다.
    local idx = KnoxVariantId.applySummoner(zed, sender)
    if sender and sender ~= "" then
        zed:getModData()["_cs"] = sender .. getText("IGUI_donation_zombie_owner")
    end
    print("[PongDuServer] mutant spawned kind=" .. tostring(kind)
        .. " zid=" .. tostring(zed:getOnlineID())
        .. " outfit=" .. tostring(zed:getOutfitName())
        .. " female=" .. tostring(zed:isFemale())
        .. " donorSlot=" .. tostring(idx))
    return zed:getOnlineID()   -- 어그로 스코프용 (실패 경로는 위에서 false)
end

-- Handle "PongDuZombie / ZedSpawn" client command.
local function srvlog(msg)
    print("[PongDuServer] " .. os.date("%Y-%m-%d %H:%M:%S") .. " - " .. tostring(msg))
end

-- 소환 좀비 플레이어 어그로 창 브로드캐스트 (v4: zid 화이트리스트 스코프).
-- 클라 features/aggro.lua가 수신 -> 창 유지시간(dur) 동안 zeds 목록에 있는
-- 자기 소유 좀비에게만 비강제 spotted 인계(근거리) / per-zombie 사운드응답
-- 유인(원거리)을 건다. 반경 필터가 아니라 id 필터이므로 도네 효과와 무관한
-- 주변 좀비는 건드리지 않는다.
-- target이 박히면 ZombieGroupManager(랠리 무리배회)가 못 채가므로, 대량 스폰
-- 좀비가 랠리 척력 벡터를 쫓아 방사형으로 흩어지는 현상을 차단한다.
-- 좀비는 클라 권한이라 서버측 setTarget은 소유 클라 동기화에 덮인다 — 반드시
-- 이 브로드캐스트 -> 클라 적용 경로여야 한다.
-- ids=nil 허용: 강령술은 서버가 부활 좀비 zid를 모르므로(reanimate가 다음
-- 틱) 빈 창만 열고, 클라 riseup.lua가 addLocalIds()로 채운다. src로 구분.
local function broadcastAggro(player, ids, durMs, src)
    if not player then return end
    sendServerCommand("PongDuAggro", "Window", {
        ["zeds"] = ids,
        ["dur"]  = durMs,
        ["pid"]  = player:getOnlineID(),
        ["src"]  = src or "?",
    })
end

local function onClientCommand(module, command, player, data)
    if module == "PongDuZombie" and command == "ZedSpawn" then
        srvlog("ZedSpawn RECEIVED on server")
        local offsetX = ZombRand(-4, 4)
        local offsetY = ZombRand(-4, 4)
        local x       = tonumber(data["ZedX"]) + offsetX
        local y       = tonumber(data["ZedY"]) + offsetY
        local z       = tonumber(data["ZedZ"])
        local amount  = tonumber(data["amount"])
        local sprint  = tonumber(data["sprint"])
        srvlog("coords x="..tostring(x).." y="..tostring(y).." z="..tostring(z).." amount="..tostring(amount).." sprint="..tostring(sprint))
        local isSprint = nil
        if sprint == 0 then isSprint = false
        elseif sprint == 1 then isSprint = true end
        local sender = data["sender"] or ""
        local spawnedIds
        local ok, err = pcall(function()
            spawnedIds = spawnZombies(x, y, z, amount, true, isSprint, sender)
        end)
        if ok then
            srvlog("spawnZombies OK ids=" .. tostring(spawnedIds and #spawnedIds or 0))
            broadcastAggro(player, spawnedIds, 8000, "spawn")
        else srvlog("spawnZombies ERROR: " .. tostring(err)) end
    elseif module == "PongDuMutant" and command == "MutantSpawn" then
        local x    = tonumber(data["ZedX"])
        local y    = tonumber(data["ZedY"])
        local z    = tonumber(data["ZedZ"]) or 0
        local kind = tostring(data["kind"] or "roach")
        srvlog("MutantSpawn kind=" .. kind .. " x=" .. tostring(x) .. " y=" .. tostring(y))
        if x and y then
            local zid
            local ok, err = pcall(function()
                zid = spawnSpecialZombie(x, y, z, kind, data["sender"] or "")
            end)
            if ok then
                srvlog("MutantSpawn OK zid=" .. tostring(zid))
                if zid then broadcastAggro(player, { zid }, 8000, "mutant") end
            else srvlog("MutantSpawn ERROR: " .. tostring(err)) end
        end
    end
end
Events.OnClientCommand.Add(onClientCommand)

-- ── DOServer command handlers ─────────────────────────────────────────────────
DOServer = DOServer or {}
DOServer["PongDuBombard"]  = DOServer["PongDuBombard"]  or {}
DOServer["PongDuRiseUp"]   = DOServer["PongDuRiseUp"]   or {}
DOServer["PongDuDonation"] = DOServer["PongDuDonation"] or {}
DOServer["PongDuFireSupport"] = DOServer["PongDuFireSupport"] or {}
DOServer["PongDuFx"]       = DOServer["PongDuFx"]       or {}

-- ── 어드민 지정 후원효과 중계 ─────────────────────────────────────────────────
-- 클라 DonationTestMenu에서 "타인"을 우클릭해 고른 경우에만 여기로 온다
-- (대상이 본인이면 클라가 로컬에서 바로 inject하므로 서버를 안 거친다).
-- 클라의 isAdmin() 체크는 신뢰 대상이 아니므로 서버에서 권한을 다시 본다.
DOServer["PongDuDonation"]["Inject"] = function(player, data)
    if not player or not data then return end
    local from = tostring(player:getUsername())
    if not player:isAccessLevel("admin") then
        srvlog("Donation Inject DENIED: not admin (from=" .. from .. ")")
        return
    end

    local targetID  = tonumber(data["target"])
    local featureId = tostring(data["featureId"] or "")
    if not targetID or featureId == "" then
        srvlog("Donation Inject DROPPED: bad payload from=" .. from
            .. " target=" .. tostring(data["target"]) .. " feature=" .. featureId)
        return
    end

    local target = getPlayerByOnlineID(targetID)
    if not target then
        srvlog("Donation Inject DROPPED: target offline from=" .. from
            .. " onlineID=" .. tostring(targetID) .. " feature=" .. featureId)
        return
    end

    srvlog("Donation Inject from=" .. from .. " target=" .. tostring(target:getUsername())
        .. " feature=" .. featureId)
    sendServerCommand(target, "PongDuDonation", "Inject", {
        ["featureId"] = featureId,
        ["sender"]    = tostring(data["sender"] or "Admin"),
    })
end

-- ── 폭격 반경 내 차량 파괴 ────────────────────────────────────────────────────
-- setScript()로 불탄 차량 스크립트를 씌우는 방식은 바닐라에 Burnt 변형이
-- 19종밖에 없어 전 차종을 커버하지 못하므로, 파츠 단위로 처리한다.
-- 차량은 좀비와 달리 서버 권위이므로 서버에서 변경 후 transmit*()으로 전파.
local BOMBARD_DOOR_STRIP_CHANCE = 50   -- 문짝(후드/트렁크 포함)이 뜯겨나갈 확률(%)

-- 파츠 하나를 바닐라 uninstall 경로 그대로 뜯어낸다.
-- (VehicleCommands.uninstallPart / VehicleUtils.RemoveTire와 동일한 순서)
--   setInventoryItem(nil) -> uninstall.complete 콜백 -> transmitPartItem
-- setInventoryItem(nil)은 itemContainer를 건드리지 않으므로 트렁크/시트/
-- 글로브박스 내용물은 영향 없음(VehiclePart.java 134번 라인 확인).
local function stripVehiclePart(v, part)
    local item = part:getInventoryItem()
    if not item then return false end
    part:setInventoryItem(nil)
    local tbl = part:getTable("uninstall")
    if tbl and tbl.complete and VehicleUtils and VehicleUtils.callLua then
        VehicleUtils.callLua(tbl.complete, v, part, item)
    end
    v:transmitPartItem(part)
    return true
end

local function wreckVehiclesAround(cell, cx, cy, r)
    if not cell then return end
    -- B42: getVehicles() 는 Set 이라 get(int) 가 없다 (2132행 주석 참조)
    local okV, vehicles = pcall(function() return cell:getVehicles():toArray() end)
    if not okV or not vehicles then return end
    local wrecked, damaged, glass, doors = 0, 0, 0, 0
    for _, v in ipairs(vehicles) do
        if v and not v:isRemovedFromWorld() then
            local dist = math.sqrt(math.pow(v:getX() - cx, 2) + math.pow(v:getY() - cy, 2))
            if dist < r then
                for pi = 0, v:getPartCount() - 1 do
                    local part = v:getPartByIndex(pi)
                    if part then
                        local ok, err = pcall(function()
                            local window = part:getWindow()
                            local door   = part:getDoor()

                            -- 문짝(승하차문 + 후드 EngineDoor + 트렁크문 TrunkDoor)은
                            -- 확률적으로 통째로 뜯어낸다.
                            if door ~= nil and ZombRand(100) < BOMBARD_DOOR_STRIP_CHANCE then
                                if stripVehiclePart(v, part) then doors = doors + 1 end
                            end

                            -- 창문/유리는 뜯어내지 않고 "깨진 상태"로 만든다.
                            -- VehiclePart.damage()가 window 유무를 알아서 분기한다
                            -- (VehiclePart.java 832번). window 쪽으로 가면 유리 파편
                            -- 생성 + SmashWindow 사운드 + transmitPartWindow까지 처리됨
                            -- (VehicleWindow.java 79번, 서버 브랜치).
                            -- 창문이 열려 있으면 isHittable()이 false라 damage가 먹지 않으므로
                            -- 먼저 닫아준다.
                            if window ~= nil and window:isOpen() then
                                window:setOpen(false)
                                v:transmitPartWindow(part)
                            end

                            if part:getCondition() > 0 then
                                part:damage(100)
                                if window ~= nil then glass = glass + 1 end
                            end

                            -- damage()가 안 먹은 파츠(열린 창문 등)는 강제로 0.
                            if part:getCondition() > 0 then
                                part:setCondition(0)
                                v:transmitPartCondition(part)
                            end
                            damaged = damaged + 1
                        end)
                        if not ok then
                            srvlog("wreckVehicle part ERROR id=" .. tostring(part:getId()) .. " " .. tostring(err))
                        end
                    end
                end
                -- 폐차 연출: 녹 최대치 + 데미지 텍스처 갱신.
                -- setRust/transmitRust는 바닐라 Commands.setRust와 동일한 경로.
                pcall(function()
                    v:setRust(1.0)
                    v:transmitRust()
                    v:doDamageOverlay()
                end)
                wrecked = wrecked + 1
            end
        end
    end
    srvlog("wreckVehiclesAround done vehicles=" .. tostring(wrecked)
        .. " parts=" .. tostring(damaged)
        .. " glassSmashed=" .. tostring(glass)
        .. " doorsStripped=" .. tostring(doors))
end

-- ── 화력 지원 / 저격 ─────────────────────────────────────────────────────────
-- 대상 선정을 서버가 하는 이유: 킬 자체는 좀비 소유 클라가 해야 하지만
-- (B41 MP 좀비는 클라 권한), 각 클라가 독립적으로 "가까운 7마리"를 뽑으면
-- 자기 소유 좀비 기준이라 총합이 7을 훌쩍 넘는다. 폭격처럼 "반경 전체"가
-- 아니라 "정확히 N마리"가 스펙이므로 선정은 서버 권위여야 한다.
--
-- 우선순위: 특수좀비(전용 아웃핏) 먼저, 같은 등급 안에서는 가까운 순.
-- 특수좀비가 N마리에 못 미치면 나머지는 일반좀비로 채운다.
-- 저격수는 "한 곳에 자리잡고" 쏘지만, 대상은 매 발마다 다시 고른다 --
-- 플레이어가 반경 안에서 움직이면 그때그때 플레이어와 가장 가까운(특좀 우선)
-- 좀비를 노려야 하므로, 발동 시점에 N마리를 한꺼번에 스냅샷해서 순차 처리하면
-- 안 된다(그 사이 좀비가 죽거나 자리를 뜨면 허공에 쏘거나 뒤늦게 안 맞는
-- 문제가 생긴다). 대신 job을 큐에 넣고 매 iv마다 그 시점의 플레이어 좌표
-- 기준으로 재선정한다.
-- ── 화력지원 결과(사살 수) 로그 ────────────────────────────────────────────
-- 종료 시 사살 수를 서버 콘솔에 남긴다.
-- 헬기/드론의 사망은 데미지를 넣은 소유 클라만 알기 때문에 그 클라가 FsKill 로
-- 보고한 걸 센다(server.lua 하단 FsKill). 종료 직전에 나간 탄(지연 재생 dt,
-- 네트워크 왕복)의 보고가 종료 뒤에 도착하므로 FS_RESULT_GRACE_MS 만큼 집계를
-- 더 받은 뒤 찍는다. 저격은 서버가 사살을 직접 판정하므로 보고 없이 센다.
local FS_RESULT_GRACE_MS = 1500
local _fsResults = {}   -- { own, kind, kills, sendAt }

local function fsQueueResult(own, kind, kills)
    _fsResults[#_fsResults + 1] = {
        own = own, kind = kind, kills = kills or 0,
        sendAt = PongDuClock.now() + FS_RESULT_GRACE_MS,
    }
end

local _sniperJobs = {}

-- [B42 SP 브리지] Lua sendServerCommand 는 GameServer.server 일 때만 패킷을 보낸다
-- (LuaManager.sendServerCommand). SP 에선 getOnlinePlayers() 도 비어 있어 화력지원
-- 시작/사격/종료 명령이 클라에 한 번도 안 닿았다(헬기·드론·저격 전부 SP 무동작).
-- SP 는 서버·클라 Lua 가 한 VM 이므로 클라 OnServerCommand 핸들러를 직접 발화시킨다
-- (PongDuRainServer.lua toClients 와 같은 방식).
local function fsIsSP()
    return not isClient() and not isServer()
end

-- exclude: 이 플레이어에게는 보내지 않는다(발사 클라가 이미 로컬로 처리한 중계).
-- SP 는 플레이어가 하나뿐이라 exclude 가 있으면 보낼 대상이 없다.
local function fsSendAll(command, payload, exclude)
    if fsIsSP() then
        if exclude then return end
        triggerEvent("OnServerCommand", "PongDuFireSupport", command, payload)
        return
    end
    local players = getOnlinePlayers()
    if not players then return end
    for k = 0, players:size() - 1 do
        local p = players:get(k)
        if p ~= exclude then
            sendServerCommand(p, "PongDuFireSupport", command, payload)
        end
    end
end

-- 좀비 식별 키. MP 는 onlineID, SP 는 좀비 객체 자체.
-- SP 는 onlineID 가 전부 -1 이라 키로 쓰면 첫 발 뒤 모든 좀비가 "이미 쏜 좀비"가 된다.
local function fsZKey(z)
    if fsIsSP() then return z end
    return z:getOnlineID()
end

local function sniperBroadcastStart(job)
    local now = PongDuClock.now()
    fsSendAll("SniperStart", { own = job.own, remain = job.expireAt - now })
end

DOServer["PongDuFireSupport"]["Sniper"] = function(player, data)
    local dur    = (tonumber(data["dur"]) or 30) * 1000
    local r      = tonumber(data["r"])  or 30
    local iv     = tonumber(data["iv"]) or 3000
    local pierce = data["pc"] and true or false
    local pcChan = tonumber(data["pcc"]) or 50
    local kdChan = tonumber(data["kd"])  or 50
    local sender = data["sender"] or ""

    -- 중첩: 이미 저격 중인 플레이어면 남은 시간만 연장한다(헬기/드론과 동일
    -- 정책). 저격수 위치·조준 파라미터는 최초 발동 시점 그대로 유지하고,
    -- 사거리/간격/관통 설정만 최신 후원 값으로 갱신한다.
    for i = 1, #_sniperJobs do
        local job = _sniperJobs[i]
        if job.player == player then
            local now2 = PongDuClock.now()
            job.r, job.iv, job.pierce, job.pcChan, job.kdChan, job.sender =
                r, iv, pierce, pcChan, kdChan, sender
            job.expireAt = math.max(job.expireAt, now2) + dur
            sniperBroadcastStart(job)
            print(string.format(
                "[PongDu][Sniper] job EXTENDED +%dms remain=%dms sender=%s",
                dur, job.expireAt - now2, tostring(sender)))
            return
        end
    end

    -- 저격수 위치는 발동 시점 1회만 고정("한 곳에 자리잡은 저격수").
    -- r+50 타일 거리면 통상 줌에서 화면 밖이다. 
    local cx, cy = player:getX(), player:getY()
    local ang    = ZombRand(628) / 100.0
    local odist  = r + 50
    local ox     = cx + math.cos(ang) * odist
    local oy     = cy + math.sin(ang) * odist
    local oz     = player:getZ()

    local now = PongDuClock.now()
    local job = {
        player = player, own = player:getOnlineID(),
        r = r, iv = iv, sender = sender,
        ox = ox, oy = oy, oz = oz,
        pierce = pierce, pcChan = pcChan, kdChan = kdChan,
        nextAt = now, expireAt = now + dur,
        shotZids = {},   -- 이 job에서 이미 쏜 zid는 재선정 대상에서 제외
        -- 결과 집계(종료 로그용). 사살 판정은 서버가 내리므로 여기서 센다.
        -- 주 표적은 무조건 사살, 관통은 확률 통과분(ex)만 사살로 친다.
        nShot = 0, nKill = 0, nPierce = 0, nGraze = 0,
    }
    _sniperJobs[#_sniperJobs + 1] = job

    sniperBroadcastStart(job)
    print(string.format("[PongDu][Sniper] job queued dur=%dms r=%d iv=%d pierce=%s chance=%d%% knockdown=%d%% origin=%d,%d sender=%s",
        dur, r, iv, tostring(pierce), pcChan, kdChan,
        math.floor(ox), math.floor(oy), tostring(sender)))
end

-- job.player의 "현재" 좌표 기준으로 반경 내 미사살 좀비 중 최우선(특좀 > 근접) 1마리.
local function pickSniperTarget(job)
    local ok, cx, cy, cell = pcall(function()
        return job.player:getX(), job.player:getY(), job.player:getCell()
    end)
    if not ok then return nil end
    local zl = cell and cell:getZombieList()
    if not zl then return nil end

    local r2 = job.r * job.r
    local best, bd, bm = nil, nil, -1
    for i = 0, zl:size() - 1 do
        local z = zl:get(i)
        if z and not z:isDead() and not job.shotZids[fsZKey(z)] and not PongDuZombieId.IsGrappleCorpse(z) and not PongDuZombieId.IsAirborne(z) then
            local dx, dy = z:getX() - cx, z:getY() - cy
            local d2 = dx * dx + dy * dy
            if d2 <= r2 then
                local isMut = (KnoxVariantId and KnoxVariantId.kindOf(z)) and 1 or 0
                if isMut > bm or (isMut == bm and d2 < (bd or math.huge)) then
                    best, bd, bm = z, d2, isMut
                end
            end
        end
    end
    return best
end

-- 관통: 저격수(job.ox,oy) -> 주 표적(tx,ty) 선분 위의 좀비를 마릿수 제한 없이
-- 전부 훑는다. 히트맨 ZAShoot의 isPiercingBullets 경로와 같은 개념이지만,
-- 저쪽은 Bresenham으로 타일을 훑는 반면 여기선 선분-점 수직거리로 판정한다.
-- 서버는 렌더링 타일이 아니라 실수 좌표만 다루면 되고 그 편이 훨씬 싸다.
-- math.sqrt를 쓰지 않도록 전부 제곱거리로 비교한다.
--
-- 사살 확률 굴림은 반드시 서버에서 한다 -- 클라마다 굴리면 같은 탄인데도
-- 클라별로 죽는 놈이 갈린다. 죽을 놈(ex)과 맞고 살아남은 놈(gz)을 나눠 보낸다.
-- SP 는 onlineID 가 전부 -1 이라 객체 목록(exo/gzo)을 같이 돌려준다 (MP 는 빈 표).
local PIERCE_THR2 = 0.7 * 0.7   -- 선분에서 이 수직거리(제곱) 안이면 명중
local function collectPierced(job, mainKey, tx, ty)
    local ex, gz, exo, gzo = {}, {}, {}, {}
    if not job.pierce then return ex, gz, exo, gzo end

    local ok, cell = pcall(function() return job.player:getCell() end)
    if not ok then return ex, gz, exo, gzo end
    local zl = cell and cell:getZombieList()
    if not zl then return ex, gz, exo, gzo end

    local vx, vy = tx - job.ox, ty - job.oy
    local len2 = vx * vx + vy * vy
    if len2 <= 0.0001 then return ex, gz, exo, gzo end
    local sp = fsIsSP()

    for i = 0, zl:size() - 1 do
        local z = zl:get(i)
        if z and not z:isDead() and not PongDuZombieId.IsGrappleCorpse(z) and not PongDuZombieId.IsAirborne(z) then
            local zid = z:getOnlineID()
            local zk  = fsZKey(z)
            -- 주 표적과 이미 사살된 놈은 제외. 맞고 살아남은 놈은 shotZids에
            -- 넣지 않으므로 다음 탄에 다시 관통당할 수 있다(아직 살아있으니까).
            if zk ~= mainKey and not job.shotZids[zk] then
                local wx, wy = z:getX() - job.ox, z:getY() - job.oy
                local t = (wx * vx + wy * vy) / len2
                -- t 하한/상한으로 저격수 뒤쪽과 주 표적 너머를 제외한다.
                -- 즉 관통 구간은 "저격수 ~ 주 표적 사이"뿐이다.
                if t > 0.02 and t < 0.98 then
                    local px, py = job.ox + vx * t, job.oy + vy * t
                    local dx, dy = z:getX() - px, z:getY() - py
                    if (dx * dx + dy * dy) <= PIERCE_THR2 then
                        if ZombRand(100) < job.pcChan then
                            ex[#ex + 1] = zid
                            if sp then exo[#exo + 1] = z end
                            job.shotZids[zk] = true
                        else
                            gz[#gz + 1] = zid
                            if sp then gzo[#gzo + 1] = z end
                        end
                    end
                end
            end
        end
    end
    return ex, gz, exo, gzo
end

local function processSniperJobs()
    if #_sniperJobs == 0 then return end
    local now = PongDuClock.now()
    for i = #_sniperJobs, 1, -1 do
        local job = _sniperJobs[i]
        if now >= job.expireAt then
            table.remove(_sniperJobs, i)
            fsSendAll("SniperStop", { own = job.own })
            fsQueueResult(job.own, "sniper", job.nKill + job.nPierce)
            print(string.format(
                "[PongDu][Sniper] job finished own=%s shots=%d kills=%d (main=%d pierce=%d) grazed=%d",
                tostring(job.own), job.nShot, job.nKill + job.nPierce,
                job.nKill, job.nPierce, job.nGraze))
        elseif now >= job.nextAt then
            local target  = pickSniperTarget(job)
            local payload = { ox = job.ox, oy = job.oy, oz = job.oz, sender = job.sender }
            if target then
                local zid = target:getOnlineID()
                local zk  = fsZKey(target)
                job.shotZids[zk] = true
                payload.id = zid
                -- SP: 클라가 onlineID(-1)로 못 찾으므로 객체를 직접 싣는다 (triggerEvent 는
                -- 같은 VM 이라 그대로 전달된다. MP 패킷에는 싣지 않는다).
                if fsIsSP() then payload.obj = target end
                payload.x, payload.y, payload.z = target:getX(), target:getY(), target:getZ()
                local ex, gz, exo, gzo = collectPierced(job, zk, payload.x, payload.y)
                payload.ex, payload.gz, payload.kd = ex, gz, job.kdChan
                if fsIsSP() then payload.exo, payload.gzo = exo, gzo end
                job.nShot   = job.nShot + 1
                job.nKill   = job.nKill + 1
                job.nPierce = job.nPierce + #ex
                job.nGraze  = job.nGraze + #gz
                print("[PongDu][Sniper] shot zid=" .. zid
                    .. " pierced=" .. #ex .. " grazed=" .. #gz
                    .. " remain=" .. (job.expireAt - now) .. "ms")
            else
                print("[PongDu][Sniper] shot MISS: no target in radius r=" .. job.r)
            end

            fsSendAll("SniperFire", payload)

            job.nextAt = now + job.iv
        end
    end
end
addServerTick(processSniperJobs)

-- ── 화력 지원 / 헬기 ─────────────────────────────────────────────────────────
-- 가상의 헬기가 랜덤 지점 A에서 B로 duration 동안 이동하며 지나간다. 클라가
-- 그 경로 위에 바닐라 드랍섀도(IsoDeadBody.renderShadow)를 그려 실체를 표현
-- 하므로 경로 자체를 화면 밖에 숨길 이유는 없지만, 스폰/디스폰만큼은 화면
-- 밖에서 일어나야 자연스럽다.
--
-- A/B 산출: 플레이어 중심 반경 D(r+25 -- 저격 원점 기준과 통일, 화면 밖 보장)의
-- 원 위 랜덤 각도에서 A, 반대편(±30도 지터)에서 B. 지터 덕에 경로가 정확히
-- 머리 위가 아니라 근처를 스치듯 지나가기도 한다.
-- A-B 거리는 최소 2D*cos(15도) ≈ 1.93D로 "너무 가깝지 않음" 보장.
--
-- engage/clear: 반경 내 좀비가 있으면 engage(사격), 없으면 clear(정찰만).
-- 상태 전환 시에만 HeliEngage/HeliClear를 브로드캐스트하고, clear 상태에선
-- HeliFire 자체를 보내지 않는다(구버전의 "랜덤 지면 난사" 제거). 클라는
-- HeliClear 수신 시 기관총 루프를 끄고 area_clear 무전을 1회 재생, 이후
-- 좀비가 재감지되면 HeliEngage로 재개한다. 로터음/그림자/타이머는 engage
-- 여부와 무관하게 duration 내내 유지된다.
--
-- 킬 룰렛(kc%)을 서버가 굴리는 이유: 클라마다 굴리면 같은 발이 어떤 클라에선
-- 킬, 어떤 클라에선 미스라 연출(정조준 vs 산탄)이 어긋나고, 소유 클라의 roll
-- 결과를 남이 알 수 없다. 서버가 kill 플래그를 박아 브로드캐스트해야
-- 전 클라 연출과 실제 킬이 일치한다.
--
-- 대상 선정: 저격(특좀 우선/최근접)과 달리 반경 내 랜덤 -- "무차별 난사" 컨셉.
--
-- 중첩 후원: endAt만 늘리면(구 방식) 이미 지나가고 있는 경로가 그대로 느려질
-- 뿐이라 "새 지원이 왔다"는 체감이 없다. 대신 이번 발동 시점의 헬기 현재
-- 위치(보간값)를 새 시작점 A'로 잡고, 거기서 새로운 랜덤 B'로 향하는 완전히
-- 새 직선을 즉시 잇는다 -- 방향을 홱 트는 급선회 연출이 된다. dur/r/iv/kc도
-- 최신 발동값으로 갱신(사실상 항상 동일 샌박값이라 큰 의미는 없음). 락온/교전
-- 상태는 사격 클라가 들고 있으므로 급선회와 무관하게 유지된다.
local _heliJobs = {}

-- 조준/굴림/교전 히스테리시스/구역정리 무전 관련 상수는 클라(firesupport.lua
-- heliFireTick)로 옮겼다. 서버는 경로·실차량·수명과 중계만 맡는다.

-- 헬기 실차량(Base.PongDuHeli) 스폰. A 지점 청크가 서버에 로드 안 돼 있으면
-- 플레이어 쪽으로 10%씩 당기며 로드된 스퀘어를 찾는다. 스폰 후 대상 플레이어
-- 클라에 Local 물리 권한을 부여(authorizationChanged) --
-- serverUpdate가 연결별 상태 비교로 감지해 VehicleAuthorizationPacket을 자동
-- 브로드캐스트하므로 별도 전송 코드가 필요 없다. 이후 이동은 파일럿 클라의
-- firesupport.lua가 텔레포트로 수행하고 엔진 물리 스트림이 전 클라에 보간
-- 전파한다. 스폰 실패 시 클라는 경로 보간 폴백(소리/탄/타이머)으로 동작하므로
-- 후원 자체는 죽지 않는다.
-- sx0/sy0: 스폰 기준점. 생략하면 leg 시작점 A. 재스폰(HeliRespawn)은 헬기의
-- "현재 위치"를 넘겨서 비행 도중에도 경로가 튀지 않게 한다.
local function heliSpawnVehicle(job, sx0, sy0)
    local okP, px, py = pcall(function()
        return job.player:getX(), job.player:getY()
    end)
    if not okP then
        print("[PongDu][Heli] vehicle spawn FAILED: player invalid")
        return
    end
    local ox = sx0 or job.ax
    local oy = sy0 or job.ay
    local sq = nil
    for step = 0, 9 do
        local t  = step * 0.1
        local sx = math.floor(ox + (px - ox) * t)
        local sy = math.floor(oy + (py - oy) * t)
        sq = getSquare(sx, sy, 0)
        if sq then break end
    end
    if not sq then
        print("[PongDu][Heli] vehicle spawn FAILED: no loaded square near A")
        return
    end
    local ok, v = pcall(function()
        return addVehicleDebug("Base.PongDuHeli", IsoDirections.N, 0, sq)
    end)
    if not ok or not v then
        print("[PongDu][Heli] vehicle spawn FAILED err=" .. tostring(v))
        return
    end
    -- (B41 에서 있던 v:setZombiesDontAttack(true) 는 제거. BaseVehicle 에는 B41/B42 모두
    --  그 메서드가 없어(IsoGameCharacter 전용) pcall 안에서 매번 nil 호출 스택만 남겼다)
    job.vehicle = v
    job.vid     = v:getId()
    -- 권한 부여: authorizationServerCollide(short,boolean)는 Kahlua가 primitive
    -- short 인자를 변환 못해 RuntimeException이 난다(컨버터가 boxed Short만 등록).
    -- authorizationChanged(IsoGameCharacter)로 대체 -- 견인 로직이 쓰는 검증
    -- 경로이며 Local 권한이라 1초 무변동 자동회수(LocalCollide 전용) 대상도 아니다.
    local okA, errA = pcall(function()
        job.pilot = job.player:getOnlineID()
        v:authorizationChanged(job.player)
    end)
    if not okA then
        print("[PongDu][Heli] authorization grant FAILED err=" .. tostring(errA))
    end
    print(string.format("[PongDu][Heli] vehicle spawned vid=%s at %d,%d pilot=%s",
        tostring(job.vid), sq:getX(), sq:getY(), tostring(job.pilot)))
end

-- 서버 권위 제거: permanentlyRemove가 제거 패킷(8)을 전 클라에 브로드캐스트
-- 하고 VehiclesDB에서도 지운다 (월드 잔존/세이브 오염 방지).
local function heliRemoveVehicle(job, reason)
    if not job.vehicle then return end
    local ok, err = pcall(function() job.vehicle:permanentlyRemove() end)
    if ok then
        print("[PongDu][Heli] vehicle removed vid=" .. tostring(job.vid)
            .. " (" .. tostring(reason) .. ")")
    else
        print("[PongDu][Heli] vehicle remove FAILED err=" .. tostring(err))
    end
    job.vehicle, job.vid, job.pilot = nil, nil, nil
end

-- ── 소유 플레이어 텔포 감지 (헬기/드론 공용) ──────────────────────────────
--
-- [왜 필요한가]
--   실차량은 서버가 스폰만 하고 이동은 파일럿 클라의 setWorldTransform 이
--   전담한다. 플레이어가 텔포하면 실차량은 텔포 전 위치에 남고, 그 청크가
--   언로드되는 순간 VehicleManager.unregisterVehicle -> VehicleIDMap.remove 로
--   VehicleID 가 freeID 스택에 반납된다. 스택은 LIFO 라 도착지에서 스트리밍
--   되는 바닐라 차량이 방금 반납된 그 ID 를 그대로 물려받고, 클라의
--   _heliVid/_droneVid 는 안 바뀌므로 getVehicleById() 가 그 차를 반환한다
--   -- 파일럿 틱이 남의 차를 상공으로 텔레포트시키는 사고가 난다.
--   (실측: vid=255 가 Base.PongDuDrone -> Base.Van 으로 25초 만에 넘어감)
--
--   클라 쪽 getScriptName() 가드가 최종 방어선이지만, 애초에 소유자가 텔포
--   하면 job 을 유지할 이유가 없으므로 여기서 끊는다.
--
-- [왜 좌표 델타인가]
--   텔포는 teleport.lua / randomteleport.lua 양쪽에 호출점이 5개나 흩어져
--   있고 전부 클라 로컬 setX 다. 훅을 거는 대신 서버에서 좌표 불연속만
--   보면 admin 텔포나 타 모드 텔포까지 전부 잡힌다.
local FS_TELEPORT_DIST = 30   -- 1틱 이동량이 이 값(타일)을 넘으면 순간이동.
                              -- 걷기/달리기/차량 최고속 어느 쪽도 1틱에 못 넘는다.

-- ── 소유 플레이어 상실 감지 (헬기/드론 공용) ──────────────────────────────
--
-- [왜 필요한가]
--   화력지원 job 은 소유자가 죽어도 끝나지 않았다. job.player 는 시체가 된
--   IsoPlayer 를 계속 가리키고 getX() 도 예외 없이 값을 돌려주므로, 남은
--   duration 내내 시체 위에서 좀비 스캔이 돈다 -- 하필 좀비가 가장 몰린
--   지점이라 서버 부하가 최악이 되는 구간이다.
--   게다가 그렇게 지연된 HeliStop/DroneStop 은 클라가 이미 리스폰해서
--   IsoPlayer 객체가 교체된 뒤에 도착한다. 그러면 클라의 루프 사운드 정지가
--   옛 emitter 를 못 찾아 로터음/기관총음이 영구히 남는다
--   (firesupport.lua loopSoundStart 주석 참조).
--
-- [판정 근거]
--   ① isDead(): DeadPlayerPacket.parse() 가 서버에서 곧바로
--      character.setHealth(0) + setOverallBodyHealth(0) 을 수행하고
--      (DeadPlayerPacket.java:49-55), IsoGameCharacter.isDead() 는
--      Health <= 0 || BodyDamage.getHealth() <= 0 이다
--      (IsoGameCharacter.java:4504). 즉 사망 패킷 도착 즉시 true 가 된다.
--   ② 접속 목록 이탈: 리스폰/재접속은 커넥션에 새 IsoPlayer 를 붙이므로
--      옛 객체가 getPlayers() 에서 빠진다. 로그아웃/강제종료도 같이 잡힌다.
--      SP 에서는 getOnlinePlayers() 가 nil 이므로(LuaManager 확인) 이 검사는
--      건너뛴다 -- SP 는 ①만으로 충분하다.
local function fsOwnerLost(job)
    local okD, dead = pcall(function() return job.player:isDead() end)
    if not okD then return "owner invalid" end
    if dead then return "owner dead" end

    local ps = getOnlinePlayers()
    if ps and ps:size() > 0 then
        for k = 0, ps:size() - 1 do
            if ps:get(k) == job.player then return nil end
        end
        return "owner gone"
    end
    return nil
end

local function isOwnerTeleported(job, px, py)
    if not px then return false end
    local lx, ly = job.lastPx, job.lastPy
    job.lastPx, job.lastPy = px, py
    if not lx then return false end   -- 첫 틱은 기준점만 잡고 통과
    local dx, dy = px - lx, py - ly
    return (dx * dx + dy * dy) > (FS_TELEPORT_DIST * FS_TELEPORT_DIST)
end

-- ── leg(경로 구간)와 expiry(체류 시간) 분리 ────────────────────────────────
--
-- job.startAt/endAt = 현재 leg 하나의 A->B 보간 구간. 길이는 항상 job.legDur라
--   중첩 도네가 몇 번 쌓여도 헬기 비행 속도가 변하지 않는다.
-- job.expireAt      = 헬기가 실제로 떠나는 시각. 중첩 도네는 여기에만 누적된다.
--
-- 예전에는 startAt/endAt이 만료 시각과 경로 보간 파라미터를 겸했다. 그래서
-- 시간을 누적하면 같은 거리를 더 긴 시간에 걸쳐 날아 헬기가 그만큼 느려졌고,
-- 그걸 피하려고 중첩 시 시간을 누적하지 않고 리셋해버렸다(스택해도 30초 고정).
-- 두 역할을 분리하면서 누적/속도 유지 양쪽을 다 만족시킨다.

-- 새 leg 생성. (fx,fy)에서 출발해, 플레이어 기준 그 지점의 방위각에서 turn만큼
-- 돌린 방향의 반경 D 원 위 지점을 향한다. 실패(플레이어 무효) 시 false 반환.
--
-- turn 값에 따라 성격이 완전히 달라진다:
--   HELI_TURN_ROLLOVER(180도 ±30도) -- 원의 반대편으로 건너가므로 경로가 플레이어
--     머리 위/근처를 통과한다. 자연 순회용. 최초 경로와 같은 기하다.
--   HELI_TURN_REROUTE(90~150도)      -- 원 위의 현(chord)이라 플레이어와 최근접이
--     0.26D~0.71D로 벌어진다. 대신 꺾이는 게 확실히 보인다. 도네 중첩 급선회용.
-- 롤오버에 REROUTE 각을 쓰면 첫 leg 이후 헬기가 머리 위를 영영 안 지나가고
-- 외곽만 돌게 되므로 반드시 구분해서 쓸 것.
local function heliRandTurnRollover()
    return 3.1416 + (ZombRand(105) - 52) / 100.0       -- 180도 ±30도
end
local function heliRandTurnReroute()
    local turn = 1.57 + ZombRand(105) / 100.0          -- 90~150도
    if ZombRand(2) == 0 then turn = -turn end
    return turn
end

local function heliNewLeg(job, fx, fy, turn)
    local okP, pcx, pcy, pz = pcall(function()
        return job.player:getX(), job.player:getY(), job.player:getZ()
    end)
    if not okP or not pcx then return false end

    local D      = job.r + 50
    local curAng = math.atan2(fy - pcy, fx - pcx)
    local newAng = curAng + turn

    local now = PongDuClock.now()
    job.ax, job.ay = fx, fy
    job.bx, job.by = pcx + math.cos(newAng) * D, pcy + math.sin(newAng) * D
    job.oz         = pz
    job.startAt    = now
    job.endAt      = now + job.legDur
    return true
end

-- 현재 leg 위의 헬기 위치(A->B 선형 보간).
local function heliCurrentPos(job)
    local t = (PongDuClock.now() - job.startAt) / math.max(job.endAt - job.startAt, 1)
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    return job.ax + (job.bx - job.ax) * t, job.ay + (job.by - job.ay) * t
end

-- ── 사격 패킷 거리 컷 ──────────────────────────────────────────────────────
-- 화력지원 사격(HeliFire/DroneFire)은 예광탄 + 총성 "연출"이라 화면 밖
-- 플레이어에게까지 보낼 이유가 없다. 기존엔 매 발 getOnlinePlayers() 전원에게
-- 뿌렸는데, 드론 기본 iv 25ms(초당 40발) x job N개 x 접속자 N명이라 패킷이
-- N^2 로 뛰었다. 8인 서버 전원 동시 발동이면 초당 2,560 패킷.
-- (후원 이펙트 릴레이 PongDuFx/Play 는 이미 같은 방식으로 컷하고 있다 -- 여기만
--  빠져 있었던 것이고 설계 판단이 아니었다.)
--
-- 원점과 목표 중 하나라도 반경 안이면 보낸다:
--   원점(ox,oy) 기준 -- 예광탄이 화면에 걸릴 수 있는 플레이어
--   목표(tx,ty | x,y) 기준 -- 좀비 소유 클라. 킬 지시가 반드시 도달해야 하며,
--                             서버에서 죽이면 소유 클라 sync 에 덮인다(제약 1).
-- 55 타일은 드론 인식반경(기본 20) / 헬기 반경(기본 30) 보다 충분히 커서
-- 소유 클라가 잘려나갈 여지가 없다. 페이로드 키가 헬기는 x/y, 드론은 tx/ty 로
-- 다르므로 양쪽을 모두 본다.
local FS_FIRE_SEND_RADIUS = 55

-- exclude: 이 플레이어에게는 보내지 않는다(드론 -- 발사한 클라가 이미 로컬로
-- 처리했으므로 되돌려 보내면 연출/데미지가 두 번 들어간다).
local function fsBroadcastFire(command, payload, exclude)
    if fsIsSP() then
        fsSendAll(command, payload, exclude)
        return
    end
    local r2 = FS_FIRE_SEND_RADIUS * FS_FIRE_SEND_RADIUS
    local ox, oy = payload.ox, payload.oy
    local tx, ty = payload.tx or payload.x, payload.ty or payload.y
    local players = getOnlinePlayers()
    for k = 0, players:size() - 1 do
        local p = players:get(k)
        local okP, px, py = pcall(function() return p:getX(), p:getY() end)
        if okP and px and p ~= exclude then
            local dxo, dyo = px - ox, py - oy
            local near = (dxo * dxo + dyo * dyo) <= r2
            if not near and tx then
                local dxt, dyt = px - tx, py - ty
                near = (dxt * dxt + dyt * dyt) <= r2
            end
            if near then
                sendServerCommand(p, "PongDuFireSupport", command, payload)
            end
        end
    end
end

-- 클라 실차량/타이머 보간용 HeliStart 페이로드를 만들어 전 클라에 보낸다.
-- elapsed/total은 "현재 leg" 기준이라 클라가 자기 로컬 시계로 이어서 보간할 수
-- 있고, remain은 "전체 체류 시간" 기준이라 leg가 갈릴 때마다 남은시간 UI와
-- 사운드 자체 데드라인이 리셋되지 않는다.
-- vid/pilot: 파일럿 클라가 어느 차량을 몰지 식별하는 키.
local function heliBroadcastStart(job)
    local now = PongDuClock.now()
    local payload = {
        remain = job.expireAt - now,
        ax = job.ax, ay = job.ay, bx = job.bx, by = job.by, oz = job.oz,
        elapsed = now - job.startAt, total = job.endAt - job.startAt,
        vid = job.vid, pilot = job.pilot, own = job.own,
        -- 사격 파라미터. 대상 플레이어 클라가 조준/사격한다(HeliShots 주석 참조).
        r = job.r, iv = job.iv, kc = job.kc,
    }
    fsSendAll("HeliStart", payload)
end

DOServer["PongDuFireSupport"]["Heli"] = function(player, data)
    local dur = (tonumber(data["dur"]) or 30) * 1000
    local r   = tonumber(data["r"])  or 30
    local iv  = tonumber(data["iv"]) or 200
    local kc  = tonumber(data["kc"]) or 5     -- 발당 크리티컬 확률(%)
    local sender = data["sender"] or ""
    local D = r + 50

    -- 중첩: 기존 job이 있으면 체류 시간(expireAt)에 dur을 누적하고, 현재 위치
    -- A'에서 새 랜덤 B'로 즉시 급선회(leg 교체)한다. 시간은 expireAt에만 쌓이고
    -- leg 길이는 legDur 그대로라 몇 번을 겹쳐도 비행 속도는 변하지 않는다.
    for i = 1, #_heliJobs do
        local job = _heliJobs[i]
        if job.player == player then
            local now2 = PongDuClock.now()

            -- 기존 leg 보간으로 "현재 위치"를 구해 새 leg의 시작점 A'로 삼는다.
            local curX, curY = heliCurrentPos(job)

            job.r, job.iv, job.kc, job.sender = r, iv, kc, sender
            job.legDur     = dur
            -- 이미 만료 시각을 지난 job(같은 틱에 정리 예정)이면 now2 기준으로
            -- 눕혀서 과거 시각에 누적되는 걸 막는다.
            job.expireAt   = math.max(job.expireAt, now2) + dur
            heliNewLeg(job, curX, curY, heliRandTurnReroute())

            -- 실차량: 최초 스폰이 실패했었다면 이번 발동에서 재시도.
            -- 있으면 권한만 재부여(회수됐을 가능성 대비 -- 부여는 멱등이다).
            if not job.vehicle then
                heliSpawnVehicle(job)
            elseif job.pilot then
                pcall(function()
                    job.vehicle:authorizationChanged(job.player)
                end)
            end

            heliBroadcastStart(job)
            print(string.format(
                "[PongDu][Heli] job REROUTED +%dms remain=%dms A'=%d,%d B'=%d,%d sender=%s",
                dur, job.expireAt - now2, math.floor(curX), math.floor(curY),
                math.floor(job.bx), math.floor(job.by), tostring(sender)))
            return
        end
    end

    -- 경로: 플레이어 "머리 위 통과". 그림자 연출(클라 OnPostFloorLayerDraw)이
    -- 헬기의 실체를 표현하므로 시야 밖에 숨길 이유가 없다.
    -- A = 플레이어 중심 반경 D의 원 위 랜덤 각도, B = 반대편(±30도 지터).
    local cx, cy = player:getX(), player:getY()
    local ang    = ZombRand(628) / 100.0
    local jit    = (ZombRand(105) - 52) / 100.0      -- 약 ±30도 (0.52rad)
    local ang2   = ang + 3.1416 + jit
    local ax, ay = cx + math.cos(ang)  * D, cy + math.sin(ang)  * D
    local bx, by = cx + math.cos(ang2) * D, cy + math.sin(ang2) * D

    local now = PongDuClock.now()
    local job = {
        player = player, own = player:getOnlineID(),
        r = r, iv = iv, kc = kc, sender = sender,
        ax = ax, ay = ay, bx = bx, by = by, oz = player:getZ(),
        startAt = now, endAt = now + dur,
        legDur = dur, expireAt = now + dur,
        -- 집계(종료 로그용). 사격은 대상 클라가 하고 HeliShots 로 보고한 걸 센다.
        nShot = 0, nCrit = 0, nBatch = 0,
        nKill = 0,   -- 소유 클라 FsKill 보고 누적
    }
    _heliJobs[#_heliJobs + 1] = job

    heliSpawnVehicle(job)

    heliBroadcastStart(job)
    print(string.format(
        "[PongDu][Heli] job queued dur=%dms r=%d iv=%d crit=%d%% A=%d,%d B=%d,%d sender=%s",
        dur, r, iv, kc, math.floor(ax), math.floor(ay),
        math.floor(bx), math.floor(by), tostring(sender)))
end

-- ── 헬기 사격: 대상 플레이어 클라 권한 ─────────────────────────────────────
-- 드론과 같은 이유(server.lua DroneShots 주석): 서버의 좀비 정보는 혼자일 때
-- 최대 4초 늦어서, 일반탄 누적으로 죽은 좀비를 서버가 모르는 동안 락을 유지해
-- 시체에 계속 쐈다(실측: 300발 중 약 55발 낭비, 크리티컬 19발 포함).
-- 이제 대상 클라가 락온/굴림/데미지를 하고 약 100ms 마다 HeliShots 로 보고,
-- 서버는 집계 + 다른 클라에 HeliFire 중계만 한다.
local HELI_MAX_SHOTS_PER_BATCH = 20

local function heliJobOf(player)
    for i = 1, #_heliJobs do
        if _heliJobs[i].player == player then return _heliJobs[i] end
    end
    return nil
end

DOServer["PongDuFireSupport"]["HeliShots"] = function(player, data)
    local job = heliJobOf(player)
    if not job then
        print("[PongDu][Heli] HeliShots from " .. tostring(player and player:getUsername())
            .. " without active job -- dropped")
        return
    end
    local shots = data and data.shots
    local n = tonumber(data and data.n) or 0
    if not shots or n <= 0 then return end
    if n > HELI_MAX_SHOTS_PER_BATCH then
        print("[PongDu][Heli] HeliShots batch too large n=" .. tostring(n) .. " -- truncated")
        n = HELI_MAX_SHOTS_PER_BATCH
    end
    local out, m = {}, 0
    for i = 1, n do
        local sh = shots[i]
        if sh then
            m = m + 1
            out[m] = sh
            job.nShot = job.nShot + 1
            if tonumber(sh.crit) == 1 then job.nCrit = job.nCrit + 1 end
        end
    end
    if m == 0 then return end
    job.nBatch = job.nBatch + 1
    local hx, hy = heliCurrentPos(job)
    fsBroadcastFire("HeliFire", {
        own = job.own, ox = hx, oy = hy, oz = job.oz,
        x = tonumber(out[1].x) or 0, y = tonumber(out[1].y) or 0,
        shots = out, n = m,
    }, player)
end

-- 교전 상태(LMG 루프음) 중계. 발사 클라는 이미 로컬로 전환했다.
DOServer["PongDuFireSupport"]["HeliEngaged"] = function(player, data)
    local job = heliJobOf(player)
    if not job then return end
    local cmd = (tonumber(data and data.on) == 1) and "HeliEngage" or "HeliClear"
    fsSendAll(cmd, { own = job.own }, player)
end

-- ── 실차량 재스폰: 클라 요청 ───────────────────────────────────────────────
-- [왜 필요한가]
--   스폰점 A 는 플레이어에서 r+50(기본 80) 타일이다. 서버는 getSquare 로 "서버에
--   청크가 로드됐는가"만 보고 스폰하는데, 클라로 차량을 보낼지 판정하는
--   UdpConnection.RelevantTo(ReleventRange*10 박스)는 그보다 좁아서 그 거리가
--   경계에 걸린다. 그래서 차량이 클라에 아예 안 가거나 비행 중 회수되고, 그러면
--   파일럿 클라가 getVehicleById 로 못 잡아 헬기가 스폰 지점에 영영 멈춘다
--   (사운드/사격/타이머는 경로 보간 폴백이라 정상 -- 기체와 그림자만 안 보인다).
--
-- [어떻게 고치나]
--   파일럿 클라가 "차량이 없는 채로 HELI_LOST_GRACE_MS 이상 지났고, 경로상
--   현재 위치가 내 근처(HELI_RESPAWN_DIST)까지 왔다"고 판단하면 이 명령을 보낸다.
--   가까운 좌표에 다시 스폰하므로 이번엔 확실히 스트리밍된다. 비행 반경 자체는
--   건드리지 않으므로 연출은 그대로다.
--
--   heliBroadcastStart 를 다시 보내 새 vid/pilot 을 전 클라에 알린다. 페이로드가
--   현재 leg 의 elapsed/total 을 그대로 담으므로 경로/타이머 연속성은 유지되고,
--   클라 heliUpsert 가 yawSet 을 리셋해 기수 방향도 새 차량에 다시 잡힌다.
local HELI_RESPAWN_COOL_MS = 3000   -- 클라 쿨다운(4000ms)보다 짧게 -- 중복 요청 차단용

DOServer["PongDuFireSupport"]["HeliRespawn"] = function(player, data)
    local job = heliJobOf(player)
    if not job then
        print("[PongDu][Heli] respawn request ignored (no job) from "
            .. tostring(player and player:getUsername()))
        return
    end
    local now = PongDuClock.now()
    if job.respawnAt and now - job.respawnAt < HELI_RESPAWN_COOL_MS then return end
    job.respawnAt = now

    local cx, cy = heliCurrentPos(job)
    heliRemoveVehicle(job, "respawn requested by pilot")
    heliSpawnVehicle(job, cx, cy)
    if not job.vehicle then
        print("[PongDu][Heli] RESPAWN failed -- no loaded square near "
            .. math.floor(cx) .. "," .. math.floor(cy))
        return
    end
    heliBroadcastStart(job)
    print(string.format("[PongDu][Heli] vehicle RESPAWNED vid=%s at %d,%d for %s",
        tostring(job.vid), math.floor(cx), math.floor(cy),
        tostring(player:getUsername())))
end

local function processHeliJobs()
    if #_heliJobs == 0 then return end
    local now = PongDuClock.now()
    for i = #_heliJobs, 1, -1 do
        local job = _heliJobs[i]
        local okP, px, py = pcall(function()
            return job.player:getX(), job.player:getY()
        end)
        -- isOwnerTeleported는 lastPx/lastPy를 갱신하는 부수효과가 있어 매 틱
        -- 반드시 호출돼야 한다. 분기보다 먼저 평가해두는 이유다.
        local teleported = okP and isOwnerTeleported(job, px, py)
        -- 사망/리스폰/접속이탈: 텔포와 같은 취급으로 즉시 종료한다.
        local lost = fsOwnerLost(job)

        -- leg 롤오버: 헬기가 B에 도달했는데(now >= endAt) 아직 체류 시간이
        -- 남았으면, A = 기존 B로 이어서 새 leg를 만든다. 시작점이 직전 도착점과
        -- 같으므로 위치는 연속이고 방향만 꺾인다 -- 순간이동이 아니다.
        if not teleported and not lost and now < job.expireAt and now >= job.endAt then
            if heliNewLeg(job, job.bx, job.by, heliRandTurnRollover()) then
                heliBroadcastStart(job)
                print(string.format(
                    "[PongDu][Heli] leg ROLLOVER A=%d,%d B=%d,%d remain=%dms",
                    math.floor(job.ax), math.floor(job.ay),
                    math.floor(job.bx), math.floor(job.by),
                    job.expireAt - now))
            end
        end

        if teleported or lost then
            local why = teleported and "owner teleported" or lost
            heliRemoveVehicle(job, why)
            table.remove(_heliJobs, i)
            fsSendAll("HeliStop", { own = job.own })
            fsQueueResult(job.own, "heli", job.nKill)
            print(string.format("[PongDu][Heli] job aborted (%s) shots=%d crits=%d batches=%d kills(so far)=%d",
                tostring(why), job.nShot or 0, job.nCrit or 0, job.nBatch or 0, job.nKill or 0))
        elseif now >= job.expireAt then
            heliRemoveVehicle(job, "job finished")
            table.remove(_heliJobs, i)
            fsSendAll("HeliStop", { own = job.own })
            fsQueueResult(job.own, "heli", job.nKill)
            print(string.format("[PongDu][Heli] job finished shots=%d crits=%d batches=%d kills(so far)=%d",
                job.nShot or 0, job.nCrit or 0, job.nBatch or 0, job.nKill or 0))
        end
        -- 사격은 대상 플레이어 클라가 한다(HeliShots). 서버는 경로/수명만 관리.
    end
end
addServerTick(processHeliJobs)


DOServer["PongDuBombard"]["Kaboom"] = function(player, data)
    local cx = player:getX()
    local cy = player:getY()
    local e  = player:getCell()
    local r  = tonumber(data["r"]) or 80
    -- Burn walls and floors in radius.
    -- [B42] BurnWalls(explode, recursive) 2인자다(IsoGridSquare.java:6298). B41 의 1인자 호출은
    -- "expected 2 arguments" 예외로 Kaboom 전체를 끊었다. recursive=false 는 B41 처럼 칸 위
    -- 오브젝트 개별 연소(handleBurning / safelyBurnTileObjectFromSquare)를 하지 않는다.
    -- 이 구간이 예외로 끊기면 아래 차량 파괴·폭발 부상까지 통째로 안 돌므로 pcall 로 감싼다.
    local okBurn, errBurn = pcall(function()
    for floor = 0, 1 do
        for dy = -r, r do
            for dx = -r, r do
                local wx = cx + dx
                local wy = cy + dy
                local dist = math.sqrt(math.pow(wx - cx, 2) + math.pow(wy - cy, 2))
                if dist < r then
                    local sq = e:getGridSquare(wx, wy, floor)
                    if sq then
                        if floor == 0 and ZombRand(100) < 80 then sq:BurnWalls(false, false) end   -- 바닥 탈 확률: 80%
                        if ZombRand(100) < 50 and sq:isFree(false) then                     -- 바닥 잿더미 확률: 50%
                            local obj = IsoObject.new(sq, "floors_burnt_01_1", "")
                            -- transmitAddObjectToSquare가 로컬 추가(AddTileObject)와 클라 전파를
                            -- 한 번에 처리한다. AddSpecialObject를 먼저 부르면 obj가 이미 Objects에
                            -- 들어가 가드(!Objects.contains)에 걸려 전파가 스킵되므로 호출하지 않는다.
                            -- index=-1 = 리스트 끝에 append (AddTileObject에서 안전 처리).
                            sq:transmitAddObjectToSquare(obj, -1)
                        end
                    end
                end
            end
        end
    end
    end)
    if not okBurn then srvlog("Kaboom burn ERROR: " .. tostring(errBurn)) end
    -- 반경 내 차량 고철화. 샌드박스에서 끌 수 있다(기본 켜짐).
    if SandboxVars.PongDu.Bombard_VehicleDamage then
        local okv, errv = pcall(function() wreckVehiclesAround(e, cx, cy, r) end)
        if not okv then srvlog("wreckVehiclesAround ERROR: " .. tostring(errv)) end
    else
        srvlog("vehicle damage disabled by sandbox option")
    end

    -- 폭발 부상: B42 MP 는 몸 상태가 서버 권위라 서버가 반경 안 실외 접속자 전원(후원자 포함)에게
    -- 입히고 syncBodyPart 로 내려보낸다 (shared/PongDuBody.lua blastInjury). 클라는 넘어지는 연출만.
    if isServer() then
        local hurt = 0
        local all = getOnlinePlayers()
        for i = 0, all:size() - 1 do
            local p = all:get(i)
            if p and not p:isDead() then
                local d = math.sqrt(math.pow(p:getX() - cx, 2) + math.pow(p:getY() - cy, 2))
                if d < r and PongDuBody.blastInjury(p) then hurt = hurt + 1 end
            end
        end
        srvlog("Kaboom blast injury applied=" .. hurt .. " r=" .. tostring(r))
    end

    -- 좀비 킬은 서버에서 하지 않는다.
    -- B41 멀티에서 좀비는 클라이언트 권한(client-authoritative)이므로 서버사이드
    -- setHealth/becomeCorpse는 소유 클라의 동기화에 덮여 저장에 반영되지 않는다
    -- (재접속 시 일반좀비로 부활하는 원인). 대신 폭발 좌표/반경을 전 클라에
    -- 브로드캐스트하고, 각 클라가 자기 소유 좀비를 정상 킬 시퀀스로 죽인다
    -- (bombard.lua의 killZombiesAround). 도네이터 본인은 이미 로컬에서 처리했으므로 제외.
    local players = getOnlinePlayers()
    for i = 0, players:size() - 1 do
        local p = players:get(i)
        if p:getOnlineID() ~= player:getOnlineID() then
            sendServerCommand(p, "PongDuBombard", "NearbyExplosion", {x = cx, y = cy, r = r})
        end
    end
end

DOServer["PongDuBombard"]["PlayExplosion"] = function(player, data)
    local players = getOnlinePlayers()
    for i = 0, players:size() - 1 do
        local p = players:get(i)
        if p:getOnlineID() ~= player:getOnlineID() then
            sendServerCommand(p, "PongDuBombard", "PlayExplosion", {})
        end
    end
end

-- ── 후원 이펙트 릴레이 (PongDuFx/Play) ────────────────────────────────────────
-- 발동 클라가 보낸 효과음/반경 마커를 주변 접속자에게 그대로 중계한다.
-- 페이로드는 클라(utils/fx)가 만든 것을 손대지 않고 전달 — 서버는 거리컷만 한다.
--   sr = 효과음/머리위 알림 공용 반경 (수신 클라가 다시 정확히 판정)
--   mr = 마커 반경 (0이면 마커 없음)
-- 컷 반경은 둘 중 큰 쪽. 마커는 원의 가장자리가 화면에 걸리면 보여야 하므로
-- 반경에 화면 여유(FX_VIEW_MARGIN)를 더한다.
-- 발동 클라 본인은 제외한다 — 왕복 지연 없이 로컬에서 이미 재생/렌더했다.
-- (구 PongDuDonation/PlayAlert 를 대체. alert 고정이던 것을 기능별 전용
--  효과음 + 마커까지 실어보낼 수 있게 일반화한 것이다.)
local FX_VIEW_MARGIN = 60

DOServer["PongDuFx"]["Play"] = function(player, data)
    local cx = tonumber(data["x"]) or player:getX()
    local cy = tonumber(data["y"]) or player:getY()
    local sr = tonumber(data["sr"]) or 0
    local mr = tonumber(data["mr"]) or 0
    -- 가스 연출(강령술 "가스 살포" 방식)은 마커와 배타적으로 쓰는 채널이라
    -- 중계 반경 계산도 마커와 같게 잡는다. 이걸 빼먹으면 소리 없는 가스 발동이
    -- send=0 으로 잘려서 주변 접속자에게 아무것도 안 간다.
    local gr = tonumber(data["gr"]) or 0

    local send = sr
    if mr > 0 and (mr + FX_VIEW_MARGIN) > send then send = mr + FX_VIEW_MARGIN end
    if gr > 0 and (gr + FX_VIEW_MARGIN) > send then send = gr + FX_VIEW_MARGIN end
    if send <= 0 then return end
    local s2 = send * send

    local relayed = 0
    local players = getOnlinePlayers()
    for i = 0, players:size() - 1 do
        local p = players:get(i)
        if p:getOnlineID() ~= player:getOnlineID() then
            local dx = p:getX() - cx
            local dy = p:getY() - cy
            if dx * dx + dy * dy <= s2 then
                sendServerCommand(p, "PongDuFx", "Play", data)
                relayed = relayed + 1
            end
        end
    end
    print("[PongDu][Fx] relay feature=" .. tostring(data["f"])
        .. " sound=" .. tostring(data["s"]) .. " mr=" .. tostring(mr)
        .. " gr=" .. tostring(gr)
        .. " note=" .. tostring(data["nk"]) .. " r=" .. tostring(send)
        .. " targets=" .. tostring(relayed))
end

-- 시체는 B41 MP에서 서버 권한(청크 데이터 + reanimated.bin 저장, 바닐라 디버그
-- 시체제거도 /removezombies 서버 커맨드 경유)이므로 서버 한 곳에서만 처리해
-- 클라이언트별 중복 부활을 원천 차단한다. reanimateNow()는 바닐라 디버그 메뉴
-- "Reanimate (Zombie)"가 쓰는 강제 부활 API — 샌드박스 Reanimate 설정과 무관하게
-- 즉시 부활시킨다 (DebugContextMenu.OnReanimateCorpse 와 동일).

-- ── 알몸 부활 차단: 시체를 fakeDead로 마킹한 뒤 부활시킨다 ───────────────────
-- IsoDeadBody.reanimate()는 isFakeDead() 하나로 완전히 다른 두 경로를 가른다
-- (IsoDeadBody.java:1309):
--   true  -> setWasFakeDead(true). pid(옷차림 ID)를 시체에서 그대로 물려받아
--            클라가 pid만으로 옷을 결정론적으로 재구성한다. 네트워크 의존 0.
--   false -> setReanimatedPlayer(true) + createPlayerZombieDescriptor().
--            옷이 pid로 안 가고 ZombieDescriptors 라는 별도 패킷으로 push되는데,
--            좀비 sync(ZombiePacket)와 다른 채널이라 좀비가 먼저 도착하면
--            ApplyReanimatedPlayerOutfit이 로컬 슬롯에서 null을 만나 '조용히'
--            아무것도 안 하고, 그 직전에 HumanVisual은 이미 clear된 상태 +
--            m_bPersistentOutfitInit=true 라 재시도조차 안 된다 -> 영구 알몸.
-- 바닐라 죽은척 좀비가 옷이 멀쩡한 건 서버 사이드라서가 아니라 플래그를 켠 채로
-- reanimate()에 들어가기 때문. 강령술도 같은 경로를 태우면 된다.
--
-- 문제: setFakeDead(true)는 샌드박스 DisableFakeDead==3(죽은척 OFF)이면 조용히
-- 무시된다 (IsoDeadBody.java:361  if (!fakeDead || 값 != 3)).
-- 우회: 옵션을 잠깐 1로 내렸다 즉시 되돌린다.
--   · getSandboxOptions():set()은 IntegerConfigOption.value 필드 직접 쓰기일 뿐
--     네트워크 전송/이벤트/저장이 전혀 없다. 위 좀비 스폰의 Cognition/Memory/
--     Hearing 임시 변경과 동일한, 이미 검증된 패턴.
--   · 되돌려도 무해한 이유: reanimate()는 bFakeDead 필드만 직독하고 샌드박스를
--     재확인하지 않는다. 필드가 켜졌으면 옵션이 3으로 돌아가도 경로는 유지된다.
--   · 값 1로 내리는 이유: 2는 updateRotting()에서 '내가 죽인 시체'를 1% 확률로
--     자발적 죽은척으로 전환시킨다(IsoDeadBody.java:1050). 1은 그 로직이 없어
--     이 짧은 창 동안 부작용이 없다.
-- 반환값으로 실제 마킹 여부를 알린다 (실패 = 구 경로로 부활 = 알몸 가능).
local function markFakeDead(body)
    local so = getSandboxOptions()
    local opt = so:getOptionByName("ZombieLore.DisableFakeDead")
    local orig = opt and opt:getValue()
    if orig == 3 then so:set("ZombieLore.DisableFakeDead", 1) end
    body:setFakeDead(true)
    if orig == 3 then so:set("ZombieLore.DisableFakeDead", orig) end
    return body:isFakeDead()
end

-- ── 부활 대상 선별 (상한선 + 우선순위) ───────────────────────────────────────
-- 상한선(RiseUp_MaxRevive)이 0이면 기존과 동일하게 전량 부활. 0보다 크고 후보가
-- 그보다 많으면 여기서 잘라낸다. 자르는 방식은 RiseUp_Priority 를 따른다:
--   1 = 완전 무작위    : 특좀/일반 구분 없이 전체에서 무작위 추출
--   2 = 특수좀비 우선  : 특좀 후보를 먼저 채우고(특좀이 상한보다 많으면 특좀
--                        중에서 무작위), 남는 자리만 일반 시체로 채운다
-- ZombRand 사용: math.random 은 Kahlua 미등록. 셔플은 Fisher-Yates.
--
-- 왜 "먼저 전량 수집 -> 선별 -> 부활" 인가:
--   스캔 도중 즉시 부활시키면 뽑기 모집단이 확정되기 전에 소비가 시작돼서
--   좌표 순회 순서(북서쪽 우선)가 그대로 편향이 된다. 상한선이 걸리는 순간
--   "반경 북서쪽 시체만 되살아난다"가 되므로 2패스가 필수다.
local function shuffleList(t)
    for i = #t, 2, -1 do
        local j = ZombRand(i) + 1
        t[i], t[j] = t[j], t[i]
    end
end

local function selectRevivable(cands, cap, priority)
    if cap <= 0 or #cands <= cap then return cands end
    if priority == 2 then
        local specials, normals = {}, {}
        for _, c in ipairs(cands) do
            if c.kind then specials[#specials + 1] = c
            else normals[#normals + 1] = c end
        end
        shuffleList(specials)
        local out = {}
        for i = 1, #specials do
            if #out >= cap then break end
            out[#out + 1] = specials[i]
        end
        if #out < cap then
            shuffleList(normals)
            for i = 1, #normals do
                if #out >= cap then break end
                out[#out + 1] = normals[i]
            end
        end
        srvlog("RiseUp cap: " .. #cands .. " -> " .. #out
            .. " (mutant-first, specials=" .. #specials .. ")")
        return out
    end
    shuffleList(cands)
    local out = {}
    for i = 1, cap do out[#out + 1] = cands[i] end
    srvlog("RiseUp cap: " .. #cands .. " -> " .. #out .. " (random)")
    return out
end

DOServer["PongDuRiseUp"]["RiseUp"] = function(player, data)
    local cx = tonumber(data["x"]) or player:getX()
    local cy = tonumber(data["y"]) or player:getY()
    local r  = tonumber(data["r"]) or 55
    local cell = player:getCell()
    local r2 = r * r
    local raised = 0
    local marked = 0
    local cap      = SandboxVars.PongDu.RiseUp_MaxRevive
    local priority = SandboxVars.PongDu.RiseUp_Priority
    print("[PongDu][RiseUp] START x=" .. tostring(cx) .. " y=" .. tostring(cy) .. " r=" .. tostring(r)
        .. " cap=" .. tostring(cap) .. " priority=" .. tostring(priority))

    -- ── 1패스: 후보 수집 ─────────────────────────────────────────────────────
    -- 부활은 전혀 하지 않고 시체 + 좌표 + 특좀 종류만 모은다.
    -- 동물 시체는 후보에서 뺀다: IsoDeadBody.reanimate() 는 동물 시체면 reanimateAnimal() 로 빠져
    -- 같은 종류의 살아있는 동물을 새로 만든다(역병생쥐 시체 297구 -> 산 쥐 297마리).
    -- 역병생쥐(Knox Variants 컬티스트)는 건너뛰는 데서 그치지 않고 범위 안의 시체와 산 쥐를 전부 없앤다:
    -- 컬티스트가 되살아났다 다시 죽을 때마다 시체 297구가 새로 생겨 끝없이 쌓이기 때문.
    local cands = {}
    local animalsSkipped = 0
    local ratType = KnoxPlagueRat and KnoxPlagueRat.TYPE or nil
    local ratCorpses = {}
    for floor = 0, 7 do                    -- 다층 건물 내부 시체까지 포함
        for dy = -r, r do
            for dx = -r, r do
                if dx * dx + dy * dy < r2 then
                    local sq = cell:getGridSquare(cx + dx, cy + dy, floor)
                    if sq then
                        local smo = sq:getStaticMovingObjects()
                        for i = 0, smo:size() - 1 do
                            local o = smo:get(i)
                            if instanceof(o, "IsoDeadBody") and o:isAnimal() then
                                animalsSkipped = animalsSkipped + 1
                                if ratType and o:getAnimalType() == ratType then
                                    ratCorpses[#ratCorpses + 1] = { body = o, sq = sq }
                                end
                            elseif instanceof(o, "IsoDeadBody") then
                                -- 특좀 판별: 시체가 입은 아웃핏(IsoDeadBody.getOutfitName).
                                -- 시체는 옷 ID 를 보관하고 reanimate 가 그대로 좀비에 복사하므로
                                -- (IsoDeadBody.java:1985) 되살아난 좀비도 같은 특좀·같은 후원자다.
                                cands[#cands + 1] = {
                                    body   = o,
                                    sq     = sq,
                                    floor  = floor,
                                    kind   = KnoxVariantId and KnoxVariantId.kindOf(o) or nil,
                                }
                            end
                        end
                    end
                end
            end
        end
    end
    print("[PongDu][RiseUp] candidates=" .. #cands .. " animalCorpsesSkipped=" .. animalsSkipped)

    -- 역병생쥐 제거: 시체는 여기서(훑는 중에는 목록이 바뀌므로 모아 뒀다가), 산 쥐는 Knox Variants 가 지운다.
    local ratCorpsesRemoved, ratCorpsesFailed = 0, 0
    for i = 1, #ratCorpses do
        local rc = ratCorpses[i]
        local ok, err = pcall(function() rc.sq:removeCorpse(rc.body, false) end)
        if ok then
            ratCorpsesRemoved = ratCorpsesRemoved + 1
        else
            ratCorpsesFailed = ratCorpsesFailed + 1
            if ratCorpsesFailed == 1 then
                print("[PongDu][RiseUp] plague rat corpse remove ERROR " .. tostring(err))
            end
        end
    end
    local ratsRemoved = -1
    if KnoxPlagueRatServer and KnoxPlagueRatServer.purgeLive then
        local ok, res = pcall(KnoxPlagueRatServer.purgeLive, cx, cy, r, "riseup")
        if ok then
            ratsRemoved = res
        else
            print("[PongDu][RiseUp] plague rat purgeLive ERROR " .. tostring(res))
        end
    end
    print("[PongDu][RiseUp] plague rats purged corpses=" .. ratCorpsesRemoved .. " corpseFails=" .. ratCorpsesFailed
        .. " live=" .. tostring(ratsRemoved) .. " (live=-1: Knox Variants purgeLive not loaded)")

    -- ── 2패스: 선별 후 부활 ──────────────────────────────────────────────────
    local picked = selectRevivable(cands, cap, priority)
    for _, c in ipairs(picked) do
        local sq     = c.sq
        local floor  = c.floor
        local b      = c.body
        local kind   = c.kind
        print("[PongDu][RiseUp] corpse @" .. tostring(sq:getX())
            .. "," .. tostring(sq:getY())
            .. " kind=" .. tostring(kind))
        -- 좀비 시체만 마킹. 플레이어 시체는 옷이 pid가 아닌
        -- 진짜 wornItems라 pid 재구성이 불가능하므로 원래대로
        -- 디스크립터 경로(setReanimatedPlayer)를 타야 맞다.
        if b:isZombie() and not markFakeDead(b) then
            print("[PongDu][RiseUp] setFakeDead BLOCKED @"
                .. tostring(sq:getX()) .. "," .. tostring(sq:getY())
                .. " -> zombie may rise naked, check DisableFakeDead")
        end
        -- 특좀 시체: 부활 아웃핏으로 일으킨다 (KnoxVariantRisenServer.lua 머리 주석).
        -- reanimateNow(다음 갱신에 reanimate) 대신 여기서 바로 reanimate 해야 첫 좀비 패킷이 나가기 전에
        -- 옷 ID 를 바꿀 수 있다(클라는 처음 받은 옷 ID 로만 옷을 입힌다). IsoDeadBody.update 도 reanimate() 만 부른다.
        -- fakeDead 경로라 서버는 입은 옷(wornItems)을 쓰고 옷 ID 로 다시 입히지 않는다.
        if kind and KnoxVariantRisen and KnoxVariantRisen.apply then
            local recPid = KnoxVariantId.recordedPidOf and KnoxVariantId.recordedPidOf(b)
            local zed = b:reanimate()
            if zed and instanceof(zed, "IsoZombie") then
                local ok, err = pcall(KnoxVariantRisen.apply, zed, kind, recPid, sq)
                if not ok then
                    print("[PongDu][RiseUp] risen outfit error kind=" .. tostring(kind) .. " err=" .. tostring(err))
                end
            else
                print("[PongDu][RiseUp] reanimate failed @" .. tostring(sq:getX()) .. "," .. tostring(sq:getY())
                    .. " kind=" .. tostring(kind) .. " result=" .. tostring(zed))
            end
        else
            b:reanimateNow()
        end
        raised = raised + 1
        -- 특좀 능력은 클라 적용기가 부활 좀비의 아웃핏으로 다시 붙인다 (재등록·부활 마크 불필요).
        if kind then marked = marked + 1 end
    end
    srvlog("RiseUp: " .. raised .. " corpses, " .. marked .. " mutants (by outfit), around " .. cx .. "," .. cy .. " r=" .. r)
    print("[PongDu][RiseUp] DONE raised=" .. raised .. " mutants=" .. marked)
    -- ── 기상 연출 창 브로드캐스트 ────────────────────────────────────────────
    -- fakeDead 경로 부활 좀비는 isReanimatedPlayer=false라 클라를 눕히는 바닐라
    -- 게이트(ParseZombie/setBooleanVariables) 두 개를 전부 통과 못 한다.
    -- realState 관측(클라 getupScan)은 첫 패킷에 "onground"가 실려온다는 보장이
    -- 없어 타이밍 의존적 — 그래서 서버가 "이 좌표 반경에서 방금 부활이 있었다"를
    -- 직접 알리고, 클라는 이 창 안에서 처음 나타나는 좀비를 눕힌다
    -- (riseup.lua GetupWindow 수신부 참조). 순수 연출용 — 게임 상태 영향 없음.
    if raised > 0 then
        sendServerCommand("PongDuRiseUp", "GetupWindow", {
            ["x"] = cx, ["y"] = cy, ["r"] = r,
        })
        -- 부활 좀비 어그로: onground 상태에서 target을 박아도 기상 전이
        -- (reanimatetimer 기반 AnimSet 조건)와 무관하고, 일어나는 즉시 추격
        -- 시작. target 보유 좀비는 랠리 편입에서 제외돼 흩어짐도 차단된다.
        -- 창 35초 = 밀집 더미 밟힘 리셋으로 인한 최대 기상 지연(관측 27초) + 여유.
        -- zid는 서버가 모르므로(reanimate 다음 틱) 빈 창 — 각 클라 riseup.lua
        -- layDown()이 부활 좀비 식별 시 addLocalIds()로 채운다.
        broadcastAggro(player, nil, 35000, "riseup")
    end
end

-- ── 라이즈 업 후처리: 부활 예약 청소 ─────────────────────────────────────────
-- 문제: 부활시킨 시체가 다시 죽으면 새 IsoDeadBody에 reanimateTime(부활 예약
-- 시각)이 박힐 수 있다. reanimateTime은 청크 세이브에 직렬화되므로 서버 재부팅
-- 후 로드되면 예약 시각이 이미 지나 있어 시체가 또 일어난다 ("한 번 되살렸던
-- 애들만 재부팅 후 부활" 증상).
--
-- ★ 구 RiseSweep(EveryOneMinute) 삭제됨 — 애초에 엉뚱한 필드를 건드리고 있었다.
--   IsoDeadBody.reanimateTime : 진짜 '시체 부활 예약 시각'
--   IsoZombie.ReanimateTimer  : 넘어진 좀비의 '기상 카운트다운' (30~90)
--   이름만 비슷할 뿐 완전히 무관하다. IsoZombie.ReanimateTimer의 유일한 writer는
--   ZombieOnGroundState.enter():38 이고, IsoZombie:582에서 AnimSet 변수
--   "reanimatetimer"로 노출돼 0이 되면 기상 애니메이션으로 전이하는 값이다.
--   즉 구 RiseSweep은 부활 예약을 지운 적이 없고, 부활 좀비 전원의 기상 타이머를
--   0으로 밀어 '모션 없이 즉시 기립'시키는 부작용만 냈다 (로그 확증: RiseUp
--   raised=100 -> RiseSweep cleared 100).
--
-- 실제 방어는 아래 LoadGridsquare 살균기 한 곳이면 충분하다 — 그쪽은 시체의
-- reanimateTime(올바른 필드)을 0으로 밀어서 이미 세이브에 예약이 박힌 오염
-- 시체까지 소급 무효화한다.

-- ── 특좀 표식 유지 ────────────────────────────────────────────────────────────
-- 예전엔 modData 표식을 서버가 추적해(_live/_lost, 옷 ID + 거리) 청크를 나갔다 온 특좀에 되살리고
-- MutantSync 로 클라에 재통지했다. 옷 ID 의 변형 번호(1~500)가 같은 옷의 일반 좀비와 겹쳐 호드 좀비를
-- 특좀으로 둔갑시켰으므로 걷어냈다. 지금은 전용 아웃핏 자체가 표식이라 가상화·재시작을 그대로 버틴다
-- (shared/KnoxVariantId.lua). 예전 세이브 키는 KnoxVariantId.removeLegacyKeys 가 지운다.

-- ② 시체 로드 시 부활 예약 무효화. 플레이어 시체(감염 사망 -> 좀비화)는
--    바닐라의 정상 부활 경로이므로 건드리지 않는다. 좀비 시체는 바닐라에서
--    부활 예약이 걸릴 일이 없으므로 0으로 밀어도 부작용 없음.
Events.LoadGridsquare.Add(function(sq)
    local smo = sq and sq:getStaticMovingObjects()
    if not smo then return end
    for i = 0, smo:size() - 1 do
        local o = smo:get(i)
        if instanceof(o, "IsoDeadBody") and not o:isPlayer() then
            pcall(function()
                -- ★버그2 확증: 로드되는 좀비 시체가 실제로 부활 예약(reanimateTime>0)
                --   또는 fakeDead=true를 물고 있는지 정리 '전에' 찍는다. 오염된
                --   좀비 시체만 골라 로그 -> 재부팅 재부활의 직접 증거.
                local rt = -1
                pcall(function() rt = o:getReanimateTime() end)   -- 게터 없으면 -1 유지
                local fd = o:isFakeDead()
                if (rt and rt > 0) or fd then
                    print("[PongDu][LoadGrid] tainted corpse @"
                        .. tostring(sq:getX()) .. "," .. tostring(sq:getY())
                        .. " reanimateTime=" .. tostring(rt) .. " fakeDead=" .. tostring(fd)
                        .. " -> sanitizing")
                end
                o:setReanimateTime(0)
                -- reanimateTime(0)의 엔진 해석이 '비활성'인지 '즉시'인지 확실치 않아
                -- 결정적 플래그로 이중 차단: fakeDead=false면 그 시체는 '진짜 시체'가
                -- 되어 자발적 재부활 대상에서 빠진다(updateFakeDead()가 첫 줄에서
                -- isFakeDead()로 컷).
                -- 주의: 의도적 강령술은 fakeDead와 '무관'하지 않다 — RiseUp이 부활
                -- 직전에 markFakeDead()로 플래그를 다시 켜서 옷 유지 경로를 태운다.
                -- 여기서 끄는 건 '자발적 부활 차단'이고, 저기서 켜는 건 '경로 선택'
                -- 이라 목적이 다르며, 이 살균기는 청크 로드 시점에만 돌아서 RiseUp
                -- 마킹(같은 틱에 reanimateNow까지 완료)과 겹치지 않는다.
                o:setFakeDead(false)
            end)
        end
    end
end)

local function onClientCommandDOServer(module, command, player, data)
    if DOServer[module] and DOServer[module][command] then
        DOServer[module][command](player, data)
    end
end
Events.OnClientCommand.Add(onClientCommandDOServer)

-- ── Donation queue reader: REMOVED ───────────────────────────────────────────
-- Donation polling now happens CLIENT-SIDE (see DonationReceiver.lua). Each streamer's
-- client reads its own rewards.txt and applies the effect to itself, so the
-- server no longer reads donation_queue.txt or pushes Donation/Apply.
-- Zombie spawning (PongDuZombie/ZedSpawn) and DOServer handlers above stay.

-- ── Donation stats collector ─────────────────────────────────────────────────
-- Each client forwards the raw donation lines it reads (DonationStats/Record).
-- The host labels them with the sender's account name and appends to a single
-- file on the SERVER machine:  Zomboid/Lua/profits.txt
--   line format (tab-separated):  <streamer username>\t<raw rewards.txt line>
-- Aggregation (per-streamer / per-viewer totals, Excel export) is done later by
-- an external Python script that reads profits.txt.
local PROFITS_FILE = "profits.txt"

local function onDonationStats(module, command, player, data)
    if module ~= "PongDuStats" or command ~= "Record" then return end
    if not player or not data or not data.line then return end
    local streamer = player:getUsername() or "unknown"
    local w = getFileWriter(PROFITS_FILE, true, true)   -- create, append
    if w then
        w:write(streamer .. "\t" .. tostring(data.line) .. "\r\n")
        w:close()
    end
end
Events.OnClientCommand.Add(onDonationStats)



-- ═══════════════════════════════════════════════════════════════════════════
--  드론 화력지원 — server.lua 삽입 블록
--
--  배치: _sniperJobs 블록(355~501) 과 헬기 블록(535~) 사이, 또는 헬기 블록
--        바로 아래. addServerTick(processDroneJobs) 는 파일 끝쪽
--        addServerTick(processSniperJobs) 옆에 두면 된다.
--
--  헬기와의 구조 차이 (그대로 베끼면 안 되는 지점):
--   ① 헬기는 A→B 직선 1개짜리 단일 상태였지만 드론은 접근/공전/이탈 3단계다.
--      job.t0 기준 경과시간으로 단계를 나눈다 (별도 phase 필드 불필요 —
--      시간에서 유도되므로 서버/클라가 같은 결과를 보장한다).
--   ② 공전 중심이 "플레이어 현재 좌표"라 계속 움직인다. 헬기처럼 고정
--      좌표쌍을 클라에 내려보내면 안 되고, 양쪽이 매 틱 player 좌표를 직접
--      읽어야 한다. 그래서 DroneStart 페이로드에 경로 좌표가 없다.
--   ③ 락온을 유지하지 않는다. 헬기는 사살까지 target을 붙들지만 드론은
--      매 발 재선정한다(스펙 4번). job.target 캐시 자체가 없다.
--
--  타겟 선정 규칙이 저격/헬기 어느 쪽과도 다르다:
--      필터 = 드론 기준 detect 반경        정렬 = 플레이어 기준 최근접
-- ═══════════════════════════════════════════════════════════════════════════

local _droneJobs = {}

local DRONE_APPROACH_MS = 1000    -- 스폰점 → 궤도 진입까지
local DRONE_DEPART_MS   = 1000    -- 궤도 이탈 → 소멸까지
-- 공전 반경/주기. 샌드박스(Drone_OrbitRadius/Drone_OrbitPeriod)에서 뺐다 --
-- 연출 전용 값이라 서버마다 바꿀 일이 없다. 값은 기존 샌드박스 기본값 그대로.
local DRONE_ORBIT_R     = 5       -- 타일
local DRONE_PERIOD_S    = 6       -- 1회전(초)

-- 공전 위치 계산은 클라(firesupport.lua droneComputePos)에만 있다. 사격이
-- 클라 권한으로 넘어가면서 서버는 위치를 쓸 일이 없어졌다(DroneShots 주석 참조).

-- 실차량 스폰. 헬기 droneSpawn 대응물 — 청크 미로드 시 nil 을 돌려주고
-- 호출측이 좌표만으로 진행하게 둔다(연출 없이도 킬은 돌아야 하므로).
local function droneSpawnVehicle(x, y, z)
    local sq = getCell():getGridSquare(math.floor(x), math.floor(y), math.floor(z))
    if not sq then
        print("[PongDu][Drone] spawn square not loaded at "
            .. math.floor(x) .. "," .. math.floor(y) .. " — visual skipped")
        return nil
    end
    local ok, v = pcall(function()
        return addVehicleDebug("Base.PongDuDrone", IsoDirections.N, 0, sq)
    end)
    if not ok or not v then
        print("[PongDu][Drone] addVehicleDebug FAILED err=" .. tostring(v))
        return nil
    end
    return v
end

DOServer["PongDuFireSupport"]["Drone"] = function(player, data)
    local dur    = tonumber(data["dur"]) or 60     -- 공전 지속(초)
    local orbitR = DRONE_ORBIT_R                     -- 공전 반경(타일, 고정)
    local detR   = tonumber(data["dr"])  or 8      -- 인식 반경(타일)
    local iv     = tonumber(data["iv"])  or 100    -- 발사 간격(ms)
    local kc     = tonumber(data["kc"])  or 40     -- 발당 크리티컬 확률(%)
    local kd     = tonumber(data["kd"])  or 50     -- 넉다운 확률(%)
    local period = DRONE_PERIOD_S                    -- 1회전 주기(초, 고정)
    local sender = data["sender"] or ""

    -- 스폰점은 저격과 동일 로직(발동 시점 1회 고정, 화면 밖 랜덤 방위).
    -- 저격의 odist 는 server.lua:369 의 `r + 00` 을 그대로 따르지 말고
    -- 드론은 명시적으로 detR + 30 을 쓴다 — 접근 연출이 스펙이라
    -- 스폰점이 가까우면 APPROACH 단계가 사실상 사라진다.
    local cx, cy = player:getX(), player:getY()
    local ang    = ZombRand(628) / 100.0
    local odist  = detR + 30
    local sx     = cx + math.cos(ang) * odist
    local sy     = cy + math.sin(ang) * odist
    local oz     = player:getZ()

    local now = PongDuClock.now()

    -- 중첩: 같은 플레이어의 job 이 이미 있으면 새 드론을 띄우지 않고 공전
    -- 시간만 연장한다(헬기와 동일 정책). 예전에는 그냥 새 job 을 밀어 넣어서
    -- 먼저 뜬 드론이 갱신을 못 받고 그 자리에 굳어버렸다.
    for i = 1, #_droneJobs do
        local ex = _droneJobs[i]
        if ex.player == player then
            -- 파라미터는 최신 후원 기준으로 갱신하되 위상(theta0/t0)은 유지해
            -- 궤도가 튀지 않게 한다.
            ex.dr, ex.iv, ex.kc, ex.kd = detR, iv, kc, kd
            ex.orbitR   = orbitR
            ex.periodMs = period * 1000
            ex.sender   = sender
            ex.orbitMs  = ex.orbitMs + dur * 1000
            ex.endAt    = ex.endAt + dur * 1000

            -- 실차량이 최초 스폰에 실패했었다면 이번 기회에 재시도.
            if not ex.vid then
                local v2 = droneSpawnVehicle(sx, sy, oz)
                if v2 then
                    ex.vid = v2:getId()
                    pcall(function()
                        v2:authorizationChanged(player)
                    end)
                end
            end

            fsSendAll("DroneExtend",
                { addMs = dur * 1000, own = ex.own,
                  dr = detR, iv = iv, kc = kc, kd = kd })
            print(string.format(
                "[PongDu][Drone] job EXTENDED +%ds (orbit total %ds) sender=%s",
                dur, math.floor(ex.orbitMs / 1000), tostring(sender)))
            return
        end
    end

    local job = {
        player  = player,
        own     = player:getOnlineID(),
        sx = sx, sy = sy, oz = oz,
        -- 궤도 진입 각도 = 접근해온 방향. 이래야 APPROACH → ORBIT 전환에서
        -- 위치가 튀지 않는다.
        theta0  = math.atan2(sy - cy, sx - cx),
        orbitR  = orbitR,
        dr      = detR,
        iv      = iv, kc = kc, kd = kd,
        orbitMs = dur * 1000,
        periodMs = period * 1000,
        t0      = now,
        nextAt  = now + DRONE_APPROACH_MS,   -- 접근 중엔 사격하지 않는다
        endAt   = now + DRONE_APPROACH_MS + dur * 1000 + DRONE_DEPART_MS,
        sender  = sender,
        vehicle = nil,
        -- zid -> 억제 만료(ms). 동기화 공백 동안 재타겟을 막는다.
        -- 집계(종료 로그용). 사격은 클라가 하고 DroneShots 로 보고한 걸 센다.
        nShot = 0, nCrit = 0, nKd = 0, nBatch = 0,
        nKill = 0,   -- 소유 클라 FsKill 보고 누적
    }

    local v = droneSpawnVehicle(sx, sy, oz)
    if v then
        job.vehicle = v
        local vid = v:getId()
        -- 헬기와 동일: 대상 클라에 Local 물리 권한을 부여해 그 클라가
        -- 텔레포트로 비행시킨다. authorizationServerCollide(short,boolean)는
        -- Kahlua 가 primitive short 인자를 변환 못해 항상 RuntimeException 이
        -- 난다(server.lua:605 헬기 쪽 주석 참조) -- authorizationChanged 사용.
        local ok, err = pcall(function() v:authorizationChanged(player) end)
        if not ok then
            print("[PongDu][Drone] authorization grant FAILED err=" .. tostring(err))
        end
        job.vid = vid
    end

    _droneJobs[#_droneJobs + 1] = job

    -- 전 클라에 시작 통보. 경로 좌표는 보내지 않는다 — 공전 중심이
    -- 플레이어라 각 클라가 매 틱 직접 읽어야 하기 때문(헬기와 다른 지점).
    -- dr/iv/kc/kd: 조준·사격은 대상 플레이어 클라가 한다(DroneShots 주석 참조).
    local payload = {
        vid = job.vid, pilot = player:getOnlineID(), own = job.own,
        sx = sx, sy = sy, oz = oz, th0 = job.theta0,
        orbitR = orbitR, orbitMs = job.orbitMs, periodMs = job.periodMs,
        target = player:getUsername(), sender = sender,
        dr = detR, iv = iv, kc = kc, kd = kd,
    }
    fsSendAll("DroneStart", payload)

    print(string.format(
        "[PongDu][Drone] job queued dur=%ds orbitR=%d detR=%d iv=%d crit=%d%% kd=%d%% period=%ds spawn=%d,%d vid=%s sender=%s",
        dur, orbitR, detR, iv, kc, kd, period,
        math.floor(sx), math.floor(sy), tostring(job.vid), tostring(sender)))
end

-- ── 드론 사격: 대상 플레이어 클라 권한 ─────────────────────────────────────
-- [왜 서버에서 조준하지 않는가]
--   소유 클라의 좀비 패킷 주기는 서버가 정해준다(GameClient.
--   receiveZombieSimulation): 120타일 안에 다른 플레이어가 있으면 200ms,
--   없으면 4000ms. 상태 전환 시 extraUpdate() 도 큐에 넣기만 하고 같은 주기의
--   send() 에서만 나간다(IsoCell.java:4198, NetworkZombieSimulator.send).
--   혼자 플레이 중이면 서버의 좀비 위치/realState 는 최대 4초 늦고,
--   isOnFloor() 는 아예 동기화되지 않는다(NetworkZombieVariables.java:94).
--   실측(재타깃 로그): kd 후 3.5초가 지나도 서버 realState 가 kd 전 값 그대로,
--   크리티컬로 죽은 좀비가 서버엔 lunge 로 남아 1순위로 재사격.
--   "가장 가까운 위협 제압" 은 이 정보로는 불가능해서 조준/굴림을 대상
--   플레이어 클라(주변 좀비 대부분의 소유자)로 옮겼다. 서버는 수명(스폰/공전
--   시간/종료)과 중계만 맡는다.
--
-- [흐름]  대상 클라: 프레임마다 조준+굴림+로컬 적용 -> 약 100ms 마다 묶어서
--   DroneShots 전송 -> 서버: 집계 + 발사 클라를 뺀 근처 클라에 DroneFire 중계
--   -> 받은 클라: dt 만큼 지연 재생(예광탄) + 자기가 소유한 좀비면 데미지.

-- 보고 1건에 받는 최대 발수. 클라 배치 주기(100ms) x 최소 간격(10ms) = 10 에
-- 프레임 지터 여유를 둔 값. 넘는 건 잘라서 중계한다(비정상 클라 방어).
local DRONE_MAX_SHOTS_PER_BATCH = 20

local function droneJobOf(player)
    for i = 1, #_droneJobs do
        if _droneJobs[i].player == player then return _droneJobs[i] end
    end
    return nil
end

DOServer["PongDuFireSupport"]["DroneShots"] = function(player, data)
    local job = droneJobOf(player)
    if not job then
        print("[PongDu][Drone] DroneShots from " .. tostring(player and player:getUsername())
            .. " without active job -- dropped")
        return
    end
    local shots = data and data.shots
    local n = tonumber(data and data.n) or 0
    if not shots or n <= 0 then return end
    if n > DRONE_MAX_SHOTS_PER_BATCH then
        print("[PongDu][Drone] DroneShots batch too large n=" .. tostring(n) .. " -- truncated")
        n = DRONE_MAX_SHOTS_PER_BATCH
    end
    local out, m = {}, 0
    for i = 1, n do
        local sh = shots[i]
        if sh then
            m = m + 1
            out[m] = sh
            job.nShot = job.nShot + 1
            if tonumber(sh.crit) == 1 then job.nCrit = job.nCrit + 1 end
            if tonumber(sh.kd) == 1 then job.nKd = job.nKd + 1 end
        end
    end
    if m == 0 then return end
    job.nBatch = job.nBatch + 1
    local first = out[1]
    fsBroadcastFire("DroneFire", {
        own = job.own, oz = job.oz,
        ox = tonumber(data.ox) or 0, oy = tonumber(data.oy) or 0,
        tx = tonumber(first.tx) or 0, ty = tonumber(first.ty) or 0,
        shots = out, n = m,
    }, player)
end

-- 교전 상태(드론 기관총 루프음) 중계. 발사 클라는 이미 로컬로 전환했다.
DOServer["PongDuFireSupport"]["DroneEngaged"] = function(player, data)
    local job = droneJobOf(player)
    if not job then return end
    local cmd = (tonumber(data and data.on) == 1) and "DroneEngage" or "DroneClear"
    fsSendAll(cmd, { own = job.own }, player)
end

local function droneFinish(job, reason)
    if job.vid then
        local ok, v = pcall(function() return getVehicleById(job.vid) end)
        if ok and v then
            -- VehicleID 재활용 대비(isOwnerTeleported 주석 참조). 검증 없이
            -- 지우면 같은 ID 를 물려받은 남의 바닐라 차량을 영구 삭제한다.
            local okS, sn = pcall(function() return v:getScriptName() end)
            if okS and sn == "Base.PongDuDrone" then
                pcall(function() v:permanentlyRemove() end)
            else
                print("[PongDu][Drone] finish: vid " .. tostring(job.vid)
                    .. " now resolves to " .. tostring(sn) .. " -- remove skipped")
            end
        end
    end
    fsSendAll("DroneStop", { own = job.own })
    fsQueueResult(job.own, "drone", job.nKill)
    print(string.format(
        "[PongDu][Drone] job finished (%s) shots=%d crits=%d knockdowns=%d batches=%d kills(so far)=%d",
        tostring(reason), job.nShot or 0, job.nCrit or 0, job.nKd or 0, job.nBatch or 0,
        job.nKill or 0))
end

local function processDroneJobs()
    if #_droneJobs == 0 then return end
    local now = PongDuClock.now()

    for i = #_droneJobs, 1, -1 do
        local job = _droneJobs[i]

        local alive, cx, cy = pcall(function()
            return job.player:getX(), job.player:getY()
        end)
        local lost = alive and fsOwnerLost(job) or nil
        if not alive then
            droneFinish(job, "player gone")
            table.remove(_droneJobs, i)
        elseif lost then
            -- 사망/리스폰/접속이탈. 헬기와 동일한 이유로 즉시 종료한다
            -- (fsOwnerLost 주석 참조).
            droneFinish(job, lost)
            table.remove(_droneJobs, i)
        elseif isOwnerTeleported(job, cx, cy) then
            droneFinish(job, "owner teleported")
            table.remove(_droneJobs, i)
        elseif now >= job.endAt then
            droneFinish(job, "duration elapsed")
            table.remove(_droneJobs, i)
        end
        -- 사격은 대상 플레이어 클라가 한다(DroneShots). 서버는 수명만 관리.
    end
end

addServerTick(processDroneJobs)

-- 소유 클라의 사살 보고. 진행 중 job 에 먼저, 없으면 결과 대기열(유예 중)에 센다.
-- 헬기/드론 job 은 대상 플레이어당 하나라 own 으로 유일하게 찾힌다.
DOServer["PongDuFireSupport"]["FsKill"] = function(player, data)
    local own  = tonumber(data and data.own)
    local kind = data and data.kind
    if own == nil or (kind ~= "heli" and kind ~= "drone") then
        print("[PongDu][FireSupport] FsKill malformed own=" .. tostring(own) .. " kind=" .. tostring(kind))
        return
    end
    local list = (kind == "heli") and _heliJobs or _droneJobs
    for i = 1, #list do
        if list[i].own == own then
            list[i].nKill = (list[i].nKill or 0) + 1
            return
        end
    end
    for i = 1, #_fsResults do
        local r = _fsResults[i]
        if r.own == own and r.kind == kind then
            r.kills = r.kills + 1
            return
        end
    end
    print("[PongDu][FireSupport] FsKill after result sent (dropped) own=" .. tostring(own) .. " kind=" .. kind)
end

local function fsResultTick()
    if #_fsResults == 0 then return end
    local now = PongDuClock.now()
    for i = #_fsResults, 1, -1 do
        local r = _fsResults[i]
        if now >= r.sendAt then
            table.remove(_fsResults, i)
            print(string.format("[PongDu][FireSupport] result own=%s kind=%s kills=%d",
                tostring(r.own), r.kind, r.kills))
        end
    end
end
addServerTick(fsResultTick)

-- ═══════════════════════════════════════════════════════════════════════════
--  화력지원 실차량 고아(orphan) 정리
--
--  헬기/드론 job은 _heliJobs/_droneJobs 메모리 테이블로만 추적된다. 서버가
--  강제종료(또는 정상종료 포함 -- OnServerFinished 훅이 없어 둘 다 동일)로
--  꺼지면 이 테이블은 그냥 사라지지만, addVehicleDebug로 스폰한 실차량은
--  VehiclesDB에 남아 재시작 후에도 그 자리에 굳어있다. job이 없어 아무도
--  조종/제거하지 않으므로 영구 잔존한다.
--
--  해결: 주기적으로 로드된 셀의 차량을 훑어 스크립트가 PongDu 헬기/드론인데
--  현재 _heliJobs/_droneJobs 어디에도 vid가 없는(=추적 안 되는) 차량을
--  permanentlyRemove() 한다. 서버 시작 직후 첫 틱부터 즉시 1회 실행되므로
--  (아래 now-0 >= interval 조건 참고) 재시작 전 잔존물도 곧바로 정리된다.
-- ═══════════════════════════════════════════════════════════════════════════

local ORPHAN_SWEEP_INTERVAL_MS = 10000
local _lastOrphanSweep = 0

local function isTrackedVehicle(vid)
    if not vid then return false end
    for i = 1, #_heliJobs do
        if _heliJobs[i].vid == vid then return true end
    end
    for i = 1, #_droneJobs do
        if _droneJobs[i].vid == vid then return true end
    end
    return false
end

local function sweepOrphanFireSupportVehicles()
    local ok, cell = pcall(getCell)
    if not ok or not cell then return end
    -- B42: IsoCell.getVehicles() 는 Set<BaseVehicle> 이라 get(int) 가 없다.
    -- toArray() 로 자바 배열을 받으면 KahluaArrayConverter 가 1-based Lua
    -- 테이블로 바꿔주므로 ipairs 로 돌 수 있다. 사본이라 순회 중 제거해도
    -- ConcurrentModificationException 이 나지 않는다.
    local okV, vehicles = pcall(function() return cell:getVehicles():toArray() end)
    if not okV or not vehicles then return end

    for _, v in ipairs(vehicles) do
        if v then
            local okS, scriptName = pcall(function() return v:getScriptName() end)
            if okS and (scriptName == "Base.PongDuHeli" or scriptName == "Base.PongDuDrone") then
                if not isTrackedVehicle(v:getId()) then
                    local okR, err = pcall(function() v:permanentlyRemove() end)
                    if okR then
                        print("[PongDu][Orphan] removed untracked vehicle vid=" .. tostring(v:getId())
                            .. " script=" .. tostring(scriptName))
                    else
                        print("[PongDu][Orphan] remove FAILED vid=" .. tostring(v:getId())
                            .. " err=" .. tostring(err))
                    end
                end
            end
        end
    end
end

local function orphanSweepTick()
    local now = PongDuClock.now()
    if now - _lastOrphanSweep < ORPHAN_SWEEP_INTERVAL_MS then return end
    _lastOrphanSweep = now
    sweepOrphanFireSupportVehicles()
end

addServerTick(orphanSweepTick)
