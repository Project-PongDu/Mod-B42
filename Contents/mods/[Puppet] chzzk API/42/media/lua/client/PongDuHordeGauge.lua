-- ── 호드나이트 위험도 게이지 (horde_danger) ──────────────────────────────────
-- 서버 공용 위험도(%)를 화면에 작은 패널로 보여준다. 값과 진행 여부는
-- features/hordenight.lua 가 서버에서 받아 들고 있고, 여기는 그리기와
-- 위치·크기 조절만 맡는다.
--
--   * 모양: 어두운 패널 + 구간 색 테두리, 생물재해 아이콘과 제목, 큰 퍼센트,
--     게이지, 경고 아이콘과 상태 문구. 아이콘은 흰색 PNG 를 구간 색으로 물들인다.
--   * 게이지 색은 구간별로 바뀐다: 70% 미만 초록, 그 이상 노랑, 90% 이상 빨강
--     (hordenight.WARN_PCT / CRITICAL_PCT). 색만으로 구분하지 않도록 구간별 상태
--     문구를 같이 적는다.
--   * 기본 위치(도킹): 화면 우측 상단. 손목시계를 차서 시계 UI 가 보이면 그 바로
--     아래로 내려가고, 무들 열은 utils/moodleStack 의 reserveTop 으로 패널 아래로
--     밀어 "시계 - 게이지 - 무들" 순으로 겹치지 않게 한다.
--   * 패널을 끌면 이동(도킹 해제), 오른쪽 아래 모서리를 끌면 크기 조절,
--     제목 줄 오른쪽 버튼을 누르면 위치·크기 초기화(다시 도킹).
--     위치와 배율은 Zomboid/Lua/PongDuHordeGauge.ini 에 저장한다.
--   * 초기화 버튼 왼쪽의 최소화 버튼을 누르면 패널을 숨기고, 호드나이트·
--     블러드문 인디케이터처럼 무들 열에 아이콘 하나로 접어 넣는다. 아이콘에
--     마우스를 올리면 "제목 + 퍼센트 / 상태 문구" 툴팁, 클릭하면 패널 복원.
--     최소화 여부도 같은 ini 에 저장한다.
--   * 글자는 drawTextZoomed 로 배율을 그대로 따라간다. 높이는 글꼴 높이에서
--     계산한다 -- 게임 옵션의 글꼴 크기에 따라 달라지기 때문.

require("ISUI/ISPanel")
local hordenight  = require("features/hordenight")
local moodleStack = require("utils/moodleStack")
local theme       = require("utils/theme")

local CFG_FILE   = "PongDuHordeGauge.ini"
local TEX_BIO    = "media/ui/PongDuHordeGauge_Biohazard.png"
local TEX_WARN   = "media/ui/PongDuHordeGauge_Warn.png"
local TEX_RESET  = "media/ui/PongDuHordeGauge_Reset.png"
-- 무들용 검정 테두리. 생물재해 아이콘(128px)을 반지름 5px 로 부드럽게 부풀린
-- 실루엣이고, 캔버스는 사방 16px 여백을 더한 160px 이다(아이콘과 중심이 같다).
local TEX_BIO_OUTLINE = "media/ui/PongDuHordeGauge_BiohazardOutline.png"
local OUTLINE_SRC     = 128   -- 테두리 텍스처 안의 아이콘 원본 크기
local OUTLINE_PAD     = 16    -- 테두리 텍스처의 사방 여백

-- 아래 치수는 전부 배율 1 기준(px).
local BASE_W     = 250     -- 최소 폭. 제목·상태 문구가 길면 더 넓어진다.
local PAD        = 12      -- 안쪽 여백
local ICON       = 28      -- 생물재해 아이콘 한 변
local ICON_GAP   = 8       -- 아이콘과 제목 사이
local RESET      = 16      -- 초기화 버튼 한 변
local BAR_H      = 12      -- 게이지 높이
local GAP        = 6       -- 줄 간격
local WARN       = 14      -- 경고 아이콘 한 변
local WARN_GAP   = 6       -- 경고 아이콘과 상태 문구 사이
local GRIP       = 14      -- 크기 조절 손잡이 한 변
local SCALE_MIN  = 0.6
local SCALE_MAX  = 2.5
local DOCK_MARGIN = 10     -- 도킹 시 화면 오른쪽·위쪽 여백 (시계가 없을 때)
local DOCK_GAP    = 6      -- 시계와 게이지, 게이지와 무들 사이 간격
local CHECK_TICKS = 60     -- 표시 여부(샌드박스) 재확인 주기
local MINI       = 16      -- 최소화 버튼 한 변 (초기화 버튼과 같은 크기)
local MINI_GAP   = 6       -- 최소화 버튼과 초기화 버튼 사이

-- 최소화 무들 인디케이터. 슬롯 배치·툴팁 레이아웃은 utils/moodleStack 공용.
-- 퐁듀 인디케이터 우선순위(작을수록 위): 5 = 위험도(최소화) 10 = 호드 나이트
-- 20 = 블러드문 30 = 강령술. 게이지가 원래 무들 열 위에 있었으므로 맨 위로 둔다.
local MOODLE_PRIORITY  = 5
local MOODLE_FALLBACK  = 32     -- 패널 생성 시 초기값(첫 sync 에서 슬롯 크기로 바뀜)
-- 슬롯 대비 아이콘 비율. 128px PNG 의 그림이 캔버스의 94% 라, 0.8 이면 그림이
-- 슬롯의 약 75% 로 바닐라 무들 아이콘(64px 슬롯에 48px)과 비슷해진다.
local MOODLE_ICON_FILL = 0.80
-- 아이콘 크기를 8 의 배수로 맞춘다. 테두리 텍스처 여백(16/128 = 1/8)이 정수
-- 픽셀이 돼야 테두리도 번지지 않고 아이콘과 정확히 같은 중심에 놓인다.
local MOODLE_ICON_STEP = 8
-- 무들 배경색과 초록 아이콘의 밝기가 비슷해 묻히므로, 아이콘 밑에 미리 만든
-- 검정 테두리 텍스처(TEX_BIO_OUTLINE)를 깐다.

local COL_LOW  = { 0.35, 0.80, 0.38 }
local COL_MID  = { 0.96, 0.80, 0.20 }
local COL_HIGH = { 0.93, 0.24, 0.24 }

local STATUS_KEYS = {
    "IGUI_donation_horde_danger_status_low",
    "IGUI_donation_horde_danger_status_mid",
    "IGUI_donation_horde_danger_status_high",
    "IGUI_donation_horde_danger_status_active",
}

-- x/y 가 nil 이면 도킹 상태(우측 상단 자동 배치). minimized 면 무들로 접힌 상태.
local cfg = { x = nil, y = nil, scale = 1.0, minimized = false }
local _panel = nil
local _moodle = nil
local _checkTicks = 0

local function glog(msg)
    print("[PongDuHorde][Gauge] " .. tostring(msg))
end

local function isDocked()
    return cfg.x == nil or cfg.y == nil
end

local function saveCfg()
    local w = getFileWriter(CFG_FILE, true, false)
    if not w then
        glog("save failed: cannot open " .. CFG_FILE)
        return
    end
    w:write("scale=" .. tostring(cfg.scale) .. "\n")
    if cfg.minimized then w:write("min=1\n") end
    if not isDocked() then
        w:write("x=" .. tostring(cfg.x) .. "\n")
        w:write("y=" .. tostring(cfg.y) .. "\n")
    end
    w:close()
    glog("saved docked=" .. tostring(isDocked()) .. " x=" .. tostring(cfg.x)
        .. " y=" .. tostring(cfg.y) .. " scale=" .. tostring(cfg.scale)
        .. " min=" .. tostring(cfg.minimized))
end

local function loadCfg()
    if not getModStorage():exists(CFG_FILE) then
        glog("no saved layout, docking to top-right")
        return
    end
    local r = getFileReader(CFG_FILE, true)
    if not r then return end
    local line = r:readLine()
    while line do
        local k, v = line:match("^(%w+)=(.+)$")
        if k == "scale" then cfg.scale = tonumber(v) or 1.0 end
        if k == "x" then cfg.x = tonumber(v) end
        if k == "y" then cfg.y = tonumber(v) end
        if k == "min" then cfg.minimized = (v == "1") end
        line = r:readLine()
    end
    r:close()
    if cfg.scale < SCALE_MIN then cfg.scale = SCALE_MIN end
    if cfg.scale > SCALE_MAX then cfg.scale = SCALE_MAX end
    glog("loaded docked=" .. tostring(isDocked()) .. " x=" .. tostring(cfg.x)
        .. " y=" .. tostring(cfg.y) .. " scale=" .. tostring(cfg.scale)
        .. " min=" .. tostring(cfg.minimized))
end

-- 최소화 무들 툴팁 제목 키. 진행 중에는 지금 쌓이는 값이 "다음" 호드나이트를
-- 향한 위험도라(발동 시 서버가 0으로 되돌림) 제목을 바꿔 혼동을 막는다.
-- HUD 패널 제목은 바꾸지 않는다.
local function titleKey()
    if hordenight.isActive() then return "IGUI_donation_horde_danger_next" end
    return "IGUI_donation_horde_danger"
end

-- 배율 1 기준 패널 크기와 줄 높이.
-- 반환: 폭, 높이, 제목 줄 높이, Medium 글꼴 높이, Large 글꼴 높이, Small 글꼴 높이
local function baseSize()
    local tm  = getTextManager()
    local fhS = tm:getFontHeight(UIFont.Small)
    local fhM = tm:getFontHeight(UIFont.Medium)
    local fhL = tm:getFontHeight(UIFont.Large)
    local row1 = ICON
    if fhM > row1 then row1 = fhM end
    local row4 = WARN
    if fhS > row4 then row4 = fhS end

    local w = BASE_W
    local titleW = PAD + ICON + ICON_GAP
        + tm:MeasureStringX(UIFont.Medium, getText("IGUI_donation_horde_danger"))
        + ICON_GAP + MINI + MINI_GAP + RESET + PAD
    if titleW > w then w = titleW end
    for i = 1, #STATUS_KEYS do
        local tw = PAD + WARN + WARN_GAP
            + tm:MeasureStringX(UIFont.Small, getText(STATUS_KEYS[i])) + PAD
        if tw > w then w = tw end
    end
    local h = PAD + row1 + GAP + fhL + GAP + BAR_H + GAP + row4 + PAD
    return w, h, row1, fhM, fhL, fhS
end

local function bandColor(pct)
    if pct >= hordenight.CRITICAL_PCT then return COL_HIGH end
    if pct >= hordenight.WARN_PCT then return COL_MID end
    return COL_LOW
end

local function statusKey(pct)
    if hordenight.isActive() then return STATUS_KEYS[4] end
    if pct >= hordenight.CRITICAL_PCT then return STATUS_KEYS[3] end
    if pct >= hordenight.WARN_PCT then return STATUS_KEYS[2] end
    return STATUS_KEYS[1]
end

-- 손목시계 등을 차서 시계 UI 가 보일 때만 그 사각형을 돌려준다.
local function fetchClock()
    return UIManager.getClock()
end

local function visibleClock()
    local ok, clock = pcall(fetchClock)
    if ok and clock and clock:isVisible() then return clock end
    return nil
end

-- 패널 ↔ 무들 전환. 아래(표시/숨김 절)에서 정의한다.
local setMinimized

-- ── 패널 ─────────────────────────────────────────────────────────────────────
local Gauge = ISPanel:derive("PongDuHordeGauge")

function Gauge:new()
    local o = ISPanel:new(0, 0, BASE_W, 100)
    setmetatable(o, self)
    self.__index = self
    o:noBackground()
    o.dragging   = false
    o.resizing   = false
    o.pressReset = false
    o.pressMini  = false
    o.changed    = false   -- 이번 드래그에서 위치·배율이 실제로 바뀌었는가
    -- 밉맵을 켜서 불러와 배율을 줄여도 아이콘 가장자리가 계단지지 않게 한다.
    o.texBio   = moodleStack.loadTex(TEX_BIO)
    o.texWarn  = moodleStack.loadTex(TEX_WARN)
    o.texReset = moodleStack.loadTex(TEX_RESET)
    if not o.texBio or not o.texWarn or not o.texReset then
        glog("texture missing bio=" .. tostring(o.texBio ~= nil)
            .. " warn=" .. tostring(o.texWarn ~= nil)
            .. " reset=" .. tostring(o.texReset ~= nil))
    end
    return o
end

-- 배율과 위치를 패널에 반영하고 화면 안으로 조인다.
-- 도킹 상태면 우측 상단(시계가 보이면 그 아래)에 붙인다.
function Gauge:applyLayout()
    local bw, bh = baseSize()
    local w = math.floor(bw * cfg.scale)
    local h = math.floor(bh * cfg.scale)
    if self:getWidth() ~= w then self:setWidth(w) end
    if self:getHeight() ~= h then self:setHeight(h) end
    local sw = getCore():getScreenWidth()
    local sh = getCore():getScreenHeight()
    local x, y
    if isDocked() then
        local right = sw - DOCK_MARGIN
        local top   = DOCK_MARGIN
        local clock = visibleClock()
        if clock then
            right = clock:getX() + clock:getWidth()
            top   = clock:getY() + clock:getHeight() + DOCK_GAP
        end
        x = right - w
        y = top
    else
        x = cfg.x
        y = cfg.y
    end
    if x > sw - w then x = sw - w end
    if y > sh - h then y = sh - h end
    if x < 0 then x = 0 end
    if y < 0 then y = 0 end
    if self:getX() ~= x then self:setX(x) end
    if self:getY() ~= y then self:setY(y) end
end

function Gauge:resetRect()
    local s = cfg.scale
    local _, _, row1 = baseSize()
    local size = RESET * s
    local x = self.width - PAD * s - size
    local y = PAD * s + (row1 - RESET) * s / 2
    return x, y, size
end

-- 최소화 버튼: 초기화 버튼 바로 왼쪽, 같은 크기·같은 높이.
function Gauge:miniRect()
    local rx, ry, size = self:resetRect()
    return rx - MINI_GAP * cfg.scale - size, ry, size
end

function Gauge:inMini(x, y)
    local mx, my, size = self:miniRect()
    return x >= mx and x <= mx + size and y >= my and y <= my + size
end

function Gauge:inReset(x, y)
    local rx, ry, size = self:resetRect()
    return x >= rx and x <= rx + size and y >= ry and y <= ry + size
end

function Gauge:inGrip(x, y)
    local g = GRIP * cfg.scale
    return x >= self.width - g and y >= self.height - g
end

function Gauge:prerender()
    -- 도킹 중에는 시계가 생기거나 사라질 수 있어 매 프레임 자리를 다시 잡는다.
    if isDocked() and not self.resizing then
        self:applyLayout()
    end
end

function Gauge:render()
    local s = cfg.scale
    local w = self.width
    local h = self.height
    local _, _, row1, fhM, fhL, fhS = baseSize()
    local pad = PAD * s

    local pct = hordenight.getDanger()
    if pct < 0 then pct = 0 end
    if pct > 100 then pct = 100 end
    local col = bandColor(pct)
    local r, g, b = col[1], col[2], col[3]
    -- 틀(테두리·제목 줄 바탕) 색. 평소엔 구간 색과 같고, 호드나이트 진행 중에는
    -- 무들 4단계 배경처럼 빨강으로 고정한다. 아이콘·퍼센트·게이지는 계속
    -- 지금 쌓이는 위험도의 구간 색을 따른다. 상태 문구 옆 경고 아이콘은
    -- 진행 상태를 알리는 것이라 틀 색을 따른다.
    local frame = col
    if hordenight.isActive() then frame = COL_HIGH end
    local fr, fg, fb = frame[1], frame[2], frame[3]

    -- 바탕: 거의 검정. 테두리는 틀 색으로 바깥이 진하고 안쪽으로 옅어지게
    -- 세 겹을 그려 은은하게 빛나는 느낌을 낸다.
    -- 레트로퓨처 테마: 바탕만 기기 프레임으로 바꾼다. 배치·구간 색·버튼 판정은 그대로.
    local retro = theme.isRetro()
    local tP = theme.P
    if retro then
        theme.shell(self, 0, 0, w, h, frame)
    else
        self:drawRect(0, 0, w, h, 0.88, 0.05, 0.04, 0.05)
        self:drawRect(0, 0, w, (PAD + row1 + GAP / 2) * s, 0.10, fr, fg, fb)
        self:drawRectBorder(0, 0, w, h, 0.85, fr, fg, fb)
        self:drawRectBorder(1, 1, w - 2, h - 2, 0.35, fr, fg, fb)
        self:drawRectBorder(2, 2, w - 4, h - 4, 0.14, fr, fg, fb)
    end

    -- 1행: 아이콘 + 제목 + 초기화 버튼
    local iconSize = ICON * s
    if self.texBio then
        self:drawTextureScaled(self.texBio, pad, pad + (row1 - ICON) * s / 2,
            iconSize, iconSize, 1, r, g, b)
    end
    local tr, tg, tb = 1, 1, 1
    if retro then tr, tg, tb = tP.text[1], tP.text[2], tP.text[3] end
    self:drawTextZoomed(getText("IGUI_donation_horde_danger"),
        pad + (ICON + ICON_GAP) * s, pad + (row1 - fhM) * s / 2, s,
        tr, tg, tb, 1, UIFont.Medium)
    if self.texReset then
        local rx, ry, rsize = self:resetRect()
        local over = self:isMouseOver() and self:inReset(self:getMouseX(), self:getMouseY())
        local ra = 0.45
        if over then ra = 1 end
        self:drawTextureScaled(self.texReset, rx, ry, rsize, rsize, ra, 1, 1, 1)
    end
    -- 최소화 버튼: 별도 PNG 없이 아래쪽 가로 막대 하나로 그린다(창 최소화 기호).
    do
        local mx, my, msize = self:miniRect()
        local over = self:isMouseOver() and self:inMini(self:getMouseX(), self:getMouseY())
        local ma = 0.45
        if over then ma = 1 end
        local th = math.max(2, math.floor(2 * s + 0.5))
        self:drawRect(mx + msize * 0.15, my + msize * 0.75 - th, msize * 0.7, th, ma, 1, 1, 1)
    end

    -- 2행: 큰 퍼센트
    local y2 = pad + (row1 + GAP) * s
    self:drawTextZoomed(tostring(math.floor(pct)) .. "%", pad, y2, s,
        r, g, b, 1, UIFont.Large)

    -- 3행: 게이지
    local bx = pad
    local by = y2 + (fhL + GAP) * s
    local bw = w - pad * 2
    local bh = BAR_H * s
    if retro then
        self:drawRect(bx, by, bw, bh, 0.95, tP.well[1], tP.well[2], tP.well[3])
    else
        self:drawRect(bx, by, bw, bh, 0.9, 0.17, 0.17, 0.19)
    end
    if pct > 0 then
        local fw = bw * pct / 100
        self:drawRect(bx, by, fw, bh, 1, r, g, b)
        if retro then
            theme.scanlines(self, bx, by, fw, bh, 0.38)
        else
            self:drawRect(bx, by, fw, bh * 0.35, 0.22, 1, 1, 1)   -- 윗면 하이라이트
        end
    end
    if retro then
        self:drawRectBorder(bx, by, bw, bh, 0.9, tP.edge[1], tP.edge[2], tP.edge[3])
    end
    -- 구간 경계 눈금 (노랑·빨강이 시작되는 지점)
    local warn = hordenight.WARN_PCT
    local crit = hordenight.CRITICAL_PCT
    self:drawRect(bx + bw * warn / 100, by, 1, bh, 0.75, 0, 0, 0)
    self:drawRect(bx + bw * crit / 100, by, 1, bh, 0.75, 0, 0, 0)

    -- 4행: 경고 아이콘 + 상태 문구
    local y4 = by + bh + GAP * s
    local row4 = WARN
    if fhS > row4 then row4 = fhS end
    if self.texWarn then
        self:drawTextureScaled(self.texWarn, pad, y4 + (row4 - WARN) * s / 2,
            WARN * s, WARN * s, 1, fr, fg, fb)
    end
    local sr, sg, sb = 0.92, 0.92, 0.92
    if retro then sr, sg, sb = tP.muted[1], tP.muted[2], tP.muted[3] end
    self:drawTextZoomed(getText(statusKey(pct)),
        pad + (WARN + WARN_GAP) * s, y4 + (row4 - fhS) * s / 2, s,
        sr, sg, sb, 1, UIFont.Small)

    -- 크기 조절 손잡이: 마우스를 올렸을 때만 모서리에 표시
    if self.resizing or self:isMouseOver() then
        local grip = GRIP * s
        self:drawRect(w - grip, h - 2, grip, 2, 0.8, 0.8, 0.8, 0.8)
        self:drawRect(w - 2, h - grip, 2, grip, 0.8, 0.8, 0.8, 0.8)
    end
end

function Gauge:resetLayout()
    cfg.x = nil
    cfg.y = nil
    cfg.scale = 1.0
    self:applyLayout()
    saveCfg()
    glog("layout reset by button")
end

function Gauge:onMouseDown(x, y)
    if not self:getIsVisible() then return end
    self.changed = false
    if self:inMini(x, y) then
        self.pressMini = true
    elseif self:inReset(x, y) then
        self.pressReset = true
    elseif self:inGrip(x, y) then
        -- 도킹 중에는 오른쪽 끝이 고정이라 모서리를 끌어도 크기가 따라오지 못한다.
        -- 지금 자리에서 도킹을 풀고 조절한다.
        if isDocked() then
            cfg.x = self:getX()
            cfg.y = self:getY()
            self.changed = true
        end
        self.resizing = true
    else
        self.dragging = true
    end
    self:bringToTop()
    return true
end

function Gauge:onMouseMove(dx, dy)
    if self.resizing then
        -- 패널 왼쪽 끝에서 마우스까지의 거리를 폭으로 삼아 배율을 역산한다.
        local bw = baseSize()
        local sc = (getMouseX() - self:getAbsoluteX()) / bw
        if sc < SCALE_MIN then sc = SCALE_MIN end
        if sc > SCALE_MAX then sc = SCALE_MAX end
        if sc ~= cfg.scale then
            cfg.scale = sc
            self.changed = true
            self:applyLayout()
        end
    elseif self.dragging then
        -- 클릭만 하고 움직이지 않으면 도킹을 풀지 않는다.
        if dx ~= 0 or dy ~= 0 then
            cfg.x = self:getX() + dx
            cfg.y = self:getY() + dy
            self.changed = true
            self:applyLayout()
        end
    end
end

Gauge.onMouseMoveOutside = Gauge.onMouseMove

function Gauge:onMouseUp(x, y)
    if self.pressMini then
        self.pressMini = false
        if self:inMini(x, y) then setMinimized(true) end
        return
    end
    if self.pressReset then
        self.pressReset = false
        if self:inReset(x, y) then self:resetLayout() end
        return
    end
    if self.dragging or self.resizing then
        self.dragging = false
        self.resizing = false
        if self.changed then
            cfg.x = self:getX()
            cfg.y = self:getY()
            saveCfg()
        end
        self.changed = false
    end
end

function Gauge:onMouseUpOutside(x, y)
    self.pressReset = false
    self.pressMini  = false
    if self.dragging or self.resizing then
        self:onMouseUp(x, y)
    end
end

-- ── 최소화 무들 ──────────────────────────────────────────────────────────────
-- 호드나이트(features/hordenight.lua) 인디케이터와 같은 방식: B42 무들 배경(Bad
-- 색)·테두리 위에 아이콘을 겹쳐 그리고, 위치·크기·표시 여부는 moodleStack.sync()
-- 가 맞춘다.
local _osc = moodleStack.newOscillator()

-- 배경 심각도: 초록 구간 1, 노랑 2, 빨강 3, 호드나이트 진행 중 4.
-- 최소화한 무들은 진행 중에도 항상 떠 있다(클릭으로 HUD 복원 가능해야 하므로).
local function moodleLevel(pct)
    if hordenight.isActive() then return 4 end
    if pct >= hordenight.CRITICAL_PCT then return 3 end
    if pct >= hordenight.WARN_PCT then return 2 end
    return 1
end

local function clampedDanger()
    local pct = hordenight.getDanger()
    if pct < 0 then pct = 0 end
    if pct > 100 then pct = 100 end
    return pct
end

local DangerMoodle = ISPanel:derive("PongDuHordeDangerMoodle")

function DangerMoodle:new()
    local o = ISPanel:new(0, 0, MOODLE_FALLBACK, MOODLE_FALLBACK)
    setmetatable(o, self)
    self.__index = self
    o:noBackground()
    o.pressed = false
    o.texBio     = moodleStack.loadTex(TEX_BIO)
    o.texOutline = moodleStack.loadTex(TEX_BIO_OUTLINE)
    if not o.texBio or not o.texOutline then
        glog("moodle texture missing bio=" .. tostring(o.texBio ~= nil)
            .. " outline=" .. tostring(o.texOutline ~= nil))
    end
    return o
end

function DangerMoodle:iconSize()
    return moodleStack.slotSize()
end

-- 아이콘 칸: 슬롯 정중앙, 한 변은 MOODLE_ICON_STEP 의 배수. 슬롯 크기(32~126)는
-- 모두 짝수라 남는 폭이 짝수가 되어 좌우·상하 여백이 정확히 같다.
-- 반환: x, y, 한 변
local function bioRect(x, w, h)
    local side = w
    if h < side then side = h end
    local s = math.floor(side * MOODLE_ICON_FILL / MOODLE_ICON_STEP + 0.5) * MOODLE_ICON_STEP
    if s < MOODLE_ICON_STEP then s = MOODLE_ICON_STEP end
    if (side - s) % 2 ~= 0 then s = s - 1 end
    return x + math.floor((w - s) / 2), math.floor((h - s) / 2), s
end

function DangerMoodle:render()
    local pct = clampedDanger()
    local ox, w, h = moodleStack.drawSlot(self, _osc:offset(), moodleLevel(pct))
    -- 생물재해 PNG 는 128px 흰색이라 슬롯 크기에 맞춰 줄이고 구간 색으로 물들인다
    -- (게이지 패널 좌상단 아이콘과 같은 색). 먼저 검정 테두리 텍스처를 깐다.
    if self.texBio then
        local col = bandColor(pct)
        local ix, iy, s = bioRect(ox, w, h)
        if self.texOutline then
            local op = OUTLINE_PAD * s / OUTLINE_SRC
            local side = s + op * 2
            self:drawTextureScaled(self.texOutline, ix - op, iy - op, side, side, 1, 0, 0, 0)
        end
        self:drawTextureScaled(self.texBio, ix, iy, s, s, 1, col[1], col[2], col[3])
    end
    if self:isMouseOver() then
        moodleStack.drawTooltip(self,
            getText(titleKey()) .. " " .. tostring(math.floor(pct)) .. "%",
            getText(statusKey(pct)))
    end
end

-- 클릭(누른 자리에서 뗐을 때)하면 패널로 복원.
function DangerMoodle:onMouseDown(x, y)
    self.pressed = true
    return true
end

function DangerMoodle:onMouseUp(x, y)
    if not self.pressed then return end
    self.pressed = false
    setMinimized(false)
    return true
end

function DangerMoodle:onMouseUpOutside(x, y)
    self.pressed = false
end

-- ── 표시/숨김 ────────────────────────────────────────────────────────────────
-- 기능이 꺼진 서버(Tier_horde_danger = 0)에서는 띄우지 않는다. 어드민이 게임 중
-- 금액을 바꿀 수 있어 주기적으로 다시 본다.
-- 기능이 켜져 있으면 최소화 여부에 따라 패널과 무들 중 하나만 띄운다.
local function wantGauge()
    return SandboxVars.PongDu.Tier_horde_danger > 0
end

local function removePanel()
    if not _panel then return end
    _panel:setVisible(false)
    _panel:removeFromUIManager()
    _panel = nil
end

local function removeMoodle()
    if not _moodle then return end
    moodleStack.unregister(_moodle)
    _moodle:setVisible(false)
    _moodle:removeFromUIManager()
    _moodle = nil
end

local function refresh()
    local want = wantGauge()
    if want and not cfg.minimized then
        removeMoodle()
        if not _panel then
            _panel = Gauge:new()
            _panel:addToUIManager()
            _panel:applyLayout()
            glog("shown docked=" .. tostring(isDocked()))
        end
    elseif want then
        removePanel()
        if not _moodle then
            _moodle = DangerMoodle:new()
            _moodle:addToUIManager()
            moodleStack.register(_moodle, MOODLE_PRIORITY)
            glog("shown as moodle")
        end
    elseif _panel or _moodle then
        removePanel()
        removeMoodle()
        glog("hidden (feature off)")
    end
    -- 무들 슬롯 수가 바뀌었을 수 있으니 밀림 목표를 바로 갱신한다.
    moodleStack.sync()
end

setMinimized = function(on)
    if cfg.minimized == on then return end
    cfg.minimized = on
    saveCfg()
    glog("minimized=" .. tostring(on) .. " by click")
    refresh()
end

Events.OnGameStart.Add(function()
    loadCfg()
    refresh()
end)

Events.OnTick.Add(function()
    -- 도킹 중이면 무들 열을 패널 아래로 민다. 패널을 다른 곳으로 옮겼거나
    -- 숨겼으면 예약을 풀어 무들이 제자리로 돌아가게 한다.
    if _moodle then
        _osc:update(moodleLevel(clampedDanger()))
    end
    if _panel and isDocked() then
        moodleStack.reserveTop(_panel:getY() + _panel:getHeight() + DOCK_GAP)
    else
        moodleStack.reserveTop(nil)
    end

    _checkTicks = _checkTicks + 1
    if _checkTicks < CHECK_TICKS then return end
    _checkTicks = 0
    refresh()
end)

-- 해상도가 바뀌면 화면 밖으로 나가지 않게 다시 조인다.
Events.OnResolutionChange.Add(function()
    if _panel then _panel:applyLayout() end
end)
