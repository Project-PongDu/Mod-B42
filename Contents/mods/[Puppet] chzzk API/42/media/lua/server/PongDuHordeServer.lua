-- ── 호드 나이트 (horde_night) 서버 ────────────────────────────────────────────
-- 원본 "Horde Night"(WindFly) 모드의 인게임 스펙만 이식하고, 발동 트리거는
-- 날짜/시간 주기가 아니라 후원 예약으로 대체한 버전.
--
-- 예약 모델 (상태 = 정수 하나):
--   후원 1건 = 예약 1건. EveryHours에서 시각이 Horde_Hour(기본 22시)일 때
--   pending 이 남아있으면 1건 소모하고 발동한다. 이 한 줄짜리 규칙만으로
--   요구사항이 전부 성립한다:
--     * 22시 전 후원  -> 그날 22시 발동 (EveryHours가 아직 22시에 안 들어옴)
--     * 22시 지나서 후원 -> 다음날 22시 (그날 22시 진입은 이미 지나감)
--     * 중복 후원     -> 하루 1건씩 소모되어 다음날, 그 다음날로 밀린다
--   pending 은 ModData에 얹어 서버 재시작을 넘긴다.
--
-- 발동 대상: 접속자 전원. 각자 자기 주변에 독립 세션이 열린다 (원본 MP 동작과
-- 동일 — 원본은 각 클라가 자기 getPlayer()로 돌렸고, 여기선 서버가 일괄로 돈다).
--
-- [규칙 예외] 이 기능은 퐁듀의 "addSound() 금지(어그로 0 유지)" 원칙에서
-- 명시적으로 제외된다. 원본 호드 나이트의 실질 메커니즘이 스폰 마리수가 아니라
-- 유인 사운드이기 때문이다. B41 소스 기준:
--   * WorldSoundManager.addSound(6인자)는 doSend=true -> 서버 호출 시
--     GameServer.sendWorldSound 로 반경 relevant 클라 전원에 전파되고, 각 클라가
--     remote=true 로 로컬 재등록 -> 청크 SoundList 에 올라가 좀비 AI(클라 권한)가
--     반응한다. 좀비 조작과 달리 서버 -> 클라 전파가 정상 경로다.
--   * 서버 쪽에서만 ZombiePopulationManager.addWorldSound 가 돌고, radius >= 50
--     이면 오프맵 가상좀비 인구를 소리 쪽으로 이주시킨다(반경 200은 충족).
--     즉 스폰 100마리는 씨앗이고, 실제 호드 규모는 이 이주가 만든다.
-- 따라서 어그로 스코프(PongDuAggro/Window)는 쓰지 않는다. 원본대로 사운드가
-- 유일한 유인 수단이다.

-- ── 원본 기본 스펙 (샌드박스로 빼지 않고 고정) ───────────────────────────────
local HORDE_ZED_HEALTH    = 1.5    -- 원본 addZombiesInOutfit 의 health 인자
local HORDE_FEMALE_CHANCE = 50     -- 원본 femaleChance
local HORDE_SOUND_RADIUS  = 200    -- 원본 addSound radius (바닐라 최대 총성이 100)
local HORDE_SOUND_VOLUME  = 10     -- 원본 addSound volume
-- 원본은 "31틱마다 1마리"(HN_TicksBeforeNextZed=30 이 0까지 내려간 뒤 스폰),
-- 60fps 기준 실측 0.517초/마리였다. 지금은 원본 페이스를 그대로 베끼는 대신
-- "인게임 지속시간(Horde_DurationMin) 동안 Horde_Count마리를 균등 스폰"으로
-- 스펙 자체를 바꿨다. 마리당 간격은 세션 시작 시점에 1회 계산한다(계산식은
-- calcSpawnTiming 참조). 그래서 예전처럼 상수로 고정된 SPAWN_INTERVAL_MS는
-- 없다 -- DayLength 세팅에 따라 마리당 실제 ms 간격이 달라져야 하기 때문.
local PICK_TRIES          = 30     -- 원본은 101회. 전원 대상 대량 스폰이라 축소
local SPAWN_CAP_PER_TICK  = 5      -- 랙 스파이크 후 몰아치기 상한 (레인과 동일)
local SESSION_GRACE_GAME_MIN = 10  -- 세션 강제 종료 여유 (인게임 분)

-- ── 게임 시계 ────────────────────────────────────────────────────────────────
-- 스폰 페이스는 현실시간이 아니라 인게임 시간으로 잰다. getWorldAgeHours() 는
-- "월드 생성 후 경과 인게임 시간(시)"이고 게임 시계에서 직접 파생되므로,
-- DayLength 설정이든 배속 변경(FastForward 류 모드의 setMultiplier)이든
-- 자동으로 따라간다. 현실 ms 로 환산하면 getMinutesPerDay() 만 반영되고
-- 배속은 반영되지 않아, 배속을 걸어도 스폰이 빨라지지 않는 문제가 생긴다.
--
-- 단조성 확인: GameTime.java:1147 은 NightsSurvived*24 + (timeOfDay 를 7시
-- 기준으로 재배치한 값)이고, NightsSurvived 는 GameTime.java:661 에서
-- timeOfDay 가 7.0 을 넘는 순간 증가한다. 피벗이 일치하므로 역행하지 않는다.
--
-- 정밀도: 내부 계산이 float 이라 인게임 1000일(24000시)쯤이면 ULP 가 약
-- 0.003시간(10초)이 된다. 마리당 간격(기본 0.01시간)보다는 충분히 작지만,
-- 극단적으로 오래된 세이브에서는 스폰 간격이 약간 들쭉날쭉해질 수 있다.
local function gameHours()
    return getGameTime():getWorldAgeHours()
end

-- ── 지속시간 -> 마리당 간격 계산 ─────────────────────────────────────────────
-- 단위가 처음부터 인게임 시간이라 환산 자체가 없다.
local function calcSpawnTiming(durationGameMin, count)
    local totalHours    = durationGameMin / 60
    local intervalHours = totalHours / count
    return totalHours, intervalHours
end

local MD_KEY = "PongDuHordeNight"

local _sessions = {}

local function hlog(msg)
    print("[PongDuHorde] " .. tostring(msg))
end

-- MP 클라이언트에서도 media/lua/server/ 는 로드된다. 서버 권위 로직 전부를
-- 이 가드로 막는다 (isClient() == false 인 싱글플레이는 통과시킨다).
local function isAuthority()
    return not isClient()
end

-- ── 예약 카운터 (ModData 영속) ───────────────────────────────────────────────
local function getPending()
    local reg = ModData.getOrCreate(MD_KEY)
    return tonumber(reg["pending"]) or 0
end

local function setPending(n)
    local reg = ModData.getOrCreate(MD_KEY)
    reg["pending"] = n
    ModData.transmit(MD_KEY)
end

-- ── 위험도 게이지 (ModData 영속) ─────────────────────────────────────────────
-- horde_danger 후원이 쌓는 서버 공용 수치(%). 예약 카운터(pending)와 같은
-- 레지스트리에 얹어 서버 재시작을 넘긴다. 100 이상이 되면 HordeDanger_FireMode 에
-- 따라 그 자리에서 발동하거나(1) 예약 카운터에 1건을 얹고(2), 게이지는 0 으로
-- 되돌린다. 100 을 넘긴 초과분은 이월하지 않고 버린다(98 + 5 -> 발동 후 0).
local function getDanger()
    local reg = ModData.getOrCreate(MD_KEY)
    return tonumber(reg["danger"]) or 0
end

local function setDanger(n)
    local reg = ModData.getOrCreate(MD_KEY)
    reg["danger"] = n
    ModData.transmit(MD_KEY)
end

-- 열려있는 세션 중 가장 늦게 끝나는 것의 잔여 ms. 전원이 동시에 시작하므로
-- 사실상 값이 하나뿐이지만, 중간 접속자가 Sync를 던졌을 때 툴팁에 쓸 기준값이
-- 필요해 최대값으로 통일한다.
-- 남은 스폰 시간(인게임 분). 클라 툴팁 "종료까지" 기준값.
local function sessionRemainGameMin()
    local now  = gameHours()
    local best = 0
    for i = 1, #_sessions do
        local s = _sessions[i]
        local r = ((s.startHours + s.total * s.intervalHours) - now) * 60
        if r > best then best = r end
    end
    return best
end

-- 클라 인디케이터 동기화. active 는 "지금 스폰이 돌고 있는가".
local function broadcastState(active)
    sendServerCommand("PongDuHorde", "State", {
        ["pending"] = getPending(),
        ["danger"]  = getDanger(),
        ["active"]  = active and 1 or 0,
        ["remainMin"] = sessionRemainGameMin(),  -- 호버 툴팁 "종료까지" 계산용 (인게임 분)
    })
end

local function anySessionAlive()
    return #_sessions > 0
end

-- ── 스폰 지점 선정 (원본 기하 유지) ──────────────────────────────────────────
-- 원본은 원형이 아니라 정사각 링 밴드다:
--   두 축 중 하나를 랜덤으로 "먼 축"으로 잡아 dist-10 ~ dist-1 오프셋(부호 랜덤),
--   나머지 축은 -dist ~ dist-1 균등.
-- dist=75 기준 실거리 65 ~ 약 105타일 (코너 방향이 더 멀다).
-- 유효성은 원본 그대로: 스퀘어 존재 + isSafeToSpawn + isOutside + 세이프하우스 아님.
--   isSafeToSpawn 은 IsoGridSquare.java:954 기준 n/s/e/w 이웃 링크로 depth 5
--   플러드필해서 도달 스퀘어가 8개 초과인지 본다 -> 벽으로 막힌 좁은 구석에
--   좀비가 갇히는 것을 걸러준다.
local function pickHordeSpot(cell, px, py, dist)
    for _ = 1, PICK_TRIES do
        local ox, oy
        if ZombRand(2) == 0 then
            ox = ZombRand(10) - 10 + dist
            oy = ZombRand(dist * 2) - dist
            if ZombRand(2) == 0 then ox = -ox end
        else
            oy = ZombRand(10) - 10 + dist
            ox = ZombRand(dist * 2) - dist
            if ZombRand(2) == 0 then oy = -oy end
        end
        local x  = px + ox
        local y  = py + oy
        local sq = cell:getGridSquare(x, y, 0)
        if sq then
            if sq:isSafeToSpawn() and sq:isOutside()
                and SafeHouse.getSafeHouse(sq) == nil then
                return x, y
            end
        end
    end
    return nil
end

-- ── 1마리 스폰 + 유인 사운드 ─────────────────────────────────────────────────
-- 아웃핏은 outfit=nil 로 넘긴다. addZombiesInOutfit 내부에서
-- bDressInRandomOutfit=true 로 떨어져 엔진 랜덤 아웃핏이 되며, 원본이 들고
-- 있던 139종 하드코딩 테이블과 결과가 같다.
-- 후원자 이름표(_cs)는 붙이지 않는다 -- 인당 100마리 x 접속자 수라 화면이 덮인다.
local function spawnHordeZombie(s)
    local cell = getCell()
    if not cell then return false end
    local sq = s.player:getCurrentSquare()
    if not sq then return false end
    local px, py, pz = sq:getX(), sq:getY(), sq:getZ()

    local x, y = pickHordeSpot(cell, px, py, s.dist)
    if not x then
        s.missed = s.missed + 1
        return false
    end

    -- B42(42.22.2)에는 11인자 형태가 없다. B41 의 (crawler, fallOnFront, fakeDead,
    -- knockedDown, health) 사이에 isInvulnerable, isSitting 이 들어가 13인자가 됐다
    -- (LuaManager.addZombiesInOutfit). 11인자로 부르면 "No implementation found" 로
    -- 스폰이 전부 실패한다.
    local zeds = addZombiesInOutfit(x, y, 0, 1, nil, HORDE_FEMALE_CHANCE,
        false, false, false, false, false, false, HORDE_ZED_HEALTH)
    if not zeds or zeds:size() == 0 then return false end
    zeds:get(0):DoZombieStats()   -- 체력은 건드리지 않는다(강도/기억/시야만 설정)

    -- 원본과 동일하게 "스폰 1마리당 사운드 1회", 원점은 스폰 지점이 아니라
    -- 플레이어 위치다. 그래서 신규 좀비뿐 아니라 반경 내 기존 좀비까지 끌려온다.
    getWorldSoundManager():addSound(s.player, px, py, pz,
        HORDE_SOUND_RADIUS, HORDE_SOUND_VOLUME)
    return true
end

-- ── 발동 ─────────────────────────────────────────────────────────────────────
local function playerList()
    if isServer() then return getOnlinePlayers() end
    return IsoPlayer.getPlayers()
end

-- 이 플레이어의 진행 중 세션. 객체가 같거나 접속 이름이 같으면 같은 플레이어로 본다.
local function findSession(p)
    local name = p:getUsername()
    for i = 1, #_sessions do
        local s = _sessions[i]
        if s.player == p then return s end
        local ok, sname = pcall(function() return s.player:getUsername() end)
        if ok and sname == name then return s end
    end
    return nil
end

local function startHordeNight()
    local cnt    = SandboxVars.PongDu.Horde_Count
    local dist   = SandboxVars.PongDu.Horde_Distance
    local durMin = SandboxVars.PongDu.Horde_DurationMin
    local totalHours, intervalHours = calcSpawnTiming(durMin, cnt)
    local list = playerList()
    if not list or list:size() == 0 then
        hlog("start aborted: no players online")
        return false
    end

    local now      = gameHours()
    local opened   = 0
    local extended = 0
    for i = 0, list:size() - 1 do
        local p = list:get(i)
        if p then
            -- 이미 진행 중인 세션이 있으면 새 세션을 겹쳐 열지 않고 그 세션에
            -- 마리수를 더한다. 스폰 간격은 그대로라 남은 시간이 이번 발동분만큼
            -- 늘어난다(예: 1시간 30분 남았을 때 2시간짜리가 또 발동 -> 3시간 30분).
            -- 겹쳐 열면 총 마리수는 같아도 남은 시간이 늘지 않고 스폰만 두 배로
            -- 빨라진다.
            local s = findSession(p)
            local remainMin
            if s then
                s.total = s.total + cnt
                extended = extended + 1
                remainMin = (s.total * s.intervalHours - (now - s.startHours)) * 60
                hlog("session extended player=" .. tostring(p:getUsername())
                    .. " total=" .. tostring(s.total)
                    .. " spawned=" .. tostring(s.spawned)
                    .. " remainGameMin=" .. tostring(math.floor(remainMin)))
            else
                _sessions[#_sessions + 1] = {
                    player     = p,
                    total      = cnt,
                    dist       = dist,
                    spawned    = 0,
                    hits       = 0,
                    missed     = 0,
                    startHours    = now,
                    intervalHours = intervalHours,
                }
                opened = opened + 1
                remainMin = totalHours * 60
            end
            -- 시작 연출(대사 + 효과음)은 세션이 있는 플레이어에게만 보낸다.
            -- 전체 브로드캐스트를 쓰면 세션이 없는 접속자도 대사를 치게 된다.
            -- durMin: 지금부터 스폰이 끝날 때까지(인게임 분). 클라 툴팁 "종료까지" 기준값.
            sendServerCommand(p, "PongDuHorde", "Fire", {
                ["cnt"]    = cnt,
                ["durMin"] = remainMin,
            })
        end
    end
    hlog("START sessions=" .. tostring(opened)
        .. " extended=" .. tostring(extended)
        .. " countPerPlayer=" .. tostring(cnt)
        .. " dist=" .. tostring(dist)
        .. " durationGameMin=" .. tostring(durMin)
        .. " intervalGameMin=" .. tostring(intervalHours * 60))
    return opened + extended > 0
end

-- ── 매시 정각 체크 ───────────────────────────────────────────────────────────
local function onEveryHours()
    if not isAuthority() then return end
    local hour = getGameTime():getHour()
    if hour ~= SandboxVars.PongDu.Horde_Hour then return end
    local pending = getPending()
    if pending <= 0 then return end
    hlog("hour=" .. tostring(hour) .. " pending=" .. tostring(pending) .. " -> firing")
    setPending(pending - 1)
    if not startHordeNight() then
        -- 접속자가 아무도 없어 발동에 실패하면 예약을 되돌린다.
        setPending(pending)
        hlog("fire failed, reservation restored pending=" .. tostring(pending))
    end
    broadcastState(anySessionAlive())
end
Events.EveryHours.Add(onEveryHours)

-- ── 스폰 루프 ────────────────────────────────────────────────────────────────
local function onTick()
    if #_sessions == 0 then return end
    local now = gameHours()
    for i = #_sessions, 1, -1 do
        local s = _sessions[i]
        local alive = s.player and pcall(function() return s.player:getX() end)
        if not alive then
            hlog("session dropped (player gone) spawned=" .. tostring(s.spawned))
            table.remove(_sessions, i)
        else
            local elapsed = now - s.startHours
            local target  = math.floor(elapsed / s.intervalHours)
            if target > s.total then target = s.total end
            local n = target - s.spawned
            if n > SPAWN_CAP_PER_TICK then n = SPAWN_CAP_PER_TICK end
            for _ = 1, n do
                s.spawned = s.spawned + 1
                local ok, res = pcall(spawnHordeZombie, s)
                if not ok then
                    hlog("spawn error: " .. tostring(res))
                elseif res then
                    s.hits = s.hits + 1
                end
            end
            if s.spawned >= s.total
                or elapsed > s.total * s.intervalHours + SESSION_GRACE_GAME_MIN / 60 then
                hlog("session done player=" .. tostring(s.player:getUsername())
                    .. " spawned=" .. tostring(s.spawned)
                    .. " hits=" .. tostring(s.hits)
                    .. " missedPick=" .. tostring(s.missed))
                -- 종료 연출(대사)도 해당 세션 소유 플레이어에게만. 세션 종료 시점은
                -- 인당 스폰 완료/유예 만료 기준이라 플레이어마다 다를 수 있다.
                sendServerCommand(s.player, "PongDuHorde", "End", {
                    ["spawned"] = s.spawned,
                    ["hits"]    = s.hits,
                })
                table.remove(_sessions, i)
                if #_sessions == 0 then
                    hlog("ALL SESSIONS DONE")
                    broadcastState(false)
                end
            end
        end
    end
end
Events.OnTick.Add(onTick)

-- ── 서버 시작 시 서버장 설정 검증 ────────────────────────────────────────────
-- 17자리 오타나 미설정은 실제로 후원이 들어오기 전까지 드러나지 않는다.
-- 방송 시작 전에 로그로 잡히게 한다.
Events.OnServerStarted.Add(function()
    if not isAuthority() then return end
    PongDuHost.logConfig()
end)

-- ── 클라 커맨드 ──────────────────────────────────────────────────────────────
Events.OnClientCommand.Add(function(module, command, player, data)
    if module ~= "PongDuHorde" then return end
    if not isAuthority() then return end

    if command == "Reserve" then
        -- 서버장 게이트. isAuthority() 는 "이 코드가 서버에서 도는가"만 보지
        -- 누가 보냈는지는 안 본다. 호드나이트는 접속자 전원에게 걸리는 효과라
        -- 서버장에게 들어온 후원만 통과시킨다. 클라 쪽 검사는 전부 우회 가능하므로
        -- 여기가 유일한 강제 지점이다.
        local verdict = PongDuHost.check(player)
        if verdict ~= PongDuHost.OK then
            hlog("RESERVE DENIED user=" .. tostring(player and player:getUsername())
                -- Kahlua 는 SteamID64 를 double 로 넘기므로 tostring() 하면
                -- 7.6561198321169104E16 같은 지수표기가 나와 샌박 값과 육안
                -- 대조가 안 된다. %.0f 로 정수 형태를 강제한다(값 자체는 이미
                -- 반올림된 뒤라 뒷자리가 원본과 다를 수 있다 -- 정상이다).
                .. " steamID=" .. string.format("%.0f", (player and player:getSteamID()) or 0)
                .. " reason=" .. tostring(verdict))
            sendServerCommand(player, "PongDuHost", "Denied", { ["why"] = verdict })
            return
        end

        local n = getPending() + 1
        setPending(n)
        local sender = tostring(data and data["sender"] or "")
        hlog("RESERVE pending=" .. tostring(n)
            .. " hour=" .. tostring(SandboxVars.PongDu.Horde_Hour)
            .. " sender=" .. sender)
        -- 심박음 + 인디케이터 갱신 (전 클라). 1회 알림음이다.
        sendServerCommand("PongDuHorde", "Reserved", {
            ["pending"] = n,
            ["sender"]  = sender,
        })
        broadcastState(anySessionAlive())

    elseif command == "Danger" then
        -- 참가자 후원(horde_danger). 서버장 게이트가 없다 -- 여러 스트리머가 같은
        -- 서버에서 각자 후원을 받아 하나의 게이지를 함께 채우는 기능이다.
        -- 상승 폭은 클라가 보낸 값을 쓰지 않고 여기서 굴린다.
        local lo = SandboxVars.PongDu.HordeDanger_Min
        local hi = SandboxVars.PongDu.HordeDanger_Max
        if lo > hi then lo, hi = hi, lo end
        local roll   = ZombRand(lo, hi + 1)   -- ZombRand(min,max)는 max 미포함
        local before = getDanger()
        local total  = before + roll
        local sender = tostring(data and data["sender"] or "")
        local effect = tostring(data and data["effect"] or "")
        -- 100% 도달 결과. 0 = 미도달(또는 발동 실패), 1 = 즉시 발동, 2 = 예약.
        local result  = 0
        local pending = getPending()
        if total >= 100 then
            if SandboxVars.PongDu.HordeDanger_FireMode == 2 then
                -- 예약 발동: 서버장 호드나이트와 같은 예약 카운터에 1건을 얹는다.
                -- 이미 쌓인 예약 뒤에 줄을 서므로 Horde_Hour 에 하루 1건씩 발동한다
                -- (예: 서버장 예약 2건 + 이 1건 = 3일 연속 발동).
                pending = pending + 1
                setPending(pending)
                total  = 0   -- 초과분은 버린다
                result = 2
                -- 심박음 + 예고 대사 (전 클라). 서버장 예약과 같은 연출이다.
                sendServerCommand("PongDuHorde", "Reserved", {
                    ["pending"] = pending,
                    ["sender"]  = sender,
                })
            elseif startHordeNight() then
                -- 즉시 발동: 진행 중이어도 그대로 발동한다(쿨다운 없음 -- 후원값은
                -- 치른다). startHordeNight 가 진행 중 세션에 마리수를 더해 남은
                -- 시간을 이번 발동분만큼 늘린다.
                total  = 0   -- 초과분은 버린다
                result = 1
            else
                -- 접속자가 없으면 발동 실패. 게이지를 100 이상으로 남겨 두어
                -- 다음 후원에서 다시 발동을 시도한다.
                hlog("DANGER full but fire failed, gauge kept at " .. tostring(total))
            end
        end
        setDanger(total)
        hlog("DANGER user=" .. tostring(player and player:getUsername())
            .. " sender=" .. sender
            .. " effect=" .. effect
            .. " range=" .. tostring(lo) .. "-" .. tostring(hi)
            .. " roll=" .. tostring(roll)
            .. " before=" .. tostring(before)
            .. " after=" .. tostring(total)
            .. " mode=" .. tostring(SandboxVars.PongDu.HordeDanger_FireMode)
            .. " result=" .. tostring(result)
            .. " pending=" .. tostring(pending))
        -- 채팅 알림과 게이지 갱신 (전 클라). 문장은 클라가 자기 언어로 조립한다.
        sendServerCommand("PongDuHorde", "Danger", {
            ["danger"]   = total,
            ["roll"]     = roll,
            ["sender"]   = sender,
            ["streamer"] = tostring(player and player:getUsername() or ""),
            ["effect"]   = effect,
            ["fired"]    = result,
            ["pending"]  = pending,
        })
        if result == 1 then
            broadcastState(true)
        elseif result == 2 then
            broadcastState(anySessionAlive())
        end

    elseif command == "Sync" then
        -- 접속 직후 클라 인디케이터 초기화 요청. 전체 브로드캐스트지만 멱등.
        hlog("SYNC requested pending=" .. tostring(getPending())
            .. " danger=" .. tostring(getDanger()))
        broadcastState(anySessionAlive())
    end
end)
