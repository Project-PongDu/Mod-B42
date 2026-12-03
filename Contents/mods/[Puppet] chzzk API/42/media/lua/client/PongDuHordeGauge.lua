-- ── 호드나이트 위험도 게이지 (horde_danger) ──────────────────────────────────
-- 서버 공용 위험도(%)를 화면에 작은 패널로 보여준다. 값과 진행 여부는
-- features/hordenight.lua 가 서버에서 받아 들고 있고, 여기는 그리기와
-- 위치·크기 조절만 맡는다.
--
--   * 패널을 마우스로 끌면 이동, 오른쪽 아래 모서리를 끌면 크기 조절.
--     스트리머마다 방송 화면 구성이 달라 각자 맞추도록 한 것이고, 위치와
--     배율은 Zomboid/Lua/PongDuHordeGauge.ini 에 저장한다(큐박스의
--     DonationUI.ini 와 같은 방식).
--   * 게이지 색은 구간별로 바뀐다: HordeDanger_WarnPct 미만 초록, 그 이상 노랑,
--     HordeDanger_CriticalPct 이상 빨강. 색만으로 구분하지 않도록 구간별 상태
--     문구를 같이 적는다.
--   * 글자는 drawTextZoomed 로 배율을 그대로 따라간다. 높이는 글꼴 높이에서
--     계산한다 -- 게임 옵션의 글꼴 크기에 따라 달라지기 때문.
--   * "호드나이트 진행 중" 아이콘은 기존 무들 인디케이터가 그대로 맡는다.

require("ISUI/ISPanel")
local hordenight = require("features/hordenight")

local CFG_FILE   = "PongDuHordeGauge.ini"
local BASE_W     = 230     -- 배율 1 일 때 최소 폭(px). 상태 문구가 길면 더 넓어진다.
local PAD        = 8       -- 배율 1 기준 안쪽 여백
local BAR_H      = 12      -- 배율 1 기준 게이지 높이
local GAP        = 4       -- 배율 1 기준 줄 간격
local GRIP       = 14      -- 배율 1 기준 크기 조절 손잡이 한 변
local SCALE_MIN  = 0.6
local SCALE_MAX  = 2.5
local CHECK_TICKS = 60     -- 표시 여부(샌드박스) 재확인 주기

local COL_LOW  = { 0.35, 0.78, 0.35 }
local COL_MID  = { 0.95, 0.80, 0.20 }
local COL_HIGH = { 0.90, 0.22, 0.22 }

local STATUS_KEYS = {
    "IGUI_donation_horde_danger_status_low",
    "IGUI_donation_horde_danger_status_mid",
    "IGUI_donation_horde_danger_status_high",
    "IGUI_donation_horde_danger_status_active",
}

-- x/y 가 nil 이면 기본 위치(우측 상단, 무들 열 왼쪽).
local cfg = { x = nil, y = nil, scale = 1.0 }
local _panel = nil
local _checkTicks = 0

local function glog(msg)
    print("[PongDuHorde][Gauge] " .. tostring(msg))
end

local function saveCfg()
    local w = getFileWriter(CFG_FILE, true, false)
    if not w then
        glog("save failed: cannot open " .. CFG_FILE)
        return
    end
    w:write("scale=" .. tostring(cfg.scale) .. "\n")
    if cfg.x ~= nil and cfg.y ~= nil then
        w:write("x=" .. tostring(cfg.x) .. "\n")
        w:write("y=" .. tostring(cfg.y) .. "\n")
    end
    w:close()
    glog("saved x=" .. tostring(cfg.x) .. " y=" .. tostring(cfg.y)
        .. " scale=" .. tostring(cfg.scale))
end

local function loadCfg()
    if not fileExists(CFG_FILE) then
        glog("no saved layout, using default")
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
        line = r:readLine()
    end
    r:close()
    if cfg.scale < SCALE_MIN then cfg.scale = SCALE_MIN end
    if cfg.scale > SCALE_MAX then cfg.scale = SCALE_MAX end
    glog("loaded x=" .. tostring(cfg.x) .. " y=" .. tostring(cfg.y)
        .. " scale=" .. tostring(cfg.scale))
end

-- 배율 1 기준 패널 크기. 폭은 가장 긴 상태 문구가 들어가도록 잡는다.
local function baseSize()
    local tm  = getTextManager()
    local fhS = tm:getFontHeight(UIFont.Small)
    local fhM = tm:getFontHeight(UIFont.Medium)
    local top = fhS
    if fhM > top then top = fhM end
    local w = BASE_W
    for i = 1, #STATUS_KEYS do
        local tw = tm:MeasureStringX(UIFont.Small, getText(STATUS_KEYS[i])) + PAD * 2
        if tw > w then w = tw end
    end
    local h = PAD + top + GAP + BAR_H + GAP + fhS + PAD
    return w, h, top, fhS
end

local function bandColor(pct)
    if pct >= SandboxVars.PongDu.HordeDanger_CriticalPct then return COL_HIGH end
    if pct >= SandboxVars.PongDu.HordeDanger_WarnPct then return COL_MID end
    return COL_LOW
end

local function statusKey(pct)
    if hordenight.isActive() then return STATUS_KEYS[4] end
    if pct >= SandboxVars.PongDu.HordeDanger_CriticalPct then return STATUS_KEYS[3] end
    if pct >= SandboxVars.PongDu.HordeDanger_WarnPct then return STATUS_KEYS[2] end
    return STATUS_KEYS[1]
end

-- ── 패널 ─────────────────────────────────────────────────────────────────────
local Gauge = ISPanel:derive("PongDuHordeGauge")

function Gauge:new()
    local o = ISPanel:new(0, 0, BASE_W, 60)
    setmetatable(o, self)
    self.__index = self
    o:noBackground()
    o.dragging = false
    o.resizing = false
    return o
end

-- 배율과 저장 위치를 패널에 반영하고 화면 안으로 조인다.
function Gauge:applyLayout()
    local bw, bh = baseSize()
    local w = math.floor(bw * cfg.scale)
    local h = math.floor(bh * cfg.scale)
    self:setWidth(w)
    self:setHeight(h)
    local sw = getCore():getScreenWidth()
    local sh = getCore():getScreenHeight()
    local x = cfg.x
    local y = cfg.y
    if x == nil or y == nil then
        x = sw - w - 90
        y = 14
    end
    if x > sw - w then x = sw - w end
    if y > sh - h then y = sh - h end
    if x < 0 then x = 0 end
    if y < 0 then y = 0 end
    self:setX(x)
    self:setY(y)
end

function Gauge:inGrip(x, y)
    local g = GRIP * cfg.scale
    return x >= self.width - g and y >= self.height - g
end

function Gauge:render()
    local s = cfg.scale
    local w = self.width
    local h = self.height
    local _, _, top, fhS = baseSize()
    local pad = PAD * s

    local pct = hordenight.getDanger()
    if pct < 0 then pct = 0 end
    if pct > 100 then pct = 100 end
    local col = bandColor(pct)

    -- 바탕 + 테두리 (바닐라 패널과 같은 어두운 반투명)
    self:drawRect(0, 0, w, h, 0.65, 0, 0, 0)
    self:drawRectBorder(0, 0, w, h, 0.6, 0.4, 0.4, 0.4)

    -- 제목(왼쪽) + 퍼센트(오른쪽)
    self:drawTextZoomed(getText("IGUI_donation_horde_danger"), pad, pad, s,
        1, 1, 1, 0.9, UIFont.Small)
    local pctText = tostring(math.floor(pct)) .. "%"
    local pw = getTextManager():MeasureStringX(UIFont.Medium, pctText) * s
    self:drawTextZoomed(pctText, w - pad - pw, pad, s,
        col[1], col[2], col[3], 1, UIFont.Medium)

    -- 게이지
    local bx = pad
    local by = pad + (top + GAP) * s
    local bw = w - pad * 2
    local bh = BAR_H * s
    self:drawRect(bx, by, bw, bh, 0.85, 0.12, 0.12, 0.12)
    if pct > 0 then
        self:drawRect(bx, by, bw * pct / 100, bh, 1, col[1], col[2], col[3])
    end
    -- 구간 경계 눈금 (노랑·빨강이 시작되는 지점)
    local warn = SandboxVars.PongDu.HordeDanger_WarnPct
    local crit = SandboxVars.PongDu.HordeDanger_CriticalPct
    self:drawRect(bx + bw * warn / 100, by, 1, bh, 0.7, 0, 0, 0)
    self:drawRect(bx + bw * crit / 100, by, 1, bh, 0.7, 0, 0, 0)
    self:drawRectBorder(bx, by, bw, bh, 0.8, 0.5, 0.5, 0.5)

    -- 상태 문구
    self:drawTextZoomed(getText(statusKey(pct)), pad, by + bh + GAP * s, s,
        0.85, 0.85, 0.85, 1, UIFont.Small)

    -- 크기 조절 손잡이: 마우스를 올렸을 때만 모서리에 표시
    if self.resizing or self:isMouseOver() then
        local g = GRIP * s
        self:drawRect(w - g, h - 2, g, 2, 0.8, 0.8, 0.8, 0.8)
        self:drawRect(w - 2, h - g, 2, g, 0.8, 0.8, 0.8, 0.8)
    end
end

function Gauge:onMouseDown(x, y)
    if not self:getIsVisible() then return end
    if self:inGrip(x, y) then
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
        cfg.scale = sc
        cfg.x = self:getX()
        cfg.y = self:getY()
        self:applyLayout()
    elseif self.dragging then
        cfg.x = self:getX() + dx
        cfg.y = self:getY() + dy
        self:applyLayout()
    end
end

Gauge.onMouseMoveOutside = Gauge.onMouseMove

function Gauge:onMouseUp(x, y)
    if self.dragging or self.resizing then
        self.dragging = false
        self.resizing = false
        cfg.x = self:getX()
        cfg.y = self:getY()
        saveCfg()
    end
end

Gauge.onMouseUpOutside = Gauge.onMouseUp

-- ── 표시/숨김 ────────────────────────────────────────────────────────────────
-- 기능이 꺼진 서버(Tier_horde_danger = 0)나 표시 옵션을 끈 서버에서는 띄우지
-- 않는다. 어드민이 게임 중 옵션을 바꿀 수 있어 주기적으로 다시 본다.
local function wantGauge()
    return SandboxVars.PongDu.HordeDanger_ShowGauge
        and SandboxVars.PongDu.Tier_horde_danger > 0
end

local function refresh()
    local want = wantGauge()
    if want and not _panel then
        _panel = Gauge:new()
        _panel:addToUIManager()
        _panel:applyLayout()
        glog("shown")
    elseif not want and _panel then
        _panel:setVisible(false)
        _panel:removeFromUIManager()
        _panel = nil
        glog("hidden (feature off or gauge option off)")
    end
end

Events.OnGameStart.Add(function()
    loadCfg()
    refresh()
end)

Events.OnTick.Add(function()
    _checkTicks = _checkTicks + 1
    if _checkTicks < CHECK_TICKS then return end
    _checkTicks = 0
    refresh()
end)

-- 해상도가 바뀌면 화면 밖으로 나가지 않게 다시 조인다.
Events.OnResolutionChange.Add(function()
    if _panel then _panel:applyLayout() end
end)
