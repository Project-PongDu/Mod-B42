local _a = {}
require("ISUI/ISPanel")
local colorMap    = require("utils/colorMap")
local textOutline = require("utils/textOutline")
local moodleStack = require("utils/moodleStack")

-- ── 호드 나이트 (horde_night) 클라이언트 ─────────────────────────────────────
-- 역할 3가지:
--  ① 예약 요청: 후원이 처리되면 서버에 Reserve 를 던진다. 실제 예약 카운터와
--     발동 판정은 전부 서버(server/PongDuHordeServer.lua)에 있다.
--  ② 심박음: 서버 Reserved 브로드캐스트 수신 시 1회 재생. 발동음이 아니라
--     "오늘 밤 온다"는 예고음이라, 발동 시점(22시)이 아니라 후원 시점에 울린다.
--  ③ 인디케이터: 예약이 하나라도 걸려 있거나 스폰이 진행 중이면 바닐라 무들
--     스택에 실제로 슬롯 하나를 끼워넣는다. 무들박스 전체를 한 칸 아래로
--     밀어서 다른 무들들을 밀어내고, 비워진 최상단 슬롯을 차지한다. 배경/
--     툴팁/슬라이드 애니메이션 전부 바닐라 무들과 동일하게 맞춘다.
--     예약이 2건 이상이면 개수를 겹쳐 그린다.
--
-- 스폰/유인 사운드는 전부 서버가 처리한다. 클라가 하는 일은 없다.

-- ── 무들 스택 슬롯 ──────────────────────────────────────────────────────────
-- 무들박스를 밀어내고 그 위 슬롯을 차지하는 로직은 utils/moodleStack 으로
-- 옮겼다(블러드문이 두 번째 소비처가 되면서 슬롯 인덱스 배정이 필요해졌다).
-- 여기서는 슬롯 우선순위와 그리기만 담당한다.
--
-- 퐁듀 인디케이터 우선순위 (작을수록 화면 위):
--   10 = 호드 나이트      20 = 블러드문
local SLOT_PRIORITY = 10
-- 슬롯 크기는 상수로 박지 않는다. B42 바닐라는 게임 옵션 "무들 크기"로
-- 32~128 중 하나를 고르고 그 크기의 배경 텍스처를 그대로 그린다. 크기 계산과
-- 배경·테두리 그리기는 moodleStack.slotSize()/drawSlot() 이 맡는다.
local IND_SIZE_FALLBACK = 32  -- 패널 생성 시 초기값(첫 sync 에서 슬롯 크기로 바뀜)
local TEX_PATH      = "media/ui/Moodle_HNzombie.png"
-- 배경·테두리(B42 무들 크기별 텍스처)와 툴팁 레이아웃은 moodleStack 이 공용으로
-- 들고 있다. 호드나이트는 악재라 Bad 색을 쓰고, 심각도(1~4)는 예약 수에 맞춰
-- 올린다 -- 바닐라가 MoodleLevel 로 배경색을 고르는 것과 같은 방식이다.

local SYNC_DELAY_TICKS = 300   -- 접속 직후 서버 상태 요청까지 대기 (~5초)

-- ── 발동/종료 연출 ───────────────────────────────────────────────────────────
-- 원본 모드는 HN_StartHordeNight 에서 IGUI_PlayerText_HNWarning00~09 중 1개를
-- Say() 하고 좀비 신음 계열 사운드를 PlaySound + PlayAsMusic(volume 0.1)로
-- 깔았다. 여기서는 대사를 퐁듀 번역 키로 옮기고(원본 원문은 미이식),
-- 사운드는 GameSound alias 하나로 추상화한다.
-- 발동음은 샌드박스 Horde_StartSound 로 고른다(1 = 종소리, 2 = 기존 발동음).
-- 둘 다 t3_rewards_sounds.txt 에 등록돼 있다.
local HORDE_START_SOUNDS = {
    "pongdu_horde_bell",    -- 어두운 교회 종 두 번 (media/sound/horde_bell.wav)
    "pongdu_horde_start",   -- 기존 발동음 (media/sound/horde_incoming.wav)
}
local HORDE_START_GAIN  = 0.8
local WARN_LINE_COUNT   = 10   -- IGUI_donation_horde_night_warn1..10
local OVER_LINE_COUNT   = 5    -- IGUI_donation_horde_night_over1..5
local RESERVE_LINE_COUNT = 5   -- IGUI_donation_horde_night_reserve1..5

-- 로컬 플레이어에게 랜덤 대사 1줄. ZombRand(min,max)는 max 미포함이라 +1 한다.
-- Say 는 사망/미생성 타이밍에 걸릴 수 있어 pcall 로 감싼다(firesupport.lua 와 동일).
local function sayRandomLine(prefix, count)
    local p = getPlayer()
    if not p then return end
    local key = "IGUI_donation_horde_night_" .. prefix .. tostring(ZombRand(1, count + 1))
    pcall(function() p:Say(getText(key)) end)
end

local _pending = 0
local _active  = false
-- 서버 공용 위험도(%). horde_danger 후원이 쌓고, 서버 State/Danger 로 받는다.
local _danger  = 0
local _panel   = nil
local _syncTicks = -1
-- 스폰 루프가 끝나는 인게임 시각(getWorldAgeHours 기준). 서버가 Fire/State로
-- 잔여 인게임 분을 주면 거기에 현재 게임시각을 더해 보관한다. 서버 시계와
-- 클라 시계를 비교하지 않고 "받은 시점 + 잔여"만 쓰므로 시계 오차 영향이 없다.
-- 현실 ms 가 아니라 게임 시간을 쓰는 이유는 서버 스폰 루프와 같다 -- 배속
-- (FastForward 류)이 걸렸을 때 스폰과 카운트다운이 함께 빨라져야 하기 때문.
local _activeEndHours = nil
-- 클램프용 상한(인게임 분). 클라의 NightsSurvived 는 SyncClock 패킷으로만
-- 갱신되므로(GameClient.java:1563), 7시 경계를 넘는 순간 다음 패킷이 오기 전까지
-- getWorldAgeHours() 가 24시간 뒤로 튈 수 있다. 잔여값을 [0, 총길이]로 조여서
-- 그 찰나에 툴팁이 엉뚱한 숫자를 보이지 않게 한다.
local _activeTotalMin = 0

-- 현재 인게임 시각에서 목표 시(hour) 정각까지 남은 인게임 분.
-- getTimeOfDay()는 0~24 실수 시각. 이미 지났으면 다음날로 넘긴다.
local function gameMinutesUntilHour(targetHour)
    local diff = targetHour - getGameTime():getTimeOfDay()
    if diff <= 0 then diff = diff + 24 end
    return diff * 60
end

local function fmtGameMinutes(totalMin)
    local m = math.floor(totalMin + 0.5)
    if m < 1 then m = 1 end
    local h = math.floor(m / 60)
    m = m - h * 60
    if h > 0 then
        return getText("IGUI_donation_horde_night_tip_hm", tostring(h), tostring(m))
    end
    return getText("IGUI_donation_horde_night_tip_m", tostring(m))
end

-- 툴팁 내용. 바닐라 무들과 같은 2줄 구조 -- 1줄은 무들 이름, 2줄은 설명.
-- 설명은 진행 중인 이벤트가 최우선, 없으면 다음 예약까지 남은 시간.
-- (스택 예약이 여러 건이어도 "다음 1건까지 남은 시간"만 표시한다. 각 스택별
-- 개별 시각까지 보여주려면 별도 요청 시 확장.)
local function tooltipTitle()
    return getText("IGUI_donation_horde_night")
end

local function tooltipDesc()
    if _active and _activeEndHours then
        local remain = (_activeEndHours - getGameTime():getWorldAgeHours()) * 60
        if remain < 0 then remain = 0 end
        if remain > _activeTotalMin then remain = _activeTotalMin end
        return getText("IGUI_donation_horde_night_tip_end", fmtGameMinutes(remain))
    end
    if _pending > 0 then
        return getText("IGUI_donation_horde_night_tip_start",
            fmtGameMinutes(gameMinutesUntilHour(SandboxVars.PongDu.Horde_Hour)))
    end
    return nil
end

local function indicatorEnabled()
    return SandboxVars.PongDu.Horde_ShowIndicator
end

-- 배경 심각도. 진행 중이면 최대(4), 아니면 예약 수를 1~4로 클램프.
local function bkgLevel()
    if _active then return 4 end
    local n = _pending
    if n < 1 then n = 1 end
    if n > 4 then n = 4 end
    return n
end

-- ── 인디케이터 패널 ──────────────────────────────────────────────────────────
local HordeIndicator = ISPanel:derive("HordeIndicator")

-- 위치는 생성 시점에 정하지 않는다. 무들박스(MoodlesUI) 좌표를 매 틱 읽어서
-- moodleStack.sync()가 갱신한다.
function HordeIndicator:new()
    local o = ISPanel:new(0, 0, IND_SIZE_FALLBACK, IND_SIZE_FALLBACK)
    setmetatable(o, self)
    self.__index = self
    o:noBackground()
    o.tex = moodleStack.loadTex(TEX_PATH)
    return o
end

-- 현재 프레임에 쓸 슬롯 크기 = 게임 옵션의 무들 크기(바닐라 배경 텍스처 크기).
function HordeIndicator:iconSize()
    return moodleStack.slotSize()
end

-- ── 심각도 변화 진동 ────────────────────────────────────────────────────────
-- 바닐라는 MoodleLevel이 바뀔 때 wiggle()로 아이콘을 좌우로 흔든다. 여기서도
-- 배경 심각도(bkgLevel)가 바뀌는 순간을 그 트리거로 삼는다. 구현은
-- moodleStack.newOscillator() (바닐라 Oscilator* 상수 이식본).
local _osc = moodleStack.newOscillator()

function HordeIndicator:render()
    -- 바닐라와 동일하게 흔들림은 요소 위치가 아니라 "그리는 좌표"에만 먹인다
    -- (MoodlesUI.render의 float1과 같은 역할). 툴팁은 흔들지 않는다.
    -- 배경(심각도 색)·테두리는 바닐라처럼 무들 크기 텍스처를 네이티브 크기로,
    -- 아이콘(32px 원본)은 슬롯 크기에 맞춰 늘려 정중앙에 그린다.
    local ox, w, h = moodleStack.drawSlot(self, _osc:offset(), bkgLevel())
    moodleStack.drawIcon(self, self.tex, ox, w, h, 1)
    -- 예약이 2건 이상이면 우하단에 개수 표시 (큐박스 스택 카운트와 같은 기법).
    -- 배경 심각도는 4에서 포화되므로 그 이상은 이 숫자로만 구분된다.
    if _pending > 1 then
        local col = colorMap.get("horde_night")
        textOutline.draw(self, "x" .. tostring(_pending),
            ox + w - 12, h - 14, col[1], col[2], col[3], 1, UIFont.Small)
    end

    -- 호버 툴팁: 바닐라 무들 툴팁과 동일한 형태/좌표(MoodlesUI.render).
    -- isMouseOver()는 UIElement의 순수 좌표 판정(UIElement.java:1833)이라
    -- 마우스 이벤트 등록이 필요 없다.
    if self:isMouseOver() then
        moodleStack.drawTooltip(self, tooltipTitle(), tooltipDesc())
    end
end

-- ── 슬롯 등록/해제 ──────────────────────────────────────────────────────────
-- 무들박스 밀어내기, 슬롯 좌표 배정, 등장 슬라이드, 해상도 변경 시 복원은
-- 전부 moodleStack 이 처리한다. 여기는 "언제 뜨고 언제 사라지는가"만 정한다.
local function refreshIndicator()
    local want = indicatorEnabled() and (_pending > 0 or _active)
    if want then
        if not _panel then
            _panel = HordeIndicator:new()
            _panel:addToUIManager()
            moodleStack.register(_panel, SLOT_PRIORITY)
        end
        _panel:setVisible(true)
    elseif _panel then
        moodleStack.unregister(_panel)
        _panel:setVisible(false)
        _panel:removeFromUIManager()
        _panel = nil
    end
    -- 패널 유무가 바뀌면 밀림 목표도 바뀌므로 곧바로 한 번 돌려준다.
    moodleStack.sync()
end

-- ── 붉은 화면 ───────────────────────────────────────────────────────────────
-- 호드 나이트가 진행되는 동안(_active) 접속자 전원의 화면을 붉게 물들인다.
-- _active 는 서버 State 브로드캐스트로 전원에게 내려오므로, 세션이 열린
-- 플레이어에게만 가는 Fire 와 달리 모든 클라가 같이 켜고 같이 끈다.
--   ① 조명: shared/PongDuBloodMoonLight.lua 의 호드 나이트 층. 밝기·안개·날씨는
--      그대로 두고 색만 붉게 민다(블러드문과 채널을 공유해 거기서 합성한다).
--   ② 가장자리 틴트: 블러드문과 같은 텍스쳐(가운데 투명한 붉은 비네트)를
--      OnPreUIDraw 에서 직접 그린다. UI 트리에 넣지 않는 이유는 bloodmoon.lua
--      BloodMoonTint 주석 참조(전체화면 UI 엘리먼트가 월드 입력을 가로챈다).
-- 켜고 끄기는 샌드박스 Horde_ScreenTheme(1 = 기본, 2 = 붉은 색감), 세기는
-- Horde_ScreenTint. 둘 다 조명 모듈이 읽어 알파까지 계산해 준다.
local TINT_TEX_PATH = "media/ui/BloodMoon_Tint.png"

local HordeTint = {}
HordeTint.tex          = nil
HordeTint.texTried     = false
HordeTint.screenWidth  = getCore():getScreenWidth()
HordeTint.screenHeight = getCore():getScreenHeight()

Events.OnPreUIDraw.Add(function()
    if not HordeTint.tex then return end
    local a = PongDuBloodMoonLight.getHordeTintAlpha()
    if a <= 0 then return end
    UIManager.DrawTexture(HordeTint.tex, 0, 0,
        HordeTint.screenWidth, HordeTint.screenHeight, a)
end)

Events.OnResolutionChange.Add(function(_, _, w, h)
    HordeTint.screenWidth  = w
    HordeTint.screenHeight = h
end)

-- _active 가 바뀌었을 때만 조명 모듈에 알린다. State 가 예약·위험도 변화로도
-- 자주 오므로 값이 같으면 아무것도 하지 않는다.
local _screenFxOn = false
local function syncScreenFx()
    if _active == _screenFxOn then return end
    _screenFxOn = _active
    if _active and not HordeTint.texTried then
        HordeTint.texTried = true
        HordeTint.tex = getTexture(TINT_TEX_PATH)
        if not HordeTint.tex then
            print("[PongDuHorde] WARNING: screen tint texture not found at " .. TINT_TEX_PATH)
        end
    end
    PongDuBloodMoonLight.setHordeNight(_active)
    print("[PongDuHorde] screen tint " .. (_active and "ON" or "OFF")
        .. " theme=" .. tostring(SandboxVars.PongDu.Horde_ScreenTheme)
        .. " strengthPct=" .. tostring(SandboxVars.PongDu.Horde_ScreenTint))
end

-- ── 위험도 (horde_danger) ────────────────────────────────────────────────────
-- 후원 1건 = 받은 스트리머 본인에게 위험 효과 하나(랜덤) + 서버 공용 위험도 상승.
-- 효과는 이 클라가 뽑아 자기 캐릭터에 걸고, 위험도는 서버가 굴린다.
--   scream : 비명 대사 + 비명 목소리 + 샌드박스 반경의 유인 소리. 바닐라 외침
--            (Callout, Q 키)은 "어이!" 하고 사람을 부르는 것이라 비명으로 쓰지
--            않는다. 숨은 상태에서도 줄어들지 않는다.
--   cough  : 바닐라 triggerCough() 를 걸린 즉시부터 COUGH_INTERVAL_MS 간격으로
--            COUGH_COUNT 회(3초 x 5회 = 15초). 1회마다 엔진이 반경 35 유인 소리를
--            낸다(IsoGameCharacter.triggerCough). 도중에 또 걸리면 횟수를 더하지
--            않고 처음부터 다시 센다.
--   stench : 스텁. 구현 방식(Lifestyle 위생 수치 연동 / 자체 유인 펄스)이 정해지기
--            전이라 doStench 는 로그만 남긴다. STENCH_READY 를 true 로 바꾸기 전에는
--            추첨에 들어가지 않으므로, 후원이 효과 없이 소모되는 일은 없다.
local STENCH_READY = false
local EFFECTS = { "scream", "cough" }
if STENCH_READY then EFFECTS[#EFFECTS + 1] = "stench" end

-- 비명 목소리. IsoPlayer.transmitPlayerVoiceSound 가 성별 접두사(VoiceMale /
-- VoiceFemale)를 붙여 재생하고 MP 에서는 다른 클라에도 보낸다.
-- "DeathEaten" = 좀비에게 뜯길 때 지르는 비명.
local SCREAM_VOICE = "DeathEaten"

local COUGH_COUNT       = 5
local COUGH_INTERVAL_MS = 3000

-- 게이지 색과 채팅 경고가 바뀌는 경계(%). 게이지 패널도 이 값을 읽는다.
local WARN_PCT     = 70
local CRITICAL_PCT = 90

local _coughLeft   = 0
local _coughNextMs = 0

local function doScream(p)
    local r = SandboxVars.PongDu.HordeDanger_ScreamRadius
    p:Say(getText("IGUI_donation_horde_danger_scream_say"))
    p:transmitPlayerVoiceSound(SCREAM_VOICE)
    addSound(p, math.floor(p:getX()), math.floor(p:getY()), math.floor(p:getZ()), r, r)
    print("[PongDuHorde] danger effect scream voice=" .. SCREAM_VOICE
        .. " radius=" .. tostring(r))
end

-- TODO: 악취 (좀비를 끌어들이는 냄새). 본체 미구현.
local function doStench(p)
    print("[PongDuHorde] danger effect stench NOT IMPLEMENTED (stub)")
end

local function startCough()
    -- 걸린 즉시 첫 기침. 기침 중에 또 걸리면 누적하지 않고 다시 COUGH_COUNT 회.
    _coughLeft   = COUGH_COUNT
    _coughNextMs = 0
    print("[PongDuHorde] danger effect cough count=" .. tostring(COUGH_COUNT)
        .. " intervalMs=" .. tostring(COUGH_INTERVAL_MS))
end

local function tickCough()
    if _coughLeft <= 0 then return end
    local now = getTimestampMs()
    if now < _coughNextMs then return end
    local p = getPlayer()
    if not p or p:isDead() then
        print("[PongDuHorde] cough cancelled (no player or dead) left=" .. tostring(_coughLeft))
        _coughLeft = 0
        return
    end
    _coughLeft   = _coughLeft - 1
    _coughNextMs = now + COUGH_INTERVAL_MS
    local ok, err = pcall(function() p:triggerCough() end)
    if not ok then
        print("[PongDuHorde] cough error: " .. tostring(err))
        _coughLeft = 0
    end
end

-- 채팅창에 알림 한 줄. 서버 채팅(ChatServer)은 Lua 에 노출돼 있지 않아서, 서버가
-- 전 클라에 명령을 보내고 각 클라가 자기 채팅창 첫 탭에 직접 줄을 넣는다.
-- ISChat.addLineInChat 은 메시지 객체에서 getTextWithPrefix/getAuthor 만 읽고,
-- 글꼴 변경 시 다시 그릴 때도 getTextWithPrefix 만 부른다(ISChat.lua).
local function pushChat(text, r, g, b)
    local ok, err = pcall(function()
        local chat = ISChat and ISChat.instance
        local tab  = chat and chat.tabs and chat.tabs[1]
        if not tab then
            print("[PongDuHorde] chat unavailable, line dropped: " .. tostring(text))
            return
        end
        local line = " <RGB:" .. tostring(r) .. "," .. tostring(g) .. "," .. tostring(b) .. "> " .. text
        local msg = {}
        function msg:getTextWithPrefix() return line end
        function msg:getAuthor() return nil end
        function msg:setText(_) end
        ISChat.addLineInChat(msg, tab.tabID)
    end)
    if not ok then
        print("[PongDuHorde] chat push error: " .. tostring(err))
    end
end

local function onDanger(args)
    local before = _danger
    _danger = tonumber(args and args["danger"]) or 0
    local roll     = tonumber(args and args["roll"]) or 0
    local sender   = tostring(args and args["sender"] or "")
    local streamer = tostring(args and args["streamer"] or "")
    local effect   = tostring(args and args["effect"] or "")
    -- 0 = 100% 미도달, 1 = 즉시 발동, 2 = 예약(Horde_Hour 에 발동)
    local fired    = tonumber(args and args["fired"]) or 0
    local pending  = tonumber(args and args["pending"]) or 0
    print("[PongDuHorde] danger=" .. tostring(_danger)
        .. " roll=" .. tostring(roll)
        .. " sender=" .. sender
        .. " streamer=" .. streamer
        .. " effect=" .. effect
        .. " fired=" .. tostring(fired))
    if effect == "scream" or effect == "cough" or effect == "stench" then
        pushChat(getText("IGUI_donation_horde_danger_fx_" .. effect, sender, streamer), 0.85, 0.85, 0.85)
    end
    pushChat(getText("IGUI_donation_horde_danger_rise", sender, tostring(roll)), 1.0, 0.75, 0.3)
    if fired == 1 then
        pushChat(getText("IGUI_donation_horde_danger_full"), 1.0, 0.3, 0.3)
    elseif fired == 2 then
        pushChat(getText("IGUI_donation_horde_danger_reserved",
            tostring(SandboxVars.PongDu.Horde_Hour), tostring(pending)), 1.0, 0.3, 0.3)
    else
        pushChat(getText("IGUI_donation_horde_danger_total", tostring(_danger)), 1.0, 0.75, 0.3)
        -- 게이지 색이 바뀌는 경계를 이번 후원으로 넘었을 때만 경고 한 줄.
        -- 두 경계를 한 번에 넘으면 높은 쪽만 알린다.
        local warn = WARN_PCT
        local crit = CRITICAL_PCT
        if before < crit and _danger >= crit then
            pushChat(getText("IGUI_donation_horde_danger_warn", tostring(crit)), 1.0, 0.3, 0.3)
            print("[PongDuHorde] danger crossed critical threshold " .. tostring(crit))
        elseif before < warn and _danger >= warn then
            pushChat(getText("IGUI_donation_horde_danger_warn", tostring(warn)), 0.95, 0.8, 0.2)
            print("[PongDuHorde] danger crossed warn threshold " .. tostring(warn))
        end
    end
end

-- ── 서버 커맨드 수신 ─────────────────────────────────────────────────────────
Events.OnServerCommand.Add(function(module, command, args)
    if module ~= "PongDuHorde" then return end

    if command == "State" then
        _pending = tonumber(args and args["pending"]) or 0
        _danger  = tonumber(args and args["danger"]) or 0
        _active  = (tonumber(args and args["active"]) or 0) == 1
        -- 중간 접속자/Sync 응답용 잔여 스폰 시간(ms). 세션이 여러 개면 서버가
        -- 최대값을 보낸다 -- 전원 동시 시작이라 사실상 동일하다.
        local remain = tonumber(args and args["remainMin"]) or 0
        if _active then
            if remain > 0 then
                _activeEndHours = getGameTime():getWorldAgeHours() + remain / 60
                if remain > _activeTotalMin then _activeTotalMin = remain end
            end
        else
            _activeEndHours = nil
            _activeTotalMin = 0
        end
        print("[PongDuHorde] state pending=" .. tostring(_pending)
            .. " active=" .. tostring(_active)
            .. " remainGameMin=" .. tostring(remain))
        refreshIndicator()
        syncScreenFx()

    elseif command == "Reserved" then
        -- 심박음 1회 + 대사 1줄. 발동음이 아니라 "오늘 밤 온다"는 예고라서
        -- Fire(_warn)보다 톤을 낮춘 별도 라인셋(_reserve)을 쓴다. 이 브로드캐스트는
        -- 전 클라에 나가므로(broadcastState 와 동일 경로), 접속자 전원이 동시에
        -- 대사를 친다 -- 원래 심박음도 전원에게 들리던 것과 같은 성격이라
        -- 의도된 동작이다.
        sayRandomLine("reserve", RESERVE_LINE_COUNT)
        -- PlaySound 의 maxGain 인자는 SoundManager.java 구현상
        -- 무시되므로 반환 핸들에 setVolume 을 직접 건다.
        local audio = getSoundManager():PlaySound("pongdu_heartbeat", false, 1.0)
        if audio then audio:setVolume(0.7) end
        print("[PongDuHorde] reserved pending=" .. tostring(args and args["pending"])
            .. " sender=" .. tostring(args and args["sender"]))

    elseif command == "Danger" then
        onDanger(args)

    elseif command == "Fire" then
        -- 발동 연출. 심박음(Reserved)이 "오늘 밤 온다"는 예고음이라면 이쪽이
        -- 실제 시작 신호다. 서버가 세션이 열린 플레이어에게만 보낸다.
        -- 서버가 준 스폰 루프 총 길이(인게임 분)로 종료 예정시각을 잡는다. State
        -- 브로드캐스트보다 이쪽이 먼저 도착할 수 있어 여기서도 세팅한다.
        local dur = tonumber(args and args["durMin"]) or 0
        _active = true
        if dur > 0 then
            _activeEndHours = getGameTime():getWorldAgeHours() + dur / 60
            _activeTotalMin = dur
        end
        refreshIndicator()
        syncScreenFx()
        print("[PongDuHorde] horde night fired countPerPlayer="
            .. tostring(args and args["cnt"])
            .. " durGameMin=" .. tostring(dur))
        sayRandomLine("warn", WARN_LINE_COUNT)
        -- PlaySound 의 maxGain 인자는 SoundManager.java 구현상 무시되므로
        -- 반환 핸들에 setVolume 을 직접 건다(Reserved 쪽과 동일한 이유).
        local soundName = HORDE_START_SOUNDS[SandboxVars.PongDu.Horde_StartSound]
        if soundName then
            local audio = getSoundManager():PlaySound(soundName, false, 1.0)
            if audio then audio:setVolume(HORDE_START_GAIN) end
        else
            print("[PongDuHorde] unknown Horde_StartSound value "
                .. tostring(SandboxVars.PongDu.Horde_StartSound))
        end
        print("[PongDuHorde] start sound=" .. tostring(soundName))

    elseif command == "End" then
        -- 스폰이 전부 끝난 시점. 좀비가 다 정리됐다는 뜻은 아니라 대사도
        -- "몰려오는 게 멈췄다" 정도의 톤이다.
        -- 이 클라의 세션이 끝났다. active/인디케이터 자체는 전 세션 종료 시점에
        -- 서버 State가 내려 정리하지만, 툴팁이 "0분"으로 굳어 보이지 않도록
        -- 종료 예정시각은 여기서 즉시 지운다.
        _activeEndHours = nil
        _activeTotalMin = 0
        print("[PongDuHorde] horde night ended spawned="
            .. tostring(args and args["spawned"])
            .. " hits=" .. tostring(args and args["hits"]))
        sayRandomLine("over", OVER_LINE_COUNT)
    end
end)

-- 접속 종료 시 붉은 화면이 남지 않게 그 자리에서 걷는다. 서서히 내리는 경로는
-- 틱이 돌아야 하는데 종료 중에는 보장되지 않는다.
Events.OnDisconnect.Add(function()
    _active     = false
    _screenFxOn = false
    PongDuBloodMoonLight.setHordeNight(false, true)
end)

-- ── 접속 직후 상태 동기화 ────────────────────────────────────────────────────
-- 예약 카운터는 서버 ModData에 있으므로, 중간 접속자도 인디케이터를 맞춰야 한다.
Events.OnGameStart.Add(function()
    _syncTicks = SYNC_DELAY_TICKS
end)

Events.OnTick.Add(function()
    -- 무들박스 밀림/복귀와 우리 아이콘 슬라이드는 패널이 없어도 계속 돌아야
    -- 한다(사라진 뒤 다른 무들들이 스르륵 올라오는 구간). 인디케이터가 여럿일
    -- 때 중복 호출돼도 멱등이다.
    moodleStack.sync()
    _osc:update(bkgLevel())
    tickCough()

    if _syncTicks < 0 then return end
    _syncTicks = _syncTicks - 1
    if _syncTicks == 0 then
        _syncTicks = -1
        sendClientCommand("PongDuHorde", "Sync", { ["dummy"] = 1 })
    end
end)

-- ── 예약 요청 (rewardManager에서 호출) ───────────────────────────────────────
function _a.a(sender)
    sendClientCommand("PongDuHorde", "Reserve", { ["sender"] = sender or "" })
    print("[PongDuHorde] reserve requested sender=" .. tostring(sender))
end

-- ── 위험도 후원 (rewardManager에서 호출) ─────────────────────────────────────
function _a.b(sender)
    local effect = EFFECTS[ZombRand(1, #EFFECTS + 1)]
    local p = getPlayer()
    print("[PongDuHorde] danger requested sender=" .. tostring(sender)
        .. " effect=" .. tostring(effect))
    if p and not p:isDead() then
        if effect == "scream" then
            local ok, err = pcall(doScream, p)
            if not ok then print("[PongDuHorde] scream error: " .. tostring(err)) end
        elseif effect == "cough" then
            startCough()
        elseif effect == "stench" then
            doStench(p)
        end
    else
        print("[PongDuHorde] danger effect skipped (no player or dead)")
    end
    sendClientCommand("PongDuHorde", "Danger", {
        ["sender"] = sender or "",
        ["effect"] = effect,
    })
end

-- 게이지 패널(PongDuHordeGauge.lua)이 읽을 현재 위험도(%)와 진행 여부.
function _a.getDanger()
    return _danger
end

function _a.isActive()
    return _active
end

_a.WARN_PCT     = WARN_PCT
_a.CRITICAL_PCT = CRITICAL_PCT

return _a
